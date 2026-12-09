// FAKE java.exe for the Java Edition tests (own test double; not Java, not Paper). Compiled by the tests into a scratch
// install as <root>\java\runtime\bin\java.exe. It never opens a network port and only writes the record file named by
// FAKE_JAVA_LOG.
//   java.exe ... -Dpaperclip.patchonly=true -jar paper.jar   smoke test of java-update.ps1: exit 0 (FAKE_JAVA_PATCH=fail: exit 3)
//   java.exe -version                                         prints a version line
//   java.exe ... -jar paper.jar --nogui ...                   a tiny "server": Paper-like log lines, answers list, data get entity,
//                                                             stop, and test commands (test-join, test-join-floodgate, test-leave,
//                                                             test-chat, ...), save-off / save-all flush / save-on
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Threading;

public static class FakeJava
{
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
    static StreamWriter output;
    static readonly List<string> players = new List<string>();
    static bool savingOff;

    static void Record(string s)
    {
        var f = Environment.GetEnvironmentVariable("FAKE_JAVA_LOG");
        if (string.IsNullOrEmpty(f)) return;
        for (int i = 0; i < 20; i++)
        {
            try { File.AppendAllText(f, s + "\n", Utf8); return; } catch (IOException) { Thread.Sleep(20); }
        }
    }

    // Command answers carry Paper 26.x's "System chat: " prefix (as seen on a real Paper 26.3 server).
    static void Say(string s) { output.WriteLine("[" + DateTime.Now.ToString("HH:mm:ss") + " INFO]: " + s); }

    static string ReadLine(Stream input, ref bool first)
    {
        var bytes = new List<byte>();
        while (true)
        {
            int b = input.ReadByte();
            if (b < 0) return bytes.Count == 0 ? null : Utf8.GetString(bytes.ToArray());
            if (first)
            {
                first = false;
                Record("FIRSTBYTE=" + b.ToString("X2"));
            }
            if (b == 10) return Utf8.GetString(bytes.ToArray()).TrimEnd('\r');
            bytes.Add((byte)b);
        }
    }

    public static int Main(string[] args)
    {
        Record("ARGS=" + string.Join(" ", args));
        Record("CWD=" + Environment.CurrentDirectory);
        var all = " " + string.Join(" ", args) + " ";
        if (all.Contains(" -version "))
        {
            Console.Error.WriteLine("openjdk version \"25.0.1\" (fake)");
            return 0;
        }
        if (all.Contains(" -Dpaperclip.patchonly=true "))
        {
            if (!File.Exists(Path.Combine(Environment.CurrentDirectory, "paper.jar"))) { Record("PATCH=nojar"); return 4; }
            var mode = Environment.GetEnvironmentVariable("FAKE_JAVA_PATCH") ?? "ok";
            Record("PATCH=" + mode);
            if (mode == "fail") return 3;
            Console.WriteLine("Applying patches (fake)");
            return 0;
        }
        output = new StreamWriter(Console.OpenStandardOutput(), Utf8);
        output.AutoFlush = true;
        Say("Starting minecraft server version 26.3 (fake)");
        if (Environment.GetEnvironmentVariable("FAKE_JAVA_MODE") == "crash") { Say("Fake crash before ready"); return 1; }
        // Crash before ready while this file exists (lets a test change it between the starts of one host session).
        var crashFile = Environment.GetEnvironmentVariable("FAKE_JAVA_CRASH_FILE");
        if (!string.IsNullOrEmpty(crashFile) && File.Exists(crashFile)) { Record("START=crash"); Say("Fake crash before ready"); return 5; }
        Record("START=ok");
        Say("Preparing level \"world\"");
        Say("Done (0.512s)! For help, type \"help\"");
        var input = Console.OpenStandardInput();
        bool first = true;
        while (true)
        {
            var line = ReadLine(input, ref first);
            if (line == null) { Record("EOF"); return 2; }
            Record("IN=" + line);
            var parts = line.Split(' ');
            if (line == "stop")
            {
                Say("Stopping the server");
                Say("Saving worlds");
                return 0;
            }
            // A crash: the program ends without its stop lines. An op's /stop in the game: the stop lines, then the end.
            if (line == "test-crash") return 7;
            if (line == "test-selfstop")
            {
                Say("Stopping the server");
                return 0;
            }
            // Saving control (backups while running). FAKE_JAVA_SAVE=hang: no answer to save-off (the host's hold cap must resume);
            // FAKE_JAVA_SAVE=fail: save-all fails.
            if (line == "save-off" || line == "save-on" || line == "save-all flush" || line == "save-all")
            {
                var saveMode = Environment.GetEnvironmentVariable("FAKE_JAVA_SAVE") ?? "ok";
                if (line == "save-off")
                {
                    if (saveMode == "hang") continue;
                    Say(savingOff ? "System chat: Saving is already turned off" : "System chat: Automatic saving is now disabled");
                    savingOff = true;
                }
                else if (line == "save-on")
                {
                    Say(savingOff ? "System chat: Automatic saving is now enabled" : "System chat: Saving is already turned on");
                    savingOff = false;
                }
                else
                {
                    Say("System chat: Saving the game (this may take a moment!)");
                    Say(saveMode == "fail" ? "System chat: Unable to save the game (is there enough disk space?)" : "System chat: Saved the game");
                }
                continue;
            }
            if (line == "list")
            {
                Say("System chat: There are " + players.Count + " of a max of 10 players online: " + string.Join(", ", players));
                continue;
            }
            if (parts.Length == 2 && (parts[0] == "test-join" || parts[0] == "test-join-nouuid"))
            {
                if (parts[0] == "test-join")
                {
                    var md5 = System.Security.Cryptography.MD5.Create();
                    var h = md5.ComputeHash(Utf8.GetBytes("online:" + parts[1]));
                    var x = BitConverter.ToString(h).Replace("-", "").ToLowerInvariant();
                    Say("UUID of player " + parts[1] + " is " + x.Substring(0, 8) + "-" + x.Substring(8, 4) + "-4" + x.Substring(13, 3) + "-a" + x.Substring(17, 3) + "-" + x.Substring(20, 12));
                }
                players.Add(parts[1]);
                Say(parts[1] + " joined the game");
                continue;
            }
            // A Bedrock player through Geyser + Floodgate: the name carries Floodgate's prefix, the UUID is 0...0 + the XUID. The lines
            // of a real Paper 26.3 #273 server: no "UUID of player" line, and the join message only as "System chat: ...".
            if (parts.Length == 2 && parts[0] == "test-join-floodgate")
            {
                Say("[floodgate] Floodgate player logged in as " + parts[1] + " joined (UUID: 00000000-0000-0000-0009-01f64f65c7c3)");
                players.Add(parts[1]);
                Say(parts[1] + "[/192.168.1.64:0] logged in with entity id 102 at ([minecraft:overworld]-69.06557, 77.0, -46.77652)");
                Say("System chat: " + parts[1] + " joined the game");
                continue;
            }
            if (parts.Length == 2 && parts[0] == "test-leave")
            {
                players.Remove(parts[1]);
                // Paper 26.3 #273: the connection line, then the leave message only as "System chat: ...".
                Say(parts[1] + " lost connection: Disconnected");
                Say("System chat: " + parts[1] + " left the game");
                continue;
            }
            if (parts.Length >= 3 && parts[0] == "test-chat")
            {
                Say("<" + parts[1] + "> " + line.Substring(parts[0].Length + parts[1].Length + 2));
                continue;
            }
            if (parts.Length == 5 && parts[0] == "data" && parts[1] == "get" && parts[2] == "entity")
            {
                if (!players.Contains(parts[3])) { Say("System chat: No entity was found"); continue; }
                if (parts[4] == "Pos") Say("System chat: " + parts[3] + " has the following entity data: [1.5d, 70.0d, -2.25d]");
                else if (parts[4] == "Dimension") Say("System chat: " + parts[3] + " has the following entity data: \"minecraft:the_nether\"");
                else if (parts[4] == "Rotation") Say("System chat: " + parts[3] + " has the following entity data: [45.0f, 0.0f]");
                else if (parts[4] == "XpLevel") Say("System chat: " + parts[3] + " has the following entity data: 7");
                continue;
            }
        }
    }
}

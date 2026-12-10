// HTTP probe for the post-3.0 features (second backup folder, .mcworld import/export, packs): loads a compiled copy of the panel from a
// fake install (k2\app), makes it listen on a random 127.0.0.x:port (never 19150) and sends requests. Writes only below this folder.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

static partial class ProbeFeatures
{
    const BindingFlags SF = BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public;
    static Type P, DI;
    static IPAddress address;
    static int port;
    static int good, bad;
    static string AppDir, RootDir, BedrockDir, SettingsFile, Work;

    // The fake install must live under a test work folder (marked by .msp-test-work, written by tests\test-paths.ps1)
    // and never under a real server folder.
    static bool InsideTestWork(string dir)
    {
        if (dir.IndexOf("mcserver", StringComparison.OrdinalIgnoreCase) >= 0) return false;
        for (var d = new DirectoryInfo(dir); d != null; d = d.Parent)
            if (File.Exists(Path.Combine(d.FullName, ".msp-test-work"))) return true;
        return false;
    }

    static int Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        var exe = Path.GetFullPath(args[0]);
        AppDir = Path.GetDirectoryName(exe);
        if (!InsideTestWork(AppDir)) { Console.WriteLine("safety: " + AppDir); return 2; }
        RootDir = Path.GetDirectoryName(AppDir);
        BedrockDir = Path.Combine(RootDir, "bedrock");
        Work = Path.Combine(Path.GetDirectoryName(RootDir), Path.GetFileName(RootDir) + "-work");
        if (Directory.Exists(Work)) Directory.Delete(Work, true);
        Directory.CreateDirectory(Work);
        SettingsFile = Path.Combine(AppDir, "management-settings.json");
        Directory.CreateDirectory(Path.Combine(BedrockDir, "worlds"));
        Directory.CreateDirectory(Path.Combine(BedrockDir, "backups"));
        File.WriteAllText(Path.Combine(BedrockDir, "server.properties"), "server-name=Test\r\nlevel-name=Alpha\r\ngamemode=survival\r\ndifficulty=easy\r\n", new UTF8Encoding(false));
        var A = Assembly.LoadFrom(exe);
        P = A.GetType("ServerPanel.Program", true);
        DI = A.GetType("ServerPanel.Listener", true);
        if (!string.Equals((string)P.GetField("AppDir", SF).GetValue(null), AppDir, StringComparison.OrdinalIgnoreCase)) { Console.WriteLine("safety: path"); return 2; }
        InstallFakeFetch();   // the panel update check never reaches GitHub from here
        // Never touch %LOCALAPPDATA% or the Startup folder.
        P.GetField("internetDataDir", SF).SetValue(null, Path.Combine(AppDir, "fake-playit"));
        P.GetField("startupShortcut", SF).SetValue(null, Path.Combine(AppDir, "fake.lnk"));
        InstallFakeFirewall();   // the firewall is never read or changed from here
        InstallFakeDiagnostics();   // the connection check never reads this computer's ports, network, firewall or drives
        SetSyncFolders();   // sync folder detection never reads this computer's registry, drives or profile
        // Cloud backup: tokens and status only below the test folder; the upload worker is never started from here.
        P.GetField("cloudDataDir", SF).SetValue(null, Path.Combine(AppDir, "fake-cloud"));
        P.GetField("cloudWorkerStarter", SF).SetValue(null, (Func<bool>)(() => { cloudStarts++; return true; }));
        Setup();
        foreach (var t in new Action[] { AppWindowBrowserTests, SecondBackupTests, BackupFoldersTests, SyncFolderTests, CloudApiTests, CloudSignInTests, CloudSignInMicrosoftTests, WorldTransferTests, BackupImportTests, PackTests, AppUpdateTests, AutoUpdateTests, StatsApiTests, JavaStatsApiTests, CrashRestartTests, LiveBackupTests, MinimapSettingsTests, MinimapApiTests, World3DSettingsTests, World3DApiTests, World3DAreaApiTests, JavaSettingsTests, JavaEditionApiTests, JavaPropertiesTests, JavaAllowlistTests, JavaWorldsTests, JavaGameplayTests, JavaFirewallTests, JavaGeyserTests, JavaSecondBackupTests, DiagnosticsApiTests, DiagnosticsFixTests })
        {
            try { t(); }
            catch (Exception e) { bad++; Console.WriteLine("EXCEPTION " + e); }
        }
        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }

    static void Setup()
    {
        var rnd = new Random();
        for (int i = 0; i < 20; i++)
        {
            address = IPAddress.Parse("127.0.0." + rnd.Next(40, 250));
            port = rnd.Next(20000, 60000);
            if (port == 19150) continue;
            var d = DI.GetConstructor(new[] { typeof(IPAddress), typeof(IPAddress), typeof(int) }).Invoke(new object[] { address, IPAddress.Parse("127.0.0.1"), port });
            if ((string)DI.GetMethod("Configure").Invoke(d, new object[] { false }) != null) continue;
            var handler = (WaitCallback)Delegate.CreateDelegate(typeof(WaitCallback), P.GetMethod("HandleClient", SF));
            var t = new Thread(() => { try { DI.GetMethod("AcceptLoop").Invoke(d, new object[] { handler }); } catch { } });
            t.IsBackground = true;
            t.Start();
            Console.WriteLine("listener " + address + ":" + port);
            return;
        }
        throw new Exception("could not set up the listener");
    }

    static byte[] SendBytes(byte[] request)
    {
        using (var c = new TcpClient(AddressFamily.InterNetwork))
        {
            c.Connect(address, port);
            c.ReceiveTimeout = 60000;
            var ns = c.GetStream();
            try { ns.Write(request, 0, request.Length); } catch (IOException) { }
            var ms = new MemoryStream();
            var t = new byte[65536];
            int n;
            try { while ((n = ns.Read(t, 0, t.Length)) > 0) ms.Write(t, 0, n); } catch (IOException) { }
            return ms.ToArray();
        }
    }
    static string Send(string request) { return Encoding.UTF8.GetString(SendBytes(Encoding.UTF8.GetBytes(request))); }

    static string Get(string path) { return Send("GET " + path + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"); }
    static string Post(string path, string json)
    {
        return Send("POST " + path + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nX-Panel: 1\r\nContent-Type: application/json\r\nContent-Length: "
            + Encoding.UTF8.GetByteCount(json) + "\r\nConnection: close\r\n\r\n" + json);
    }
    // Binary upload (the body is the file itself); extra: additional header lines ("Name: value\r\n").
    static string Upload(string path, byte[] body, string extra)
    {
        var h = Encoding.ASCII.GetBytes("POST " + path + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\n" + (extra ?? "X-Panel: 1\r\n")
            + "Content-Type: application/octet-stream\r\nContent-Length: " + body.Length + "\r\nConnection: close\r\n\r\n");
        var all = new byte[h.Length + body.Length];
        Buffer.BlockCopy(h, 0, all, 0, h.Length);
        Buffer.BlockCopy(body, 0, all, h.Length, body.Length);
        return Encoding.UTF8.GetString(SendBytes(all));
    }
    static string Body(string y) { int i = y.IndexOf("\r\n\r\n"); return i < 0 ? "" : y.Substring(i + 4); }
    static Dictionary<string, object> J(string y)
    {
        try { return new JavaScriptSerializer().DeserializeObject(Body(y)) as Dictionary<string, object>; }
        catch { return null; }
    }
    static object D(Dictionary<string, object> d, params string[] keys)
    {
        object o = d;
        foreach (var k in keys) { var x = o as Dictionary<string, object>; if (x == null || !x.TryGetValue(k, out o)) return null; }
        return o;
    }
    static void Check(bool condition, string name, object extra)
    {
        if (condition) good++; else bad++;
        Console.WriteLine((condition ? "  ok   " : "  BAD  ") + name + (condition ? "" : "  -> " + (extra is string ? (string)extra : new JavaScriptSerializer().Serialize(extra))));
    }
    static void Equal(object a, object b, string name, object extra) { Check(object.Equals(a, b), name + " [" + a + "]", extra ?? a); }
    static void WriteSettings(string m) { File.WriteAllText(SettingsFile, m, new UTF8Encoding(false)); Thread.Sleep(30); }
    static string ReadSettings() { return File.Exists(SettingsFile) ? File.ReadAllText(SettingsFile) : null; }
    static string Message(string y) { return (string)D(J(y), "message"); }
    static string JsonString(string s) { return new JavaScriptSerializer().Serialize(s); }

    // ================================================================ panel window browser
    static void AppWindowBrowserTests()
    {
        Console.WriteLine("== panel window: browser for the app window");
        var choose = P.GetMethod("ChooseAppBrowser", SF);
        Func<string, string[], string> pick = (progId, installed) => (string)choose.Invoke(null, new object[] { progId,
            new Func<string, string>(exe => installed.Contains(exe) ? @"C:\B\" + exe : null) });
        var all = new[] { "msedge.exe", "chrome.exe", "brave.exe", "vivaldi.exe" };
        Equal(pick("MSEdgeHTM", all), @"C:\B\msedge.exe", "default Edge -> Edge", null);
        Equal(pick("MSEdgeBHTML", all), @"C:\B\msedge.exe", "default Edge Beta -> Edge", null);
        Equal(pick("ChromeHTML", all), @"C:\B\chrome.exe", "default Chrome -> Chrome", null);
        Equal(pick("ChromeBHTML", all), @"C:\B\chrome.exe", "default Chrome Beta -> Chrome", null);
        Equal(pick("BraveHTML", all), @"C:\B\brave.exe", "default Brave -> Brave", null);
        Equal(pick("VivaldiHTM.ABC123", all), @"C:\B\vivaldi.exe", "default Vivaldi -> Vivaldi", null);
        Equal(pick("FirefoxURL-308046B0AF4A39CB", all), @"C:\B\msedge.exe", "default Firefox -> Edge window", null);
        Equal(pick("OperaStable", all), @"C:\B\msedge.exe", "default Opera -> Edge window", null);
        Equal(pick(null, all), @"C:\B\msedge.exe", "no default recorded -> Edge", null);
        Equal(pick("FirefoxURL-1", new[] { "chrome.exe" }), @"C:\B\chrome.exe", "Firefox, no Edge -> Chrome", null);
        Equal(pick("BraveHTML", new[] { "chrome.exe" }), @"C:\B\chrome.exe", "Brave not found -> Chrome (no Edge)", null);
        Equal(pick("ChromeHTML", new[] { "msedge.exe" }), @"C:\B\msedge.exe", "Chrome not found -> Edge", null);
        Equal(pick("FirefoxURL-1", new string[0]), null, "no app-mode browser -> null (page in the default browser)", null);
    }

    // ================================================================ second backup folder
    static void SecondBackupTests()
    {
        Console.WriteLine("== second backup folder: rule (same cases as the PowerShell test)");
        var rule = P.GetMethod("IsValidSecondBackupFolder", SF);
        Func<string, bool> valid = s => (bool)rule.Invoke(null, new object[] { s });
        foreach (var s in new[] { @"D:\Backups", @"D:\Backups\", @"E:\", @"z:\a b\c", @"C:\Data\OneDrive\Minecraft yedek", @"D:\" + new string('a', 197), RootDir + "2\\x", Path.GetDirectoryName(RootDir) })
            Check(valid(s), "rule: valid " + s.Substring(0, Math.Min(40, s.Length)), s);
        foreach (var s in new[] { "", "D:", "D:Backups", @"\\server\share", @"\\?\D:\x", "D:/Backups", @"D:\a\..\b", @"D:\a\.\b", @"D:\a\\b", @"D:\\", @"D:\a.", @"D:\a ", @"D:\a\ b \c ",
            @"D:\CON", @"D:\x\nul.txt", @"D:\a*b", @"D:\a?b", @"D:\a|b", "D:\\a\"b", @"D:\a<b", @"D:\a:b", "D:\\a\tb", @"D:\" + new string('a', 198), @"1:\x", @"relative\path",
            RootDir, RootDir + "\\", RootDir + @"\bedrock\backups", RootDir.ToUpperInvariant() + @"\app", null })
            Check(!valid(s), "rule: invalid \"" + (s ?? "null").Substring(0, Math.Min(40, (s ?? "null").Length)) + "\"", s);

        if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
        Console.WriteLine("== second backup folder: API");
        var y = J(Get("/api/management"));
        Equal(D(y, "values", "secondBackupFolder"), "", "off (empty) by default", y);
        Check(D(J(Get("/api/backups")), "second") == null, "backups: second null while off", null);
        const string invalidTr = "İkinci yedek klasörü, kurulum klasörünün dışında tam bir yol olmalı (örn. D:\\Yedekler); ağ yolları kabul edilmez.";
        Equal(Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":\"\\\\\\\\nas\\\\x\"}}")), invalidTr, "network path rejected (tr)", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":\"yedek\"}}")), invalidTr, "relative path rejected", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":" + JsonString(Path.Combine(BedrockDir, "backups")) + "}}")), invalidTr, "folder inside the install rejected", null);
        Equal(Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":5}}")), "Geçersiz değer.", "number rejected", null);
        var second = Path.Combine(Work, "second");
        Equal(Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":" + JsonString(second) + "}}")),
            "Klasör bulunamadı. Sürücüyü takın ya da klasörü oluşturup yeniden deneyin.", "missing folder rejected at save", null);
        Check(!File.Exists(SettingsFile), "rejected values write no file", ReadSettings());
        Directory.CreateDirectory(second);
        var m = Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":" + JsonString("  " + second + "  ") + "}}"));
        Check(m == "Kaydedildi." || (m ?? "").StartsWith("Kaydedildi. "), "existing folder saved (trimmed)", m);
        Check((ReadSettings() ?? "").Contains("\"SecondBackupFolder\":" + JsonString(second)), "file has SecondBackupFolder", ReadSettings());
        Equal(D(J(Get("/api/management")), "values", "secondBackupFolder"), second, "GET returns the folder", null);

        // Remote devices (phones) may not change it: SaveManagement(g, local: false).
        var g = new Dictionary<string, object>();
        var v = new Dictionary<string, object>();
        v["secondBackupFolder"] = "";
        g["values"] = v;
        var r = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
        Equal(r["message"], "İkinci yedek klasörü yalnızca sunucu bilgisayarından değiştirilebilir.", "phone request refused", r);
        Equal(D(J(Get("/api/management")), "values", "secondBackupFolder"), second, "folder unchanged after the phone request", null);

        Console.WriteLine("== second backup folder: read-only list");
        foreach (var n in new[] { "backup_2026-01-01_10-00-00.zip", "backup_2026-01-02_10-00-00.zip", "backup_manual.zip", "backup_2026-01-03_10-00-00.zip.tmp", "notes.txt" })
            File.WriteAllText(Path.Combine(second, n), "x");
        var s2 = D(J(Get("/api/backups")), "second") as Dictionary<string, object>;
        Check(s2 != null && (bool)s2["available"] && (string)s2["folder"] == Path.Combine(second, "Bedrock"), "backups: second available (its Bedrock\\ subfolder; copies made before 3.4.2 in the folder itself are listed too)", s2);
        var names = s2 == null ? new List<string>() : ((object[])s2["backups"]).Select(o => (string)((Dictionary<string, object>)o)["name"]).ToList();
        Check(names.SequenceEqual(new[] { "backup_2026-01-02_10-00-00.zip", "backup_2026-01-01_10-00-00.zip" }), "backups: only backup_<ts>.zip files, newest first", names);
        var local = ((object[])D(J(Get("/api/backups")), "backups")).Length;
        Equal(local, 0, "local list unchanged (restore stays local)", null);

        // Drive not connected: a drive letter that does not exist; the list answers at once with available = false.
        var used = DriveInfo.GetDrives().Select(x => char.ToUpperInvariant(x.Name[0])).ToList();
        var free = "QRSTUVWXYJKLMNOP".First(c => !used.Contains(c));
        WriteSettings("{\"SecondBackupFolder\":" + JsonString(free + @":\Backups") + "}");
        var sw = System.Diagnostics.Stopwatch.StartNew();
        s2 = D(J(Get("/api/backups")), "second") as Dictionary<string, object>;
        sw.Stop();
        Check(s2 != null && !(bool)s2["available"] && ((object[])s2["backups"]).Length == 0 && sw.ElapsedMilliseconds < 5000, "backups: drive " + free + ": not connected -> available false (" + sw.ElapsedMilliseconds + " ms)", s2);
        WriteSettings("{\"SecondBackupFolder\":" + JsonString(RootDir + @"\bedrock") + "}");
        Equal(D(J(Get("/api/management")), "values", "secondBackupFolder"), "", "invalid value in the file -> off", null);
        m = Message(Post("/api/management", "{\"values\":{\"secondBackupFolder\":\"\"}}"));
        Check(m == "Kaydedildi." || (m ?? "").StartsWith("Kaydedildi. "), "empty saves off", m);
        Check((ReadSettings() ?? "").Contains("\"SecondBackupFolder\":\"\""), "file has SecondBackupFolder \"\"", ReadSettings());
        File.Delete(SettingsFile);
    }

    // ================================================================ several backup folders (BackupFolders, 3.3)
    static void BackupFoldersTests()
    {
        Console.WriteLine("== backup folders: settings and API");
        var saved = ReadSettings();
        try
        {
            var a = Path.Combine(Work, "folders-a");
            var b = Path.Combine(Work, "folders-b");
            Directory.CreateDirectory(a);
            Directory.CreateDirectory(b);
            WriteSettings("{\"Language\":\"en\",\"SecondBackupFolder\":" + JsonString(a) + "}");
            var y = J(Get("/api/management"));
            var list = (object[])D(y, "values", "backupFolders");
            Check(list != null && list.Length == 1 && (string)list[0] == a && (string)D(y, "values", "secondBackupFolder") == a, "a 3.1 SecondBackupFolder becomes the list (migration on read)", y);
            WriteSettings("{\"Language\":\"en\",\"SecondBackupFolder\":" + JsonString(a) + ",\"BackupFolders\":[]}");
            Check(((object[])D(J(Get("/api/management")), "values", "backupFolders")).Length == 0 && (string)D(J(Get("/api/management")), "values", "secondBackupFolder") == "", "BackupFolders [] wins over SecondBackupFolder", null);
            WriteSettings("{\"Language\":\"en\",\"BackupFolders\":[" + JsonString(a) + "," + JsonString(a.ToUpperInvariant() + "\\") + ",5,\"\\\\\\\\nas\\\\x\"," + JsonString(RootDir + "\\bedrock") + "," + JsonString(b) + ",\"D:\\\\a\",\"D:\\\\b\",\"D:\\\\c\",\"D:\\\\d\"]}");
            list = (object[])D(J(Get("/api/management")), "values", "backupFolders");
            Check(list.Cast<string>().SequenceEqual(new[] { a, b, @"D:\a", @"D:\b", @"D:\c" }), "file: invalid entries dropped, duplicates removed, at most 5 (the same rule as common.ps1)", list);

            WriteSettings("{\"Language\":\"en\"}");
            var r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(a) + "," + JsonString(b) + "]}}"));
            Check((bool)D(r, "done"), "two folders saved", r);
            var text = ReadSettings() ?? "";
            Check(text.Contains("\"BackupFolders\":[" + JsonString(a) + "," + JsonString(b) + "]") && text.Contains("\"SecondBackupFolder\":" + JsonString(a)), "file: BackupFolders and the mirrored SecondBackupFolder (first entry, for 3.1)", text);
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(a) + "," + JsonString(a + "\\") + "]}}"));
            Check((bool)D(r, "done") && ((object[])D(J(Get("/api/management")), "values", "backupFolders")).Length == 1, "a duplicate in the request is ignored", r);
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[\"D:\\\\1\",\"D:\\\\2\",\"D:\\\\3\",\"D:\\\\4\",\"D:\\\\5\",\"D:\\\\6\"]}}"));
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("At most 5"), "six folders refused", r);
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(Path.Combine(Work, "folders-missing")) + "]}}"));
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("Folder not found") && !Directory.Exists(Path.Combine(Work, "folders-missing")), "a missing folder is refused and not created", r);
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(RootDir + "\\app") + "]}}"));
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("outside the install folder"), "a folder inside the install is refused", r);
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":\"" + "D:\\\\x" + "\"}}"));
            Check(!(bool)D(r, "done"), "a string instead of a list is refused", r);
            var g = new Dictionary<string, object>();
            var v = new Dictionary<string, object>();
            v["backupFolders"] = new object[0];
            g["values"] = v;
            var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
            Check(!(bool)pr["done"] && ((object[])D(J(Get("/api/management")), "values", "backupFolders")).Length == 1, "phone request refused; the list is unchanged", pr);
            r = J(Post("/api/management", "{\"values\":{\"secondBackupFolder\":" + JsonString(b) + "}}"));
            list = (object[])D(J(Get("/api/management")), "values", "backupFolders");
            Check((bool)D(r, "done") && list.Length == 1 && (string)list[0] == b, "secondBackupFolder (3.1 API) replaces the list with that folder", list);

            Console.WriteLine("== backup folders: read-only lists");
            File.WriteAllText(Path.Combine(a, "backup_2026-01-01_10-00-00.zip"), "x");
            File.WriteAllText(Path.Combine(b, "backup_2026-01-02_10-00-00.zip"), "x");
            File.WriteAllText(Path.Combine(b, "notes.txt"), "x");
            var used = DriveInfo.GetDrives().Select(x => char.ToUpperInvariant(x.Name[0])).ToList();
            var free = "QRSTUVWXYJKLMNOP".First(c => !used.Contains(c));
            WriteSettings("{\"Language\":\"en\",\"BackupFolders\":[" + JsonString(a) + "," + JsonString(free + @":\Backups") + "," + JsonString(b) + "]}");
            var bk = J(Get("/api/backups"));
            var folders = ((object[])D(bk, "folders")).Cast<Dictionary<string, object>>().ToList();
            Check(folders.Count == 3 && (bool)folders[0]["available"] && !(bool)folders[1]["available"] && (bool)folders[2]["available"]
                && ((object[])folders[0]["backups"]).Length == 1 && ((object[])folders[2]["backups"]).Length == 1 && (string)folders[2]["folder"] == Path.Combine(b, "Bedrock"),
                "backups: one list per folder; an unplugged drive is shown as unavailable", folders);
            Check((string)D(bk, "second", "folder") == Path.Combine(a, "Bedrock"), "backups: second = the first folder (compatibility; its Bedrock\\ subfolder)", D(bk, "second"));
        }
        finally
        {
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }

    // Replaces the panel's sync folder detection with a fixed list: each entry { kind, label, root, available }.
    static void SetSyncFolders(params object[][] entries)
    {
        var sf = P.Assembly.GetType("MinecraftServerPanel.Backup.SyncFolder", true);
        var arr = Array.CreateInstance(sf, entries.Length);
        for (int i = 0; i < entries.Length; i++)
        {
            var x = Activator.CreateInstance(sf);
            sf.GetField("Kind").SetValue(x, entries[i][0]);
            sf.GetField("Label").SetValue(x, entries[i][1]);
            sf.GetField("Root").SetValue(x, entries[i][2]);
            sf.GetField("Suggested").SetValue(x, Path.Combine((string)entries[i][2], "Minecraft Server Panel"));
            sf.GetField("Available").SetValue(x, entries[i][3]);
            arr.SetValue(x, i);
        }
        var field = P.GetField("syncFolderDetector", SF);
        var body = System.Linq.Expressions.Expression.Constant(arr, typeof(IEnumerable<>).MakeGenericType(sf));
        field.SetValue(null, System.Linq.Expressions.Expression.Lambda(field.FieldType, body).Compile());
    }

    static int cloudStarts;

    static void CloudApiTests()
    {
        Console.WriteLine("== cloud backup: API (no provider configured in this build, a fake token)");
        var saved = ReadSettings();
        var dir = (string)P.GetField("cloudDataDir", SF).GetValue(null);
        var ts = P.Assembly.GetType("MinecraftServerPanel.Cloud.TokenStore", true);
        var tr = P.Assembly.GetType("MinecraftServerPanel.Cloud.TokenRecord", true);
        bool hostRunning = (bool)P.GetMethod("IsHostRunning", SF).Invoke(null, null);
        // A release build carries real client IDs: these tests are about a build without them, so clear them here.
        var ep = P.Assembly.GetType("MinecraftServerPanel.Cloud.Endpoints", true);
        var idNames = new[] { "GoogleClientId", "MicrosoftClientId" };
        var oldIds = idNames.Select(n => ep.GetField(n).GetValue(null)).ToArray();
        foreach (var n in idNames) ep.GetField(n).SetValue(null, "");
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            foreach (var path in new[] { "/api/cloud/upload-now", "/api/cloud/signin", "/api/cloud/signout", "/oauth/callback", "/api/backup-folders/detect" })
                Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { path }), "server computer only: " + path, null);
            Check(!(bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/cloud" }), "GET /api/cloud is allowed for phones (status only)", null);
            var y = J(Get("/api/cloud"));
            Check(D(y, "providers", "google") != null && !(bool)D(y, "providers", "google", "available") && !(bool)D(y, "providers", "onedrive", "available")
                && !(bool)D(y, "providers", "google", "signedIn") && !(bool)D(y, "providers", "google", "enabled") && (string)D(y, "providers", "onedrive", "state") == "idle",
                "no client ID in this build: both providers unavailable, signed out, idle", y);
            var r = J(Post("/api/management", "{\"values\":{\"cloudGoogleEnabled\":true}}"));
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("Sign in"), "turning an account on without a sign-in is refused", r);
            Check((bool)D(J(Post("/api/cloud/upload-now", "{}")), "done") == false && cloudStarts == 0, "upload now without an account: refused, no worker", null);

            // a token as the sign-in (next commit) stores it: DPAPI file in the fake data folder
            var token = Activator.CreateInstance(tr);
            tr.GetField("RefreshToken").SetValue(token, "REFRESHSECRET-0123456789abcdefghijklmnopqrstuvwxyz");
            tr.GetField("Account").SetValue(token, "player@example.com");
            tr.GetField("Generation").SetValue(token, 1L);
            ts.GetMethod("Save").Invoke(null, new object[] { dir, "google", token });
            r = J(Post("/api/management", "{\"values\":{\"cloudGoogleEnabled\":true}}"));
            Check((bool)D(r, "done") && (ReadSettings() ?? "").Contains("\"CloudGoogleEnabled\":true"), "with a token the account can be turned on", r);
            var local = (Dictionary<string, object>)P.GetMethod("GetCloudInfo", SF).Invoke(null, new object[] { true });
            var phone = (Dictionary<string, object>)P.GetMethod("GetCloudInfo", SF).Invoke(null, new object[] { false });
            var gl = (Dictionary<string, object>)((Dictionary<string, object>)local["providers"])["google"];
            var gp = (Dictionary<string, object>)((Dictionary<string, object>)phone["providers"])["google"];
            Check((bool)gl["signedIn"] && (bool)gl["enabled"] && (string)gl["account"] == "player@example.com", "server computer: signed in, on, account shown", gl);
            Check((bool)gp["signedIn"] && !gp.ContainsKey("account"), "phone: status without the account", gp);
            var text = Get("/api/cloud");
            Check(!text.Contains("REFRESHSECRET") && !File.ReadAllText(Path.Combine(dir, "google.token")).Contains("REFRESHSECRET"), "the token is never in the API answer or in plain text on disk", null);
            var g = new Dictionary<string, object>();
            var v = new Dictionary<string, object>();
            v["cloudGoogleEnabled"] = false;
            g["values"] = v;
            var pr = (Dictionary<string, object>)P.GetMethod("SaveManagement", SF).Invoke(null, new object[] { g, false });
            Check(!(bool)pr["done"] && (ReadSettings() ?? "").Contains("\"CloudGoogleEnabled\":true"), "phone: cannot pause the account", pr);

            // the watchdog tick: starts the worker once when a backup is not uploaded yet
            var backups = Path.Combine(BedrockDir, "backups");
            var backup = Path.Combine(backups, "backup_2031-05-05_10-00-00.zip");
            File.WriteAllText(backup, "zip");
            var tick = P.GetMethod("CloudTick", SF);
            var tickField = P.GetField("cloudTickStarted", SF);
            tickField.SetValue(null, DateTime.MinValue);
            cloudStarts = 0;
            tick.Invoke(null, new object[] { DateTime.UtcNow });
            Check(cloudStarts == (hostRunning ? 0 : 1), hostRunning ? "tick: a server runs on this computer -> no start" : "tick: a backup not uploaded yet -> the worker is started", cloudStarts);
            tick.Invoke(null, new object[] { DateTime.UtcNow });
            Check(cloudStarts == (hostRunning ? 0 : 1), "tick: not started again within a minute", cloudStarts);
            File.WriteAllText(Path.Combine(dir, "status.json"), "{\"targets\":{\"google\":{\"state\":\"waiting\",\"nextRetryUtc\":\"" + DateTime.UtcNow.AddHours(2).ToString("o") + "\"}}}");
            tickField.SetValue(null, DateTime.MinValue);
            tick.Invoke(null, new object[] { DateTime.UtcNow });
            Check(cloudStarts == (hostRunning ? 0 : 1), "tick: a retry two hours away -> not started", cloudStarts);
            r = J(Post("/api/cloud/upload-now", "{}"));
            var status = File.ReadAllText(Path.Combine(dir, "status.json"));
            Check((bool)D(r, "done") && !status.Contains("nextRetryUtc") && cloudStarts == (hostRunning ? 0 : 2), "upload now: the waiting time is cleared and the worker started", r);
            File.Delete(backup);

            r = J(Post("/api/management", "{\"values\":{\"cloudGoogleEnabled\":false}}"));
            y = J(Get("/api/cloud"));
            Check((bool)D(r, "done") && (bool)D(y, "providers", "google", "signedIn") && !(bool)D(y, "providers", "google", "enabled"), "pause: still signed in, not enabled", y);
        }
        finally
        {
            for (int k = 0; k < idNames.Length; k++) ep.GetField(idNames[k]).SetValue(null, oldIds[k]);
            try { ts.GetMethod("Delete").Invoke(null, new object[] { dir, "google" }); } catch { }
            if (File.Exists(Path.Combine(dir, "status.json"))) File.Delete(Path.Combine(dir, "status.json"));
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }

    static string GetPage(string path, out int status)
    {
        var text = Get(path);
        var line = text.Substring(0, Math.Max(0, text.IndexOf("\r\n")));
        status = int.Parse(line.Split(' ')[1]);
        return text;
    }

    static void CloudSignInTests()
    {
        Console.WriteLine("== cloud backup: Google sign-in through the panel (fake Google on 127.0.0.1)");
        var saved = ReadSettings();
        var dir = (string)P.GetField("cloudDataDir", SF).GetValue(null);
        var ep = P.Assembly.GetType("MinecraftServerPanel.Cloud.Endpoints", true);
        var ts = P.Assembly.GetType("MinecraftServerPanel.Cloud.TokenStore", true);
        var names = new[] { "GoogleToken", "GoogleRevoke", "GoogleClientId", "MicrosoftClientId" };
        var old = names.Select(n => ep.GetField(n).GetValue(null)).ToArray();
        var allow = ep.GetField("AllowLoopbackHttpForTests", BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public);
        var opened = new List<string>();
        var opener = P.GetField("cloudBrowserOpener", SF);
        var oldOpener = opener.GetValue(null);
        opener.SetValue(null, (Func<string, bool>)(u => { opened.Add(u); return true; }));
        using (var fake = new FakeHttp())
        {
            try
            {
                WriteSettings("{\"Language\":\"en\"}");
                // start like a build without client IDs (a release build has real ones); restored in finally
                ep.GetField("GoogleClientId").SetValue(null, "");
                ep.GetField("MicrosoftClientId").SetValue(null, "");
                var r = J(Post("/api/cloud/signin", "{\"provider\":\"google\"}"));
                Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("not configured in this build") && opened.Count == 0, "no client ID: sign-in refused (not configured in this build)", r);
                allow.SetValue(null, true);
                ep.GetField("GoogleToken").SetValue(null, fake.Base + "/token");
                ep.GetField("GoogleRevoke").SetValue(null, fake.Base + "/revoke");
                ep.GetField("GoogleClientId").SetValue(null, "test-client.apps.googleusercontent.com");
                fake.Handler = q =>
                {
                    var f = q.Form();
                    if (q.Path == "/token" && f["code"] == "GOODCODE")
                        return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-9\",\"refresh_token\":\"REFRESHSECRET-9\",\"scope\":\"drive.file\",\"id_token\":\"e30." + Convert.ToBase64String(Encoding.UTF8.GetBytes("{\"email\":\"player@example.com\"}")).TrimEnd('=').Replace('+', '-').Replace('/', '_') + ".x\"}");
                    if (q.Path == "/revoke") return FakeResponse.Json(200, "{}");
                    return FakeResponse.Json(400, "{\"error\":\"invalid_grant\"}");
                };
                Check(!(bool)D(J(Post("/api/cloud/signin", "{\"provider\":\"onedrive\"}")), "done"), "OneDrive without a client ID: refused", null);
                Check(!(bool)D(J(Post("/api/cloud/signin", "{\"provider\":\"dropbox\"}")), "done"), "unknown provider: refused", null);

                r = J(Post("/api/cloud/signin", "{\"provider\":\"google\"}"));
                var url = (string)D(r, "authUrl");
                Check((bool)D(r, "done") && opened.Count == 1 && opened[0] == url && url.StartsWith("https://accounts.google.com/"), "sign-in: the Google page is opened in the default browser", r);
                var query = FakeRequest.ParseForm(url.Substring(url.IndexOf('?') + 1));
                var state = query["state"];
                Check(state.Length >= 43 && query["code_challenge"].Length == 43 && !url.Contains("verifier"), "sign-in: random state and an S256 challenge; the verifier stays in the panel", url);
                Check((bool)D(J(Get("/api/cloud")), "signinPending") && (bool)D(J(Get("/api/cloud")), "providers", "google", "signinPending"), "/api/cloud: sign-in pending", null);

                int status;
                var page = GetPage("/oauth/callback?code=GOODCODE&state=wrong" + state.Substring(5), out status);
                Check(status == 400 && page.Contains("no longer valid") && !ts.GetMethod("Exists").Invoke(null, new object[] { dir, "google" }).Equals(true) && fake.Snapshot().Count == 0,
                    "callback with a wrong state: refused, no code exchange", status);
                // the wrong state did not use up the pending sign-in
                page = GetPage("/oauth/callback?code=GOODCODE&state=" + Uri.EscapeDataString(state), out status);
                var exchange = fake.Snapshot().FirstOrDefault(q => q.Path == "/token");
                var verifier = exchange == null ? null : exchange.Form()["code_verifier"];
                string challenge;
                using (var sha = System.Security.Cryptography.SHA256.Create())
                    challenge = Convert.ToBase64String(sha.ComputeHash(Encoding.ASCII.GetBytes(verifier ?? ""))).TrimEnd('=').Replace('+', '-').Replace('/', '_');
                Check(status == 200 && page.Contains("Signed in to Google Drive (player@example.com)") && !page.Contains("<script") && page.Contains("text/html"),
                    "callback: signed in, a page without script", page.Length > 400 ? page.Substring(0, 400) : page);
                Check(verifier != null && challenge == query["code_challenge"] && exchange.Form()["redirect_uri"] == "http://127.0.0.1:19150/oauth/callback", "callback: the code is exchanged with the verifier that matches the challenge", null);
                Check((bool)ts.GetMethod("Exists").Invoke(null, new object[] { dir, "google" }) && (ReadSettings() ?? "").Contains("\"CloudGoogleEnabled\":true"), "callback: token stored (DPAPI) and the account turned on", ReadSettings());
                var info = J(Get("/api/cloud"));
                Check((bool)D(info, "providers", "google", "signedIn") && (string)D(info, "providers", "google", "account") == "player@example.com" && !(bool)D(info, "signinPending"), "/api/cloud: signed in with the account", info);
                page = GetPage("/oauth/callback?code=GOODCODE&state=" + Uri.EscapeDataString(state), out status);
                Check(status == 400 && fake.Snapshot().Count(q => q.Path == "/token") == 1, "callback replay: refused (the state is used once)", status);

                r = J(Post("/api/cloud/signin", "{\"provider\":\"google\"}"));
                state = FakeRequest.ParseForm(((string)D(r, "authUrl")).Split('?')[1])["state"];
                page = GetPage("/oauth/callback?error=access_denied&state=" + Uri.EscapeDataString(state), out status);
                Check(status == 400 && page.Contains("cancelled or refused"), "callback with error=access_denied: a clear page", status);
                r = J(Post("/api/cloud/signin", "{\"provider\":\"google\"}"));
                state = FakeRequest.ParseForm(((string)D(r, "authUrl")).Split('?')[1])["state"];
                page = GetPage("/oauth/callback?code=BADCODE&state=" + Uri.EscapeDataString(state), out status);
                Check(status == 400 && page.Contains("did not accept") && (bool)ts.GetMethod("Exists").Invoke(null, new object[] { dir, "google" }), "a refused code: error page, the earlier sign-in is kept", status);
                r = J(Post("/api/cloud/signin", "{\"provider\":\"google\"}"));
                Check((bool)D(J(Post("/api/cloud/signin/cancel", "{\"provider\":\"google\"}")), "done") && !(bool)D(J(Get("/api/cloud")), "signinPending"), "cancel: no sign-in pending", null);

                fake.Clear();
                r = J(Post("/api/cloud/signout", "{\"provider\":\"google\"}"));
                var revoke = fake.Snapshot().FirstOrDefault(q => q.Path == "/revoke");
                Check((bool)D(r, "done") && (bool)D(r, "revoked") && revoke != null && revoke.Form()["token"] == "REFRESHSECRET-9", "sign-out: the refresh token is revoked at Google", r);
                Check(!(bool)ts.GetMethod("Exists").Invoke(null, new object[] { dir, "google" }) && (ReadSettings() ?? "").Contains("\"CloudGoogleEnabled\":false")
                    && (string)D(J(Get("/api/cloud")), "providers", "google", "state") == "signedOut", "sign-out: token deleted, account off, status signedOut", null);
                Check(!Get("/api/cloud").Contains("SECRET") && !File.ReadAllText(Path.Combine(dir, "status.json")).Contains("SECRET"), "no token in the API or status.json", null);
            }
            finally
            {
                for (int k = 0; k < names.Length; k++) ep.GetField(names[k]).SetValue(null, old[k]);
                allow.SetValue(null, false);
                opener.SetValue(null, oldOpener);
                try { ts.GetMethod("Delete").Invoke(null, new object[] { dir, "google" }); } catch { }
                if (File.Exists(Path.Combine(dir, "status.json"))) File.Delete(Path.Combine(dir, "status.json"));
                if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
                else WriteSettings(saved);
            }
        }
    }

    static void CloudSignInMicrosoftTests()
    {
        Console.WriteLine("== cloud backup: OneDrive sign-in through the panel (fake Microsoft on 127.0.0.1)");
        var saved = ReadSettings();
        var dir = (string)P.GetField("cloudDataDir", SF).GetValue(null);
        var ep = P.Assembly.GetType("MinecraftServerPanel.Cloud.Endpoints", true);
        var ts = P.Assembly.GetType("MinecraftServerPanel.Cloud.TokenStore", true);
        var names = new[] { "MicrosoftToken", "MicrosoftClientId" };
        var old = names.Select(n => ep.GetField(n).GetValue(null)).ToArray();
        var allow = ep.GetField("AllowLoopbackHttpForTests", BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public);
        var opener = P.GetField("cloudBrowserOpener", SF);
        var oldOpener = opener.GetValue(null);
        opener.SetValue(null, (Func<string, bool>)(u => false));   // the browser could not be opened: the link is shown instead
        using (var fake = new FakeHttp())
        {
            try
            {
                WriteSettings("{\"Language\":\"en\"}");
                allow.SetValue(null, true);
                ep.GetField("MicrosoftToken").SetValue(null, fake.Base + "/token");
                ep.GetField("MicrosoftClientId").SetValue(null, "00000000-1111-2222-3333-444444444444");
                fake.Handler = q => q.Form()["code"] == "MSCODE"
                    ? FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-M\",\"refresh_token\":\"REFRESHSECRET-M\",\"id_token\":\"e30." + Convert.ToBase64String(Encoding.UTF8.GetBytes("{\"preferred_username\":\"player@outlook.com\"}")).TrimEnd('=').Replace('+', '-').Replace('/', '_') + ".x\"}")
                    : FakeResponse.Json(400, "{\"error\":\"invalid_grant\"}");
                var r = J(Post("/api/cloud/signin", "{\"provider\":\"onedrive\"}"));
                var url = (string)D(r, "authUrl");
                Check((bool)D(r, "done") && ((string)D(r, "message")).Contains("could not be opened") && url.StartsWith("https://login.microsoftonline.com/common/")
                    && url.Contains(Uri.EscapeDataString("http://localhost:19150/oauth/callback")), "OneDrive sign-in: Microsoft's page with the localhost redirect; the link when no browser opened", r);
                var state = FakeRequest.ParseForm(url.Split('?')[1])["state"];
                int status;
                var page = GetPage("/oauth/callback?code=MSCODE&state=" + Uri.EscapeDataString(state), out status);
                Check(status == 200 && page.Contains("Signed in to OneDrive (player@outlook.com)") && (bool)ts.GetMethod("Exists").Invoke(null, new object[] { dir, "onedrive" })
                    && (ReadSettings() ?? "").Contains("\"CloudOneDriveEnabled\":true"), "callback: OneDrive signed in and turned on", status);
                fake.Clear();
                r = J(Post("/api/cloud/signout", "{\"provider\":\"onedrive\"}"));
                Check((bool)D(r, "done") && !(bool)D(r, "revoked") && ((string)D(r, "message")).Contains("account.live.com/consent/Manage") && fake.Snapshot().Count == 0
                    && !(bool)ts.GetMethod("Exists").Invoke(null, new object[] { dir, "onedrive" }), "sign-out: token deleted; the message tells where to remove the permission", r);
            }
            finally
            {
                for (int k = 0; k < names.Length; k++) ep.GetField(names[k]).SetValue(null, old[k]);
                allow.SetValue(null, false);
                opener.SetValue(null, oldOpener);
                try { ts.GetMethod("Delete").Invoke(null, new object[] { dir, "onedrive" }); } catch { }
                if (File.Exists(Path.Combine(dir, "status.json"))) File.Delete(Path.Combine(dir, "status.json"));
                if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
                else WriteSettings(saved);
            }
        }
    }

    static void SyncFolderTests()
    {
        Console.WriteLine("== backup folders: detected sync folders");
        var saved = ReadSettings();
        try
        {
            var one = Path.Combine(Work, "sync-onedrive");
            var drive = Path.Combine(Work, "sync-gdrive");
            var gone = Path.Combine(Work, "sync-dropbox");
            Directory.CreateDirectory(one);
            Directory.CreateDirectory(drive);
            var used = DriveInfo.GetDrives().Select(x => char.ToUpperInvariant(x.Name[0])).ToList();
            var free = "QRSTUVWXYJKLMNOP".First(c => !used.Contains(c));
            SetSyncFolders(new object[] { "oneDrive", "OneDrive", one, true }, new object[] { "googleDrive", "Google Drive", drive, true },
                new object[] { "dropbox", "Dropbox", gone, false }, new object[] { "iCloud", "iCloud Drive", free + @":\iCloudDrive", false });
            Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/backup-folders/detect" }), "detect is for the server computer only", null);
            WriteSettings("{\"Language\":\"en\",\"BackupFolders\":[" + JsonString(Path.Combine(drive, "Minecraft Server Panel")) + "]}");
            var y = J(Get("/api/backup-folders/detect"));
            var list = ((object[])D(y, "folders")).Cast<Dictionary<string, object>>().ToList();
            Check((bool)D(y, "done") && list.Count == 4 && (string)list[0]["kind"] == "oneDrive" && (string)list[0]["suggested"] == Path.Combine(one, "Minecraft Server Panel")
                && (bool)list[0]["available"] && !(bool)list[0]["chosen"] && (bool)list[1]["chosen"] && !(bool)list[2]["available"] && (string)list[3]["label"] == "iCloud Drive",
                "detect: kind, label, suggested subfolder, available and chosen", y);

            var target = Path.Combine(one, "Minecraft Server Panel");
            var r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(target) + "]}}"));
            Check((bool)D(r, "done") && Directory.Exists(target), "ticking a detected folder creates its Minecraft Server Panel subfolder", r);
            var missing = Path.Combine(gone, "Minecraft Server Panel");
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(missing) + "]}}"));
            Check(!(bool)D(r, "done") && !Directory.Exists(gone), "a detected folder whose sync root is missing is refused and not created", r);
            var other = Path.Combine(one, "Other");
            r = J(Post("/api/management", "{\"values\":{\"backupFolders\":[" + JsonString(other) + "]}}"));
            Check(!(bool)D(r, "done") && !Directory.Exists(other), "only the suggested subfolder may be created; any other missing folder is refused", r);

            P.GetField("syncFolderDetector", SF).SetValue(null, null);
            y = J(Get("/api/backup-folders/detect"));
            Check((bool)D(y, "done") && ((object[])D(y, "folders")).Length == 0, "a failing detection gives an empty list", y);
        }
        finally
        {
            SetSyncFolders();
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }

    // ================================================================ helpers for crafted zips
    // entries: name -> content (null = directory entry). Names are written exactly as given (also unsafe ones).
    static byte[] MakeZip(params KeyValuePair<string, byte[]>[] entries)
    {
        var ms = new MemoryStream();
        using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
            foreach (var e in entries)
            {
                var entry = z.CreateEntry(e.Key);
                if (e.Value != null) using (var s = entry.Open()) s.Write(e.Value, 0, e.Value.Length);
            }
        return ms.ToArray();
    }
    // Hand-written zip (stored, no compression) whose entry names are written byte for byte, including names .NET refuses to create
    // (control characters, '<', ...): how a malicious file would look.
    static byte[] RawZip(params KeyValuePair<string, byte[]>[] entries)
    {
        var ms = new MemoryStream();
        var w = new BinaryWriter(ms);
        var central = new MemoryStream();
        var cw = new BinaryWriter(central);
        foreach (var e in entries)
        {
            var name = Encoding.UTF8.GetBytes(e.Key);
            var data = e.Value ?? new byte[0];
            uint crc = Crc32(data);
            var offset = (uint)ms.Position;
            w.Write(0x04034b50u); w.Write((ushort)20); w.Write((ushort)0x0800); w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)0x21);
            w.Write(crc); w.Write((uint)data.Length); w.Write((uint)data.Length); w.Write((ushort)name.Length); w.Write((ushort)0);
            w.Write(name); w.Write(data);
            cw.Write(0x02014b50u); cw.Write((ushort)20); cw.Write((ushort)20); cw.Write((ushort)0x0800); cw.Write((ushort)0); cw.Write((ushort)0); cw.Write((ushort)0x21);
            cw.Write(crc); cw.Write((uint)data.Length); cw.Write((uint)data.Length); cw.Write((ushort)name.Length); cw.Write((ushort)0); cw.Write((ushort)0);
            cw.Write((ushort)0); cw.Write((ushort)0); cw.Write(0u); cw.Write(offset); cw.Write(name);
        }
        var cdOffset = (uint)ms.Position;
        var cd = central.ToArray();
        w.Write(cd);
        w.Write(0x06054b50u); w.Write((ushort)0); w.Write((ushort)0); w.Write((ushort)entries.Length); w.Write((ushort)entries.Length);
        w.Write((uint)cd.Length); w.Write(cdOffset); w.Write((ushort)0);
        w.Flush();
        return ms.ToArray();
    }
    static uint Crc32(byte[] data)
    {
        uint c = 0xFFFFFFFF;
        foreach (var b in data)
        {
            c ^= b;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320u : c >> 1;
        }
        return ~c;
    }
    static KeyValuePair<string, byte[]> E(string name, string text) { return new KeyValuePair<string, byte[]>(name, text == null ? null : Encoding.UTF8.GetBytes(text)); }
    static KeyValuePair<string, byte[]> E(string name, byte[] data) { return new KeyValuePair<string, byte[]>(name, data); }

    // Simulates a running server for the panel: holds the server manager's lock (Local\MinecraftServerPanel.Host plus the test
    // suffix that the panel under test also uses, MSP_TEST_MUTEX_SUFFIX) for the call.
    // Skipped (returns false) if something else holds it already.
    static bool WithServerRunning(Action a)
    {
        bool created;
        using (var m = new Mutex(true, MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Host"), out created))
        {
            if (!created) { Console.WriteLine("  SKIP server-running checks: the lock exists already"); return false; }
            try { a(); }
            finally { m.ReleaseMutex(); }
        }
        return true;
    }

    // Every file below the fake install and its work folder, relative, sorted (to prove nothing was written outside the new folder).
    static List<string> Tree(string root)
    {
        if (!Directory.Exists(root)) return new List<string>();
        return Directory.GetFileSystemEntries(root, "*", SearchOption.AllDirectories).Select(x => x.Substring(root.Length)).OrderBy(x => x, StringComparer.Ordinal).ToList();
    }
    // Sends the start of a request, then closes the sending side (as if the browser stopped) and reads the answer.
    static string SendHalf(string request)
    {
        using (var c = new TcpClient(AddressFamily.InterNetwork))
        {
            c.Connect(address, port);
            c.ReceiveTimeout = 30000;
            var ns = c.GetStream();
            var b = Encoding.UTF8.GetBytes(request);
            ns.Write(b, 0, b.Length);
            c.Client.Shutdown(SocketShutdown.Send);
            var ms = new MemoryStream();
            var t = new byte[8192];
            int n;
            try { while ((n = ns.Read(t, 0, t.Length)) > 0) ms.Write(t, 0, n); } catch (IOException) { }
            return Encoding.UTF8.GetString(ms.ToArray());
        }
    }
    static string WorldsDir { get { return Path.Combine(BedrockDir, "worlds"); } }
    static string TransferDir { get { return Path.Combine(AppDir, "transfer"); } }
    static bool TransferEmpty() { return !Directory.Exists(TransferDir) || Directory.GetFileSystemEntries(TransferDir).Length == 0; }
    static string Prop(string key)
    {
        foreach (var l in File.ReadAllLines(Path.Combine(BedrockDir, "server.properties")))
            if (l.StartsWith(key + "=")) return l.Substring(key.Length + 1);
        return null;
    }
    static byte[] BodyBytes(byte[] y)
    {
        for (int i = 0; i + 3 < y.Length; i++)
            if (y[i] == 13 && y[i + 1] == 10 && y[i + 2] == 13 && y[i + 3] == 10) { var b = new byte[y.Length - i - 4]; Buffer.BlockCopy(y, i + 4, b, 0, b.Length); return b; }
        return new byte[0];
    }

    // ================================================================ .mcworld import / export
    static void WorldTransferTests()
    {
        Console.WriteLine("== world export");
        var alpha = Path.Combine(WorldsDir, "Alpha");
        Directory.CreateDirectory(Path.Combine(alpha, "db"));
        File.WriteAllText(Path.Combine(alpha, "level.dat"), "LEVEL-ALPHA");
        File.WriteAllText(Path.Combine(alpha, "levelname.txt"), "Alpha World");
        var big = new byte[200000];
        new Random(3).NextBytes(big);
        File.WriteAllBytes(Path.Combine(alpha, "db", "000005.ldb"), big);
        Directory.CreateDirectory(Path.Combine(WorldsDir, "Empty"));

        var y = J(Post("/api/world/export", "{\"folder\":\"Alpha\"}"));
        var token = D(y, "token") as string;
        Check((bool)D(y, "done") && token != null && (string)D(y, "fileName") == "Alpha.mcworld", "export prepared, token + file name", y);
        var raw = SendBytes(Encoding.ASCII.GetBytes("GET /api/world/export/download?token=" + Uri.EscapeDataString(token ?? "") + " HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nConnection: close\r\n\r\n"));
        var head = Encoding.ASCII.GetString(raw, 0, Math.Min(raw.Length, 600));
        Check(head.StartsWith("HTTP/1.1 200") && head.Contains("Content-Disposition: attachment; filename=\"Alpha.mcworld\"") && head.Contains("Content-Type: application/octet-stream"), "download: 200, attachment", head);
        try
        {
            using (var z = new ZipArchive(new MemoryStream(BodyBytes(raw))))
            {
                var names = z.Entries.Select(e => e.FullName).OrderBy(x => x, StringComparer.Ordinal).ToList();
                Check(names.SequenceEqual(new[] { "db/000005.ldb", "level.dat", "levelname.txt" }), "download: .mcworld with level.dat at the top", names);
                var ms = new MemoryStream();
                using (var s = z.GetEntry("db/000005.ldb").Open()) s.CopyTo(ms);
                Check(ms.ToArray().SequenceEqual(big), "download: file contents identical", null);
            }
        }
        catch (Exception e) { Check(false, "download is a zip", e.Message); }
        Check(TransferEmpty(), "export file deleted after the download", Tree(TransferDir));
        var again = Get("/api/world/export/download?token=" + Uri.EscapeDataString(token ?? ""));
        Check(again.StartsWith("HTTP/1.1 404"), "the link works only once", again);
        Check(Get("/api/world/export/download?token=abc").StartsWith("HTTP/1.1 404") && Get("/api/world/export/download").StartsWith("HTTP/1.1 404"), "unknown / missing token -> 404", null);
        Equal(Message(Post("/api/world/export", "{\"folder\":\"..\\\\..\\\\app\"}")), "Dünya bulunamadı.", "export: path outside worlds -> not found", null);
        Equal(Message(Post("/api/world/export", "{\"folder\":\"Nope\"}")), "Dünya bulunamadı.", "export: unknown world", null);
        Equal(Message(Post("/api/world/export", "{\"folder\":\"Empty\"}")), "Bu klasörde bir dünya yok (level.dat bulunamadı).", "export: folder without level.dat", null);
        Check(Send("POST /api/world/export HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nContent-Type: application/json\r\nContent-Length: 18\r\nConnection: close\r\n\r\n{\"folder\":\"Alpha\"}").StartsWith("HTTP/1.1 403"), "export without X-Panel -> 403", null);
        WithServerRunning(() =>
            Equal(Message(Post("/api/world/export", "{\"folder\":\"Alpha\"}")), "Dünyayı dışa aktarmak için önce sunucuyu kapatın.", "export refused while the server runs", null));
        Check(TransferEmpty(), "no export files left", Tree(TransferDir));

        Console.WriteLine("== world import: valid files");
        var level = Encoding.UTF8.GetBytes("LEVEL-IMPORTED");
        var r = J(Upload("/api/world/import", MakeZip(E("level.dat", level), E("levelname.txt", "Beta Dünya"), E("db/", (byte[])null), E("db/1.ldb", "x")), null));
        Check(r != null && (bool)D(r, "done") && (string)D(r, "folder") == "Beta Dunya", "import: new folder from levelname.txt (Turkish letters folded)", r);
        Check(File.ReadAllBytes(Path.Combine(WorldsDir, "Beta Dunya", "level.dat")).SequenceEqual(level) && File.Exists(Path.Combine(WorldsDir, "Beta Dunya", "db", "1.ldb")), "import: files in place", null);
        Equal(Prop("level-name"), "Alpha", "import without the box: level-name unchanged", null);
        r = J(Upload("/api/world/import", MakeZip(E("level.dat", "OTHER"), E("levelname.txt", "Beta Dünya")), null));
        Equal(D(r, "folder"), "Beta Dunya-2", "same name again -> new folder Beta Dunya-2 (never overwritten)", r);
        Check(File.ReadAllBytes(Path.Combine(WorldsDir, "Beta Dunya", "level.dat")).SequenceEqual(level), "the first import is untouched", null);
        r = J(Upload("/api/world/import", MakeZip(E("My World/level.dat", "DEEP"), E("My World/db/a", "a")), null));
        Check((string)D(r, "folder") == "My World" && File.ReadAllText(Path.Combine(WorldsDir, "My World", "level.dat")) == "DEEP" && File.Exists(Path.Combine(WorldsDir, "My World", "db", "a")), "level.dat one folder deep: the folder's contents are imported", r);
        r = J(Upload("/api/world/import?name=" + Uri.EscapeDataString("Ada/../../x"), MakeZip(E("level.dat", "N")), null));
        Equal(D(r, "folder"), "Adax", "name parameter is cleaned (no path characters)", r);

        Console.WriteLine("== world import with activation");
        var propsBefore = File.ReadAllText(Path.Combine(BedrockDir, "server.properties"));
        r = J(Upload("/api/world/import?activate=1", MakeZip(E("level.dat", "ACT"), E("levelname.txt", "Gamma")), null));
        Check((bool)D(r, "done") && (string)D(r, "folder") == "Gamma" && Equals(D(r, "selected"), true), "activate=1: imported and selected", r);
        Equal(Prop("level-name"), "Gamma", "level-name is the new world", null);
        Check(File.Exists(Path.Combine(BedrockDir, "server.properties.bak")) && File.ReadAllText(Path.Combine(BedrockDir, "server.properties.bak")) == propsBefore, "server.properties backed up first (.bak)", null);
        var worldsBefore = Tree(WorldsDir);
        WithServerRunning(() =>
        {
            Equal(Message(Upload("/api/world/import?activate=1", MakeZip(E("level.dat", "R")), null)),
                "Sunucu açıkken içe aktarılan dünya seçilemez. Önce sunucuyu kapatın ya da kutuyu işaretlemeden içe aktarın.", "activate while the server runs -> refused before upload", null);
            r = J(Upload("/api/world/import", MakeZip(E("level.dat", "R"), E("levelname.txt", "Running")), null));
            Check((bool)D(r, "done") && (string)D(r, "folder") == "Running" && Prop("level-name") == "Gamma", "import without the box works while the server runs (new folder only)", r);
        });
        Directory.Delete(Path.Combine(WorldsDir, "Running"), true);
        Check(Tree(WorldsDir).SequenceEqual(worldsBefore), "worlds unchanged by the refused request", null);

        Console.WriteLine("== world import: malicious and invalid files");
        var outside = Tree(RootDir);
        var cases = new List<KeyValuePair<string, byte[]>>
        {
            new KeyValuePair<string, byte[]>("../ traversal", RawZip(E("level.dat", "x"), E("../evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("..\\ traversal", RawZip(E("level.dat", "x"), E("..\\evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("deep ../ traversal", RawZip(E("level.dat", "x"), E("db/../../../evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("absolute /path", RawZip(E("level.dat", "x"), E("/evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("absolute \\path", RawZip(E("level.dat", "x"), E("\\evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("drive letter", RawZip(E("level.dat", "x"), E("C:/evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("drive-relative", RawZip(E("level.dat", "x"), E("C:evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("UNC", RawZip(E("level.dat", "x"), E("\\\\server\\share\\evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("alternate stream", RawZip(E("level.dat", "x"), E("level.dat:evil", "EVIL"))),
            new KeyValuePair<string, byte[]>("device name", RawZip(E("level.dat", "x"), E("db/CON", "EVIL"))),
            new KeyValuePair<string, byte[]>("device name with extension", RawZip(E("level.dat", "x"), E("nul.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("trailing dot", RawZip(E("level.dat", "x"), E("db./a", "EVIL"))),
            new KeyValuePair<string, byte[]>("dot segment", RawZip(E("level.dat", "x"), E("./a", "EVIL"))),
            new KeyValuePair<string, byte[]>("control character", RawZip(E("level.dat", "x"), E("a\u0001b", "EVIL"))),
            new KeyValuePair<string, byte[]>("duplicate (case)", RawZip(E("level.dat", "x"), E("LEVEL.DAT", "EVIL"))),
            new KeyValuePair<string, byte[]>("file and folder with one name", RawZip(E("level.dat", "x"), E("db", "f"), E("db/", (byte[])null))),
        };
        foreach (var c in cases)
        {
            r = J(Upload("/api/world/import", c.Value, null));
            var msg = (string)D(r, "message") ?? "";
            Check(r != null && !(bool)D(r, "done") && msg.StartsWith("Dosyada "), "rejected: " + c.Key + " (" + msg + ")", r);
        }
        r = J(Upload("/api/world/import", MakeZip(E("db/a", "x"), E("readme.txt", "x")), null));
        Equal(D(r, "message"), "Bu bir Minecraft dünyası değil: level.dat dosyanın en üstünde ya da tek bir klasörün içinde olmalı.", "no level.dat -> rejected", r);
        r = J(Upload("/api/world/import", MakeZip(E("a/level.dat", "x"), E("b/level.dat", "x")), null));
        Equal(D(r, "message"), "Bu bir Minecraft dünyası değil: level.dat dosyanın en üstünde ya da tek bir klasörün içinde olmalı.", "two candidate folders -> rejected", r);
        r = J(Upload("/api/world/import", MakeZip(E("x/y/level.dat", "x")), null));
        Check(!(bool)D(r, "done"), "level.dat two folders deep -> rejected", r);
        Equal(Message(Upload("/api/world/import", Encoding.ASCII.GetBytes("this is not a zip file"), null)), "Dosya geçerli bir .mcworld dosyası değil (zip olarak açılamadı).", "not a zip -> rejected", null);
        Equal(Message(Upload("/api/world/import", new byte[0], null)), "Dosya boş.", "empty body -> rejected", null);
        // A declared size above the limit is refused before any of the body is read.
        var hugeHead = Send("POST /api/world/import HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nX-Panel: 1\r\nContent-Length: 5000000000\r\nConnection: close\r\n\r\nPK");
        Equal(Message(hugeHead), "Dosya çok büyük (en fazla 1024 MB).", "declared 5 GB -> too large, refused at once", hugeHead);
        // A body shorter than declared (the sender stops half-way) leaves nothing behind.
        Equal(Message(SendHalf("POST /api/world/import HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nX-Panel: 1\r\nContent-Length: 100000\r\nConnection: close\r\n\r\nPK")),
            "Yükleme yarıda kaldı; yeniden deneyin.", "upload cut short -> interrupted", null);
        Check(Tree(RootDir).SequenceEqual(outside), "nothing was written anywhere by the rejected files (no evil.txt, no new folder, no temp files)", Tree(RootDir).Except(outside));
        Check(!Directory.GetFiles(Path.GetDirectoryName(RootDir), "evil.txt", SearchOption.AllDirectories).Any() && !File.Exists(@"C:\evil.txt"), "no evil.txt above the install", null);

        Console.WriteLine("== upload rules: X-Panel, Origin");
        var good = MakeZip(E("level.dat", "x"));
        Check(Upload("/api/world/import", good, "").StartsWith("HTTP/1.1 403"), "upload without X-Panel -> 403", null);
        Check(Upload("/api/world/import", good, "X-Panel: 1\r\nOrigin: http://evil.example\r\n").StartsWith("HTTP/1.1 403"), "upload with a foreign Origin -> 403", null);
        Check(Send("POST /api/world/import HTTP/1.1\r\nHost: evil.example:19150\r\nX-Panel: 1\r\nContent-Length: 1\r\nConnection: close\r\n\r\nx").StartsWith("HTTP/1.1 403"), "upload to a foreign Host -> 403", null);
        Check(Tree(RootDir).SequenceEqual(outside), "refused uploads write nothing", null);
        Check(TransferEmpty(), "transfer folder empty after all imports", Tree(TransferDir));
        // The regular 64 KB limit still applies to every other POST.
        var bigJson = "{\"command\":\"" + new string('a', 70000) + "\"}";
        Check(Post("/api/command", bigJson) == "", "other POSTs: body over 64 KB still refused (connection closed)", null);
        // Restore the selected world for the pack tests.
        File.WriteAllText(Path.Combine(BedrockDir, "server.properties"), propsBefore.Replace("level-name=Gamma", "level-name=Alpha"));
    }
    // ================================================================ backup import ("Restore from a file…")
    // A zip whose entries all carry the given time (zip times have 2-second steps).
    static byte[] MakeZipAt(DateTime time, params KeyValuePair<string, byte[]>[] entries)
    {
        var ms = new MemoryStream();
        using (var z = new ZipArchive(ms, ZipArchiveMode.Create, true))
            foreach (var e in entries)
            {
                var entry = z.CreateEntry(e.Key);
                entry.LastWriteTime = new DateTimeOffset(time);
                if (e.Value != null) using (var s = entry.Open()) s.Write(e.Value, 0, e.Value.Length);
            }
        return ms.ToArray();
    }
    static readonly byte[] BedrockLevel = { 0x0A, 0, 0, 0, 0x20, 0, 0, 0, 0x0A, 0, 0 };   // Bedrock level.dat: version + length, not compressed
    static readonly byte[] JavaLevel = { 0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 0 };              // Java level.dat: gzip
    static byte[] BedrockBackup(string world, string marker)
    {
        return MakeZip(E("worlds/" + world + "/level.dat", BedrockLevel), E("worlds/" + world + "/db/000001.ldb", marker), E("worlds/" + world + "/levelname.txt", world),
            E("server.properties", "level-name=" + world + "\r\n"), E("allowlist.json", "[]"), E("permissions.json", "[]"));
    }
    static string ImportBackupUpload(string fileName, byte[] zip) { return Upload("/api/backup/import" + (fileName == null ? "" : "?file=" + Uri.EscapeDataString(fileName)), zip, null); }
    static string BackupsFolder { get { return Path.Combine(BedrockDir, "backups"); } }

    static void BackupImportTests()
    {
        Console.WriteLine("== backup import: valid backups");
        var saved = ReadSettings();
        var importedList = Path.Combine(AppDir, "imported-backups.txt");
        try
        {
            WriteSettings("{}");
            foreach (var f in Directory.GetFiles(BackupsFolder)) File.Delete(f);
            Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/backup/import" }), "server computer only: /api/backup/import", null);
            Check(!(bool)P.GetMethod("IsBedrockOnly", SF).Invoke(null, new object[] { "POST", "/api/backup/import" }), "works for both server types", null);

            var zipA = BedrockBackup("Alpha", "A1");
            var r = J(ImportBackupUpload("backup_2026-03-04_05-06-07 (1).zip", zipA));
            Check(r != null && (bool)D(r, "done") && (string)D(r, "name") == "backup_2026-03-04_05-06-07.zip" && (string)D(r, "date") == "2026-03-04T05:06:07"
                && (string)D(r, "message") == "Yedek listeye eklendi." && Equals(D(r, "existing"), false), "added: the name keeps the date of the original file name (browser copy suffix ignored)", r);
            var path = Path.Combine(BackupsFolder, "backup_2026-03-04_05-06-07.zip");
            Check(File.Exists(path) && File.ReadAllBytes(path).SequenceEqual(zipA) && File.GetLastWriteTime(path) == new DateTime(2026, 3, 4, 5, 6, 7), "file in the backups folder, unchanged, dated like its name", File.Exists(path) ? File.GetLastWriteTime(path).ToString("s") : "missing");
            var worlds = D(r, "worlds") as object[];
            Check(worlds != null && worlds.Length == 1 && (string)worlds[0] == "Alpha" && (string)D(r, "activeWorld") == "Alpha", "answer: worlds and the world selected at the time (for the restore chooser)", r);
            var list = ((object[])D(J(Get("/api/backups")), "backups")).Cast<Dictionary<string, object>>().ToList();
            Check(list.Count == 1 && (string)list[0]["name"] == "backup_2026-03-04_05-06-07.zip" && (string)list[0]["date"] == "2026-03-04T05:06:07" && ((object[])list[0]["worlds"]).Length == 1,
                "listed by /api/backups with its original date and worlds", list);
            Check(File.Exists(importedList) && File.ReadAllText(importedList).Contains("bedrock/backup_2026-03-04_05-06-07.zip"), "remembered as imported (the cloud upload skips it)", File.Exists(importedList) ? File.ReadAllText(importedList) : null);

            r = J(ImportBackupUpload("backup_2026-03-04_05-06-07.zip", zipA));
            Check((bool)D(r, "done") && Equals(D(r, "existing"), true) && (string)D(r, "name") == "backup_2026-03-04_05-06-07.zip" && (string)D(r, "message") == "Bu yedek zaten listede."
                && Directory.GetFiles(BackupsFolder).Length == 1, "identical file again: no new file, the listed one is returned", r);
            var zipB = BedrockBackup("Alpha", "B2");
            r = J(ImportBackupUpload("backup_2026-03-04_05-06-07.zip", zipB));
            Check((bool)D(r, "done") && (string)D(r, "name") == "backup_2026-03-04_05-06-08.zip" && File.ReadAllBytes(path).SequenceEqual(zipA)
                && File.ReadAllBytes(Path.Combine(BackupsFolder, "backup_2026-03-04_05-06-08.zip")).SequenceEqual(zipB), "same name, other contents: one second later, the existing file untouched", r);
            r = J(ImportBackupUpload("yedek_2025-01-02_03-04-05.zip", BedrockBackup("Old", "C")));
            Equal(D(r, "name"), "backup_2025-01-02_03-04-05.zip", "an old yedek_<date>.zip name keeps its date", r);

            var entryTime = new DateTime(2025, 7, 8, 9, 10, 12);
            r = J(ImportBackupUpload("my backup.zip", MakeZipAt(entryTime, E("worlds/Beta/level.dat", BedrockLevel), E("worlds/Beta/db/x", "x"))));
            Check((bool)D(r, "done") && (string)D(r, "name") == "backup_2025-07-08_09-10-12.zip" && D(r, "activeWorld") == null, "no date in the name: the newest entry time", r);
            r = J(ImportBackupUpload(null, MakeZipAt(new DateTime(2099, 1, 1, 0, 0, 0), E("worlds/Gamma/level.dat", BedrockLevel))));
            var name = (string)D(r, "name") ?? "";
            DateTime t;
            Check((bool)D(r, "done") && DateTime.TryParseExact(name.Replace("backup_", "").Replace(".zip", ""), "yyyy-MM-dd_HH-mm-ss", System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.None, out t)
                && Math.Abs((t - DateTime.Now).TotalMinutes) < 2, "entry times in the future: now", r);
            // Java's usercache.json directly in worlds/ and backup-info.json are part of a real backup.
            r = J(ImportBackupUpload("backup_2026-05-01_00-00-00.zip", MakeZip(E("worlds/Delta/level.dat", BedrockLevel), E("worlds/readme.txt", "x"), E("backup-info.json", "{}"), E("worlds/", (byte[])null))));
            Check((bool)D(r, "done"), "backup-info.json and files directly in worlds/ are accepted", r);
            WithServerRunning(() =>
            {
                r = J(ImportBackupUpload("backup_2026-05-02_00-00-00.zip", BedrockBackup("Run", "R")));
                Check((bool)D(r, "done"), "import works while the server runs (only restoring needs it stopped)", r);
            });
            Equal(Message(Post("/api/backup/restore", "{\"name\":\"backup_2026-03-04_05-06-07.zip\",\"world\":\"Alpha\"}")), "Geri yükleme betiği (restore.ps1) bulunamadı.",
                "the imported backup goes through the usual restore checks (this fake install has no restore.ps1)", null);

            Console.WriteLine("== backup import: rejected files");
            var before = Tree(RootDir);
            Equal(Message(ImportBackupUpload("backup_2026-06-01_00-00-00.zip", MakeZip(E("worlds/A/level.dat", BedrockLevel), E("readme.txt", "x")))),
                "Bu bir panel yedeği değil (beklenmeyen dosya: readme.txt).", "unexpected top-level file -> rejected", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("level.dat", BedrockLevel), E("db/1.ldb", "x")))),
                "Bu bir panel yedeği değil (beklenmeyen dosya: level.dat).", "a .mcworld is not a backup", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/A/db/1.ldb", "x"), E("server.properties", "x")))),
                "Bu yedekte geri yüklenebilecek bir dünya yok (worlds/<dünya>/level.dat bulunamadı).", "no level.dat -> rejected", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/world/level.dat", JavaLevel)))),
                "Bu bir Java sunucusu yedeği; Java sunucusuna geçince geri yükleyebilirsiniz.", "a Java world (gzip level.dat) on the Bedrock server -> rejected", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/A/level.dat", BedrockLevel), E("whitelist.json", "[]")))),
                "Bu dosyada hem Bedrock hem Java sunucusu dosyaları var; panel yedeği değil.", "Bedrock world with Java settings -> mixed, rejected", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/A/level.dat", JavaLevel), E("whitelist.json", "[]"), E("config/paper-global.yml", "x")))),
                "Bu bir Java sunucusu yedeği; Java sunucusuna geçince geri yükleyebilirsiniz.", "Java settings files -> rejected on Bedrock", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/A/level.dat", BedrockLevel), E("config/x.txt", "x")))),
                "Bu bir panel yedeği değil (beklenmeyen dosya: config/x.txt).", "config/ with something other than .yml -> rejected", null);
            var r2 = J(ImportBackupUpload(null, RawZip(E("worlds/A/level.dat", "x"), E("worlds/A/../../../evil.txt", "EVIL"))));
            Check(r2 != null && !(bool)D(r2, "done") && ((string)D(r2, "message") ?? "").StartsWith("Dosyada "), "zip-slip entry -> rejected", r2);
            r2 = J(ImportBackupUpload(null, RawZip(E("worlds/A/level.dat", "x"), E("C:/evil.txt", "EVIL"))));
            Check(r2 != null && !(bool)D(r2, "done") && ((string)D(r2, "message") ?? "").StartsWith("Dosyada "), "drive letter entry -> rejected", r2);
            Equal(Message(ImportBackupUpload(null, Encoding.ASCII.GetBytes("this is not a zip file"))), "Dosya geçerli bir yedek dosyası değil (zip olarak açılamadı).", "not a zip -> rejected", null);
            Equal(Message(ImportBackupUpload(null, new byte[0])), "Dosya boş.", "empty body -> rejected", null);
            var hugeHead = Send("POST /api/backup/import HTTP/1.1\r\nHost: 127.0.0.1:19150\r\nX-Panel: 1\r\nContent-Length: 5000000000\r\nConnection: close\r\n\r\nPK");
            Equal(Message(hugeHead), "Dosya çok büyük (en fazla 4096 MB).", "declared 5 GB -> too large, refused at once", hugeHead);
            Check(Upload("/api/backup/import", zipA, "").StartsWith("HTTP/1.1 403"), "no X-Panel -> 403", null);
            Check(Upload("/api/backup/import", zipA, "X-Panel: 1\r\nOrigin: http://evil.example\r\n").StartsWith("HTTP/1.1 403"), "foreign Origin -> 403", null);
            Check(Tree(RootDir).SequenceEqual(before), "rejected files write nothing (no new backup, no temp file, no evil.txt)", Tree(RootDir).Except(before));
            Check(TransferEmpty(), "transfer folder empty", Tree(TransferDir));
            WriteSettings("{\"Language\":\"en\"}");
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/A/level.dat", BedrockLevel), E("notes.txt", "x")))), "This is not a panel backup (unexpected file: notes.txt).", "message in English", null);
            Equal(Message(ImportBackupUpload(null, MakeZip(E("worlds/world/level.dat", JavaLevel)))), "This is a Java server backup; switch to the Java server to restore it.", "edition message in English", null);
        }
        finally
        {
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            foreach (var f in Directory.GetFiles(BackupsFolder)) File.Delete(f);
            if (File.Exists(importedList)) File.Delete(importedList);
        }
    }

    // ================================================================ packs (.mcpack / .mcaddon)
    static string Manifest(string name, string uuid, string version, string moduleType)
    {
        return "{\"format_version\":2,\"header\":{\"name\":" + JsonString(name) + ",\"description\":\"d\",\"uuid\":\"" + uuid + "\",\"version\":" + version
            + ",\"min_engine_version\":[1,20,0]},\"modules\":[{\"type\":\"" + moduleType + "\",\"uuid\":\"" + Guid.NewGuid() + "\",\"version\":[1,0,0]}]}";
    }
    static string PacksDir(string type) { return Path.Combine(BedrockDir, type == "behavior" ? "behavior_packs" : "resource_packs"); }
    static string WorldPacks(string world, string type) { return Path.Combine(WorldsDir, world, type == "behavior" ? "world_behavior_packs.json" : "world_resource_packs.json"); }
    static object[] ReadArray(string path)
    {
        try { return new JavaScriptSerializer().DeserializeObject(File.ReadAllText(path)) as object[]; }
        catch { return null; }
    }
    static int CountId(string path, string uuid)
    {
        var a = ReadArray(path);
        return a == null ? -1 : a.Count(o => string.Equals((string)D(o as Dictionary<string, object>, "pack_id"), uuid, StringComparison.OrdinalIgnoreCase));
    }
    static Dictionary<string, object> PackRow(Dictionary<string, object> list, string uuid)
    {
        var a = D(list, "packs") as object[];
        return a == null ? null : a.Select(o => o as Dictionary<string, object>).FirstOrDefault(o => (string)o["uuid"] == uuid);
    }
    static string InstalledFolder(string uuid)
    {
        var p = PackRow(J(Get("/api/packs")), uuid);
        return p == null ? null : (string)p["folder"];
    }

    static void PackTests()
    {
        const string U1 = "11111111-1111-4111-8111-111111111111";   // resource pack
        const string U2 = "22222222-2222-4222-8222-222222222222";   // behavior pack of the add-on
        const string U3 = "33333333-3333-4333-8333-333333333333";   // resource pack of the add-on
        const string U4 = "44444444-4444-4444-8444-444444444444";   // nested .mcpack
        const string U9 = "99999999-9999-4999-8999-999999999999";   // pack put there by hand (not by the panel)
        var props = File.ReadAllText(Path.Combine(BedrockDir, "server.properties"));
        Check(props.Contains("level-name=Alpha"), "packs: world Alpha selected", props);
        var alpha = Path.Combine(WorldsDir, "Alpha");
        // A world list that already has someone else's pack: it must be kept.
        File.WriteAllText(WorldPacks("Alpha", "resource"), "[{\"pack_id\":\"" + U9 + "\",\"version\":[2,0,0]}]");
        var originalList = File.ReadAllText(WorldPacks("Alpha", "resource"));
        var vanilla = Path.Combine(PacksDir("resource"), "vanilla_x");
        Directory.CreateDirectory(vanilla);
        File.WriteAllText(Path.Combine(vanilla, "manifest.json"), Manifest("Hand made", U9, "[2,0,0]", "resources"));

        Console.WriteLine("== packs: .mcpack");
        var r = J(Upload("/api/packs/upload?file=cool.mcpack", MakeZip(E("manifest.json", Manifest("Cool RP", U1, "[1,0,0]", "resources")), E("textures/a.png", "png"), E("pack_icon.png", "i")), null));
        Check(r != null && (bool)D(r, "done") && Equals(D(r, "installed"), 1), "mcpack installed: " + D(r, "message"), r);
        var folder = InstalledFolder(U1);
        Check(folder != null && folder.StartsWith("msp_Cool_RP_11111111") && File.Exists(Path.Combine(PacksDir("resource"), folder, "textures", "a.png")), "installed into resource_packs\\" + folder, folder);
        Equal(CountId(WorldPacks("Alpha", "resource"), U1), 1, "enabled for the selected world", File.ReadAllText(WorldPacks("Alpha", "resource")));
        Equal(CountId(WorldPacks("Alpha", "resource"), U9), 1, "the other pack in the world list is kept", null);
        Check(File.Exists(WorldPacks("Alpha", "resource") + ".bak") && File.ReadAllText(WorldPacks("Alpha", "resource") + ".bak") == originalList, "world list backed up before the edit (.bak)", null);
        var a = ReadArray(WorldPacks("Alpha", "resource"));
        var entry = a.Select(o => o as Dictionary<string, object>).First(o => (string)o["pack_id"] == U1);
        Check(((object[])entry["version"]).Select(Convert.ToInt32).SequenceEqual(new[] { 1, 0, 0 }), "entry has the version [1,0,0]", entry);
        var list = J(Get("/api/packs"));
        var row = PackRow(list, U1);
        Check(row != null && (bool)row["enabled"] && (string)row["type"] == "resource" && (string)row["name"] == "Cool RP" && (string)row["version"] == "1.0.0", "GET /api/packs: listed, enabled", list);
        var others = D(list, "others") as object[];
        Check(others != null && others.Length == 1 && (string)((Dictionary<string, object>)others[0])["uuid"] == U9, "GET /api/packs: the hand-made pack is listed read-only under others", others);

        Console.WriteLine("== packs: same pack again, other version, foreign uuid");
        r = J(Upload("/api/packs/upload?file=cool.mcpack", MakeZip(E("manifest.json", Manifest("Cool RP", U1, "[1,0,0]", "resources"))), null));
        Check((bool)D(r, "done") && Equals(D(r, "installed"), 0) && Equals(D(r, "already"), 1), "same uuid + version: already installed (" + D(r, "message") + ")", r);
        Equal(CountId(WorldPacks("Alpha", "resource"), U1), 1, "no duplicate entry in the world list", null);
        Equal(Directory.GetDirectories(PacksDir("resource")).Length, 2, "no second folder", Directory.GetDirectories(PacksDir("resource")));
        r = J(Upload("/api/packs/upload", MakeZip(E("manifest.json", Manifest("Cool RP", U1, "[1,1,0]", "resources"))), null));
        Equal(D(r, "message"), "\"Cool RP\" başka bir sürümle zaten kurulu; önce onu kaldırın.", "same uuid, other version -> refused", r);
        r = J(Upload("/api/packs/upload", MakeZip(E("manifest.json", Manifest("Copy", U9, "[2,0,0]", "resources"))), null));
        Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("panelden kurulmamış"), "uuid of a pack placed by hand -> refused", r);
        Check(File.Exists(Path.Combine(vanilla, "manifest.json")) && File.ReadAllText(Path.Combine(vanilla, "manifest.json")).Contains("Hand made"), "the hand-made pack folder is untouched", null);

        Console.WriteLine("== packs: .mcaddon (folders and nested .mcpack)");
        var nested = MakeZip(E("manifest.json", Manifest("Nested RP", U4, "\"1.2.3\"", "resources")), E("texts/en_US.lang", "x"));
        r = J(Upload("/api/packs/upload?file=addon.mcaddon", MakeZip(
            E("Addon BP/manifest.json", Manifest("pack.name", U2, "[1,0,0]", "data")), E("Addon BP/entities/a.json", "{}"),
            E("Addon RP/manifest.json", Manifest("Addon RP", U3, "[1,0,0]", "resources")), E("Addon RP/subpacks/low/manifest.json", "{not a pack root}"),
            E("extra.mcpack", nested)), null));
        Check(r != null && (bool)D(r, "done") && Equals(D(r, "installed"), 3), "mcaddon: 3 packs installed (" + D(r, "message") + ")", r);
        var bp = InstalledFolder(U2);
        Check(bp != null && bp.StartsWith("msp_Addon_BP_22222222") && File.Exists(Path.Combine(PacksDir("behavior"), bp, "entities", "a.json")), "behavior pack into behavior_packs (name from the folder for a 'pack.name' key)", bp);
        Check(File.Exists(Path.Combine(PacksDir("resource"), InstalledFolder(U3) ?? "-", "subpacks", "low", "manifest.json")), "a manifest inside a pack folder stays part of that pack", null);
        var nf = InstalledFolder(U4);
        Check(nf != null && File.Exists(Path.Combine(PacksDir("resource"), nf, "texts", "en_US.lang")), "nested .mcpack installed", nf);
        Equal(CountId(WorldPacks("Alpha", "behavior"), U2), 1, "world_behavior_packs.json created with the behavior pack", null);
        Check(CountId(WorldPacks("Alpha", "resource"), U3) == 1 && CountId(WorldPacks("Alpha", "resource"), U4) == 1, "both resource packs enabled", null);
        Check(((object[])D(ReadArray(WorldPacks("Alpha", "resource")).Select(o => o as Dictionary<string, object>).First(o => (string)o["pack_id"] == U4), "version")).Select(Convert.ToInt32).SequenceEqual(new[] { 1, 2, 3 }), "version \"1.2.3\" written as [1,2,3]", null);

        Console.WriteLine("== packs: invalid and malicious files (nothing installed)");
        var before = Tree(RootDir);
        var bad = new List<KeyValuePair<string, byte[]>>
        {
            new KeyValuePair<string, byte[]>("no manifest", MakeZip(E("textures/a.png", "x"))),
            new KeyValuePair<string, byte[]>("invalid JSON", MakeZip(E("manifest.json", "{\"header\":"))),
            new KeyValuePair<string, byte[]>("no uuid", MakeZip(E("manifest.json", "{\"header\":{\"name\":\"x\",\"version\":[1,0,0]},\"modules\":[{\"type\":\"resources\"}]}"))),
            new KeyValuePair<string, byte[]>("bad uuid", MakeZip(E("manifest.json", Manifest("x", "not-a-uuid", "[1,0,0]", "resources")))),
            new KeyValuePair<string, byte[]>("bad version", MakeZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0]", "resources")))),
            new KeyValuePair<string, byte[]>("negative version", MakeZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,-1,0]", "resources")))),
            new KeyValuePair<string, byte[]>("skin pack", MakeZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "skin_pack")))),
            new KeyValuePair<string, byte[]>("resources + data", MakeZip(E("manifest.json", "{\"header\":{\"name\":\"x\",\"uuid\":\"" + Guid.NewGuid() + "\",\"version\":[1,0,0]},\"modules\":[{\"type\":\"resources\"},{\"type\":\"data\"}]}"))),
            new KeyValuePair<string, byte[]>("two packs, one invalid (all or nothing)", MakeZip(E("A/manifest.json", Manifest("Good", Guid.NewGuid().ToString(), "[1,0,0]", "resources")), E("B/manifest.json", "{}"))),
            new KeyValuePair<string, byte[]>("two packs with one uuid", MakeZip(E("A/manifest.json", Manifest("A", "55555555-5555-4555-8555-555555555555", "[1,0,0]", "resources")), E("B/manifest.json", Manifest("B", "55555555-5555-4555-8555-555555555555", "[1,0,0]", "data")))),
            new KeyValuePair<string, byte[]>("../ traversal", RawZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "resources")), E("../../evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("absolute path", RawZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "resources")), E("C:/evil.txt", "EVIL"))),
            new KeyValuePair<string, byte[]>("nested .mcpack with traversal", MakeZip(E("in.mcpack", RawZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "resources")), E("../evil.txt", "EVIL"))))),
            new KeyValuePair<string, byte[]>("nested file that is not a zip", MakeZip(E("in.mcpack", "nope"))),
            new KeyValuePair<string, byte[]>("nested .mcpack with a control character", MakeZip(E("in.mcpack", RawZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "resources")), E("a\u0001b", "x"))))),
            new KeyValuePair<string, byte[]>("not a zip", Encoding.ASCII.GetBytes("plain text")),
        };
        foreach (var c in bad)
        {
            r = J(Upload("/api/packs/upload", c.Value, null));
            Check(r != null && !(bool)D(r, "done"), "rejected: " + c.Key + " (" + D(r, "message") + ")", r);
        }
        Check(Tree(RootDir).SequenceEqual(before), "rejected files changed nothing (no folder, no world list, no evil.txt, no temp files)", Tree(RootDir).Except(before));
        Check(TransferEmpty(), "transfer folder empty", Tree(TransferDir));
        Check(Upload("/api/packs/upload", MakeZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "resources"))), "").StartsWith("HTTP/1.1 403"), "upload without X-Panel -> 403", null);

        Console.WriteLine("== packs: world list that is not valid JSON is never overwritten");
        Directory.CreateDirectory(Path.Combine(WorldsDir, "Gamma"));
        File.WriteAllText(Path.Combine(WorldsDir, "Gamma", "level.dat"), "g");
        File.WriteAllText(WorldPacks("Gamma", "resource"), "{broken");
        r = J(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"Gamma\",\"enabled\":true}"));
        Equal(D(r, "message"), "world_resource_packs.json geçersiz; değiştirilmedi.", "enable on a broken list -> refused", r);
        Equal(File.ReadAllText(WorldPacks("Gamma", "resource")), "{broken", "the broken file is unchanged", null);
        File.Delete(WorldPacks("Gamma", "resource"));

        Console.WriteLine("== packs: enable / disable");
        r = J(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"Gamma\",\"enabled\":true}"));
        Check((bool)D(r, "done") && CountId(WorldPacks("Gamma", "resource"), U1) == 1, "enabled in another world (file created)", r);
        Check((bool)D(PackRow(J(Get("/api/packs?world=Gamma")), U1), "enabled") && !(bool)D(PackRow(J(Get("/api/packs?world=Gamma")), U3), "enabled"), "GET /api/packs?world=Gamma: per-world state", null);
        r = J(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"Alpha\",\"enabled\":false}"));
        Check((bool)D(r, "done") && CountId(WorldPacks("Alpha", "resource"), U1) == 0 && CountId(WorldPacks("Alpha", "resource"), U9) == 1, "disabled in Alpha; the other entry kept", r);
        Check(Directory.Exists(Path.Combine(PacksDir("resource"), folder)), "disabling keeps the installed folder", null);
        r = J(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"Alpha\",\"enabled\":true}"));
        Equal(CountId(WorldPacks("Alpha", "resource"), U1), 1, "enabled again", r);
        Equal(Message(Post("/api/packs/enable", "{\"uuid\":\"" + U9 + "\",\"world\":\"Alpha\",\"enabled\":false}")), "Paket bulunamadı.", "a pack not installed by the panel can't be changed", null);
        Equal(Message(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"..\",\"enabled\":true}")), "Dünya bulunamadı.", "world '..' -> not found", null);
        Equal(Message(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"Alpha\",\"enabled\":\"yes\"}")), "Geçersiz istek.", "enabled must be a boolean", null);
        Equal(Message(Post("/api/packs/enable", "{\"uuid\":\"../x\",\"world\":\"Alpha\",\"enabled\":true}")), "Paket bulunamadı.", "invalid uuid -> not found", null);

        Console.WriteLine("== packs: server running");
        WithServerRunning(() =>
        {
            Equal(Message(Upload("/api/packs/upload", MakeZip(E("manifest.json", Manifest("x", Guid.NewGuid().ToString(), "[1,0,0]", "resources"))), null)), "Paketleri değiştirmek için önce sunucuyu kapatın.", "upload refused while the server runs", null);
            Equal(Message(Post("/api/packs/enable", "{\"uuid\":\"" + U1 + "\",\"world\":\"Alpha\",\"enabled\":false}")), "Paketleri değiştirmek için önce sunucuyu kapatın.", "enable refused while the server runs", null);
            Equal(Message(Post("/api/packs/remove", "{\"uuid\":\"" + U1 + "\"}")), "Paketleri değiştirmek için önce sunucuyu kapatın.", "remove refused while the server runs", null);
        });
        Equal(CountId(WorldPacks("Alpha", "resource"), U1), 1, "nothing changed while the server ran", null);

        Console.WriteLine("== packs: remove");
        // A changed folder (manifest with another uuid) is not deleted.
        var nestedManifest = Path.Combine(PacksDir("resource"), nf, "manifest.json");
        var keep = File.ReadAllText(nestedManifest);
        File.WriteAllText(nestedManifest, Manifest("Changed", "66666666-6666-4666-8666-666666666666", "[1,0,0]", "resources"));
        r = J(Post("/api/packs/remove", "{\"uuid\":\"" + U4 + "\"}"));
        Check(!(bool)D(r, "done") && Directory.Exists(Path.Combine(PacksDir("resource"), nf)), "changed folder -> not deleted (" + D(r, "message") + ")", r);
        File.WriteAllText(nestedManifest, keep);
        r = J(Post("/api/packs/remove", "{\"uuid\":\"" + U1 + "\"}"));
        Check((bool)D(r, "done") && !Directory.Exists(Path.Combine(PacksDir("resource"), folder)), "removed: folder deleted", r);
        Check(CountId(WorldPacks("Alpha", "resource"), U1) == 0 && CountId(WorldPacks("Gamma", "resource"), U1) == 0 && CountId(WorldPacks("Alpha", "resource"), U9) == 1, "removed: turned off in every world first; other entries kept", null);
        Check(PackRow(J(Get("/api/packs")), U1) == null, "removed: no longer listed", null);
        Check(Directory.Exists(vanilla) && Directory.Exists(Path.Combine(PacksDir("resource"), InstalledFolder(U3) ?? "-")), "other folders untouched", null);
        Equal(Message(Post("/api/packs/remove", "{\"uuid\":\"" + U1 + "\"}")), "Paket bulunamadı.", "second remove -> not found", null);
        // A tampered record pointing outside the packs folder is ignored (never deleted).
        var reg = Path.Combine(AppDir, "installed-packs.json");
        var regText = File.ReadAllText(reg);
        File.WriteAllText(reg, regText.Replace("\"Folder\":\"" + bp + "\"", "\"Folder\":\"..\\\\..\\\\app\""));
        Equal(Message(Post("/api/packs/remove", "{\"uuid\":\"" + U2 + "\"}")), "Paket bulunamadı.", "tampered record (folder ..\\..\\app) -> ignored", null);
        Check(File.Exists(Path.Combine(AppDir, "ServerPanel.exe")) && Directory.Exists(Path.Combine(PacksDir("behavior"), bp)), "nothing deleted by the tampered record", null);
        File.WriteAllText(reg, regText);
        r = J(Post("/api/packs/remove", "{\"uuid\":\"" + U2 + "\"}"));
        Check((bool)D(r, "done") && !Directory.Exists(Path.Combine(PacksDir("behavior"), bp)) && CountId(WorldPacks("Alpha", "behavior"), U2) == 0, "behavior pack removed", r);
        Check(TransferEmpty(), "transfer folder empty at the end", Tree(TransferDir));
    }
}

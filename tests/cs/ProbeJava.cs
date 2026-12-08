// Java Edition (Paper) support in the panel: edition setting, status/management fields and (later) the Java endpoints.
// Runs inside ProbeFeatures against the fake install k2 (no Java, no network; only files below the test work folder).
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

static partial class ProbeFeatures
{
    static void SetEdition(string e) { P.GetField("currentEdition", SF).SetValue(null, e); }
    static string CurrentEdition() { return (string)P.GetField("currentEdition", SF).GetValue(null); }

    // ================================================================ edition setting (commit 1)
    static void JavaSettingsTests()
    {
        Console.WriteLine("--- Java: edition setting");
        var saved = ReadSettings();
        try
        {
            SetEdition("bedrock");
            if (File.Exists(SettingsFile)) File.Delete(SettingsFile);
            var s = J(Get("/api/status"));
            Equal(D(s, "edition"), "bedrock", "status: edition bedrock by default", null);
            var m = J(Get("/api/management"));
            Equal(D(m, "values", "serverEdition"), "bedrock", "management: serverEdition bedrock by default", null);
            Equal(D(m, "values", "javaMemoryMB"), 4096, "management: javaMemoryMB 4096 by default", null);

            WriteSettings("{\"ServerEdition\":\"java\",\"JavaMemoryMB\":3072,\"Language\":\"en\",\"Other\":\"kept\"}");
            m = J(Get("/api/management"));
            Equal(D(m, "values", "serverEdition"), "java", "management: java read from the file", null);
            Equal(D(m, "values", "javaMemoryMB"), 3072, "management: 3072 read from the file", null);
            Equal(D(J(Get("/api/status")), "edition"), "bedrock", "status: the panel's current edition changes only on refresh/switch", null);

            var y = J(Post("/api/management", "{\"values\":{\"javaMemoryMB\":2048}}"));
            Equal(D(y, "done"), true, "POST javaMemoryMB 2048 saved", y);
            var text = ReadSettings();
            Check(text.Contains("\"JavaMemoryMB\":2048") && text.Contains("\"ServerEdition\":\"java\"") && text.Contains("\"Other\":\"kept\""), "round trip: memory written, edition and unknown keys kept", text);
            foreach (var bad in new[] { "5000", "\"4096\"", "null", "-2048", "4096.5", "true" })
            {
                y = J(Post("/api/management", "{\"values\":{\"javaMemoryMB\":" + bad + "}}"));
                Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("memory"), "POST javaMemoryMB " + bad + " refused", y);
            }
            y = J(Post("/api/management", "{\"values\":{\"serverEdition\":\"bedrock\"}}"));
            Check(!(bool)D(y, "done"), "POST serverEdition through /api/management refused (only /api/edition switches)", y);
            Check(ReadSettings().Contains("\"ServerEdition\":\"java\""), "edition unchanged after the refused request", ReadSettings());

            WriteSettings("{\"ServerEdition\":\"Java\",\"JavaMemoryMB\":\"8192\"}");
            m = J(Get("/api/management"));
            Check((string)D(m, "values", "serverEdition") == "bedrock" && (int)D(m, "values", "javaMemoryMB") == 4096, "invalid values in the file -> bedrock / 4096", m);
            WriteSettings("{\"ServerEdition\":5}");
            Equal(D(J(Get("/api/management")), "values", "serverEdition"), "bedrock", "number -> bedrock", null);

            // RefreshEdition: without a server manager the setting decides.
            WriteSettings("{\"ServerEdition\":\"java\"}");
            P.GetMethod("RefreshEdition", SF).Invoke(null, null);
            Equal(CurrentEdition(), "java", "RefreshEdition: setting java -> java", null);
            Equal(D(J(Get("/api/status")), "edition"), "java", "status: edition java after the refresh", null);
            WriteSettings("{}");
            P.GetMethod("RefreshEdition", SF).Invoke(null, null);
            Equal(CurrentEdition(), "bedrock", "RefreshEdition: missing -> bedrock", null);
        }
        finally
        {
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }

    // ================================================================ edition switch, Java setup, update/version dispatch (commit 5)
    static void JavaEditionApiTests()
    {
        Console.WriteLine("--- Java: edition switch and setup");
        var saved = ReadSettings();
        var javaRoot = Path.Combine(RootDir, "java");
        var calls = new List<string>();
        var starterField = P.GetField("javaUpdateStarter", SF);
        var waitField = P.GetField("updateStartWaitSeconds", SF);
        var oldStarter = starterField.GetValue(null);
        var oldWait = waitField.GetValue(null);
        bool starterResult = true;
        starterField.SetValue(null, new Func<string, bool>(a => { lock (calls) calls.Add(a); return starterResult; }));
        waitField.SetValue(null, 0);
        try
        {
            if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true);
            SetEdition("bedrock");
            WriteSettings("{\"Language\":\"en\"}");
            var s = J(Get("/api/status"));
            Equal(D(s, "canSwitch"), true, "status: canSwitch while nothing runs", s);
            Equal(D(s, "editions", "java", "installed"), false, "status: Java not installed", s);
            Equal(D(s, "editions", "java", "eula"), false, "status: no EULA yet", s);
            Check(D(s, "editions", "bedrock", "installed") is bool, "status: Bedrock installed flag present", s);
            foreach (var path in new[] { "/api/edition", "/api/java/setup", "/api/java/firewall", "/api/update" })
                Equal(P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { path }), true, "local only: " + path, null);

            foreach (var bad in new[] { "{\"edition\":\"Java\"}", "{\"edition\":\"pocket\"}", "{}", "{\"edition\":1}" })
            {
                var y0 = J(Post("/api/edition", bad));
                Check(!(bool)D(y0, "done"), "POST /api/edition " + bad + " refused", y0);
            }
            Check(!ReadSettings().Contains("ServerEdition"), "refused switches wrote nothing", ReadSettings());

            P.GetField("transferRunning", SF).SetValue(null, "test");
            var y = J(Post("/api/edition", "{\"edition\":\"java\"}"));
            P.GetField("transferRunning", SF).SetValue(null, null);
            Check(!(bool)D(y, "done") && CurrentEdition() == "bedrock", "switch refused while a world transfer runs", y);
            Equal(D(J(Get("/api/status")), "canSwitch"), true, "canSwitch again after the transfer", null);

            y = J(Post("/api/edition", "{\"edition\":\"java\"}"));
            Check((bool)D(y, "done") && (string)D(y, "edition") == "java", "switch to Java", y);
            Check(ReadSettings().Contains("\"ServerEdition\":\"java\"") && ReadSettings().Contains("\"Language\":\"en\""), "ServerEdition java written, other settings kept", ReadSettings());
            s = J(Get("/api/status"));
            Equal(D(s, "edition"), "java", "status: edition java", s);
            Equal(D(s, "port"), "25565", "status: Java default port", s);
            Check(D(s, "version") == null, "status: no version while Java is not installed", s);
            Check(!Directory.Exists(javaRoot), "switching created no java folder", null);

            var v = J(Get("/api/version?refresh=1"));
            Check((string)D(v, "edition") == "java" && D(v, "installed") == null && calls.Count == 0, "version: Java, nothing installed, no check started", v);
            y = J(Post("/api/update", "{\"upgrade\":true}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("not installed") && calls.Count == 0, "update refused while Java is not installed", y);
            y = J(Post("/api/start", "{}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("not installed"), "start refused while Java is not installed", y);

            y = J(Post("/api/java/setup", "{\"memoryMB\":2048}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("EULA") && !File.Exists(Path.Combine(javaRoot, "eula.txt")), "setup refused without acceptEula; no eula.txt", y);
            y = J(Post("/api/java/setup", "{\"acceptEula\":\"true\"}"));
            Check(!(bool)D(y, "done") && !File.Exists(Path.Combine(javaRoot, "eula.txt")), "setup refused for acceptEula \"true\" (string)", y);
            y = J(Post("/api/java/setup", "{\"acceptEula\":true,\"memoryMB\":5000}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("memory") && !File.Exists(Path.Combine(javaRoot, "eula.txt")), "setup refused for memory 5000", y);
            y = J(Post("/api/java/setup", "{\"acceptEula\":true,\"memoryMB\":2048}"));
            Check((bool)D(y, "done") && calls.Count == 1 && calls[0] == " -FirstInstall", "setup starts java-update.ps1 -FirstInstall", new object[] { y, calls });
            var eula = File.Exists(Path.Combine(javaRoot, "eula.txt")) ? File.ReadAllText(Path.Combine(javaRoot, "eula.txt")) : "";
            Check(eula.Contains("\r\neula=true\r\n") && eula.Contains("https://aka.ms/MinecraftEULA"), "eula.txt written with eula=true and the EULA address", eula);
            Check(ReadSettings().Contains("\"JavaMemoryMB\":2048"), "chosen memory saved", ReadSettings());
            Equal(D(J(Get("/api/status")), "editions", "java", "eula"), true, "status: EULA accepted", null);

            starterResult = false;
            calls.Clear();
            y = J(Post("/api/java/setup", "{\"acceptEula\":true}"));
            Check(!(bool)D(y, "done") && calls.Count == 1, "setup reports a script that could not be started", y);
            starterResult = true;

            // a fake installed Java server (no real Java: the files are placeholders)
            Directory.CreateDirectory(Path.Combine(javaRoot, "runtime", "bin"));
            File.WriteAllBytes(Path.Combine(javaRoot, "runtime", "bin", "java.exe"), new byte[] { 1 });
            File.WriteAllBytes(Path.Combine(javaRoot, "paper.jar"), new byte[] { 0x50, 0x4B, 3, 4 });
            File.WriteAllText(Path.Combine(javaRoot, "paper.json"), "{\"MinecraftVersion\":\"26.3\",\"Build\":273,\"JavaMajor\":25,\"Runtime\":\"jdk-25.0.1+8\",\"Flags\":[]}", new UTF8Encoding(false));
            s = J(Get("/api/status"));
            Check((bool)D(s, "editions", "java", "installed") && (string)D(s, "editions", "java", "version") == "Paper 26.3 #273" && (string)D(s, "version") == "Paper 26.3 #273", "status: Java installed, version from paper.json", s);
            calls.Clear();
            y = J(Post("/api/java/setup", "{\"acceptEula\":true}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("already installed") && calls.Count == 0, "setup refused when already installed", y);
            y = J(Post("/api/update", "{\"upgrade\":true}"));
            Check((bool)D(y, "done") && calls.Count == 1 && calls[0] == " -Upgrade", "update with upgrade -> java-update.ps1 -Upgrade", new object[] { y, calls });
            y = J(Post("/api/update", "{}"));
            Check((bool)D(y, "done") && calls.Count == 2 && calls[1] == "", "update -> java-update.ps1 (same Minecraft version)", calls);

            calls.Clear();
            var versionsJava = Path.Combine(AppDir, "versions-java.json");
            if (File.Exists(versionsJava)) File.Delete(versionsJava);
            v = J(Get("/api/version"));
            Check(calls.Count == 1 && calls[0] == " -Check" && (bool)D(v, "checking") && (string)D(v, "installed") == "Paper 26.3 #273", "version: no check result yet -> java-update.ps1 -Check started", new object[] { v, calls });
            v = J(Get("/api/version?refresh=1"));
            Check(calls.Count == 1, "no second check within a minute", calls);
            File.WriteAllText(versionsJava, "{\"Time\":\"" + DateTime.Now.ToString("s") + "\",\"Installed\":\"26.3\",\"InstalledBuild\":273,\"LatestBuild\":280,\"LatestMinecraft\":\"27.1\",\"LatestMinecraftBuild\":5,\"Error\":null}", new UTF8Encoding(false));
            v = J(Get("/api/version"));
            Check((bool)D(v, "updateAvailable") && (int)D(v, "latestBuild") == 280 && (bool)D(v, "upgradeAvailable") && (string)D(v, "latestMinecraft") == "27.1" && (string)D(v, "runtime") == "jdk-25.0.1+8" && D(v, "error") == null, "version: new build and newer Minecraft version from versions-java.json", v);
            File.WriteAllText(versionsJava, "{\"Time\":\"" + DateTime.Now.ToString("s") + "\",\"Installed\":\"26.3\",\"LatestBuild\":273,\"LatestMinecraft\":\"26.3\",\"Error\":\"offline\"}", new UTF8Encoding(false));
            v = J(Get("/api/version"));
            Check(!(bool)D(v, "updateAvailable") && !(bool)D(v, "upgradeAvailable") && ((string)D(v, "error")).Contains("offline"), "version: up to date, check error shown", v);

            File.Delete(Path.Combine(javaRoot, "eula.txt"));
            y = J(Post("/api/start", "{}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("EULA"), "start refused without the EULA", y);

            WriteSettings("{\"ServerEdition\":\"java\",\"MinimapEnabled\":true}");
            Equal(P.GetMethod("MinimapTick", SF).Invoke(null, new object[] { DateTime.UtcNow }), "java", "world map: no run for the Java server", null);

            y = J(Post("/api/edition", "{\"edition\":\"bedrock\"}"));
            Check((bool)D(y, "done") && CurrentEdition() == "bedrock" && ReadSettings().Contains("\"ServerEdition\":\"bedrock\""), "switch back to Bedrock", y);
            v = J(Get("/api/version"));
            Check((string)D(v, "edition") != "java", "version: Bedrock again", v);
            Check(File.Exists(Path.Combine(javaRoot, "paper.jar")), "switching back deleted nothing in java\\", null);
        }
        finally
        {
            starterField.SetValue(null, oldStarter);
            waitField.SetValue(null, oldWait);
            P.GetField("transferRunning", SF).SetValue(null, null);
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            try { File.Delete(Path.Combine(AppDir, "versions-java.json")); } catch { }
        }
    }
}
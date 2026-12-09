// Java Edition (Paper) support in the panel: edition setting, status/management fields and (later) the Java endpoints.
// Runs inside ProbeFeatures against the fake install k2 (no Java, no network; only files below the test work folder).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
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
            Check(calls.Count == 1 && (bool)D(v, "checking"), "no second check within a minute; still checking while no result", new object[] { v, calls });
            File.WriteAllText(versionsJava, "{\"Time\":\"" + DateTime.Now.AddMinutes(-10).ToString("s") + "\",\"Installed\":\"26.3\",\"LatestBuild\":273,\"LatestMinecraft\":\"26.3\",\"Error\":null}", new UTF8Encoding(false));
            v = J(Get("/api/version"));
            Check(calls.Count == 1 && (bool)D(v, "checking"), "a result older than the running check does not end it", new object[] { v, calls });
            File.WriteAllText(versionsJava, "{\"Time\":\"" + DateTime.Now.ToString("s") + "\",\"Installed\":\"26.3\",\"InstalledBuild\":273,\"LatestBuild\":280,\"LatestMinecraft\":\"27.1\",\"LatestMinecraftBuild\":5,\"Error\":null}", new UTF8Encoding(false));
            v = J(Get("/api/version"));
            Check(!(bool)D(v, "checking"), "check over once versions-java.json is newer than its start", v);
            Check((bool)D(v, "updateAvailable") && (int)D(v, "latestBuild") == 280 && (bool)D(v, "upgradeAvailable") && (string)D(v, "latestMinecraft") == "27.1" && (string)D(v, "runtime") == "jdk-25.0.1+8" && D(v, "error") == null, "version: new build and newer Minecraft version from versions-java.json", v);
            File.WriteAllText(versionsJava, "{\"Time\":\"" + DateTime.Now.ToString("s") + "\",\"Installed\":\"26.3\",\"LatestBuild\":273,\"LatestMinecraft\":\"26.3\",\"Error\":\"offline\"}", new UTF8Encoding(false));
            v = J(Get("/api/version"));
            Check(!(bool)D(v, "updateAvailable") && !(bool)D(v, "upgradeAvailable") && ((string)D(v, "error")).Contains("offline"), "version: up to date, check error shown", v);

            File.Delete(Path.Combine(javaRoot, "eula.txt"));
            y = J(Post("/api/start", "{}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("EULA"), "start refused without the EULA", y);

            WriteSettings("{\"ServerEdition\":\"java\",\"MinimapEnabled\":true}");
            JavaMapTickTests(javaRoot);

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

    // The map scheduler with the Java server: the world's overworld region folder decides "no world"; the worker is started for the
    // Java world (the panel adds --edition java). The scheduler state is put back afterwards.
    static void JavaMapTickTests(string javaRoot)
    {
        var names = new[] { "minimapStarter", "minimapRunNow", "minimapLastStart", "minimapPlayersSeen", "minimapDbStamp", "minimapStampWorld", "minimapStampAfterRun" };
        var old = names.Select(n => P.GetField(n, SF).GetValue(null)).ToArray();
        var props = Path.Combine(javaRoot, "server.properties");
        var oldProps = File.Exists(props) ? File.ReadAllText(props) : null;
        var starts = new List<string>();
        try
        {
            P.GetField("minimapStarter", SF).SetValue(null, new Func<string, bool, bool>((w, f) => { starts.Add(w); return true; }));
            Directory.CreateDirectory(javaRoot);
            File.WriteAllText(props, "level-name=Map World\r\n", new UTF8Encoding(false));
            P.GetField("minimapRunNow", SF).SetValue(null, true);
            Equal(P.GetMethod("MinimapTick", SF).Invoke(null, new object[] { DateTime.UtcNow }), "no world", "world map (Java): no region folder yet -> no world", null);
            Directory.CreateDirectory(Path.Combine(javaRoot, @"worlds\Map World\dimensions\minecraft\overworld\region"));
            var why = P.GetMethod("MinimapTick", SF).Invoke(null, new object[] { DateTime.UtcNow });
            Check(why == null && starts.Count == 1 && starts[0] == "Map World", "world map (Java): a run is started for the Java world", why);
            var dir = (string)P.GetMethod("MinimapWorldDir", SF).Invoke(null, new object[] { "Map World" });
            Func<string, string> key = s =>
            {
                using (var sha = System.Security.Cryptography.SHA1.Create())
                    return string.Concat(sha.ComputeHash(new UTF8Encoding(false).GetBytes(s)).Take(6).Select(b => b.ToString("x2")));
            };
            Check(Path.GetFileName(dir) == key("java:Map World") && key("java:Map World") != key("Map World"), "world map (Java): its own map folder (key of \"java:\" + name)", dir);
        }
        finally
        {
            for (int i = 0; i < names.Length; i++) P.GetField(names[i], SF).SetValue(null, old[i]);
            if (oldProps == null) File.Delete(props); else File.WriteAllText(props, oldProps, new UTF8Encoding(false));
            try { Directory.Delete(Path.Combine(javaRoot, @"worlds\Map World"), true); } catch { }
        }
    }

    // ================================================================ Java server.properties editor and status (commit 6a)
    static void JavaPropertiesTests()
    {
        Console.WriteLine("--- Java: server.properties");
        var javaRoot = Path.Combine(RootDir, "java");
        var props = Path.Combine(javaRoot, "server.properties");
        string bs = "\\";
        string cedilla = ((char)0xC7).ToString() + "ok g" + ((char)0xFC).ToString() + "zel";   // "Cok guzel" with C-cedilla and u-umlaut
        try
        {
            Directory.CreateDirectory(javaRoot);
            File.WriteAllText(props, "#Minecraft server properties\r\nmotd=A " + bs + "u00e7ay\r\nserver-port=25565\r\ngamemode=survival\r\ndifficulty=easy\r\nwhite-list=true\r\nmax-players=10\r\nview-distance=10\r\nsimulation-distance=8\r\nspawn-protection=0\r\nlevel-name=world\r\n", new UTF8Encoding(false));
            SetEdition("java");
            var g = J(Get("/api/settings"));
            Equal(D(g, "edition"), "java", "settings: edition java", g);
            Equal(D(g, "values", "motd"), "A " + ((char)0xE7) + "ay", "settings: motd unescaped", g);
            Check(D(g, "values", "server-name") == null && !((Dictionary<string, object>)D(g, "values")).ContainsKey("pvp") && (string)D(g, "values", "simulation-distance") == "8", "settings: Java keys only, no pvp when the file has none", g);
            var s = J(Get("/api/status"));
            Check((string)D(s, "serverName") == "A " + ((char)0xE7) + "ay" && (bool)D(s, "allowlistEnabled") && (string)D(s, "port") == "25565" && (string)D(s, "settingsWorld") == "world", "status: motd as the name, white-list as the allowlist, port", s);

            var y = J(Post("/api/settings", "{\"values\":{\"motd\":\"" + cedilla + "\",\"view-distance\":\"12\",\"allow-flight\":true}}"));
            Check((bool)D(y, "done"), "save motd (non-ASCII), view-distance, allow-flight", y);
            var text = File.ReadAllText(props);
            Check(text.Contains("motd=" + bs + "u00c7ok g" + bs + "u00fczel\r\n") && text.Contains("view-distance=12\r\n") && text.Contains("allow-flight=true\r\n") && text.StartsWith("#Minecraft server properties\r\n"), "server.properties: non-ASCII escaped, other lines kept", text);
            Equal(D(J(Get("/api/settings")), "values", "motd"), cedilla, "motd read back", null);
            foreach (var bad in new[] { "{\"server-name\":\"x\"}", "{\"allow-cheats\":\"true\"}", "{\"tick-distance\":\"6\"}", "{\"default-player-permission-level\":\"member\"}" })
            {
                y = J(Post("/api/settings", "{\"values\":" + bad + "}"));
                Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("Java"), "Bedrock-only key refused: " + bad, y);
            }
            foreach (var bad in new[] { "{\"view-distance\":\"2\"}", "{\"simulation-distance\":\"33\"}", "{\"spawn-protection\":\"65\"}", "{\"gamemode\":\"spectator\"}", "{\"motd\":\"a" + bs + bs + "b\"}", "{\"motd\":\"" + new string('x', 60) + "\"}", "{\"server-port\":\"1\"}", "{\"pvp\":\"false\"}", "{\"online-mode\":\"false\"}" })
            {
                y = J(Post("/api/settings", "{\"values\":" + bad + "}"));
                Check(!(bool)D(y, "done"), "refused: " + bad, y);
            }
            Check(File.ReadAllText(props) == text, "refused values wrote nothing", File.ReadAllText(props));
            y = J(Post("/api/settings", "{\"values\":{\"simulation-distance\":\"3\",\"spawn-protection\":\"16\",\"max-players\":\"30\",\"difficulty\":\"hard\"}}"));
            Check((bool)D(y, "done") && File.ReadAllText(props).Contains("simulation-distance=3\r\n") && File.ReadAllText(props).Contains("difficulty=hard\r\n"), "limits accepted", y);
            File.AppendAllText(props, "pvp=true\r\n");
            Equal(D(J(Get("/api/settings")), "values", "pvp"), "true", "pvp shown when the file has it", null);
            y = J(Post("/api/settings", "{\"values\":{\"pvp\":false}}"));
            Check((bool)D(y, "done") && File.ReadAllText(props).Contains("pvp=false\r\n"), "pvp saved when present", y);
            Check(!File.ReadAllText(Path.Combine(BedrockDir, "server.properties")).Contains("motd"), "Bedrock server.properties untouched", null);
            Check(File.Exists(Path.Combine(AppDir, "java", "world-settings.json")), "difficulty change stored in app\\java\\world-settings.json", null);
        }
        finally
        {
            SetEdition("bedrock");
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            try { if (Directory.Exists(Path.Combine(AppDir, "java"))) Directory.Delete(Path.Combine(AppDir, "java"), true); } catch { }
        }
    }

    // ================================================================ Java allow-list, operators, players (commit 6b)
    static void JavaAllowlistTests()
    {
        Console.WriteLine("--- Java: allow-list and players");
        var javaRoot = Path.Combine(RootDir, "java");
        var props = Path.Combine(javaRoot, "server.properties");
        var wl = Path.Combine(javaRoot, "whitelist.json");
        var state = Path.Combine(AppDir, "java");
        var saved = ReadSettings();
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            Directory.CreateDirectory(javaRoot);
            Directory.CreateDirectory(state);
            File.WriteAllText(props, "white-list=false\r\nonline-mode=true\r\nlevel-name=world\r\n", new UTF8Encoding(false));
            SetEdition("java");
            Equal(P.GetMethod("OfflinePlayerUuid", SF).Invoke(null, new object[] { "Notch" }), "b50ad385-829d-3141-a216-7e7d7539ba7f", "offline-mode UUID of Notch (known vector)", null);

            var y = J(Post("/api/allowlist/add", "{\"name\":\"Alex\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("Start the server") && !File.Exists(wl), "unknown name refused while stopped (online mode); no file written", y);
            foreach (var bad in new[] { "Bad Name", "a\\\"b", "ThisNameIsWayTooLong", "" })
            {
                y = J(Post("/api/allowlist/add", "{\"name\":\"" + bad + "\"}"));
                Check(!(bool)D(y, "done"), "invalid Java name refused: " + bad, y);
            }
            File.WriteAllText(Path.Combine(javaRoot, "usercache.json"), "[{\"name\":\"Alex\",\"uuid\":\"AAAAAAAA-1111-2222-3333-444444444444\",\"expiresOn\":\"2027-01-01 00:00:00 +0000\"}]", new UTF8Encoding(false));
            y = J(Post("/api/allowlist/add", "{\"name\":\"alex\"}"));
            Check((bool)D(y, "done"), "name from usercache.json added", y);
            var text = File.Exists(wl) ? File.ReadAllText(wl) : "";
            Check(text.Contains("\"uuid\":\"aaaaaaaa-1111-2222-3333-444444444444\"") && text.Contains("\"name\":\"Alex\""), "whitelist.json: uuid (lower case) and the name as the server knows it", text);
            y = J(Post("/api/allowlist/add", "{\"name\":\"ALEX\"}"));
            Check((bool)D(y, "done") && ((string)D(y, "message")).Contains("already"), "already listed", y);
            File.WriteAllText(Path.Combine(state, "players.json"), "[{\"Name\":\"Steve\",\"Uuid\":\"bbbbbbbb-1111-2222-3333-444444444444\",\"FirstJoin\":\"2026-12-01T10:00:00\",\"LastJoin\":\"2026-12-02T10:00:00\",\"TotalMinutes\":12.5,\"SessionCount\":2},{\"Name\":\"Herobrine\",\"Uuid\":\"cccccccc-1111-2222-3333-444444444444\",\"LastJoin\":\"2026-12-01T09:00:00\"}]", new UTF8Encoding(false));
            var a = J(Get("/api/allowlist"));
            var known = ((object[])D(a, "known")).Select(o => (string)((Dictionary<string, object>)o)["name"]).ToList();
            Check((bool)D(a, "onlineMode") && !(bool)D(a, "on") && ((object[])D(a, "list")).Length == 1 && known.Contains("Steve") && known.Contains("Herobrine"), "GET allowlist: list, history players as known, online mode", a);
            y = J(Post("/api/allowlist/add", "{\"name\":\"Steve\"}"));
            Check((bool)D(y, "done") && File.ReadAllText(wl).Contains("bbbbbbbb-1111-2222-3333-444444444444"), "name from the Java player history added with its UUID", y);
            a = J(Get("/api/allowlist"));
            known = ((object[])D(a, "known")).Select(o => (string)((Dictionary<string, object>)o)["name"]).ToList();
            Check(!known.Contains("Steve") && known.Contains("Herobrine"), "listed players are no longer 'known'", a);

            File.WriteAllText(props, "white-list=false\r\nonline-mode=false\r\nlevel-name=world\r\n", new UTF8Encoding(false));
            y = J(Post("/api/allowlist/add", "{\"name\":\"Notch\"}"));
            Check((bool)D(y, "done") && File.ReadAllText(wl).Contains("b50ad385-829d-3141-a216-7e7d7539ba7f"), "offline mode: offline UUID used", y);

            y = J(Post("/api/allowlist/enable", "{\"on\":true}"));
            text = File.ReadAllText(props);
            Check((bool)D(y, "done") && text.Contains("white-list=true") && text.Contains("enforce-whitelist=true") && (bool)D(J(Get("/api/status")), "allowlistEnabled"), "allow-list on: white-list and enforce-whitelist true", new object[] { y, text });
            y = J(Post("/api/allowlist/remove", "{\"name\":\"alex\"}"));
            Check((bool)D(y, "done") && !File.ReadAllText(wl).Contains("Alex") && File.ReadAllText(wl).Contains("Steve"), "removed while stopped", y);
            y = J(Post("/api/allowlist/enable", "{\"on\":false}"));
            Check((bool)D(y, "done") && File.ReadAllText(props).Contains("white-list=false"), "allow-list off", y);
            File.WriteAllText(wl, "[]", new UTF8Encoding(false));
            y = J(Post("/api/allowlist/enable", "{\"on\":true}"));
            Check(!(bool)D(y, "done") && File.ReadAllText(props).Contains("white-list=false"), "turning on an empty list refused", y);
            y = J(Post("/api/operator", "{\"name\":\"Steve\",\"operator\":true}"));
            Check(!(bool)D(y, "done"), "operator change refused while the server is stopped", y);
            y = J(Post("/api/command", "{\"command\":\"whitelist on\"}"));
            Check(!(bool)D(y, "done"), "console 'whitelist on' goes through the same check (empty list refused)", y);

            var h = J(Get("/api/players"));
            var players = (object[])D(h, "players");
            var steve = players.Cast<Dictionary<string, object>>().FirstOrDefault(x => (string)x["name"] == "Steve");
            Check(players.Length == 2 && steve != null && (int)steve["session"] == 2 && !(bool)steve["online"], "player history from app\\java\\players.json", h);
            Check(!File.Exists(Path.Combine(BedrockDir, "allowlist.json")) || !File.ReadAllText(Path.Combine(BedrockDir, "allowlist.json")).Contains("Steve"), "Bedrock allowlist.json untouched", null);
        }
        finally
        {
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            try { if (Directory.Exists(state)) Directory.Delete(state, true); } catch { }
        }
    }

    // ================================================================ Java worlds and backups (commit 6c)
    static void JavaWorldsTests()
    {
        Console.WriteLine("--- Java: worlds and backups");
        var javaRoot = Path.Combine(RootDir, "java");
        var worlds = Path.Combine(javaRoot, "worlds");
        var props = Path.Combine(javaRoot, "server.properties");
        var state = Path.Combine(AppDir, "java");
        var saved = ReadSettings();
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            foreach (var f in new[] { "world\\level.dat", "world_nether\\DIM-1\\region\\r.0.0.mca", "world_the_end\\DIM1\\region\\r.0.0.mca", "Second\\level.dat" })
            {
                var path = Path.Combine(worlds, f);
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                File.WriteAllBytes(path, new byte[1000]);
            }
            File.WriteAllText(props, "level-name=world\r\ngamemode=survival\r\ndifficulty=easy\r\nlevel-type=minecraft\\:normal\r\n", new UTF8Encoding(false));
            SetEdition("java");
            var w = J(Get("/api/worlds"));
            var folders = ((object[])D(w, "worlds")).Cast<Dictionary<string, object>>().Select(x => (string)x["folder"]).ToList();
            Check(folders.Count == 2 && folders.Contains("world") && folders.Contains("Second"), "worlds: dimension folders are not listed on their own", w);
            var main = ((object[])D(w, "worlds")).Cast<Dictionary<string, object>>().First(x => (string)x["folder"] == "world");
            Check(Convert.ToInt64(main["bytes"]) == 3000 && (bool)main["active"] && (string)D(w, "edition") == "java", "world size includes its Nether and End", main);
            var y = J(Post("/api/world/select", "{\"folder\":\"world_nether\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("dimension"), "a dimension folder can't be selected", y);
            y = J(Post("/api/world/select", "{\"folder\":\"Second\"}"));
            Check((bool)D(y, "done") && File.ReadAllText(props).Contains("level-name=Second"), "select another Java world", y);
            Check(File.Exists(Path.Combine(state, "world-settings.json")), "world settings in app\\java", null);
            y = J(Post("/api/world/new", "{\"name\":\"Flat One\",\"mode\":\"creative\",\"difficulty\":\"peaceful\",\"levelType\":\"minecraft:flat\",\"seed\":\"42\"}"));
            var text = File.ReadAllText(props);
            Check((bool)D(y, "done") && text.Contains("level-name=Flat One") && text.Contains("level-type=minecraft:flat") && text.Contains("level-seed=42"), "new Java world with a world type", new object[] { y, text });
            foreach (var bad in new[] { "{\"name\":\"x\",\"levelType\":\"minecraft:void\"}", "{\"name\":\"Base_nether\"}", "{\"name\":\"world\"}" })
            {
                y = J(Post("/api/world/new", bad));
                Check(!(bool)D(y, "done"), "new world refused: " + bad, y);
            }
            Directory.CreateDirectory(Path.Combine(worlds, "Lonely_nether"));
            y = J(Post("/api/world/new", "{\"name\":\"Lonely\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("dimension"), "new world refused when its dimension folder name is taken", y);

            var backups = Path.Combine(javaRoot, "backups");
            Directory.CreateDirectory(backups);
            var zipPath = Path.Combine(backups, "backup_2026-12-01_10-00-00.zip");
            using (var z = ZipFile.Open(zipPath, ZipArchiveMode.Create))
                foreach (var e in new[] { "worlds/world/level.dat", "worlds/world_nether/level.dat", "worlds/world_the_end/level.dat", "worlds/Other_nether/level.dat", "server.properties" })
                    using (var s = z.CreateEntry(e).Open()) s.WriteByte(65);
            var b = J(Get("/api/backups"));
            var bw = ((object[])D((Dictionary<string, object>)((object[])D(b, "backups"))[0], "worlds")).Cast<string>().ToList();
            Check(bw.Count == 2 && bw.Contains("world") && bw.Contains("Other_nether"), "backup worlds: dimension folders of a listed world hidden", bw);
            y = J(Post("/api/backup/restore", "{\"name\":\"backup_2026-12-01_10-00-00.zip\",\"world\":\"world_nether\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("no world"), "restoring a dimension folder alone is refused", y);
            Check(!File.Exists(Path.Combine(BedrockDir, "backups", "backup_2026-12-01_10-00-00.zip")), "the Java backup is only in java\\backups", null);

            // Restore from a file: the layout New-Backup writes for Java (usercache.json directly in worlds/, config/*.yml, backup-info.json).
            var javaBackup = MakeZip(E("worlds/world/level.dat", JavaLevel), E("worlds/world/region/r.0.0.mca", "r"), E("worlds/world_nether/level.dat", JavaLevel),
                E("worlds/world_nether/DIM-1/region/r.0.0.mca", "n"), E("worlds/world_the_end/level.dat", JavaLevel), E("worlds/usercache.json", "[]"),
                E("server.properties", "level-name=world\r\n"), E("whitelist.json", "[]"), E("ops.json", "[]"), E("banned-players.json", "[]"), E("banned-ips.json", "[]"),
                E("bukkit.yml", "x"), E("spigot.yml", "x"), E("config/", (byte[])null), E("config/paper-global.yml", "x"), E("config/paper-world-defaults.yml", "x"), E("backup-info.json", "{}"));
            y = J(Upload("/api/backup/import?file=backup_2026-11-20_08-00-00.zip", javaBackup, null));
            var iw = D(y, "worlds") as object[];
            Check((bool)D(y, "done") && (string)D(y, "name") == "backup_2026-11-20_08-00-00.zip" && iw != null && iw.Length == 1 && (string)iw[0] == "world"
                && File.Exists(Path.Combine(backups, "backup_2026-11-20_08-00-00.zip")) && !File.Exists(Path.Combine(BedrockDir, "backups", "backup_2026-11-20_08-00-00.zip")),
                "Java backup imported into java\\backups; dimension folders hidden from its worlds", y);
            Check(File.ReadAllText(Path.Combine(AppDir, "imported-backups.txt")).Contains("java/backup_2026-11-20_08-00-00.zip"), "remembered as an imported Java backup", null);
            Equal(Message(Upload("/api/backup/import", MakeZip(E("worlds/Alpha/level.dat", BedrockLevel), E("worlds/Alpha/db/1.ldb", "x"), E("allowlist.json", "[]")), null)),
                "This is a Bedrock server backup; switch to the Bedrock server to restore it.", "a Bedrock backup on the Java server -> rejected", null);
            try { File.Delete(Path.Combine(AppDir, "imported-backups.txt")); } catch { }
            SetEdition("bedrock");
            b = J(Get("/api/backups"));
            Check(!((object[])D(b, "backups")).Cast<Dictionary<string, object>>().Any(x => (string)x["name"] == "backup_2026-12-01_10-00-00.zip"), "Bedrock backups list does not show Java backups", b);
        }
        finally
        {
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            try { if (Directory.Exists(state)) Directory.Delete(state, true); } catch { }
        }
    }

    // ================================================================ Java game rules, chat, kick; Bedrock-only operations (commit 6d)
    static void JavaGameplayTests()
    {
        Console.WriteLine("--- Java: game rules, chat, kick, Bedrock-only operations");
        var saved = ReadSettings();
        var commands = Path.Combine(AppDir, "commands");
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            SetEdition("java");
            var notJava = "Not available for the Java server.";
            Equal(Message(Get("/api/packs")), notJava, "GET /api/packs refused", null);
            // The world map and the 3D view work for Java worlds too: their routes are not refused (no tile yet -> 404).
            foreach (var path in new[] { "/api/minimap/tile?d=0&l=0&x=0&z=0", "/api/world3d/area?d=0&sx=0&sz=0", "/api/world3d/atlas?a=0123456789ab" })
                Check(Message(Get(path)) != notJava, "GET " + path.Substring(0, path.IndexOf('?')) + " not refused for Java", null);
            foreach (var path in new[] { "/api/packs/enable", "/api/packs/remove", "/api/world/export", "/api/internet", "/api/internet/install" })
                Equal(Message(Post(path, "{}")), notJava, "POST " + path + " refused", null);
            Equal(Message(Post("/api/minimap/refresh", "{}")), "The world map is off.", "POST /api/minimap/refresh answered for Java (the map is off here)", null);
            Equal(Message(Upload("/api/world/import", new byte[] { 1, 2, 3 }, null)), notJava, "world import refused before reading the upload", null);
            Check(J(Get("/api/minimap")) != null && J(Get("/api/internet")) != null, "state GETs still answer (the page hides the internet card)", null);

            var y = J(Post("/api/kick", "{\"name\":\"Bad Name\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("Java player name"), "kick: Java name rule", y);
            y = J(Post("/api/kick", "{\"name\":\"Alex_1\"}"));
            Check(!(bool)D(y, "done") && !((string)D(y, "message")).Contains("name"), "kick: valid name, server not running", y);
            y = J(Post("/api/gamerules", "{}"));
            Check(!(bool)D(y, "done"), "game rules need the running server", y);

            var line = (System.Text.RegularExpressions.Regex)P.GetField("JavaGameRuleLine", SF).GetValue(null);
            Check(line.Match("[12:00:00 INFO]: Gamerule keepInventory is currently set to: false").Groups[2].Value == "false", "game rule answer line parsed", null);
            Check(line.Match("[12:00:00 INFO]: Gamerule keep_inventory is currently set to: true").Groups[1].Value == "keep_inventory", "snake_case answer parsed", null);
            Check(!line.IsMatch("[12:00:00 INFO]: <Alex> Gamerule keepInventory is currently set to: true"), "a chat line that copies the answer is not parsed", null);
            var m26 = line.Match("[13:43:08 INFO]: System chat: Game rule spawn_mobs is currently set to true");
            Check(m26.Groups[1].Value == "spawn_mobs" && m26.Groups[2].Value == "true", "Paper 26.x answer line parsed (System chat: Game rule ... set to ...)", null);
            Check(line.Match("[13:43:14 INFO]: System chat: Game rule players_sleeping_percentage is currently set to 100").Groups[2].Value == "100", "26.x number value parsed", null);
            Check(!line.IsMatch("[13:43:08 INFO]: <Alex> System chat: Game rule pvp is currently set to false"), "chat copying a 26.x answer is not parsed", null);
            var rules26 = (string[])P.GetField("JavaGameRules", SF).GetValue(null);
            var legacy = (string[])P.GetField("JavaGameRulesLegacy", SF).GetValue(null);
            Check(rules26.Contains("advance_time") && rules26.Contains("spawn_phantoms") && rules26.Contains("fire_spread_radius_around_player") && rules26.Contains("pvp")
                && legacy.Contains("doDaylightCycle") && legacy.Contains("doFireTick"), "26.x names asked first, older names as the fallback", null);

            if (Directory.Exists(commands)) Directory.Delete(commands, true);
            P.GetMethod("JavaSendChatMessage", SF).Invoke(null, new object[] { "Hi " + ((char)0xA7) + "cthere " + ((char)0xFC) + "\"x\"" });
            var cmd = Directory.GetFiles(commands, "*.cmd.txt").Select(f => File.ReadAllText(f)).FirstOrDefault() ?? "";
            string bs = "\\";
            Equal(cmd, "tellraw @a [\"\",{\"text\":\"[Server] \",\"color\":\"yellow\"},{\"text\":\"Hi cthere " + bs + "u00fc" + bs + "\"x" + bs + "\"\",\"color\":\"white\"}]", "chat: tellraw JSON, colour codes removed, non-ASCII and quotes escaped", cmd);

            SetEdition("bedrock");
            Check(Message(Get("/api/packs")) != notJava, "Bedrock: packs answer as before", null);
        }
        finally
        {
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(commands)) Directory.Delete(commands, true); } catch { }
        }
    }

    // ================================================================ Java server firewall rules (commit 8)
    // The firewall is never read or changed from the tests: the rule check returns fakeRuleOutput and the elevated (UAC) step only
    // records its script (InstallFakeFirewall runs before every test, from Main).
    static string fakeRuleOutput = "DONE\n";
    static string fakeElevatedResult = null;       // null: the elevated step "ran"; "cancel": the user said No; any other text: an error
    static readonly List<string> elevatedScripts = new List<string>();
    static readonly List<string> checkScripts = new List<string>();
    const string JavaRulesOkOutput = "RULE|Inbound|Allow|True|2|TCP|25565|LocalSubnet\nRULE|Inbound|Block|True|5|Any|Any|Any\nDONE\n";

    static void InstallFakeFirewall()
    {
        P.GetField("ruleCheckRunner", SF).SetValue(null, new Func<string, string>(script => { lock (checkScripts) checkScripts.Add(script); return fakeRuleOutput; }));
        P.GetField("elevatedRunner", SF).SetValue(null, new Func<string, string, string>((script, cancelled) =>
        {
            lock (elevatedScripts) elevatedScripts.Add(script);
            return fakeElevatedResult == "cancel" ? cancelled : fakeElevatedResult;
        }));
    }

    static void JavaFirewallTests()
    {
        Console.WriteLine("--- Java: firewall rules");
        var saved = ReadSettings();
        var javaRoot = Path.Combine(RootDir, "java");
        var javaExe = Path.Combine(javaRoot, "runtime", "bin", "java.exe");
        var access = P.Assembly.GetType("ServerPanel.Access", true);
        Func<string, int, bool> ok = (o, port) => (bool)access.GetMethod("IsRuleOutputOk", SF).Invoke(null, new object[] { o, port });
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            Check(ok(JavaRulesOkOutput, 25565), "IsRuleOutputOk 25565: allow TCP 25565 Private LocalSubnet + block Domain/Public", null);
            Check(!ok(JavaRulesOkOutput, 19150), "IsRuleOutputOk: the Java rules are not the panel's (19150)", null);
            Check(ok(JavaRulesOkOutput.Replace("|25565|", "|19150|"), 19150), "IsRuleOutputOk 19150: the panel's own rules (phone access) are recognised (3.0 parsed the lines with a wrong offset)", null);
            Check(!ok(JavaRulesOkOutput.Replace("|TCP|", "|UDP|"), 25565), "IsRuleOutputOk 25565: UDP refused", null);
            Check(!ok(JavaRulesOkOutput.Replace("LocalSubnet", "Any"), 25565), "IsRuleOutputOk 25565: allow from anywhere refused", null);
            Check(!ok(JavaRulesOkOutput.Replace("|True|2|", "|True|6|"), 25565), "IsRuleOutputOk 25565: allow on Public too refused", null);
            Check(!ok("RULE|Inbound|Allow|True|2|TCP|25565|LocalSubnet\nDONE\n", 25565), "IsRuleOutputOk 25565: block rule missing", null);
            Check(!ok(JavaRulesOkOutput.Replace("DONE\n", "RULE|Inbound|Allow|True|7|Any|Any|Any\nDONE\n"), 25565), "IsRuleOutputOk 25565: an extra rule refused", null);
            Check(!ok(JavaRulesOkOutput.Replace("DONE\n", ""), 25565), "IsRuleOutputOk 25565: an unfinished check refused", null);

            var create = (string)P.GetMethod("JavaRuleCreateScript", SF).Invoke(null, null);
            Check(create.Contains("'Java Server - local network (TCP 25565)'") && create.Contains("'Java Server - blocked on public and domain networks'")
                && create.Contains("-Direction Inbound -Action Allow -Profile Private -Program $program -Protocol TCP -LocalPort 25565 -RemoteAddress LocalSubnet")
                && create.Contains("-Direction Inbound -Action Block -Profile Domain,Public -Program $program") && create.Contains("$group = 'Minecraft Server Panel'")
                && create.Contains(javaExe) && !create.Contains("UDP") && !create.Contains("19150"), "Java rule script: TCP 25565 from the local subnet, blocked on Domain/Public, program java.exe of this install", create);
            var panel = (string)P.GetMethod("RuleCreateScript", SF, null, Type.EmptyTypes, null).Invoke(null, null);
            Check(panel.Contains("'Server Panel (phone access, TCP ") && panel.Contains("'Server Panel (blocked on public networks)'") && panel.Contains("ServerPanel.exe") && !panel.Contains("java.exe"), "the panel's own rule script is unchanged", panel);
            var check = (string)P.GetMethod("RuleCheckScript", SF, null, new[] { typeof(string) }, null).Invoke(null, new object[] { javaExe });
            Check(check.Contains(javaExe) && check.Contains("Get-NetFirewallRule -Group $group") && !check.Contains("New-NetFirewallRule") && !check.Contains("Remove-NetFirewallRule"), "Java rule check script: read-only, java.exe of this install", check);

            if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true);
            SetEdition("java");
            lock (elevatedScripts) elevatedScripts.Clear();
            var y = J(Post("/api/java/firewall", "{}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("not installed") && elevatedScripts.Count == 0, "firewall refused while Java is not installed; no prompt", y);
            Check(D(J(Get("/api/status")), "editions", "java", "rulesOk") == null, "status: rulesOk unknown while Java is not installed", null);

            Directory.CreateDirectory(Path.GetDirectoryName(javaExe));
            File.WriteAllBytes(javaExe, new byte[] { 1 });
            File.WriteAllBytes(Path.Combine(javaRoot, "paper.jar"), new byte[] { 0x50, 0x4B, 3, 4 });
            File.WriteAllText(Path.Combine(javaRoot, "paper.json"), "{\"MinecraftVersion\":\"26.3\",\"Build\":273,\"JavaMajor\":25,\"Runtime\":\"jdk-25.0.1+8\",\"Flags\":[]}", new UTF8Encoding(false));
            fakeRuleOutput = "DONE\n";
            P.GetField("javaRulesCheckedAt", SF).SetValue(null, DateTime.MinValue);
            object rulesOk = null;
            for (int i = 0; i < 50 && !(rulesOk is bool); i++)
            {
                rulesOk = D(J(Get("/api/status")), "editions", "java", "rulesOk");
                if (!(rulesOk is bool)) Thread.Sleep(100);
            }
            Equal(rulesOk, false, "status: rulesOk false (checked in the background) while the rules are missing", null);
            bool asked; lock (checkScripts) asked = checkScripts.Any(x => x.Contains(javaExe));
            Check(asked, "the background check asked about java.exe", null);

            fakeElevatedResult = "cancel";
            y = J(Post("/api/java/firewall", "{}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("'Yes'") && elevatedScripts.Count == 1 && elevatedScripts[0].Contains("Java Server - local network (TCP 25565)"), "prompt declined: refused with the 'Yes' hint; one elevated script with the Java rules", y);
            fakeElevatedResult = null;
            y = J(Post("/api/java/firewall", "{}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("verified") && elevatedScripts.Count == 2, "the step ran but the rules are still missing: reported", y);

            lock (elevatedScripts) elevatedScripts.Clear();
            var answer = new Func<string, string, string>((script, cancelled) => { lock (elevatedScripts) elevatedScripts.Add(script); fakeRuleOutput = JavaRulesOkOutput; return null; });
            P.GetField("elevatedRunner", SF).SetValue(null, answer);
            y = J(Post("/api/java/firewall", "{}"));
            Check((bool)D(y, "done") && ((string)D(y, "message")).Contains("were added") && elevatedScripts.Count == 1, "rules added with one prompt", y);
            Equal(D(J(Get("/api/status")), "editions", "java", "rulesOk"), true, "status: rulesOk true right after", null);
            y = J(Post("/api/java/firewall", "{}"));
            Check((bool)D(y, "done") && ((string)D(y, "message")).Contains("already") && elevatedScripts.Count == 1, "rules already in place: no second prompt", y);
        }
        finally
        {
            InstallFakeFirewall();
            fakeRuleOutput = "DONE\n";
            fakeElevatedResult = null;
            P.GetField("javaRulesCheckedAt", SF).SetValue(null, DateTime.MinValue);
            P.GetField("javaRulesExist", SF).SetValue(null, null);
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
        }
    }

    // ================================================================ Bedrock players on the Java server (Geyser + Floodgate)
    static void JavaGeyserTests()
    {
        Console.WriteLine("--- Java: Bedrock players (Geyser)");
        var saved = ReadSettings();
        var javaRoot = Path.Combine(RootDir, "java");
        var javaExe = Path.Combine(javaRoot, "runtime", "bin", "java.exe");
        var plugins = Path.Combine(javaRoot, "plugins");
        var disabled = Path.Combine(javaRoot, "plugins-disabled");
        var state = Path.Combine(AppDir, "java");
        var access = P.Assembly.GetType("ServerPanel.Access", true);
        Func<string, bool, bool> ok = (o, need) => (bool)access.GetMethod("IsJavaRuleOutputOk", SF).Invoke(null, new object[] { o, need });
        Func<string, string, bool> floodgate = (n, p) => (bool)P.GetMethod("IsFloodgateName", SF).Invoke(null, new object[] { n, p });
        Func<string, string, string, bool> bedrock = (n, u, p) => (bool)P.GetMethod("IsBedrockJavaPlayer", SF).Invoke(null, new object[] { n, u, p });
        Func<bool, string, string> command = (add, n) => (string)P.GetMethod("JavaAllowlistCommand", SF).Invoke(null, new object[] { add, n });
        var calls = new List<string>();
        var starterField = P.GetField("javaUpdateStarter", SF);
        var waitField = P.GetField("updateStartWaitSeconds", SF);
        var oldStarter = starterField.GetValue(null);
        var oldWait = waitField.GetValue(null);
        bool starterResult = true;
        starterField.SetValue(null, new Func<string, bool>(a => { lock (calls) calls.Add(a); return starterResult; }));
        waitField.SetValue(null, 0);
        const string geyserRulesOk = "RULE|Inbound|Allow|True|2|TCP|25565|LocalSubnet\nRULE|Inbound|Block|True|5|Any|Any|Any\nRULE|Inbound|Allow|True|2|UDP|19132|LocalSubnet\nRULE|Inbound|Allow|True|2|TCP|19132|LocalSubnet\nDONE\n";
        try
        {
            // pure helpers
            Check(floodgate(".Steve", ".") && floodgate(".A", ".") && floodgate(".Steve_123456789", ".") && !floodgate(".Steve_1234567890", ".") && !floodgate("Steve", ".") && !floodgate(".", ".")
                && !floodgate(".Ste ve", ".") && !floodgate(".Steve", null) && floodgate("*Bob", "*") && !floodgate(".Bob", "*"), "IsFloodgateName: prefix + 1..(16 - prefix) letters, digits or _", null);
            Check(bedrock("Steve", "00000000-0000-0000-0009-01f64f65c7c3", null) && bedrock(".Steve", "", ".") && !bedrock("Steve", "069a79f4-44e9-4726-a5be-fca90e38aaf5", ".") && !bedrock(".Steve", "", null),
                "IsBedrockJavaPlayer: Floodgate UUID or (Geyser on) a prefixed name", null);
            Check(ok(geyserRulesOk, true) && ok(geyserRulesOk, false) && ok(JavaRulesOkOutput, false) && !ok(JavaRulesOkOutput, true), "IsJavaRuleOutputOk: 4 rules with Geyser; the 2 Java rules are enough only while Geyser is off", null);
            Check(!ok(geyserRulesOk.Replace("|UDP|19132|LocalSubnet", "|UDP|19132|Any"), true) && !ok(geyserRulesOk.Replace("|True|2|UDP|", "|True|6|UDP|"), true) && !ok(geyserRulesOk.Replace("|TCP|19132|", "|TCP|19133|"), true)
                && !ok(geyserRulesOk.Replace("DONE\n", "RULE|Inbound|Allow|True|7|Any|Any|Any\nDONE\n"), true) && !ok(geyserRulesOk.Replace("DONE\n", ""), true) && !ok(geyserRulesOk.Replace("RULE|Inbound|Block|True|5|Any|Any|Any\n", ""), true),
                "IsJavaRuleOutputOk: Geyser rules from anywhere / on Public / wrong port / extra rule / unfinished / no block rule refused", null);
            var script = (string)P.GetMethod("JavaFirewallScript", SF).Invoke(null, null);
            Check(script.Contains("'Java Server - local network (TCP 25565)'") && script.Contains("'Java Server - blocked on public and domain networks'")
                && script.Contains("'Java Server - Bedrock players via Geyser (UDP 19132)'") && script.Contains("'Java Server - Bedrock players via Geyser (TCP 19132)'")
                && script.Contains("-Direction Inbound -Action Allow -Profile Private -Program $program -Protocol UDP -LocalPort 19132 -RemoteAddress LocalSubnet")
                && script.Contains("-Direction Inbound -Action Allow -Profile Private -Program $program -Protocol TCP -LocalPort 19132 -RemoteAddress LocalSubnet")
                && !script.Contains("-Profile Public") && script.Contains(javaExe) && script.IndexOf("Geyser", StringComparison.Ordinal) < script.LastIndexOf("} catch {", StringComparison.Ordinal),
                "Java firewall script (one prompt): the Java rules plus UDP and TCP 19132 for Geyser, Private + local subnet only, inside the try", script);

            WriteSettings("{\"Language\":\"en\",\"ServerEdition\":\"java\"}");
            if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true);
            Equal(P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/java/geyser" }), true, "local only: /api/java/geyser", null);
            SetEdition("bedrock");
            var y = J(Post("/api/java/geyser", "{\"on\":true}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("Switch to the Java server") && calls.Count == 0, "Geyser refused for the Bedrock server", y);
            SetEdition("java");
            y = J(Post("/api/java/geyser", "{\"on\":true}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("not installed") && calls.Count == 0, "Geyser refused while Java is not installed", y);

            Directory.CreateDirectory(Path.GetDirectoryName(javaExe));
            File.WriteAllBytes(javaExe, new byte[] { 1 });
            File.WriteAllBytes(Path.Combine(javaRoot, "paper.jar"), new byte[] { 0x50, 0x4B, 3, 4 });
            File.WriteAllText(Path.Combine(javaRoot, "paper.json"), "{\"MinecraftVersion\":\"26.3\",\"Build\":273,\"JavaMajor\":25,\"Runtime\":\"jdk-25.0.1+8\",\"Flags\":[]}", new UTF8Encoding(false));
            File.WriteAllText(Path.Combine(javaRoot, "server.properties"), "white-list=false\r\nonline-mode=true\r\nlevel-name=world\r\n", new UTF8Encoding(false));
            var s = J(Get("/api/status"));
            Check((bool?)D(s, "editions", "java", "geyser", "enabled") == false && (bool?)D(s, "editions", "java", "geyser", "installed") == false && (int?)D(s, "editions", "java", "geyser", "port") == 19132
                && D(s, "editions", "java", "geyser", "prefix") == null && D(s, "editions", "java", "geyser", "version") == null, "status: Geyser off, not installed, port 19132", s);
            Equal(D(J(Get("/api/management")), "values", "javaGeyserEnabled"), false, "management: javaGeyserEnabled false by default", null);
            y = J(Post("/api/management", "{\"values\":{\"javaGeyserEnabled\":true}}"));
            Check(!(bool)D(y, "done") && !ReadSettings().Contains("JavaGeyserEnabled"), "javaGeyserEnabled cannot be set through /api/management (only /api/java/geyser installs the plugins)", y);
            foreach (var bad in new[] { "{}", "{\"on\":\"true\"}", "{\"on\":1}" })
            {
                y = J(Post("/api/java/geyser", bad));
                Check(!(bool)D(y, "done") && calls.Count == 0, "POST /api/java/geyser " + bad + " refused", y);
            }
            P.GetField("transferRunning", SF).SetValue(null, "test");
            y = J(Post("/api/java/geyser", "{\"on\":true}"));
            P.GetField("transferRunning", SF).SetValue(null, null);
            Check(!(bool)D(y, "done") && calls.Count == 0, "Geyser refused while a world transfer runs", y);
            y = J(Post("/api/java/geyser", "{\"on\":true}"));
            Check((bool)D(y, "done") && calls.Count == 1 && calls[0] == " -Geyser", "turning on starts java-update.ps1 -Geyser", new object[] { y, calls });
            starterResult = false;
            y = J(Post("/api/java/geyser", "{\"on\":true}"));
            Check(!(bool)D(y, "done") && calls.Count == 2, "a script that could not be started is reported", y);
            starterResult = true;

            // what java-update.ps1 -Geyser leaves behind (simulated): the two plugins, geyser.json and the setting
            Directory.CreateDirectory(plugins);
            File.WriteAllBytes(Path.Combine(plugins, "Geyser-Spigot.jar"), new byte[] { 0x50, 0x4B, 3, 4, 1 });
            File.WriteAllBytes(Path.Combine(plugins, "floodgate-spigot.jar"), new byte[] { 0x50, 0x4B, 3, 4, 2 });
            File.WriteAllText(Path.Combine(javaRoot, "geyser.json"), "{\"Installed\":\"2026-12-08T10:00:00\",\"Geyser\":{\"Version\":\"2.12.1\",\"Build\":1325,\"Sha256\":\"x\"},\"Floodgate\":{\"Version\":\"2.2.5\",\"Build\":141,\"Sha256\":\"y\"}}", new UTF8Encoding(false));
            WriteSettings("{\"Language\":\"en\",\"ServerEdition\":\"java\",\"JavaGeyserEnabled\":true}");
            s = J(Get("/api/status"));
            Check((bool?)D(s, "editions", "java", "geyser", "enabled") == true && (bool?)D(s, "editions", "java", "geyser", "installed") == true && (string)D(s, "editions", "java", "geyser", "prefix") == "."
                && (string)D(s, "editions", "java", "geyser", "version") == "Geyser 2.12.1 #1325, Floodgate 2.2.5 #141", "status: Geyser on, installed, default prefix, versions from geyser.json", s);
            Directory.CreateDirectory(Path.Combine(plugins, "floodgate"));
            File.WriteAllText(Path.Combine(plugins, "floodgate", "config.yml"), "# Floodgate\r\nusername-prefix: \"*\"\r\nreplace-spaces: true\r\n", new UTF8Encoding(false));
            Equal(D(J(Get("/api/status")), "editions", "java", "geyser", "prefix"), "*", "prefix read from plugins\\floodgate\\config.yml", null);
            File.WriteAllText(Path.Combine(plugins, "floodgate", "config.yml"), "username-prefix: \"abc\"\r\n", new UTF8Encoding(false));
            Check(D(J(Get("/api/status")), "editions", "java", "geyser", "prefix") == null, "an unusable prefix (letters) -> null (no Floodgate names accepted)", null);
            File.WriteAllText(Path.Combine(plugins, "floodgate", "config.yml"), "username-prefix: '.'\r\n", new UTF8Encoding(false));

            // allow-list and commands with Floodgate names
            Check(command(true, "Alex") == "whitelist add Alex" && command(false, "Alex") == "whitelist remove Alex", "allow-list command for a Java player: whitelist add/remove", null);
            Check(command(true, ".Steve") == "fwhitelist add Steve" && command(false, ".Steve") == "fwhitelist remove Steve", "allow-list command for an unknown Bedrock player: fwhitelist with the gamertag (no prefix)", null);
            File.WriteAllText(Path.Combine(javaRoot, "usercache.json"), "[{\"name\":\".Steve\",\"uuid\":\"00000000-0000-0000-0009-01F64F65C7C3\",\"expiresOn\":\"2027-01-01 00:00:00 +0000\"}]", new UTF8Encoding(false));
            Equal(command(true, ".steve"), "fwhitelist add 00000000-0000-0000-0009-01f64f65c7c3", "allow-list command for a known Bedrock player: fwhitelist with the Floodgate UUID", null);
            y = J(Post("/api/allowlist/add", "{\"name\":\".Steve\"}"));
            var wl = Path.Combine(javaRoot, "whitelist.json");
            var text = File.Exists(wl) ? File.ReadAllText(wl) : "";
            Check((bool)D(y, "done") && text.Contains("\"uuid\":\"00000000-0000-0000-0009-01f64f65c7c3\"") && text.Contains("\"name\":\".Steve\""), "stopped server: a known Bedrock player is written to whitelist.json with the Floodgate UUID", new object[] { y, text });
            y = J(Post("/api/allowlist/add", "{\"name\":\".Unknown\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("Start the server"), "stopped server: an unseen Bedrock player needs the running server", y);
            y = J(Post("/api/allowlist/add", "{\"name\":\"*Steve\"}"));
            Check(!(bool)D(y, "done") && ((string)D(y, "message")).Contains("prefix"), "a name with another prefix is refused; the message names the Floodgate prefix", y);

            // player history: the Bedrock flag
            Directory.CreateDirectory(state);
            File.WriteAllText(Path.Combine(state, "players.json"), "[{\"Name\":\".Steve\",\"Uuid\":\"00000000-0000-0000-0009-01f64f65c7c3\",\"LastJoin\":\"2026-12-02T10:00:00\",\"SessionCount\":1},{\"Name\":\"Alex\",\"Uuid\":\"aaaaaaaa-1111-2222-3333-444444444444\",\"LastJoin\":\"2026-12-01T09:00:00\"}]", new UTF8Encoding(false));
            var players = ((object[])D(J(Get("/api/players")), "players")).Cast<Dictionary<string, object>>().ToList();
            var bs = players.FirstOrDefault(x => (string)x["name"] == ".Steve");
            var ja = players.FirstOrDefault(x => (string)x["name"] == "Alex");
            Check(bs != null && ja != null && (bool)bs["bedrock"] && !(bool)ja["bedrock"], "player history: Bedrock flag for the Floodgate player only", players);

            // firewall: with Geyser on the 2 Java rules are not enough (the cached result is stale when the setting changes)
            fakeRuleOutput = JavaRulesOkOutput;
            P.GetField("javaRulesCheckedAt", SF).SetValue(null, DateTime.MinValue);
            object rulesOk = null;
            for (int i = 0; i < 50 && !(rulesOk is bool); i++)
            {
                rulesOk = D(J(Get("/api/status")), "editions", "java", "rulesOk");
                if (!(rulesOk is bool)) Thread.Sleep(100);
            }
            Equal(rulesOk, false, "status: rulesOk false with Geyser on while only the 2 Java rules exist", null);
            lock (elevatedScripts) elevatedScripts.Clear();
            P.GetField("elevatedRunner", SF).SetValue(null, new Func<string, string, string>((sc, cancelled) => { lock (elevatedScripts) elevatedScripts.Add(sc); fakeRuleOutput = geyserRulesOk; return null; }));
            y = J(Post("/api/java/firewall", "{}"));
            Check((bool)D(y, "done") && elevatedScripts.Count == 1 && elevatedScripts[0].Contains("Bedrock players via Geyser (UDP 19132)") && elevatedScripts[0].Contains("Java Server - local network (TCP 25565)"),
                "one prompt adds the Java and the Geyser rules", y);
            Equal(D(J(Get("/api/status")), "editions", "java", "rulesOk"), true, "status: rulesOk true with the 4 rules", null);

            // turning off: moved to plugins-disabled (not deleted); an older turned-off copy goes to update\old-geyser
            Directory.CreateDirectory(disabled);
            File.WriteAllBytes(Path.Combine(disabled, "Geyser-Spigot.jar"), new byte[] { 9 });
            y = J(Post("/api/java/geyser", "{\"on\":false}"));
            Check((bool)D(y, "done") && ((string)D(y, "message")).Contains("plugins-disabled") && !File.Exists(Path.Combine(plugins, "Geyser-Spigot.jar")) && !File.Exists(Path.Combine(plugins, "floodgate-spigot.jar"))
                && File.ReadAllBytes(Path.Combine(disabled, "Geyser-Spigot.jar")).Length == 5 && File.ReadAllBytes(Path.Combine(disabled, "floodgate-spigot.jar")).Length == 5
                && File.ReadAllBytes(Path.Combine(javaRoot, "update", "old-geyser", "Geyser-Spigot.jar"))[0] == 9 && Directory.Exists(Path.Combine(plugins, "floodgate")), "off: both plugins moved to java\\plugins-disabled, the older copy kept in update\\old-geyser, their settings stay", y);
            Check(ReadSettings().Contains("\"JavaGeyserEnabled\":false"), "off: JavaGeyserEnabled false", ReadSettings());
            s = J(Get("/api/status"));
            Check((bool?)D(s, "editions", "java", "geyser", "enabled") == false && (bool?)D(s, "editions", "java", "geyser", "disabledCopies") == true && D(s, "editions", "java", "geyser", "prefix") == null, "status: off, the turned-off copies are known", s);
            y = J(Post("/api/allowlist/add", "{\"name\":\".Steve\"}"));
            Check(!(bool)D(y, "done"), "Geyser off: Floodgate names are refused again", y);
            Equal(command(true, ".Steve"), "whitelist add .Steve", "Geyser off: no fwhitelist", null);
            y = J(Post("/api/java/geyser", "{\"on\":false}"));
            Check((bool)D(y, "done") && ((string)D(y, "message")).Contains("are off"), "off again: nothing to move", y);
        }
        finally
        {
            starterField.SetValue(null, oldStarter);
            waitField.SetValue(null, oldWait);
            InstallFakeFirewall();
            fakeRuleOutput = "DONE\n";
            fakeElevatedResult = null;
            P.GetField("javaRulesCheckedAt", SF).SetValue(null, DateTime.MinValue);
            P.GetField("javaRulesExist", SF).SetValue(null, null);
            P.GetField("transferRunning", SF).SetValue(null, null);
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            try { if (Directory.Exists(state)) Directory.Delete(state, true); } catch { }
        }
    }

    // ================================================================ second backup folder for the Java server (commit 9)
    static void JavaSecondBackupTests()
    {
        Console.WriteLine("--- Java: second backup folder");
        var saved = ReadSettings();
        var second = Path.Combine(Work, "second-java");
        try
        {
            Directory.CreateDirectory(second);
            File.WriteAllText(Path.Combine(second, "backup_2026-01-01_10-00-00.zip"), "bedrock copy");
            WriteSettings("{\"Language\":\"en\",\"SecondBackupFolder\":" + JsonString(second) + "}");
            SetEdition("java");
            var s2 = D(J(Get("/api/backups")), "second") as Dictionary<string, object>;
            Check(s2 != null && (string)s2["folder"] == Path.Combine(second, "Java") && (bool)s2["available"] && ((object[])s2["backups"]).Length == 0,
                "Java: the second folder's Java\\ subfolder is shown (not created yet: no copies, folder still available; the Bedrock copy is not listed)", s2);
            Check(!Directory.Exists(Path.Combine(second, "Java")), "listing created no Java\\ folder", null);
            Directory.CreateDirectory(Path.Combine(second, "Java"));
            File.WriteAllText(Path.Combine(second, "Java", "backup_2026-02-01_10-00-00.zip"), "java copy");
            s2 = D(J(Get("/api/backups")), "second") as Dictionary<string, object>;
            var names = s2 == null ? new List<string>() : ((object[])s2["backups"]).Select(o => (string)((Dictionary<string, object>)o)["name"]).ToList();
            Check(names.SequenceEqual(new[] { "backup_2026-02-01_10-00-00.zip" }), "Java: only the copies in Java\\ are listed", names);
            SetEdition("bedrock");
            s2 = D(J(Get("/api/backups")), "second") as Dictionary<string, object>;
            names = s2 == null ? new List<string>() : ((object[])s2["backups"]).Select(o => (string)((Dictionary<string, object>)o)["name"]).ToList();
            Check(s2 != null && (string)s2["folder"] == Path.Combine(second, "Bedrock") && names.SequenceEqual(new[] { "backup_2026-01-01_10-00-00.zip" }), "Bedrock: the Bedrock\\ subfolder is shown; a copy made before 3.4.2 directly in the folder is still listed", s2);
            Directory.CreateDirectory(Path.Combine(second, "Bedrock"));
            File.WriteAllText(Path.Combine(second, "Bedrock", "backup_2026-03-01_10-00-00.zip"), "bedrock copy");
            s2 = D(J(Get("/api/backups")), "second") as Dictionary<string, object>;
            names = s2 == null ? new List<string>() : ((object[])s2["backups"]).Select(o => (string)((Dictionary<string, object>)o)["name"]).ToList();
            Check(names.SequenceEqual(new[] { "backup_2026-03-01_10-00-00.zip", "backup_2026-01-01_10-00-00.zip" }), "Bedrock: copies in Bedrock\\ and older ones in the folder itself, newest first", names);
        }
        finally
        {
            SetEdition("bedrock");
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
            try { if (Directory.Exists(second)) Directory.Delete(second, true); } catch { }
        }
    }
}

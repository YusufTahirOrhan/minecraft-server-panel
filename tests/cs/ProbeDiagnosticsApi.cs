// Connection check through the panel (GET /api/diagnostics, disk in GET /api/status): every source of facts is a test hook here, so
// no PowerShell is started, no port table, firewall, network profile or drive of this computer is read.
using System;
using System.Collections;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;

static partial class ProbeFeatures
{
    const long DiagGB = 1L << 30, DiagMB = 1L << 20;
    static IList diagPorts;                       // the fake port table (List<PortOwner> of the panel's assembly)
    static string diagNetOutput = "DONE\n";       // what the fake network check script "prints"
    static readonly List<string> diagScripts = new List<string>();
    static long? diagFree = 100 * DiagGB;
    const string DiagBedrockRules = "RULE|bedrock|Inbound|Allow|True|2|UDP|19132,19133,7551|LocalSubnet\nRULE|bedrock|Inbound|Allow|True|2|TCP|19132|LocalSubnet\nRULE|bedrock|Inbound|Block|True|5|Any|Any|Any\n";
    const string DiagJavaRules = "RULE|java|Inbound|Allow|True|2|TCP|25565|LocalSubnet\nRULE|java|Inbound|Block|True|5|Any|Any|Any\nRULE|java|Inbound|Allow|True|2|UDP|19132|LocalSubnet\nRULE|java|Inbound|Allow|True|2|TCP|19132|LocalSubnet\n";

    // Installed from Main for every test (no test may run the real check script or read this computer's network).
    static void InstallFakeDiagnostics()
    {
        var po = P.Assembly.GetType("MinecraftServerPanel.Diagnostics.PortOwner", true);
        diagPorts = (IList)Activator.CreateInstance(typeof(List<>).MakeGenericType(po));
        var field = P.GetField("portReader", SF);
        field.SetValue(null, System.Linq.Expressions.Expression.Lambda(field.FieldType, System.Linq.Expressions.Expression.Constant(diagPorts, diagPorts.GetType())).Compile());
        P.GetField("netCheckRunner", SF).SetValue(null, new Func<string, string>(script => { lock (diagScripts) diagScripts.Add(script); return diagNetOutput; }));
        P.GetField("diskFree", SF).SetValue(null, new Func<string, long?>(path => diagFree));
        P.GetField("gatewayReader", SF).SetValue(null, new Func<HashSet<int>>(() => new HashSet<int> { 9 }));
        P.GetField("lanAddressReader", SF).SetValue(null, new Func<List<string>>(() => new List<string> { "192.168.1.20" }));
    }

    static void DiagPort(string protocol, bool v6, int port, int pid)
    {
        var po = diagPorts.GetType().GetGenericArguments()[0];
        var x = Activator.CreateInstance(po);
        po.GetField("Protocol").SetValue(x, protocol);
        po.GetField("IPv6").SetValue(x, v6);
        po.GetField("Address").SetValue(x, v6 ? "::" : "0.0.0.0");
        po.GetField("Port").SetValue(x, port);
        po.GetField("Pid").SetValue(x, pid);
        diagPorts.Add(x);
    }

    static Dictionary<string, object> DiagItem(Dictionary<string, object> y, string id)
    {
        var items = D(y, "items") as IEnumerable;   // object[] from JSON, List<object> straight from GetDiagnostics
        return items == null ? null : items.Cast<Dictionary<string, object>>().FirstOrDefault(x => (string)x["id"] == id);
    }
    static string DiagStatus(Dictionary<string, object> y, string id) { var x = DiagItem(y, id); return x == null ? null : (string)x["status"]; }
    static Dictionary<string, object> Diagnose() { return J(Get("/api/diagnostics?refresh=1")); }
    static void ResetDisk() { P.GetField("diskAt", SF).SetValue(null, DateTime.MinValue); }

    static void DiagnosticsApiTests()
    {
        Console.WriteLine("== connection check: API (fake hooks only)");
        var saved = ReadSettings();
        var versions = Path.Combine(AppDir, "versions.json");
        var versionsJava = Path.Combine(AppDir, "versions-java.json");
        var bedrockExe = Path.Combine(BedrockDir, "bedrock_server.exe");
        var statusPath = Path.Combine(AppDir, "status.json");
        var properties = Path.Combine(BedrockDir, "server.properties");
        var savedProperties = File.ReadAllText(properties);
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            Check(!(bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/diagnostics" }), "GET /api/diagnostics is allowed for phones (read-only)", null);
            // A Bedrock server whose exe carries a version: this probe's own exe (its version is far above any Bedrock version).
            File.Copy(Path.Combine(AppDir, "ServerPanel.exe"), bedrockExe, true);
            var installed = System.Diagnostics.FileVersionInfo.GetVersionInfo(bedrockExe).FileVersion;
            File.WriteAllText(versions, "{\"stable\":\"1.26.70.3\",\"lastCheck\":\"" + DateTime.Now.ToString("s") + "\"}", new UTF8Encoding(false));
            diagNetOutput = DiagBedrockRules + "PROFILE|9|Private|Wi-Fi\nFWPROFILE|Private|True|True\nDONE\n";
            diagPorts.Clear();
            diagFree = 100 * DiagGB;
            lock (diagScripts) diagScripts.Clear();

            var y = Diagnose();
            Check((bool)D(y, "done") && (string)D(y, "edition") == "bedrock" && (bool)D(y, "local") && D(y, "checkedAt") is string && (string)D(y, "overall") == "ok",
                "Bedrock, server off: answered, overall ok", y);
            Check(DiagStatus(y, "server") == "skip" && DiagStatus(y, "ports") == "skip" && DiagStatus(y, "firewallRules") == "ok" && DiagStatus(y, "firewallBlock") == "ok"
                && DiagStatus(y, "firewallProfile") == "ok" && DiagStatus(y, "networkProfile") == "ok" && DiagStatus(y, "addresses") == "ok" && DiagStatus(y, "disk") == "ok",
                "server off: server/ports skipped; rules, profile, address and disk ok", y);
            Check(DiagStatus(y, "version") == "ok" && (string)D(DiagItem(y, "version"), "params", "installed") == installed, "version: the installed exe's version against versions.json", DiagItem(y, "version"));
            string script;
            lock (diagScripts) script = diagScripts.Count == 1 ? diagScripts[0] : null;
            Check(script != null && script.Contains("Get-NetFirewallRule -Group $group") && script.Contains("Get-NetConnectionProfile") && script.Contains("Get-NetFirewallProfile -PolicyStore ActiveStore -Name Private")
                && script.Contains(bedrockExe) && script.Contains(Path.Combine(RootDir, @"java\runtime\bin\java.exe"))
                && !new[] { "New-NetFirewall", "Set-Net", "Remove-Net", "Enable-Net", "Disable-Net", "Copy-Net", "Rename-Net" }.Any(w => script.Contains(w)),
                "one check script: read-only (no New-/Set-/Remove-/Enable-/Disable- Net cmdlets), this install's programs", script);

            Console.WriteLine("== connection check: cache, phones");
            Check((string)D(J(Get("/api/diagnostics")), "overall") == "ok" && diagScripts.Count == 1, "a second request within 20 s is answered from the cache (no second PowerShell)", diagScripts.Count);
            diagNetOutput = DiagBedrockRules + "PROFILE|9|Public|Wi-Fi\nFWPROFILE|Private|True|True\nDONE\n";
            var phone = (Dictionary<string, object>)P.GetMethod("GetDiagnostics", SF).Invoke(null, new object[] { false, false });
            Check(diagScripts.Count == 1 && !(bool)phone["local"] && DiagStatus(phone, "networkProfile") == "ok", "a phone gets the kept result (it cannot start a new run), local false", phone);
            y = Diagnose();
            Check(diagScripts.Count == 2 && DiagStatus(y, "networkProfile") == "fail" && (string)D(DiagItem(y, "networkProfile"), "fix") == "network" && (string)D(y, "overall") == "fail",
                "refresh from the computer: run again; a Public network with a gateway -> fail, fix network", DiagItem(y, "networkProfile"));
            diagNetOutput = DiagBedrockRules.Replace("RULE|bedrock|Inbound|Block|True|5|Any|Any|Any\n", "") + "BLOCK|bedrock|2\nPROFILE|9|Private|Wi-Fi\nFWPROFILE|Private|True|False\nDONE\n";
            y = Diagnose();
            Check(DiagStatus(y, "firewallRules") == "warn" && (string)D(DiagItem(y, "firewallRules"), "fix") == "firewall" && DiagStatus(y, "firewallBlock") == "fail" && DiagStatus(y, "firewallProfile") == "fail",
                "missing block rule -> rules warn; a Windows-made Block rule and 'block all incoming' -> fail", y);
            diagNetOutput = "RULE|bedrock|Inbound|Allow|True|2|TCP|19132|LocalSubnet\nERROR|Access is denied\n";
            y = Diagnose();
            Check((bool)D(y, "done") && DiagStatus(y, "firewallRules") == "unknown" && DiagStatus(y, "networkProfile") == "unknown", "an unfinished check script: unknown, never an error", y);
            P.GetField("netCheckRunner", SF).SetValue(null, new Func<string, string>(s => { throw new InvalidOperationException("boom"); }));
            y = Diagnose();
            Check((bool)D(y, "done") && DiagStatus(y, "firewallBlock") == "unknown", "the check script throws: unknown, never an error", y);
            InstallFakeDiagnostics();
            diagNetOutput = DiagBedrockRules + "PROFILE|9|Private|Wi-Fi\nFWPROFILE|Private|True|True\nDONE\n";

            Console.WriteLine("== connection check: ports");
            DiagPort("UDP", false, 19132, 999999);
            y = Diagnose();
            Check(DiagStatus(y, "ports") == "fail" && (int)D(DiagItem(y, "ports"), "params", "port") == 19132, "server off, another program holds UDP 19132: fail", DiagItem(y, "ports"));
            diagPorts.Clear();
            File.WriteAllText(versions, "{\"stable\":\"999.0.0.0\",\"lastCheck\":\"" + DateTime.Now.ToString("s") + "\"}", new UTF8Encoding(false));
            File.WriteAllText(properties, savedProperties + "enable-lan-visibility=false\r\nallow-list=true\r\nmax-players=2\r\n", new UTF8Encoding(false));
            bool ran = WithServerRunning(() =>
            {
                File.WriteAllText(statusPath, "{\"Status\":\"running\",\"Edition\":\"bedrock\",\"ServerPid\":4242,\"PlayerDetails\":[{\"Name\":\"A\"},{\"Name\":\"B\"}]}", new UTF8Encoding(false));
                DiagPort("UDP", false, 19132, 4242);
                DiagPort("UDP", true, 19133, 4242);
                var z = Diagnose();
                Check(DiagStatus(z, "server") == "ok" && DiagStatus(z, "ports") == "ok", "running, both ports owned by status.json's ServerPid: ok", z);
                Check(DiagStatus(z, "version") == "fail" && (string)D(DiagItem(z, "version"), "params", "latest") == "999.0.0.0" && (string)D(DiagItem(z, "version"), "fix") == "versionCard",
                    "an older server than versions.json's stable: fail, points to the Version card", DiagItem(z, "version"));
                Check(DiagStatus(z, "lanVisibility") == "warn" && DiagStatus(z, "allowlist") == "info" && DiagStatus(z, "full") == "warn", "enable-lan-visibility=false, allow-list on, 2/2 players", z);
                diagPorts.RemoveAt(1);
                z = Diagnose();
                Check(DiagStatus(z, "portsClosed") == "warn" && (int)D(DiagItem(z, "portsClosed"), "params", "port") == 19133, "IPv6 port missing: warn", DiagItem(z, "portsClosed"));
                diagPorts.Clear();
                z = Diagnose();
                Check(DiagStatus(z, "portsClosed") == "fail", "running but not listening on 19132: fail", DiagItem(z, "portsClosed"));
            });
            if (!ran) Check(false, "server-running checks could not run (lock exists)", null);
            File.Delete(statusPath);
            File.WriteAllText(properties, savedProperties, new UTF8Encoding(false));

            Console.WriteLine("== connection check: disk");
            diagFree = 3 * DiagGB;
            ResetDisk();
            var st = J(Get("/api/status"));
            Check((string)D(st, "disk", "level") == "warn" && Convert.ToInt64(D(st, "disk", "free")) == 3 * DiagGB && D(st, "disk", "drive") is string, "status: 3 GB free -> warn", D(st, "disk"));
            diagFree = 400 * DiagMB;
            Check((string)D(J(Get("/api/status")), "disk", "level") == "warn", "status: the free space is kept for a minute", null);
            ResetDisk();
            Check((string)D(J(Get("/api/status")), "disk", "level") == "fail" && DiagStatus(Diagnose(), "disk") == "fail", "400 MB free -> fail (status and the check)", null);
            File.WriteAllBytes(Path.Combine(BedrockDir, "backups", "backup_2099-12-31_23-59-59.zip"), new byte[1000]);
            diagFree = null;
            ResetDisk();
            st = J(Get("/api/status"));
            Check(D(st, "disk", "level") == null && D(st, "disk", "free") == null && Convert.ToInt64(D(st, "disk", "backupBytes")) == 1000, "free space unknown: no level; the newest backup's size", D(st, "disk"));
            Check(DiagStatus(Diagnose(), "disk") == "unknown", "the check: disk unknown", null);
            File.Delete(Path.Combine(BedrockDir, "backups", "backup_2099-12-31_23-59-59.zip"));
            diagFree = 100 * DiagGB;
            ResetDisk();

            Console.WriteLine("== connection check: Java + Geyser");
            SetEdition("java");
            WriteSettings("{\"Language\":\"en\",\"ServerEdition\":\"java\",\"JavaGeyserEnabled\":true}");
            File.WriteAllText(versionsJava, "{\"Time\":\"" + DateTime.Now.ToString("s") + "\",\"GeyserUpdate\":true}", new UTF8Encoding(false));
            diagNetOutput = DiagJavaRules + "PROFILE|9|Private|Wi-Fi\nFWPROFILE|Private|True|True\nDONE\n";
            y = Diagnose();
            Check((string)D(y, "edition") == "java" && DiagStatus(y, "firewallRules") == "ok" && DiagStatus(y, "geyserVersion") == "warn" && DiagStatus(y, "joinGeyser") == "info"
                && DiagStatus(y, "joinJava") == "info" && DiagStatus(y, "version") == null, "Java + Geyser: java.exe rules with the Geyser rules ok; a newer Geyser -> warn", y);
            diagNetOutput = DiagJavaRules.Replace("RULE|java|Inbound|Allow|True|2|UDP|19132|LocalSubnet\n", "") + "DONE\n";
            Check(DiagStatus(Diagnose(), "firewallRules") == "warn", "Geyser on but its UDP rule missing: warn", null);

            Console.WriteLine("== Geyser config.yml (read only)");
            var geyserFolder = Path.Combine(RootDir, "java", "plugins", "Geyser-Spigot");
            var geyserConfig = Path.Combine(geyserFolder, "config.yml");
            bool geyserExisted = Directory.Exists(Path.Combine(RootDir, "java"));
            Directory.CreateDirectory(geyserFolder);
            try
            {
                st = J(Get("/api/status"));
                Check(Convert.ToInt32(D(st, "editions", "java", "geyser", "port")) == 19132 && ((object[])D(st, "editions", "java", "geyser", "warnings")).Length == 0, "no config.yml: port 19132, no warnings", D(st, "editions", "java", "geyser"));
                var bytes = Encoding.UTF8.GetBytes("bedrock:\r\n  address: 127.0.0.1\r\n  port: 19140\r\n  transport: nethernet\r\njava:\r\n  auth-type: floodgate\r\n");
                File.WriteAllBytes(geyserConfig, bytes);
                var written = new DateTime(2026, 1, 2, 3, 4, 5, DateTimeKind.Utc);
                File.SetLastWriteTimeUtc(geyserConfig, written);
                st = J(Get("/api/status"));
                var warnings = string.Join(",", ((object[])D(st, "editions", "java", "geyser", "warnings")).Cast<string>());
                Check(Convert.ToInt32(D(st, "editions", "java", "geyser", "port")) == 19140 && warnings == "address,port", "status: the real port from config.yml and its warnings", D(st, "editions", "java", "geyser"));
                diagNetOutput = DiagJavaRules + "DONE\n";
                DiagPort("UDP", false, 19140, 999998);
                y = Diagnose();
                var items = ((object[])D(y, "items")).Cast<Dictionary<string, object>>().ToList();
                Check(items.Count(x => (string)x["id"] == "geyserConfig") == 2 && Convert.ToInt32(D(DiagItem(y, "joinGeyser"), "params", "port")) == 19140
                    && Convert.ToInt32(D(DiagItem(y, "customPort"), "params", "port")) == 19140 && Convert.ToInt32(D(DiagItem(y, "ports"), "params", "port")) == 19140,
                    "the check: two Geyser warnings, the join text, the changed-port warning and the port owner use 19140", y);
                diagPorts.Clear();
                Check(File.ReadAllBytes(geyserConfig).SequenceEqual(bytes) && File.GetLastWriteTimeUtc(geyserConfig) == written && Directory.GetFiles(geyserFolder).Length == 1,
                    "config.yml is only read: same bytes, same time, no other file", null);
            }
            finally
            {
                try { if (geyserExisted) File.Delete(geyserConfig); else Directory.Delete(Path.Combine(RootDir, "java"), true); } catch { }
            }
        }
        finally
        {
            InstallFakeDiagnostics();
            diagNetOutput = "DONE\n";
            diagFree = 100 * DiagGB;
            ResetDisk();
            P.GetField("diagnosticsCache", SF).SetValue(null, null);
            P.GetField("javaRulesCheckedAt", SF).SetValue(null, DateTime.MinValue);
            P.GetField("javaRulesExist", SF).SetValue(null, null);
            SetEdition("bedrock");
            foreach (var p in new[] { versions, versionsJava, bedrockExe, statusPath }) try { if (File.Exists(p)) File.Delete(p); } catch { }
            File.WriteAllText(properties, savedProperties, new UTF8Encoding(false));
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }

    // POST /api/diagnostics/fix: the elevated (UAC) step is the fake from InstallFakeFirewall (it only records the script), so no
    // prompt appears and this computer's network profile and firewall are never changed.
    static void DiagnosticsFixTests()
    {
        Console.WriteLine("== connection check: fixes (fake elevated step)");
        var saved = ReadSettings();
        var bedrockExe = Path.Combine(BedrockDir, "bedrock_server.exe");
        var javaRoot = Path.Combine(RootDir, "java");
        var javaExe = Path.Combine(javaRoot, "runtime", "bin", "java.exe");
        bool javaExisted = Directory.Exists(javaRoot);
        const string profiles = "PROFILE|9|Public|Wi-Fi\nPROFILE|30|Public|vEthernet (Default Switch)\nFWPROFILE|Private|True|True\nDONE\n";
        const string fixedProfiles = "PROFILE|9|Private|Wi-Fi\nPROFILE|30|Public|vEthernet (Default Switch)\nFWPROFILE|Private|True|True\nDONE\n";
        Func<string, Dictionary<string, object>> fix = body => J(Post("/api/diagnostics/fix", body));
        Func<int> prompts = () => { lock (elevatedScripts) return elevatedScripts.Count; };
        Func<string> lastScript = () => { lock (elevatedScripts) return elevatedScripts.Count > 0 ? elevatedScripts[elevatedScripts.Count - 1] : null; };
        try
        {
            WriteSettings("{\"Language\":\"en\"}");
            Check((bool)P.GetMethod("IsLocalOnly", SF).Invoke(null, new object[] { "/api/diagnostics/fix" }), "POST /api/diagnostics/fix is local-only (phones get 403)", null);
            File.WriteAllBytes(bedrockExe, new byte[] { 1 });
            lock (elevatedScripts) elevatedScripts.Clear();
            fakeElevatedResult = null;

            foreach (var bad in new[] { "{}", "{\"network\":false,\"firewall\":false}", "{\"network\":\"yes\"}", "{\"firewall\":1}" })
            {
                var y = fix(bad);
                Check(!(bool)D(y, "done") && prompts() == 0, "invalid request refused without a prompt: " + bad, y);
            }

            diagNetOutput = "RULE|bedrock|Inbound|Allow|True|2|TCP|19132|LocalSubnet\nERROR|Access is denied\n";
            var r = fix("{\"network\":true,\"firewall\":true}");
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("nothing was changed") && prompts() == 0, "state unreadable: refused, no prompt", r);

            Console.WriteLine("== connection check: fixes, Bedrock");
            diagNetOutput = "RULE|bedrock|Inbound|Allow|True|2|TCP|19132|LocalSubnet\n" + profiles;
            fakeElevatedResult = "cancel";
            r = fix("{\"network\":true,\"firewall\":true}");
            var script = lastScript();
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("'Yes'") && prompts() == 1, "prompt declined: refused with the 'Yes' hint, one prompt for both fixes", r);
            Check(script != null && script.Contains("Set-NetConnectionProfile -InterfaceIndex 9 -NetworkCategory Private") && !script.Contains("-InterfaceIndex 30")
                && script.Contains("'Bedrock Server - local network (UDP 19132, 19133, 7551)'") && script.Contains("'Bedrock Server - local network (TCP 19132)'") && script.Contains("'Bedrock Server - blocked on public and domain networks'")
                && script.Contains("-Direction Inbound -Action Allow -Profile Private -Program $program -Protocol UDP -LocalPort 19132,19133,7551 -RemoteAddress LocalSubnet")
                && script.Contains("-Direction Inbound -Action Allow -Profile Private -Program $program -Protocol TCP -LocalPort 19132 -RemoteAddress LocalSubnet")
                && script.Contains("-Direction Inbound -Action Block -Profile Domain,Public -Program $program") && script.Contains("$group = 'Minecraft Server Panel'")
                && script.Contains("$program = '" + bedrockExe + "'") && !script.Contains("java.exe") && !script.Contains("ServerPanel.exe")
                && !script.Contains("Get-NetFirewallApplicationFilter -Program") && script.IndexOf("Set-NetConnectionProfile", StringComparison.Ordinal) < script.IndexOf("} catch { $code = 1 }", StringComparison.Ordinal),
                "one script: the Public network with a gateway made Private (not the virtual adapter), the three Bedrock rules of this install recreated in the group only", script);
            Check(DiagStatus(Diagnose(), "networkProfile") == "fail", "declined: nothing changed (the check still sees Public)", null);

            fakeElevatedResult = null;
            r = fix("{\"network\":true}");
            script = lastScript();
            Check(prompts() == 2 && script.Contains("Set-NetConnectionProfile -InterfaceIndex 9 -NetworkCategory Private") && !script.Contains("New-NetFirewallRule") && !script.Contains("Remove-NetFirewallRule"),
                "network only: no firewall change in the script", script);
            Check(!(bool)D(r, "done") && ((string)D(r, "message")).Contains("could not be verified") && D(r, "diagnostics") is Dictionary<string, object>,
                "the step ran but the network is still Public: reported, with the fresh check", r);

            P.GetField("elevatedRunner", SF).SetValue(null, new Func<string, string, string>((s, cancelled) =>
            {
                lock (elevatedScripts) elevatedScripts.Add(s);
                diagNetOutput = DiagBedrockRules + fixedProfiles;
                return null;
            }));
            r = fix("{\"network\":true,\"firewall\":true}");
            var after = D(r, "diagnostics") as Dictionary<string, object>;
            Check((bool)D(r, "done") && ((string)D(r, "message")).StartsWith("Fixed") && prompts() == 3 && after != null && DiagStatus(after, "networkProfile") == "ok" && DiagStatus(after, "firewallRules") == "ok",
                "fixed with one prompt: the answer carries the fresh check (network Private, rules ok)", r);
            r = fix("{\"network\":true,\"firewall\":true}");
            Check((bool)D(r, "done") && ((string)D(r, "message")).Contains("nothing left") && prompts() == 3, "nothing left to fix: no prompt", r);
            InstallFakeFirewall();

            diagNetOutput = DiagBedrockRules.Replace("RULE|bedrock|Inbound|Block|True|5|Any|Any|Any\n", "") + "BLOCK|bedrock|2\n" + fixedProfiles;
            r = fix("{\"firewall\":true}");
            script = lastScript();
            Check(prompts() == 4 && script.Contains("'Bedrock Server - blocked on public and domain networks'") && !script.Contains("Set-NetConnectionProfile"),
                "firewall only: the rules recreated, the network left alone (a Windows-made block rule is never removed)", script);
            File.Delete(bedrockExe);
            r = fix("{\"firewall\":true}");
            Check((bool)D(r, "done") && prompts() == 4, "no bedrock_server.exe: no rules to create, no prompt", r);

            Console.WriteLine("== connection check: fixes, Java");
            SetEdition("java");
            WriteSettings("{\"Language\":\"en\",\"ServerEdition\":\"java\",\"JavaGeyserEnabled\":true}");
            Directory.CreateDirectory(Path.GetDirectoryName(javaExe));
            File.WriteAllBytes(javaExe, new byte[] { 1 });
            diagNetOutput = "RULE|java|Inbound|Allow|True|2|TCP|25565|LocalSubnet\nRULE|java|Inbound|Block|True|5|Any|Any|Any\n" + profiles;
            r = fix("{\"network\":true,\"firewall\":true}");
            script = lastScript();
            Check(prompts() == 5 && script.Contains("'Java Server - local network (TCP 25565)'") && script.Contains("'Java Server - Bedrock players via Geyser (UDP 19132)'")
                && script.Contains("$program = '" + javaExe + "'") && script.Contains("Set-NetConnectionProfile -InterfaceIndex 9 -NetworkCategory Private") && !script.Contains("bedrock_server.exe"),
                "Java + Geyser without the Geyser rules: the Java and Geyser rules and the network in one script", script);
            diagNetOutput = DiagJavaRules + fixedProfiles;
            r = fix("{\"firewall\":true}");
            Check((bool)D(r, "done") && prompts() == 5, "Java rules complete: nothing to fix", r);
        }
        finally
        {
            InstallFakeFirewall();
            fakeElevatedResult = null;
            diagNetOutput = "DONE\n";
            P.GetField("diagnosticsCache", SF).SetValue(null, null);
            P.GetField("javaRulesCheckedAt", SF).SetValue(null, DateTime.MinValue);
            P.GetField("javaRulesExist", SF).SetValue(null, null);
            SetEdition("bedrock");
            try { if (File.Exists(bedrockExe)) File.Delete(bedrockExe); } catch { }
            try { if (!javaExisted && Directory.Exists(javaRoot)) Directory.Delete(javaRoot, true); } catch { }
            if (saved == null) { if (File.Exists(SettingsFile)) File.Delete(SettingsFile); }
            else WriteSettings(saved);
        }
    }
}

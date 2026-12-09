// Connection check parts of app\src\Diagnostics.cs compiled on their own: port table decoding on hand-built buffers, the network
// check output parser, the Bedrock firewall rule set, the disk thresholds and the item builder. Nothing of this computer is read.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;
using MinecraftServerPanel.Diagnostics;

static class ProbeDiagnostics
{
    static int good, bad;
    const long MB = 1L << 20, GB = 1L << 30;

    static void Check(bool condition, string name, object extra = null)
    {
        if (condition) good++; else bad++;
        Console.WriteLine((condition ? "  ok   " : "  BAD  ") + name + (condition || extra == null ? "" : "  -> " + (extra is string ? (string)extra : new JavaScriptSerializer().Serialize(extra))));
    }

    static int Main()
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        foreach (var t in new Action[] { PortTableTests, ParserTests, RuleSetTests, DiskTests, ReportTests, GeyserConfigTests })
        {
            try { t(); }
            catch (Exception e) { bad++; Console.WriteLine("EXCEPTION " + e); }
        }
        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }

    // ---------------------------------------------------------------- port tables (MIB_*ROW_OWNER_PID layouts)
    static void Dword(List<byte> b, int v) { b.AddRange(BitConverter.GetBytes(v)); }
    static void Port(List<byte> b, int port) { b.Add((byte)(port >> 8)); b.Add((byte)(port & 255)); b.Add(0x12); b.Add(0x34); }   // network order, junk above

    static void PortTableTests()
    {
        Console.WriteLine("== port tables");
        var u4 = new List<byte>();
        Dword(u4, 2);
        u4.AddRange(new byte[] { 192, 168, 1, 20 }); Port(u4, 19132); Dword(u4, 4242);
        u4.AddRange(new byte[] { 0, 0, 0, 0 }); Port(u4, 25565); Dword(u4, 77);
        var l = PortTable.DecodeUdp4(u4.ToArray());
        Check(l.Count == 2 && l[0].Protocol == "UDP" && !l[0].IPv6 && l[0].Address == "192.168.1.20" && l[0].Port == 19132 && l[0].Pid == 4242
            && l[1].Address == "0.0.0.0" && l[1].Port == 25565 && l[1].Pid == 77, "UDP IPv4 rows: address, port in network byte order (upper bytes ignored), PID", l);
        var truncated = u4.Take(4 + 12 + 5).ToArray();
        Check(PortTable.DecodeUdp4(truncated).Count == 1, "a row count larger than the buffer: only whole rows", null);
        Check(PortTable.DecodeUdp4(new byte[0]).Count == 0 && PortTable.DecodeUdp4(null).Count == 0, "empty or missing buffer: no rows", null);

        var u6 = new List<byte>();
        Dword(u6, 1);
        var v6 = new byte[16]; v6[0] = 0xfe; v6[1] = 0x80; v6[15] = 1;
        u6.AddRange(v6); Dword(u6, 5); Port(u6, 19133); Dword(u6, 4242);
        l = PortTable.DecodeUdp6(u6.ToArray());
        Check(l.Count == 1 && l[0].IPv6 && l[0].Port == 19133 && l[0].Pid == 4242 && l[0].Address.StartsWith("fe80::1"), "UDP IPv6 row: 16-byte address, scope, port, PID", l);

        var t4 = new List<byte>();
        Dword(t4, 1);
        Dword(t4, 2); t4.AddRange(new byte[] { 127, 0, 0, 1 }); Port(t4, 19150); Dword(t4, 0); Dword(t4, 0); Dword(t4, 31337);
        l = PortTable.DecodeTcp4(t4.ToArray());
        Check(l.Count == 1 && l[0].Protocol == "TCP" && l[0].Address == "127.0.0.1" && l[0].Port == 19150 && l[0].Pid == 31337, "TCP IPv4 row: state, address, port, remote, PID", l);

        var t6 = new List<byte>();
        Dword(t6, 1);
        t6.AddRange(new byte[16]); Dword(t6, 0); Port(t6, 25565); t6.AddRange(new byte[16]); Dword(t6, 0); Dword(t6, 0); Dword(t6, 2); Dword(t6, 9001);
        l = PortTable.DecodeTcp6(t6.ToArray());
        Check(l.Count == 1 && l[0].IPv6 && l[0].Address == "::" && l[0].Port == 25565 && l[0].Pid == 9001, "TCP IPv6 row: 56 bytes, port at 20, PID at 52", l);
    }

    // ---------------------------------------------------------------- network check output
    const string BedrockOk = "RULE|bedrock|Inbound|Allow|True|2|UDP|7551,19132,19133|LocalSubnet\nRULE|bedrock|Inbound|Allow|True|2|TCP|19132|LocalSubnet\nRULE|bedrock|Inbound|Block|True|5|Any|Any|Any\n";

    static void ParserTests()
    {
        Console.WriteLine("== network check output");
        Check(NetCheck.Parse(null) == null, "no output: null (unknown)", null);
        var r = NetCheck.Parse(BedrockOk + "RULE|java|Inbound|Allow|True|2|TCP|25565|LocalSubnet\r\nBLOCK|bedrock|4\nBLOCK|bedrock|2\nBLOCK|java|0\nBLOCK|java|x\n"
            + "PROFILE|9|Public|Wi-Fi\nPROFILE|12|Private|Ethernet|2\nFWPROFILE|Private|True|False\nDONE\n");
        Check(r.Done && r.Error == null, "DONE read", null);
        Check(r.RulesOf("bedrock").Count == 3 && r.RulesOf("java").Count == 1 && r.RulesOf("panel").Count == 0 && r.RulesOf("bedrock")[1] == "Inbound|Allow|True|2|TCP|19132|LocalSubnet",
            "RULE lines grouped by program, the key removed", r.Rules);
        Check(r.PrivateBlocks("bedrock") == 1 && r.PrivateBlocks("java") == 1 && r.PrivateBlocks("panel") == 0,
            "BLOCK: Public only (4) ignored, Private (2) and every profile (0) counted, a broken mask skipped", r.Blocks);
        Check(r.Profiles.Count == 2 && r.Profiles[0].Index == 9 && r.Profiles[0].Category == "Public" && r.Profiles[0].Alias == "Wi-Fi" && r.Profiles[1].Alias == "Ethernet|2",
            "PROFILE lines: index, category, alias", r.Profiles);
        Check(r.PrivateFirewallOn == true && r.PrivateAllowsRules == false, "FWPROFILE: firewall on, inbound rules not allowed", null);
        Check(r.RuleOutput("java") == "RULE|Inbound|Allow|True|2|TCP|25565|LocalSubnet\nDONE\n", "RuleOutput: the panel's older RULE format with DONE", r.RuleOutput("java"));
        r = NetCheck.Parse(BedrockOk + "ERROR|Access is denied\n");
        Check(!r.Done && r.Error == "Access is denied" && r.RuleOutput("bedrock").IndexOf("DONE", StringComparison.Ordinal) < 0, "ERROR line: not done, the message kept, no DONE in RuleOutput", null);
        r = NetCheck.Parse("FWPROFILE|Private|NotConfigured|NotConfigured\nERROR\nDONE");
        Check(r.Done && r.PrivateFirewallOn == null && r.PrivateAllowsRules == null && r.Error == "", "NotConfigured: unknown; a bare ERROR line does not throw", null);
    }

    static void RuleSetTests()
    {
        Console.WriteLine("== Bedrock firewall rule set (setup.ps1 $ServerRules)");
        Func<string, bool> ok = s => NetCheck.IsBedrockRuleSetOk(NetCheck.Parse(s + "DONE\n").RulesOf("bedrock"));
        Check(ok(BedrockOk), "the three rules, UDP ports in any order", null);
        Check(ok(BedrockOk.Replace("7551,19132,19133", "19132, 19133, 7551")), "UDP ports with spaces", null);
        Check(!ok(BedrockOk.Replace("RULE|bedrock|Inbound|Block|True|5|Any|Any|Any\n", "")), "block rule missing", null);
        Check(!ok(BedrockOk + "RULE|bedrock|Inbound|Allow|True|2|TCP|19133|LocalSubnet\n"), "an extra rule", null);
        Check(!ok(BedrockOk.Replace("|2|TCP|19132|LocalSubnet", "|2|TCP|19132|Any")), "TCP allowed from anywhere", null);
        Check(!ok(BedrockOk.Replace("|2|UDP|", "|6|UDP|")), "UDP allowed on Public too", null);
        Check(!ok(BedrockOk.Replace("Allow|True|2|TCP", "Allow|False|2|TCP")), "a disabled rule", null);
        Check(!ok(BedrockOk.Replace("7551,19132,19133", "19132,19133")), "UDP 7551 missing", null);
        Check(!ok(BedrockOk.Replace("Inbound|Block|True|5", "Inbound|Block|True|4")), "block rule only on Public", null);
        Check(!NetCheck.IsBedrockRuleSetOk(null) && !NetCheck.IsBedrockRuleSetOk(new List<string>()), "no rules", null);
    }

    static void DiskTests()
    {
        Console.WriteLine("== disk thresholds");
        Func<long, long, string> level = DiskSpace.Level;
        Check(level(GB - 1, 0) == "fail" && level(GB, 0) == "warn" && level(5 * GB - 1, 0) == "warn" && level(5 * GB, 0) == "ok", "no backup: fail below 1 GB, warn below 5 GB", null);
        Check(DiskSpace.FailBelow(300 * MB) == GB && DiskSpace.WarnBelow(300 * MB) == 5 * GB && level(GB - 1, 300 * MB) == "fail" && level(5 * GB, 300 * MB) == "ok",
            "300 MB backup: the minimums apply (1.2 x 300 MB + 512 MB < 1 GB, 3 x 300 MB + 1 GB < 5 GB)", null);
        long fail = 6 * GB + 512 * MB, warn = 16 * GB;
        Check(DiskSpace.FailBelow(5 * GB) == fail && DiskSpace.WarnBelow(5 * GB) == warn, "5 GB backup: fail below 6.5 GB, warn below 16 GB", null);
        Check(level(fail - 1, 5 * GB) == "fail" && level(fail, 5 * GB) == "warn" && level(warn - 1, 5 * GB) == "warn" && level(warn, 5 * GB) == "ok", "5 GB backup: the boundaries", null);
        Check(level(0, -5) == "fail" && DiskSpace.FailBelow(-5) == GB, "a negative size counts as none", null);
    }

    // ---------------------------------------------------------------- Geyser config.yml (read only)
    const string GeyserFull = "# Geyser configuration\r\nbedrock:\r\n  # The IP address that will listen for connections.\r\n  address: 0.0.0.0\r\n  port: 19133   # changed\r\n"
        + "  clone-remote-port: false\r\n  motd1: \"Geyser: a server\"\r\n  transport: both\r\n  signaling:\r\n    mode: nxs\r\n    advertise-addresses:\r\n      - 192.168.1.20\r\n"
        + "java:\r\n  address: auto\r\n  port: 25565\r\n  auth-type: floodgate\r\n";

    static void GeyserConfigTests()
    {
        Console.WriteLine("== Geyser config.yml");
        var g = GeyserConfig.Parse(null);
        Check(g.Port == null && g.EffectivePort == 19132 && g.Warnings.Count == 0, "no file: port 19132, no warnings", null);
        g = GeyserConfig.Parse("# Written by Minecraft Server Panel because the file was missing.\r\nbedrock:\r\n  port: 19132\r\njava:\r\n  auth-type: floodgate\r\n");
        Check(g.Port == 19132 && g.Warnings.Count == 0, "the file the panel writes: port 19132, no warnings", g.Warnings);
        g = GeyserConfig.Parse(GeyserFull);
        Check(g.Port == 19133 && g.Address == "0.0.0.0" && g.Transport == "both" && g.SignalingMode == "nxs" && string.Join(",", g.Warnings) == "transport,port,nxs",
            "nested keys, comments, quotes and lists: bedrock.port (not java.port), transport both, signaling nxs", g.Warnings);
        g = GeyserConfig.Parse("bedrock:\n  address: \"127.0.0.1\"\n  transport: NetherNet\n  signaling:\n    mode: builtin\n");
        Check(g.Port == null && g.Transport == "nethernet" && string.Join(",", g.Warnings) == "address", "address 127.0.0.1 (quoted): warning; nethernet and builtin: fine", g.Warnings);
        g = GeyserConfig.Parse("bedrock:\n  port: abc\n  transport: raknet\nsignaling:\n  mode: 'nxs'\n");
        Check(g.Port == null && g.EffectivePort == 19132 && string.Join(",", g.Warnings) == "transport,nxs", "a port that is not a number counts as missing; raknet and a top-level signaling block", g.Warnings);
        g = GeyserConfig.Parse("bedrock:\n    port: 19140\n    address: localhost\nother:\n  port: 1\n");
        Check(g.Port == 19140 && string.Join(",", g.Warnings) == "address,port", "four-space indentation; a later section does not count", g.Warnings);
        g = GeyserConfig.Parse("port: 19140\nbedrock: {}\n");
        Check(g.Port == null && g.Warnings.Count == 0, "keys outside bedrock and flow style are ignored", g.Warnings);

        var f = new Facts();
        f.Edition = "java";
        f.Geyser = true;
        f.ServerPort = 25565;
        f.Addresses = new List<string> { "192.168.1.20" };
        f.GeyserPort = 19140;
        f.GeyserWarnings = new List<string> { "address", "port" };
        var r = Report.Build(f);
        var warnings = Items(r).Where(x => (string)x["id"] == "geyserConfig").ToList();
        Check(warnings.Count == 2 && (string)((Dictionary<string, object>)warnings[0]["params"])["setting"] == "address" && (string)warnings[1]["fix"] == "geyserCard" && (string)warnings[1]["status"] == "warn"
            && (int)Param(r, "joinGeyser", "port") == 19140 && StatusOf(r, "customPort") == "warn", "Java + Geyser: one warning per setting, the real port in the join text and a changed-port warning", Items(r));
        f.Geyser = false;
        Check(StatusOf(Report.Build(f), "geyserConfig") == null, "Geyser off: no Geyser warnings", null);
    }

    // ---------------------------------------------------------------- items
    static List<Dictionary<string, object>> Items(Dictionary<string, object> r) { return ((List<object>)r["items"]).Cast<Dictionary<string, object>>().ToList(); }
    static Dictionary<string, object> Item(Dictionary<string, object> r, string id) { return Items(r).FirstOrDefault(x => (string)x["id"] == id); }
    static string StatusOf(Dictionary<string, object> r, string id) { var x = Item(r, id); return x == null ? null : (string)x["status"]; }
    static object Param(Dictionary<string, object> r, string id, string key)
    {
        var x = Item(r, id);
        object v;
        return x != null && ((Dictionary<string, object>)x["params"]).TryGetValue(key, out v) ? v : null;
    }
    static PortOwner Owner(string protocol, bool v6, int port, int pid) { return new PortOwner { Protocol = protocol, IPv6 = v6, Address = v6 ? "::" : "0.0.0.0", Port = port, Pid = pid }; }

    static Facts Healthy()
    {
        var f = new Facts();
        f.Edition = "bedrock";
        f.ServerState = "running";
        f.ServerPids.Add(100);
        f.Ports = new List<PortOwner> { Owner("UDP", false, 19132, 100), Owner("UDP", true, 19133, 100), Owner("TCP", false, 19150, 7) };
        f.ProcessName = pid => pid == 555 ? "Minecraft.Windows.exe" : null;
        f.Net = NetCheck.Parse(BedrockOk + "PROFILE|9|Private|Wi-Fi\nPROFILE|30|Public|vEthernet\nFWPROFILE|Private|True|True\nDONE\n");
        f.RulesOk = NetCheck.IsBedrockRuleSetOk(f.Net.RulesOf("bedrock"));
        f.GatewayInterfaces = new HashSet<int> { 9 };
        f.Addresses = new List<string> { "192.168.1.20" };
        f.Installed = "1.26.70.3";
        f.Latest = "1.26.70.3";
        f.Now = new DateTime(2026, 12, 9, 12, 0, 0);
        f.LatestCheckedAt = f.Now.AddHours(-3);
        f.ServerName = "Test";
        f.Players = 1;
        f.MaxPlayers = 10;
        f.DiskFree = 50 * GB;
        f.BackupBytes = 200 * MB;
        f.Drive = "C:";
        return f;
    }

    static void ReportTests()
    {
        Console.WriteLine("== items");
        var r = Report.Build(Healthy());
        var statuses = string.Join(",", Items(r).Select(x => x["id"] + ":" + x["status"]));
        Check((string)r["overall"] == "ok" && statuses == "server:ok,ports:ok,firewallRules:ok,firewallBlock:ok,firewallProfile:ok,networkProfile:ok,addresses:ok,version:ok,joinBedrock:info,disk:ok",
            "a healthy Bedrock server: everything ok (a Public profile on a virtual adapter without a gateway does not count)", statuses);
        Check((string)Param(r, "addresses", "ip") == "192.168.1.20" && (int)Param(r, "joinBedrock", "port") == 19132 && (string)Param(r, "joinBedrock", "name") == "Test"
            && (long)Param(r, "disk", "free") == 50 * GB && (string)Param(r, "disk", "drive") == "C:", "params: address, port, server name, free space", null);

        var f = Healthy();
        f.Latest = "1.26.80.1";
        r = Report.Build(f);
        Check(StatusOf(r, "version") == "fail" && (string)Param(r, "version", "latest") == "1.26.80.1" && (string)Item(r, "version")["fix"] == "versionCard" && (string)r["overall"] == "fail",
            "an older server than the latest stable: fail, points to the Version card", Item(r, "version"));
        f.LatestCheckedAt = f.Now.AddHours(-30);
        Check(StatusOf(Report.Build(f), "version") == "unknown", "a version check older than a day: unknown", null);
        f.LatestCheckedAt = f.Now.AddHours(-1);
        f.Latest = "1.26.60.1";
        Check(StatusOf(Report.Build(f), "version") == "ok", "a newer server than the latest stable (preview build): ok", null);
        f.Installed = null;
        Check(StatusOf(Report.Build(f), "version") == "unknown", "installed version unknown: unknown", null);

        f = Healthy();
        f.ServerState = "off";
        f.ServerPids.Clear();
        f.Ports = new List<PortOwner>();
        r = Report.Build(f);
        Check(StatusOf(r, "server") == "skip" && StatusOf(r, "ports") == "skip" && (string)r["overall"] == "ok", "server off: server and ports skipped, the rest still checked", Items(r));
        f.Ports.Add(Owner("UDP", false, 19132, 555));
        r = Report.Build(f);
        Check(StatusOf(r, "ports") == "fail" && (string)Param(r, "ports", "program") == "Minecraft.Windows.exe" && (int)Param(r, "ports", "port") == 19132,
            "server off, another program holds UDP 19132: fail with its name", Item(r, "ports"));
        f.ProcessName = pid => { throw new InvalidOperationException(); };
        Check((string)Param(Report.Build(f), "ports", "program") == "", "process name unknown: empty name, no exception", null);
        f.ServerState = "orphaned";
        Check(StatusOf(Report.Build(f), "server") == "fail", "a server without its manager: fail", null);

        f = Healthy();
        f.Ports.RemoveAll(p => p.Port == 19133);
        r = Report.Build(f);
        Check(StatusOf(r, "portsClosed") == "warn" && (int)Param(r, "portsClosed", "port") == 19133 && StatusOf(r, "ports") == null, "IPv6 port not listening: only a warning", Item(r, "portsClosed"));
        f.Ports.Clear();
        r = Report.Build(f);
        Check(StatusOf(r, "portsClosed") == "fail" && (int)Param(r, "portsClosed", "port") == 19132 && (string)Param(r, "portsClosed", "protocol") == "UDP", "running but UDP 19132 not listening: fail", Item(r, "portsClosed"));
        f.Ports = new List<PortOwner> { Owner("UDP", true, 19132, 100), Owner("UDP", true, 19133, 100) };
        Check(StatusOf(Report.Build(f), "portsClosed") == "fail", "Bedrock: 19132 must be IPv4", null);
        f.Ports = null;
        Check(StatusOf(Report.Build(f), "ports") == "unknown", "port table unreadable: unknown", null);
        f.ServerState = "starting";
        f.Ports = new List<PortOwner>();
        r = Report.Build(f);
        Check(StatusOf(r, "server") == "info" && StatusOf(r, "ports") == "skip", "starting: info, ports not judged yet", null);

        f = Healthy();
        f.ServerPort = 19140;
        f.Ports = new List<PortOwner> { Owner("UDP", false, 19140, 100), Owner("UDP", true, 19133, 100) };
        r = Report.Build(f);
        Check(StatusOf(r, "ports") == "ok" && StatusOf(r, "customPort") == "warn" && (int)Param(r, "customPort", "default") == 19132, "changed server-port: listening, but a warning about the rules", Item(r, "customPort"));

        Console.WriteLine("== items: firewall and network");
        f = Healthy();
        f.RulesOk = false;
        r = Report.Build(f);
        Check(StatusOf(r, "firewallRules") == "warn" && (string)Item(r, "firewallRules")["fix"] == "firewall" && (string)r["overall"] == "warn", "rules missing: warn (hand-made rules are possible), fix firewall", Item(r, "firewallRules"));
        f = Healthy();
        f.Net = NetCheck.Parse(BedrockOk + "BLOCK|bedrock|4\nBLOCK|java|2\nPROFILE|9|Private|Wi-Fi\nDONE\n");
        r = Report.Build(f);
        Check(StatusOf(r, "firewallBlock") == "ok" && StatusOf(r, "firewallProfile") == "unknown", "a Public-only block rule and another program's block rule do not count; no FWPROFILE: unknown", Items(r));
        f.Net = NetCheck.Parse(BedrockOk + "BLOCK|bedrock|2\nBLOCK|bedrock|0\nPROFILE|9|Private|Wi-Fi\nFWPROFILE|Private|True|False\nDONE\n");
        r = Report.Build(f);
        Check(StatusOf(r, "firewallBlock") == "fail" && (int)Param(r, "firewallBlock", "n") == 2 && Item(r, "firewallBlock")["fix"] == null, "Private block rules: fail with the count, no fix offered", Item(r, "firewallBlock"));
        Check(StatusOf(r, "firewallProfile") == "fail", "block all incoming connections on Private: fail", null);
        f.Net = NetCheck.Parse(BedrockOk + "PROFILE|9|Private|Wi-Fi\nFWPROFILE|Private|False|False\nDONE\n");
        Check(StatusOf(Report.Build(f), "firewallProfile") == "ok", "firewall off for Private: nothing blocks", null);
        f.Net = NetCheck.Parse(BedrockOk + "PROFILE|9|Public|Wi-Fi\nPROFILE|12|Public|Ethernet\nFWPROFILE|Private|True|True\nDONE\n");
        f.GatewayInterfaces = new HashSet<int> { 9, 12 };
        r = Report.Build(f);
        Check(StatusOf(r, "networkProfile") == "fail" && (string)Item(r, "networkProfile")["fix"] == "network" && (string)Param(r, "networkProfile", "names") == "Wi-Fi, Ethernet",
            "Public on gateway interfaces: fail, fix network, adapter names only", Item(r, "networkProfile"));
        f.Net = NetCheck.Parse(BedrockOk + "PROFILE|9|DomainAuthenticated|Ethernet\nDONE\n");
        f.GatewayInterfaces = new HashSet<int> { 9 };
        Check(StatusOf(Report.Build(f), "networkProfile") == "warn", "domain network: warn", null);
        f.GatewayInterfaces = new HashSet<int>();
        Check(StatusOf(Report.Build(f), "networkProfile") == "skip", "no gateway interface: skip", null);
        f.GatewayInterfaces = null;
        Check(StatusOf(Report.Build(f), "networkProfile") == "unknown", "gateway interfaces unknown: unknown", null);
        f = Healthy();
        f.Net = null;
        f.RulesOk = null;
        r = Report.Build(f);
        Check(StatusOf(r, "firewallRules") == "unknown" && StatusOf(r, "firewallBlock") == "unknown" && StatusOf(r, "firewallProfile") == "unknown" && StatusOf(r, "networkProfile") == "unknown",
            "the check script failed: all four unknown", Items(r));
        f.Net = NetCheck.Parse("RULE|bedrock|Inbound|Allow|True|2|TCP|19132|LocalSubnet\n");
        Check(StatusOf(Report.Build(f), "firewallBlock") == "unknown", "output without DONE: unknown", null);

        Console.WriteLine("== items: addresses, join, disk");
        f = Healthy();
        f.Addresses = new List<string>();
        r = Report.Build(f);
        Check(StatusOf(r, "addresses") == "fail" && (string)Param(r, "joinBedrock", "ip") == "", "no address: fail", null);
        f.Addresses = new List<string> { "192.168.1.20", "169.254.3.4" };
        Check(StatusOf(Report.Build(f), "addresses") == "warn", "a 169.254 address: warn", null);
        f.Addresses = new List<string> { "192.168.1.20", "10.8.0.2" };
        r = Report.Build(f);
        Check(StatusOf(r, "addresses") == "info" && (string)Param(r, "addresses", "ips") == "192.168.1.20, 10.8.0.2", "two addresses: info with both", null);
        f = Healthy();
        f.LanVisibility = "false";
        f.AllowlistOn = true;
        f.Players = 10;
        r = Report.Build(f);
        Check(StatusOf(r, "lanVisibility") == "warn" && StatusOf(r, "allowlist") == "info" && StatusOf(r, "full") == "warn" && (int)Param(r, "full", "max") == 10,
            "enable-lan-visibility=false, allowlist on, server full", Items(r));
        f.LanVisibility = "true";
        f.ServerState = "off";
        r = Report.Build(f);
        Check(StatusOf(r, "lanVisibility") == null && StatusOf(r, "full") == null, "LAN visibility on; not full while off", null);
        f = Healthy();
        f.DiskFree = 2 * GB;
        Check(StatusOf(Report.Build(f), "disk") == "warn", "2 GB free: warn", null);
        f.DiskFree = 600 * MB;
        r = Report.Build(f);
        Check(StatusOf(r, "disk") == "fail" && (string)r["overall"] == "fail", "600 MB free: fail", null);
        f.DiskFree = null;
        Check(StatusOf(Report.Build(f), "disk") == "unknown", "free space unknown: unknown", null);

        Console.WriteLine("== items: Java and Geyser");
        f = Healthy();
        f.Edition = "java";
        f.Geyser = true;
        f.ServerPort = 25565;
        f.Ports = new List<PortOwner> { Owner("TCP", true, 25565, 100), Owner("UDP", false, 19132, 100) };
        f.JavaMinecraft = "26.3";
        f.GeyserUpdate = true;
        r = Report.Build(f);
        Check(StatusOf(r, "ports") == "ok" && StatusOf(r, "version") == null && (string)Param(r, "javaVersion", "version") == "26.3"
            && StatusOf(r, "geyserVersion") == "warn" && (string)Item(r, "geyserVersion")["fix"] == "geyserCard" && StatusOf(r, "joinJava") == "info" && StatusOf(r, "joinGeyser") == "info" && StatusOf(r, "joinBedrock") == null,
            "Java + Geyser: TCP over IPv6 (dual stack) and Geyser's UDP count; a newer Geyser: warn", Items(r));
        f.Ports.RemoveAll(p => p.Protocol == "UDP");
        Check(StatusOf(Report.Build(f), "portsClosed") == "fail" && (int)Param(Report.Build(f), "portsClosed", "port") == 19132, "Geyser on but UDP 19132 not listening: fail", null);
        f.Geyser = false;
        f.GeyserUpdate = null;
        r = Report.Build(f);
        Check(StatusOf(r, "ports") == "ok" && StatusOf(r, "geyserVersion") == null && StatusOf(r, "joinGeyser") == null, "Java without Geyser: only TCP", Items(r));
        f.ServerPort = 25570;
        f.Ports = new List<PortOwner> { Owner("TCP", false, 25570, 100) };
        r = Report.Build(f);
        Check(StatusOf(r, "customPort") == "warn" && (int)Param(r, "customPort", "default") == 25565, "Java on another port: warning", null);
    }
}

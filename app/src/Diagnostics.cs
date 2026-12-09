// Connection check ("Why can't I join?", GET /api/diagnostics) and the low-disk thresholds: the parts that need no panel state.
// The panel (ServerPanel.cs) gathers the facts (status.json, server.properties, versions.json, the listening ports, the output of a
// read-only hidden PowerShell that lists firewall rules and network profiles) and Report.Build turns them into a list of items. Nothing
// here changes the computer: the port tables are read with GetExtendedUdpTable / GetExtendedTcpTable (no administrator rights needed),
// everything else is parsing. Compiles on its own (tests\cs\ProbeDiagnostics.cs).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;

namespace MinecraftServerPanel.Diagnostics
{
    // A listening UDP endpoint or a listening TCP socket and the process that owns it.
    public sealed class PortOwner
    {
        public string Protocol;   // UDP | TCP
        public bool IPv6;
        public string Address;
        public int Port;
        public int Pid;
    }

    // The UDP endpoints and listening TCP sockets of this computer with their owning process (iphlpapi; no administrator rights).
    public static class PortTable
    {
        const int AfInet = 2, AfInet6 = 23;
        const int UdpTableOwnerPid = 1, TcpTableOwnerPidListener = 3;
        const uint ErrorInsufficientBuffer = 122;

        [DllImport("iphlpapi.dll")]
        static extern uint GetExtendedUdpTable(byte[] table, ref int size, bool order, int family, int tableClass, uint reserved);
        [DllImport("iphlpapi.dll")]
        static extern uint GetExtendedTcpTable(byte[] table, ref int size, bool order, int family, int tableClass, uint reserved);

        public static List<PortOwner> Read()
        {
            var l = new List<PortOwner>();
            l.AddRange(DecodeUdp4(Fetch(false, AfInet)));
            l.AddRange(DecodeUdp6(Fetch(false, AfInet6)));
            l.AddRange(DecodeTcp4(Fetch(true, AfInet)));
            l.AddRange(DecodeTcp6(Fetch(true, AfInet6)));
            return l;
        }

        // The raw table (a DWORD row count, then the rows); the buffer is grown while the table grows between the calls.
        static byte[] Fetch(bool tcp, int family)
        {
            int size = 0;
            byte[] buffer = null;
            for (int attempt = 0; attempt < 6; attempt++)
            {
                uint r = tcp ? GetExtendedTcpTable(buffer, ref size, false, family, TcpTableOwnerPidListener, 0)
                             : GetExtendedUdpTable(buffer, ref size, false, family, UdpTableOwnerPid, 0);
                if (r == 0) return buffer ?? new byte[4];
                if (r != ErrorInsufficientBuffer) throw new System.ComponentModel.Win32Exception((int)r);
                size += 4096;
                buffer = new byte[size];
            }
            throw new InvalidOperationException("The port table kept growing.");
        }

        // Ports are stored in network byte order in the low 16 bits of a DWORD.
        static int PortAt(byte[] b, int o) { return (b[o] << 8) | b[o + 1]; }
        static int Count(byte[] b) { return b == null || b.Length < 4 ? 0 : Math.Max(0, BitConverter.ToInt32(b, 0)); }

        static string Address(byte[] b, int o, int length)
        {
            var a = new byte[length];
            Buffer.BlockCopy(b, o, a, 0, length);
            return new IPAddress(a).ToString();
        }

        // MIB_UDPROW_OWNER_PID: local address (4), local port (4), owning PID (4).
        public static List<PortOwner> DecodeUdp4(byte[] b)
        {
            var l = new List<PortOwner>();
            for (int i = 0, n = Count(b); i < n; i++)
            {
                int o = 4 + i * 12;
                if (o + 12 > b.Length) break;
                l.Add(new PortOwner { Protocol = "UDP", IPv6 = false, Address = Address(b, o, 4), Port = PortAt(b, o + 4), Pid = BitConverter.ToInt32(b, o + 8) });
            }
            return l;
        }

        // MIB_UDP6ROW_OWNER_PID: local address (16), scope id (4), local port (4), owning PID (4).
        public static List<PortOwner> DecodeUdp6(byte[] b)
        {
            var l = new List<PortOwner>();
            for (int i = 0, n = Count(b); i < n; i++)
            {
                int o = 4 + i * 28;
                if (o + 28 > b.Length) break;
                l.Add(new PortOwner { Protocol = "UDP", IPv6 = true, Address = Address(b, o, 16), Port = PortAt(b, o + 20), Pid = BitConverter.ToInt32(b, o + 24) });
            }
            return l;
        }

        // MIB_TCPROW_OWNER_PID: state (4), local address (4), local port (4), remote address (4), remote port (4), owning PID (4).
        public static List<PortOwner> DecodeTcp4(byte[] b)
        {
            var l = new List<PortOwner>();
            for (int i = 0, n = Count(b); i < n; i++)
            {
                int o = 4 + i * 24;
                if (o + 24 > b.Length) break;
                l.Add(new PortOwner { Protocol = "TCP", IPv6 = false, Address = Address(b, o + 4, 4), Port = PortAt(b, o + 8), Pid = BitConverter.ToInt32(b, o + 20) });
            }
            return l;
        }

        // MIB_TCP6ROW_OWNER_PID: local address (16), local scope id (4), local port (4), remote address (16), remote scope id (4),
        // remote port (4), state (4), owning PID (4).
        public static List<PortOwner> DecodeTcp6(byte[] b)
        {
            var l = new List<PortOwner>();
            for (int i = 0, n = Count(b); i < n; i++)
            {
                int o = 4 + i * 56;
                if (o + 56 > b.Length) break;
                l.Add(new PortOwner { Protocol = "TCP", IPv6 = true, Address = Address(b, o, 16), Port = PortAt(b, o + 20), Pid = BitConverter.ToInt32(b, o + 52) });
            }
            return l;
        }
    }

    // A network connection's profile (Get-NetConnectionProfile).
    public sealed class NetworkProfile
    {
        public int Index;          // interface index
        public string Category;    // Public | Private | DomainAuthenticated
        public string Alias;       // e.g. Wi-Fi (the network's own name is not read)
    }

    // Output of the read-only network check script (one item per line, DONE at the end):
    //   RULE|<key>|<direction>|<action>|<enabled>|<profile>|<protocol>|<local port>|<remote address>   a rule of the panel's group
    //   BLOCK|<key>|<profile>          an enabled inbound Block rule outside the group for the same program
    //   PROFILE|<index>|<category>|<alias>
    //   FWPROFILE|Private|<enabled>|<allow inbound rules>
    // <key> names the program (bedrock, java). Profile values: Domain = 1, Private = 2, Public = 4; 0 means every profile.
    public sealed class NetCheckResult
    {
        public bool Done;
        public string Error;
        public readonly Dictionary<string, List<string>> Rules = new Dictionary<string, List<string>>(StringComparer.Ordinal);
        public readonly Dictionary<string, List<int>> Blocks = new Dictionary<string, List<int>>(StringComparer.Ordinal);
        public readonly List<NetworkProfile> Profiles = new List<NetworkProfile>();
        public bool? PrivateFirewallOn;
        public bool? PrivateAllowsRules;   // false: "Block all incoming connections, including those in the list of allowed apps"

        public List<string> RulesOf(string key)
        {
            List<string> l;
            return Rules.TryGetValue(key, out l) ? l : new List<string>();
        }

        // Block rules of the program that apply on Private networks (they beat the panel's Allow rules there).
        public int PrivateBlocks(string key)
        {
            List<int> l;
            return Blocks.TryGetValue(key, out l) ? l.Count(p => p == 0 || (p & 2) != 0) : 0;
        }

        // The program's group rules in the panel's older format ("RULE|<direction>|...|<remote>" lines, then DONE) for
        // ServerPanel's Access.IsRuleOutputOk / IsJavaRuleOutputOk.
        public string RuleOutput(string key)
        {
            var s = string.Concat(RulesOf(key).Select(x => "RULE|" + x + "\n"));
            return Done ? s + "DONE\n" : s;
        }
    }

    public static class NetCheck
    {
        public static NetCheckResult Parse(string output)
        {
            if (output == null) return null;
            var r = new NetCheckResult();
            foreach (var raw in output.Split('\n'))
            {
                var line = raw.Trim();
                if (line == "DONE") { r.Done = true; continue; }
                var p = line.Split('|');
                switch (p[0])
                {
                    case "ERROR":
                        r.Error = line.Length > 6 ? line.Substring(6) : "";
                        break;
                    case "RULE":
                        if (p.Length != 9 || p[1].Length == 0) break;
                        if (!r.Rules.ContainsKey(p[1])) r.Rules[p[1]] = new List<string>();
                        r.Rules[p[1]].Add(string.Join("|", p, 2, 7));
                        break;
                    case "BLOCK":
                        int mask;
                        if (p.Length != 3 || !int.TryParse(p[2], NumberStyles.None, CultureInfo.InvariantCulture, out mask)) break;
                        if (!r.Blocks.ContainsKey(p[1])) r.Blocks[p[1]] = new List<int>();
                        r.Blocks[p[1]].Add(mask);
                        break;
                    case "PROFILE":
                        int index;
                        if (p.Length < 3 || !int.TryParse(p[1], NumberStyles.None, CultureInfo.InvariantCulture, out index)) break;
                        r.Profiles.Add(new NetworkProfile { Index = index, Category = p[2], Alias = p.Length > 3 ? string.Join("|", p, 3, p.Length - 3) : "" });
                        break;
                    case "FWPROFILE":
                        if (p.Length != 4) break;
                        r.PrivateFirewallOn = Flag(p[2]);
                        r.PrivateAllowsRules = Flag(p[3]);
                        break;
                }
            }
            return r;
        }

        // True / False; anything else (NotConfigured, empty) is unknown.
        static bool? Flag(string s)
        {
            if (string.Equals(s, "True", StringComparison.OrdinalIgnoreCase)) return true;
            if (string.Equals(s, "False", StringComparison.OrdinalIgnoreCase)) return false;
            return null;
        }

        // The Bedrock server's rules in the group (setup.ps1 $ServerRules, BedrockRules below): exactly an Allow rule for UDP
        // 19132, 19133 and 7551 (in any order) and one for TCP 19132, both Private + LocalSubnet, and a Block rule on Domain + Public.
        public static bool IsBedrockRuleSetOk(IList<string> rules)
        {
            if (rules == null || rules.Count != 3) return false;
            bool udp = false, tcp = false, block = false;
            foreach (var rule in rules)
            {
                var p = rule.Split('|');
                if (p.Length != 7 || !Same(p[0], "Inbound") || !Same(p[2], "True")) return false;
                bool privateLan = Same(p[1], "Allow") && p[3] == "2" && Same(p[6], "LocalSubnet");
                if (privateLan && Same(p[4], "UDP") && SamePorts(p[5], "19132,19133,7551")) udp = true;
                else if (privateLan && Same(p[4], "TCP") && p[5] == "19132") tcp = true;
                else if (Same(p[1], "Block") && p[3] == "5" && Same(p[4], "Any") && Same(p[5], "Any") && Same(p[6], "Any")) block = true;
                else return false;
            }
            return udp && tcp && block;
        }

        static bool SamePorts(string a, string b)
        {
            var x = a.Split(',').Select(s => s.Trim()).OrderBy(s => s, StringComparer.Ordinal);
            var y = b.Split(',').OrderBy(s => s, StringComparer.Ordinal);
            return x.SequenceEqual(y);
        }

        static bool Same(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }
    }

    // Free disk space on the install drive, measured against the newest backup B (or the worlds' size without a backup):
    //   fail: below max(1 GB, 1.2 B + 512 MB)   the next backup (also the automatic one when the server stops) or an update may fail
    //   warn: below max(5 GB, 3 B + 1 GB)       room for a few backups while the 10 kept fill up, plus about 1 GB for an update
    // Nothing is ever deleted automatically.
    public static class DiskSpace
    {
        public const long MB = 1L << 20, GB = 1L << 30;

        public static long FailBelow(long backupBytes)
        {
            long b = Math.Max(0, backupBytes);
            return Math.Max(GB, b + b / 5 + 512 * MB);
        }

        public static long WarnBelow(long backupBytes)
        {
            long b = Math.Max(0, backupBytes);
            return Math.Max(5 * GB, 3 * b + GB);
        }

        public static string Level(long free, long backupBytes)
        {
            if (free < FailBelow(backupBytes)) return "fail";
            if (free < WarnBelow(backupBytes)) return "warn";
            return "ok";
        }
    }

    // What the connection check knows (the panel fills it; tests build it directly).
    // Geyser's config.yml (java\plugins\Geyser-Spigot\config.yml), read only: the panel never changes an existing file. Gives the
    // Bedrock port and the settings that can stop phones on the local network from joining. A small line reader for the nested
    // keys Geyser writes (block style, spaces); lists, anchors and anything else it does not understand are skipped.
    public sealed class GeyserConfig
    {
        public const int DefaultPort = 19132;
        public int? Port;               // bedrock.port (null: missing or not a port number)
        public string Address;          // bedrock.address
        public string Transport;        // bedrock.transport: nethernet (the default), both; older builds: raknet
        public string SignalingMode;    // bedrock.signaling.mode: builtin (the default) or nxs
        public readonly List<string> Warnings = new List<string>();   // transport, address, port, nxs (texts: panel.js geyser.problem.*)

        public int EffectivePort { get { return Port ?? DefaultPort; } }

        public static GeyserConfig Parse(string text)
        {
            var g = new GeyserConfig();
            if (text == null) return g;
            var path = new List<KeyValuePair<int, string>>();   // the open sections: indentation, key
            foreach (var raw in text.Replace("\r", "").Split('\n'))
            {
                var body = raw.TrimStart(' ');
                if (body.Length == 0 || body[0] == '#' || body[0] == '-' || body.StartsWith("\t", StringComparison.Ordinal)) continue;
                int indent = raw.Length - body.Length;
                int colon = body.IndexOf(':');
                if (colon <= 0) continue;
                var key = Unquote(body.Substring(0, colon).Trim());
                var value = Value(body.Substring(colon + 1));
                while (path.Count > 0 && path[path.Count - 1].Key >= indent) path.RemoveAt(path.Count - 1);
                var full = string.Join(".", path.Select(p => p.Value).Concat(new[] { key }));
                if (value.Length == 0) { path.Add(new KeyValuePair<int, string>(indent, key)); continue; }
                switch (full)
                {
                    case "bedrock.port":
                        int port;
                        g.Port = int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out port) && port >= 1 && port <= 65535 ? (int?)port : null;
                        break;
                    case "bedrock.address": g.Address = value; break;
                    case "bedrock.transport": g.Transport = value.ToLowerInvariant(); break;
                    case "bedrock.signaling.mode":
                    case "signaling.mode": g.SignalingMode = value.ToLowerInvariant(); break;
                }
            }
            if (g.Transport != null && g.Transport != "nethernet") g.Warnings.Add("transport");   // "both" moves play to webrtc-port (no firewall rule)
            if (g.Address == "127.0.0.1" || g.Address == "::1" || string.Equals(g.Address, "localhost", StringComparison.OrdinalIgnoreCase)) g.Warnings.Add("address");
            if (g.Port.HasValue && g.Port.Value != DefaultPort) g.Warnings.Add("port");   // the firewall rules allow only 19132
            if (g.SignalingMode == "nxs") g.Warnings.Add("nxs");
            return g;
        }

        // A scalar value without its quotes or a trailing comment ("" for a section or an empty value).
        static string Value(string s)
        {
            s = s.Trim();
            if (s.Length > 0 && (s[0] == '"' || s[0] == '\''))
            {
                int end = s.IndexOf(s[0], 1);
                return end > 0 ? s.Substring(1, end - 1) : s.Substring(1);
            }
            int hash = s.IndexOf(" #", StringComparison.Ordinal);
            return (hash >= 0 ? s.Substring(0, hash) : s).Trim();
        }

        static string Unquote(string s)
        {
            return s.Length >= 2 && (s[0] == '"' || s[0] == '\'') && s[s.Length - 1] == s[0] ? s.Substring(1, s.Length - 2) : s;
        }
    }

    public sealed class Facts
    {
        public string Edition = "bedrock";      // bedrock | java
        public bool Geyser;                     // Java: Bedrock players (Geyser) on
        public string ServerState = "off";      // off | starting | running | stopping | orphaned
        public HashSet<int> ServerPids = new HashSet<int>();
        public List<PortOwner> Ports;           // null: could not be read
        public Func<int, string> ProcessName;   // name of another program holding a port (null: unknown)
        public int ServerPort = 19132;          // Bedrock: server-port; Java: server-port
        public int ServerPortV6 = 19133;        // Bedrock: server-portv6
        public int GeyserPort = 19132;          // Java + Geyser: bedrock.port of Geyser's config.yml
        public List<string> GeyserWarnings = new List<string>();   // Java + Geyser: GeyserConfig.Warnings
        public NetCheckResult Net;              // null: the check script could not be run
        public bool? RulesOk;                   // the panel group's rules for the server program (null: unknown)
        public HashSet<int> GatewayInterfaces;  // interfaces with an IPv4 default gateway (null: unknown)
        public List<string> Addresses = new List<string>();
        public string Installed;                // Bedrock server version
        public string Latest;                   // newest stable Bedrock version (versions.json)
        public DateTime? LatestCheckedAt;
        public DateTime Now = DateTime.Now;
        public string JavaMinecraft;            // Java: Minecraft version of the installed Paper
        public bool? GeyserUpdate;              // Java + Geyser: a newer Geyser or Floodgate exists (versions-java.json)
        public string LanVisibility;            // Bedrock server.properties enable-lan-visibility (null: not in the file)
        public string ServerName;
        public bool AllowlistOn;
        public int Players;
        public int MaxPlayers;
        public long? DiskFree;                  // null: could not be read
        public long BackupBytes;
        public string Drive;
    }

    public static class Report
    {
        static readonly Version None = new Version(0, 0);

        // One item: { id, status, params, fix }. status: ok | warn | fail | info | skip | unknown. fix: null or what the panel can offer
        // (network, firewall: one administrator prompt on the computer; versionCard, geyserCard: a card of the panel).
        static Dictionary<string, object> Add(List<object> items, string id, string status, Dictionary<string, object> parameters, string fix)
        {
            var d = new Dictionary<string, object>();
            d["id"] = id;
            d["status"] = status;
            d["params"] = parameters ?? new Dictionary<string, object>();
            d["fix"] = fix;
            items.Add(d);
            return d;
        }

        static Dictionary<string, object> P(params object[] kv)
        {
            var d = new Dictionary<string, object>();
            for (int i = 0; i + 1 < kv.Length; i += 2) d[(string)kv[i]] = kv[i + 1];
            return d;
        }

        public static Dictionary<string, object> Build(Facts f)
        {
            var items = new List<object>();
            bool java = f.Edition == "java";
            ServerItem(items, f);
            PortItems(items, f, java);
            FirewallItems(items, f);
            NetworkItem(items, f);
            AddressItem(items, f);
            VersionItems(items, f, java);
            JoinItems(items, f, java);
            DiskItem(items, f);
            var statuses = items.Select(x => (string)((Dictionary<string, object>)x)["status"]).ToList();
            var r = new Dictionary<string, object>();
            r["overall"] = statuses.Contains("fail") ? "fail" : statuses.Contains("warn") ? "warn" : "ok";
            r["items"] = items;
            return r;
        }

        static void ServerItem(List<object> items, Facts f)
        {
            switch (f.ServerState)
            {
                case "running": Add(items, "server", "ok", null, null); break;
                case "starting": Add(items, "server", "info", null, null); break;
                case "stopping": Add(items, "server", "info", null, null); break;
                case "orphaned": Add(items, "server", "fail", null, null); break;
                default: Add(items, "server", "skip", null, null); break;
            }
        }

        // The ports the server listens on and who holds them. Java servers bind the IPv6 wildcard (dual stack), so for TCP and for
        // Geyser either family counts; Bedrock's IPv4 port must be IPv4, its server-portv6 IPv6 (only a warning when missing).
        static void PortItems(List<object> items, Facts f, bool java)
        {
            var wanted = new List<Tuple<string, int, bool?, bool, string>>();   // protocol, port, IPv6 (null: either), required, program
            if (java)
            {
                wanted.Add(Tuple.Create("TCP", f.ServerPort, (bool?)null, true, "java"));
                if (f.Geyser) wanted.Add(Tuple.Create("UDP", f.GeyserPort, (bool?)null, true, "geyser"));
            }
            else
            {
                wanted.Add(Tuple.Create("UDP", f.ServerPort, (bool?)false, true, "bedrock"));
                wanted.Add(Tuple.Create("UDP", f.ServerPortV6, (bool?)true, false, "bedrock"));
            }
            if (f.Ports == null)
            {
                Add(items, "ports", "unknown", null, null);
            }
            else
            {
                bool running = f.ServerState == "running";
                Dictionary<string, object> problem = null;
                string problemStatus = null;
                foreach (var w in wanted)
                {
                    var owners = f.Ports.Where(p => p.Protocol == w.Item1 && p.Port == w.Item2 && (!w.Item3.HasValue || p.IPv6 == w.Item3.Value)).ToList();
                    bool ours = owners.Any(p => f.ServerPids.Contains(p.Pid));
                    var other = owners.FirstOrDefault(p => !f.ServerPids.Contains(p.Pid) && p.Pid != 0);
                    if (other != null && !ours)
                    {
                        // Another program holds the port: the server cannot use it (whether it runs now or not).
                        string name = null;
                        try { name = f.ProcessName == null ? null : f.ProcessName(other.Pid); } catch { }
                        problem = P("port", w.Item2, "protocol", w.Item1, "program", name ?? "");
                        problemStatus = "fail";
                        break;
                    }
                    if (!running || ours) continue;
                    if (problem == null)
                    {
                        problem = P("port", w.Item2, "protocol", w.Item1);
                        problemStatus = w.Item4 ? "fail" : "warn";
                    }
                }
                if (problemStatus == "fail" && problem.ContainsKey("program")) Add(items, "ports", "fail", problem, null);
                else if (problemStatus == "fail") Add(items, "portsClosed", "fail", problem, null);
                else if (problemStatus == "warn") Add(items, "portsClosed", "warn", problem, null);
                else if (running) Add(items, "ports", "ok", P("port", f.ServerPort), null);
                else Add(items, "ports", "skip", null, null);
            }
            // The firewall rules (setup and the panel) open only the default ports.
            if (java ? f.ServerPort != 25565 : f.ServerPort != 19132 || f.ServerPortV6 != 19133)
                Add(items, "customPort", "warn", P("port", f.ServerPort, "default", java ? 25565 : 19132), null);
            if (java && f.Geyser && f.GeyserPort != 19132)
                Add(items, "customPort", "warn", P("port", f.GeyserPort, "default", 19132), null);
        }

        static void FirewallItems(List<object> items, Facts f)
        {
            var key = f.Edition == "java" ? "java" : "bedrock";
            if (!f.RulesOk.HasValue) Add(items, "firewallRules", "unknown", null, null);
            else if (f.RulesOk.Value) Add(items, "firewallRules", "ok", null, null);
            else Add(items, "firewallRules", "warn", null, "firewall");   // hand-made equivalent rules are possible, so only a warning

            if (f.Net == null || !f.Net.Done) { Add(items, "firewallBlock", "unknown", null, null); Add(items, "firewallProfile", "unknown", null, null); return; }
            int blocks = f.Net.PrivateBlocks(key);
            if (blocks > 0) Add(items, "firewallBlock", "fail", P("n", blocks), null);   // only explained (wf.msc); never deleted by the panel
            else Add(items, "firewallBlock", "ok", null, null);
            if (!f.Net.PrivateFirewallOn.HasValue && !f.Net.PrivateAllowsRules.HasValue) Add(items, "firewallProfile", "unknown", null, null);
            else if (f.Net.PrivateFirewallOn == true && f.Net.PrivateAllowsRules == false) Add(items, "firewallProfile", "fail", null, null);
            else Add(items, "firewallProfile", "ok", null, null);
        }

        // A connection with a default gateway on the Public (or domain) profile: the Block rule for Domain + Public applies there.
        static void NetworkItem(List<object> items, Facts f)
        {
            if (f.Net == null || !f.Net.Done || f.GatewayInterfaces == null) { Add(items, "networkProfile", "unknown", null, null); return; }
            var mine = f.Net.Profiles.Where(p => f.GatewayInterfaces.Contains(p.Index)).ToList();
            var publicOnes = mine.Where(p => string.Equals(p.Category, "Public", StringComparison.OrdinalIgnoreCase)).ToList();
            var domain = mine.Where(p => (p.Category ?? "").StartsWith("Domain", StringComparison.OrdinalIgnoreCase)).ToList();
            if (publicOnes.Count > 0) Add(items, "networkProfile", "fail", P("names", string.Join(", ", publicOnes.Select(p => p.Alias).Where(a => a.Length > 0))), "network");
            else if (domain.Count > 0) Add(items, "networkProfile", "warn", P("names", string.Join(", ", domain.Select(p => p.Alias).Where(a => a.Length > 0))), null);
            else if (mine.Count > 0) Add(items, "networkProfile", "ok", null, null);
            else Add(items, "networkProfile", "skip", null, null);
        }

        static void AddressItem(List<object> items, Facts f)
        {
            var a = (f.Addresses ?? new List<string>()).Where(x => !string.IsNullOrEmpty(x)).ToList();
            if (a.Count == 0) Add(items, "addresses", "fail", null, null);
            else if (a.Any(x => x.StartsWith("169.254.", StringComparison.Ordinal))) Add(items, "addresses", "warn", P("ips", string.Join(", ", a)), null);
            else if (a.Count > 1) Add(items, "addresses", "info", P("ips", string.Join(", ", a)), null);
            else Add(items, "addresses", "ok", P("ip", a[0]), null);
        }

        static void VersionItems(List<object> items, Facts f, bool java)
        {
            if (java)
            {
                if (!string.IsNullOrEmpty(f.JavaMinecraft)) Add(items, "javaVersion", "info", P("version", f.JavaMinecraft), null);
                if (f.Geyser)
                {
                    if (!f.GeyserUpdate.HasValue) Add(items, "geyserVersion", "unknown", null, "geyserCard");
                    else if (f.GeyserUpdate.Value) Add(items, "geyserVersion", "warn", null, "geyserCard");
                    else Add(items, "geyserVersion", "ok", null, null);
                }
                return;
            }
            Version installed, latest;
            if (string.IsNullOrEmpty(f.Installed) || !Version.TryParse(f.Installed, out installed)) { Add(items, "version", "unknown", null, "versionCard"); return; }
            // The newest version is only trusted for a day: the check never asks the internet itself, so an old result means "unknown".
            bool fresh = f.LatestCheckedAt.HasValue && f.Now - f.LatestCheckedAt.Value < TimeSpan.FromHours(24) && f.LatestCheckedAt.Value <= f.Now.AddMinutes(5);
            if (!fresh || string.IsNullOrEmpty(f.Latest) || !Version.TryParse(f.Latest, out latest) || latest == None)
                Add(items, "version", "unknown", P("installed", f.Installed), "versionCard");
            else if (latest > installed)
                Add(items, "version", "fail", P("installed", f.Installed, "latest", f.Latest), "versionCard");
            else
                Add(items, "version", "ok", P("installed", f.Installed), null);
        }

        static void JoinItems(List<object> items, Facts f, bool java)
        {
            var ip = (f.Addresses ?? new List<string>()).FirstOrDefault(x => !string.IsNullOrEmpty(x)) ?? "";
            if (java)
            {
                Add(items, "joinJava", "info", P("ip", ip, "port", f.ServerPort), null);
                if (f.Geyser) Add(items, "joinGeyser", "info", P("ip", ip, "port", f.GeyserPort), null);
                if (f.Geyser)
                    foreach (var w in f.GeyserWarnings ?? new List<string>()) Add(items, "geyserConfig", "warn", P("setting", w), "geyserCard");
            }
            else
            {
                Add(items, "joinBedrock", "info", P("ip", ip, "port", f.ServerPort, "name", f.ServerName ?? ""), null);
                if (string.Equals((f.LanVisibility ?? "").Trim(), "false", StringComparison.OrdinalIgnoreCase)) Add(items, "lanVisibility", "warn", null, null);
            }
            if (f.AllowlistOn) Add(items, "allowlist", "info", null, null);
            if (f.ServerState == "running" && f.MaxPlayers > 0 && f.Players >= f.MaxPlayers) Add(items, "full", "warn", P("n", f.Players, "max", f.MaxPlayers), null);
        }

        static void DiskItem(List<object> items, Facts f)
        {
            if (!f.DiskFree.HasValue) { Add(items, "disk", "unknown", null, null); return; }
            var p = P("free", f.DiskFree.Value, "drive", f.Drive ?? "");
            switch (DiskSpace.Level(f.DiskFree.Value, f.BackupBytes))
            {
                case "fail": Add(items, "disk", "fail", p, null); break;
                case "warn": Add(items, "disk", "warn", p, null); break;
                default: Add(items, "disk", "ok", p, null); break;
            }
        }
    }
}

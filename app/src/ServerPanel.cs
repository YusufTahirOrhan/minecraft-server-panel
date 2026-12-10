// Minecraft Server Panel 3.0 – local management panel for a Minecraft Bedrock server.
// By default it opens only on this computer (http://127.0.0.1:19150). If "Phone access" is on, phones on the same network
// can also sign in with a PIN at http://<this computer's local network address>:19150.
// "Online play" (optional, playit.gg) lets players on other networks join too: the panel starts the setup
// and writes the setting; the server manager process (server-host.ps1) runs the playit agent.
// The web UI files are in app\panel\. To rebuild: app\src\build.ps1
// 10 minutes after the window is closed the panel exits by itself (not while phone access is on); the server is not affected.
// The install folder can be anywhere: the panel finds its paths from <install folder>\app, where its own exe is.
// Language: management-settings.json "Language" ("tr" or "en"; "tr" if missing or any other value). Every text the panel returns
// is picked for the current language with Localization.T(turkish, english); a language change takes effect immediately.
// Power plan: management-settings.json "ChangePowerPlan" (off if missing) only controls what server-host.ps1 does; the panel
// touches the power plan and lid setting only to undo a change that a previous session recorded in status.json.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;
using Diag = MinecraftServerPanel.Diagnostics;

namespace ServerPanel
{
    // UI language. Program reads the Language setting from management-settings.json on every request (if the file changed) and
    // stores it here (see Program.RefreshLanguage); other classes only use T.
    static class Localization
    {
        static volatile bool english;

        internal static bool English { get { return english; } set { english = value; } }
        internal static string Language { get { return english ? "en" : "tr"; } }

        // Text shown to the user: the Turkish or English version, depending on the current language.
        internal static string T(string tr, string en) { return english ? en : tr; }

        // Language value in the settings file: "en" only if it is exactly "en"; anything else (missing, empty, invalid like "EN") is "tr"
        // (common.ps1 also compares case-sensitively: -ceq 'en').
        internal static string NormalizeLanguage(object o)
        {
            var s = o as string;
            return s != null && string.Equals(s, "en", StringComparison.Ordinal) ? "en" : "tr";
        }
    }

    class Request
    {
        public string Method = "";
        public string Path = "";
        public string Query = "";
        public Dictionary<string, string> Headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public byte[] Body = new byte[0];
        public bool IsLocal;             // is the connection from this computer (TCP remote end 127.0.0.1 / ::1)
        public string RemoteIp = "?";    // address of the connecting device (for the wrong-PIN limit)
        public string RenewedToken;  // if the session's last-used time was updated, the cookie is renewed too
        public long UploadLength = -1;   // >= 0: a file upload (see IsUploadPath) whose body is read only after the checks in Route
        public NetworkStream Stream;     // the connection, for reading an upload's body
        public bool UploadRead;          // ReceiveUpload has read (or tried to read) the body

        public string Param(string name)
        {
            foreach (var part in Query.Split('&'))
            {
                if (part.Length == 0) continue;
                int e = part.IndexOf('=');
                string k = e >= 0 ? part.Substring(0, e) : part;
                if (Uri.UnescapeDataString(k) == name)
                    return e >= 0 ? Uri.UnescapeDataString(part.Substring(e + 1).Replace('+', ' ')) : "";
            }
            return null;
        }

        public Dictionary<string, object> Json()
        {
            if (Body.Length == 0) return new Dictionary<string, object>();
            try
            {
                var o = new JavaScriptSerializer().DeserializeObject(Encoding.UTF8.GetString(Body)) as Dictionary<string, object>;
                return o ?? new Dictionary<string, object>();
            }
            catch { return new Dictionary<string, object>(); }
        }
    }

    class Response
    {
        public int Code = 200;
        public string ContentType = "application/json; charset=utf-8";
        public byte[] Data = new byte[0];
        public List<string> ExtraHeaders = new List<string>();   // e.g. "Set-Cookie: ..." (single line)
        public string FilePath;          // if set, the body is this file (streamed, then deleted; Data is ignored)
        public string CacheControl;      // null: no-store (everything except map tiles whose version matches, see MinimapTile)
    }

    // A record in players.json (a player who has connected before).
    class PlayerRecord
    {
        public string Name = "";
        public string Xuid = "";
        public string LastJoin = "";
    }

    // Contents of a backup zip; cached by file name, size and modification time.
    class BackupSummary
    {
        public long Size;
        public long Time;
        public List<string> WorldsDir = new List<string>();
        public string ActiveWorld;
        public string Kind = "stop";   // "running" or "crash" from the zip's backup-info.json; "stop" for every other backup
    }

    // Session opened by a phone sign-in (sessions.json). The token itself is not stored, only its SHA-256 hash.
    class SessionRecord
    {
        public string Hash = "";
        public DateTime Created;
        public DateTime LastUsed;
        public string Device = "";
    }

    // Limits wrong PIN attempts: at most 5 per address in 10 minutes, at most 30 per hour from all devices.
    // The time is passed in (UTC); the class uses its own lock.
    class AttemptLimiter
    {
        public int PerAddressLimit = 5;
        public TimeSpan PerAddressWindow = TimeSpan.FromMinutes(10);
        public int GlobalLimit = 30;
        public TimeSpan GlobalWindow = TimeSpan.FromHours(1);
        readonly List<KeyValuePair<string, DateTime>> errors = new List<KeyValuePair<string, DateTime>>();

        public bool IsBlocked(string address, DateTime now)
        {
            lock (errors)
            {
                Parse(now);
                if (errors.Count >= GlobalLimit) return true;
                int count = 0;
                foreach (var h in errors)
                    if (h.Key == address && now - h.Value < PerAddressWindow) count++;
                return count >= PerAddressLimit;
            }
        }

        public void AddFailure(string address, DateTime now)
        {
            lock (errors)
            {
                Parse(now);
                errors.Add(new KeyValuePair<string, DateTime>(address, now));
            }
        }

        // A correct PIN clears that address's failed attempts.
        public void Clear(string address)
        {
            lock (errors) errors.RemoveAll(h => h.Key == address);
        }

        // Expired entries (and entries dated in the future, if the clock was set back) are dropped.
        void Parse(DateTime now)
        {
            errors.RemoveAll(h => now - h.Value >= GlobalWindow || h.Value - now > TimeSpan.FromMinutes(1));
        }
    }

    // TCP socket the panel listens on: only on the local address (127.0.0.1) while phone access is off, on all IPv4
    // addresses (0.0.0.0) while it is on. Both cannot be open on the same port, so a switch first stops the old
    // listener under the lock and then starts the new one; there is at most one listener at any time. The accept loop
    // continues with the new listener when it sees the stopped one's error; if no listener is left, it retries the requested address.
    // Connections accepted earlier (e.g. the request that asked for the change) are not dropped when the listener changes.
    // Sockets are not inherited by child processes (see DisableHandleInheritance).
    // Connections handled at the same time are limited: at most 8 per network address, 32 from the network in total, and 64
    // from this computer (loopback). A connection over the limit is closed at once; a single device on the network cannot tie up the panel.
    class Listener
    {
        readonly object sync = new object();
        readonly IPAddress localAddress, anyAddress;
        readonly int port;
        TcpListener active;       // the one listening now (null: none)
        bool activeGlobal;         // is the active listener on the any-address
        bool requestedGlobal;       // address the accept loop tries to open if no listener is left
        public Action<Exception> ReportError = delegate { };
        internal int PerAddressLimit = 8, RemoteLimit = 32, LocalLimit = 64;
        readonly object counterLock = new object();
        readonly Dictionary<string, int> connectionsPerAddress = new Dictionary<string, int>();
        int remoteConnection, localConnection;

        public Listener(IPAddress localAddress, IPAddress anyAddress, int port)
        {
            this.localAddress = localAddress;
            this.anyAddress = anyAddress;
            this.port = port;
        }

        public bool IsListening { get { lock (sync) return active != null; } }
        public bool IsGlobal { get { lock (sync) return active != null && activeGlobal; } }

        // .NET Framework creates inheritable sockets: if a long-lived process started by the panel (server-host.ps1,
        // internet.ps1 and the bedrock_server and playitd they start) got a copy of the listening socket, the port would stay
        // open in that process even after the panel exits or switches listeners (the panel could not reopen, phone access could
        // not be turned on or off). So the listening socket and accepted connections are not inherited by child processes.
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetHandleInformation(IntPtr obj, uint mask, uint flags);

        internal static void DisableHandleInheritance(Socket s)
        {
            try { SetHandleInformation(s.Handle, 1, 0); }   // clear HANDLE_FLAG_INHERIT
            catch { }
        }

        // The port is tried a few times against brief conflicts.
        TcpListener StartListener(bool isGlobal)
        {
            SocketException last = null;
            for (int attempt = 0; attempt < 5; attempt++)
            {
                if (attempt > 0) Thread.Sleep(200);
                var l = new TcpListener(isGlobal ? anyAddress : localAddress, port);
                DisableHandleInheritance(l.Server);
                try { l.Start(); return l; }
                catch (SocketException e) { last = e; }
            }
            throw last;
        }

        // Moves the listener to the requested address. Returns null on success, otherwise an error text. If the any-address
        // cannot be taken it falls back to the local address; if that fails too, the accept loop retries the local address.
        // It never stays on the any-address unless asked to.
        public string Configure(bool isGlobal)
        {
            lock (sync)
            {
                if (active != null && activeGlobal == isGlobal) { requestedGlobal = isGlobal; return null; }
                if (active != null)
                {
                    try { active.Stop(); } catch (Exception e) { ReportError(e); }
                    active = null;
                }
                try
                {
                    active = StartListener(isGlobal);
                    activeGlobal = isGlobal;
                    requestedGlobal = isGlobal;
                    return null;
                }
                catch (Exception e)
                {
                    ReportError(e);
                    requestedGlobal = false;
                    if (isGlobal)
                    {
                        try { active = StartListener(false); activeGlobal = false; }
                        catch (Exception e2) { ReportError(e2); }
                    }
                    return e.Message;
                }
            }
        }

        // Never returns: handler is called on the thread pool for each incoming connection.
        public void AcceptLoop(WaitCallback handler)
        {
            int failed = 0;
            while (true)
            {
                TcpListener l;
                lock (sync)
                {
                    if (active == null)
                    {
                        try { active = StartListener(requestedGlobal); activeGlobal = requestedGlobal; failed = 0; }
                        catch (Exception e) { if (failed++ % 30 == 0) ReportError(e); }
                    }
                    l = active;
                }
                if (l == null) { Thread.Sleep(2000); continue; }
                TcpClient c;
                try { c = l.AcceptTcpClient(); }
                catch (Exception e)
                {
                    // If the listener was switched, the old one's error is expected; continue with the new one.
                    bool changed;
                    lock (sync) changed = !ReferenceEquals(l, active);
                    if (!changed) { ReportError(e); Thread.Sleep(200); }
                    continue;
                }
                DisableHandleInheritance(c.Client);
                string key;
                if (!TryReserveSlot(c, out key))
                {
                    try { c.Close(); } catch { }
                    continue;
                }
                var link = c;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    try { handler(link); }
                    finally { ReleaseSlot(key); }
                });
            }
        }

        // Reserves a slot for the connection; false if the limit is reached. key: value to pass to ReleaseSlot (null: loopback).
        internal bool TryReserveSlot(TcpClient c, out string key)
        {
            key = null;
            IPAddress address = null;
            try
            {
                var endpoint = c.Client.RemoteEndPoint as IPEndPoint;
                if (endpoint != null) address = endpoint.Address;
            }
            catch { }
            if (address != null && address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
            lock (counterLock)
            {
                if (address != null && IPAddress.IsLoopback(address))
                {
                    if (localConnection >= LocalLimit) return false;
                    localConnection++;
                    return true;
                }
                var name = address != null ? address.ToString() : "?";
                int n;
                connectionsPerAddress.TryGetValue(name, out n);
                if (n >= PerAddressLimit || remoteConnection >= RemoteLimit) return false;
                connectionsPerAddress[name] = n + 1;
                remoteConnection++;
                key = name;
                return true;
            }
        }

        internal void ReleaseSlot(string key)
        {
            lock (counterLock)
            {
                if (key == null) { localConnection--; return; }
                remoteConnection--;
                int n;
                if (connectionsPerAddress.TryGetValue(key, out n))
                {
                    if (n <= 1) connectionsPerAddress.Remove(key);
                    else connectionsPerAddress[key] = n - 1;
                }
            }
        }
    }

    // Side-effect-free helpers for phone access: PIN hash, session token, cookie, Host/Origin check, session
    // list, firewall check output and shortcut. They do not touch Program's state, so they can be tested on their own.
    static class Access
    {
        internal const int PinIterations = 100000;                                         // PBKDF2 iteration count
        internal const int MaxSessions = 20;
        internal static readonly TimeSpan SessionLifetime = TimeSpan.FromDays(30);             // from last use
        internal static readonly TimeSpan LastUsedWriteInterval = TimeSpan.FromHours(1);    // last use is written at most once an hour
        internal const string CookieName = "session";

        // The PIN is digits only, 6-10 digits.
        internal static bool IsValidPinFormat(string pin)
        {
            if (pin == null || pin.Length < 6 || pin.Length > 10) return false;
            foreach (char c in pin) if (c < '0' || c > '9') return false;
            return true;
        }

        // Stored format: pbkdf2$<iterations>$<salt, Base64>$<hash, Base64> (16-byte random salt, 20-byte hash: the HMAC-SHA1 block
        // size; more would make verification twice as slow without adding security). The PIN itself is never stored.
        internal const int PinHashLength = 20;

        internal static string HashPin(string pin)
        {
            var salt = new byte[16];
            using (var rng = new RNGCryptoServiceProvider()) rng.GetBytes(salt);
            byte[] hash;
            using (var kdf = new Rfc2898DeriveBytes(pin, salt, PinIterations)) hash = kdf.GetBytes(PinHashLength);
            return "pbkdf2$" + PinIterations.ToString(CultureInfo.InvariantCulture) + "$" + Convert.ToBase64String(salt) + "$" + Convert.ToBase64String(hash);
        }

        static bool ParsePinHash(string record, out int iterations, out byte[] salt, out byte[] hash)
        {
            iterations = 0; salt = null; hash = null;
            if (string.IsNullOrEmpty(record)) return false;
            var p = record.Split('$');
            if (p.Length != 4 || p[0] != "pbkdf2") return false;
            if (!int.TryParse(p[1], NumberStyles.None, CultureInfo.InvariantCulture, out iterations) || iterations < 10000 || iterations > 1000000) return false;
            try
            {
                salt = Convert.FromBase64String(p[2]);
                hash = Convert.FromBase64String(p[3]);
            }
            catch (FormatException) { return false; }
            return salt.Length >= 8 && salt.Length <= 64 && hash.Length >= 16 && hash.Length <= 64;
        }

        internal static bool IsValidPinHash(string record)
        {
            int iterations;
            byte[] salt, hash;
            return ParsePinHash(record, out iterations, out salt, out hash);
        }

        // Hashes are compared in constant time (so response times reveal nothing about the PIN). For longer hashes in old records
        // (e.g. 32 bytes) only the first 20 bytes (the first PBKDF2 block, which alone depends on the PIN) are computed
        // and compared; so they are also verified in single-block time.
        internal static bool VerifyPin(string pin, string record)
        {
            int iterations;
            byte[] salt, expected;
            if (pin == null || !ParsePinHash(record, out iterations, out salt, out expected)) return false;
            int n = Math.Min(expected.Length, PinHashLength);
            if (n < expected.Length)
            {
                var first = new byte[n];
                Buffer.BlockCopy(expected, 0, first, 0, n);
                expected = first;
            }
            byte[] account;
            using (var kdf = new Rfc2898DeriveBytes(pin, salt, iterations)) account = kdf.GetBytes(n);
            return FixedTimeEquals(account, expected);
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining | System.Runtime.CompilerServices.MethodImplOptions.NoOptimization)]
        internal static bool FixedTimeEquals(byte[] a, byte[] b)
        {
            if (a == null || b == null) return false;
            int diff = a.Length ^ b.Length;
            int n = Math.Min(a.Length, b.Length);
            for (int i = 0; i < n; i++) diff |= a[i] ^ b[i];
            return diff == 0;
        }

        // Session token: 32 random bytes, Base64url (no padding) = 43 characters.
        internal static string NewToken()
        {
            var b = new byte[32];
            using (var rng = new RNGCryptoServiceProvider()) rng.GetBytes(b);
            return Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');
        }

        internal static bool IsValidTokenFormat(string j)
        {
            if (j == null || j.Length != 43) return false;
            foreach (char c in j)
                if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_')) return false;
            return true;
        }

        // SHA-256 hash of the token (lowercase hex, 64 characters); sessions.json stores this instead of the token.
        internal static string HashToken(string j)
        {
            using (var sha = SHA256.Create())
            {
                var h = sha.ComputeHash(Encoding.ASCII.GetBytes(j ?? ""));
                var sb = new StringBuilder(64);
                foreach (byte x in h) sb.Append(x.ToString("x2", CultureInfo.InvariantCulture));
                return sb.ToString();
            }
        }

        internal static bool IsValidHashFormat(string s)
        {
            if (s == null || s.Length != 64) return false;
            foreach (char c in s) if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
            return true;
        }

        internal static string CookieHeader(string token)
        {
            return "Set-Cookie: " + CookieName + "=" + token + "; Path=/; Max-Age=2592000; HttpOnly; SameSite=Strict";
        }

        // Value of a cookie from the "Cookie: a=1; session=xyz" header; null if missing.
        internal static string CookieValue(string title, string name)
        {
            if (string.IsNullOrEmpty(title)) return null;
            foreach (var part in title.Split(';'))
            {
                int e = part.IndexOf('=');
                if (e < 0 || part.Substring(0, e).Trim() != name) continue;
                var v = part.Substring(e + 1).Trim();
                if (v.Length >= 2 && v[0] == '"' && v[v.Length - 1] == '"') v = v.Substring(1, v.Length - 2);
                return v;
            }
            return null;
        }

        // Host header: 127.0.0.1:<port> and localhost:<port> always; while phone access is on, also this computer's local
        // network addresses (<ip>:<port>). Any other name is rejected (against DNS rebinding attacks).
        internal static bool IsHostAllowed(string host, int port, bool phoneEnabled, IEnumerable<string> ips)
        {
            if (string.IsNullOrEmpty(host)) return false;
            var h = host.Trim().ToLowerInvariant();
            var suffix = ":" + port.ToString(CultureInfo.InvariantCulture);
            if (h == "127.0.0.1" + suffix || h == "localhost" + suffix) return true;
            if (!phoneEnabled || ips == null || !h.EndsWith(suffix, StringComparison.Ordinal)) return false;
            var ip = h.Substring(0, h.Length - suffix.Length);
            return ip.Length > 0 && ips.Any(x => string.Equals(x, ip, StringComparison.OrdinalIgnoreCase));
        }

        // On POST, an Origin header, if present, must be the request's own address: "http://" + Host.
        internal static bool IsOriginAllowed(string origin, string host)
        {
            if (origin == null) return true;
            if (string.IsNullOrEmpty(host)) return false;
            return string.Equals(origin.Trim(), "http://" + host.Trim(), StringComparison.OrdinalIgnoreCase);
        }

        // Short device name from the user agent, e.g. "Android 14 - Chrome" (at most 60 characters; only fixed words
        // and version digits are taken).
        internal static string DescribeDevice(string ua)
        {
            ua = ua ?? "";
            string system;
            if (ua.Contains("iPhone")) system = "iPhone";
            else if (ua.Contains("iPad")) system = "iPad";
            else if (ua.Contains("Android"))
            {
                var m = Regex.Match(ua, @"Android ([0-9]{1,2})");
                system = m.Success ? "Android " + m.Groups[1].Value : "Android";
            }
            else if (ua.Contains("Windows")) system = "Windows";
            else if (ua.Contains("Macintosh") || ua.Contains("Mac OS")) system = "Mac";
            else if (ua.Contains("Linux")) system = "Linux";
            else system = Localization.T("Bilinmeyen cihaz", "Unknown device");
            string browser = "";
            if (ua.Contains("SamsungBrowser")) browser = "Samsung Internet";
            else if (ua.Contains("EdgA/") || ua.Contains("EdgiOS/") || ua.Contains("Edg/")) browser = "Edge";
            else if (ua.Contains("OPR/") || ua.Contains("OPT/")) browser = "Opera";
            else if (ua.Contains("Firefox/") || ua.Contains("FxiOS/")) browser = "Firefox";
            else if (ua.Contains("CriOS/") || ua.Contains("Chrome/")) browser = "Chrome";
            else if (ua.Contains("Safari/")) browser = "Safari";
            var s = browser.Length > 0 ? system + " - " + browser : system;
            return s.Length > 60 ? s.Substring(0, 60) : s;
        }

        // ---- Session list (sessions.json): [ { Hash, Created, LastUsed, Device } ], at most 20 records.

        // Removes expired sessions (30 days since last use) and future-dated ones (clock set back or file corrupt);
        // true if anything was removed.
        internal static bool RemoveExpired(List<SessionRecord> list, DateTime now)
        {
            return list.RemoveAll(o => now - o.LastUsed > SessionLifetime || o.LastUsed > now.AddDays(1) || o.Created > now.AddDays(1)) > 0;
        }

        // Finds the valid session with a matching hash (null if none). changed: the list must be saved; renewed: this session's
        // last-used time was updated (at most once an hour).
        internal static SessionRecord FindSession(List<SessionRecord> list, string hash, DateTime now, out bool changed, out bool renewed)
        {
            changed = RemoveExpired(list, now);
            renewed = false;
            if (!IsValidHashFormat(hash)) return null;
            var needle = Encoding.ASCII.GetBytes(hash);
            SessionRecord found = null;
            foreach (var o in list)
                if (FixedTimeEquals(Encoding.ASCII.GetBytes(o.Hash), needle)) found = o;
            if (found != null && now - found.LastUsed >= LastUsedWriteInterval)
            {
                found.LastUsed = now;
                changed = true;
                renewed = true;
            }
            return found;
        }

        // Adds a new session; if there are already 20 records, the ones unused for the longest time are removed.
        internal static void AddSession(List<SessionRecord> list, SessionRecord newSession, DateTime now)
        {
            RemoveExpired(list, now);
            list.RemoveAll(o => o.Hash == newSession.Hash);
            while (list.Count >= MaxSessions) list.Remove(list.OrderBy(o => o.LastUsed).First());
            list.Add(newSession);
        }

        // Value read from JSON (array) → records; broken records are skipped.
        internal static List<SessionRecord> ParseSessions(object rootDir)
        {
            var l = new List<SessionRecord>();
            var array = rootDir as object[];
            if (array == null) return l;
            foreach (var o in array)
            {
                var d = o as Dictionary<string, object>;
                if (d == null) continue;
                var k = new SessionRecord();
                k.Hash = (Text(d, "Hash") ?? "").Trim().ToLowerInvariant();
                DateTime created, last;
                if (!IsValidHashFormat(k.Hash) || !TryParseDate(Text(d, "Created"), out created) || !TryParseDate(Text(d, "LastUsed"), out last)) continue;
                k.Created = created;
                k.LastUsed = last;
                var device = Text(d, "Device") ?? "";
                k.Device = device.Length > 60 ? device.Substring(0, 60) : device;
                if (!l.Any(x => x.Hash == k.Hash)) l.Add(k);
            }
            return l;
        }

        internal static List<object> SerializeSessions(List<SessionRecord> list)
        {
            var r = new List<object>();
            foreach (var k in list)
            {
                var d = new Dictionary<string, object>();
                d["Hash"] = k.Hash;
                d["Created"] = k.Created.ToString("s", CultureInfo.InvariantCulture);
                d["LastUsed"] = k.LastUsed.ToString("s", CultureInfo.InvariantCulture);
                d["Device"] = k.Device;
                r.Add(d);
            }
            return r;
        }

        static string Text(Dictionary<string, object> d, string k)
        {
            object o;
            return d.TryGetValue(k, out o) && o != null ? Convert.ToString(o, CultureInfo.InvariantCulture) : null;
        }

        static bool TryParseDate(string s, out DateTime t)
        {
            return DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out t);
        }

        // Output of the firewall check (hidden PowerShell; one line per rule of this program, DONE at the end):
        //   RULE|<direction>|<action>|<enabled>|<profile>|<protocol>|<local port>|<remote address>
        // To be accepted there must be exactly these two rules (both inbound and enabled): a TCP <port> allow rule only on Private
        // networks (profile 2) and from the local subnet (LocalSubnet); a rule blocking everything on Domain + Public (1 + 4 = 5).
        internal static bool IsRuleOutputOk(string output, int port)
        {
            if (output == null) return false;
            bool done = false, allow = false, block = false;
            int count = 0;
            var portText = port.ToString(CultureInfo.InvariantCulture);
            foreach (var raw in output.Split('\n'))
            {
                var line = raw.Trim();
                if (line == "DONE") { done = true; continue; }
                if (!line.StartsWith("RULE|", StringComparison.Ordinal)) continue;
                count++;
                var p = line.Substring("RULE|".Length).Split('|');   // 3.0 kept the 2.x offset (6, "KURAL|") and never matched
                if (p.Length != 7 || !SameText(p[0], "Inbound") || !SameText(p[2], "True")) continue;
                if (SameText(p[1], "Allow") && p[3] == "2" && SameText(p[4], "TCP") && p[5] == portText && SameText(p[6], "LocalSubnet")) allow = true;
                else if (SameText(p[1], "Block") && p[3] == "5" && SameText(p[4], "Any") && SameText(p[5], "Any") && SameText(p[6], "Any")) block = true;
            }
            return done && allow && block && count == 2;
        }

        // The Java server's rules (java.exe): the two rules above for TCP 25565, and optionally the two Geyser rules (UDP and TCP 19132, both
        // Private + LocalSubnet). needGeyser: the Geyser rules must be there (Bedrock players on); otherwise both sets are accepted. Any
        // other rule for java.exe in the group makes the set incomplete.
        internal static bool IsJavaRuleOutputOk(string output, bool needGeyser)
        {
            if (output == null) return false;
            bool done = false, allow = false, block = false, udp = false, tcp = false;
            int count = 0;
            foreach (var raw in output.Split('\n'))
            {
                var line = raw.Trim();
                if (line == "DONE") { done = true; continue; }
                if (!line.StartsWith("RULE|", StringComparison.Ordinal)) continue;
                count++;
                var p = line.Substring("RULE|".Length).Split('|');
                if (p.Length != 7 || !SameText(p[0], "Inbound") || !SameText(p[2], "True")) continue;
                bool privateLan = SameText(p[1], "Allow") && p[3] == "2" && SameText(p[6], "LocalSubnet");
                if (privateLan && SameText(p[4], "TCP") && p[5] == "25565") allow = true;
                else if (privateLan && SameText(p[4], "UDP") && p[5] == "19132") udp = true;
                else if (privateLan && SameText(p[4], "TCP") && p[5] == "19132") tcp = true;
                else if (SameText(p[1], "Block") && p[3] == "5" && SameText(p[4], "Any") && SameText(p[5], "Any") && SameText(p[6], "Any")) block = true;
            }
            if (!done || !allow || !block) return false;
            if (udp && tcp && count == 4) return true;
            return !needGeyser && !udp && !tcp && count == 2;
        }

        static bool SameText(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

        // Creates a .lnk shortcut (WScript.Shell COM object; called through reflection since C# 5 has no dynamic).
        internal static void CreateShortcut(string lnk, string target, string arguments, string workingFolder, string description, string icon)
        {
            var type = Type.GetTypeFromProgID("WScript.Shell");
            if (type == null) throw new InvalidOperationException(Localization.T("WScript.Shell kullanılamıyor.", "WScript.Shell is not available."));
            object shell = Activator.CreateInstance(type);
            object shortcut = null;
            try
            {
                shortcut = type.InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod, null, shell, new object[] { lnk });
                var shortcutType = shortcut.GetType();
                shortcutType.InvokeMember("TargetPath", System.Reflection.BindingFlags.SetProperty, null, shortcut, new object[] { target });
                shortcutType.InvokeMember("Arguments", System.Reflection.BindingFlags.SetProperty, null, shortcut, new object[] { arguments });
                shortcutType.InvokeMember("WorkingDirectory", System.Reflection.BindingFlags.SetProperty, null, shortcut, new object[] { workingFolder });
                shortcutType.InvokeMember("Description", System.Reflection.BindingFlags.SetProperty, null, shortcut, new object[] { description });
                shortcutType.InvokeMember("IconLocation", System.Reflection.BindingFlags.SetProperty, null, shortcut, new object[] { icon });
                shortcutType.InvokeMember("WindowStyle", System.Reflection.BindingFlags.SetProperty, null, shortcut, new object[] { 7 });   // minimized
                shortcutType.InvokeMember("Save", System.Reflection.BindingFlags.InvokeMethod, null, shortcut, null);
            }
            finally
            {
                if (shortcut != null) System.Runtime.InteropServices.Marshal.ReleaseComObject(shortcut);
                System.Runtime.InteropServices.Marshal.ReleaseComObject(shell);
            }
        }
    }

    // Side-effect-free helpers for online play (playit.gg): setup.json and internet.json written by internet.ps1 and
    // the Internet record the server manager writes to status.json are interpreted here. If the files are corrupt, incomplete or in an
    // unexpected format, safe defaults are used. They do not touch Program's state, so they can be tested on their own.
    static class Internet
    {
        internal const string AgentVersion = "2.1.0";       // common.ps1: $PlayitVersion
        internal const long AgentSize = 7868512;          // common.ps1: $PlayitSize (byte count of the pinned version)
        internal const int GamePort = 19132;              // common.ps1: $InternetPort (playit always gives 19132 for this tunnel type)
        internal static string Interrupted { get { return Localization.T("İşlem yarıda kaldı; yeniden deneyin.", "The operation was interrupted; please try again."); } }
        static readonly string[] Operations = { "download", "link", "reset" };
        static readonly string[] Stages = { "running", "done", "error", "cancel" };
        static readonly string[] TunnelStates = { "off", "connecting", "on", "error" };
        // Account claim URL (setup.json ClaimUrl): only playit.gg's claim page is accepted.
        static readonly Regex ClaimUrlPattern = new Regex(@"^https://playit\.gg/claim/[0-9A-Za-z]{1,128}\z");
        // Page for creating the tunnel on the website (status.json WebsiteLink).
        static readonly Regex WebsitePattern = new Regex(@"^https://playit\.gg/[0-9A-Za-z/_.?=&%-]{0,400}\z");
        static readonly Regex AgentIdPattern = new Regex(@"^[0-9A-Za-z-]{1,64}\z");

        // The key is looked up exactly first, then case-insensitively.
        static object ValueOf(Dictionary<string, object> d, string k)
        {
            if (d == null) return null;
            object o;
            if (d.TryGetValue(k, out o)) return o;
            foreach (var kv in d)
                if (string.Equals(kv.Key, k, StringComparison.OrdinalIgnoreCase)) return kv.Value;
            return null;
        }

        static string Text(Dictionary<string, object> d, string k) { return ValueOf(d, k) as string; }

        static int? ToInt(object o)
        {
            if (o is int) return (int)o;
            if (o is long)
            {
                long l = (long)o;
                return l >= int.MinValue && l <= int.MaxValue ? (int?)(int)l : null;
            }
            if (o is decimal)
            {
                decimal m = (decimal)o;
                return m == decimal.Truncate(m) && m >= int.MinValue && m <= int.MaxValue ? (int?)(int)m : null;
            }
            return null;
        }

        // The value itself (exact) if it is one of the listed values, otherwise null.
        static string OneOf(string s, string[] options)
        {
            return s != null && options.Contains(s) ? s : null;
        }

        // Text to display: trimmed, control characters turned into spaces, at most 500 characters; null if empty.
        internal static string SingleLine(string s)
        {
            if (s == null) return null;
            var sb = new StringBuilder(s.Length);
            foreach (char c in s) sb.Append(char.IsControl(c) ? ' ' : c);
            var t = sb.ToString().Trim();
            if (t.Length == 0) return null;
            return t.Length > 500 ? t.Substring(0, 500) : t;
        }

        // Server address (tunnel host name or IP): no spaces or control characters, at most 255 characters.
        internal static string ParseAddress(string s)
        {
            if (s == null) return null;
            s = s.Trim();
            if (s.Length == 0 || s.Length > 255) return null;
            foreach (char c in s) if (char.IsControl(c) || char.IsWhiteSpace(c)) return null;
            return s;
        }

        internal static string ParseClaimUrl(string s)
        {
            return s != null && ClaimUrlPattern.IsMatch(s) ? s : null;
        }

        internal static string ParseWebsite(string s)
        {
            return s != null && WebsitePattern.IsMatch(s) ? s : null;
        }

        // Agent ID from internet.json (not secret; used in the address of the tunnel creation page on playit.gg).
        internal static string AgentId(Dictionary<string, object> internetRecord)
        {
            var s = Text(internetRecord, "AgentId");
            return s != null && AgentIdPattern.IsMatch(s) ? s : null;
        }

        internal static string OperationName(Dictionary<string, object> k) { return OneOf(Text(k, "Operation"), Operations); }
        internal static string StageName(Dictionary<string, object> k) { return OneOf(Text(k, "Stage"), Stages); }
        internal static string LastMessage(Dictionary<string, object> k) { return SingleLine(Text(k, "Message")); }

        // Was the setup.json record written by the given process (internet.ps1's powershell process; Pid = $PID)?
        // Windows reuses process IDs, so records older than the start time are also rejected.
        internal static bool IsThisOperation(Dictionary<string, object> k, int pid, DateTime start)
        {
            int? p = ToInt(ValueOf(k, "Pid"));
            if (!p.HasValue || p.Value != pid) return false;
            var timeText = Text(k, "Time");
            DateTime z;
            if (timeText != null && DateTime.TryParse(timeText, CultureInfo.InvariantCulture, DateTimeStyles.None, out z) && z < start.AddSeconds(-2)) return false;
            return true;
        }

        // GET /api/internet "setup" object. k: setup.json (null if missing or unreadable); running: whether internet.ps1's lock
        // (Local\MinecraftServerPanel.Internet) is held right now; local: whether the request is from this computer. The account claim URL
        // is like an access key: it is only given to local requests and only while the operation is running.
        internal static Dictionary<string, object> SetupSummary(Dictionary<string, object> k, bool running, bool local)
        {
            string stage = StageName(k);
            if (running && stage != "running")
            {
                // The operation has just started and has not written its own record yet (the record in the file is an old one or unreadable).
                return SetupObject(null, "running", null, null, null, true, null);
            }
            if (stage == null) return null;
            string operation = OperationName(k);
            // When the record was written (setup.json Time): tells whether the same result is from a new attempt or an earlier one.
            string time = SingleLine(Text(k, "Time"));
            // Wrote "running" and released the lock: the operation was interrupted (e.g. the computer shut down).
            if (!running && stage == "running") return SetupObject(operation, "error", null, Interrupted, null, false, time);
            string link = local && stage == "running" ? ParseClaimUrl(Text(k, "ClaimUrl")) : null;
            return SetupObject(operation, stage, SingleLine(Text(k, "Step")), LastMessage(k), link, running, time);
        }

        static Dictionary<string, object> SetupObject(string operation, string stage, string step, string message, string link, bool running, string time)
        {
            var r = new Dictionary<string, object>();
            r["operation"] = operation;
            r["stage"] = stage;
            r["step"] = step;
            r["message"] = message;
            r["link"] = link;
            r["running"] = running;
            r["time"] = time;
            return r;
        }

        // /api/status "internet" and GET /api/internet "tunnel" object: { on, status, address, port, message, website }.
        // on: InternetEnabled setting; host: is the server manager running; inner: the Internet record in status.json;
        // serverStatus: Status in status.json; lastAddress: LastAddress in internet.json (last address shown while the server is off);
        // orphanedAgent: is this install's playit agent running without the server manager (the tunnel may still be open).
        internal static Dictionary<string, object> TunnelSummary(bool on, bool host, Dictionary<string, object> inner, string serverStatus, string lastAddress, bool orphanedAgent)
        {
            var r = new Dictionary<string, object>();
            r["on"] = on;
            if (!host)
            {
                r["status"] = orphanedAgent ? "error" : "off";
                r["address"] = ParseAddress(lastAddress);
                r["port"] = GamePort;
                r["message"] = orphanedAgent
                    ? Localization.T("playit aracı sunucu yönetim süreci olmadan çalışıyor; internetten katılım açık kalmış olabilir. Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın.",
                        "The playit agent is running without the server manager; online play may still be open. Run the \"Stop Server\" shortcut on the desktop.")
                    : on ? Localization.T("Sunucu açılınca internetten katılım da başlar.", "Online play starts when the server starts.") : null;
                r["website"] = null;
                return r;
            }
            string status = OneOf(Text(inner, "Status"), TunnelStates) ?? "off";
            int? port = ToInt(ValueOf(inner, "Port"));
            string message = SingleLine(Text(inner, "Message"));
            // The setting is on but the server manager has not started online play yet (the server is getting ready or the setting
            // will be read within a few seconds).
            if (message == null && on && status == "off" && inner != null)
            {
                if (serverStatus == "running") message = Localization.T("İnternetten katılım birkaç saniye içinde başlar.", "Online play starts in a few seconds.");
                else if (serverStatus != "stopping" && serverStatus != "backingUp")
                    message = Localization.T("Sunucu hazır olunca internetten katılım da başlar.", "Online play starts once the server is ready.");
            }
            r["status"] = status;
            r["address"] = ParseAddress(Text(inner, "Address"));
            r["port"] = port.HasValue && port.Value > 0 && port.Value <= 65535 ? port.Value : GamePort;
            r["message"] = message;
            r["website"] = ParseWebsite(Text(inner, "WebsiteLink"));
            return r;
        }
    }

    static class Program
    {
        const int Port = 19150;
        // The app's version (X.Y.Z). Its single source is app\VERSION: build.ps1 puts it into the exe's version attributes.
        static readonly string PanelVersion = ReadOwnVersion();
        // Paths are derived from the exe's location: <install folder>\app\ServerPanel.exe (order matters: PanelExe first, then
        // AppDir, then RootDir and BedrockRoot). Application.ExecutablePath is not used: it returns a wrong path if the folder name contains
        // something like '#' or '%41'. PanelExe is also used in the firewall rules and the startup shortcut.
        static readonly string PanelExe = Path.GetFullPath(typeof(Program).Assembly.Location);
        static readonly string AppDir = Path.GetDirectoryName(PanelExe);
        static readonly string RootDir = Path.GetDirectoryName(AppDir) ?? AppDir;
        static readonly string BedrockRoot = Path.Combine(RootDir, "bedrock");   // Bedrock server root (exe, worlds, settings, backups)
        static readonly string JavaRoot = Path.Combine(RootDir, "java");         // Java (Paper) server root (paper.jar, runtime, worlds, settings, backups)
        static readonly string JavaStateDir = Path.Combine(AppDir, "java");      // Java player history, positions, world settings
        static readonly string JavaExe = Path.Combine(JavaRoot, "runtime", "bin", "java.exe");
        static readonly string PaperJar = Path.Combine(JavaRoot, "paper.jar");
        static readonly string PaperInfoFile = Path.Combine(JavaRoot, "paper.json");
        // Edition whose files the panel shows ("bedrock" or "java"): read at startup, set on a switch and refreshed by the Watchdog.
        // While the server manager runs, the Edition in status.json is authoritative.
        static volatile string currentEdition = "bedrock";
        static bool IsJava { get { return currentEdition == "java"; } }
        // Paths of the current edition's server (the same layout as common.ps1 Use-Edition).
        static string ServerDir { get { return IsJava ? JavaRoot : BedrockRoot; } }
        static readonly string CommandsDir = Path.Combine(AppDir, "commands");
        static readonly string LogsDir = Path.Combine(AppDir, "logs");
        static string BackupsDir { get { return Path.Combine(ServerDir, "backups"); } }
        static string WorldsDir { get { return Path.Combine(ServerDir, "worlds"); } }
        static readonly string WebRoot = Path.Combine(AppDir, "panel");
        static readonly string StatusFile = Path.Combine(AppDir, "status.json");
        static readonly string LastShutdownFile = Path.Combine(AppDir, "last-shutdown.json");
        static string PlayersFile { get { return Path.Combine(IsJava ? JavaStateDir : AppDir, "players.json"); } }
        static string PositionsFile { get { return Path.Combine(IsJava ? JavaStateDir : AppDir, "positions.json"); } }
        static readonly string VersionsFile = Path.Combine(AppDir, "versions.json");
        static readonly string UpdateFile = Path.Combine(AppDir, "update.json");
        static string WorldSettingsFile { get { return Path.Combine(IsJava ? JavaStateDir : AppDir, "world-settings.json"); } }
        static readonly string ErrorLogFile = Path.Combine(AppDir, "panel-error.log");
        static readonly string HostErrorFile = Path.Combine(AppDir, "host-error.txt");
        static readonly string ManagementSettingsFile = Path.Combine(AppDir, "management-settings.json");
        static readonly string SessionsFile = Path.Combine(AppDir, "sessions.json");    // phone sessions (token hashes)
        static string PropertiesFile { get { return Path.Combine(ServerDir, "server.properties"); } }
        static string AllowlistFile { get { return Path.Combine(ServerDir, IsJava ? "whitelist.json" : "allowlist.json"); } }
        static string PermissionsFile { get { return Path.Combine(ServerDir, IsJava ? "ops.json" : "permissions.json"); } }
        static string ServerExe { get { return IsJava ? JavaExe : Path.Combine(BedrockRoot, "bedrock_server.exe"); } }
        static readonly string HostScript = Path.Combine(AppDir, "server-host.ps1");
        // Automatic updates (AutoUpdateEnabled): auto-update.ps1 checks, updates if needed, then starts the host. A stop request while it
        // runs writes auto-update.cancel (no start, or a stop right after it). Its last result: auto-update.json.
        static readonly string AutoUpdateScript = Path.Combine(AppDir, "auto-update.ps1");
        static readonly string AutoUpdateFile = Path.Combine(AppDir, "auto-update.json");
        static readonly string AutoUpdateCancelFile = Path.Combine(AppDir, "auto-update.cancel");
        static readonly string MinimapDir = Path.Combine(AppDir, "minimap");   // world map cache: minimap\<world key>\ (Minimap.cs PanelWorker)
        static readonly string World3DDir = Path.Combine(AppDir, "world3d");   // 3D view: atlas\<pack key>\ built from the user's own pack (World3D.cs)
        static readonly string CommonScript = Path.Combine(AppDir, "common.ps1");
        static readonly string UpdateScript = Path.Combine(AppDir, "update.ps1");
        static readonly string RestoreScript = Path.Combine(AppDir, "restore.ps1");
        static readonly string InternetScript = Path.Combine(AppDir, "internet.ps1");
        static readonly string PlayitDir = Path.Combine(AppDir, "playit");              // playitd.exe only
        static readonly string PlayitExe = Path.Combine(PlayitDir, "playitd.exe");
        static readonly string HostMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Host");
        static readonly string UpdateMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Update");
        static readonly string AutoUpdateMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.AutoUpdate");   // held by auto-update.ps1 (check, update, then start)
        static readonly string AppUpdateMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.AppUpdate");   // held by app-update.ps1 while it installs a new version of this app
        static readonly string PanelMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Panel");
        static readonly string MaintenanceMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Restore");   // held by restore.ps1 while restoring a backup
        static readonly string InternetMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Internet");   // held by internet.ps1 while a setup operation (download/link/reset) runs
        const string VersionsUrl = "https://net-secondary.web.minecraft-services.net/api/v1.0/download/links";
        static readonly string Address = "http://127.0.0.1:" + Port + "/";
        static readonly TimeSpan IdleExitTimeout = TimeSpan.FromMinutes(10);
        static readonly string[] GameModes = { "survival", "creative", "adventure" };
        static readonly string[] Difficulties = { "peaceful", "easy", "normal", "hard" };
        static readonly Regex PlayerNamePattern = new Regex(@"^[A-Za-z0-9]+( [A-Za-z0-9]+)*\z");
        static readonly Regex BackupNamePattern = new Regex(@"^backup_[0-9_-]+\.zip\z");
        static readonly TimeSpan RestoreTimeout = TimeSpan.FromMinutes(15);

        static Mutex panelMutex;
        static long lastRequestTicks = DateTime.UtcNow.Ticks;
        static readonly object sync = new object();
        static readonly object operationLock = new object();
        static readonly object versionLock = new object();
        static DateTime lastPositionRequest = DateTime.MinValue;
        static int cpuPid;
        static double cpuMs = -1;
        static DateTime cpuTime;
        static double cpuPercent;
        static string versionCache;
        static DateTime versionCacheTime = DateTime.MinValue;
        static List<string> ipCache = new List<string>();
        static DateTime ipCacheTime = DateTime.MinValue;
        static volatile bool restoreRunning;   // the restore (script) started by the panel has not finished
        static readonly object backupLock = new object();
        static readonly Dictionary<string, BackupSummary> backupCache = new Dictionary<string, BackupSummary>(StringComparer.OrdinalIgnoreCase);

        // Phone access
        static Listener listener;
        static volatile bool phoneAccess;                        // saved PhoneAccess setting (updated at startup and on change)
        static readonly object managementSettingsLock = new object();    // held by everyone doing read-modify-write on management-settings.json
        static readonly object phoneLock = new object();        // turning phone access on/off and changing the PIN happen one at a time
        static readonly object loginLock = new object();          // PIN attempts are verified one at a time (so the limit holds exactly)
        static readonly object sessionLock = new object();
        static readonly object firewallLock = new object();
        static readonly AttemptLimiter attemptLimiter = new AttemptLimiter();
        static List<SessionRecord> sessions;                         // null: not read yet
        static string sessionsStamp;                                // last read/written state of sessions.json (size:time)
        static bool rulesExist;
        static DateTime rulesCheckedAt = DateTime.MinValue;
        // Java server firewall rules (java\runtime\bin\java.exe): last check result (null: not known yet) and when it was made.
        static readonly object javaFirewallLock = new object();        // the two fields below
        static readonly object javaFirewallSetupLock = new object();   // one POST /api/java/firewall at a time (may wait for the UAC prompt)
        static bool? javaRulesExist;
        static DateTime javaRulesCheckedAt = DateTime.MinValue;
        static int javaRulesChecking;   // 1 while a background check runs
        static bool javaRulesGeyser;    // JavaGeyserEnabled when javaRulesExist was checked (a change makes the result stale)
        // Test hooks: run the (read-only) rule check script and return its output; run a script with administrator permission and
        // return an error text or null. Tests replace them; the real ones start PowerShell.
        internal static Func<string, string> ruleCheckRunner = RunRuleCheck;
        internal static Func<string, string, string> elevatedRunner = RunElevated;
        // Connection check (GET /api/diagnostics) test hooks: the read-only network check script (firewall rules, network profiles),
        // the listening ports, the free space of a drive (null: unknown), the interfaces with a default gateway and the LAN addresses.
        internal static Func<string, string> netCheckRunner = RunRuleCheck;
        internal static Func<List<Diag.PortOwner>> portReader = Diag.PortTable.Read;
        internal static Func<string, long?> diskFree = DriveFreeSpace;
        internal static Func<HashSet<int>> gatewayReader = GatewayInterfaceIndexes;
        internal static Func<List<string>> lanAddressReader = LocalIPs;
        static string startupShortcut = StartupShortcutPath();

        // Online play: per-user data folder (%LOCALAPPDATA%\MinecraftServerPanel\playit). The panel only reads
        // setup.json and internet.json from it; for playit.toml (the secret key) it only checks whether it exists.
        static string internetDataDir = InternetDataDir();
        // Cloud backup data (%LOCALAPPDATA%\MinecraftServerPanel\cloud: encrypted tokens, status.json, worker.log); tests redirect it.
        static string cloudDataDir = CloudDataDir();
        // Starts ServerPanel.exe --cloud-worker in the background (tests replace it).
        static Func<bool> cloudWorkerStarter = StartCloudWorker;

        // Text shown to the user, in the current language (see Localization).
        static string T(string tr, string en) { return Localization.T(tr, en); }

        // ---- Language setting. If management-settings.json changed (size and modification time), Language is read again; called on
        // every request and in the background round; if the file has not changed only its file info is checked. When the panel itself
        // writes the setting (WriteManagementSettings) the language is updated immediately. If the file cannot be read (e.g. being written) the old language stays.
        static readonly object languageLock = new object();
        static string languageStamp;

        static void RefreshLanguage()
        {
            try
            {
                lock (languageLock)
                {
                    var stamp = FileStamp(ManagementSettingsFile);
                    if (stamp == languageStamp) return;
                    if (stamp == "none") { Localization.English = false; languageStamp = stamp; return; }
                    var m = ReadText(ManagementSettingsFile);
                    if (m == null) return;   // unreadable: retried later
                    Dictionary<string, object> d = null;
                    if (!string.IsNullOrWhiteSpace(m))
                    {
                        try { d = new JavaScriptSerializer().DeserializeObject(m) as Dictionary<string, object>; }
                        catch { }
                    }
                    Localization.English = Localization.NormalizeLanguage(ValueOf(d, "Language")) == "en";
                    languageStamp = stamp;
                }
            }
            catch { }
        }

        // When the panel writes the settings file itself: the language it wrote takes effect immediately; the file is read again
        // on the next RefreshLanguage (another program may have written it in the meantime).
        static void SetLanguage(string language)
        {
            lock (languageLock)
            {
                Localization.English = language == "en";
                languageStamp = null;
            }
        }

        [STAThread]
        static int Main(string[] args)
        {
            // Minimap tools (app\src\Minimap.cs) run without the panel and before its mutex: they never open a window or a port.
            if (args.Length > 0 && args[0] == "--minimap-inspect")
            {
                MinecraftServerPanel.Minimap.NativeMethods.UseParentConsole();
                return MinecraftServerPanel.Minimap.MinimapInspect.Run(args, Console.Out);
            }
            if (args.Length > 0 && args[0] == "--minimap-worker")
            {
                MinecraftServerPanel.Minimap.NativeMethods.UseParentConsole();
                return MinecraftServerPanel.Minimap.MinimapWorker.Run(args, Console.Out, MinimapPalette);
            }
            // Cloud backup uploads (app\src\Cloud.cs): a background process without a window or a port.
            if (args.Length > 0 && args[0] == "--cloud-worker")
                return MinecraftServerPanel.Cloud.Worker.Run(args, Console.Out);
            // Uninstall: sign out of the cloud accounts (Google access revoked) before the data folder is removed.
            if (args.Length > 0 && args[0] == "--cloud-signout-all")
                return MinecraftServerPanel.Cloud.Worker.SignOutAll(args, Console.Out);
            if (args.Length > 0 && args[0] == "--world3d-atlas")
            {
                MinecraftServerPanel.Minimap.NativeMethods.UseParentConsole();
                return MinecraftServerPanel.World3D.World3DTool.Run(args, Console.Out);
            }
            RefreshLanguage();
            RefreshEdition();
            bool browser = !args.Contains("--no-browser") && !args.Contains("--tarayici-yok");   // also accept the 2.x flag (old startup shortcuts)
            bool createdNew;
            panelMutex = new Mutex(true, PanelMutexName, out createdNew);
            if (!createdNew)
            {
                // The panel is already open: only open its window.
                if (browser) OpenWindow();
                return 0;
            }
            // If phone access is on and the firewall rules are in place, listen on all IPv4 addresses on the network, otherwise only
            // on 127.0.0.1 (opening to the network without the rules would make Windows show its own "allow access" dialog).
            phoneAccess = (bool)ReadManagementSettings()["PhoneAccess"];
            bool isGlobal = phoneAccess && PanelRulesExist(true);
            if (phoneAccess && !isGlobal)
                LogError(T("Telefondan erişim açık ama güvenlik duvarı kuralları bulunamadı; panel şimdilik yalnızca bu bilgisayardan açılır (kurallar birkaç dakikada bir yeniden denetlenir). Kurallar silindiyse paneldeki \"Telefondan erişim\" bölümünden erişimi kapatıp yeniden açın.",
                    "Phone access is on but the firewall rules were not found; for now the panel only opens on this computer (the rules are checked again every few minutes). If the rules were deleted, turn phone access off and on again in the panel's \"Phone access\" section."));
            listener = new Listener(IPAddress.Loopback, IPAddress.Any, Port);
            listener.ReportError = LogError;
            var error = listener.Configure(isGlobal);
            if (!listener.IsListening)
            {
                MessageBox.Show(T("Panel açılamadı: " + Port + " numaralı bağlantı noktasını başka bir program kullanıyor.",
                        "The panel could not start: another program is using port " + Port + ".") + "\n\n" + error,
                    T("Sunucu Paneli", "Minecraft Server Panel"), MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
            if (browser) OpenWindow();
            // Let the largest number of network connections (Listener.RemoteLimit) get a thread at once; requests from this
            // computer should not wait for the thread pool's slow growth.
            int worker, gc;
            ThreadPool.GetMinThreads(out worker, out gc);
            ThreadPool.SetMinThreads(Math.Max(worker, 48), gc);
            var watchdog = new Thread(Watchdog);
            watchdog.IsBackground = true;
            watchdog.Start();
            listener.AcceptLoop(HandleClient);
            return 0;
        }

        // Background tasks (first round at once, then every 15 seconds): clean up leftovers from a previous session, retry
        // phone access that could not open to the network, rewrite a session list that could not be written. If no request comes for a
        // while after the window is closed, exit the panel; while phone access is on, the panel stays open in the background (phones can connect any time).
        static void Watchdog()
        {
            for (bool first = true; ; first = false)
            {
                if (!first) Thread.Sleep(15000);
                RefreshLanguage();   // log lines written in the background should use the current language too
                try { RefreshEdition(); } catch (Exception e) { LogError(e); }
                try { AutoCleanUpOldSession(); } catch (Exception e) { LogError(e); }
                try { RepairPhoneListener(); } catch (Exception e) { LogError(e); }
                try { FlushPendingSessions(); } catch (Exception e) { LogError(e); }
                if (first) CleanAppUpdateDir();
                try { CheckForAppUpdate(DateTime.UtcNow); } catch (Exception e) { LogError(e); }   // at most once every 24 h; usually only reads the time of the last check
                try { MinimapTick(DateTime.UtcNow); } catch (Exception e) { LogError(e); }        // world map: starts the background worker when due
                try { CloudTick(DateTime.UtcNow); } catch (Exception e) { LogError(e); }          // cloud backup: starts the upload worker when a retry is due
                try { world3dArea.Trim(DateTime.UtcNow, false); } catch (Exception e) { LogError(e); }   // 3D view: releases its reader and cache when idle
                if (phoneAccess) continue;
                var empty = DateTime.UtcNow - new DateTime(Interlocked.Read(ref lastRequestTicks), DateTimeKind.Utc);
                if (empty > IdleExitTimeout) Environment.Exit(0);
            }
        }

        // If phone access is on but the panel could not open to the network (e.g. the firewall rules could not be read at startup or the port
        // was in use at the time), retry after 1, 2, 5 and 10 minutes, then every 10 minutes. The rules are only
        // read; they are never created in the background (no permission dialog appears).
        static readonly int[] PhoneRetryMinutes = { 1, 2, 5, 10 };
        static readonly Stopwatch uptime = Stopwatch.StartNew();
        static int phoneRetryCount;
        static TimeSpan? phoneRetryAt;

        static void RepairPhoneListener()
        {
            if (listener == null || !phoneAccess || listener.IsGlobal)
            {
                phoneRetryCount = 0;
                phoneRetryAt = null;
                return;
            }
            var now = uptime.Elapsed;
            if (!phoneRetryAt.HasValue)
            {
                phoneRetryAt = now + TimeSpan.FromMinutes(PhoneRetryMinutes[0]);
                return;
            }
            if (now < phoneRetryAt.Value) return;
            phoneRetryCount = Math.Min(phoneRetryCount + 1, PhoneRetryMinutes.Length - 1);
            phoneRetryAt = now + TimeSpan.FromMinutes(PhoneRetryMinutes[phoneRetryCount]);
            if (!PanelRulesExist(true)) return;   // may take a while (at most 60 s): outside the phone lock
            string error = null;
            lock (phoneLock)
            {
                // Checked again under the lock: if access was turned off in the meantime, do not open to the network.
                if (phoneAccess && !listener.IsGlobal) error = listener.Configure(true);
            }
            if (listener.IsGlobal) LogError(T("Telefondan erişim: panel yeniden ağa açıldı.", "Phone access: the panel is reachable on the network again."));
            else if (error != null)
                LogError(T("Telefondan erişim: panel ağa açılamadı (" + error + "); yeniden denenecek.",
                    "Phone access: the panel could not open on the network (" + error + "); it will try again."));
        }

        // ---------------------------------------------------------------- World map (minimap)
        // The map is drawn by a separate process (ServerPanel.exe --minimap-worker, Minimap.cs PanelWorker) in background mode;
        // the panel only decides when to start it and serves the finished tiles. Nothing here reads the world itself.
        static readonly string MinimapWorkerMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.Minimap");
        const int MinimapTileBlocks = 512;                 // a level-0 tile is one region: 512 x 512 blocks, 1 px per block
        const int MinimapLevels = 4;                       // overview levels 1..4 (2^l regions per side in one tile)
        const int MinimapMaxTile = 4000;                   // |x|, |z| of a tile index (4000 regions = 2,048,000 blocks > world border)
        const string MinimapTileCache = "private, max-age=31536000, immutable";

        // The map folder of a world (app\minimap\<key>): its key is part of the tile and area URLs, so a picture of another world
        // (Bedrock and Java, or a world replaced) that the browser cached under the same level, place and version is never shown.
        static string MinimapFolderKey(string world) { return world == null ? null : Path.GetFileName(MinimapWorldDir(world)); }
        static bool MinimapKeyMatches(string k, string world) { return k != null && k == MinimapFolderKey(world); }
        static readonly TimeSpan MinimapRefreshGap = TimeSpan.FromSeconds(60);
        static readonly object minimapLock = new object();
        static DateTime? minimapLastStart;                 // UTC; the first tick after the panel starts runs at once (usually "unchanged")
        static DateTime minimapLastRefresh = DateTime.MinValue;
        static bool minimapRunNow;                         // "refresh now": run at the next possible tick regardless of the interval
        static Process minimapProcess;
        // Activity gate: a run is skipped while nothing can have changed: no player was online since the last start and the
        // world's database files (names, sizes, times) are the same. While the server runs, the files are recorded after the
        // run (a save hold makes the server write); while it is stopped, at the start.
        static bool minimapPlayersSeen;
        static string minimapDbStamp;
        static string minimapStampWorld;
        static bool minimapStampAfterRun;        // Starts the worker (world, force); tests replace it. Returns false if the process could not be started.
        static Func<string, bool, bool> minimapStarter = StartMinimapWorker;

        // World key: the first 12 hex digits of SHA-1 (UTF-8) of the world folder name (same rule as common.ps1 Get-MinimapWorldKey).
        static string MinimapWorldKey(string world) { return MinecraftServerPanel.Minimap.PanelWorker.WorldKey(world); }

        // Map folder of a world: minimap\<world key>; for the Java server's worlds the key of "java:" + the name (same rule as
        // common.ps1 Get-MinimapDirKey).
        static string MinimapWorldDir(string world) { return Path.Combine(MinimapDir, MinecraftServerPanel.Minimap.PanelWorker.DirKey(world, IsJava)); }

        // The world files the map is drawn from: the Bedrock world's database folder, the Java world's overworld region folder;
        // null if there is none (yet).
        static string MinimapLiveDir(string world)
        {
            var dir = Path.Combine(WorldsDir, world);
            if (IsJava) return MinecraftServerPanel.Minimap.JavaWorld.RegionDir(dir, 0);
            dir = Path.Combine(dir, "db");
            return Directory.Exists(dir) ? dir : null;
        }

        // Colours of the map: from the 3D view's texture atlas of the chosen pack when there is one (World3D.cs MapColours: the same
        // textures and biome tint as the 3D view), else the built-in table. Called by the worker process just before it draws; a
        // settings file that cannot be read fails the run (it is not taken as "no pack", which would redraw the map twice).
        static MinecraftServerPanel.Minimap.MapPalette MinimapPalette()
        {
            var key = World3DAtlasKey((string)ReadManagementSettingsForUpdate()["World3DPackPath"], World3DAtlasRun());
            if (key == null) return null;
            return MinecraftServerPanel.World3D.MapColours.Palette(Path.Combine(Path.Combine(World3DDir, "atlas"), key), key);
        }

        // Key of the colours the map should have now (same rule as MinimapPalette, without reading the atlas).
        static string MinimapColoursKey()
        {
            var key = World3DAtlasKey((string)ReadManagementSettings()["World3DPackPath"], World3DAtlasRun());
            return key == null ? MinecraftServerPanel.Minimap.MapPalette.BuiltinKey : MinecraftServerPanel.World3D.MapColours.KeyOf(key);
        }

        // Does the world's map still need runs for new colours: regions left on recolour.txt (recolour.<d>.txt for the Nether and the
        // End), or tiles drawn with other colours than the current ones (cache.txt "colours"; none = built in)? A map that was never
        // drawn does not count (its first run draws it).
        static bool MinimapRecolourDue(string world)
        {
            var dir = MinimapWorldDir(world);
            if (MinecraftServerPanel.Minimap.MinimapWorker.RecolourPending(dir)) return true;
            var cache = MinecraftServerPanel.Minimap.MinimapWorker.ReadKeyValues(Path.Combine(dir, "cache.txt"));
            if (!cache.ContainsKey("format")) return false;
            string colours;
            if (!cache.TryGetValue("colours", out colours)) colours = MinecraftServerPanel.Minimap.MapPalette.BuiltinKey;
            return colours != MinimapColoursKey();
        }

        // The world the map shows: the selected world (level-name), if it is a plain folder name.
        static string MinimapWorld()
        {
            var world = ReadProperty("level-name");
            if (string.IsNullOrWhiteSpace(world) || world.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || world.Contains("..")) return null;
            return world;
        }

        static bool MinimapWorkerRunning()
        {
            lock (minimapLock)
            {
                if (minimapProcess != null)
                {
                    bool exited;
                    try { exited = minimapProcess.HasExited; } catch (InvalidOperationException) { exited = true; }
                    if (!exited) return true;
                    minimapProcess.Dispose();
                    minimapProcess = null;
                }
            }
            return MutexExists(MinimapWorkerMutexName);
        }

        static bool StartMinimapWorker(string world, bool force)
        {
            var psi = new ProcessStartInfo(PanelExe, "--minimap-worker --app \"" + AppDir + "\" --world \"" + world + "\"" + (IsJava ? " --edition java" : "") + (force ? " --force" : ""));
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = AppDir;
            try
            {
                var p = Process.Start(psi);
                lock (minimapLock)
                {
                    if (minimapProcess != null) minimapProcess.Dispose();
                    minimapProcess = p;
                }
                return p != null;
            }
            catch (Exception e)
            {
                LogError(T("Dünya haritası güncellenemedi: " + e.Message, "The world map could not be refreshed: " + e.Message));
                return false;
            }
        }

        // One scheduler round (Watchdog every 15 s, and at once after "refresh now"). Returns why nothing was started (null: started).
        // The worker checks the server state again itself and gives up when the map is turned off or another world is selected.
        static string MinimapTick(DateTime now)
        {
            if (appUpdateStarted) return "busy";   // the panel update closes every worker
            lock (minimapLock)
            {
                var m = ReadManagementSettings();
                if (!(bool)m["MinimapEnabled"]) { minimapRunNow = false; return "off"; }
                bool host = IsHostRunning();
                if (host)
                {
                    var players = ArrayOf(ReadStatus(), "Players");
                    if (players != null && players.Length > 0) minimapPlayersSeen = true;
                }
                if (MinimapWorkerRunning()) return "running";
                var world = MinimapWorld();
                if (minimapStampAfterRun && world != null && world == minimapStampWorld)
                {
                    minimapDbStamp = MinimapDbStamp(world);
                    minimapStampAfterRun = false;
                }
                // Interval: the user's choice, stretched to 5 x the last run's duration on worlds that take long to draw.
                var interval = TimeSpan.FromMinutes((int)m["MinimapIntervalMinutes"]);
                if (!minimapRunNow && minimapLastStart.HasValue && now - minimapLastStart.Value < interval) return "not due";
                var lastMs = world != null ? MinimapLastRunMs(world) : 0;
                if (!minimapRunNow && minimapLastStart.HasValue && now - minimapLastStart.Value < TimeSpan.FromMilliseconds(5 * lastMs)) return "not due";
                if (IsMaintenanceRunning() || IsUpdateRunning()) return "busy";
                if (world == null || MinimapLiveDir(world) == null) return "no world";
                var stamp = MinimapDbStamp(world);
                if (!minimapRunNow && minimapLastStart.HasValue && !minimapPlayersSeen && world == minimapStampWorld && stamp == minimapDbStamp && !MinimapRecolourDue(world)) return "idle";
                if (IsHostRunning())
                {
                    var d = ReadStatus();
                    if (Str(d, "Status") != "running") return "server busy";            // starting, stopping, backing up
                    var running = Str(d, "World");
                    if (running != null && running != world) return "world switch";   // another world is selected but not started yet
                }
                else if (OrphanedServerCount() > 0) return "server unclear";
                minimapRunNow = false;
                minimapLastStart = now;
                minimapPlayersSeen = false;
                minimapStampWorld = world;
                minimapDbStamp = stamp;
                minimapStampAfterRun = host;
                return minimapStarter(world, false) ? null : "start failed";
            }
        }

        // Names, sizes and times of the world's database files (Java: region files; the activity gate compares them).
        static string MinimapDbStamp(string world)
        {
            var sb = new StringBuilder();
            var live = MinimapLiveDir(world);
            if (live == null) return null;
            try
            {
                foreach (var f in new DirectoryInfo(live).GetFiles().OrderBy(f => f.Name, StringComparer.OrdinalIgnoreCase))
                    sb.Append(f.Name).Append(':').Append(f.Length).Append(':').Append(f.LastWriteTimeUtc.Ticks).Append('|');
            }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
            return sb.ToString();
        }

        // Duration of the world's last map run (run.txt "ms"); 0 if unknown.
        static long MinimapLastRunMs(string world)
        {
            var text = ReadText(Path.Combine(MinimapWorldDir(world), "run.txt"));
            if (text == null) return 0;
            foreach (var line in text.Split('\n'))
            {
                long ms;
                if (line.StartsWith("ms=", StringComparison.Ordinal) && long.TryParse(line.Substring(3).Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out ms)) return Math.Min(ms, 24L * 3600 * 1000);
            }
            return 0;
        }

        // GET /api/minimap: settings, worker state, the last render (state.json, with "bounds" of the overworld and "dimensions": bounds
        // and tile count per dimension), the last attempt (run.txt) and from tiles.txt: "tiles", the tile list [[level, x, z, version],
        // ...] of the overworld; "dimensionTiles", the same for the Nether and the End ({ "1": [...], "2": [...] }, only those with
        // tiles); "dimensions", the dimensions that have tiles ([0, 1, 2] or fewer); "dimensionBounds", the region tiles (level 0) of
        // each dimension ({ "0": { minRx, maxRx, minRz, maxRz } or null, "1": ..., "2": ... }).
        static Dictionary<string, object> GetMinimap()
        {
            var m = ReadManagementSettings();
            var d = new Dictionary<string, object>();
            bool on = (bool)m["MinimapEnabled"];
            d["enabled"] = on;
            d["interval"] = m["MinimapIntervalMinutes"];
            d["tileBlocks"] = MinimapTileBlocks;
            d["levels"] = MinimapLevels;
            var world = MinimapWorld();
            d["world"] = world;
            d["key"] = MinimapFolderKey(world);   // part of the tile URLs (cache)
            d["running"] = on && MinimapWorkerRunning();
            var tiles = new List<int[]>();
            d["tiles"] = tiles;
            var dimensionTiles = new Dictionary<string, object>();
            d["dimensionTiles"] = dimensionTiles;
            var dimensions = new List<int>();
            d["dimensions"] = dimensions;
            var bounds = new Dictionary<string, object>();
            for (int i = 0; i < 3; i++) bounds[i.ToString(CultureInfo.InvariantCulture)] = null;
            d["dimensionBounds"] = bounds;
            d["state"] = null;
            d["run"] = null;
            if (!on || world == null) return d;
            var dir = MinimapWorldDir(world);
            d["state"] = ReadJson(Path.Combine(dir, "state.json")) as Dictionary<string, object>;
            var runText = ReadText(Path.Combine(dir, "run.txt"));
            if (runText != null)
            {
                var run = new Dictionary<string, object>();
                run["locked"] = false;   // BDS kept its files locked during a save hold: the map refreshes only while the server is stopped
                foreach (var line in runText.Split('\n'))
                {
                    int e = line.IndexOf('=');
                    if (e <= 0) continue;
                    var key = line.Substring(0, e).Trim();
                    if (key == "time" || key == "result" || key == "error" || key == "mode" || key == "ms" || key == "holdMs") run[key] = line.Substring(e + 1).TrimEnd('\r');
                    else if (key == "locked") run[key] = true;
                }
                d["run"] = run;
            }
            var lists = new[] { tiles, new List<int[]>(), new List<int[]>() };
            var box = new int[3][];
            foreach (var kv in MinimapVersions(dir))
            {
                var p = kv.Key.Split(' ');
                int dim = int.Parse(p[0], CultureInfo.InvariantCulture), level = int.Parse(p[1], CultureInfo.InvariantCulture);
                int x = int.Parse(p[2], CultureInfo.InvariantCulture), z = int.Parse(p[3], CultureInfo.InvariantCulture);
                lists[dim].Add(new[] { level, x, z, kv.Value });
                if (level != 0) continue;
                var b = box[dim];
                if (b == null) box[dim] = new[] { x, x, z, z };
                else { b[0] = Math.Min(b[0], x); b[1] = Math.Max(b[1], x); b[2] = Math.Min(b[2], z); b[3] = Math.Max(b[3], z); }
            }
            for (int i = 0; i < 3; i++)
            {
                if (lists[i].Count == 0) continue;
                dimensions.Add(i);
                if (i > 0) dimensionTiles[i.ToString(CultureInfo.InvariantCulture)] = lists[i];
                var b = box[i];
                if (b != null) bounds[i.ToString(CultureInfo.InvariantCulture)] = new Dictionary<string, object> { { "minRx", b[0] }, { "maxRx", b[1] }, { "minRz", b[2] }, { "maxRz", b[3] } };
            }
            return d;
        }

        // tiles.txt of a world ("<d> <level> <x> <z> <version>" per line), cached while its size and time stay the same.
        static string minimapVersionsStamp;
        static Dictionary<string, int> minimapVersions = new Dictionary<string, int>(StringComparer.Ordinal);

        static Dictionary<string, int> MinimapVersions(string dir)
        {
            var path = Path.Combine(dir, "tiles.txt");
            var f = new FileInfo(path);
            var stamp = f.Exists ? path + "|" + f.Length + "|" + f.LastWriteTimeUtc.Ticks : null;
            lock (minimapLock)
            {
                if (stamp != null && stamp == minimapVersionsStamp) return minimapVersions;
            }
            var d = new Dictionary<string, int>(StringComparer.Ordinal);
            var text = stamp != null ? ReadText(path) : null;
            if (text != null)
                foreach (var line in text.Split('\n'))
                {
                    var p = line.Trim().Split(' ');
                    int a, l, x, z, v;
                    if (p.Length == 5 && MinimapInt(p[0], 0, 2, out a) && MinimapInt(p[1], 0, MinimapLevels, out l) && MinimapInt(p[2], -MinimapMaxTile, MinimapMaxTile, out x)
                        && MinimapInt(p[3], -MinimapMaxTile, MinimapMaxTile, out z) && MinimapInt(p[4], 0, int.MaxValue, out v))
                        d[a + " " + l + " " + x + " " + z] = v;
                }
            lock (minimapLock)
            {
                minimapVersionsStamp = text != null ? stamp : null;
                minimapVersions = d;
            }
            return d;
        }

        static bool MinimapInt(string s, int min, int max, out int n)
        {
            return int.TryParse(s, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out n) && n >= min && n <= max;
        }

        // GET /api/minimap/tile?d=<dimension>&l=<level>&x=<x>&z=<z>[&v=<version>]: one PNG. The path is built only from the checked
        // numbers and the world key. With v equal to the tile's current version the browser may keep it (the URL changes with
        // every new version); everything else stays no-store.
        static Response MinimapTile(Request i)
        {
            int d, l, x, z, v = -1;
            var vs = i.Param("v");
            var ks = i.Param("k");
            if (ks != null && !Regex.IsMatch(ks, "^[0-9a-f]{12}\\z")) return TextResponse(400, T("Geçersiz istek", "Bad request"));
            if (!MinimapInt(i.Param("d"), 0, 2, out d) || !MinimapInt(i.Param("l"), 0, MinimapLevels, out l) || !MinimapInt(i.Param("x"), -MinimapMaxTile, MinimapMaxTile, out x)
                || !MinimapInt(i.Param("z"), -MinimapMaxTile, MinimapMaxTile, out z) || (vs != null && !MinimapInt(vs, 0, int.MaxValue, out v)))
                return TextResponse(400, T("Geçersiz istek", "Bad request"));
            if (!(bool)ReadManagementSettings()["MinimapEnabled"]) return NotFound();
            var world = MinimapWorld();
            if (world == null) return NotFound();
            var dir = MinimapWorldDir(world);
            var path = Path.Combine(Path.Combine(Path.Combine(Path.Combine(dir, "tiles"), d.ToString(CultureInfo.InvariantCulture)), l.ToString(CultureInfo.InvariantCulture)),
                x.ToString(CultureInfo.InvariantCulture) + "_" + z.ToString(CultureInfo.InvariantCulture) + ".png");
            byte[] data;
            try
            {
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (fs.Length > 16 << 20) return NotFound();
                    data = new byte[fs.Length];
                    int n = 0, r;
                    while (n < data.Length && (r = fs.Read(data, n, data.Length - n)) > 0) n += r;
                    if (n != data.Length) return NotFound();
                }
            }
            catch (IOException) { return NotFound(); }                // missing (FileNotFound/DirectoryNotFound) or being replaced
            catch (UnauthorizedAccessException) { return NotFound(); }
            var y = new Response();
            y.ContentType = "image/png";
            y.Data = data;
            // The version is read after the file: the worker writes the tiles first and tiles.txt last, so a matching version
            // never comes with an older picture.
            int current;
            if (v >= 0 && MinimapKeyMatches(ks, world) && MinimapVersions(dir).TryGetValue(d + " " + l + " " + x + " " + z, out current) && current == v) y.CacheControl = MinimapTileCache;
            return y;
        }

        // POST /api/minimap/refresh: refresh now (at most once a minute).
        static Response RefreshMinimap(DateTime now)
        {
            lock (minimapLock)
            {
                if (!(bool)ReadManagementSettings()["MinimapEnabled"]) return JsonResponse(Result(false, T("Dünya haritası kapalı.", "The world map is off.")));
                if (now - minimapLastRefresh < MinimapRefreshGap)
                    return JsonResponse(Result(false, T("Harita az önce yenilendi; bir dakika sonra yeniden deneyin.", "The map was refreshed a moment ago; try again in a minute.")), 429);
                minimapLastRefresh = now;
                minimapRunNow = true;
            }
            var why = MinimapTick(now);
            return JsonResponse(Result(true, why == null ? T("Harita yenileniyor.", "Refreshing the map.")
                : T("Harita ilk uygun anda yenilenecek.", "The map will be refreshed as soon as possible.")));
        }

        // ---------------------------------------------------------------- 3D world view
        // The 3D view reads the world map's snapshot (so it needs the map to be on) and, if the user chose their own copy of the
        // vanilla resource pack (World3DPackPath, server computer only), draws with its textures. The texture atlas is built by
        // a separate process (ServerPanel.exe --world3d-atlas, World3D.cs) into app\world3d\atlas\<pack key>\ when the setting
        // is saved (or the first time the view's status is asked for and no atlas of the pack exists). Nothing of the pack is
        // ever shipped with the panel; the atlas is served only to this computer and signed-in phones (private cache).
        static readonly string World3DAtlasMutexName = MinecraftServerPanel.MutexNames.Of(@"Local\MinecraftServerPanel.World3DAtlas");
        static readonly object world3dLock = new object();
        static Process world3dAtlasProcess;
        static string world3dAtlasTried;                 // pack path the lazy start already tried in this panel run
        // Starts the atlas builder for a pack; tests replace it. Returns false if the process could not be started.
        static Func<string, bool> world3dAtlasStarter = StartWorld3DAtlas;

        static bool StartWorld3DAtlas(string pack)
        {
            var psi = new ProcessStartInfo(PanelExe, "--world3d-atlas --pack \"" + pack + "\" --out \"" + World3DDir + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = AppDir;
            try
            {
                var p = Process.Start(psi);
                lock (world3dLock)
                {
                    if (world3dAtlasProcess != null) world3dAtlasProcess.Dispose();
                    world3dAtlasProcess = p;
                }
                return p != null;
            }
            catch (Exception e)
            {
                LogError(T("3B görünümün doku atlası hazırlanamadı: " + e.Message, "The 3D view's texture atlas could not be prepared: " + e.Message));
                return false;
            }
        }

        static bool World3DAtlasBuilding()
        {
            lock (world3dLock)
            {
                if (world3dAtlasProcess != null)
                {
                    bool exited;
                    try { exited = world3dAtlasProcess.HasExited; } catch (InvalidOperationException) { exited = true; }
                    if (!exited) return true;
                    world3dAtlasProcess.Dispose();
                    world3dAtlasProcess = null;
                }
            }
            return MutexExists(World3DAtlasMutexName);
        }

        // Pack path (World3DPackPath; "" = none): an absolute path on a drive letter, at most 260 characters, no network path, no
        // "." / ".." / empty parts, no characters Windows does not allow. Whether it exists is checked when saving.
        internal static bool IsValidPackPath(string s)
        {
            if (s == null || s.Length < 3 || s.Length > 260) return false;
            char d = s[0];
            if (!((d >= 'A' && d <= 'Z') || (d >= 'a' && d <= 'z')) || s[1] != ':' || s[2] != '\\' || s.Contains("\\\\")) return false;
            var rest = s.Substring(3).TrimEnd('\\');
            if (rest.Length > 0)
                foreach (var part in rest.Split('\\'))
                {
                    if (part.Length == 0 || part == "." || part == ".." || part.EndsWith(" ")) return false;
                    if (part.IndexOfAny("<>:\"/|?*".ToCharArray()) >= 0 || part.Any(ch => ch < 32)) return false;
                }
            return true;
        }

        // The last atlas run (app\world3d\atlas-run.txt) as key=value pairs; empty if none.
        static Dictionary<string, string> World3DAtlasRun()
        {
            var d = new Dictionary<string, string>(StringComparer.Ordinal);
            var text = ReadText(Path.Combine(World3DDir, "atlas-run.txt"));
            if (text == null) return d;
            foreach (var line in text.Split('\n'))
            {
                int e = line.IndexOf('=');
                if (e > 0) d[line.Substring(0, e).Trim()] = line.Substring(e + 1).TrimEnd('\r');
            }
            return d;
        }

        // Key of the usable atlas of the chosen pack (the last run built it from this path and its files are there); null if none.
        static string World3DAtlasKey(string pack, Dictionary<string, string> run)
        {
            string key, path, result;
            if (string.IsNullOrEmpty(pack) || !run.TryGetValue("result", out result) || result != "ok" || !run.TryGetValue("pack", out path)
                || !string.Equals(path, pack, StringComparison.OrdinalIgnoreCase) || !run.TryGetValue("key", out key) || !Regex.IsMatch(key, "^[0-9a-f]{12}\\z")) return null;
            var dir = Path.Combine(Path.Combine(World3DDir, "atlas"), key);
            return File.Exists(Path.Combine(dir, "atlas.png")) && File.Exists(Path.Combine(dir, "atlas.json")) ? key : null;
        }

        // GET /api/world3d: whether the view can be opened (the map is on), the world, the pack and its atlas (or why there is none).
        static Dictionary<string, object> GetWorld3D(bool local)
        {
            var m = ReadManagementSettings();
            var pack = (string)m["World3DPackPath"];
            var d = new Dictionary<string, object>();
            d["enabled"] = (bool)m["MinimapEnabled"];
            d["world"] = MinimapWorld();
            d["packSet"] = pack.Length > 0;
            if (local) d["packPath"] = pack;
            var run = World3DAtlasRun();
            var key = World3DAtlasKey(pack, run);
            bool building = World3DAtlasBuilding();
            if (pack.Length > 0 && key == null && !building)
            {
                lock (world3dLock)
                {
                    // No atlas of this pack yet (e.g. app\world3d was deleted): built once per panel run without being asked.
                    bool sameRun = run.ContainsKey("pack") && string.Equals(run["pack"], pack, StringComparison.OrdinalIgnoreCase) && run.ContainsKey("result") && run["result"] == "error";
                    if (!sameRun && world3dAtlasTried != pack)
                    {
                        world3dAtlasTried = pack;
                        building = world3dAtlasStarter(pack);
                    }
                }
            }
            d["building"] = building;
            Dictionary<string, object> atlas = null;
            if (key != null)
            {
                atlas = new Dictionary<string, object>();
                atlas["key"] = key;
                string s;
                atlas["name"] = run.TryGetValue("name", out s) ? s : "";
                atlas["version"] = run.TryGetValue("version", out s) ? s : "";
                int n;
                atlas["count"] = run.TryGetValue("count", out s) && int.TryParse(s, NumberStyles.None, CultureInfo.InvariantCulture, out n) ? n : 0;
                atlas["unresolved"] = run.TryGetValue("unresolved", out s) && int.TryParse(s, NumberStyles.None, CultureInfo.InvariantCulture, out n) ? n : 0;
            }
            d["atlas"] = atlas;
            string error = null, runPack;
            if (pack.Length > 0 && key == null && !building && run.TryGetValue("pack", out runPack) && string.Equals(runPack, pack, StringComparison.OrdinalIgnoreCase)
                && run.ContainsKey("result") && run["result"] == "error")
                run.TryGetValue("error", out error);
            d["error"] = error;
            // State of the map's snapshot that the areas are read from (0: none yet); part of the area URLs (cache).
            var world = (string)d["world"];
            d["key"] = MinimapFolderKey(world);   // the map folder: part of the area URLs (cache)
            d["generation"] = world != null ? (long)MinecraftServerPanel.World3D.AreaService.Generation(MinecraftServerPanel.Minimap.SnapshotManager.SnapshotDir(MinimapWorldDir(world))) : 0L;
            return d;
        }

        // GET /api/world3d/atlas?a=<key>: the atlas picture of the current pack (12 hex digits); cached privately (the key changes
        // with the pack). Phones need a session (Route); there is no other way to get it.
        static Response World3DAtlas(Request i)
        {
            var a = i.Param("a");
            if (a == null || !Regex.IsMatch(a, "^[0-9a-f]{12}\\z")) return TextResponse(400, T("Geçersiz istek", "Bad request"));
            var key = World3DAtlasKey((string)ReadManagementSettings()["World3DPackPath"], World3DAtlasRun());
            if (key == null || key != a) return NotFound();
            byte[] data;
            try { data = File.ReadAllBytes(Path.Combine(Path.Combine(Path.Combine(World3DDir, "atlas"), key), "atlas.png")); }
            catch (IOException) { return NotFound(); }
            catch (UnauthorizedAccessException) { return NotFound(); }
            var y = new Response();
            y.ContentType = "image/png";
            y.Data = data;
            y.CacheControl = MinimapTileCache;
            return y;
        }

        // Areas of the 3D view (World3D.cs AreaService): one build at a time, a short queue, the snapshot mutex while reading, an
        // LRU of the gzipped bodies; released by the watchdog after 2 minutes without a request. Tests change its fields.
        static readonly MinecraftServerPanel.World3D.AreaService world3dArea = new MinecraftServerPanel.World3D.AreaService();

        // GET /api/world3d/area?d=0&sx=<section x>&sz=<section z>[&y1=<top>][&depth=<blocks>][&g=<generation>][&a=<atlas key>]: one
        // section (4 x 4 chunks) in the MSW3 format, gzipped when the browser accepts it. Only the map's existing snapshot is read
        // (never a new save hold). Private immutable cache only when g and a name the current snapshot and atlas (the URL then
        // changes with them); everything else no-store. Phones need a session (Route).
        static Response World3DArea(Request i)
        {
            int d, sx, sz, y1 = MinecraftServerPanel.World3D.AreaFormat.MaxY, depth = 64;
            long g = -1;
            string ys = i.Param("y1"), ds = i.Param("depth"), gs = i.Param("g"), a = i.Param("a"), ks = i.Param("k");
            int max = MinecraftServerPanel.World3D.AreaFormat.MaxSection;
            if (!MinimapInt(i.Param("d"), 0, 2, out d) || !MinimapInt(i.Param("sx"), -max, max, out sx) || !MinimapInt(i.Param("sz"), -max, max, out sz)
                || (ys != null && !MinimapInt(ys, MinecraftServerPanel.World3D.AreaFormat.MinY, MinecraftServerPanel.World3D.AreaFormat.MaxY, out y1))
                || (ds != null && (!MinimapInt(ds, 16, 384, out depth) || !MinecraftServerPanel.World3D.AreaFormat.ValidDepth(depth)))
                || (gs != null && !long.TryParse(gs, NumberStyles.None, CultureInfo.InvariantCulture, out g)) || g > uint.MaxValue
                || (a != null && a.Length > 0 && !Regex.IsMatch(a, "^[0-9a-f]{12}\\z")) || (ks != null && !Regex.IsMatch(ks, "^[0-9a-f]{12}\\z")))
                return TextResponse(400, T("Geçersiz istek", "Bad request"));
            var m = ReadManagementSettings();
            if (d != 0 || !(bool)m["MinimapEnabled"]) return NotFound();   // v1: the overworld only
            var world = MinimapWorld();
            if (world == null) return NotFound();
            var snap = MinecraftServerPanel.Minimap.SnapshotManager.SnapshotDir(MinimapWorldDir(world));
            var key = World3DAtlasKey((string)m["World3DPackPath"], World3DAtlasRun());
            var r = world3dArea.Get(snap, key, k => MinecraftServerPanel.World3D.AtlasInfo.Load(Path.Combine(Path.Combine(World3DDir, "atlas"), k)), sx, sz, y1, depth, DateTime.UtcNow);
            if (r.Code == 404) return NotFound();
            if (r.Code == 429)
            {
                var busy = TextResponse(429, T("Çok fazla istek; biraz sonra yeniden deneyin.", "Too many requests; try again shortly."));
                busy.ExtraHeaders.Add("Retry-After: 2");
                return busy;
            }
            if (r.Code == 503)
            {
                var wait = TextResponse(503, T("Harita verisi şu an güncelleniyor; birkaç saniye sonra yeniden deneyin.", "The map data is being updated; try again in a few seconds."));
                wait.ExtraHeaders.Add("Retry-After: 5");
                return wait;
            }
            if (r.Code != 200)
            {
                LogError(T("3B görünüm alanı okunamadı: ", "The 3D view area could not be read: ") + r.Error);
                return TextResponse(500, T("Alan okunamadı.", "The area could not be read."));
            }
            var y = new Response();
            y.ContentType = "application/octet-stream";
            string accept;
            if (i.Headers.TryGetValue("Accept-Encoding", out accept) && Regex.IsMatch(accept, "(^|[ ,])gzip\\b", RegexOptions.IgnoreCase) && !Regex.IsMatch(accept, "gzip\\s*;\\s*q=0(\\.0*)?\\s*($|,)", RegexOptions.IgnoreCase))
            {
                y.Data = r.Gzip;
                y.ExtraHeaders.Add("Content-Encoding: gzip");
            }
            else y.Data = MinecraftServerPanel.World3D.AreaFormat.Gunzip(r.Gzip);
            y.ExtraHeaders.Add("Vary: Accept-Encoding");
            if (g == r.Generation && (a ?? "") == (key ?? "") && MinimapKeyMatches(ks, world)) y.CacheControl = MinimapTileCache;
            return y;
        }

        // ---------------------------------------------------------------- HTTP

        static void HandleClient(object o)
        {
            var c = (TcpClient)o;
            try
            {
                using (c)
                {
                    c.ReceiveTimeout = 15000;
                    c.SendTimeout = 15000;
                    var ns = c.GetStream();
                    var request = ReadRequest(ns);
                    if (request == null) return;
                    ReadRemoteInfo(c, request);
                    Interlocked.Exchange(ref lastRequestTicks, DateTime.UtcNow.Ticks);
                    RefreshLanguage();
                    Response y;
                    try { y = Route(request); }
                    catch (UnreadableFileException e) { LogError(e.Message); y = JsonResponse(Result(false, e.Message), 500); }
                    catch (Exception e) { LogError(e); y = JsonResponse(Result(false, UnexpectedError(e)), 500); }
                    // While the session is used, the cookie's lifetime is extended too (together with the session's last-used time, at most once an hour).
                    if (request.RenewedToken != null) y.ExtraHeaders.Add(Access.CookieHeader(request.RenewedToken));
                    WriteResponse(ns, y);
                    if (request.UploadLength > 0 && !request.UploadRead) DrainRefusedUpload(c, ns);
                }
            }
            catch { }
        }

        // An upload that was refused before its body was read: the answer has been sent; the sending side is closed and a little of the
        // body is read and dropped (at most 4 MB / 2 seconds), so the browser can read the answer instead of seeing a reset connection.
        static void DrainRefusedUpload(TcpClient c, NetworkStream ns)
        {
            try
            {
                c.Client.Shutdown(SocketShutdown.Send);
                ns.ReadTimeout = 2000;
                var b = new byte[65536];
                long total = 0;
                var duration = Stopwatch.StartNew();
                int n;
                while (total < 4L * 1048576 && duration.ElapsedMilliseconds < 2000 && (n = ns.Read(b, 0, b.Length)) > 0) total += n;
            }
            catch { }
        }

        // The request's address and whether the request is "local" (no PIN needed). A local request comes from a program running in
        // the same Windows session as the panel on this computer: the TCP remote end must be a loopback address (127.x.x.x) and the process that
        // opened the connection must meet IsLocalProgram's conditions. For example, the playit agent forwards tunnel traffic from the internet
        // from 127.0.0.1; other users' sessions and proxies running as services also connect from that address.
        // These, and every connection whose process cannot be found, count as remote (session and PIN required). Also remote if the address cannot be read.
        static void ReadRemoteInfo(TcpClient c, Request i)
        {
            try
            {
                var endpoint = c.Client.RemoteEndPoint as IPEndPoint;
                if (endpoint == null) return;
                var address = endpoint.Address;
                if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
                i.RemoteIp = address.ToString();
                i.IsLocal = IPAddress.IsLoopback(address) && IsLocalProgram(new IPEndPoint(address, endpoint.Port), c.Client.LocalEndPoint as IPEndPoint);
            }
            catch { }
        }

        [DllImport("iphlpapi.dll", SetLastError = true)]
        static extern uint GetExtendedTcpTable(IntPtr table, ref int size, bool sort, int addressFamily, int tableType, uint reserved);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr OpenProcess(uint access, bool inherit, int pid);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "QueryFullProcessImageNameW")]
        static extern bool QueryFullProcessImageName(IntPtr process, uint flags, StringBuilder path, ref int length);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr obj);

        static readonly int panelSessionId = GetPanelSessionId();

        static int GetPanelSessionId()
        {
            try { using (var p = Process.GetCurrentProcess()) return p.SessionId; }
            catch { return -1; }
        }

        // The process that opened a connection the panel accepted (IPv4 only; the panel does not listen on IPv6); 0 if not found. The
        // connection's remote end appears as the local end in that process's connection table, and the panel's end (local) as the remote end.
        static int GetConnectionProcessId(IPEndPoint remote, IPEndPoint local)
        {
            if (remote == null || local == null || remote.AddressFamily != AddressFamily.InterNetwork || local.AddressFamily != AddressFamily.InterNetwork) return 0;
            int size = 0;
            GetExtendedTcpTable(IntPtr.Zero, ref size, false, 2, 4, 0);   // AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS
            for (int attempt = 0; attempt < 4 && size > 0; attempt++)
            {
                int allocated = size + 4096;   // the table may grow between the two calls
                IntPtr table = Marshal.AllocHGlobal(allocated);
                try
                {
                    size = allocated;
                    uint result = GetExtendedTcpTable(table, ref size, false, 2, 4, 0);
                    if (result == 122) continue;   // ERROR_INSUFFICIENT_BUFFER: size holds the required size
                    if (result != 0) return 0;
                    int count = Marshal.ReadInt32(table);
                    if (count < 0 || 4L + 24L * count > allocated) return 0;
                    for (int i = 0; i < count; i++)
                    {
                        // MIB_TCPROW_OWNER_PID: state, local address, local port, remote address, remote port, process (24 bytes; ports in network
                        // byte order, in the low 16 bits).
                        var line = new IntPtr(table.ToInt64() + 4 + 24L * i);
                        if (NetworkToHostPort(Marshal.ReadInt32(line, 8)) != remote.Port || NetworkToHostPort(Marshal.ReadInt32(line, 16)) != local.Port) continue;
                        if (!new IPAddress((uint)Marshal.ReadInt32(line, 4)).Equals(remote.Address)) continue;
                        if (!new IPAddress((uint)Marshal.ReadInt32(line, 12)).Equals(local.Address)) continue;
                        return Marshal.ReadInt32(line, 20);
                    }
                    return 0;
                }
                finally { Marshal.FreeHGlobal(table); }
            }
            return 0;
        }

        static int NetworkToHostPort(int value)
        {
            return ((value & 0xFF) << 8) | ((value >> 8) & 0xFF);
        }

        // Full path (null without OpenProcess rights or if the process has exited).
        static string GetProcessPath(int pid)
        {
            IntPtr h = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
            if (h == IntPtr.Zero) return null;
            try
            {
                var sb = new StringBuilder(1024);
                int n = sb.Capacity;
                return QueryFullProcessImageName(h, 0, sb, ref n) && n > 0 ? sb.ToString(0, n) : null;
            }
            finally { CloseHandle(h); }
        }

        // Can the process that opened the connection be found, does it run in the same Windows session as the panel, is it not the playit agent and
        // not running from the playit folders (PlayitDir, the internet data folder)? No if the information cannot be read.
        static bool IsLocalProgram(IPEndPoint remote, IPEndPoint local)
        {
            try
            {
                int pid = GetConnectionProcessId(remote, local);
                if (pid <= 4 || panelSessionId < 0) return false;   // 0: not found, 4: System
                using (var p = Process.GetProcessById(pid))
                {
                    if (p.SessionId != panelSessionId) return false;
                    if (p.ProcessName.StartsWith("playit", StringComparison.OrdinalIgnoreCase)) return false;
                }
                var path = GetProcessPath(pid);
                return path != null && !IsUnder(path, PlayitDir) && !IsUnder(path, internetDataDir);
            }
            catch { return false; }
        }

        const int HeaderLimit = 32 * 1024;                                // request line and headers
        const int BodyLimit = 64 * 1024;                                 // body: every POST is a small JSON object
        static readonly TimeSpan RequestTimeout = TimeSpan.FromSeconds(10);   // the whole request must arrive within this time

        // Reads with a time limit: each read waits for the request's remaining time; when it runs out, IOException (the connection is closed).
        static int ReadWithTimeout(NetworkStream ns, byte[] b, Stopwatch duration)
        {
            var remaining = RequestTimeout - duration.Elapsed;
            if (remaining <= TimeSpan.Zero) throw new IOException(T("İstek süresi doldu.", "The request timed out."));
            ns.ReadTimeout = Math.Max(1, (int)Math.Ceiling(remaining.TotalMilliseconds));
            return ns.Read(b, 0, b.Length);
        }

        static Request ReadRequest(NetworkStream ns)
        {
            var duration = Stopwatch.StartNew();
            var buffer = new MemoryStream();
            var b = new byte[8192];
            int startEnd = -1;
            while (startEnd < 0)
            {
                int n = ReadWithTimeout(ns, b, duration);
                if (n <= 0) return null;
                int previous = (int)buffer.Length;
                buffer.Write(b, 0, n);
                // Only newly received bytes are scanned, plus the last 3 bytes of the previous read (\r\n\r\n may be split across two reads).
                startEnd = FindHeaderEnd(buffer.GetBuffer(), Math.Max(0, previous - 3), (int)buffer.Length);
                if (startEnd < 0 && buffer.Length > HeaderLimit) return null;
            }
            var all = buffer.ToArray();
            var lines = Encoding.ASCII.GetString(all, 0, startEnd).Split(new[] { "\r\n" }, StringSplitOptions.None);
            var first = lines[0].Split(' ');
            if (first.Length < 2) return null;
            var req = new Request();
            req.Method = first[0].ToUpperInvariant();
            int q = first[1].IndexOf('?');
            req.Path = q >= 0 ? first[1].Substring(0, q) : first[1];
            req.Query = q >= 0 ? first[1].Substring(q + 1) : "";
            for (int i = 1; i < lines.Length; i++)
            {
                int c = lines[i].IndexOf(':');
                if (c > 0) req.Headers[lines[i].Substring(0, c).Trim()] = lines[i].Substring(c + 1).Trim();
            }
            int length = 0;
            string cl;
            int bodyStart = startEnd + 4;
            if (req.Method == "POST" && IsUploadPath(req.Path))
            {
                // File upload: only what arrived with the headers is kept; the rest is read by ReceiveUpload after Route's checks.
                long uploadLength;
                if (!req.Headers.TryGetValue("Content-Length", out cl) || !long.TryParse(cl, out uploadLength) || uploadLength < 0) return null;
                req.UploadLength = uploadLength;
                req.Body = new byte[(int)Math.Min(all.Length - bodyStart, uploadLength)];
                Buffer.BlockCopy(all, bodyStart, req.Body, 0, req.Body.Length);
                req.Stream = ns;
                return req;
            }
            if (req.Headers.TryGetValue("Content-Length", out cl)) int.TryParse(cl, out length);
            if (length < 0 || length > BodyLimit) return null;
            var body = new MemoryStream();
            body.Write(all, bodyStart, all.Length - bodyStart);
            while (body.Length < length)
            {
                int n = ReadWithTimeout(ns, b, duration);
                if (n <= 0) break;
                body.Write(b, 0, n);
            }
            req.Body = body.ToArray();
            return req;
        }

        // Looks for the end of the headers (\r\n\r\n) in b[startPos..length); returns where it starts, or -1.
        static int FindHeaderEnd(byte[] b, int startPos, int length)
        {
            for (int i = startPos; i + 3 < length; i++)
                if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
            return -1;
        }

        static string StatusText(int code)
        {
            switch (code)
            {
                case 200: return "OK";
                case 400: return "Bad Request";
                case 401: return "Unauthorized";
                case 403: return "Forbidden";
                case 404: return "Not Found";
                case 405: return "Method Not Allowed";
                case 429: return "Too Many Requests";
                case 500: return "Internal Server Error";
                case 503: return "Service Unavailable";
                default: return "Error";
            }
        }

        static void WriteResponse(NetworkStream ns, Response y)
        {
            if (y.FilePath == null) { WriteResponse(ns, y, null); return; }
            // A file body (world export): streamed from disk, then deleted (also if the download is interrupted).
            try
            {
                using (var fs = new FileStream(y.FilePath, FileMode.Open, FileAccess.Read, FileShare.Read))
                    WriteResponse(ns, y, fs);
            }
            finally { DeleteQuietly(y.FilePath, false); }
        }

        static void WriteResponse(NetworkStream ns, Response y, FileStream file)
        {
            var sb = new StringBuilder();
            sb.Append("HTTP/1.1 ").Append(y.Code).Append(' ').Append(StatusText(y.Code)).Append("\r\n");
            sb.Append("Content-Type: ").Append(y.ContentType).Append("\r\n");
            sb.Append("Content-Length: ").Append(file != null ? file.Length : y.Data.Length).Append("\r\n");
            sb.Append("Cache-Control: ").Append(y.CacheControl ?? "no-store").Append("\r\n");
            sb.Append("X-Content-Type-Options: nosniff\r\n");
            sb.Append("X-Frame-Options: DENY\r\n");
            sb.Append("Referrer-Policy: no-referrer\r\n");
            if (y.ContentType.StartsWith("text/html") || y.ContentType.StartsWith("application/javascript"))   // scripts: a worker gets its own policy from its response
                sb.Append("Content-Security-Policy: default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'\r\n");
            foreach (var b in y.ExtraHeaders)
                if (b.IndexOfAny(new[] { '\r', '\n' }) < 0) sb.Append(b).Append("\r\n");   // a header containing a line break is not written
            sb.Append("Connection: close\r\n\r\n");
            var headerBytes = Encoding.ASCII.GetBytes(sb.ToString());
            ns.Write(headerBytes, 0, headerBytes.Length);
            if (file != null) file.CopyTo(ns, 81920);
            else ns.Write(y.Data, 0, y.Data.Length);
            ns.Flush();
        }

        // Only requests to the panel's own addresses are accepted: 127.0.0.1:19150, localhost:19150 and, while phone access
        // is on, this computer's local network addresses (requests under another name, e.g. DNS rebinding, are rejected).
        static bool IsHostValid(Request i)
        {
            string h;
            if (!i.Headers.TryGetValue("Host", out h)) return false;
            if (Access.IsHostAllowed(h, Port, false, null)) return true;
            return phoneAccess && Access.IsHostAllowed(h, Port, true, LocalIPs());
        }

        // On POST the X-Panel: 1 header is required; an Origin, if present, must be the request's own address
        // (prevents other sites from sending requests to the panel through the browser).
        static bool IsPostValid(Request i)
        {
            string x;
            if (!i.Headers.TryGetValue("X-Panel", out x) || x != "1") return false;
            string o, h;
            if (!i.Headers.TryGetValue("Origin", out o)) return true;
            return i.Headers.TryGetValue("Host", out h) && Access.IsOriginAllowed(o, h);
        }

        // What a phone (remote device) may request without a session: the files needed to show the sign-in page and the sign-in endpoints.
        static readonly string[] RemoteAllowedPaths = {
            "/", "/panel.css", "/panel.js", "/theme.js", "/world3d.js", "/favicon.svg", "/favicon.ico", "/manifest.webmanifest",
            "/icon-180.png", "/icon-192.png", "/icon-512.png", "/api/session"
        };

        // Operations that can only be done from the server computer (including their sub-paths).
        static readonly string[] LocalOnlyPaths = {
            "/api/phone", "/api/open-folder", "/api/update", "/api/edition", "/api/java",
            "/api/internet/install", "/api/internet/link", "/api/internet/cancel", "/api/internet/reset",
            "/api/backup-folders", "/api/backup/now", "/api/cloud/upload-now", "/api/cloud/signin", "/api/cloud/signout", "/oauth", "/api/stats/reset", "/api/diagnostics/fix", "/api/backup/import", "/api/app-update"
        };

        static bool IsRemoteAllowed(Request i)
        {
            if (i.Method == "GET") return RemoteAllowedPaths.Contains(i.Path);
            return i.Method == "POST" && i.Path == "/api/login";
        }

        static bool IsLocalOnly(string path)
        {
            return LocalOnlyPaths.Any(y => path == y || path.StartsWith(y + "/", StringComparison.Ordinal));
        }

        static Response LoginRequired()
        {
            var d = new Dictionary<string, object>();
            d["done"] = false;
            d["loginRequired"] = true;
            d["message"] = T("Giriş gerekli.", "Sign-in required.");
            return JsonResponse(d, 401);
        }

        static Response Forbidden() { return TextResponse(403, T("Yasak", "Forbidden")); }
        static Response NotFound() { return TextResponse(404, T("Bulunamadı", "Not found")); }

        static Response Route(Request i)
        {
            if (!IsHostValid(i)) return Forbidden();
            // Remote devices (phones) need a valid session except for the sign-in page; some operations are local-only.
            if (!i.IsLocal)
            {
                if (!IsRemoteAllowed(i) && !IsSessionValid(i)) return LoginRequired();
                if (IsLocalOnly(i.Path))
                    return JsonResponse(Result(false, T("Bu işlem yalnızca sunucu bilgisayarından yapılabilir.", "This can only be done on the server computer.")), 403);
            }
            if (IsJava && IsBedrockOnly(i.Method, i.Path)) return JsonResponse(Result(false, NotForJava));
            if (i.Method == "GET")
            {
                switch (i.Path)
                {
                    case "/": return FileResponse("index.html", "text/html; charset=utf-8");
                    case "/panel.css": return FileResponse("panel.css", "text/css; charset=utf-8");
                    case "/panel.js": return FileResponse("panel.js", "application/javascript; charset=utf-8");
                    case "/theme.js": return FileResponse("theme.js", "application/javascript; charset=utf-8");
                    case "/world3d.js": return FileResponse("world3d.js", "application/javascript; charset=utf-8");
                    case "/world3d-mesh.js": return FileResponse("world3d-mesh.js", "application/javascript; charset=utf-8");
                    case "/world3d-worker.js": return FileResponse("world3d-worker.js", "application/javascript; charset=utf-8");
                    case "/favicon.svg": return FileResponse("favicon.svg", "image/svg+xml");
                    case "/favicon.ico": return FileResponse("favicon.svg", "image/svg+xml");
                    case "/manifest.webmanifest": return FileResponse("manifest.webmanifest", "application/manifest+json; charset=utf-8");
                    case "/icon-180.png": return FileResponse("icon-180.png", "image/png");
                    case "/icon-192.png": return FileResponse("icon-192.png", "image/png");
                    case "/icon-512.png": return FileResponse("icon-512.png", "image/png");
                    case "/api/session": return JsonResponse(GetSessionInfo(i));
                    case "/api/phone": return JsonResponse(GetPhoneInfo());
                    case "/api/ping": return JsonResponse(Result(true, "panel " + PanelVersion));
                    case "/api/status": return JsonResponse(GetStatus());
                    // Phones may read the connection check too; only the computer can ask for a fresh run (refresh=1).
                    case "/api/diagnostics": return JsonResponse(GetDiagnostics(i.IsLocal && i.Param("refresh") == "1", i.IsLocal));
                    case "/api/players": return JsonResponse(GetPlayerHistory());
                    case "/api/positions": return JsonResponse(GetLivePositions());
                    case "/api/stats": return JsonResponse(GetStats(i.Param("world"), i.Param("days")));
                    case "/api/stats/heat": return JsonResponse(GetStatsHeat(i.Param("world"), i.Param("player"), i.Param("dim")));
                    case "/api/log": return JsonResponse(ReadLogChunk(i.Param("file"), i.Param("position")));
                    case "/api/worlds": return JsonResponse(GetWorlds());
                    case "/api/version": return JsonResponse(GetVersionStatus(i.Param("refresh") == "1"));
                    case "/api/backups": return JsonResponse(GetBackups());
                    case "/api/backup-folders/detect": return JsonResponse(DetectBackupFolders());
                    case "/api/settings": return JsonResponse(GetProperties());
                    case "/api/management": return JsonResponse(GetManagementInfo());
                    case "/api/allowlist": return JsonResponse(GetAllowlist());
                    case "/api/internet": return JsonResponse(GetInternetStatus(i.IsLocal));
                    case "/api/world/export/download": return DownloadExport(i.Param("token"));
                    case "/api/packs": return JsonResponse(GetPacks(i.Param("world")));
                    case "/api/minimap": return JsonResponse(GetMinimap());
                    case "/api/minimap/tile": return MinimapTile(i);
                    case "/api/world3d": return JsonResponse(GetWorld3D(i.IsLocal));
                    case "/api/world3d/atlas": return World3DAtlas(i);
                    case "/api/world3d/area": return World3DArea(i);
                    case "/api/cloud": return JsonResponse(GetCloudInfo(i.IsLocal));
                    case "/oauth/callback": return OAuthCallback(i);
                }
                return NotFound();
            }
            if (i.Method == "POST")
            {
                if (!IsPostValid(i)) return Forbidden();
                var g = i.UploadLength >= 0 ? new Dictionary<string, object>() : i.Json();   // an upload's body is the file, not JSON
                switch (i.Path)
                {
                    case "/api/start": return JsonResponse(StartServer());
                    case "/api/stop": return JsonResponse(StopServer());
                    case "/api/command": return JsonResponse(RunCommand(Str(g, "command")));
                    case "/api/message": return JsonResponse(SendChatMessage(Str(g, "text")));
                    case "/api/kick": return JsonResponse(KickPlayer(Str(g, "name")));
                    case "/api/positions": return JsonResponse(RequestPositions());
                    case "/api/world/select": return JsonResponse(SelectWorld(Str(g, "folder")));
                    case "/api/world/new": return JsonResponse(CreateWorld(g));
                    case "/api/world/export": return JsonResponse(PrepareWorldExport(Str(g, "folder")));
                    case "/api/world/import": return JsonResponse(ImportWorld(i));
                    case "/api/packs/upload": return JsonResponse(UploadPacks(i));
                    case "/api/packs/enable": return JsonResponse(EnablePack(g));
                    case "/api/packs/remove": return JsonResponse(RemovePack(g));
                    case "/api/update": return JsonResponse(StartUpdate(g));
                    case "/api/app-update/install": return JsonResponse(StartAppUpdate(g));
                    case "/api/edition": return JsonResponse(SwitchEdition(g));
                    case "/api/java/setup": return JsonResponse(SetupJava(g));
                    case "/api/java/firewall": return JsonResponse(SetupJavaFirewall());
                    case "/api/diagnostics/fix": return JsonResponse(FixConnection(g));
                    case "/api/java/geyser": return JsonResponse(SetGeyser(g));
                    case "/api/open-folder": return JsonResponse(OpenFolder(Str(g, "which")));
                    case "/api/settings": return JsonResponse(SaveProperties(g));
                    case "/api/gamerules": return JsonResponse(GetGameRules());
                    case "/api/management": return JsonResponse(SaveManagement(g, i.IsLocal));
                    case "/api/allowlist/add": return JsonResponse(AddToAllowlist(Str(g, "name")));
                    case "/api/allowlist/remove": return JsonResponse(RemoveFromAllowlist(Str(g, "name")));
                    case "/api/allowlist/enable": return JsonResponse(EnableAllowlist(g));
                    case "/api/operator": return JsonResponse(SetOperator(g));
                    case "/api/stats/reset": return JsonResponse(ResetStats());
                    case "/api/backup/restore": return JsonResponse(Restore(Str(g, "name"), Str(g, "world")));
                    case "/api/backup/import": return JsonResponse(ImportBackup(i));
                    case "/api/backup/now": return JsonResponse(BackupNow());
                    case "/api/login": return Login(i, g);
                    case "/api/phone": return JsonResponse(SetPhone(g));
                    case "/api/phone/close-sessions": return JsonResponse(CloseAllPhoneSessions());
                    case "/api/internet": return JsonResponse(SetInternet(g));
                    case "/api/internet/install": return JsonResponse(InstallAgent());
                    case "/api/internet/link": return JsonResponse(LinkAccount());
                    case "/api/internet/cancel": return JsonResponse(CancelInternetOperation());
                    case "/api/internet/reset": return JsonResponse(ResetInternet());
                    case "/api/internet/retry": return JsonResponse(RetryInternet());
                    case "/api/minimap/refresh": return RefreshMinimap(DateTime.UtcNow);
                    case "/api/cloud/upload-now": return JsonResponse(CloudUploadNow());
                    case "/api/cloud/signin": return JsonResponse(CloudSignIn(g));
                    case "/api/cloud/signin/cancel": return JsonResponse(CloudSignInCancel(g));
                    case "/api/cloud/signout": return JsonResponse(CloudSignOut(g));
                }
                return NotFound();
            }
            return TextResponse(405, T("İzin verilmiyor", "Method not allowed"));
        }

        static Response FileResponse(string name, string type)
        {
            var path = Path.Combine(WebRoot, name);
            if (!File.Exists(path)) return NotFound();
            var y = new Response();
            y.ContentType = type;
            y.Data = File.ReadAllBytes(path);
            return y;
        }

        static Response JsonResponse(object o, int code = 200)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            var y = new Response();
            y.Code = code;
            y.Data = Encoding.UTF8.GetBytes(s.Serialize(o));
            return y;
        }

        static Response TextResponse(int code, string text)
        {
            var y = new Response();
            y.Code = code;
            y.ContentType = "text/plain; charset=utf-8";
            y.Data = Encoding.UTF8.GetBytes(text);
            return y;
        }

        // ---------------------------------------------------------------- Helpers

        static Dictionary<string, object> Result(bool done, string message)
        {
            var d = new Dictionary<string, object>();
            d["done"] = done;
            d["message"] = message;
            return d;
        }

        static string UnexpectedError(Exception e)
        {
            return T("Beklenmeyen hata: ", "Unexpected error: ") + e.Message;
        }

        static string InvalidRequest { get { return T("Geçersiz istek.", "Invalid request."); } }
        static string ServerNotRunning { get { return T("Sunucu çalışmıyor.", "The server is not running."); } }
        static string InvalidPlayerName { get { return T("Geçersiz oyuncu adı.", "Invalid player name."); } }
        static string InvalidValue { get { return T("Geçersiz değer.", "Invalid value."); } }
        static string NoChanges { get { return T("Değişiklik yok.", "Nothing to change."); } }
        static string ReadOnlySetting(string name)
        {
            return T("\"" + name + "\" panelden değiştirilemez.", "\"" + name + "\" can't be changed from the panel.");
        }

        // Shortcut suggested to the user when the previous session did not shut down cleanly (with the name setup put on the desktop).
        static string StopShortcutName { get { return T("Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın.", "Run the \"Stop Server\" shortcut on the desktop."); } }

        static string Str(Dictionary<string, object> d, string k)
        {
            object o;
            if (d == null || !d.TryGetValue(k, out o) || o == null) return null;
            return Convert.ToString(o, CultureInfo.InvariantCulture);
        }

        static object[] ArrayOf(Dictionary<string, object> d, string k)
        {
            object o;
            if (d == null || !d.TryGetValue(k, out o) || o == null) return null;
            var a = o as object[];
            if (a != null) return a;
            var map = o as Dictionary<string, object>;
            return map != null ? new object[] { map } : null;
        }

        // The key is looked up exactly first, then case-insensitively (PowerShell reads it the same way).
        static object ValueOf(Dictionary<string, object> d, string k)
        {
            if (d == null) return null;
            object o;
            if (d.TryGetValue(k, out o)) return o;
            foreach (var kv in d)
                if (string.Equals(kv.Key, k, StringComparison.OrdinalIgnoreCase)) return kv.Value;
            return null;
        }

        // Returns the value if a JSON number or numeric text is an integer, otherwise null.
        static int? ToIntOrNull(object o)
        {
            if (o == null || o is bool) return null;
            if (o is int) return (int)o;
            if (o is long)
            {
                long l = (long)o;
                return l >= int.MinValue && l <= int.MaxValue ? (int?)(int)l : null;
            }
            if (o is decimal)
            {
                decimal m = (decimal)o;
                return m == decimal.Truncate(m) && m >= int.MinValue && m <= int.MaxValue ? (int?)(int)m : null;
            }
            if (o is double)
            {
                double x = (double)o;
                return x == Math.Floor(x) && x >= int.MinValue && x <= int.MaxValue ? (int?)(int)x : null;
            }
            var s = o as string;
            int n;
            if (s != null && int.TryParse(s.Trim(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out n)) return n;
            return null;
        }

        // On/off value from a request: JSON true/false or the text "true"/"false"; null for anything else.
        static bool? ToBoolOrNull(object o)
        {
            if (o is bool) return (bool)o;
            var s = o as string;
            if (s == "true") return true;
            if (s == "false") return false;
            return null;
        }

        static bool TryReadDate(string s, out DateTime t)
        {
            return DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out t);
        }

        static string ReadText(string path)
        {
            for (int i = 0; i < 10; i++)
            {
                try
                {
                    if (!File.Exists(path)) return null;
                    using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var sr = new StreamReader(fs, Encoding.UTF8, true))
                        return sr.ReadToEnd();
                }
                catch (FileNotFoundException) { return null; }
                catch (DirectoryNotFoundException) { return null; }
                catch (IOException) { Thread.Sleep(50); }
                catch (UnauthorizedAccessException) { Thread.Sleep(50); }
            }
            return null;
        }

        static object ReadJson(string path)
        {
            var m = ReadText(path);
            if (string.IsNullOrWhiteSpace(m)) return null;
            try
            {
                var s = new JavaScriptSerializer();
                s.MaxJsonLength = int.MaxValue;
                return s.DeserializeObject(m);
            }
            catch { return null; }
        }

        // A file that is to be read, changed and written back exists but could not be read (e.g. another program is using it). Nothing
        // has been written; HandleClient shows the message as is.
        class UnreadableFileException : IOException
        {
            public UnreadableFileException(string name)
                : base(T(name + " okunamadı (başka bir program kullanıyor olabilir); değişiklik kaydedilmedi. Biraz sonra yeniden deneyin.",
                    name + " could not be read (another program may be using it); the change was not saved. Please try again in a moment.")) { }
        }

        // Text file to be changed and written back: "" if missing, its content if present; UnreadableFileException if it exists but cannot be read
        // (so it is not taken as empty and overwritten).
        static string ReadTextForUpdate(string path, string name)
        {
            var m = ReadText(path);
            if (m != null) return m;
            if (File.Exists(path)) throw new UnreadableFileException(name);
            return "";
        }

        // JSON object to be changed and written back: an empty object if the file is missing or empty; UnreadableFileException if it exists but cannot be read.
        // If the content is invalid (corrupt), defaults are used; the corrupt content is first kept as <name>.corrupt.json.
        static Dictionary<string, object> ReadJsonObjectForUpdate(string path)
        {
            var name = Path.GetFileName(path);
            var m = ReadTextForUpdate(path, name);
            if (string.IsNullOrWhiteSpace(m)) return new Dictionary<string, object>();
            Dictionary<string, object> d = null;
            try
            {
                var s = new JavaScriptSerializer();
                s.MaxJsonLength = int.MaxValue;
                d = s.DeserializeObject(m) as Dictionary<string, object>;
            }
            catch { }
            if (d != null) return d;
            var corrupt = Path.ChangeExtension(path, ".corrupt.json");
            try { File.WriteAllText(corrupt, m, new UTF8Encoding(false)); }
            catch (Exception e) { LogError(e); throw new UnreadableFileException(name); }
            LogError(T(name + " geçersizdi; varsayılan değerlerle devam edildi (eski içerik: " + Path.GetFileName(corrupt) + ").",
                name + " was invalid; continued with default values (old content: " + Path.GetFileName(corrupt) + ")."));
            return new Dictionary<string, object>();
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "MoveFileExW")]
        static extern bool MoveFileEx(string source, string target, uint flags);

        // Atomic write: <path>.tmp is written first, then moved over the target in one step (MoveFileEx; creates the target if missing,
        // replaces it otherwise; readers never see a partial file). If the target is open in another process right now, IOException or
        // UnauthorizedAccessException is thrown (WriteTextWithRetry retries).
        static void WriteText(string path, string text)
        {
            var temp = path + ".tmp";
            File.WriteAllText(temp, text, new UTF8Encoding(false));
            if (!MoveFileEx(temp, path, 1 | 8))   // MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH
                Marshal.ThrowExceptionForHR(Marshal.GetHRForLastWin32Error());
        }

        static void WriteJson(string path, object o)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            WriteTextWithRetry(path, s.Serialize(o));
        }

        // If another process (the server or the server manager) is reading the file right now, the replace is retried at short intervals.
        // If it still fails, the temp file is deleted and the error is thrown.
        static void WriteTextWithRetry(string path, string text)
        {
            for (int attempt = 1; ; attempt++)
            {
                try { WriteText(path, text); return; }
                catch (IOException) { if (attempt >= 10) { DeleteTempFile(path); throw; } }
                catch (UnauthorizedAccessException) { if (attempt >= 10) { DeleteTempFile(path); throw; } }
                Thread.Sleep(100);
            }
        }

        static void DeleteTempFile(string path)
        {
            try { File.Delete(path + ".tmp"); } catch { }
        }

        // Non-ASCII characters are written as \uXXXX, so the file means the same whatever encoding it is read with.
        // (In JSON, non-ASCII characters can only occur in string values, so the result is still valid JSON.)
        static string AsciiJson(string json)
        {
            var sb = new StringBuilder(json.Length + 16);
            foreach (char ch in json)
            {
                if (ch > 126) sb.Append("\\u").Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.ToString();
        }

        static void LogError(Exception e)
        {
            LogError(e.ToString());
        }

        static void LogError(string text)
        {
            try
            {
                lock (sync)
                {
                    var fi = new FileInfo(ErrorLogFile);
                    if (fi.Exists && fi.Length > 512 * 1024) fi.Delete();
                    File.AppendAllText(ErrorLogFile, DateTime.Now.ToString("s") + "  " + text + Environment.NewLine, new UTF8Encoding(false));
                }
            }
            catch { }
        }

        static string PowerShellPath()
        {
            return Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        }

        // readOutput: standard output is redirected to be read as UTF-8. The output must then be read continuously
        // (e.g. StandardOutput.ReadToEndAsync); otherwise the buffer fills up and the process blocks.
        static Process StartHiddenPowerShell(string arguments, bool readOutput = false)
        {
            var psi = new ProcessStartInfo(PowerShellPath(), arguments);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = AppDir;
            if (readOutput)
            {
                psi.RedirectStandardOutput = true;
                psi.StandardOutputEncoding = new UTF8Encoding(false);
            }
            return Process.Start(psi);
        }

        // Single-quoted PowerShell string for a script run with -EncodedCommand. Every character PowerShell treats as a
        // single quote (' ‘ ’ ‚ ‛) is doubled, so a path or name cannot break out of the script.
        static string PsQuote(string s)
        {
            var sb = new StringBuilder("'");
            foreach (char ch in s)
            {
                sb.Append(ch);
                if (ch == '\'' || ch == (char)0x2018 || ch == (char)0x2019 || ch == (char)0x201A || ch == (char)0x201B) sb.Append(ch);
            }
            return sb.Append('\'').ToString();
        }

        static string EncodeCommand(string script)
        {
            return "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
        }

        // is path inside the folder (the folder itself does not count)?
        static bool IsUnder(string path, string folder)
        {
            try
            {
                var k = Path.GetFullPath(folder).TrimEnd('\\') + "\\";
                return Path.GetFullPath(path).StartsWith(k, StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        static bool MutexExists(string name)
        {
            Mutex m;
            if (Mutex.TryOpenExisting(name, out m)) { m.Dispose(); return true; }
            return false;
        }

        static bool IsHostRunning() { return MutexExists(HostMutexName); }
        // An update, auto-update.ps1 checking/updating before a start, or app-update.ps1 installing a new version of this app: every
        // operation that must not run during an update waits for all three.
        static bool IsUpdateRunning() { return MutexExists(UpdateMutexName) || MutexExists(AutoUpdateMutexName) || MutexExists(AppUpdateMutexName); }
        static bool IsAutoUpdateRunning() { return MutexExists(AutoUpdateMutexName); }
        static bool IsAppUpdateRunning() { return MutexExists(AppUpdateMutexName); }

        // Is a backup being restored: restore.ps1 holds the maintenance lock, or the restore script started by the panel
        // has not finished yet (see Restore).
        static bool IsMaintenanceRunning() { return restoreRunning || MutexExists(MaintenanceMutexName); }

        static int OrphanedServerCount()
        {
            int count = 0;
            var exe = ServerExe;   // bedrock_server.exe, or the Java runtime's java.exe inside the install folder
            foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exe)))
            {
                try { if (string.Equals(p.MainModule.FileName, exe, StringComparison.OrdinalIgnoreCase)) count++; }
                catch { }
                finally { p.Dispose(); }
            }
            return count;
        }

        // IDs of this install's running playitd processes (those whose full path is PlayitExe), in ascending order.
        static List<int> PlayitProcessIds()
        {
            var l = new List<int>();
            foreach (var p in Process.GetProcessesByName("playitd"))
            {
                try { if (string.Equals(p.MainModule.FileName, PlayitExe, StringComparison.OrdinalIgnoreCase)) l.Add(p.Id); }
                catch { }
                finally { p.Dispose(); }
            }
            l.Sort();
            return l;
        }

        static bool IsServerOff()
        {
            return !IsHostRunning() && OrphanedServerCount() == 0;
        }

        // While the server manager rewrites status.json the file may be missing for a very short moment: if the process is running,
        // it is checked a few more times.
        static Dictionary<string, object> ReadStatus()
        {
            var d = ReadJson(StatusFile) as Dictionary<string, object>;
            for (int i = 0; i < 3 && d == null && IsHostRunning(); i++)
            {
                Thread.Sleep(25);
                d = ReadJson(StatusFile) as Dictionary<string, object>;
            }
            return d;
        }

        static bool IsServerReady()
        {
            if (!IsHostRunning()) return false;
            return Str(ReadStatus(), "Status") == "running";
        }

        static string ReadProperty(string key)
        {
            return PropertyValue(ReadText(PropertiesFile), key);
        }

        // Value of a key from text in server.properties format (comment lines are skipped).
        static string PropertyValue(string m, string key)
        {
            if (m == null) return null;
            foreach (var line in m.Split('\n'))
            {
                var s = line.TrimEnd('\r');
                if (s.TrimStart().StartsWith("#")) continue;
                int e = s.IndexOf('=');
                if (e > 0 && s.Substring(0, e).Trim() == key) return s.Substring(e + 1).Trim();
            }
            return null;
        }

        static void WriteProperties(Dictionary<string, string> values)
        {
            var m = ReadTextForUpdate(PropertiesFile, "server.properties");
            string nl = m.Contains("\r\n") ? "\r\n" : "\n";
            var lines = m.Split('\n').Select(x => x.TrimEnd('\r')).ToList();
            if (lines.Count > 0 && lines[lines.Count - 1] == "") lines.RemoveAt(lines.Count - 1);
            var remaining = new Dictionary<string, string>(values);
            for (int i = 0; i < lines.Count; i++)
            {
                var s = lines[i];
                if (s.TrimStart().StartsWith("#")) continue;
                int e = s.IndexOf('=');
                if (e <= 0) continue;
                var k = s.Substring(0, e).Trim();
                string v;
                if (remaining.TryGetValue(k, out v)) { lines[i] = k + "=" + v; remaining.Remove(k); }
            }
            foreach (var kv in remaining) lines.Add(kv.Key + "=" + kv.Value);
            WriteTextWithRetry(PropertiesFile, string.Join(nl, lines) + nl);
        }

        static string InstalledVersion()
        {
            if (IsJava) return PaperVersionText(ReadPaperInfo());
            try
            {
                var fi = new FileInfo(ServerExe);
                if (!fi.Exists) return null;
                var key = fi.LastWriteTimeUtc.Ticks + ":" + fi.Length;
                lock (sync)
                {
                    if (versionCache != null && versionCache.StartsWith(key + "|")) return versionCache.Substring(key.Length + 1);
                    var s = FileVersionInfo.GetVersionInfo(ServerExe).FileVersion;
                    versionCache = key + "|" + s;
                    return s;
                }
            }
            catch { return null; }
        }

        static List<string> LocalIPs()
        {
            lock (sync)
            {
                if ((DateTime.UtcNow - ipCacheTime).TotalSeconds < 15) return ipCache;
            }
            // The address of the home network the phones are on comes first (the first address is used on the status card and in the QR code):
            // Wi-Fi first, then wired (Ethernet without virtual/VPN hints in its description), then the rest; within each group 192.168/16 first,
            // then 172.16/12, then 10/8, then other addresses. No address is dropped; ties keep Windows' order
            // (OrderBy is stable).
            var candidates = new List<KeyValuePair<int, string>>();
            try
            {
                foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                    var p = ni.GetIPProperties();
                    if (!p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any))) continue;
                    int rank = AdapterRank(ni.NetworkInterfaceType, ni.Description);
                    foreach (var u in p.UnicastAddresses)
                        if (u.Address.AddressFamily == AddressFamily.InterNetwork)
                            candidates.Add(new KeyValuePair<int, string>(rank * 4 + AddressRank(u.Address), u.Address.ToString()));
                }
            }
            catch { }
            var l = candidates.OrderBy(k => k.Key).Select(k => k.Value).ToList();
            lock (sync) { ipCache = l; ipCacheTime = DateTime.UtcNow; }
            return l;
        }

        // If an Ethernet adapter's description contains one of these, it is a virtual or VPN adapter
        // (case-insensitive; "tap" only at the start of a word: "TAP-Windows Adapter", "tap0901").
        static readonly Regex VirtualAdapterPattern = new Regex(@"virtual|vpn|\btap|tunnel|hamachi|radmin|hyper-v|virtualbox|vmware",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        // 0: Wi-Fi, 1: wired (Ethernet without virtual/VPN hints in its description), 2: others.
        static int AdapterRank(NetworkInterfaceType type, string description)
        {
            switch (type)
            {
                case NetworkInterfaceType.Wireless80211: return 0;
                case NetworkInterfaceType.Ethernet:
                case NetworkInterfaceType.GigabitEthernet:
                case NetworkInterfaceType.FastEthernetT:
                case NetworkInterfaceType.FastEthernetFx:
                    return VirtualAdapterPattern.IsMatch(description ?? "") ? 2 : 1;
                default: return 2;
            }
        }

        // Order of addresses within a group: 0: 192.168/16, 1: 172.16/12, 2: 10/8, 3: others.
        static int AddressRank(IPAddress a)
        {
            var b = a.GetAddressBytes();
            if (b.Length != 4) return 3;
            if (b[0] == 192 && b[1] == 168) return 0;
            if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return 1;
            if (b[0] == 10) return 2;
            return 3;
        }

        static void WriteCommandFile(string command)
        {
            Directory.CreateDirectory(CommandsDir);
            var name = DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + "-" + Guid.NewGuid().ToString("N").Substring(0, 6);
            var temp = Path.Combine(CommandsDir, name + ".tmp");
            File.WriteAllText(temp, command, new UTF8Encoding(false));
            File.Move(temp, Path.Combine(CommandsDir, name + ".cmd.txt"));
        }

        // Text sent to the game inside JSON; non-ASCII characters are escaped as \uXXXX.
        static string JsonEscape(string s)
        {
            var sb = new StringBuilder();
            foreach (char ch in s)
            {
                if (ch == '"') sb.Append("\\\"");
                else if (ch == '\\') sb.Append("\\\\");
                else if (ch < 32 || ch > 126) sb.Append("\\u").Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.ToString();
        }

        // ---------------------------------------------------------------- Status

        static Dictionary<string, object> GetStatus()
        {
            var s = new Dictionary<string, object>();
            bool host = IsHostRunning();
            var d = ReadStatus();
            string status;
            if (host)
            {
                string ds = Str(d, "Status");
                if (ds == "running") status = "running";
                else if (ds == "stopping" || ds == "backingUp") status = "stopping";
                else if (ds == "restarting") status = "restarting";   // crash auto-restart: waiting before the next start
                else status = "starting";
            }
            else status = OrphanedServerCount() > 0 ? "orphaned" : "off";
            if (host && d != null) currentEdition = NormalizeEdition(Str(d, "Edition"));   // the running server's edition

            s["status"] = status;
            s["edition"] = currentEdition;
            s["oldSession"] = !host && d != null;
            // Did the previous session change the power plan or lid setting (it does not while ChangePowerPlan is off)?
            // Only then does the panel mention power settings in the old-session warning.
            s["oldSessionPower"] = d != null && HasPowerChange(d);
            s["updateRunning"] = IsUpdateRunning();
            s["ip"] = LocalIPs();
            s["port"] = ReadProperty("server-port") ?? (IsJava ? "25565" : "19132");
            s["editions"] = GetEditionsInfo();
            var switchBlock = EditionSwitchBlock();
            s["canSwitch"] = switchBlock == null;
            s["switchBlock"] = switchBlock;
            s["serverName"] = IsJava ? PropertiesUnescape(ReadProperty("motd")) : ReadProperty("server-name");
            s["maxPlayers"] = ReadProperty("max-players");
            s["settingsWorld"] = ReadProperty("level-name");
            s["world"] = host && Str(d, "World") != null ? Str(d, "World") : ReadProperty("level-name");
            s["version"] = host && Str(d, "Version") != null ? Str(d, "Version") : InstalledVersion();
            s["start"] = host ? Str(d, "Start") : null;
            s["ready"] = host ? Str(d, "Ready") : null;
            // Crash auto-restart in this session: how many times, and the last crash (time, exit code).
            s["restarts"] = host ? ToIntOrNull(ValueOf(d, "Restarts")) ?? 0 : 0;
            s["lastCrash"] = host ? ValueOf(d, "LastCrash") : null;
            // Backups while the server runs: { State (null | holding | zipping), Next, Last, LastOk, LastMessage, Locked } (only while the server manager runs).
            s["liveBackup"] = host ? ValueOf(d, "LiveBackup") as Dictionary<string, object> : null;
            s["now"] = DateTime.Now.ToString("s");

            var mgmtSettings = ReadManagementSettings();
            int? auto = host ? ToIntOrNull(ValueOf(d, "AutoShutdownMinutes")) : null;
            s["autoShutdownMinutes"] = auto.HasValue ? auto.Value : (int)mgmtSettings["AutoShutdownMinutes"];
            s["idleSince"] = host ? Str(d, "IdleSince") : null;
            s["scheduledStop"] = host ? Str(d, "ScheduledStop") : null;   // next scheduled nightly stop (only while the server manager runs)
            // Idle restart to update: the newer version waiting for it, and when it happens if nobody joins (only while the server manager runs).
            s["updatePending"] = host ? Str(d, "UpdatePending") : null;
            s["updateRestartAt"] = host ? Str(d, "UpdateRestartAt") : null;
            s["maintenanceRunning"] = IsMaintenanceRunning();
            s["allowlistEnabled"] = ReadProperty(IsJava ? "white-list" : "allow-list") == "true";
            s["internet"] = GetInternetInfo(mgmtSettings, host, d, host ? null : ReadInternetRecord());

            var players = new List<object>();
            if (host && d != null)
            {
                var positions = ReadPositions();
                var detail = ArrayOf(d, "PlayerDetails");
                if (detail != null)
                {
                    var operators = OperatorXuids();
                    var floodgatePrefix = IsJava ? ActiveFloodgatePrefix() : null;
                    foreach (var o in detail)
                    {
                        var playerDetail = o as Dictionary<string, object>;
                        if (playerDetail == null) continue;
                        var r = new Dictionary<string, object>();
                        var name = Str(playerDetail, "Name") ?? "";
                        var xuid = (Str(playerDetail, IsJava ? "Uuid" : "Xuid") ?? "").Trim();
                        if (IsJava) xuid = xuid.ToLowerInvariant();
                        r["name"] = name;
                        r["login"] = Str(playerDetail, "Joined");
                        r["operator"] = xuid.Length > 0 && operators.Contains(xuid);
                        r["bedrock"] = IsJava && IsBedrockJavaPlayer(name, xuid, floodgatePrefix);   // a Bedrock player on the Java server (Geyser)
                        Dictionary<string, object> k;
                        if (positions.TryGetValue(name, out k)) r["position"] = k;
                        players.Add(r);
                    }
                }
                else
                {
                    var names = ArrayOf(d, "Players");
                    if (names != null)
                        foreach (var a in names)
                        {
                            var r = new Dictionary<string, object>();
                            r["name"] = Convert.ToString(a, CultureInfo.InvariantCulture);
                            r["operator"] = false;
                            players.Add(r);
                        }
                }
            }
            s["players"] = players;
            s["source"] = host ? ProcessResources(Str(d, "ServerPid")) : null;
            s["lastShutdown"] = ReadJson(LastShutdownFile);
            s["autoUpdate"] = GetAutoUpdateStatus();
            s["disk"] = GetDiskInfo(false);
            return s;
        }

        // xuids of the players with "operator" permission in permissions.json (the server records op/deop there).
        static HashSet<string> OperatorXuids()
        {
            var h = new HashSet<string>(StringComparer.Ordinal);
            var rootDir = ReadJson(PermissionsFile);
            var array = rootDir as object[];
            if (array == null && rootDir is Dictionary<string, object>) array = new object[] { rootDir };
            if (array == null) return h;
            if (IsJava)   // ops.json: every entry is an operator
            {
                foreach (var o in array)
                {
                    var u = (Str(o as Dictionary<string, object>, "uuid") ?? "").Trim().ToLowerInvariant();
                    if (u.Length > 0) h.Add(u);
                }
                return h;
            }
            foreach (var o in array)
            {
                var e = o as Dictionary<string, object>;
                var x = (Str(e, "xuid") ?? "").Trim();
                if (x.Length > 0 && string.Equals(Str(e, "permission"), "operator", StringComparison.OrdinalIgnoreCase)) h.Add(x);
            }
            return h;
        }

        static Dictionary<string, Dictionary<string, object>> ReadPositions()
        {
            var result = new Dictionary<string, Dictionary<string, object>>();
            // The server manager rewrites the file in place (up to ten times a second): a half-written one is read again.
            var k = ReadJson(PositionsFile) as Dictionary<string, object>;
            for (int i = 0; i < 3 && k == null && File.Exists(PositionsFile); i++)
            {
                Thread.Sleep(15);
                k = ReadJson(PositionsFile) as Dictionary<string, object>;
            }
            DateTime time;
            if (k == null || !TryReadDate(Str(k, "Time"), out time) || (DateTime.Now - time).TotalSeconds > 30) return result;
            var list = ArrayOf(k, "Players");
            if (list == null) return result;
            foreach (var o in list)
            {
                var d = o as Dictionary<string, object>;
                var name = Str(d, "Name");
                if (name == null) continue;
                var r = new Dictionary<string, object>();
                r["dimension"] = d.ContainsKey("Dimension") ? d["Dimension"] : 0;
                r["x"] = d.ContainsKey("X") ? d["X"] : null;
                r["y"] = d.ContainsKey("Y") ? d["Y"] : null;
                r["z"] = d.ContainsKey("Z") ? d["Z"] : null;
                r["yaw"] = d.ContainsKey("Yaw") ? d["Yaw"] : null;   // facing (degrees; 0 = south), for the map
                r["time"] = Str(k, "Time");
                result[name] = r;
            }
            return result;
        }

        static Dictionary<string, object> ProcessResources(string pidText)
        {
            int pid;
            if (!int.TryParse(pidText, out pid)) return null;
            try
            {
                using (var p = Process.GetProcessById(pid))
                {
                    double ms = p.TotalProcessorTime.TotalMilliseconds;
                    var now = DateTime.UtcNow;
                    var r = new Dictionary<string, object>();
                    lock (sync)
                    {
                        if (cpuPid == pid && cpuMs >= 0)
                        {
                            double elapsed = (now - cpuTime).TotalMilliseconds;
                            if (elapsed >= 1000)
                            {
                                cpuPercent = Math.Max(0, (ms - cpuMs) / elapsed / Environment.ProcessorCount * 100.0);
                                cpuMs = ms;
                                cpuTime = now;
                            }
                        }
                        else
                        {
                            cpuPid = pid; cpuMs = ms; cpuTime = now; cpuPercent = 0;
                        }
                        r["cpu"] = Math.Round(cpuPercent, 1);
                    }
                    r["ramMB"] = Math.Round(p.WorkingSet64 / 1048576.0);
                    return r;
                }
            }
            catch { return null; }
        }

        // ---------------------------------------------------------------- Player statistics (Stats.cs)

        static string StatsDir { get { return Path.Combine(IsJava ? JavaStateDir : AppDir, "stats"); } }

        static string StatsLocalOnly
        {
            get { return T("Oyuncu istatistikleri ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "The player statistics setting can only be changed on the server computer."); }
        }

        // GET /api/stats?world=&days=7|30|90 (phones too, like /api/players). Read-only; the files are opened shared because the
        // server manager appends to them.
        static Dictionary<string, object> GetStats(string world, string daysText)
        {
            int days;
            if (!int.TryParse(daysText ?? "", NumberStyles.None, CultureInfo.InvariantCulture, out days)) days = 7;
            var now = DateTime.Now;
            var sessions = MinecraftServerPanel.Stats.PlayerStats.ParseLog(MinecraftServerPanel.Stats.PlayerStats.ReadShared(Path.Combine(StatsDir, "sessions.jsonl")));
            sessions.AddRange(MinecraftServerPanel.Stats.PlayerStats.ParseOpen(MinecraftServerPanel.Stats.PlayerStats.ReadShared(Path.Combine(StatsDir, "open-sessions.json")), IsHostRunning(), now));
            var known = new List<MinecraftServerPanel.Stats.KnownPlayer>();
            var root = ReadJson(PlayersFile);
            var data = root as object[];
            if (data == null && root is Dictionary<string, object>) data = new object[] { root };
            if (data != null)
                foreach (var o in data)
                {
                    var k = o as Dictionary<string, object>;
                    if (k == null) continue;
                    double minutes;
                    int count;
                    double.TryParse(Str(k, "TotalMinutes") ?? "0", NumberStyles.Float, CultureInfo.InvariantCulture, out minutes);
                    int.TryParse(Str(k, "SessionCount") ?? "0", out count);
                    known.Add(new MinecraftServerPanel.Stats.KnownPlayer
                    {
                        Id = Str(k, IsJava ? "Uuid" : "Xuid"), Name = Str(k, "Name"), TotalMinutes = minutes, Sessions = count,
                        FirstJoin = MinecraftServerPanel.Stats.PlayerStats.ParseTime(Str(k, "FirstJoin")), LastLeave = MinecraftServerPanel.Stats.PlayerStats.ParseTime(Str(k, "LastLeave"))
                    });
                }
            var r = MinecraftServerPanel.Stats.PlayerStats.Build(sessions, known, world, ReadProperty("level-name"), days, now);
            // How far they got: the sampled aggregates of the selected world (progress-<world key>.json).
            MinecraftServerPanel.Stats.PlayerStats.AttachProgress(r, MinecraftServerPanel.Stats.PlayerStats.ReadShared(
                Path.Combine(StatsDir, MinecraftServerPanel.Stats.PlayerStats.ProgressFileName((string)r["world"]))));
            if (IsJava) AttachJavaPlayerFiles(r);
            var settings = ReadManagementSettings();
            r["edition"] = IsJava ? "java" : "bedrock";
            r["enabled"] = (bool)settings["PlayerStatsEnabled"];
            r["sampleMs"] = settings["PositionSampleMs"];
            return r;
        }

        // Java: advancements and vanilla statistics of each player from the world's own files (java\worlds\<world>\players\...).
        static void AttachJavaPlayerFiles(Dictionary<string, object> r)
        {
            var world = r["world"] as string;
            string dir = !string.IsNullOrEmpty(world) && IsValidFolderName(world) ? Path.Combine(WorldsDir, world) : null;
            try { MinecraftServerPanel.Stats.JavaPlayerFiles.Attach(r, MinecraftServerPanel.Stats.JavaPlayerFiles.ReadWorld(dir), JavaAdvancementTotals()); }
            catch (Exception e) { LogError("Java player files: " + e.Message); }
        }

        // Advancements per category in the installed server jar (java\versions\<version>\paper-<version>.jar, which Paper unpacks
        // at its first start), counted once and kept in stats\advancement-total.json by jar path, size and time; null if none.
        static Dictionary<string, int> JavaAdvancementTotals()
        {
            var jar = FindJavaServerJar();
            if (jar == null) return null;
            var fi = new FileInfo(jar);
            var stamp = fi.FullName + "|" + fi.Length.ToString(CultureInfo.InvariantCulture) + "|" + fi.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
            var cacheFile = Path.Combine(StatsDir, "advancement-total.json");
            var c = ReadJson(cacheFile) as Dictionary<string, object>;
            var counts = c != null && Str(c, "Jar") == stamp ? c["Counts"] as Dictionary<string, object> : null;
            if (counts != null)
            {
                var cached = new Dictionary<string, int>(StringComparer.Ordinal);
                foreach (var kv in counts)
                {
                    int n;
                    if (kv.Value is int && (n = (int)kv.Value) >= 0) cached[kv.Key] = n;
                }
                return cached;
            }
            Dictionary<string, int> fresh;
            try { fresh = MinecraftServerPanel.Stats.JavaPlayerFiles.CountAdvancements(jar); }
            catch (Exception e) { LogError("advancement totals: " + e.Message); return null; }   // an unreadable jar: done counts only
            try
            {
                Directory.CreateDirectory(StatsDir);
                var o = new Dictionary<string, object>();
                o["Jar"] = stamp;
                o["Counts"] = fresh.ToDictionary(kv => kv.Key, kv => (object)kv.Value);
                WriteJson(cacheFile, o);
            }
            catch (Exception e) { LogError("advancement totals: " + e.Message); }
            return fresh;
        }

        static string FindJavaServerJar()
        {
            var versions = Path.Combine(JavaRoot, "versions");
            var info = ReadPaperInfo();
            var mc = info != null ? Str(info, "MinecraftVersion") : null;
            if (mc != null)
            {
                var p = Path.Combine(versions, mc, "paper-" + mc + ".jar");
                if (File.Exists(p)) return p;
            }
            try
            {
                if (!Directory.Exists(versions)) return null;
                return Directory.GetFiles(versions, "*.jar", SearchOption.AllDirectories).OrderByDescending(x => File.GetLastWriteTimeUtc(x)).FirstOrDefault();
            }
            catch { return null; }
        }

        // GET /api/stats/heat?world=&player=<key>&dim=0|1|2 (phones too): time per 16 x 16 block cell, never positions.
        static Dictionary<string, object> GetStatsHeat(string world, string player, string dimText)
        {
            int dim;
            if (!int.TryParse(dimText ?? "", NumberStyles.None, CultureInfo.InvariantCulture, out dim) || dim > 2) dim = 0;
            if (string.IsNullOrEmpty(world)) world = ReadProperty("level-name") ?? "";
            var text = MinecraftServerPanel.Stats.PlayerStats.ReadShared(Path.Combine(StatsDir, MinecraftServerPanel.Stats.PlayerStats.ProgressFileName(world)));
            var r = MinecraftServerPanel.Stats.PlayerStats.Heat(text, world, player ?? "", dim);
            r["enabled"] = (bool)ReadManagementSettings()["PlayerStatsEnabled"];
            return r;
        }

        // POST /api/stats/reset (server computer only; the panel asks first): deletes this edition's statistics files. players.json
        // (the Players card) and the worlds are not touched.
        static Dictionary<string, object> ResetStats()
        {
            try
            {
                if (Directory.Exists(StatsDir))
                    foreach (var f in Directory.GetFiles(StatsDir))
                    {
                        var n = Path.GetFileName(f).ToLowerInvariant();
                        if (n.EndsWith(".jsonl") || n.EndsWith(".json") || n.EndsWith(".tmp")) File.Delete(f);
                    }
                return Result(true, T("İstatistikler silindi.", "Statistics deleted."));
            }
            catch (Exception e) { return Result(false, T("İstatistikler silinemedi: ", "Could not delete the statistics: ") + e.Message); }
        }

        // ---------------------------------------------------------------- Players

        static Dictionary<string, object> GetPlayerHistory()
        {
            var connectedXuid = new Dictionary<string, string>();
            var connectedName = new Dictionary<string, string>();
            if (IsHostRunning())
            {
                var detail = ArrayOf(ReadStatus(), "PlayerDetails");
                if (detail != null)
                    foreach (var o in detail)
                    {
                        var playerDetail = o as Dictionary<string, object>;
                        if (playerDetail == null) continue;
                        var x = Str(playerDetail, IsJava ? "Uuid" : "Xuid");
                        var a = Str(playerDetail, "Name");
                        var g = Str(playerDetail, "Joined");
                        if (!string.IsNullOrEmpty(x)) connectedXuid[x] = g;
                        if (a != null) connectedName[a] = g;
                    }
            }
            var list = new List<Dictionary<string, object>>();
            var historyPrefix = IsJava ? ActiveFloodgatePrefix() : null;
            var rootDir = ReadJson(PlayersFile);
            var data = rootDir as object[];
            if (data == null && rootDir is Dictionary<string, object>) data = new object[] { rootDir };
            if (data != null)
                foreach (var o in data)
                {
                    var k = o as Dictionary<string, object>;
                    if (k == null) continue;
                    string xuid = Str(k, IsJava ? "Uuid" : "Xuid"), name = Str(k, "Name");
                    var r = new Dictionary<string, object>();
                    r["name"] = name;
                    r["firstJoin"] = Str(k, "FirstJoin");
                    r["lastJoin"] = Str(k, "LastJoin");
                    r["lastLeave"] = Str(k, "LastLeave");
                    double minutes;
                    double.TryParse(Str(k, "TotalMinutes") ?? "0", NumberStyles.Float, CultureInfo.InvariantCulture, out minutes);
                    int session;
                    int.TryParse(Str(k, "SessionCount") ?? "0", out session);
                    string login = null;
                    bool online = (xuid != null && connectedXuid.TryGetValue(xuid, out login)) || (name != null && connectedName.TryGetValue(name, out login));
                    DateTime gt;
                    if (online && TryReadDate(login, out gt)) minutes += Math.Max(0, (DateTime.Now - gt).TotalMinutes);
                    r["totalMinutes"] = Math.Round(minutes, 1);
                    r["session"] = session;
                    r["online"] = online;
                    r["bedrock"] = IsJava && IsBedrockJavaPlayer(name, xuid, historyPrefix);
                    list.Add(r);
                }
            var sorted = list.OrderByDescending(x => (bool)x["online"]).ThenByDescending(x => (x["lastJoin"] as string) ?? "").Cast<object>().ToList();
            var result = new Dictionary<string, object>();
            result["players"] = sorted;
            return result;
        }

        // Players who have connected before (players.json), most recent first.
        static List<PlayerRecord> HistoryRecords()
        {
            var l = new List<PlayerRecord>();
            var rootDir = ReadJson(PlayersFile);
            var data = rootDir as object[];
            if (data == null && rootDir is Dictionary<string, object>) data = new object[] { rootDir };
            if (data == null) return l;
            foreach (var o in data)
            {
                var k = o as Dictionary<string, object>;
                var name = (Str(k, "Name") ?? "").Trim();
                if (name.Length == 0) continue;
                var record = new PlayerRecord();
                record.Name = name;
                record.Xuid = (Str(k, IsJava ? "Uuid" : "Xuid") ?? "").Trim();   // Java: the UUID
                record.LastJoin = Str(k, "LastJoin") ?? "";
                l.Add(record);
            }
            return l.OrderByDescending(x => x.LastJoin, StringComparer.Ordinal).ToList();
        }

        // ---------------------------------------------------------------- Allowlist (allowlist.json)
        // With allow-list=true in server.properties only the players in allowlist.json can join. Format:
        // [ { "ignoresPlayerLimit": false, "name": "<name>", "xuid": "<digits>" } ] (xuid optional).
        // The server may also rewrite the file itself (it fills in xuids); other fields in the records are kept.

        static string AllowlistUnreadable
        {
            get
            {
                return T("allowlist.json okunamadı; dosya bozuk ya da başka bir program tarafından kullanılıyor olabilir.",
                    "allowlist.json could not be read; the file may be damaged or in use by another program.");
            }
        }

        // Returns null if unreadable (corrupt or locked); an empty list if the file is missing or empty.
        static List<Dictionary<string, object>> ReadAllowlist()
        {
            var list = new List<Dictionary<string, object>>();
            if (!File.Exists(AllowlistFile)) return list;
            var m = ReadText(AllowlistFile);
            if (m == null) return File.Exists(AllowlistFile) ? null : list;
            if (string.IsNullOrWhiteSpace(m)) return list;
            object rootDir;
            try
            {
                var s = new JavaScriptSerializer();
                s.MaxJsonLength = int.MaxValue;
                rootDir = s.DeserializeObject(m);
            }
            catch { return null; }
            var array = rootDir as object[];
            if (array == null)
            {
                var single = rootDir as Dictionary<string, object>;
                if (single == null) return null;
                array = new object[] { single };
            }
            foreach (var o in array)
            {
                var e = o as Dictionary<string, object>;
                if (e != null) list.Add(e);
            }
            return list;
        }

        // Writes atomically; UTF-8 (no BOM).
        static void WriteAllowlist(List<Dictionary<string, object>> list)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            WriteTextWithRetry(AllowlistFile, s.Serialize(list));
        }

        static string EntryName(Dictionary<string, object> e) { return (Str(e, "name") ?? "").Trim(); }
        static string EntryXuid(Dictionary<string, object> e) { return (Str(e, IsJava ? "uuid" : "xuid") ?? "").Trim().ToLowerInvariant(); }   // Java: the UUID

        static Dictionary<string, object> NewAllowlistEntry(string name, string xuid)
        {
            var e = new Dictionary<string, object>();
            e["ignoresPlayerLimit"] = false;
            e["name"] = name;
            if (xuid.Length > 0) e["xuid"] = xuid;
            return e;
        }

        // Is the same name (case-insensitive) or the same xuid already in the list?
        static bool IsListed(List<Dictionary<string, object>> list, string name, string xuid)
        {
            return list.Any(e => string.Equals(EntryName(e), name, StringComparison.OrdinalIgnoreCase) || (xuid.Length > 0 && EntryXuid(e) == xuid));
        }

        // Are two records the same player: by xuid if both have one, otherwise by name (case-insensitive).
        static bool IsSamePlayer(string name1, string xuid1, string name2, string xuid2)
        {
            if (xuid1.Length > 0 && xuid2.Length > 0) return xuid1 == xuid2;
            return string.Equals(name1, name2, StringComparison.OrdinalIgnoreCase);
        }

        static Dictionary<string, object> NameAndXuid(string name, string xuid)
        {
            var r = new Dictionary<string, object>();
            r["name"] = name;
            r["xuid"] = string.IsNullOrEmpty(xuid) ? null : xuid;
            return r;
        }

        static Dictionary<string, object> GetAllowlist()
        {
            var r = new Dictionary<string, object>();
            r["on"] = ReadProperty(IsJava ? "white-list" : "allow-list") == "true";
            r["edition"] = currentEdition;
            if (IsJava) r["onlineMode"] = IsJavaOnlineMode();
            var list = ReadAllowlist();
            if (list == null)
            {
                r["error"] = AllowlistUnreadable;
                list = new List<Dictionary<string, object>>();
            }
            r["list"] = list.Where(e => EntryName(e).Length > 0)
                .OrderBy(e => EntryName(e), StringComparer.CurrentCultureIgnoreCase)
                .Select(e => (object)NameAndXuid(EntryName(e), EntryXuid(e))).ToList();
            r["known"] = HistoryRecords()
                .Where(k => !list.Any(e => IsSamePlayer(k.Name, k.Xuid, EntryName(e), EntryXuid(e))))
                .Select(k => (object)NameAndXuid(k.Name, k.Xuid)).ToList();
            return r;
        }

        static Dictionary<string, object> AddToAllowlist(string name)
        {
            name = (name ?? "").Trim();
            if (IsJava) return JavaAddToAllowlist(name);
            if (name.Length == 0 || name.Length > 32) return Result(false, T("Oyuncu adı 1 ile 32 karakter arasında olmalı.", "The player name must be 1 to 32 characters long."));
            lock (operationLock)
            {
                // A name may contain only letters, digits and single spaces between words. The name of a player who has connected
                // to the server before (as reported by the server) is accepted even if it does not follow this rule.
                var record = HistoryRecords().FirstOrDefault(k => string.Equals(k.Name, name, StringComparison.OrdinalIgnoreCase));
                if (!PlayerNamePattern.IsMatch(name) && (record == null || !IsCommandSafeName(record.Name)))
                    return Result(false, T("Geçersiz oyuncu adı: yalnızca harf, rakam ve kelimeler arasında tek boşluk kullanılabilir.",
                        "Invalid player name: use only letters, digits and single spaces between words."));
                string xuid = "";
                if (record != null) { name = record.Name; xuid = record.Xuid; }
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                if (IsListed(list, name, xuid)) return Result(true, T(name + " zaten listede.", name + " is already on the list."));
                list.Add(NewAllowlistEntry(name, xuid));
                WriteAllowlist(list);
                if (IsHostRunning()) WriteCommandFile("allowlist reload");
                return Result(true, T(name + " izin listesine eklendi.", name + " was added to the allowlist."));
            }
        }

        static Dictionary<string, object> RemoveFromAllowlist(string name)
        {
            name = (name ?? "").Trim();
            if (IsJava) return JavaRemoveFromAllowlist(name);
            if (name.Length == 0) return Result(false, T("Oyuncu adı boş.", "The player name is empty."));
            lock (operationLock)
            {
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                var found = list.FirstOrDefault(e => string.Equals(EntryName(e), name, StringComparison.OrdinalIgnoreCase));
                if (found == null) return Result(true, T(name + " zaten listede değil.", name + " is not on the list."));
                name = EntryName(found);
                list.RemoveAll(e => string.Equals(EntryName(e), name, StringComparison.OrdinalIgnoreCase));
                WriteAllowlist(list);
                if (IsHostRunning()) WriteCommandFile("allowlist reload");
                var message = T(name + " izin listesinden çıkarıldı.", name + " was removed from the allowlist.");
                if (list.Count == 0 && ReadProperty("allow-list") == "true")
                    message += T(" Liste boş; şu an kimse yeni giriş yapamaz.", " The list is empty; nobody new can join right now.");
                return Result(true, message);
            }
        }

        // When enabling, the players online right now are added to the list first (so they are not locked out).
        // If the server is running the setting is applied at once too (allowlist on/off only lasts while it runs;
        // the persistent setting is allow-list in server.properties).
        static Dictionary<string, object> EnableAllowlist(Dictionary<string, object> g)
        {
            bool? on = ToBoolOrNull(ValueOf(g, "on"));
            if (!on.HasValue) return Result(false, InvalidRequest);
            if (IsJava) return JavaEnableAllowlist(on.Value);
            lock (operationLock)
            {
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürerken izin listesi açılıp kapatılamaz.", "The allowlist can't be turned on or off while an update is running."));
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yüklenirken izin listesi açılıp kapatılamaz.", "The allowlist can't be turned on or off while a backup is being restored."));
                bool host = IsHostRunning();
                var changes = new Dictionary<string, string>();
                if (!on.Value)
                {
                    // If the settings file cannot be read (UnreadableFileException) the list is not turned off: online play may be on.
                    if ((bool)ReadManagementSettingsForUpdate()["InternetEnabled"])
                        return Result(false, T("İnternetten katılım açıkken izin listesi kapatılamaz.", "The allowlist can't be turned off while online play is on."));
                    if (ReadProperty("allow-list") != "false") { changes["allow-list"] = "false"; WriteProperties(changes); }
                    if (host) WriteCommandFile("allowlist off");
                    return Result(true, T("İzin listesi kapatıldı; ağdaki herkes girebilir.", "The allowlist is off; anyone on the network can join."));
                }
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                var added = new List<string>();
                var detail = host ? ArrayOf(ReadStatus(), "PlayerDetails") : null;
                if (detail != null)
                    foreach (var o in detail)
                    {
                        var playerDetail = o as Dictionary<string, object>;
                        var name = (Str(playerDetail, "Name") ?? "").Trim();
                        var xuid = (Str(playerDetail, "Xuid") ?? "").Trim();
                        if (!IsCommandSafeName(name) || IsListed(list, name, xuid)) continue;
                        list.Add(NewAllowlistEntry(name, xuid));
                        added.Add(name);
                    }
                if (list.Count == 0) return Result(false, T("Önce listeye en az bir oyuncu ekleyin; yoksa kimse giremez.", "Add at least one player to the list first; otherwise nobody can join."));
                if (added.Count > 0) WriteAllowlist(list);
                if (ReadProperty("allow-list") != "true") { changes["allow-list"] = "true"; WriteProperties(changes); }
                if (host) WriteCommandFile(added.Count > 0 ? "allowlist reload\nallowlist on" : "allowlist on");
                var message = T("İzin listesi açıldı; artık yalnızca listedeki oyuncular girebilir.", "The allowlist is on; only players on the list can join now.");
                if (added.Count > 0)
                    message += T(" Şu an bağlı oldukları için listeye eklenenler: ", " Added to the list because they are online right now: ") + string.Join(", ", added) + ".";
                return Result(true, message);
            }
        }

// ---------------------------------------------------------------- Java allow-list (whitelist.json) and operators (ops.json)
        // Java names: 3-16 letters, digits or _ (1-16 accepted, as java.ps1 Test-JavaPlayerName). Names are never quoted in Java commands.
        // While the server is ready the panel sends whitelist/op commands (the server looks the name up itself); while it is stopped the
        // panel edits whitelist.json with the player's UUID: from usercache.json or the player history, or the offline-mode UUID when
        // online-mode=false. An unknown name is refused while stopped (the panel never asks Mojang's services itself).
        static readonly Regex JavaNamePattern = new Regex(@"^[A-Za-z0-9_]{1,16}\z", RegexOptions.CultureInvariant);
        // Paper 26.x writes usercache.json into the world container (java\worlds\), older versions into java\.
        static string JavaUserCacheFile
        {
            get
            {
                var p = Path.Combine(Path.Combine(JavaRoot, "worlds"), "usercache.json");
                return File.Exists(p) ? p : Path.Combine(JavaRoot, "usercache.json");
            }
        }

        static string JavaInvalidName { get { return T("Geçersiz Java oyuncu adı: 1-16 harf, rakam ya da _ olmalı (Bedrock oyuncuları için Floodgate öneki ve adı, örn. .Steve).", "Invalid Java player name: use 1-16 letters, digits or _ (for Bedrock players Floodgate's prefix and the name, e.g. .Steve)."); } }
        static string JavaServerStarting { get { return T("Sunucu açılıyor; hazır olunca yeniden deneyin.", "The server is starting; try again when it is ready."); } }

        // Offline-mode UUID: MD5 of "OfflinePlayer:<name>" as a version-3 UUID (the same as java.ps1 Get-OfflinePlayerUuid).
        internal static string OfflinePlayerUuid(string name)
        {
            byte[] h;
            using (var md5 = MD5.Create()) h = md5.ComputeHash(Encoding.UTF8.GetBytes("OfflinePlayer:" + name));
            h[6] = (byte)((h[6] & 0x0f) | 0x30);
            h[8] = (byte)((h[8] & 0x3f) | 0x80);
            var x = string.Concat(h.Select(b => b.ToString("x2")));
            return x.Substring(0, 8) + "-" + x.Substring(8, 4) + "-" + x.Substring(12, 4) + "-" + x.Substring(16, 4) + "-" + x.Substring(20);
        }

        static bool IsJavaOnlineMode() { return ReadProperty("online-mode") != "false"; }

        // UUID (and the name as the server knows it) of a Java player while the server is stopped; null if unknown.
        static string JavaUuidFor(ref string name)
        {
            // Bedrock players (Floodgate) have their own UUIDs (0...0 + XUID), never the offline-mode one.
            if (!IsJavaOnlineMode() && JavaNamePattern.IsMatch(name)) return OfflinePlayerUuid(name);
            var cache = ReadJson(JavaUserCacheFile) as object[];
            if (cache != null)
                foreach (var o in cache)
                {
                    var e = o as Dictionary<string, object>;
                    var n = Str(e, "name");
                    var u = (Str(e, "uuid") ?? "").Trim().ToLowerInvariant();
                    if (n != null && string.Equals(n, name, StringComparison.OrdinalIgnoreCase) && Regex.IsMatch(u, "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\\z")) { name = n; return u; }
                }
            var n2 = name;
            var record = HistoryRecords().FirstOrDefault(k => string.Equals(k.Name, n2, StringComparison.OrdinalIgnoreCase) && k.Xuid.Length > 0);
            if (record != null) { name = record.Name; return record.Xuid.ToLowerInvariant(); }
            return null;
        }

        static Dictionary<string, object> JavaAddToAllowlist(string name)
        {
            if (!IsJavaPlayerName(name)) return Result(false, JavaInvalidName);
            lock (operationLock)
            {
                if (IsServerReady())
                {
                    WriteCommandFile(JavaAllowlistCommand(true, name));
                    return Result(true, T(name + " izin listesine ekleniyor (sunucu adı doğrular).", name + " is being added to the allowlist (the server checks the name)."));
                }
                if (IsHostRunning()) return Result(false, JavaServerStarting);
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince yeniden deneyin.", "A backup is being restored; try again when it finishes."));
                var uuid = JavaUuidFor(ref name);
                if (uuid == null)
                    return Result(false, T(name + " bu sunucuda hiç görülmedi. Yeni bir oyuncuyu eklemek için sunucuyu başlatın (sunucu adı doğrular).",
                        name + " has never been seen on this server. Start the server to add a new player (the server checks the name)."));
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                if (IsListed(list, name, uuid)) return Result(true, T(name + " zaten listede.", name + " is already on the list."));
                var e = new Dictionary<string, object>();
                e["uuid"] = uuid;
                e["name"] = name;
                list.Add(e);
                WriteAllowlist(list);
                return Result(true, T(name + " izin listesine eklendi.", name + " was added to the allowlist."));
            }
        }

        static Dictionary<string, object> JavaRemoveFromAllowlist(string name)
        {
            if (!IsJavaPlayerName(name)) return Result(false, JavaInvalidName);
            lock (operationLock)
            {
                if (IsServerReady())
                {
                    WriteCommandFile(JavaAllowlistCommand(false, name));
                    return Result(true, T(name + " izin listesinden çıkarılıyor.", name + " is being removed from the allowlist."));
                }
                if (IsHostRunning()) return Result(false, JavaServerStarting);
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince yeniden deneyin.", "A backup is being restored; try again when it finishes."));
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                var found = list.FirstOrDefault(e => string.Equals(EntryName(e), name, StringComparison.OrdinalIgnoreCase));
                if (found == null) return Result(true, T(name + " zaten listede değil.", name + " is not on the list."));
                name = EntryName(found);
                list.RemoveAll(e => string.Equals(EntryName(e), name, StringComparison.OrdinalIgnoreCase));
                WriteAllowlist(list);
                var message = T(name + " izin listesinden çıkarıldı.", name + " was removed from the allowlist.");
                if (list.Count == 0 && ReadProperty("white-list") == "true")
                    message += T(" Liste boş; şu an kimse yeni giriş yapamaz.", " The list is empty; nobody new can join right now.");
                return Result(true, message);
            }
        }

        // Turning on: the players online right now are added first (whitelist add), so they are not locked out.
        static Dictionary<string, object> JavaEnableAllowlist(bool on)
        {
            lock (operationLock)
            {
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürerken izin listesi açılıp kapatılamaz.", "The allowlist can't be turned on or off while an update is running."));
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yüklenirken izin listesi açılıp kapatılamaz.", "The allowlist can't be turned on or off while a backup is being restored."));
                bool ready = IsServerReady();
                if (IsHostRunning() && !ready) return Result(false, JavaServerStarting);
                var changes = new Dictionary<string, string>();
                if (!on)
                {
                    if (ReadProperty("white-list") != "false") { changes["white-list"] = "false"; WriteProperties(changes); }
                    if (ready) WriteCommandFile("whitelist off");
                    return Result(true, T("İzin listesi kapatıldı; ağdaki herkes girebilir.", "The allowlist is off; anyone on the network can join."));
                }
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                var added = new List<string>();
                var detail = ready ? ArrayOf(ReadStatus(), "PlayerDetails") : null;
                if (detail != null)
                    foreach (var o in detail)
                    {
                        var name = (Str(o as Dictionary<string, object>, "Name") ?? "").Trim();
                        var uuid = (Str(o as Dictionary<string, object>, "Uuid") ?? "").Trim().ToLowerInvariant();
                        if (!IsJavaPlayerName(name) || IsListed(list, name, uuid)) continue;
                        added.Add(name);
                    }
                if (list.Count == 0 && added.Count == 0) return Result(false, T("Önce listeye en az bir oyuncu ekleyin; yoksa kimse giremez.", "Add at least one player to the list first; otherwise nobody can join."));
                if (ReadProperty("white-list") != "true") changes["white-list"] = "true";
                if (ReadProperty("enforce-whitelist") != "true") changes["enforce-whitelist"] = "true";
                if (changes.Count > 0) WriteProperties(changes);
                if (ready) WriteCommandFile(string.Join("\n", added.Select(x => JavaAllowlistCommand(true, x)).Concat(new[] { "whitelist on" })));
                var message = T("İzin listesi açıldı; artık yalnızca listedeki oyuncular girebilir.", "The allowlist is on; only players on the list can join now.");
                if (added.Count > 0)
                    message += T(" Şu an bağlı oldukları için listeye eklenenler: ", " Added to the list because they are online right now: ") + string.Join(", ", added) + ".";
                return Result(true, message);
            }
        }

        // Operator status for an online Java player (op/deop; the server records it in ops.json).
        static Dictionary<string, object> JavaSetOperator(string name, bool isOperator)
        {
            if (!IsJavaPlayerName(name)) return Result(false, JavaInvalidName);
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            string connectedName = null;
            var detail = ArrayOf(ReadStatus(), "PlayerDetails");
            if (detail != null)
                foreach (var o in detail)
                {
                    var a = Str(o as Dictionary<string, object>, "Name");
                    if (a != null && string.Equals(a, name, StringComparison.OrdinalIgnoreCase)) { connectedName = a; break; }
                }
            if (connectedName == null || !IsJavaPlayerName(connectedName))
                return Result(false, T(name + " şu an sunucuda değil. Yetki yalnızca bağlı oyunculara verilebilir ya da alınabilir.",
                    name + " is not on the server right now. Operator status can only be given to or taken from players who are online."));
            WriteCommandFile((isOperator ? "op " : "deop ") + connectedName);
            return isOperator
                ? Result(true, T(connectedName + " artık yönetici; oyunun içinden komut kullanabilir.", connectedName + " is now an operator and can use commands in the game."))
                : Result(true, T(connectedName + " artık yönetici değil.", connectedName + " is no longer an operator."));
        }

        // ---------------------------------------------------------------- Java: game rules, chat, kick; Bedrock-only operations
        // Operations that exist only for the Bedrock server (packs, .mcworld import/export, online play):
        // with the Java server they answer "Not available for the Java server".
        static readonly string[] BedrockOnlyPosts = {
            "/api/packs/upload", "/api/packs/enable", "/api/packs/remove", "/api/world/import", "/api/world/export",
            "/api/internet", "/api/internet/install", "/api/internet/link", "/api/internet/retry"
        };
        static readonly string[] BedrockOnlyGets = { "/api/packs", "/api/world/export/download" };

        static bool IsBedrockOnly(string method, string path)
        {
            return method == "POST" ? BedrockOnlyPosts.Contains(path) : method == "GET" && BedrockOnlyGets.Contains(path);
        }

        // Game rules the panel shows for the Java server, asked one by one: the 26.x names first (snake_case, several renamed),
        // then the older camelCase names. The panel maps both to the same switch (panel.js JAVA_RULES).
        static readonly string[] JavaGameRules = {
            "keep_inventory", "advance_time", "advance_weather", "spawn_mobs", "mob_griefing", "fire_spread_radius_around_player",
            "natural_health_regeneration", "spawn_phantoms", "show_death_messages", "show_advancement_messages", "immediate_respawn",
            "fall_damage", "fire_damage", "drowning_damage", "players_sleeping_percentage", "pvp", "tnt_explodes"
        };
        static readonly string[] JavaGameRulesLegacy = {
            "keepInventory", "doDaylightCycle", "doWeatherCycle", "doMobSpawning", "mobGriefing", "doFireTick", "naturalRegeneration",
            "doInsomnia", "showDeathMessages", "announceAdvancements", "doImmediateRespawn", "fallDamage", "fireDamage", "drowningDamage",
            "playersSleepingPercentage"
        };
        // The answer line, anchored after "]: " so chat ("<name> ...") never matches: 26.x "System chat: Game rule <name> is
        // currently set to <value>", older "Gamerule <name> is currently set to: <value>".
        static readonly Regex JavaGameRuleLine = new Regex(@"\]: (?:System chat: )?(?:Game rule|Gamerule) ([A-Za-z_]{1,64}) is currently set to:? ([^\s]{1,32})\s*\z", RegexOptions.CultureInvariant);
        // Complete lines written to the log after startPos (at most 256 KB).
        static List<string> ReadNewLines(string path, long startPos)
        {
            var l = new List<string>();
            try
            {
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (fs.Length <= startPos) return l;
                    fs.Position = startPos;
                    var buf = new byte[(int)Math.Min(fs.Length - startPos, 256 * 1024)];
                    int n = 0, k;
                    while (n < buf.Length && (k = fs.Read(buf, n, buf.Length - n)) > 0) n += k;
                    var parts = Encoding.UTF8.GetString(buf, 0, n).Split('\n');
                    for (int i = 0; i < parts.Length - 1; i++) l.Add(parts[i].TrimEnd('\r'));
                }
            }
            catch { }
            return l;
        }

        static Dictionary<string, object> QueryJavaGameRules(string path, List<string> names, int waitMs)
        {
            var rules = new Dictionary<string, object>();
            long startPos = new FileInfo(path).Length;
            WriteCommandFile(string.Join("\n", names.Select(x => "gamerule " + x)));
            var end = DateTime.UtcNow.AddMilliseconds(waitMs);
            while (DateTime.UtcNow < end && rules.Count < names.Count)
            {
                Thread.Sleep(250);
                foreach (var line in ReadNewLines(path, startPos))
                {
                    var m = JavaGameRuleLine.Match(line);
                    if (m.Success && names.Contains(m.Groups[1].Value)) rules[m.Groups[1].Value] = m.Groups[2].Value;
                }
            }
            return rules;
        }

        static Dictionary<string, object> GetJavaGameRules()
        {
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            lock (gameRulesLock)
            {
                var path = ActiveLogPath();
                if (path == null || !File.Exists(path)) return Result(false, T("Sunucu kaydı bulunamadı.", "The server log was not found."));
                var rules = QueryJavaGameRules(path, JavaGameRules.ToList(), 4000);
                if (rules.Count == 0) rules = QueryJavaGameRules(path, JavaGameRulesLegacy.ToList(), 4000);
                if (rules.Count == 0) return Result(false, T("Oyun kuralları okunamadı; sunucu yanıt vermedi.", "Could not read the game rules; the server did not respond."));
                var r = Result(true, "");
                r["rules"] = rules;
                r["edition"] = "java";
                return r;
            }
        }

        // tellraw to everyone: "[Server] <text>" (legacy colour codes removed; JSON with non-ASCII escaped).
        static Dictionary<string, object> JavaSendChatMessage(string text)
        {
            text = new string(text.Where(ch => ch != (char)0xA7).ToArray());
            WriteCommandFile("tellraw @a [\"\",{\"text\":\"" + JsonEscape(T("[Sunucu] ", "[Server] ")) + "\",\"color\":\"yellow\"},{\"text\":\"" + JsonEscape(text) + "\",\"color\":\"white\"}]");
            return Result(true, T("Mesaj tüm oyunculara gönderildi.", "Message sent to all players."));
        }

        static Dictionary<string, object> JavaKickPlayer(string name)
        {
            name = (name ?? "").Trim();
            if (!IsJavaPlayerName(name)) return Result(false, JavaInvalidName);
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            WriteCommandFile("kick " + name);
            return Result(true, T(name + " sunucudan çıkarıldı. İsterse yeniden girebilir.", name + " was kicked from the server. They can rejoin if they want."));
        }

        // "Back up now" (server computer only): the server manager backs the world up without stopping the server (server-host.ps1
        // __BACKUP_NOW__; it stays on this computer, like the scheduled backups while running). The result shows in the status and the log.
        static Dictionary<string, object> BackupNow()
        {
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            var live = ValueOf(ReadStatus(), "LiveBackup") as Dictionary<string, object>;
            if (live != null && Str(live, "State") != null) return Result(false, T("Bir yedek zaten alınıyor.", "A backup is already being made."));
            WriteCommandFile("__BACKUP_NOW__");
            return Result(true, T("Yedek alınıyor; sunucu açık kalır. Bitince yedek listesinde görünür.", "Making a backup; the server keeps running. It shows in the backup list when it is done."));
        }

        // ---------------------------------------------------------------- Console

        static string ActiveLogPath()
        {
            if (IsHostRunning())
            {
                var l = Str(ReadStatus(), "Log");
                if (l != null && File.Exists(l)) return l;
            }
            try
            {
                var last = new DirectoryInfo(LogsDir).GetFiles("server_*.log").OrderByDescending(f => f.Name).FirstOrDefault();
                return last == null ? null : last.FullName;
            }
            catch { return null; }
        }

        static Dictionary<string, object> ReadLogChunk(string requestedFile, string positionText)
        {
            var r = new Dictionary<string, object>();
            var path = ActiveLogPath();
            if (path == null || !File.Exists(path))
            {
                r["file"] = null; r["position"] = 0; r["lines"] = new string[0]; r["fromStart"] = true;
                return r;
            }
            string name = Path.GetFileName(path);
            long position;
            if (!long.TryParse(positionText, out position)) position = -1;
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                long length = fs.Length;
                bool fromStart = requestedFile != name || position < 0 || position > length;
                long startPos = fromStart ? Math.Max(0, length - 96 * 1024) : position;
                fs.Position = startPos;
                int toRead = (int)Math.Min(length - startPos, 1024 * 1024);
                var buf = new byte[toRead];
                int n = 0;
                while (n < toRead)
                {
                    int k = fs.Read(buf, n, toRead - n);
                    if (k <= 0) break;
                    n += k;
                }
                int lastLine = n > 0 ? Array.LastIndexOf(buf, (byte)10, n - 1) : -1;
                int start = 0;
                if (fromStart && startPos > 0 && n > 0)
                {
                    int first = Array.IndexOf(buf, (byte)10, 0, n);
                    start = first >= 0 ? first + 1 : n;
                }
                var lines = new List<string>();
                if (lastLine >= start)
                {
                    var text = Encoding.UTF8.GetString(buf, start, lastLine - start + 1);
                    foreach (var s in text.Split('\n'))
                    {
                        var t = s.TrimEnd('\r');
                        if (t.Length > 0) lines.Add(t);
                    }
                }
                if (fromStart && lines.Count > 400) lines = lines.GetRange(lines.Count - 400, 400);
                r["file"] = name;
                r["position"] = lastLine >= 0 ? startPos + lastLine + 1 : startPos;
                r["lines"] = lines;
                r["fromStart"] = fromStart;
            }
            return r;
        }

        // ---------------------------------------------------------------- Actions

        static Dictionary<string, object> StartServer()
        {
            lock (operationLock)
            {
                if (IsHostRunning()) return Result(true, T("Sunucu zaten çalışıyor.", "The server is already running."));
                if (IsAutoUpdateRunning())
                    return Result(true, T("Otomatik güncelleme sürüyor; sunucu bitince kendiliğinden açılır.", "An automatic update is running; the server starts by itself when it finishes."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (OrphanedServerCount() > 0)
                    return Result(false, T("Yönetim süreci olmadan çalışan bir sunucu var. ", "A server is running without the server manager. ") + StopShortcutName);
                // Only one edition runs at a time: both can use port 19132 (Bedrock, and the Java server with Geyser).
                if (CountServerProcesses(IsJava ? Path.Combine(BedrockRoot, "bedrock_server.exe") : JavaExe) > 0)
                    return Result(false, T("Diğer sürüm türünün sunucusu yönetim süreci olmadan çalışıyor. Bilgisayarı yeniden başlatın ya da Görev Yöneticisi'nden kapatın.",
                        "The other edition's server is running without the server manager. Restart the computer or end it in Task Manager."));
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürüyor; bitince başlatabilirsiniz.", "An update is running; you can start the server when it finishes."));
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince başlatabilirsiniz.", "A backup is being restored; you can start the server when it finishes."));
                if (IsJava && !IsJavaInstalled()) return Result(false, T("Java sunucusu kurulu değil; önce Java kartından kurun.", "The Java server is not installed; install it in the Java card first."));
                if (IsJava && !IsJavaEulaAccepted()) return Result(false, T("Minecraft EULA kabul edilmemiş; Java kartından kabul edin.", "The Minecraft EULA has not been accepted; accept it in the Java card."));
                if ((bool)ReadManagementSettings()["AutoUpdateEnabled"] && File.Exists(AutoUpdateScript))
                {
                    // auto-update.ps1 installs a newer stable version first (if there is one), then starts the server itself.
                    if (!autoUpdateStarter(" -Start")) return Result(false, T("Otomatik güncelleme başlatılamadı.", "The automatic update could not be started."));
                    var autoEnd = DateTime.UtcNow.AddSeconds(updateStartWaitSeconds * 2);
                    while (DateTime.UtcNow < autoEnd && !IsHostRunning() && !IsAutoUpdateRunning()) Thread.Sleep(200);
                    if (IsHostRunning()) return Result(true, T("Sunucu başlatılıyor; birkaç saniye içinde hazır olur.", "The server is starting; it will be ready in a few seconds."));
                    return Result(true, T("Önce güncellemeler denetleniyor; yeni sürüm varsa kurulur, sonra sunucu kendiliğinden açılır.",
                        "Checking for updates first; a newer version is installed if there is one, then the server starts by itself."));
                }
                using (StartHiddenPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + HostScript + "\"")) { }
                var end = DateTime.UtcNow.AddSeconds(20);
                while (DateTime.UtcNow < end)
                {
                    if (IsHostRunning()) return Result(true, T("Sunucu başlatılıyor; birkaç saniye içinde hazır olur.", "The server is starting; it will be ready in a few seconds."));
                    Thread.Sleep(200);
                }
                var error = ReadText(HostErrorFile);
                return Result(false, T("Sunucu başlatılamadı. Ayrıntılar konsolda.", "The server could not be started. See the console for details.")
                    + (string.IsNullOrWhiteSpace(error) ? "" : " " + error.Trim()));
            }
        }

        static Dictionary<string, object> StopServer()
        {
            lock (operationLock)
            {
                // auto-update.ps1 is checking or updating before a start: it must not start the server (or stops it right after starting
                // it: a stop command written while the new server starts up could be cleared by it).
                if (IsAutoUpdateRunning())
                {
                    try { File.WriteAllText(AutoUpdateCancelFile, DateTime.Now.ToString("s", CultureInfo.InvariantCulture)); }
                    catch (Exception e) { LogError(e); return Result(false, T("Bekleyen başlatma iptal edilemedi.", "The pending start could not be cancelled.")); }
                    if (!IsHostRunning())
                        return Result(true, T("Bekleyen başlatma iptal edildi; süren güncelleme güvenli biçimde tamamlanacak.", "The pending start was cancelled; the running update will finish safely."));
                }
                if (IsHostRunning())
                {
                    WriteCommandFile("__STOP__");
                    return Result(true, T("Kapatma isteği gönderildi. Bağlı oyuncu varsa 30 saniye önceden uyarılır; sonra dünya kaydedilir ve yedek alınır.",
                        "Stop request sent. Players who are online get a 30-second warning; then the world is saved and a backup is made."));
                }
                if (OrphanedServerCount() > 0)
                    return Result(false, T("Sunucu yönetim süreci olmadan çalışıyor; panelden düzgün kapatılamıyor. ",
                        "The server is running without the server manager, so the panel can't stop it cleanly. ") + StopShortcutName);
                bool statusExisted = File.Exists(StatusFile);
                // Did the previous session change the power settings (counts as yes if status.json cannot be read)?
                bool powerExisted = statusExisted && HasPowerChange(ReadStatus());
                bool playitExisted = PlayitProcessIds().Count > 0;
                if (statusExisted || playitExisted)
                {
                    // The previous session did not shut down cleanly: restore the power settings it changed and stop the leftover playit agent.
                    CleanUpOldSession(false);
                    if (IsHostRunning()) return Result(false, T("Sunucu bu arada başlatıldı; kapatmak için yeniden deneyin.", "The server was started in the meantime; try stopping it again."));
                    if (statusExisted && File.Exists(StatusFile))
                        return Result(false, (powerExisted
                            ? T("Güç ayarları geri yüklenemedi. ", "The power settings could not be restored. ")
                            : T("Önceki oturumdan kalan durum kaydı (status.json) silinemedi. ", "The leftover status file from the previous session (status.json) could not be removed. "))
                            + StopShortcutName);
                    if (playitExisted && PlayitProcessIds().Count > 0)
                        return Result(false, T("Arka planda kalan playit aracı (internetten katılım) kapatılamadı. ",
                            "The playit agent (online play) left running in the background could not be stopped. ") + StopShortcutName);
                    string message = null;
                    if (statusExisted)
                        message = powerExisted
                            ? T("Önceki oturumdan kalan güç ayarları eski haline döndürüldü.", "The power settings left over from the previous session were restored.")
                            : T("Önceki oturumdan kalan durum kaydı temizlendi.", "The leftover status from the previous session was cleared.");
                    if (playitExisted)
                        message = JoinPrefix(message, T("Arka planda kalan playit aracı (internetten katılım) kapatıldı.", "The playit agent (online play) left running in the background was stopped."));
                    return Result(true, message);
                }
                return Result(true, T("Sunucu zaten kapalı.", "The server is already stopped."));
            }
        }

        // According to status.json, did the server manager change the power plan or lid setting (is PreviousPlan or
        // PreviousLidAc recorded)? They are not written while ChangePowerPlan is off. If the record could not be read (null) it counts
        // as changed: the restore is tried in any case (common.ps1 Restore-PowerSettings).
        static bool HasPowerChange(Dictionary<string, object> status)
        {
            if (status == null) return true;
            return !string.IsNullOrEmpty(ValueText(status, "PreviousPlan")) || ValueOf(status, "PreviousLidAc") != null;
        }

        // ---- Leftovers from a previous session. If the server manager exited unexpectedly (e.g. Windows shut down while the server
        // was running), status.json remains, the power settings (High performance plan, lid setting) have not been restored and the playit agent
        // may still be running.

        static string lastCleanupStamp;   // status for which automatic cleanup was last tried (tried only once for the same status)

        // While the server manager and the server are not running, stops this install's leftover playit agent; if status.json is readable,
        // restores the power settings and deletes the file. Uses the common.ps1/internet.ps1 helpers through a hidden PowerShell
        // (waits at most 30 seconds); before each step it checks that the server manager has not started in the meantime, and if it has,
        // nothing is touched. automatic: cleanup the panel does by itself; if the user chose another power plan in the meantime
        // (the active plan is no longer High performance) the plan is not changed.
        // The power settings are only touched if status.json records a change made by the previous session (PreviousPlan or PreviousLidAc);
        // that change is undone even if ChangePowerPlan is now off. Without a record the power plan
        // and lid setting are neither read nor changed (the server manager never writes them while ChangePowerPlan is off).
        static void CleanUpOldSession(bool automatic)
        {
            var command = ". " + PsQuote(CommonScript) + "\n"
                + "try { . " + PsQuote(InternetScript) + " } catch { }\n"
                + "if ((Test-HostRunning) -or @(Get-ServerProcesses).Count -gt 0) { exit 0 }\n"
                + "if (@(Get-PlayitProcesses).Count -gt 0) {\n"
                + "  if (Get-Command -Name 'Stop-PlayitLeftovers' -CommandType Function -ErrorAction SilentlyContinue) { [void](Stop-PlayitLeftovers 5000) }\n"
                + "  else { Get-PlayitProcesses | Stop-Process -Force -ErrorAction SilentlyContinue }\n"
                + "}\n"
                + "$d = Read-Status\n"
                + "if ($d -and -not (Test-HostRunning)) {\n"
                + "  if ($d.PreviousPlan -or $null -ne $d.PreviousLidAc) {\n"
                + (automatic
                    ? "    $plan = $null\n"
                      + "    try { Initialize-PowerApi; $plan = [MinecraftServerPanel.PowerApi]::ActivePlan() } catch { }\n"
                      + "    if ($plan -ne $PlanHighPerformance) { try { $d.PreviousPlan = $null } catch { } }\n"
                    : "")
                + "    Restore-PowerSettings $d | Out-Null\n"
                + "  }\n"
                + "  if (-not (Test-HostRunning)) { Remove-Item -LiteralPath $StatusFile -Force }\n"
                + "}\n";
            using (var p = StartHiddenPowerShell(EncodeCommand(command)))
                if (!p.WaitForExit(30000))
                    LogError(T("Önceki oturumdan kalanlar 30 saniyede temizlenemedi.", "The leftovers from the previous session could not be cleaned up within 30 seconds."));
        }

        // At panel start and every 15 seconds (Watchdog): if the server manager and server are not running and a readable status.json or
        // this install's playit agent is left, CleanUpOldSession(true). Does not hold up user operations (if the operation lock is
        // held right now it waits for the next round) and tries once for the same status; if it fails, the warning in the panel and the "Stop Server"
        // shortcut remain.
        static void AutoCleanUpOldSession()
        {
            if (!Monitor.TryEnter(operationLock)) return;
            try
            {
                if (IsHostRunning()) { lastCleanupStamp = null; return; }
                var statusRecord = File.Exists(StatusFile) ? ReadStatus() : null;
                bool status = statusRecord != null;
                bool power = status && HasPowerChange(statusRecord);
                var playit = PlayitProcessIds();
                if (!status && playit.Count == 0) { lastCleanupStamp = null; return; }
                if (OrphanedServerCount() > 0) return;
                var stamp = FileStamp(StatusFile) + "|" + string.Join(",", playit);
                if (stamp == lastCleanupStamp) return;
                lastCleanupStamp = stamp;
                CleanUpOldSession(true);
                if (IsHostRunning()) return;
                var remaining = new List<string>();
                if (status && File.Exists(StatusFile))
                    remaining.Add(power ? T("güç ayarları geri yüklenemedi", "the power settings could not be restored")
                        : T("durum kaydı (status.json) silinemedi", "the status file (status.json) could not be removed"));
                if (playit.Count > 0 && PlayitProcessIds().Count > 0) remaining.Add(T("playit aracı kapatılamadı", "the playit agent could not be stopped"));
                LogError(remaining.Count == 0
                    ? T("Önceki oturumdan kalanlar temizlendi", "Cleaned up the leftovers from the previous session")
                        + (power ? T(" (güç ayarları eski haline döndürüldü)", " (power settings restored)") : "")
                        + (playit.Count > 0 ? T(" (playit aracı kapatıldı)", " (playit agent stopped)") : "") + "."
                    : T("Önceki oturumdan kalanlar temizlenemedi: ", "Could not clean up the leftovers from the previous session: ") + string.Join(", ", remaining) + ".");
            }
            finally { Monitor.Exit(operationLock); }
        }

        // Turning the allowlist on/off from the console (allowlist on/off; old name whitelist, also with execute ... run) goes through
        // the panel's own path: the setting is also written to server.properties, and the list cannot be turned off while online play is on.
        static readonly Regex AllowlistCommandPattern = new Regex(@"^(?:execute\b.*?\brun\s+)?(?:allowlist|whitelist)\s+(on|off)\b", RegexOptions.CultureInvariant);

        static Dictionary<string, object> RunCommand(string command)
        {
            command = (command ?? "").Trim();
            if (command.StartsWith("/")) command = command.Substring(1).Trim();
            if (command.Length == 0) return Result(false, T("Komut boş.", "The command is empty."));
            if (command.Length > 400 || command.IndexOfAny(new[] { '\r', '\n' }) >= 0)
                return Result(false, T("Komut tek satır ve en fazla 400 karakter olmalı.", "The command must be a single line of at most 400 characters."));
            if (command.StartsWith("__")) return Result(false, T("Bu komut kullanılamaz.", "This command can't be used."));
            var small = command.ToLowerInvariant();
            if (small == "stop" || small == "kapat") return StopServer();
            var allowlist = AllowlistCommandPattern.Match(small);
            if (allowlist.Success)
            {
                var g = new Dictionary<string, object>();
                g["on"] = allowlist.Groups[1].Value == "on";
                return EnableAllowlist(g);
            }
            if (!IsHostRunning()) return Result(false, ServerNotRunning);
            WriteCommandFile(command);
            return Result(true, T("Komut gönderildi.", "Command sent."));
        }

        static Dictionary<string, object> SendChatMessage(string text)
        {
            text = (text ?? "").Trim();
            if (text.Length == 0) return Result(false, T("Mesaj boş.", "The message is empty."));
            if (text.Length > 250) return Result(false, T("Mesaj en fazla 250 karakter olabilir.", "The message can be at most 250 characters long."));
            if (text.IndexOfAny(new[] { '\r', '\n' }) >= 0) return Result(false, T("Mesaj tek satır olmalı.", "The message must be a single line."));
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            var online = ArrayOf(ReadStatus(), "PlayerDetails");
            if (online == null || online.Length == 0) return Result(false, T("Şu an bağlı oyuncu yok; mesaj gönderilmedi.", "No players are online right now; the message was not sent."));
            if (IsJava) return JavaSendChatMessage(text);
            WriteCommandFile("tellraw @a {\"rawtext\":[{\"text\":\"" + JsonEscape("\u00a7e" + T("[Sunucu]", "[Server]") + "\u00a7f " + text) + "\"}]}");
            return Result(true, T("Mesaj tüm oyunculara gönderildi.", "Message sent to all players."));
        }

        static Dictionary<string, object> KickPlayer(string name)
        {
            if (IsJava) return JavaKickPlayer(name);
            if (string.IsNullOrWhiteSpace(name) || name.IndexOfAny(new[] { '"', '\\', '\r', '\n' }) >= 0) return Result(false, InvalidPlayerName);
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            WriteCommandFile("kick \"" + name + "\"");
            return Result(true, T(name + " sunucudan çıkarıldı. İsterse yeniden girebilir.", name + " was kicked from the server. They can rejoin if they want."));
        }

        // Name usable in quotes in commands: not empty; no ", \ or control characters (line breaks etc.).
        static bool IsCommandSafeName(string name)
        {
            return !string.IsNullOrWhiteSpace(name) && name.IndexOfAny(new[] { '"', '\\' }) < 0 && !name.Any(char.IsControl);
        }

        // Makes an online player an operator or removes operator status. The server records this in permissions.json.
        static Dictionary<string, object> SetOperator(Dictionary<string, object> g)
        {
            var name = (Str(g, "name") ?? "").Trim();
            bool? isOperator = ToBoolOrNull(ValueOf(g, "operator"));
            if (!IsCommandSafeName(name)) return Result(false, InvalidPlayerName);
            if (!isOperator.HasValue) return Result(false, InvalidRequest);
            if (IsJava) return JavaSetOperator(name, isOperator.Value);
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            string connectedName = null;
            var detail = ArrayOf(ReadStatus(), "PlayerDetails");
            if (detail != null)
                foreach (var o in detail)
                {
                    var a = Str(o as Dictionary<string, object>, "Name");
                    if (a != null && string.Equals(a, name, StringComparison.OrdinalIgnoreCase)) { connectedName = a; break; }
                }
            if (connectedName == null)
                return Result(false, T(name + " şu an sunucuda değil. Yetki yalnızca bağlı oyunculara verilebilir ya da alınabilir.",
                    name + " is not on the server right now. Operator status can only be given to or taken from players who are online."));
            if (!IsCommandSafeName(connectedName)) return Result(false, InvalidPlayerName);
            WriteCommandFile((isOperator.Value ? "op \"" : "deop \"") + connectedName + "\"");
            if (!isOperator.Value) return Result(true, T(connectedName + " artık yönetici değil.", connectedName + " is no longer an operator."));
            if (ReadProperty("allow-cheats") == "true")
                return Result(true, T(connectedName + " artık yönetici; oyunun içinden komut kullanabilir.", connectedName + " is now an operator and can use commands in the game."));
            return Result(true, T(connectedName + " artık yönetici. Oyunun içinden komut yazabilmesi için Sunucu ayarlarında 'Oyun içinden komut kullanılabilsin'i açıp sunucuyu yeniden başlatın.",
                connectedName + " is now an operator. To let them type commands in the game, turn on in-game commands (cheats) in the server settings and restart the server."));
        }

        static Dictionary<string, object> RequestPositions()
        {
            lock (sync)
            {
                if ((DateTime.UtcNow - lastPositionRequest).TotalSeconds < 2.5) return Result(true, "");
                lastPositionRequest = DateTime.UtcNow;
            }
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            WriteCommandFile("__POSITION__");
            return Result(true, "");
        }

        // GET /api/positions (phones too; /api/status carries the same positions): the newest sample for the live player dots on
        // the map, which the panel reads as often as the host samples (PositionSampleMs). POST /api/positions keeps the sampling
        // going while the player statistics are off.
        static Dictionary<string, object> GetLivePositions()
        {
            var r = new Dictionary<string, object>();
            var a = ReadManagementSettings();
            r["sampleMs"] = a["PositionSampleMs"];
            var list = new List<object>();
            string time = null;
            if (IsHostRunning())
                foreach (var kv in ReadPositions())
                {
                    var p = new Dictionary<string, object>(kv.Value);
                    time = Str(p, "time");
                    p.Remove("time");
                    p["name"] = kv.Key;
                    list.Add(p);
                }
            r["time"] = time;
            r["players"] = list;
            return r;
        }

        // ---------------------------------------------------------------- Worlds

        static bool IsValidFolderName(string name)
        {
            if (string.IsNullOrWhiteSpace(name) || name == "." || name == "..") return false;
            return name.IndexOfAny(Path.GetInvalidFileNameChars()) < 0;
        }

        static string FoldTurkishChars(string s)
        {
            var sb = new StringBuilder(s.Length);
            foreach (char c in s)
            {
                switch (c)
                {
                    case 'ç': sb.Append('c'); break;
                    case 'Ç': sb.Append('C'); break;
                    case 'ğ': sb.Append('g'); break;
                    case 'Ğ': sb.Append('G'); break;
                    case 'ı': sb.Append('i'); break;
                    case 'İ': sb.Append('I'); break;
                    case 'ö': sb.Append('o'); break;
                    case 'Ö': sb.Append('O'); break;
                    case 'ş': sb.Append('s'); break;
                    case 'Ş': sb.Append('S'); break;
                    case 'ü': sb.Append('u'); break;
                    case 'Ü': sb.Append('U'); break;
                    default: sb.Append(c); break;
                }
            }
            return sb.ToString();
        }

        static Dictionary<string, object> ReadWorldSettings()
        {
            return ReadJson(WorldSettingsFile) as Dictionary<string, object> ?? new Dictionary<string, object>();
        }

        // World settings to be changed and written back (or applied): UnreadableFileException if the file exists but cannot be read; so
        // an unreadable file is not overwritten with only the active world's settings (see ReadJsonObjectForUpdate).
        static Dictionary<string, object> ReadWorldSettingsForUpdate()
        {
            return ReadJsonObjectForUpdate(WorldSettingsFile);
        }

        // Game mode and difficulty are single values in server.properties; when switching worlds, each world's own settings are kept.
        static void StoreActiveWorldSettings(Dictionary<string, object> a)
        {
            var active = ReadProperty("level-name");
            if (string.IsNullOrEmpty(active)) return;
            var d = new Dictionary<string, object>();
            d["mode"] = ReadProperty("gamemode") ?? "survival";
            d["difficulty"] = ReadProperty("difficulty") ?? "easy";
            a[active] = d;
        }

        static Dictionary<string, object> GetWorlds()
        {
            var active = ReadProperty("level-name");
            var settings = ReadWorldSettings();
            var list = new List<object>();
            bool activeExists = false;
            if (Directory.Exists(WorldsDir))
            {
                var allDirs = new DirectoryInfo(WorldsDir).GetDirectories();
                var allNames = allDirs.Select(x => x.Name).ToList();
                foreach (var dir in allDirs.OrderBy(x => x.Name))
                {
                    if (IsJava && IsJavaDimensionOf(dir.Name, allNames)) continue;   // shown as part of its world
                    long size = 0;
                    DateTime last = dir.LastWriteTime;
                    try
                    {
                        foreach (var f in dir.EnumerateFiles("*", SearchOption.AllDirectories))
                        {
                            size += f.Length;
                            if (f.LastWriteTime > last) last = f.LastWriteTime;
                        }
                    }
                    catch { }
                    if (IsJava)
                        foreach (var dim in new[] { dir.Name + "_nether", dir.Name + "_the_end" })
                            try
                            {
                                var dimDir = new DirectoryInfo(Path.Combine(WorldsDir, dim));
                                if (!dimDir.Exists) continue;
                                foreach (var f in dimDir.EnumerateFiles("*", SearchOption.AllDirectories))
                                {
                                    size += f.Length;
                                    if (f.LastWriteTime > last) last = f.LastWriteTime;
                                }
                            }
                            catch { }
                    string visible = null;
                    try
                    {
                        var lt = Path.Combine(dir.FullName, "levelname.txt");
                        if (File.Exists(lt)) visible = File.ReadAllText(lt, Encoding.UTF8).Trim();
                    }
                    catch { }
                    var r = new Dictionary<string, object>();
                    r["folder"] = dir.Name;
                    r["name"] = string.IsNullOrEmpty(visible) ? dir.Name : visible;
                    r["sizeMB"] = Math.Round(size / 1048576.0, 1);
                    r["bytes"] = size;
                    r["lastChange"] = last.ToString("s");
                    bool thisActive = string.Equals(dir.Name, active, StringComparison.OrdinalIgnoreCase);
                    if (thisActive) activeExists = true;
                    r["active"] = thisActive;
                    object setting;
                    if (settings.TryGetValue(dir.Name, out setting)) r["setting"] = setting;
                    list.Add(r);
                }
            }
            var s = new Dictionary<string, object>();
            s["active"] = active;
            s["pendingNew"] = activeExists ? null : active;
            s["mode"] = ReadProperty("gamemode");
            s["difficulty"] = ReadProperty("difficulty");
            s["seed"] = ReadProperty("level-seed");
            s["edition"] = currentEdition;
            if (IsJava) s["levelType"] = ReadProperty("level-type");
            s["worlds"] = list;
            s["off"] = IsServerOff() && !IsUpdateRunning() && !IsMaintenanceRunning();
            return s;
        }

        static Dictionary<string, object> SelectWorld(string folder)
        {
            lock (operationLock)
            {
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince dünya değiştirebilirsiniz.", "A backup is being restored; you can switch worlds when it finishes."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (!IsServerOff() || IsUpdateRunning()) return Result(false, T("Dünya değiştirmek için önce sunucuyu kapatın.", "Stop the server before switching worlds."));
                // The given name is compared with the folders in the worlds folder and the folder's real name is written: names that Windows
                // resolves to another folder ("...", ". .", "World1." etc.) cannot be selected.
                DirectoryInfo found = null;
                if (IsValidFolderName(folder) && Directory.Exists(WorldsDir))
                {
                    var folders = new DirectoryInfo(WorldsDir).GetDirectories();
                    found = folders.FirstOrDefault(x => x.Name == folder)
                        ?? folders.FirstOrDefault(x => string.Equals(x.Name, folder, StringComparison.OrdinalIgnoreCase));
                }
                if (found == null) return Result(false, T("Dünya bulunamadı.", "World not found."));
                folder = found.Name;
                if (IsJava && IsJavaDimensionOf(folder, new DirectoryInfo(WorldsDir).GetDirectories().Select(x => x.Name)))
                    return Result(false, T("Bu klasör bir dünyanın Nether/End boyutu; dünyanın kendisini seçin.", "This folder is a world's Nether/End dimension; select the world itself."));
                // Windows ignores a trailing dot or space: a folder with such a name would open as a different folder in the server.
                if (folder.EndsWith(".") || folder.EndsWith(" "))
                    return Result(false, T("Bu dünyanın klasör adı nokta ya da boşlukla bittiği için seçilemez.", "This world can't be selected because its folder name ends with a dot or a space."));
                var a = ReadWorldSettingsForUpdate();
                StoreActiveWorldSettings(a);
                var changes = new Dictionary<string, string>();
                changes["level-name"] = folder;
                AddStoredWorldSettings(a, folder, changes);
                WriteProperties(changes);
                WriteWorldSettings(a);
                return Result(true, T("\"" + folder + "\" seçildi. Sunucuyu başlattığınızda bu dünya açılır.",
                    "\"" + folder + "\" selected. This world opens the next time you start the server."));
            }
        }

        // The world's game mode and difficulty saved in world-settings.json (if valid) are added to the server.properties changes.
        // The record name is looked up exactly first, then case-insensitively (like Windows folder names).
        static void AddStoredWorldSettings(Dictionary<string, object> a, string folder, Dictionary<string, string> changes)
        {
            var d = ValueOf(a, folder) as Dictionary<string, object>;
            if (d == null) return;
            var mode = Str(d, "mode");
            var difficulty = Str(d, "difficulty");
            if (GameModes.Contains(mode)) changes["gamemode"] = mode;
            if (Difficulties.Contains(difficulty)) changes["difficulty"] = difficulty;
        }

        static Dictionary<string, object> CreateWorld(Dictionary<string, object> g)
        {
            lock (operationLock)
            {
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince yeni dünya oluşturabilirsiniz.", "A backup is being restored; you can create a new world when it finishes."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (!IsServerOff() || IsUpdateRunning()) return Result(false, T("Yeni dünya için önce sunucuyu kapatın.", "Stop the server before creating a new world."));
                var name = Regex.Replace(FoldTurkishChars((Str(g, "name") ?? "").Trim()), @"\s+", " ");
                if (name.Length == 0 || name.Length > 40) return Result(false, T("Dünya adı 1 ile 40 karakter arasında olmalı.", "The world name must be 1 to 40 characters long."));
                if (!Regex.IsMatch(name, @"^[A-Za-z0-9 _\-]+$"))
                    return Result(false, T("Dünya adında yalnızca harf, rakam, boşluk, - ve _ kullanın.", "Use only letters, digits, spaces, - and _ in the world name."));
                if (Directory.Exists(Path.Combine(WorldsDir, name)))
                    return Result(false, T("Bu adda bir dünya zaten var; listeden seçebilirsiniz.", "A world with this name already exists; you can select it from the list."));
                string levelType = null;
                if (IsJava)
                {
                    if (name.EndsWith("_nether", StringComparison.OrdinalIgnoreCase) || name.EndsWith("_the_end", StringComparison.OrdinalIgnoreCase)
                        || Directory.Exists(Path.Combine(WorldsDir, name + "_nether")) || Directory.Exists(Path.Combine(WorldsDir, name + "_the_end")))
                        return Result(false, T("Bu ad Java dünyalarının boyut klasörleriyle karışır; başka bir ad seçin.", "This name clashes with the dimension folders of Java worlds; choose another name."));
                    levelType = Str(g, "levelType") ?? "minecraft:normal";
                    if (!JavaLevelTypes.Contains(levelType)) return Result(false, T("Geçersiz dünya türü.", "Invalid world type."));
                }
                var seed = (Str(g, "seed") ?? "").Trim();
                if (seed.Length > 40 || seed.IndexOfAny(new[] { '\r', '\n' }) >= 0)
                    return Result(false, T("Tohum en fazla 40 karakter olmalı.", "The seed can be at most 40 characters long."));
                var mode = Str(g, "mode") ?? "survival";
                var difficulty = Str(g, "difficulty") ?? "easy";
                if (!GameModes.Contains(mode) || !Difficulties.Contains(difficulty)) return Result(false, T("Geçersiz oyun modu ya da zorluk.", "Invalid game mode or difficulty."));
                var a = ReadWorldSettingsForUpdate();
                StoreActiveWorldSettings(a);
                var changes = new Dictionary<string, string>();
                changes["level-name"] = name;
                changes["level-seed"] = seed;
                changes["gamemode"] = mode;
                changes["difficulty"] = difficulty;
                if (levelType != null) changes["level-type"] = levelType;
                WriteProperties(changes);
                var d = new Dictionary<string, object>();
                d["mode"] = mode;
                d["difficulty"] = difficulty;
                a[name] = d;
                WriteWorldSettings(a);
                return Result(true, T("\"" + name + "\" hazır. Sunucuyu başlattığınızda bu dünya sıfırdan oluşturulur; eski dünyalar silinmez.",
                    "\"" + name + "\" is ready. The world is generated from scratch when you start the server; your other worlds are not deleted."));
            }
        }

        // ---------------------------------------------------------------- File transfers (.mcworld import/export)
        // Uploads are POSTs whose body is the file itself: ReadRequest does not read such a body; it is streamed to a temp file in
        // app\transfer only after Route has checked the address, the session (PIN) and the X-Panel / Origin rules. Every zip is checked
        // entry by entry before anything is extracted (no absolute paths, drive letters, "..", device names or duplicate names; a size
        // and entry-count limit), and every extracted path is checked again to be inside the new folder. Nothing existing is overwritten.

        static readonly string TransferDir = Path.Combine(AppDir, "transfer");     // temp files of uploads, exports and extractions
        const long WorldUploadLimit = 1024L * 1024 * 1024;                         // .mcworld upload: at most 1 GB
        const long WorldExtractLimit = 4L * 1024 * 1024 * 1024;                    // .mcworld contents: at most 4 GB uncompressed
        const int ZipEntryLimit = 100000;
        static readonly TimeSpan UploadTimeout = TimeSpan.FromMinutes(30);
        static readonly TimeSpan ExportLifetime = TimeSpan.FromMinutes(10);
        static readonly object transferLock = new object();                        // one import/export/pack change at a time
        static volatile string transferRunning;                                    // set while a transfer changes or reads world/pack files
        static readonly object exportLock = new object();
        static readonly Dictionary<string, ExportFile> exports = new Dictionary<string, ExportFile>(StringComparer.Ordinal);

        class ExportFile
        {
            public string Path;
            public string Name;
            public DateTime Expires;
        }

        static bool IsUploadPath(string path) { return path == "/api/world/import" || path == "/api/packs/upload" || path == "/api/backup/import"; }

        static string TransferBusy { get { return T("Başka bir dünya ya da paket işlemi sürüyor; bitince yeniden deneyin.", "Another world or pack operation is in progress; try again when it finishes."); } }

        // Expired exports and leftovers of interrupted transfers (older than 2 hours) are deleted.
        static void CleanTransferDir()
        {
            var now = DateTime.UtcNow;
            lock (exportLock)
                foreach (var k in exports.Where(x => x.Value.Expires < now).Select(x => x.Key).ToList())
                {
                    try { File.Delete(exports[k].Path); } catch { }
                    exports.Remove(k);
                }
            try
            {
                if (!Directory.Exists(TransferDir)) return;
                foreach (var f in new DirectoryInfo(TransferDir).GetFiles())
                    if (f.LastWriteTimeUtc < now.AddHours(-2)) try { f.Delete(); } catch { }
                foreach (var d in new DirectoryInfo(TransferDir).GetDirectories())
                    if (d.LastWriteTimeUtc < now.AddHours(-2)) try { d.Delete(true); } catch { }
            }
            catch { }
        }

        // Streams the upload's body to a new temp file; returns an error text (nothing kept) or null (path = the file).
        static string ReceiveUpload(Request i, long limit, out string path)
        {
            path = null;
            if (i.UploadLength <= 0 || i.Stream == null) return T("Dosya boş.", "The file is empty.");
            if (i.UploadLength > limit)
                return T("Dosya çok büyük (en fazla " + (limit / 1048576) + " MB).", "The file is too large (at most " + (limit / 1048576) + " MB).");
            try
            {
                var drive = new DriveInfo(Path.GetPathRoot(Path.GetFullPath(AppDir)));
                if (drive.AvailableFreeSpace < i.UploadLength * 3 + 200L * 1048576) return T("Diskte yeterli boş yer yok.", "Not enough free disk space.");
            }
            catch { }
            Directory.CreateDirectory(TransferDir);
            i.UploadRead = true;
            path = Path.Combine(TransferDir, "upload_" + Guid.NewGuid().ToString("N") + ".tmp");
            bool done = false;
            try
            {
                using (var fs = new FileStream(path, FileMode.CreateNew, FileAccess.Write))
                {
                    long left = i.UploadLength;
                    int first = (int)Math.Min(i.Body.Length, left);
                    fs.Write(i.Body, 0, first);
                    left -= first;
                    var b = new byte[81920];
                    var duration = Stopwatch.StartNew();
                    i.Stream.ReadTimeout = 60000;
                    while (left > 0)
                    {
                        if (duration.Elapsed > UploadTimeout) break;
                        int n = i.Stream.Read(b, 0, (int)Math.Min(b.Length, left));
                        if (n <= 0) break;
                        fs.Write(b, 0, n);
                        left -= n;
                        Interlocked.Exchange(ref lastRequestTicks, DateTime.UtcNow.Ticks);   // the panel does not exit by itself during a long upload
                    }
                    done = left == 0;
                }
            }
            catch (IOException) { }
            if (!done)
            {
                try { File.Delete(path); } catch { }
                path = null;
                return T("Yükleme yarıda kaldı; yeniden deneyin.", "The upload was interrupted; please try again.");
            }
            return null;
        }

        // Is the zip entry name safe to extract? Relative, '/' or '\' separated; no empty, "." or ".." parts, no drive letter or
        // ':' (alternate streams), no characters Windows does not allow, no part ending in a dot or space (Windows would drop it and
        // two names could point at the same file), no device names (CON, NUL, ...), at most 400 characters.
        internal static bool IsSafeEntryName(string name)
        {
            if (string.IsNullOrEmpty(name) || name.Length > 400) return false;
            var n = name.Replace('\\', '/');
            if (n.StartsWith("/") || n.IndexOf(':') >= 0) return false;
            if (n.EndsWith("/")) n = n.Substring(0, n.Length - 1);
            if (n.Length == 0) return false;
            foreach (var part in n.Split('/'))
            {
                if (part.Length == 0 || part == "." || part == ".." || part.EndsWith(".") || part.EndsWith(" ")) return false;
                if (part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0) return false;
                if (Regex.IsMatch(part, @"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)) return false;
            }
            return true;
        }

        static string ShowName(string s)
        {
            s = new string((s ?? "").Select(c => c < 32 ? '?' : c).ToArray());
            return s.Length > 80 ? s.Substring(0, 80) + "…" : s;
        }

        // Checks every entry of an uploaded zip before anything is extracted; returns an error text or null.
        internal static string CheckZip(ZipArchive zip, long maxTotal)
        {
            if (zip.Entries.Count == 0) return T("Dosya boş.", "The file is empty.");
            if (zip.Entries.Count > ZipEntryLimit) return T("Dosyada çok fazla öğe var.", "The file has too many entries.");
            long total = 0;
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var e in zip.Entries)
            {
                if (!IsSafeEntryName(e.FullName))
                    return T("Dosyada geçersiz ya da güvenli olmayan bir yol var: ", "The file contains an invalid or unsafe path: ") + ShowName(e.FullName);
                if (!seen.Add(e.FullName.Replace('\\', '/').TrimEnd('/')))
                    return T("Dosyada aynı adlı iki öğe var: ", "The file contains two entries with the same name: ") + ShowName(e.FullName);
                total += e.Length;
                if (e.Length < 0 || total > maxTotal)
                    return T("Dosyanın içeriği çok büyük (açılınca en fazla " + (maxTotal / 1048576) + " MB).", "The file's contents are too large (at most " + (maxTotal / 1048576) + " MB unpacked).");
            }
            return null;
        }

        // Extracts the entries below prefix ("" or "Folder/") into target (a folder that does not exist yet). Every destination is checked
        // to be inside target again, files are created new (never overwritten) and no entry may unpack to more bytes than it declares.
        internal static void ExtractZip(ZipArchive zip, string prefix, string target)
        {
            var root = Path.GetFullPath(target).TrimEnd('\\') + "\\";
            Directory.CreateDirectory(root);
            var b = new byte[81920];
            foreach (var e in zip.Entries)
            {
                var n = e.FullName.Replace('\\', '/');
                if (!n.StartsWith(prefix, StringComparison.Ordinal)) continue;
                var rel = n.Substring(prefix.Length);
                if (rel.Length == 0) continue;
                if (!IsSafeEntryName(rel)) throw new InvalidDataException("unsafe path");
                var dest = Path.GetFullPath(Path.Combine(root, rel.TrimEnd('/').Replace('/', '\\')));
                if (!dest.StartsWith(root, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("path outside the target folder");
                if (rel.EndsWith("/")) { Directory.CreateDirectory(dest); continue; }
                Directory.CreateDirectory(Path.GetDirectoryName(dest));
                long written = 0;
                using (var src = e.Open())
                using (var fs = new FileStream(dest, FileMode.CreateNew, FileAccess.Write))
                {
                    int r;
                    while ((r = src.Read(b, 0, b.Length)) > 0)
                    {
                        written += r;
                        if (written > e.Length) throw new InvalidDataException("entry larger than declared");
                        fs.Write(b, 0, r);
                    }
                }
            }
        }

        // Opens an uploaded file as a zip; null and an error text if it is not one.
        static ZipArchive OpenZip(string path, string what, out string error)
        {
            error = null;
            ZipArchive zip = null;
            try
            {
                zip = ZipFile.OpenRead(path);
                if (zip.Entries.Count >= 0) return zip;   // reads the whole table of contents now
            }
            catch (ArgumentException)
            {
                // .NET refuses some entry names (e.g. with control characters) while reading the table of contents.
                if (zip != null) zip.Dispose();
                error = T("Dosyada geçersiz ya da güvenli olmayan bir yol var.", "The file contains an invalid or unsafe path.");
                return null;
            }
            catch (Exception)
            {
                if (zip != null) zip.Dispose();
                error = T("Dosya geçerli bir " + what + " dosyası değil (zip olarak açılamadı).", "The file is not a valid " + what + " file (it could not be opened as a zip).");
                return null;
            }
            return zip;
        }

        static void DeleteQuietly(string path, bool folder)
        {
            if (path == null) return;
            try
            {
                if (folder) { if (Directory.Exists(path)) Directory.Delete(path, true); }
                else if (File.Exists(path)) File.Delete(path);
            }
            catch (Exception e) { LogError(e); }
        }

        // Folder name for a new world from a free text: Turkish letters folded, only letters, digits, spaces, - and _; at most 40
        // characters; a number is added if the name is taken ("Name-2", "Name-3", ...). Never an existing folder.
        static string NewWorldFolderName(string wanted)
        {
            var name = Regex.Replace(FoldTurkishChars(wanted ?? ""), @"[^A-Za-z0-9 _\-]", "");
            name = Regex.Replace(name, @"\s+", " ").Trim(' ', '-', '_');
            if (name.Length > 40) name = name.Substring(0, 40).TrimEnd(' ', '-', '_');
            if (name.Length == 0) name = "Imported world";
            var candidate = name;
            for (int n = 2; Directory.Exists(Path.Combine(WorldsDir, candidate)) || File.Exists(Path.Combine(WorldsDir, candidate)); n++)
            {
                if (n > 999) return null;
                candidate = name + "-" + n;
            }
            return candidate;
        }

        // level.dat at the top of the zip ("") or exactly one folder deep ("Folder/"); null if neither (or more than one such folder).
        internal static string FindWorldPrefix(ZipArchive zip)
        {
            var names = zip.Entries.Select(e => e.FullName.Replace('\\', '/')).ToList();
            if (names.Any(x => string.Equals(x, "level.dat", StringComparison.OrdinalIgnoreCase))) return "";
            var deeper = names.Where(x => { var p = x.Split('/'); return p.Length == 2 && string.Equals(p[1], "level.dat", StringComparison.OrdinalIgnoreCase); }).ToList();
            return deeper.Count == 1 ? deeper[0].Substring(0, deeper[0].Length - "level.dat".Length) : null;
        }

        // POST /api/world/import?activate=1&name=...: the body is the .mcworld file. The world goes into a new folder in bedrock\worlds
        // (never over an existing one). With activate=1 it is also selected for the next start - only while the server is stopped;
        // server.properties is copied to server.properties.bak first.
        static Dictionary<string, object> ImportWorld(Request i)
        {
            bool activate = i.Param("activate") == "1";
            if (!Monitor.TryEnter(transferLock)) return Result(false, TransferBusy);
            string upload = null, staging = null;
            try
            {
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince içe aktarabilirsiniz.", "A backup is being restored; you can import when it finishes."));
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürüyor; bitince içe aktarabilirsiniz.", "An update is running; you can import when it finishes."));
                if (activate && !IsServerOff())
                    return Result(false, T("Sunucu açıkken içe aktarılan dünya seçilemez. Önce sunucuyu kapatın ya da kutuyu işaretlemeden içe aktarın.",
                        "An imported world can't be selected while the server is running. Stop the server first, or import without ticking the box."));
                CleanTransferDir();
                var error = ReceiveUpload(i, WorldUploadLimit, out upload);
                if (error != null) return Result(false, error);
                transferRunning = "import";
                string folder;
                var zip = OpenZip(upload, ".mcworld", out error);
                if (zip == null) return Result(false, error);
                using (zip)
                {
                    error = CheckZip(zip, WorldExtractLimit);
                    if (error != null) return Result(false, error);
                    var prefix = FindWorldPrefix(zip);
                    if (prefix == null)
                        return Result(false, T("Bu bir Minecraft dünyası değil: level.dat dosyanın en üstünde ya da tek bir klasörün içinde olmalı.",
                            "This is not a Minecraft world: level.dat must be at the top of the file or inside a single folder."));
                    string wanted = i.Param("name");
                    if (string.IsNullOrWhiteSpace(wanted))
                    {
                        var lt = zip.Entries.FirstOrDefault(e => string.Equals(e.FullName.Replace('\\', '/'), prefix + "levelname.txt", StringComparison.OrdinalIgnoreCase));
                        if (lt != null && lt.Length <= 1024)
                            using (var sr = new StreamReader(lt.Open(), Encoding.UTF8, true)) wanted = sr.ReadToEnd().Trim();
                    }
                    if (string.IsNullOrWhiteSpace(wanted) && prefix.Length > 0) wanted = prefix.TrimEnd('/');
                    staging = Path.Combine(TransferDir, "world_" + Guid.NewGuid().ToString("N"));
                    ExtractZip(zip, prefix, staging);
                    lock (operationLock)
                    {
                        Directory.CreateDirectory(WorldsDir);
                        folder = NewWorldFolderName(wanted);
                        if (folder == null) return Result(false, T("Uygun bir klasör adı bulunamadı.", "No free folder name was found."));
                        Directory.Move(staging, Path.Combine(WorldsDir, folder));   // same drive: one step; fails instead of overwriting
                        staging = null;
                    }
                }
                transferRunning = null;   // the world is in place; selecting it below must not be blocked by this import
                var r = Result(true, T("\"" + folder + "\" içe aktarıldı.", "\"" + folder + "\" imported."));
                r["folder"] = folder;
                if (activate)
                {
                    lock (operationLock)
                    {
                        if (!IsServerOff() || IsUpdateRunning() || IsMaintenanceRunning())
                        {
                            r["message"] = (string)r["message"] + T(" Sunucu bu sırada başlatıldığı için seçilmedi; listeden seçebilirsiniz.", " It was not selected because the server was started meanwhile; you can select it from the list.");
                            return r;
                        }
                        if (File.Exists(PropertiesFile)) File.Copy(PropertiesFile, PropertiesFile + ".bak", true);
                        var s = SelectWorld(folder);
                        r["message"] = (string)r["message"] + " " + (string)s["message"];
                        r["selected"] = s["done"];
                    }
                }
                return r;
            }
            catch (InvalidDataException) { return Result(false, T("Dosya bozuk ya da güvenli değil; içe aktarılmadı.", "The file is damaged or unsafe; nothing was imported.")); }
            finally
            {
                transferRunning = null;
                DeleteQuietly(staging, true);
                DeleteQuietly(upload, false);
                Monitor.Exit(transferLock);
            }
        }

        // ---------------------------------------------------------------- Backup import ("Restore from a file…")
        // POST /api/backup/import?file=<original file name> (server computer only): the body is a panel backup (backup_<date>.zip, e.g.
        // downloaded from Google Drive or OneDrive). It is checked like every upload (CheckZip) and must have the layout New-Backup
        // writes (ValidateBackupZip, for the current server type); then it is moved into the backups folder under a backup_<date>.zip
        // name that keeps its original date (from the file name, else the newest entry in the zip). An existing file is never
        // overwritten: an identical one is reused, otherwise one second is added until the name is free. The usual restore
        // (/api/backup/restore) then works with it; restore.ps1 keeps it while restoring (-Keep), but like every backup it is
        // deleted by the 10-backup rule once 10 newer backups exist. Imported backups are never uploaded to the cloud again
        // (app\imported-backups.txt, read by Cloud.Uploader.NewestBackups).

        const long BackupUploadLimit = 4L * 1024 * 1024 * 1024;                   // backup upload: at most 4 GB
        const long BackupExtractLimit = 32L * 1024 * 1024 * 1024;                 // backup contents: at most 32 GB uncompressed
        static readonly string[] BedrockBackupFiles = { "server.properties", "allowlist.json", "permissions.json" };
        static readonly string[] JavaBackupFiles = { "server.properties", "whitelist.json", "ops.json", "banned-players.json", "banned-ips.json", "bukkit.yml", "spigot.yml" };
        static readonly Regex BackupTimeInName = new Regex(@"(?:backup|yedek)_([0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2})", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        const string BackupTimeFormat = "yyyy-MM-dd_HH-mm-ss";

        // Is this zip a backup of the panel for the given server type? Every entry must be one New-Backup writes: worlds/... (world
        // folders and files directly in the worlds folder such as Java's usercache.json), the server type's settings files, Java's
        // config/<name>.yml, or backup-info.json. At least one worlds/<world>/level.dat. The server type comes from the level.dat
        // files (Java: gzip, starts with 1F 8B; Bedrock: not compressed) and the settings files. Returns an error text or null;
        // newest = the newest entry time (DateTime.MinValue if none is usable).
        internal static string ValidateBackupZip(ZipArchive zip, bool java, out DateTime newest)
        {
            newest = DateTime.MinValue;
            bool bedrockSigns = false, javaSigns = false;
            var worlds = new List<string>();
            foreach (var e in zip.Entries)
            {
                var n = e.FullName.Replace('\\', '/');
                try
                {
                    var t = e.LastWriteTime.DateTime;
                    if (t > newest) newest = t;
                }
                catch { }
                var dir = n.EndsWith("/");
                var part = n.TrimEnd('/').Split('/');
                if (string.Equals(part[0], "worlds", StringComparison.OrdinalIgnoreCase) && (dir || part.Length >= 2))
                {
                    if (part.Length == 3 && !dir && string.Equals(part[2], "level.dat", StringComparison.OrdinalIgnoreCase) && IsRestorableWorldName(part[1]))
                    {
                        worlds.Add(part[1]);
                        var head = new byte[2];
                        int got = 0;
                        using (var s = e.Open())
                            while (got < 2) { int r = s.Read(head, got, 2 - got); if (r <= 0) break; got += r; }
                        if (got == 2 && head[0] == 0x1F && head[1] == 0x8B) javaSigns = true; else bedrockSigns = true;
                    }
                    continue;
                }
                if (part.Length == 1 && !dir)
                {
                    if (string.Equals(n, "backup-info.json", StringComparison.OrdinalIgnoreCase)) continue;
                    bool b = BedrockBackupFiles.Contains(n, StringComparer.OrdinalIgnoreCase), j = JavaBackupFiles.Contains(n, StringComparer.OrdinalIgnoreCase);
                    if (b || j)
                    {
                        if (b && !j) bedrockSigns = true;
                        if (j && !b) javaSigns = true;
                        continue;
                    }
                }
                if (string.Equals(part[0], "config", StringComparison.OrdinalIgnoreCase)
                    && (dir ? part.Length == 1 : part.Length == 2 && part[1].EndsWith(".yml", StringComparison.OrdinalIgnoreCase)))
                {
                    javaSigns = true;
                    continue;
                }
                return T("Bu bir panel yedeği değil (beklenmeyen dosya: " + ShowName(n) + ").", "This is not a panel backup (unexpected file: " + ShowName(n) + ").");
            }
            if (bedrockSigns && javaSigns)
                return T("Bu dosyada hem Bedrock hem Java sunucusu dosyaları var; panel yedeği değil.", "This file contains both Bedrock and Java server files; it is not a panel backup.");
            if (java ? bedrockSigns : javaSigns)
                return java ? T("Bu bir Bedrock sunucusu yedeği; Bedrock sunucusuna geçince geri yükleyebilirsiniz.", "This is a Bedrock server backup; switch to the Bedrock server to restore it.")
                    : T("Bu bir Java sunucusu yedeği; Java sunucusuna geçince geri yükleyebilirsiniz.", "This is a Java server backup; switch to the Java server to restore it.");
            if (java) worlds = worlds.Where(x => !IsJavaDimensionOf(x, worlds)).ToList();
            if (worlds.Count == 0)
                return T("Bu yedekte geri yüklenebilecek bir dünya yok (worlds/<dünya>/level.dat bulunamadı).", "This backup holds no world to restore (worlds/<world>/level.dat not found).");
            return null;
        }

        // The date for an imported backup's name: from its original file name (backup_<date>.zip, also "backup_<date> (1).zip" or an
        // old yedek_<date>.zip), else the newest entry in the zip; never in the future (then: now).
        internal static DateTime ImportedBackupTime(string fileName, DateTime newestEntry, DateTime now)
        {
            var m = BackupTimeInName.Match(fileName ?? "");
            DateTime t;
            if (m.Success && DateTime.TryParseExact(m.Groups[1].Value, BackupTimeFormat, CultureInfo.InvariantCulture, DateTimeStyles.None, out t) && t <= now)
                return t;
            if (newestEntry.Year >= 2000 && newestEntry <= now) return new DateTime(newestEntry.Year, newestEntry.Month, newestEntry.Day, newestEntry.Hour, newestEntry.Minute, newestEntry.Second);
            return new DateTime(now.Year, now.Month, now.Day, now.Hour, now.Minute, now.Second);
        }

        static bool SameFileContents(string a, string b)
        {
            if (new FileInfo(a).Length != new FileInfo(b).Length) return false;
            using (var h = System.Security.Cryptography.SHA256.Create())
            {
                byte[] x, y;
                using (var f = new FileStream(a, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete)) x = h.ComputeHash(f);
                using (var f = new FileStream(b, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete)) y = h.ComputeHash(f);
                return x.SequenceEqual(y);
            }
        }

        // app\imported-backups.txt: "<edition>/<name>" of the imported backups that still exist (the cloud upload skips them).
        static readonly string ImportedBackupsFile = Path.Combine(AppDir, MinecraftServerPanel.Cloud.Uploader.ImportedListFile);

        static void RememberImportedBackup(string name)
        {
            try
            {
                var lines = new List<string>();
                if (File.Exists(ImportedBackupsFile))
                    foreach (var l in File.ReadAllLines(ImportedBackupsFile, Encoding.UTF8))
                    {
                        var p = l.Trim().Split('/');
                        if (p.Length == 2 && (p[0] == "bedrock" || p[0] == "java") && File.Exists(Path.Combine(Path.Combine(Path.Combine(RootDir, p[0]), "backups"), p[1])) && !lines.Contains(l.Trim()))
                            lines.Add(l.Trim());
                    }
                var entry = currentEdition + "/" + name;
                if (!lines.Contains(entry)) lines.Add(entry);
                var temp = ImportedBackupsFile + ".tmp";
                File.WriteAllLines(temp, lines.ToArray(), new UTF8Encoding(false));
                if (File.Exists(ImportedBackupsFile)) File.Replace(temp, ImportedBackupsFile, null); else File.Move(temp, ImportedBackupsFile);
            }
            catch (Exception e) { LogError(e); }
        }

        static Dictionary<string, object> ImportBackup(Request i)
        {
            if (!Monitor.TryEnter(transferLock)) return Result(false, TransferBusy);
            string upload = null;
            try
            {
                if (IsMaintenanceRunning()) return Result(false, T("Bir geri yükleme sürüyor; bitince yeniden deneyin.", "A restore is running; try again when it finishes."));
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürüyor; bitince yeniden deneyin.", "An update is running; try again when it finishes."));
                CleanTransferDir();
                var error = ReceiveUpload(i, BackupUploadLimit, out upload);
                if (error != null) return Result(false, error);
                DateTime newestEntry;
                var zip = OpenZip(upload, T("yedek", "backup"), out error);
                if (zip == null) return Result(false, error);
                using (zip)
                {
                    error = CheckZip(zip, BackupExtractLimit);
                    if (error == null) error = ValidateBackupZip(zip, IsJava, out newestEntry);
                    else newestEntry = DateTime.MinValue;
                    if (error != null) return Result(false, error);
                }
                var time = ImportedBackupTime(i.Param("file"), newestEntry, DateTime.Now);
                string name = null;
                bool existing = false;
                lock (operationLock)
                {
                    Directory.CreateDirectory(BackupsDir);
                    for (int n = 0; n < 120 && name == null; n++)
                    {
                        var t = time.AddSeconds(n);
                        var candidate = "backup_" + t.ToString(BackupTimeFormat, CultureInfo.InvariantCulture) + ".zip";
                        var target = Path.Combine(BackupsDir, candidate);
                        if (File.Exists(target))
                        {
                            if (SameFileContents(target, upload)) { name = candidate; existing = true; time = t; }
                            continue;
                        }
                        File.Move(upload, target);   // same drive; never overwrites (a .zip.tmp name is never used: New-Backup deletes those)
                        upload = null;
                        File.SetLastWriteTime(target, t);   // the list shows the backup's original date
                        name = candidate;
                        time = t;
                    }
                }
                if (name == null) return Result(false, T("Uygun bir yedek adı bulunamadı.", "No free backup name was found."));
                if (!existing) RememberImportedBackup(name);
                var summary = GetBackupSummary(new FileInfo(Path.Combine(BackupsDir, name)));
                var r = Result(true, existing ? T("Bu yedek zaten listede.", "This backup is already in the list.") : T("Yedek listeye eklendi.", "The backup was added to the list."));
                r["name"] = name;
                r["date"] = time.ToString("s", CultureInfo.InvariantCulture);
                r["worlds"] = RestorableWorlds(summary);
                r["activeWorld"] = summary.ActiveWorld;
                r["existing"] = existing;
                return r;
            }
            catch (InvalidDataException) { return Result(false, T("Dosya bozuk ya da güvenli değil; eklenmedi.", "The file is damaged or unsafe; it was not added.")); }
            finally
            {
                DeleteQuietly(upload, false);
                Monitor.Exit(transferLock);
            }
        }

        // POST /api/world/export {folder}: packs the world folder into a .mcworld in app\transfer (server stopped: the files do not change
        // meanwhile) and returns a one-time token; GET /api/world/export/download?token=... sends it once (within 10 minutes) and deletes it.
        static Dictionary<string, object> PrepareWorldExport(string folder)
        {
            if (!Monitor.TryEnter(transferLock)) return Result(false, TransferBusy);
            string temp = null;
            try
            {
                if (IsMaintenanceRunning() || IsUpdateRunning() || !IsServerOff())
                    return Result(false, T("Dünyayı dışa aktarmak için önce sunucuyu kapatın.", "Stop the server before exporting a world."));
                DirectoryInfo found = null;
                if (IsValidFolderName(folder) && Directory.Exists(WorldsDir))
                {
                    var folders = new DirectoryInfo(WorldsDir).GetDirectories();
                    found = folders.FirstOrDefault(x => x.Name == folder) ?? folders.FirstOrDefault(x => string.Equals(x.Name, folder, StringComparison.OrdinalIgnoreCase));
                }
                if (found == null) return Result(false, T("Dünya bulunamadı.", "World not found."));
                if (!File.Exists(Path.Combine(found.FullName, "level.dat"))) return Result(false, T("Bu klasörde bir dünya yok (level.dat bulunamadı).", "This folder holds no world (level.dat not found)."));
                CleanTransferDir();
                Directory.CreateDirectory(TransferDir);
                transferRunning = "export";
                var token = Access.NewToken();
                var file = Path.Combine(TransferDir, "export_" + Guid.NewGuid().ToString("N") + ".mcworld");
                temp = file + ".tmp";
                var root = found.FullName.TrimEnd('\\') + "\\";
                using (var zip = ZipFile.Open(temp, ZipArchiveMode.Create))
                    foreach (var f in found.EnumerateFiles("*", SearchOption.AllDirectories))
                        zip.CreateEntryFromFile(f.FullName, f.FullName.Substring(root.Length).Replace('\\', '/'), CompressionLevel.Optimal);
                File.Move(temp, file);
                temp = null;
                var name = Regex.Replace(FoldTurkishChars(found.Name), @"[^A-Za-z0-9 _\-]", "_") + ".mcworld";
                lock (exportLock) exports[token] = new ExportFile { Path = file, Name = name, Expires = DateTime.UtcNow + ExportLifetime };
                var r = Result(true, T("Dünya hazır; indirme başlıyor.", "The world is ready; the download is starting."));
                r["token"] = token;
                r["fileName"] = name;
                r["bytes"] = new FileInfo(file).Length;
                return r;
            }
            finally
            {
                transferRunning = null;
                DeleteQuietly(temp, false);
                Monitor.Exit(transferLock);
            }
        }

        static Response DownloadExport(string token)
        {
            ExportFile f = null;
            lock (exportLock)
                if (token != null && exports.TryGetValue(token, out f)) exports.Remove(token);
            if (f == null || f.Expires < DateTime.UtcNow || !File.Exists(f.Path))
            {
                if (f != null) DeleteQuietly(f.Path, false);
                return TextResponse(404, T("İndirme bağlantısının süresi doldu; dünyayı yeniden dışa aktarın.", "The download link has expired; export the world again."));
            }
            var y = new Response();
            y.ContentType = "application/octet-stream";
            y.FilePath = f.Path;
            y.ExtraHeaders.Add("Content-Disposition: attachment; filename=\"" + f.Name + "\"");
            return y;
        }

        // ---------------------------------------------------------------- Resource and behavior packs (.mcpack / .mcaddon)
        // A pack is installed into bedrock\resource_packs or bedrock\behavior_packs in a new folder named msp_<name>_<uuid start> and
        // recorded in app\installed-packs.json; only folders recorded there are ever removed. It is enabled for a world by adding
        // { pack_id, version } to the world's world_resource_packs.json / world_behavior_packs.json (the file is copied to .bak first;
        // one entry per uuid). Changes only while the server is stopped.

        static readonly string ResourcePacksDir = Path.Combine(BedrockRoot, "resource_packs");
        static readonly string BehaviorPacksDir = Path.Combine(BedrockRoot, "behavior_packs");
        static readonly string InstalledPacksFile = Path.Combine(AppDir, "installed-packs.json");
        const long PackUploadLimit = 256L * 1024 * 1024;        // .mcpack / .mcaddon upload: at most 256 MB
        const long PackExtractLimit = 1024L * 1024 * 1024;      // contents: at most 1 GB uncompressed
        const int PackCountLimit = 20;                           // packs in one .mcaddon
        static readonly Regex PackUuidPattern = new Regex(@"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z");

        class PackInfo
        {
            public string Uuid;          // lower case
            public int[] Version;
            public string Type;          // "resource" or "behavior"
            public string Name;
            public ZipArchive Zip;       // where the pack's files are
            public string Prefix;        // "" or "Folder/" inside Zip
            public string Folder;        // installed folder name (msp_...)
        }

        static string PacksDirOf(string type) { return type == "behavior" ? BehaviorPacksDir : ResourcePacksDir; }
        static string WorldPacksFile(string world, string type)
        {
            return Path.Combine(WorldsDir, world, type == "behavior" ? "world_behavior_packs.json" : "world_resource_packs.json");
        }

        static string PacksStopFirst { get { return T("Paketleri değiştirmek için önce sunucuyu kapatın.", "Stop the server before changing packs."); } }

        // [1, 0, 0] or "1.0.0" -> three non-negative numbers; null if invalid.
        internal static int[] ParsePackVersion(object o)
        {
            var parts = new List<int>();
            var a = o as object[];
            var list = o as System.Collections.ArrayList;
            IEnumerable<object> items = a ?? (list != null ? list.Cast<object>() : null);
            if (items != null)
            {
                foreach (var x in items)
                {
                    if (!(x is int)) return null;
                    parts.Add((int)x);
                }
            }
            else
            {
                var s = o as string;
                if (s == null || !Regex.IsMatch(s, @"^[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}\z")) return null;
                parts.AddRange(s.Split('.').Select(int.Parse));
            }
            if (parts.Count != 3 || parts.Any(x => x < 0)) return null;
            return parts.ToArray();
        }

        // Reads and checks a manifest.json; returns an error text or null (p filled in).
        static string ParseManifest(string text, PackInfo p)
        {
            Dictionary<string, object> m = null;
            try { m = new JavaScriptSerializer().DeserializeObject(text) as Dictionary<string, object>; }
            catch { }
            if (m == null) return T("manifest.json okunamadı (geçersiz JSON).", "manifest.json could not be read (invalid JSON).");
            var header = ValueOf(m, "header") as Dictionary<string, object>;
            var uuid = Str(header, "uuid");
            if (header == null || uuid == null || !PackUuidPattern.IsMatch(uuid)) return T("manifest.json içinde geçerli bir uuid yok.", "manifest.json has no valid uuid.");
            var version = ParsePackVersion(ValueOf(header, "version"));
            if (version == null) return T("manifest.json içinde geçerli bir sürüm yok (örn. [1, 0, 0]).", "manifest.json has no valid version (e.g. [1, 0, 0]).");
            var modules = ArrayOf(m, "modules");
            bool resource = false, behavior = false, other = false;
            if (modules != null)
                foreach (var x in modules)
                {
                    var type = Str(x as Dictionary<string, object>, "type");
                    if (type == "resources") resource = true;
                    else if (type == "data" || type == "script" || type == "javascript" || type == "client_data") behavior = true;
                    else other = true;
                }
            if (resource == behavior || (other && !resource && !behavior))
                return T("Bu bir kaynak (resource) ya da davranış (behavior) paketi değil.", "This is not a resource pack or a behavior pack.");
            p.Uuid = uuid.ToLowerInvariant();
            p.Version = version;
            p.Type = resource ? "resource" : "behavior";
            var name = SingleLineName(Str(header, "name"));
            p.Name = name;
            return null;
        }

        static string SingleLineName(string s)
        {
            s = new string((s ?? "").Where(c => c >= 32).ToArray()).Trim();
            // A localization key such as "pack.name" says nothing to the user; the folder or file name is used instead.
            if (s.Length == 0 || s == "pack.name" || s.StartsWith("pack.") && !s.Contains(" ")) return null;
            return s.Length > 60 ? s.Substring(0, 60) : s;
        }

        // Pack roots in a zip: folders (depth 0..2) that hold manifest.json and are not inside another pack root.
        static List<string> FindPackPrefixes(ZipArchive zip)
        {
            var found = zip.Entries.Select(e => e.FullName.Replace('\\', '/'))
                .Where(n => n.Split('/').Length <= 3 && string.Equals(n.Split('/').Last(), "manifest.json", StringComparison.OrdinalIgnoreCase))
                .Select(n => n.Substring(0, n.Length - "manifest.json".Length))
                .OrderBy(n => n.Length).ToList();
            var roots = new List<string>();
            foreach (var f in found)
                if (!roots.Any(r => f.StartsWith(r, StringComparison.OrdinalIgnoreCase))) roots.Add(f);
            return roots;
        }

        static string ReadEntryText(ZipArchive zip, string name, int limit)
        {
            var e = zip.Entries.FirstOrDefault(x => string.Equals(x.FullName.Replace('\\', '/'), name, StringComparison.OrdinalIgnoreCase));
            if (e == null || e.Length > limit) return null;
            using (var sr = new StreamReader(e.Open(), Encoding.UTF8, true)) return sr.ReadToEnd();
        }

        // Collects the packs of an uploaded .mcpack / .mcaddon: pack folders in the zip and, one level deep, .mcpack/.zip files inside it
        // (written to temp files in work and checked the same way). Returns an error text or null.
        static string CollectPacks(ZipArchive zip, string work, string fileName, List<PackInfo> packs, List<ZipArchive> opened)
        {
            var error = CheckZip(zip, PackExtractLimit);
            if (error != null) return error;
            var sources = new List<KeyValuePair<ZipArchive, string>>();
            foreach (var prefix in FindPackPrefixes(zip)) sources.Add(new KeyValuePair<ZipArchive, string>(zip, prefix));
            int inner = 0;
            foreach (var e in zip.Entries)
            {
                var n = e.FullName.Replace('\\', '/');
                if (n.Split('/').Length > 2 || !(n.EndsWith(".mcpack", StringComparison.OrdinalIgnoreCase) || n.EndsWith(".zip", StringComparison.OrdinalIgnoreCase))) continue;
                if (sources.Any(s => s.Key == zip && n.StartsWith(s.Value, StringComparison.OrdinalIgnoreCase) && s.Value.Length > 0)) continue;   // a file inside a pack folder
                if (++inner > PackCountLimit) return T("Dosyada çok fazla paket var (en fazla " + PackCountLimit + ").", "The file holds too many packs (at most " + PackCountLimit + ").");
                Directory.CreateDirectory(work);
                var path = Path.Combine(work, "inner_" + inner + ".zip");
                long written = 0;
                using (var src = e.Open())
                using (var fs = new FileStream(path, FileMode.CreateNew, FileAccess.Write))
                {
                    var b = new byte[81920];
                    int r;
                    while ((r = src.Read(b, 0, b.Length)) > 0)
                    {
                        written += r;
                        if (written > e.Length) throw new InvalidDataException("entry larger than declared");
                        fs.Write(b, 0, r);
                    }
                }
                var z = OpenZip(path, ".mcpack", out error);
                if (z == null) return ShowName(n) + ": " + error;
                opened.Add(z);
                error = CheckZip(z, PackExtractLimit);
                if (error != null) return ShowName(n) + ": " + error;
                var roots = FindPackPrefixes(z).Where(x => x.Split('/').Length <= 2).ToList();
                if (roots.Count != 1) return T(ShowName(n) + " içinde manifest.json bulunamadı.", "No manifest.json found in " + ShowName(n) + ".");
                sources.Add(new KeyValuePair<ZipArchive, string>(z, roots[0]));
            }
            if (sources.Count == 0) return T("Dosyada manifest.json bulunamadı; bu bir Minecraft paketi değil.", "No manifest.json found in the file; this is not a Minecraft pack.");
            if (sources.Count > PackCountLimit) return T("Dosyada çok fazla paket var (en fazla " + PackCountLimit + ").", "The file holds too many packs (at most " + PackCountLimit + ").");
            foreach (var s in sources)
            {
                var text = ReadEntryText(s.Key, s.Value + "manifest.json", 1024 * 1024);
                var p = new PackInfo { Zip = s.Key, Prefix = s.Value };
                error = text == null ? T("manifest.json okunamadı.", "manifest.json could not be read.") : ParseManifest(text, p);
                if (error != null) return (s.Value.Length > 0 ? ShowName(s.Value.TrimEnd('/')) + ": " : "") + error;
                if (p.Name == null) p.Name = s.Value.Length > 0 ? s.Value.TrimEnd('/').Split('/').Last() : Path.GetFileNameWithoutExtension(fileName ?? "pack");
                if (packs.Any(x => x.Uuid == p.Uuid)) return T("Dosyada aynı uuid'ye sahip iki paket var.", "The file holds two packs with the same uuid.");
                packs.Add(p);
            }
            return null;
        }

        // installed-packs.json: { "Packs": [ { Uuid, Version, Type, Folder, Name, Installed } ] }
        static List<Dictionary<string, object>> ReadInstalledPacks(bool forUpdate)
        {
            var d = forUpdate ? ReadJsonObjectForUpdate(InstalledPacksFile) : (ReadJson(InstalledPacksFile) as Dictionary<string, object> ?? new Dictionary<string, object>());
            var list = new List<Dictionary<string, object>>();
            var a = ArrayOf(d, "Packs");
            if (a != null)
                foreach (var o in a)
                {
                    var x = o as Dictionary<string, object>;
                    var uuid = Str(x, "Uuid");
                    var folder = Str(x, "Folder");
                    var type = Str(x, "Type");
                    if (uuid == null || !PackUuidPattern.IsMatch(uuid) || folder == null || !folder.StartsWith("msp_") || !IsSafeEntryName(folder) || folder.Contains("/") || folder.Contains("\\")
                        || (type != "resource" && type != "behavior") || ParsePackVersion(ValueOf(x, "Version")) == null) continue;
                    list.Add(x);
                }
            return list;
        }

        static void WriteInstalledPacks(List<Dictionary<string, object>> list)
        {
            var d = new Dictionary<string, object>();
            d["Packs"] = list;
            var s = new JavaScriptSerializer();
            WriteTextWithRetry(InstalledPacksFile, AsciiJson(s.Serialize(d)));
        }

        // uuids of the packs that are in a packs folder (top-level folders with a manifest.json), whoever put them there.
        static HashSet<string> PresentPackUuids(string dir)
        {
            var set = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (!Directory.Exists(dir)) return set;
            foreach (var d in new DirectoryInfo(dir).GetDirectories())
            {
                var m = Path.Combine(d.FullName, "manifest.json");
                if (!File.Exists(m)) continue;
                var p = new PackInfo();
                var text = ReadText(m);
                if (text != null && ParseManifest(text, p) == null) set.Add(p.Uuid);
            }
            return set;
        }

        // The world's pack list (world_resource_packs.json / world_behavior_packs.json); empty if missing; null if it exists but is not
        // a valid list (it is then never overwritten).
        static List<object> ReadWorldPacks(string path)
        {
            var text = ReadText(path);
            if (text == null) return File.Exists(path) ? null : new List<object>();
            if (string.IsNullOrWhiteSpace(text)) return new List<object>();
            try
            {
                var a = new JavaScriptSerializer().DeserializeObject(text) as object[];
                return a == null ? null : a.ToList();
            }
            catch { return null; }
        }

        static string EntryPackId(object o) { var s = Str(o as Dictionary<string, object>, "pack_id"); return s == null ? null : s.ToLowerInvariant(); }

        // Adds (version != null) or removes the pack in one world's list; the old file is copied to <name>.bak first. Returns an error text or null.
        static string SetWorldPack(string world, string type, string uuid, int[] version)
        {
            var path = WorldPacksFile(world, type);
            var list = ReadWorldPacks(path);
            if (list == null) return T(Path.GetFileName(path) + " geçersiz; değiştirilmedi.", Path.GetFileName(path) + " is not valid; it was not changed.");
            var kept = list.Where(o => EntryPackId(o) != uuid).ToList();
            if (version != null)
            {
                var e = new Dictionary<string, object>();
                e["pack_id"] = uuid;
                e["version"] = version;
                kept.Add(e);
            }
            if (version == null && kept.Count == list.Count) return null;   // not in the list: nothing to write
            if (File.Exists(path)) File.Copy(path, path + ".bak", true);
            WriteTextWithRetry(path, new JavaScriptSerializer().Serialize(kept));
            return null;
        }

        static DirectoryInfo FindWorldFolder(string folder)
        {
            if (!IsValidFolderName(folder) || !Directory.Exists(WorldsDir)) return null;
            var folders = new DirectoryInfo(WorldsDir).GetDirectories();
            return folders.FirstOrDefault(x => x.Name == folder) ?? folders.FirstOrDefault(x => string.Equals(x.Name, folder, StringComparison.OrdinalIgnoreCase));
        }

        static bool CanChangePacks(out string error)
        {
            error = null;
            if (IsMaintenanceRunning()) error = T("Yedek geri yükleniyor; bitince yeniden deneyin.", "A backup is being restored; try again when it finishes.");
            else if (IsUpdateRunning() || !IsServerOff()) error = PacksStopFirst;
            return error == null;
        }

        // GET /api/packs?world=<folder>: the packs installed from the panel and whether each is on in the world (default: the selected world),
        // plus packs that are on in the world but were not installed from the panel (read-only).
        static Dictionary<string, object> GetPacks(string world)
        {
            if (string.IsNullOrEmpty(world)) world = ReadProperty("level-name");
            var found = FindWorldFolder(world);
            var r = new Dictionary<string, object>();
            r["world"] = found != null ? found.Name : world;
            r["worldExists"] = found != null;
            r["off"] = IsServerOff() && !IsUpdateRunning() && !IsMaintenanceRunning();
            r["texturepackRequired"] = ReadProperty("texturepack-required") == "true";
            var on = new Dictionary<string, HashSet<string>>();
            foreach (var type in new[] { "resource", "behavior" })
            {
                var list = found != null ? ReadWorldPacks(WorldPacksFile(found.Name, type)) : null;
                on[type] = new HashSet<string>((list ?? new List<object>()).Select(EntryPackId).Where(x => x != null));
            }
            var packs = new List<object>();
            var known = new HashSet<string>();
            foreach (var x in ReadInstalledPacks(false))
            {
                var uuid = Str(x, "Uuid").ToLowerInvariant();
                var type = Str(x, "Type");
                known.Add(type + ":" + uuid);
                var p = new Dictionary<string, object>();
                p["uuid"] = uuid;
                p["type"] = type;
                p["name"] = Str(x, "Name") ?? Str(x, "Folder");
                p["version"] = string.Join(".", ParsePackVersion(ValueOf(x, "Version")));
                p["folder"] = Str(x, "Folder");
                p["enabled"] = on[type].Contains(uuid);
                packs.Add(p);
            }
            var others = new List<object>();
            foreach (var kv in on)
                foreach (var uuid in kv.Value)
                    if (!known.Contains(kv.Key + ":" + uuid))
                    {
                        var o = new Dictionary<string, object>();
                        o["uuid"] = uuid;
                        o["type"] = kv.Key;
                        others.Add(o);
                    }
            r["packs"] = packs;
            r["others"] = others;
            return r;
        }

        // POST /api/packs/upload?file=<name>: the body is the .mcpack / .mcaddon file. Every pack in it is checked first (all or nothing),
        // then installed into a new folder and turned on for the selected world (if that world exists already).
        static Dictionary<string, object> UploadPacks(Request i)
        {
            if (!Monitor.TryEnter(transferLock)) return Result(false, TransferBusy);
            string upload = null, work = null;
            var opened = new List<ZipArchive>();
            var staged = new List<string>();
            try
            {
                string error;
                if (!CanChangePacks(out error)) return Result(false, error);
                CleanTransferDir();
                error = ReceiveUpload(i, PackUploadLimit, out upload);
                if (error != null) return Result(false, error);
                transferRunning = "packs";
                var zip = OpenZip(upload, ".mcpack / .mcaddon", out error);
                if (zip == null) return Result(false, error);
                opened.Add(zip);
                work = Path.Combine(TransferDir, "packs_" + Guid.NewGuid().ToString("N"));
                var packs = new List<PackInfo>();
                error = CollectPacks(zip, work, i.Param("file"), packs, opened);
                if (error != null) return Result(false, error);
                lock (operationLock)
                {
                    if (!CanChangePacks(out error)) return Result(false, error);
                    var installed = ReadInstalledPacks(true);
                    var toInstall = new List<PackInfo>();
                    var already = new List<PackInfo>();
                    foreach (var p in packs)
                    {
                        var same = installed.FirstOrDefault(x => string.Equals(Str(x, "Uuid"), p.Uuid, StringComparison.OrdinalIgnoreCase));
                        if (same != null)
                        {
                            if (Str(same, "Type") == p.Type && ParsePackVersion(ValueOf(same, "Version")).SequenceEqual(p.Version)) { already.Add(p); continue; }
                            return Result(false, T("\"" + p.Name + "\" başka bir sürümle zaten kurulu; önce onu kaldırın.", "\"" + p.Name + "\" is already installed with another version; remove it first."));
                        }
                        if (PresentPackUuids(ResourcePacksDir).Contains(p.Uuid) || PresentPackUuids(BehaviorPacksDir).Contains(p.Uuid))
                            return Result(false, T("\"" + p.Name + "\" ile aynı uuid'ye sahip bir paket sunucu klasöründe zaten var (panelden kurulmamış); değiştirilmedi.",
                                "A pack with the same uuid as \"" + p.Name + "\" is already in the server's folder (not installed from the panel); nothing was changed."));
                        toInstall.Add(p);
                    }
                    // Extract everything first (staging in app\transfer), then move each folder into place.
                    foreach (var p in toInstall)
                    {
                        var stage = Path.Combine(work, "stage_" + p.Uuid);
                        ExtractZip(p.Zip, p.Prefix, stage);
                        staged.Add(stage);
                    }
                    var names = new List<string>();
                    for (int k = 0; k < toInstall.Count; k++)
                    {
                        var p = toInstall[k];
                        var dir = PacksDirOf(p.Type);
                        Directory.CreateDirectory(dir);
                        var baseName = Regex.Replace(FoldTurkishChars(p.Name), @"[^A-Za-z0-9_\-]+", "_").Trim('_');
                        if (baseName.Length > 32) baseName = baseName.Substring(0, 32).Trim('_');
                        var folder = "msp_" + (baseName.Length > 0 ? baseName + "_" : "") + p.Uuid.Substring(0, 8);
                        var candidate = folder;
                        for (int n = 2; Directory.Exists(Path.Combine(dir, candidate)) || File.Exists(Path.Combine(dir, candidate)); n++) candidate = folder + "-" + n;
                        Directory.Move(staged[k], Path.Combine(dir, candidate));
                        p.Folder = candidate;
                        var e = new Dictionary<string, object>();
                        e["Uuid"] = p.Uuid;
                        e["Version"] = p.Version;
                        e["Type"] = p.Type;
                        e["Folder"] = candidate;
                        e["Name"] = p.Name;
                        e["Installed"] = DateTime.Now.ToString("s");
                        installed.Add(e);
                        WriteInstalledPacks(installed);   // written after every folder, so no installed folder is ever unrecorded
                        names.Add(p.Name);
                    }
                    // Turn every pack of the file on for the selected world (if it exists already).
                    var world = FindWorldFolder(ReadProperty("level-name"));
                    var problems = new List<string>();
                    if (world != null)
                        foreach (var p in packs)
                        {
                            var e = SetWorldPack(world.Name, p.Type, p.Uuid, p.Version);
                            if (e != null && !problems.Contains(e)) problems.Add(e);
                        }
                    var message = names.Count > 0
                        ? T("Kuruldu: " + string.Join(", ", names) + ".", "Installed: " + string.Join(", ", names) + ".")
                        : T("Paket zaten kurulu.", "The pack is already installed.");
                    if (world != null && problems.Count == 0) message += T(" \"" + world.Name + "\" dünyasında açıldı.", " Turned on for the world \"" + world.Name + "\".");
                    else if (world == null) message += T(" Seçili dünya henüz oluşturulmadığı için açılmadı; sunucu bir kez açılıp kapandıktan sonra açabilirsiniz.",
                        " Not turned on yet because the selected world has not been created; you can turn it on after the server has started once.");
                    else message += " " + string.Join(" ", problems);
                    var r = Result(true, message);
                    r["installed"] = names.Count;
                    r["already"] = already.Count;
                    return r;
                }
            }
            catch (InvalidDataException) { return Result(false, T("Dosya bozuk ya da güvenli değil; hiçbir şey kurulmadı.", "The file is damaged or unsafe; nothing was installed.")); }
            finally
            {
                transferRunning = null;
                foreach (var z in opened) try { z.Dispose(); } catch { }
                DeleteQuietly(work, true);
                DeleteQuietly(upload, false);
                Monitor.Exit(transferLock);
            }
        }

        static Dictionary<string, object> FindInstalledPack(List<Dictionary<string, object>> list, string uuid)
        {
            if (uuid == null || !PackUuidPattern.IsMatch(uuid)) return null;
            return list.FirstOrDefault(x => string.Equals(Str(x, "Uuid"), uuid, StringComparison.OrdinalIgnoreCase));
        }

        // POST /api/packs/enable { uuid, world, enabled }
        static Dictionary<string, object> EnablePack(Dictionary<string, object> g)
        {
            bool? on = ToBoolOrNull(ValueOf(g, "enabled"));
            if (!on.HasValue) return Result(false, InvalidRequest);
            if (!Monitor.TryEnter(transferLock)) return Result(false, TransferBusy);
            try
            {
                lock (operationLock)
                {
                    string error;
                    if (!CanChangePacks(out error)) return Result(false, error);
                    var p = FindInstalledPack(ReadInstalledPacks(false), Str(g, "uuid"));
                    if (p == null) return Result(false, T("Paket bulunamadı.", "Pack not found."));
                    var world = FindWorldFolder(Str(g, "world"));
                    if (world == null) return Result(false, T("Dünya bulunamadı.", "World not found."));
                    error = SetWorldPack(world.Name, Str(p, "Type"), Str(p, "Uuid").ToLowerInvariant(), on.Value ? ParsePackVersion(ValueOf(p, "Version")) : null);
                    if (error != null) return Result(false, error);
                    return Result(true, on.Value ? T("Paket açıldı.", "Pack turned on.") : T("Paket kapatıldı.", "Pack turned off."));
                }
            }
            finally { Monitor.Exit(transferLock); }
        }

        // POST /api/packs/remove { uuid }: turned off in every world first, then only the folder recorded at install time is deleted
        // (it must still be a msp_ folder directly in the packs folder whose manifest has the same uuid).
        static Dictionary<string, object> RemovePack(Dictionary<string, object> g)
        {
            if (!Monitor.TryEnter(transferLock)) return Result(false, TransferBusy);
            try
            {
                lock (operationLock)
                {
                    string error;
                    if (!CanChangePacks(out error)) return Result(false, error);
                    var list = ReadInstalledPacks(true);
                    var p = FindInstalledPack(list, Str(g, "uuid"));
                    if (p == null) return Result(false, T("Paket bulunamadı.", "Pack not found."));
                    var uuid = Str(p, "Uuid").ToLowerInvariant();
                    var type = Str(p, "Type");
                    if (Directory.Exists(WorldsDir))
                        foreach (var w in new DirectoryInfo(WorldsDir).GetDirectories())
                        {
                            error = SetWorldPack(w.Name, type, uuid, null);
                            if (error != null) return Result(false, T("\"" + w.Name + "\" dünyasında: ", "In the world \"" + w.Name + "\": ") + error);
                        }
                    var dir = PacksDirOf(type);
                    var folder = Path.Combine(dir, Str(p, "Folder"));
                    if (Directory.Exists(folder) && IsUnder(folder, dir))
                    {
                        var check = new PackInfo();
                        var text = ReadText(Path.Combine(folder, "manifest.json"));
                        if (text == null || ParseManifest(text, check) != null || check.Uuid != uuid)
                            return Result(false, T("Paket klasörü değişmiş (manifest.json uyuşmuyor); silinmedi. Klasör: ", "The pack folder has changed (manifest.json does not match); it was not deleted. Folder: ") + Str(p, "Folder"));
                        Directory.Delete(folder, true);
                    }
                    list.Remove(p);
                    WriteInstalledPacks(list);
                    return Result(true, T("Paket kaldırıldı.", "Pack removed."));
                }
            }
            finally { Monitor.Exit(transferLock); }
        }

        // ---------------------------------------------------------------- Server settings and game rules

        static readonly string[] PropertyKeys = {
            "server-name", "gamemode", "difficulty", "force-gamemode", "allow-cheats", "max-players",
            "view-distance", "tick-distance", "player-idle-timeout", "default-player-permission-level"
        };
        static readonly string[] PermissionLevels = { "visitor", "member", "operator" };
        // Java server.properties keys the panel edits (pvp only if the file has it). Bedrock-only keys answer "Not available".
        static readonly string[] JavaPropertyKeys = {
            "motd", "gamemode", "difficulty", "force-gamemode", "max-players", "view-distance", "simulation-distance",
            "player-idle-timeout", "spawn-protection", "allow-flight", "pvp"
        };
        // world-settings.json (app\java\ for the Java server: the folder is created when needed).
        static void WriteWorldSettings(object a)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(WorldSettingsFile));
            WriteJson(WorldSettingsFile, a);
        }

        static string NotForJava { get { return T("Java sunucusunda yok.", "Not available for the Java server."); } }

        static string ValidateJavaProperty(string k, ref string v)
        {
            switch (k)
            {
                case "motd":
                    v = Regex.Replace(v, @"\s+", " ");
                    if (v.Length > 59) return T("Sunucu açıklaması en fazla 59 karakter olabilir.", "The server description can be at most 59 characters long.");
                    if (v.Any(ch => char.IsControl(ch) || ch == '\\' || ch == (char)0xA7))
                        return T("Sunucu açıklamasında özel karakter (\\, renk kodu) kullanılamaz.", "The server description can't contain special characters (\\, colour codes).");
                    v = PropertiesEscape(v);
                    return null;
                case "gamemode": return GameModes.Contains(v) ? null : T("Geçersiz oyun modu.", "Invalid game mode.");
                case "difficulty": return Difficulties.Contains(v) ? null : T("Geçersiz zorluk.", "Invalid difficulty.");
                case "pvp":
                    if (ReadProperty("pvp") == null) return NotForJava;
                    return v == "true" || v == "false" ? null : InvalidValue;
                case "force-gamemode":
                case "allow-flight": return v == "true" || v == "false" ? null : InvalidValue;
                case "max-players": return CheckIntRange(ref v, 1, 30, T("En fazla oyuncu", "Max players"));
                case "view-distance": return CheckIntRange(ref v, 3, 32, T("Görüş mesafesi", "View distance"));
                case "simulation-distance": return CheckIntRange(ref v, 3, 32, T("Simülasyon mesafesi", "Simulation distance"));
                case "player-idle-timeout": return CheckIntRange(ref v, 0, 1440, T("Boşta kalma süresi", "Idle timeout"));
                case "spawn-protection": return CheckIntRange(ref v, 0, 64, T("Doğma noktası koruması", "Spawn protection"));
            }
            if (PropertyKeys.Contains(k)) return NotForJava;
            return ReadOnlySetting(k);
        }

        // Java .properties value: characters outside printable ASCII as \uXXXX (the same as java.ps1 ConvertTo-PropertiesValue).
        static string PropertiesEscape(string s)
        {
            var sb = new StringBuilder();
            foreach (char ch in s)
            {
                if (ch < 32 || ch > 126) sb.Append('\\').Append('u').Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.ToString();
        }

        // Reads a Java .properties value (\uXXXX, \n, \t, \r, \f; any other escaped character stands for itself).
        static string PropertiesUnescape(string s)
        {
            if (s == null || s.IndexOf('\\') < 0) return s;
            var sb = new StringBuilder();
            for (int i = 0; i < s.Length; i++)
            {
                char ch = s[i];
                if (ch != '\\' || i + 1 >= s.Length) { sb.Append(ch); continue; }
                char n = s[++i];
                int code;
                if (n == 'u' && i + 4 < s.Length && int.TryParse(s.Substring(i + 1, 4), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out code))
                {
                    sb.Append((char)code);
                    i += 4;
                }
                else if (n == 'n') sb.Append('\n');
                else if (n == 't') sb.Append('\t');
                else if (n == 'r') sb.Append('\r');
                else if (n == 'f') sb.Append('\f');
                else sb.Append(n);
            }
            return sb.ToString();
        }

        static readonly object gameRulesLock = new object();

        static Dictionary<string, object> GetProperties()
        {
            var d = new Dictionary<string, object>();
            foreach (var k in IsJava ? JavaPropertyKeys : PropertyKeys)
            {
                var v = ReadProperty(k);
                if (IsJava && k == "pvp" && v == null) continue;   // newer Paper versions have no pvp key: not shown
                d[k] = IsJava && k == "motd" ? PropertiesUnescape(v) : v;
            }
            var r = new Dictionary<string, object>();
            r["values"] = d;
            r["edition"] = currentEdition;
            r["running"] = IsServerReady();
            return r;
        }

        static string CheckIntRange(ref string v, int min, int max, string name)
        {
            int n;
            if (!int.TryParse(v, NumberStyles.None, CultureInfo.InvariantCulture, out n) || n < min || n > max)
                return T(name + " " + min + " ile " + max + " arasında olmalı.", name + " must be between " + min + " and " + max + ".");
            v = n.ToString(CultureInfo.InvariantCulture);
            return null;
        }

        // Returns an error text if invalid; if valid, returns null and v holds the cleaned value.
        static string ValidateProperty(string k, ref string v)
        {
            v = (v ?? "").Trim();
            if (IsJava) return ValidateJavaProperty(k, ref v);
            switch (k)
            {
                case "server-name":
                    v = Regex.Replace(v, @"\s+", " ");
                    if (v.Length == 0 || v.Length > 50) return T("Sunucu adı 1 ile 50 karakter arasında olmalı.", "The server name must be 1 to 50 characters long.");
                    if (v.IndexOf(';') >= 0 || v.Any(char.IsControl)) return T("Sunucu adında ; kullanılamaz.", "The server name can't contain ;.");
                    return null;
                case "gamemode": return GameModes.Contains(v) ? null : T("Geçersiz oyun modu.", "Invalid game mode.");
                case "difficulty": return Difficulties.Contains(v) ? null : T("Geçersiz zorluk.", "Invalid difficulty.");
                case "force-gamemode":
                case "allow-cheats": return v == "true" || v == "false" ? null : InvalidValue;
                case "default-player-permission-level": return PermissionLevels.Contains(v) ? null : T("Geçersiz yetki seviyesi.", "Invalid permission level.");
                case "max-players": return CheckIntRange(ref v, 1, 30, T("En fazla oyuncu", "Max players"));
                case "view-distance": return CheckIntRange(ref v, 5, 32, T("Görüş mesafesi", "View distance"));
                case "tick-distance": return CheckIntRange(ref v, 4, 12, T("Simülasyon mesafesi", "Simulation distance"));
                case "player-idle-timeout": return CheckIntRange(ref v, 0, 1440, T("Boşta kalma süresi", "Idle timeout"));
            }
            return ReadOnlySetting(k);
        }

        static Dictionary<string, object> SaveProperties(Dictionary<string, object> g)
        {
            lock (operationLock)
            {
                object o = null;
                if (g != null) g.TryGetValue("values", out o);
                var incoming = o as Dictionary<string, object>;
                if (incoming == null || incoming.Count == 0) return Result(false, NoChanges);
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürerken ayar değiştirilemez.", "Settings can't be changed while an update is running."));
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yüklenirken ayar değiştirilemez.", "Settings can't be changed while a backup is being restored."));
                var changes = new Dictionary<string, string>();
                foreach (var kv in incoming)
                {
                    string v = kv.Value is bool ? ((bool)kv.Value ? "true" : "false") : Convert.ToString(kv.Value, CultureInfo.InvariantCulture);
                    var error = ValidateProperty(kv.Key, ref v);
                    if (error != null) return Result(false, error);
                    if (ReadProperty(kv.Key) != v) changes[kv.Key] = v;
                }
                if (changes.Count == 0) return Result(true, T("Ayarlar zaten böyle.", "The settings are already like this."));
                // World settings are read first: if they cannot be read (UnreadableFileException) nothing is written.
                bool worldSetting = changes.ContainsKey("gamemode") || changes.ContainsKey("difficulty");
                var a = worldSetting ? ReadWorldSettingsForUpdate() : null;
                WriteProperties(changes);
                if (worldSetting)
                {
                    StoreActiveWorldSettings(a);
                    WriteWorldSettings(a);
                }
                bool running = IsServerReady();
                var snapshot = new List<string>();
                string z;
                if (running && changes.TryGetValue("difficulty", out z)) { WriteCommandFile("difficulty " + z); snapshot.Add(T("zorluk", "difficulty")); }
                if (running && changes.TryGetValue("gamemode", out z))
                {
                    WriteCommandFile("defaultgamemode " + z);
                    snapshot.Add(T("yeni oyuncuların oyun modu", "game mode for new players"));
                }
                bool again = running && changes.Keys.Any(k => k != "difficulty" && k != "gamemode");
                var message = T("Ayarlar kaydedildi.", "Settings saved.");
                if (snapshot.Count > 0) message += T(" Hemen uygulandı: ", " Applied right away: ") + string.Join(", ", snapshot) + ".";
                if (again) message += T(" Diğer değişiklikler sunucu yeniden başlatılınca geçerli olur.", " The other changes take effect when the server restarts.");
                if (!running) message += T(" Sunucu açılınca geçerli olur.", " They take effect when the server starts.");
                var r = Result(true, message);
                r["restartRequired"] = again;
                return r;
            }
        }

        // Sends "gamerule" to the server and reads the single-line list that appears in the log.
        static Dictionary<string, object> GetGameRules()
        {
            if (IsJava) return GetJavaGameRules();
            if (!IsServerReady()) return Result(false, ServerNotRunning);
            lock (gameRulesLock)
            {
                var path = ActiveLogPath();
                if (path == null || !File.Exists(path)) return Result(false, T("Sunucu kaydı bulunamadı.", "The server log was not found."));
                long startPos = new FileInfo(path).Length;
                WriteCommandFile("gamerule");
                var end = DateTime.UtcNow.AddSeconds(5);
                while (DateTime.UtcNow < end)
                {
                    Thread.Sleep(250);
                    var line = FindNextLine(path, startPos, "commandBlockOutput = ");
                    if (line == null) continue;
                    var k = new Dictionary<string, object>();
                    foreach (Match m in Regex.Matches(line, @"(\w+) = ([^,\s]+)")) k[m.Groups[1].Value] = m.Groups[2].Value;
                    var r = Result(true, "");
                    r["rules"] = k;
                    return r;
                }
                return Result(false, T("Oyun kuralları okunamadı; sunucu yanıt vermedi.", "Could not read the game rules; the server did not respond."));

            }
        }

        static string FindNextLine(string path, long startPos, string needle)
        {
            try
            {
                using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (fs.Length <= startPos) return null;
                    fs.Position = startPos;
                    var buf = new byte[(int)Math.Min(fs.Length - startPos, 256 * 1024)];
                    int n = 0, k;
                    while (n < buf.Length && (k = fs.Read(buf, n, buf.Length - n)) > 0) n += k;
                    var parts = Encoding.UTF8.GetString(buf, 0, n).Split('\n');
                    for (int i = 0; i < parts.Length - 1; i++)
                        if (parts[i].Contains(needle)) return parts[i].TrimEnd('\r');
                }
            }
            catch { }
            return null;
        }

        // ---------------------------------------------------------------- Management settings (management-settings.json)
        // Written by the panel, read by server-host.ps1. If the file or a key is missing or a value is invalid, the default is used.

        static readonly int[] AutoShutdownOptions = { 0, 30, 60, 90, 120, 180, 240 };   // minutes; 0 = off
        // Used only when the key is missing or invalid: installs from before 3.x never stored it and keep their old default (60).
        // New installs get 120 written by setup (setup.ps1 $NewInstallAutoShutdown).
        const int DefaultAutoShutdown = 60;
        // Default welcome message in both languages (same as common.ps1 $DefaultWelcome / $DefaultWelcomeEn).
        // If there is no saved text, it is invalid or it is one of these two, the default of the configured language is used; text
        // the user wrote themselves stays as it is.
        const string DefaultWelcomeTr = "Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.";
        const string DefaultWelcomeEn = "Welcome, {ad}! Players online: {sayi}.";
        static readonly string[] ManagementKeys = {
            "AutoShutdownMinutes", "WelcomeEnabled", "WelcomeText", "InternetEnabled", "PhoneAccess", "PinHash", "Language", "ChangePowerPlan",
            "ScheduledStopEnabled", "ScheduledStopTime", "SecondBackupFolder", "BackupFolders", "UpdateCheckEnabled", "MinimapEnabled", "MinimapIntervalMinutes",
            "World3DPackPath", "ServerEdition", "JavaMemoryMB", "JavaGeyserEnabled", "CloudGoogleEnabled", "CloudOneDriveEnabled", "AutoUpdateEnabled",
            "AutoUpdateRestartEnabled", "AutoUpdateRestartMinutes", "PlayerStatsEnabled", "CrashRestartEnabled", "RunningBackupHours", "PositionSampleMs"
        };
        // Milliseconds between position samples (PositionSampleMs; the same list as common.ps1 $PositionSampleOptions): the player
        // statistics and the live player dots on the map. 1000 if missing or invalid.
        internal static readonly int[] PositionSampleOptions = { 100, 250, 500, 1000, 2000, 5000, 10000, 20000, 30000, 60000 };
        internal const int DefaultPositionSample = 1000;
        // Hours between backups while the server runs (RunningBackupHours; the same list as common.ps1 $RunningBackupHoursOptions);
        // 0 = off, also when missing or invalid (a number only, never a string).
        internal static readonly int[] RunningBackupHoursOptions = { 0, 1, 2, 4, 6 };
        // Minutes with nobody online before an idle restart to update (AutoUpdateRestartMinutes; the same list as common.ps1
        // $AutoUpdateRestartOptions); 10 if missing or invalid.
        internal static readonly int[] AutoUpdateRestartOptions = { 5, 10, 30 };
        const int DefaultAutoUpdateRestart = 10;
        // Java server memory in MB (JavaMemoryMB; the same list as common.ps1 $JavaMemoryOptions); 4096 if missing or invalid.
        internal static readonly int[] JavaMemoryOptions = { 2048, 3072, 4096, 6144, 8192 };
        const int DefaultJavaMemory = 4096;

        // "java" only for exactly "java"; anything else (missing, invalid) is "bedrock" (the same rule as common.ps1 Get-ManagementSettings).
        internal static string NormalizeEdition(object o) { return o as string == "java" ? "java" : "bedrock"; }

        // Edition the panel shows: while the server manager runs, the one in status.json (it may have been started before a switch
        // was saved); otherwise the ServerEdition setting.
        static void RefreshEdition()
        {
            if (IsHostRunning())
            {
                var d = ReadStatus();
                if (d == null) return;   // being rewritten: keep the current value
                currentEdition = NormalizeEdition(Str(d, "Edition"));   // a 3.0 host writes no Edition: Bedrock
                return;
            }
            currentEdition = NormalizeEdition(ReadManagementSettings()["ServerEdition"]);
        }

        // ---------------------------------------------------------------- Edition switch and Java setup
        // The edition is switched only while nothing runs (POST /api/edition, local only); nothing is deleted, moved or converted.
        // The Java server is installed by java-update.ps1 -FirstInstall after the user accepted the Minecraft EULA in the panel
        // (POST /api/java/setup, local only): eula.txt is written only then, never silently.
        const string JavaEulaUrl = "https://aka.ms/MinecraftEULA";
        static readonly string JavaUpdateScript = Path.Combine(AppDir, "java-update.ps1");
        static readonly string VersionsJavaFile = Path.Combine(AppDir, "versions-java.json");
        static readonly string JavaEulaFile = Path.Combine(JavaRoot, "eula.txt");
        // Starts java-update.ps1 -Panel with extra arguments (" -FirstInstall", " -Upgrade", " -Check", ""); tests replace it (they never
        // start PowerShell or reach the network). Returns false if the script is missing or could not be started.
        internal static Func<string, bool> javaUpdateStarter = StartJavaUpdateScript;
        // How long a started install/update is waited for (until it holds the update lock); tests set 0.
        internal static int updateStartWaitSeconds = 10;
        static DateTime javaCheckStartedUtc = DateTime.MinValue;

        static bool StartJavaUpdateScript(string extra)
        {
            if (!File.Exists(JavaUpdateScript)) return false;
            try
            {
                using (StartHiddenPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + JavaUpdateScript + "\" -Panel" + extra)) { }
                return true;
            }
            catch (Exception e) { LogError(e); return false; }
        }

        // Starts auto-update.ps1 hidden with extra arguments (" -Start"); tests replace it. False if the script is missing or could not start.
        internal static Func<string, bool> autoUpdateStarter = StartAutoUpdateScript;

        static bool StartAutoUpdateScript(string extra)
        {
            if (!File.Exists(AutoUpdateScript)) return false;
            try
            {
                using (StartHiddenPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + AutoUpdateScript + "\"" + extra)) { }
                return true;
            }
            catch (Exception e) { LogError(e); return false; }
        }

        static void WaitForUpdateStart()
        {
            var end = DateTime.UtcNow.AddSeconds(updateStartWaitSeconds);
            while (DateTime.UtcNow < end && !IsUpdateRunning()) Thread.Sleep(200);
        }

        // paper.json written by java-update.ps1 (MinecraftVersion, Build, JavaMajor, Runtime, ...); null if missing or invalid.
        static Dictionary<string, object> ReadPaperInfo()
        {
            var d = ReadJson(PaperInfoFile) as Dictionary<string, object>;
            var v = Str(d, "MinecraftVersion");
            if (v == null || !Regex.IsMatch(v, @"^[0-9A-Za-z.+-]{1,32}\z", RegexOptions.CultureInvariant)) return null;
            return d;
        }

        // "Paper 26.3 #273" (the same text as java.ps1 Get-PaperVersionText); null if not installed.
        static string PaperVersionText(Dictionary<string, object> info)
        {
            if (info == null) return null;
            var s = "Paper " + Str(info, "MinecraftVersion");
            int? b = ToIntOrNull(ValueOf(info, "Build"));
            if (b.HasValue && b.Value > 0) s += " #" + b.Value;
            return s;
        }

        static bool IsJavaInstalled() { return File.Exists(JavaExe) && File.Exists(PaperJar) && ReadPaperInfo() != null; }

        // Does java\eula.txt say eula=true (the same rule as java.ps1 Test-JavaEula)?
        static bool IsJavaEulaAccepted()
        {
            var text = ReadText(JavaEulaFile);
            return text != null && text.Split('\n').Any(x => x.Trim() == "eula=true");
        }

        static int CountServerProcesses(string exe)
        {
            int count = 0;
            foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exe)))
            {
                try { if (string.Equals(p.MainModule.FileName, exe, StringComparison.OrdinalIgnoreCase)) count++; }
                catch { }
                finally { p.Dispose(); }
            }
            return count;
        }

        // Why the edition cannot be switched now; null if it can (nothing of either edition runs, no update, restore, transfer or map run).
        static string EditionSwitchBlock()
        {
            if (IsHostRunning()) return T("Sürüm türünü değiştirmek için önce sunucuyu kapatın.", "Stop the server before switching the edition.");
            if (IsUpdateRunning()) return T("Kurulum ya da güncelleme sürüyor; bitince değiştirebilirsiniz.", "An installation or update is running; you can switch when it finishes.");
            if (IsMaintenanceRunning()) return T("Yedek geri yükleniyor; bitince değiştirebilirsiniz.", "A backup is being restored; you can switch when it finishes.");
            if (transferRunning != null) return TransferBusy;
            if (MinimapWorkerRunning()) return T("Dünya haritası hazırlanıyor; bitince değiştirebilirsiniz.", "The world map is being prepared; you can switch when it finishes.");
            if (CountServerProcesses(Path.Combine(BedrockRoot, "bedrock_server.exe")) > 0 || CountServerProcesses(JavaExe) > 0)
                return T("Yönetim süreci olmadan çalışan bir sunucu var. ", "A server is running without the server manager. ") + StopShortcutName;
            return null;
        }

        // GET /api/status: what is installed for each edition.
        static Dictionary<string, object> GetEditionsInfo()
        {
            var b = new Dictionary<string, object>();
            b["installed"] = File.Exists(Path.Combine(BedrockRoot, "bedrock_server.exe"));
            var j = new Dictionary<string, object>();
            bool runtime = File.Exists(JavaExe), paper = File.Exists(PaperJar);
            var info = ReadPaperInfo();
            j["installed"] = runtime && paper && info != null;
            j["runtime"] = runtime;
            j["paper"] = paper;
            j["eula"] = IsJavaEulaAccepted();
            j["version"] = PaperVersionText(info);
            j["runtimeName"] = Str(info, "Runtime");
            // Firewall rules for java.exe (null: not known yet or not installed; checked in the background).
            j["rulesOk"] = runtime ? JavaRulesState() : null;
            j["geyser"] = GetGeyserInfo();
            var r = new Dictionary<string, object>();
            r["bedrock"] = b;
            r["java"] = j;
            return r;
        }

        // POST /api/edition { edition: "bedrock" | "java" } (local only).
        static Dictionary<string, object> SwitchEdition(Dictionary<string, object> g)
        {
            var e = ValueOf(g, "edition") as string;
            if (e != "bedrock" && e != "java") return Result(false, T("Geçersiz sürüm türü.", "Invalid edition."));
            lock (operationLock)
            lock (managementSettingsLock)
            {
                var block = EditionSwitchBlock();
                if (block != null) return Result(false, block);
                var a = ReadManagementSettingsForUpdate();
                if ((string)a["ServerEdition"] != e)
                {
                    a["ServerEdition"] = e;
                    WriteManagementSettings(a);
                }
                currentEdition = e;
                var r = Result(true, e == "java" ? T("Java sunucusuna geçildi.", "Switched to the Java server.") : T("Bedrock sunucusuna geçildi.", "Switched to the Bedrock server."));
                r["edition"] = e;
                return r;
            }
        }

        // POST /api/java/setup { acceptEula: true, memoryMB } (local only): writes java\eula.txt and starts java-update.ps1 -FirstInstall.
        static Dictionary<string, object> SetupJava(Dictionary<string, object> g)
        {
            var accept = ValueOf(g, "acceptEula");
            if (!(accept is bool) || !(bool)accept)
                return Result(false, T("Java sunucusunu kurmak için Minecraft EULA'yı kabul etmeniz gerekir.", "You must accept the Minecraft EULA to install the Java server."));
            var memoryValue = ValueOf(g, "memoryMB");
            int? memory = null;
            if (memoryValue != null)
            {
                memory = JavaMemoryOrNull(memoryValue);
                if (!memory.HasValue) return Result(false, T("Java sunucusu için bellek miktarı geçersiz.", "Invalid memory size for the Java server."));
                var memoryError = CheckJavaMemory(memory.Value);
                if (memoryError != null) return Result(false, memoryError);
            }
            lock (operationLock)
            {
                if (IsUpdateRunning()) return Result(false, T("Kurulum ya da güncelleme zaten sürüyor.", "An installation or update is already running."));
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince kurabilirsiniz.", "A backup is being restored; you can install when it finishes."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (IsHostRunning() || CountServerProcesses(JavaExe) > 0) return Result(false, T("Kurmak için önce sunucuyu kapatın.", "Stop the server before installing."));
                if (IsJavaInstalled()) return Result(false, T("Java sunucusu zaten kurulu.", "The Java server is already installed."));
                Directory.CreateDirectory(JavaRoot);
                WriteTextWithRetry(JavaEulaFile, "# Minecraft EULA (" + JavaEulaUrl + ") accepted by the user in Minecraft Server Panel on "
                    + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) + "\r\neula=true\r\n");
                if (memory.HasValue)
                    lock (managementSettingsLock)
                    {
                        var a = ReadManagementSettingsForUpdate();
                        if ((int)a["JavaMemoryMB"] != memory.Value) { a["JavaMemoryMB"] = memory.Value; WriteManagementSettings(a); }
                    }
                if (!javaUpdateStarter(" -FirstInstall")) return Result(false, T("Java kurulumu başlatılamadı.", "The Java installation could not be started."));
                WaitForUpdateStart();
                return Result(true, T("Java sunucusu kuruluyor (yaklaşık 100 MB indirilir).", "Installing the Java server (about 100 MB is downloaded)."));
            }
        }

        // ---------------------------------------------------------------- Java: Bedrock players through Geyser + Floodgate
        // Turned on with POST /api/java/geyser { on: true } (local only, server stopped): java-update.ps1 -Geyser downloads and checks
        // the plugins and sets JavaGeyserEnabled. Turned off: both plugin files are moved to java\plugins-disabled (nothing is deleted).
        // Floodgate gives Bedrock players Java names with its prefix ("." by default: ".Steve"); the panel accepts such names only
        // while Geyser is on (the same rules as java.ps1).
        internal static readonly string[] GeyserPluginFiles = { "Geyser-Spigot.jar", "floodgate-spigot.jar" };
        internal const int GeyserPort = 19132;
        const string FloodgateDefaultPrefix = ".";
        static readonly Regex FloodgatePrefixPattern = new Regex(@"^[!#$%&*+.=?^~-]{1,4}\z", RegexOptions.CultureInvariant);
        static readonly Regex FloodgateLine = new Regex(@"^username-prefix:\s*(.*?)\s*\z", RegexOptions.CultureInvariant);
        static string JavaPluginsDir { get { return Path.Combine(JavaRoot, "plugins"); } }
        static string JavaPluginsDisabledDir { get { return Path.Combine(JavaRoot, "plugins-disabled"); } }

        static bool IsGeyserEnabled() { return (bool)ReadManagementSettings()["JavaGeyserEnabled"]; }
        static bool IsGeyserInstalled() { return GeyserPluginFiles.All(f => File.Exists(Path.Combine(JavaPluginsDir, f))); }

        // Floodgate's username prefix (java\plugins\floodgate\config.yml): "." if the file or the line is missing; null if it is set to
        // something the panel does not accept (no letters, digits, _, spaces or quotes; 1-4 characters).
        internal static string ReadFloodgatePrefix()
        {
            var text = ReadText(Path.Combine(Path.Combine(JavaPluginsDir, "floodgate"), "config.yml"));
            if (text == null) return FloodgateDefaultPrefix;
            foreach (var raw in text.Split('\n'))
            {
                var m = FloodgateLine.Match(raw.TrimEnd('\r'));
                if (!m.Success) continue;
                var v = m.Groups[1].Value;
                if (v.Length >= 2 && ((v[0] == '"' && v[v.Length - 1] == '"') || (v[0] == '\'' && v[v.Length - 1] == '\''))) v = v.Substring(1, v.Length - 2);
                return FloodgatePrefixPattern.IsMatch(v) ? v : null;
            }
            return FloodgateDefaultPrefix;
        }

        // The prefix while Geyser is on; null otherwise (then no Floodgate names are accepted).
        static string ActiveFloodgatePrefix() { return IsGeyserEnabled() ? ReadFloodgatePrefix() : null; }

        // A Floodgate name: the prefix + 1..(16 - prefix length) letters, digits or _.
        internal static bool IsFloodgateName(string name, string prefix)
        {
            if (name == null || string.IsNullOrEmpty(prefix) || !name.StartsWith(prefix, StringComparison.Ordinal)) return false;
            var rest = name.Substring(prefix.Length);
            return rest.Length >= 1 && rest.Length <= 16 - prefix.Length && rest.All(c => (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_');
        }

        // A name the panel puts into Java commands: a Java name, or while Geyser is on a Floodgate name.
        static bool IsJavaPlayerName(string name)
        {
            if (name == null) return false;
            return JavaNamePattern.IsMatch(name) || IsFloodgateName(name, ActiveFloodgatePrefix());
        }

        // A Bedrock player on the Java server: a Floodgate UUID (0...0 + XUID) or a Floodgate name.
        internal static bool IsBedrockJavaPlayer(string name, string uuid, string prefix)
        {
            return (uuid != null && uuid.StartsWith("00000000-0000-0000-", StringComparison.OrdinalIgnoreCase) && uuid.Length == 36) || IsFloodgateName(name, prefix);
        }

        // Allow-list command for a running Java server: Java players with whitelist add/remove (the server looks the name up); Bedrock
        // players with Floodgate's fwhitelist (by UUID if the panel knows it, otherwise by the gamertag without the prefix).
        static string JavaAllowlistCommand(bool add, string name)
        {
            var prefix = ActiveFloodgatePrefix();
            if (!IsFloodgateName(name, prefix)) return (add ? "whitelist add " : "whitelist remove ") + name;
            var known = name;
            string uuid = null;
            try { uuid = JavaUuidFor(ref known); } catch { }
            return (add ? "fwhitelist add " : "fwhitelist remove ") + (uuid ?? name.Substring(prefix.Length));
        }

        // java\geyser.json (java-update.ps1 -Geyser): "Geyser 2.12.1 #1325" or null.
        static string GeyserVersionText(Dictionary<string, object> info, string key)
        {
            var d = info == null ? null : ValueOf(info, key) as Dictionary<string, object>;
            var v = Str(d, "Version");
            if (v == null || !Regex.IsMatch(v, @"^[0-9A-Za-z.+-]{1,32}\z", RegexOptions.CultureInvariant)) return null;
            int? b = ToIntOrNull(ValueOf(d, "Build"));
            return key + " " + v + (b.HasValue && b.Value > 0 ? " #" + b.Value : "");
        }

        // GET /api/status editions.java.geyser.
        static Dictionary<string, object> GetGeyserInfo()
        {
            var r = new Dictionary<string, object>();
            bool enabled = IsGeyserEnabled();
            r["enabled"] = enabled;
            r["installed"] = IsGeyserInstalled();
            r["disabledCopies"] = GeyserPluginFiles.All(f => File.Exists(Path.Combine(JavaPluginsDisabledDir, f)));
            r["prefix"] = enabled ? ReadFloodgatePrefix() : null;
            var info = ReadJson(Path.Combine(JavaRoot, "geyser.json")) as Dictionary<string, object>;
            var parts = new[] { GeyserVersionText(info, "Geyser"), GeyserVersionText(info, "Floodgate") }.Where(x => x != null).ToArray();
            r["version"] = parts.Length > 0 ? string.Join(", ", parts) : null;
            // The real Bedrock port and the settings that can stop phones from joining, from Geyser's config.yml (read only).
            var config = ReadGeyserConfig();
            r["port"] = config.EffectivePort;
            r["warnings"] = config.Warnings;
            return r;
        }

        static string GeyserConfigFile { get { return Path.Combine(Path.Combine(JavaPluginsDir, "Geyser-Spigot"), "config.yml"); } }

        // Geyser's config.yml, only read (java.ps1 writes it only when it is missing; the panel never changes it).
        internal static Diag.GeyserConfig ReadGeyserConfig() { return Diag.GeyserConfig.Parse(ReadText(GeyserConfigFile)); }

        // POST /api/java/geyser { on } (local only; the Java server must be installed and stopped).
        static Dictionary<string, object> SetGeyser(Dictionary<string, object> g)
        {
            var raw = ValueOf(g, "on");
            bool? on = raw is bool ? (bool?)(bool)raw : null;   // strictly true/false
            if (!on.HasValue) return Result(false, InvalidRequest);
            lock (operationLock)
            {
                if (!IsJava) return Result(false, T("Önce üstten Java sunucusuna geçin.", "Switch to the Java server at the top first."));
                if (!IsJavaInstalled()) return Result(false, T("Java sunucusu kurulu değil; önce kurun.", "The Java server is not installed; install it first."));
                if (IsUpdateRunning()) return Result(false, T("Kurulum ya da güncelleme sürüyor; bitince yeniden deneyin.", "An installation or update is running; try again when it finishes."));
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince yeniden deneyin.", "A backup is being restored; try again when it finishes."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (!IsServerOff()) return Result(false, T("Bedrock oyuncularını açıp kapatmak için önce sunucuyu kapatın.", "Stop the server before turning Bedrock players on or off."));
                if (on.Value)
                {
                    if (!javaUpdateStarter(" -Geyser")) return Result(false, T("Geyser kurulumu başlatılamadı.", "The Geyser installation could not be started."));
                    WaitForUpdateStart();
                    return Result(true, T("Geyser ve Floodgate hazırlanıyor (GeyserMC'den indirilip doğrulanır).", "Preparing Geyser and Floodgate (downloaded from GeyserMC and checked)."));
                }
                int moved = 0;
                try
                {
                foreach (var f in GeyserPluginFiles)
                {
                    var active = Path.Combine(JavaPluginsDir, f);
                    if (!File.Exists(active)) continue;
                    Directory.CreateDirectory(JavaPluginsDisabledDir);
                    var target = Path.Combine(JavaPluginsDisabledDir, f);
                    if (File.Exists(target))
                    {
                        // An older turned-off copy: kept as the old copy (java\update\old-geyser), like an update does.
                        var oldDir = Path.Combine(Path.Combine(JavaRoot, "update"), "old-geyser");
                        Directory.CreateDirectory(oldDir);
                        var old = Path.Combine(oldDir, f);
                        if (File.Exists(old)) File.Delete(old);
                        File.Move(target, old);
                    }
                    File.Move(active, target);
                    moved++;
                }
                }
                catch (Exception e)
                {
                    LogError("Geyser could not be turned off: " + e.Message);
                    return Result(false, T("Eklentiler taşınamadı: ", "The plugins could not be moved: ") + e.Message);
                }
                lock (managementSettingsLock)
                {
                    var a = ReadManagementSettingsForUpdate();
                    if ((bool)a["JavaGeyserEnabled"]) { a["JavaGeyserEnabled"] = false; WriteManagementSettings(a); }
                }
                return Result(true, moved > 0
                    ? T("Bedrock oyuncuları kapatıldı: Geyser ve Floodgate java\\plugins-disabled klasörüne taşındı (silinmedi).", "Bedrock players are off: Geyser and Floodgate were moved to java\\plugins-disabled (not deleted).")
                    : T("Bedrock oyuncuları kapalı.", "Bedrock players are off."));
            }
        }

        // ---------------------------------------------------------------- Cloud backup (app\src\Cloud.cs)

        static string CloudDataDir()
        {
            string rootDir = null;
            try { rootDir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData); }
            catch { }
            if (string.IsNullOrEmpty(rootDir)) rootDir = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (string.IsNullOrEmpty(rootDir)) rootDir = AppDir;
            return Path.Combine(rootDir, "MinecraftServerPanel", "cloud");
        }

        static bool StartCloudWorker()
        {
            var psi = new ProcessStartInfo(PanelExe, "--cloud-worker --app \"" + AppDir + "\" --data \"" + cloudDataDir + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = AppDir;
            try { using (Process.Start(psi)) { } return true; }
            catch (Exception e) { LogError(e); return false; }
        }

        static bool CloudWorkerRunning() { return MutexExists(MinecraftServerPanel.Cloud.Worker.MutexName); }

        static bool CloudEnabled(Dictionary<string, object> a, string provider)
        {
            return (bool)a[MinecraftServerPanel.Cloud.Providers.SettingKey(provider)] && MinecraftServerPanel.Cloud.TokenStore.Exists(cloudDataDir, provider);
        }

        // Watchdog (every 15 s while the panel runs): starts the upload worker when an account has a retry due, a backup not yet
        // uploaded or no list of what is in the cloud yet (Uploader.NeedsList), the server is stopped and no worker runs. Reads only status.json and the backup folder names.
        static DateTime cloudTickStarted = DateTime.MinValue;
        static DateTime cloudTickChecked = DateTime.MinValue;
        static void CloudTick(DateTime now)
        {
            if (appUpdateStarted) return;   // the panel update closes every worker
            if (now - cloudTickStarted < TimeSpan.FromMinutes(1)) return;   // give a started worker time to take its mutex
            if (now - cloudTickChecked < TimeSpan.FromMinutes(1)) return;   // at most one look per minute (light: a file and a folder listing)
            cloudTickChecked = now;
            if (IsHostRunning() || CloudWorkerRunning()) return;
            var a = ReadManagementSettings();
            if (!MinecraftServerPanel.Cloud.Providers.All.Any(p => CloudEnabled(a, p))) return;
            var status = MinecraftServerPanel.Cloud.StatusFile.Read(cloudDataDir);
            var newest = MinecraftServerPanel.Cloud.Uploader.NewestBackups(RootDir);
            foreach (var p in MinecraftServerPanel.Cloud.Providers.All)
            {
                var st = MinecraftServerPanel.Cloud.StatusFile.Target(status, p);
                if (!CloudEnabled(a, p) || !(MinecraftServerPanel.Cloud.Uploader.IsDue(st, newest, now) || MinecraftServerPanel.Cloud.Uploader.NeedsList(st, now))) continue;
                cloudTickStarted = now;
                cloudWorkerStarter();
                return;
            }
        }

        // POST /api/cloud/upload-now (local only): forget the waiting time and start the worker.
        static Dictionary<string, object> CloudUploadNow()
        {
            var a = ReadManagementSettings();
            var enabled = MinecraftServerPanel.Cloud.Providers.All.Where(p => CloudEnabled(a, p)).ToList();
            if (enabled.Count == 0) return Result(false, T("Bulut hesabı bağlı değil.", "No cloud account is connected."));
            MinecraftServerPanel.Cloud.StatusFile.Update(cloudDataDir, d =>
            {
                foreach (var p in enabled)
                {
                    var t = MinecraftServerPanel.Cloud.StatusFile.Target(d, p);
                    t.Remove("nextRetryUtc");
                    t.Remove("blocked");
                    t["attempt"] = 0;
                    t["listNow"] = true;   // the worker reads the list of what is in the cloud again, even with nothing to upload
                    if (Str(t, "state") == "waiting" || Str(t, "state") == "error") t["state"] = "idle";
                }
            });
            if (IsHostRunning()) return Result(true, T("Sunucu açık; yükleme sunucu kapanınca başlar.", "The server is running; the upload starts when it stops."));
            if (CloudWorkerRunning()) return Result(true, T("Yükleme zaten sürüyor.", "An upload is already running."));
            cloudTickStarted = DateTime.UtcNow;
            if (!cloudWorkerStarter()) return Result(false, T("Yükleme başlatılamadı.", "The upload could not be started."));
            return Result(true, T("Yükleme arka planda başladı.", "The upload started in the background."));
        }

        // GET /api/cloud: per account whether it is available in this build, signed in, uploading, the last result and the next try.
        // No token, code or address is ever included; the account (e-mail) only for the server computer.
        static Dictionary<string, object> GetCloudInfo(bool local)
        {
            var a = ReadManagementSettings();
            var status = MinecraftServerPanel.Cloud.StatusFile.Read(cloudDataDir);
            var providers = new Dictionary<string, object>();
            foreach (var p in MinecraftServerPanel.Cloud.Providers.All)
            {
                var t = MinecraftServerPanel.Cloud.StatusFile.Target(status, p);
                var r = new Dictionary<string, object>();
                bool signedIn = MinecraftServerPanel.Cloud.TokenStore.Exists(cloudDataDir, p);
                r["available"] = MinecraftServerPanel.Cloud.Providers.IsConfigured(p);
                r["signedIn"] = signedIn;
                r["enabled"] = signedIn && (bool)a[MinecraftServerPanel.Cloud.Providers.SettingKey(p)];
                if (local && signedIn)
                {
                    var token = MinecraftServerPanel.Cloud.TokenStore.Load(cloudDataDir, p);
                    r["account"] = token == null ? null : token.Account;
                }
                r["state"] = Str(t, "state") ?? "idle";
                r["lastSuccess"] = ValueOf(t, "lastSuccess");
                r["remote"] = ValueOf(t, "remote");   // our backups there per server (name, size, createdUtc) and checkedUtc
                var err = ValueOf(t, "lastError") as Dictionary<string, object>;
                if (err != null)
                {
                    var e = new Dictionary<string, object>();
                    e["code"] = Str(err, "code");
                    e["timeUtc"] = Str(err, "timeUtc");
                    r["lastError"] = e;
                }
                else r["lastError"] = null;
                if (Str(t, "state") == "uploading")
                {
                    var progress = new Dictionary<string, object>();
                    progress["file"] = Str(t, "file");
                    progress["edition"] = Str(t, "edition");
                    progress["bytes"] = ValueOf(t, "bytes");
                    progress["total"] = ValueOf(t, "total");
                    r["progress"] = progress;
                }
                r["nextRetryUtc"] = Str(t, "nextRetryUtc");
                r["signinPending"] = PendingSignInProviders().Contains(p);
                providers[p] = r;
            }
            var d = new Dictionary<string, object>();
            d["providers"] = providers;
            d["workerRunning"] = CloudWorkerRunning();
            d["signinPending"] = PendingSignInProviders().Count > 0;
            return d;
        }

        // ---------------------------------------------------------------- Cloud sign-in (authorization code + PKCE, loopback redirect)
        // Started only on the server computer (POST, local only); the browser comes back to GET /oauth/callback (local only). The pending
        // sign-in (state + verifier) is kept in memory only: one per provider, 10 minutes, used once.

        sealed class PendingSignIn
        {
            public string Provider, State, Verifier;
            public DateTime CreatedUtc;
        }

        static readonly Dictionary<string, PendingSignIn> pendingSignIns = new Dictionary<string, PendingSignIn>();
        static readonly TimeSpan SignInLifetime = TimeSpan.FromMinutes(10);
        // Opens the sign-in page in the default browser (tests replace it).
        static Func<string, bool> cloudBrowserOpener = OpenInDefaultBrowser;

        static bool OpenInDefaultBrowser(string url)
        {
            try
            {
                var psi = new ProcessStartInfo(url);
                psi.UseShellExecute = true;
                using (Process.Start(psi)) { }
                return true;
            }
            catch (Exception e) { LogError(e); return false; }
        }

        static List<string> PendingSignInProviders()
        {
            lock (pendingSignIns)
            {
                var now = DateTime.UtcNow;
                foreach (var k in pendingSignIns.Where(kv => now - kv.Value.CreatedUtc > SignInLifetime).Select(kv => kv.Key).ToList()) pendingSignIns.Remove(k);
                return pendingSignIns.Keys.ToList();
            }
        }

        static string CloudProviderName(string p) { return p == MinecraftServerPanel.Cloud.Providers.Google ? "Google Drive" : "OneDrive"; }

        // Provider parts (app\src\Cloud<Provider>.cs): authorization address, code exchange, revocation.
        static string CloudAuthorizeUrl(string p, string state, string challenge)
        {
            if (p == MinecraftServerPanel.Cloud.Providers.Google) return MinecraftServerPanel.Cloud.GoogleAuth.AuthorizeUrl(state, challenge);
            if (p == MinecraftServerPanel.Cloud.Providers.OneDrive) return MinecraftServerPanel.Cloud.MicrosoftAuth.AuthorizeUrl(state, challenge);
            return null;
        }

        static MinecraftServerPanel.Cloud.TokenRecord CloudExchange(string p, string code, string verifier)
        {
            if (p == MinecraftServerPanel.Cloud.Providers.Google) return MinecraftServerPanel.Cloud.GoogleAuth.Exchange(code, verifier);
            if (p == MinecraftServerPanel.Cloud.Providers.OneDrive) return MinecraftServerPanel.Cloud.MicrosoftAuth.Exchange(code, verifier);
            throw new MinecraftServerPanel.Cloud.CloudException("local", "provider not available");
        }

        // true: the provider removed the app's access; false: it could not be reached or has no revocation (OneDrive).
        static bool CloudRevoke(string p, MinecraftServerPanel.Cloud.TokenRecord t)
        {
            if (p == MinecraftServerPanel.Cloud.Providers.Google) return MinecraftServerPanel.Cloud.GoogleAuth.Revoke(t.RefreshToken);
            return false;
        }

        static string CloudProviderOf(Dictionary<string, object> g)
        {
            var p = Str(g, "provider");
            return MinecraftServerPanel.Cloud.Providers.IsKnown(p) ? p : null;
        }

        static void SetCloudSetting(string p, bool on)
        {
            lock (managementSettingsLock)
            {
                var a = ReadManagementSettingsForUpdate();
                a[MinecraftServerPanel.Cloud.Providers.SettingKey(p)] = on;
                WriteManagementSettings(a);
            }
        }

        // POST /api/cloud/signin {provider}: a new pending sign-in, and the provider's page opened in the default browser. authUrl is
        // returned too ("if the browser did not open"); it holds the state and the challenge, never the verifier.
        static Dictionary<string, object> CloudSignIn(Dictionary<string, object> g)
        {
            var p = CloudProviderOf(g);
            if (p == null) return Result(false, InvalidValue);
            if (!MinecraftServerPanel.Cloud.Providers.IsConfigured(p))
                return Result(false, T(CloudProviderName(p) + " bu sürümde ayarlanmamış.", CloudProviderName(p) + " is not configured in this build."));
            var pending = new PendingSignIn();
            pending.Provider = p;
            pending.State = MinecraftServerPanel.Cloud.Pkce.RandomString(32);
            pending.Verifier = MinecraftServerPanel.Cloud.Pkce.RandomString(32);
            pending.CreatedUtc = DateTime.UtcNow;
            var url = CloudAuthorizeUrl(p, pending.State, MinecraftServerPanel.Cloud.Pkce.Challenge(pending.Verifier));
            if (url == null) return Result(false, T(CloudProviderName(p) + " bu sürümde ayarlanmamış.", CloudProviderName(p) + " is not configured in this build."));
            lock (pendingSignIns) pendingSignIns[p] = pending;
            bool opened = cloudBrowserOpener(url);
            var r = Result(true, opened
                ? T("Tarayıcıda " + CloudProviderName(p) + " oturum açma sayfası açıldı. Orada oturum açın, sonra panele dönün.", "The " + CloudProviderName(p) + " sign-in page opened in your browser. Sign in there, then come back to the panel.")
                : T("Tarayıcı açılamadı; aşağıdaki bağlantıyı açın.", "The browser could not be opened; open the link below."));
            r["authUrl"] = url;
            return r;
        }

        // POST /api/cloud/signin/cancel {provider}
        static Dictionary<string, object> CloudSignInCancel(Dictionary<string, object> g)
        {
            var p = CloudProviderOf(g);
            if (p == null) return Result(false, InvalidValue);
            lock (pendingSignIns) pendingSignIns.Remove(p);
            return Result(true, T("Oturum açma iptal edildi.", "Sign-in cancelled."));
        }

        // GET /oauth/callback?code&state (or ?error&state): the browser's return from the provider. A small page without script.
        static Response OAuthCallback(Request i)
        {
            var state = i.Param("state") ?? "";
            PendingSignIn pending = null;
            PendingSignInProviders();   // drops expired ones
            lock (pendingSignIns)
            {
                foreach (var kv in pendingSignIns)
                    if (MinecraftServerPanel.Cloud.Pkce.SameText(kv.Value.State, state)) pending = kv.Value;
                if (pending != null) pendingSignIns.Remove(pending.Provider);   // used once
            }
            if (pending == null || state.Length == 0)
                return CallbackPage(false, T("Bu oturum açma bağlantısı artık geçerli değil. Panelden yeniden oturum açmayı başlatın.", "This sign-in link is no longer valid. Start the sign-in again in the panel."));
            var name = CloudProviderName(pending.Provider);
            if (!string.IsNullOrEmpty(i.Param("error")))
                return CallbackPage(false, T(name + " oturum açma işlemi iptal edildi ya da reddedildi.", "The " + name + " sign-in was cancelled or refused."));
            var code = i.Param("code");
            if (string.IsNullOrEmpty(code)) return CallbackPage(false, T("Oturum açma yanıtı eksik.", "The sign-in answer is incomplete."));
            MinecraftServerPanel.Cloud.TokenRecord token;
            try { token = CloudExchange(pending.Provider, code, pending.Verifier); }
            catch (MinecraftServerPanel.Cloud.CloudException e)
            {
                LogError("cloud sign-in " + pending.Provider + ": " + e.Code);
                return CallbackPage(false, e.Code == "network"
                    ? T(name + " ile bağlantı kurulamadı. İnternet bağlantısını denetleyip yeniden deneyin.", "Could not reach " + name + ". Check the internet connection and try again.")
                    : T(name + " oturum açmayı kabul etmedi. Yeniden deneyin.", name + " did not accept the sign-in. Try again."));
            }
            token.Generation = DateTime.UtcNow.Ticks;
            MinecraftServerPanel.Cloud.TokenStore.Save(cloudDataDir, pending.Provider, token);
            SetCloudSetting(pending.Provider, true);
            MinecraftServerPanel.Cloud.StatusFile.Update(cloudDataDir, d =>
            {
                var t = MinecraftServerPanel.Cloud.StatusFile.Target(d, pending.Provider);
                t.Clear();
                t["state"] = "idle";
            });
            // Upload the newest backup right away when the server is stopped.
            if (!IsHostRunning() && !CloudWorkerRunning() && MinecraftServerPanel.Cloud.Uploader.NewestBackups(RootDir).Count > 0)
            {
                cloudTickStarted = DateTime.UtcNow;
                cloudWorkerStarter();
            }
            var who = string.IsNullOrEmpty(token.Account) ? "" : " (" + token.Account + ")";
            return CallbackPage(true, T(name + " hesabına bağlanıldı" + who + ". Bu sekmeyi kapatıp panele dönebilirsiniz.", "Signed in to " + name + who + ". You can close this tab and go back to the panel."));
        }

        static Response CallbackPage(bool ok, string text)
        {
            var title = ok ? T("Oturum açıldı", "Signed in") : T("Oturum açılamadı", "Sign-in failed");
            var html = "<!DOCTYPE html><html lang=\"" + T("tr", "en") + "\"><head><meta charset=\"utf-8\"><title>" + WebUtility.HtmlEncode(title)
                + " - Minecraft Server Panel</title></head><body><h1>" + WebUtility.HtmlEncode(title) + "</h1><p>" + WebUtility.HtmlEncode(text) + "</p></body></html>";
            var y = new Response();
            y.Code = ok ? 200 : 400;
            y.ContentType = "text/html; charset=utf-8";
            y.Data = Encoding.UTF8.GetBytes(html);
            return y;
        }

        // POST /api/cloud/signout {provider}: revoke where the provider allows it (Google), then delete the token on this computer.
        // Files already uploaded stay in the account.
        static Dictionary<string, object> CloudSignOut(Dictionary<string, object> g)
        {
            var p = CloudProviderOf(g);
            if (p == null) return Result(false, InvalidValue);
            lock (pendingSignIns) pendingSignIns.Remove(p);
            var token = MinecraftServerPanel.Cloud.TokenStore.Load(cloudDataDir, p);
            bool revoked = token != null && !string.IsNullOrEmpty(token.RefreshToken) && CloudRevoke(p, token);
            MinecraftServerPanel.Cloud.TokenStore.Delete(cloudDataDir, p);
            SetCloudSetting(p, false);
            MinecraftServerPanel.Cloud.StatusFile.Update(cloudDataDir, d =>
            {
                var t = MinecraftServerPanel.Cloud.StatusFile.Target(d, p);
                t.Clear();
                t["state"] = "signedOut";
            });
            var name = CloudProviderName(p);
            // Microsoft has no revocation of a single sign-in: the user removes the app's permission on the account pages.
            if (p == MinecraftServerPanel.Cloud.Providers.OneDrive)
            {
                var m = Result(true, T("Bu bilgisayarda oturum kapatıldı. Yüklenmiş yedekler OneDrive'da (Uygulamalar\\Minecraft Server Panel) kalır. Uygulamanın iznini tamamen kaldırmak için: kişisel hesapta https://account.live.com/consent/Manage, iş ya da okul hesabında https://myapps.microsoft.com",
                    "Signed out on this computer. Uploaded backups stay in OneDrive (Apps\\Minecraft Server Panel). To remove the app's permission completely: personal account https://account.live.com/consent/Manage, work or school account https://myapps.microsoft.com"));
                m["revoked"] = false;
                return m;
            }
            var r = Result(true, p == MinecraftServerPanel.Cloud.Providers.Google && !revoked && token != null
                ? T("Bu bilgisayarda oturum kapatıldı, ancak Google'a ulaşılamadı. Erişimi tamamen kaldırmak için Google hesabınızın \"Üçüncü taraf uygulamalar\" sayfasından Minecraft Server Panel'i kaldırın. Yüklenmiş yedekler " + name + " içinde kalır.",
                    "Signed out on this computer, but Google could not be reached. To remove the access completely, remove Minecraft Server Panel on your Google Account's \"Third-party apps\" page. Uploaded backups stay in " + name + ".")
                : T("Oturum kapatıldı. Yüklenmiş yedekler " + name + " içinde kalır.", "Signed out. Uploaded backups stay in " + name + "."));
            r["revoked"] = revoked;
            return r;
        }

        // GET /api/version for the Java server: paper.json and the last java-update.ps1 -Check result (versions-java.json). A check is
        // started in the background when asked (refresh) or when the last one is 6 hours old; the panel reads the result on its next request.
        static Dictionary<string, object> GetJavaVersionStatus(bool refresh)
        {
            var record = ReadJson(VersionsJavaFile) as Dictionary<string, object>;
            var info = ReadPaperInfo();
            DateTime last = DateTime.MinValue;
            bool haveLast = record != null && TryReadDate(Str(record, "Time"), out last);
            bool stale = !haveLast || (DateTime.Now - last).TotalHours >= 6 || last > DateTime.Now.AddMinutes(5);
            bool checking = false;
            lock (versionLock)
            {
                if ((refresh || stale) && info != null && !IsUpdateRunning() && DateTime.UtcNow - javaCheckStartedUtc > TimeSpan.FromMinutes(1))
                {
                    javaCheckStartedUtc = DateTime.UtcNow;
                    checking = javaUpdateStarter(" -Check");
                }
                // A started check runs until versions-java.json is newer than its start (the file keeps whole seconds), at most 2 minutes.
                else checking = DateTime.UtcNow - javaCheckStartedUtc < TimeSpan.FromMinutes(2)
                    && (!haveLast || last.ToUniversalTime() < javaCheckStartedUtc.AddSeconds(-1));
            }
            var installedMinecraft = Str(info, "MinecraftVersion");
            int? installedBuild = ToIntOrNull(ValueOf(info, "Build"));
            int? latestBuild = ToIntOrNull(ValueOf(record, "LatestBuild"));
            var latestMinecraft = Str(record, "LatestMinecraft");
            bool sameVersion = installedMinecraft != null && Str(record, "Installed") == installedMinecraft;
            var r = new Dictionary<string, object>();
            r["edition"] = "java";
            r["installed"] = PaperVersionText(info);
            r["installedMinecraft"] = installedMinecraft;
            r["installedBuild"] = installedBuild;
            r["runtime"] = Str(info, "Runtime");
            r["latestBuild"] = sameVersion ? latestBuild : null;
            r["latestMinecraft"] = latestMinecraft;
            r["latestMinecraftBuild"] = ToIntOrNull(ValueOf(record, "LatestMinecraftBuild"));
            r["updateAvailable"] = sameVersion && latestBuild.HasValue && installedBuild.HasValue && latestBuild.Value > installedBuild.Value;
            r["upgradeAvailable"] = installedMinecraft != null && latestMinecraft != null && IsNewer(latestMinecraft, installedMinecraft);
            r["lastCheck"] = Str(record, "Time");
            r["checking"] = checking;
            var checkError = Str(record, "Error");
            r["error"] = checkError == null ? null : T("En son sürüm öğrenilemedi (internet bağlantısını kontrol edin): ", "Could not check for the latest version (check your internet connection): ") + checkError;
            r["stable"] = null;
            r["preview"] = null;
            r["history"] = new object[0];
            r["update"] = GetUpdateStatus();
            r["auto"] = GetAutoUpdateStatus();
            // A newer Geyser or Floodgate than the active jars (java-update.ps1 -Check; null while Geyser is off or unknown).
            object geyserUpdate = record != null && record.ContainsKey("GeyserUpdate") ? record["GeyserUpdate"] : null;
            r["geyserUpdate"] = geyserUpdate is bool ? geyserUpdate : null;
            r["off"] = IsServerOff();
            return r;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct MemoryStatusEx
        {
            public uint Length, MemoryLoad;
            public ulong TotalPhys, AvailPhys, TotalPageFile, AvailPageFile, TotalVirtual, AvailVirtual, AvailExtendedVirtual;
        }
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GlobalMemoryStatusEx(ref MemoryStatusEx m);

        // Physical memory of this computer in MB; 0 if it cannot be read.
        static long PhysicalMemoryMB()
        {
            try
            {
                var m = new MemoryStatusEx();
                m.Length = (uint)Marshal.SizeOf(typeof(MemoryStatusEx));
                return GlobalMemoryStatusEx(ref m) ? (long)(m.TotalPhys / (1024 * 1024)) : 0;
            }
            catch { return 0; }
        }

        // The Java server may use at most half of the physical memory (the computer is also used for other work); null if allowed.
        static string CheckJavaMemory(int mb)
        {
            long total = PhysicalMemoryMB();
            if (total > 0 && mb > total / 2)
                return T("Bu bilgisayarın belleği (" + total + " MB) için çok fazla: en çok yarısı (" + (total / 2) + " MB) seçilebilir.",
                    "Too much for this computer's memory (" + total + " MB): at most half (" + (total / 2) + " MB) can be chosen.");
            return null;
        }

        // A JSON number that is one of JavaMemoryOptions (a string is not accepted, as in common.ps1); null otherwise.
        static int? JavaMemoryOrNull(object o)
        {
            if (o is string) return null;
            int? n = ToIntOrNull(o);
            return n.HasValue && JavaMemoryOptions.Contains(n.Value) ? n : null;
        }
        // World map refresh interval in minutes (MinimapIntervalMinutes; the same list as common.ps1 $MinimapIntervalOptions).
        internal static readonly int[] MinimapIntervalOptions = { 1, 5, 15, 30, 60 };
        const int DefaultMinimapInterval = 15;

        // Second backup folder (SecondBackupFolder; "" = off): an absolute path on a drive letter (D:\Backups, E:\ - a drive root is allowed),
        // at most 200 characters; no network (\\server) or relative paths, no "." / ".." / empty parts, no part ending in a dot or space, no
        // device names, no characters Windows does not allow; not the install folder or anything inside it. The same rule as common.ps1
        // Test-SecondBackupFolder. Whether the folder exists is checked when saving from the panel and again on every copy.
        internal static bool IsValidSecondBackupFolder(string s) { return IsValidBackupFolder(s); }

        internal const int MaxBackupFolders = 5;

        // BackupFolders: at most 5 valid folders; invalid entries dropped one by one, duplicates (case-insensitive, a trailing \ ignored)
        // removed. The same rule as common.ps1 Get-ValidBackupFolders.
        internal static List<string> NormalizeBackupFolders(object[] list)
        {
            var r = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (list == null) return r;
            foreach (var o in list)
            {
                if (r.Count >= MaxBackupFolders) break;
                var f = o as string;
                if (!IsValidBackupFolder(f)) continue;
                if (seen.Add(f.TrimEnd('\\'))) r.Add(f);
            }
            return r;
        }

        // A backup folder (BackupFolders entry); also the rule of the 3.1 second backup folder.
        internal static bool IsValidBackupFolder(string s)
        {
            if (s == null || s.Length < 3 || s.Length > 200) return false;
            char d = s[0];
            if (!((d >= 'A' && d <= 'Z') || (d >= 'a' && d <= 'z')) || s[1] != ':' || s[2] != '\\' || s.Contains("\\\\")) return false;
            var rest = s.Substring(3);
            if (rest.EndsWith("\\")) rest = rest.Substring(0, rest.Length - 1);
            if (rest.Length > 0)
                foreach (var part in rest.Split('\\'))
                {
                    if (part.Length == 0 || part == "." || part == ".." || part.EndsWith(".") || part.EndsWith(" ")) return false;
                    if (part.IndexOfAny("<>:\"/|?*".ToCharArray()) >= 0 || part.Any(ch => ch < 32)) return false;
                    if (Regex.IsMatch(part, @"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)) return false;
                }
            var folder = s.TrimEnd('\\') + "\\";
            var root = RootDir.TrimEnd('\\') + "\\";
            return !folder.StartsWith(root, StringComparison.OrdinalIgnoreCase);
        }

        // Scheduled nightly stop (applied by server-host.ps1): off by default; the time is "HH:mm" (local, 24-hour clock).
        const string DefaultScheduledStopTime = "23:00";

        // "HH:mm" with 00:00-23:59 (the same rule as common.ps1 Test-ScheduledStopTime).
        static bool IsValidStopTime(string s)
        {
            if (s == null || s.Length != 5 || s[2] != ':') return false;
            foreach (int i in new[] { 0, 1, 3, 4 }) if (s[i] < '0' || s[i] > '9') return false;
            int h = (s[0] - '0') * 10 + (s[1] - '0'), m = (s[3] - '0') * 10 + (s[4] - '0');
            return h <= 23 && m <= 59;
        }

        // A JSON number that is one of MinimapIntervalOptions (a string is not accepted, as in common.ps1); null otherwise.
        static int? MinimapIntervalOrNull(object o)
        {
            if (o is string) return null;
            int? n = ToIntOrNull(o);
            return n.HasValue && MinimapIntervalOptions.Contains(n.Value) ? n : null;
        }

        // A JSON number that is one of RunningBackupHoursOptions (a string is not accepted, as in common.ps1); 0 (off) otherwise.
        static int RunningBackupHoursOrZero(object o)
        {
            if (o is string) return 0;
            int? n = ToIntOrNull(o);
            return n.HasValue && RunningBackupHoursOptions.Contains(n.Value) ? n.Value : 0;
        }

        static string MinimapLocalOnly
        {
            get { return T("Dünya haritası ayarları yalnızca sunucu bilgisayarından değiştirilebilir.", "The world map settings can only be changed on the server computer."); }
        }

        static string DefaultWelcome(string language) { return language == "en" ? DefaultWelcomeEn : DefaultWelcomeTr; }

        static bool IsDefaultWelcome(string m)
        {
            return string.Equals(m, DefaultWelcomeTr, StringComparison.Ordinal) || string.Equals(m, DefaultWelcomeEn, StringComparison.Ordinal);
        }

        // Language in the management settings ("tr" or "en"; "tr" if Language is missing or invalid).
        static string LanguageOf(Dictionary<string, object> a) { return Localization.NormalizeLanguage(ValueOf(a, "Language")); }

        // ChangePowerPlan: switch to the High performance plan when the server starts and do not sleep when the lid is closed on AC power
        // (applied by server-host.ps1)? Off if missing or invalid.
        static bool ShouldChangePowerPlan(Dictionary<string, object> a)
        {
            var o = ValueOf(a, "ChangePowerPlan");
            return o is bool && (bool)o;
        }

        static string WelcomeLengthError
        {
            get { return T("Hoş geldin mesajı 1 ile 200 karakter arasında olmalı.", "The welcome message must be 1 to 200 characters long."); }
        }

        // Returns an error text if invalid; if valid, returns null and m holds the cleaned text.
        static string ValidateWelcome(ref string m)
        {
            m = (m ?? "").Trim();
            if (m.Length == 0 || m.Length > 200) return WelcomeLengthError;
            if (m.Any(char.IsControl)) return T("Hoş geldin mesajı tek satır olmalı.", "The welcome message must be a single line.");
            return null;
        }

        // The known keys are always present (with the default if missing or invalid); other keys in the file are kept.
        // Language and ChangePowerPlan are only present if they are in the file (corrected to "tr" and false if invalid); if missing they
        // are not added and count as "tr" / off (see LanguageOf, ShouldChangePowerPlan). So the panel does not write false by itself
        // for a missing ChangePowerPlan in an updated older install (the setup update writes true in that case).
        // Anyone changing the file holds managementSettingsLock during read-modify-write and uses ReadManagementSettingsForUpdate.
        static Dictionary<string, object> ReadManagementSettings()
        {
            return NormalizeManagementSettings(ReadJson(ManagementSettingsFile) as Dictionary<string, object>);
        }

        // Settings to be changed and written back: UnreadableFileException if the file exists but cannot be read (see ReadJsonObjectForUpdate); so
        // an unreadable file is not overwritten with defaults (e.g. without the PIN).
        static Dictionary<string, object> ReadManagementSettingsForUpdate()
        {
            return NormalizeManagementSettings(ReadJsonObjectForUpdate(ManagementSettingsFile));
        }

        static Dictionary<string, object> NormalizeManagementSettings(Dictionary<string, object> raw)
        {
            var a = new Dictionary<string, object>();
            int? minutes = ToIntOrNull(ValueOf(raw, "AutoShutdownMinutes"));
            a["AutoShutdownMinutes"] = minutes.HasValue && AutoShutdownOptions.Contains(minutes.Value) ? minutes.Value : DefaultAutoShutdown;
            object o = ValueOf(raw, "WelcomeEnabled");
            a["WelcomeEnabled"] = o is bool ? (bool)o : true;
            o = ValueOf(raw, "Language");
            if (o != null) a["Language"] = Localization.NormalizeLanguage(o);
            o = ValueOf(raw, "ChangePowerPlan");
            if (o != null) a["ChangePowerPlan"] = o is bool && (bool)o;
            var text = ValueOf(raw, "WelcomeText") as string;
            a["WelcomeText"] = text != null && ValidateWelcome(ref text) == null && !IsDefaultWelcome(text)
                ? text : DefaultWelcome(LanguageOf(a));
            o = ValueOf(raw, "InternetEnabled");
            a["InternetEnabled"] = o is bool ? (bool)o : false;
            o = ValueOf(raw, "ScheduledStopEnabled");
            a["ScheduledStopEnabled"] = o is bool && (bool)o;
            var stopTime = ValueOf(raw, "ScheduledStopTime") as string;
            a["ScheduledStopTime"] = IsValidStopTime(stopTime) ? stopTime : DefaultScheduledStopTime;
            // Backup folders (BackupFolders, 3.3): if the key is missing, the 3.1 SecondBackupFolder is the list; SecondBackupFolder is
            // always the first entry (written too, for 3.1). The same rule as common.ps1.
            var folderList = ValueOf(raw, "BackupFolders");
            List<string> folders;
            if (folderList != null) folders = NormalizeBackupFolders(folderList as object[] ?? (folderList as System.Collections.ArrayList != null ? ((System.Collections.ArrayList)folderList).ToArray() : null));
            else
            {
                var secondFolder = ValueOf(raw, "SecondBackupFolder") as string;
                folders = IsValidBackupFolder(secondFolder) ? new List<string> { secondFolder } : new List<string>();
            }
            a["BackupFolders"] = folders.ToArray();
            a["SecondBackupFolder"] = folders.Count > 0 ? folders[0] : "";
            // Panel update notice: on if missing or invalid (the same rule as common.ps1).
            o = ValueOf(raw, "UpdateCheckEnabled");
            a["UpdateCheckEnabled"] = o is bool ? (bool)o : true;
            // World map: off if missing or invalid; interval 15 minutes if missing or not one of the options (the same rule as common.ps1).
            o = ValueOf(raw, "MinimapEnabled");
            a["MinimapEnabled"] = o is bool && (bool)o;
            int? interval = MinimapIntervalOrNull(ValueOf(raw, "MinimapIntervalMinutes"));
            a["MinimapIntervalMinutes"] = interval.HasValue ? interval.Value : DefaultMinimapInterval;
            // 3D view: the user's own copy of the vanilla resource pack ("" = none, flat colours).
            var packPath = ValueOf(raw, "World3DPackPath") as string;
            a["World3DPackPath"] = IsValidPackPath(packPath) ? packPath : "";
            // Edition (switched only while the server is off, see /api/edition) and Java server memory.
            a["ServerEdition"] = NormalizeEdition(ValueOf(raw, "ServerEdition"));
            int? memory = JavaMemoryOrNull(ValueOf(raw, "JavaMemoryMB"));
            a["JavaMemoryMB"] = memory.HasValue ? memory.Value : DefaultJavaMemory;
            // Bedrock players on the Java server (Geyser + Floodgate): off if missing or invalid; changed only through /api/java/geyser.
            o = ValueOf(raw, "JavaGeyserEnabled");
            a["JavaGeyserEnabled"] = o is bool && (bool)o;
            // Cloud backup accounts: upload after backups (set by sign-in and sign-out; the switch pauses and resumes).
            o = ValueOf(raw, "CloudGoogleEnabled");
            a["CloudGoogleEnabled"] = o is bool && (bool)o;
            o = ValueOf(raw, "CloudOneDriveEnabled");
            a["CloudOneDriveEnabled"] = o is bool && (bool)o;
            // Automatic server updates before each start (auto-update.ps1): off if missing or invalid (the same rule as common.ps1).
            o = ValueOf(raw, "AutoUpdateEnabled");
            a["AutoUpdateEnabled"] = o is bool && (bool)o;
            // Idle restart to update while the server runs (only used while AutoUpdateEnabled is on): off if missing or invalid.
            o = ValueOf(raw, "AutoUpdateRestartEnabled");
            a["AutoUpdateRestartEnabled"] = o is bool && (bool)o;
            var restartRaw = ValueOf(raw, "AutoUpdateRestartMinutes");
            int? restartMinutes = restartRaw is string ? null : ToIntOrNull(restartRaw);   // a number only, like common.ps1
            a["AutoUpdateRestartMinutes"] = restartMinutes.HasValue && AutoUpdateRestartOptions.Contains(restartMinutes.Value) ? restartMinutes.Value : DefaultAutoUpdateRestart;
            // Player statistics (the server manager logs each session): on if missing or invalid (the same rule as common.ps1).
            o = ValueOf(raw, "PlayerStatsEnabled");
            a["PlayerStatsEnabled"] = !(o is bool) || (bool)o;
            // Crash auto-restart: off if missing or invalid (a feature never starts the server unless the user turned it on).
            o = ValueOf(raw, "CrashRestartEnabled");
            a["CrashRestartEnabled"] = o is bool && (bool)o;
            var sampleRaw = ValueOf(raw, "PositionSampleMs");
            int? sampleMs = sampleRaw is string ? null : ToIntOrNull(sampleRaw);   // a number only, like common.ps1
            a["PositionSampleMs"] = sampleMs.HasValue && PositionSampleOptions.Contains(sampleMs.Value) ? sampleMs.Value : DefaultPositionSample;
            // Backups while the server runs: off (0) if missing or invalid (the same rule as common.ps1).
            a["RunningBackupHours"] = RunningBackupHoursOrZero(ValueOf(raw, "RunningBackupHours"));
            // Phone access counts as on only while there is a valid PIN hash (the PIN itself is never stored).
            var pinHash = ValueOf(raw, "PinHash") as string;
            a["PinHash"] = pinHash != null && Access.IsValidPinHash(pinHash) ? pinHash : null;
            o = ValueOf(raw, "PhoneAccess");
            a["PhoneAccess"] = o is bool && (bool)o && a["PinHash"] != null;
            if (raw != null)
                foreach (var kv in raw)
                    if (!ManagementKeys.Any(k => string.Equals(k, kv.Key, StringComparison.OrdinalIgnoreCase))) a[kv.Key] = kv.Value;
            return a;
        }

        // Writes atomically (.tmp first, then replace). Non-ASCII characters are escaped, so non-English texts (e.g. Turkish) are not
        // garbled whatever encoding PowerShell reads the file with. The language written takes effect in the panel immediately.
        static void WriteManagementSettings(Dictionary<string, object> a)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            WriteTextWithRetry(ManagementSettingsFile, AsciiJson(s.Serialize(a)));
            SetLanguage(LanguageOf(a));
        }

        // GET /api/management. The language and power plan settings are given both like the panel's other keys (language, changePowerPlan) and
        // under their names in the settings file (Language, ChangePowerPlan); POST accepts both.
        static Dictionary<string, object> GetManagementInfo()
        {
            var a = ReadManagementSettings();
            var d = new Dictionary<string, object>();
            d["autoShutdownMinutes"] = a["AutoShutdownMinutes"];
            d["welcomeEnabled"] = a["WelcomeEnabled"];
            d["welcomeText"] = a["WelcomeText"];
            d["internetEnabled"] = a["InternetEnabled"];
            d["scheduledStopEnabled"] = a["ScheduledStopEnabled"];
            d["scheduledStopTime"] = a["ScheduledStopTime"];
            d["secondBackupFolder"] = a["SecondBackupFolder"];
            d["backupFolders"] = a["BackupFolders"];
            d["updateCheckEnabled"] = a["UpdateCheckEnabled"];
            d["minimapEnabled"] = a["MinimapEnabled"];
            d["minimapIntervalMinutes"] = a["MinimapIntervalMinutes"];
            d["world3dPackPath"] = a["World3DPackPath"];
            d["serverEdition"] = a["ServerEdition"];
            d["javaMemoryMB"] = a["JavaMemoryMB"];
            d["javaGeyserEnabled"] = a["JavaGeyserEnabled"];
            d["cloudGoogleEnabled"] = a["CloudGoogleEnabled"];
            d["cloudOneDriveEnabled"] = a["CloudOneDriveEnabled"];
            d["autoUpdateEnabled"] = a["AutoUpdateEnabled"];
            d["autoUpdateRestartEnabled"] = a["AutoUpdateRestartEnabled"];
            d["autoUpdateRestartMinutes"] = a["AutoUpdateRestartMinutes"];
            d["playerStatsEnabled"] = a["PlayerStatsEnabled"];
            d["crashRestartEnabled"] = a["CrashRestartEnabled"];
            d["positionSampleMs"] = a["PositionSampleMs"];
            d["runningBackupHours"] = a["RunningBackupHours"];
            var language = LanguageOf(a);
            bool power = ShouldChangePowerPlan(a);
            d["language"] = language;
            d["Language"] = language;
            d["changePowerPlan"] = power;
            d["ChangePowerPlan"] = power;
            var r = new Dictionary<string, object>();
            r["values"] = d;
            r["appVersion"] = PanelVersion;
            r["appUpdate"] = GetAppUpdateNotice((bool)a["UpdateCheckEnabled"]);
            r["appUpdateResult"] = GetAppUpdateResult();
            return r;
        }

        static Dictionary<string, object> SaveManagement(Dictionary<string, object> g, bool local)
        {
            lock (operationLock)
            lock (managementSettingsLock)
            {
                var incoming = ValueOf(g, "values") as Dictionary<string, object>;
                if (incoming == null || incoming.Count == 0) return Result(false, NoChanges);
                var a = ReadManagementSettingsForUpdate();
                bool powerChanged = false;
                string startAtlas = null;
                // If only the power plan setting was sent, "within a few seconds" is not said (that setting applies on the next start).
                bool otherSetting = incoming.Keys.Any(k => k != "changePowerPlan" && k != "ChangePowerPlan" && k != "updateCheckEnabled" && k != "world3dPackPath" && k != "autoUpdateEnabled");
                foreach (var kv in incoming)
                {
                    switch (kv.Key)
                    {
                        case "autoShutdownMinutes":
                            {
                                int? minutes = ToIntOrNull(kv.Value);
                                if (!minutes.HasValue || !AutoShutdownOptions.Contains(minutes.Value))
                                    return Result(false, T("Otomatik kapanma süresi geçersiz.", "Invalid automatic shutdown time."));
                                a["AutoShutdownMinutes"] = minutes.Value;
                                break;
                            }
                        case "welcomeEnabled":
                            {
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["WelcomeEnabled"] = on.Value;
                                break;
                            }
                        case "welcomeText":
                            {
                                var text = kv.Value as string;
                                var error = text == null ? WelcomeLengthError : ValidateWelcome(ref text);
                                if (error != null) return Result(false, error);
                                a["WelcomeText"] = text;
                                break;
                            }
                        case "scheduledStopEnabled":
                            {
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["ScheduledStopEnabled"] = on.Value;
                                break;
                            }
                        case "scheduledStopTime":
                            {
                                var time = kv.Value as string;
                                if (!IsValidStopTime(time))
                                    return Result(false, T("Planlı kapanış saati SS:DD biçiminde olmalı (örn. 23:00).", "The scheduled stop time must be HH:MM (e.g. 23:00)."));
                                a["ScheduledStopTime"] = time;
                                break;
                            }
                        case "secondBackupFolder":
                            {
                                // Only from the server computer (a phone must not pick where backups are written or which old backups get deleted).
                                if (!local) return Result(false, T("İkinci yedek klasörü yalnızca sunucu bilgisayarından değiştirilebilir.", "The second backup folder can only be changed on the server computer."));
                                var folder = kv.Value as string;
                                if (folder == null) return Result(false, InvalidValue);
                                folder = folder.Trim();
                                if (folder.Length > 0)
                                {
                                    if (!IsValidSecondBackupFolder(folder))
                                        return Result(false, T("İkinci yedek klasörü, kurulum klasörünün dışında tam bir yol olmalı (örn. D:\\Yedekler); ağ yolları kabul edilmez.",
                                            "The second backup folder must be a full path outside the install folder (e.g. D:\\Backups); network paths are not accepted."));
                                    if (!Directory.Exists(folder))
                                        return Result(false, T("Klasör bulunamadı. Sürücüyü takın ya da klasörü oluşturup yeniden deneyin.", "Folder not found. Connect the drive or create the folder, then try again."));
                                }
                                a["BackupFolders"] = folder.Length > 0 ? new[] { folder } : new string[0];
                                a["SecondBackupFolder"] = folder;
                                break;
                            }
                        case "backupFolders":
                            {
                                if (!local) return Result(false, T("Yedek klasörleri yalnızca sunucu bilgisayarından değiştirilebilir.", "The backup folders can only be changed on the server computer."));
                                var items = kv.Value as object[] ?? (kv.Value is System.Collections.ArrayList ? ((System.Collections.ArrayList)kv.Value).ToArray() : null);
                                if (items == null || items.Length > MaxBackupFolders)
                                    return Result(false, T("En fazla " + MaxBackupFolders + " yedek klasörü seçilebilir.", "At most " + MaxBackupFolders + " backup folders can be chosen."));
                                var chosen = new List<string>();
                                var seenFolders = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                                foreach (var item in items)
                                {
                                    var folder = item as string;
                                    if (folder == null) return Result(false, InvalidValue);
                                    folder = folder.Trim();
                                    if (!IsValidBackupFolder(folder))
                                        return Result(false, T("Yedek klasörü, kurulum klasörünün dışında tam bir yol olmalı (örn. D:\\Yedekler); ağ yolları kabul edilmez: ", "A backup folder must be a full path outside the install folder (e.g. D:\\Backups); network paths are not accepted: ") + folder);
                                    if (!seenFolders.Add(folder.TrimEnd('\\'))) continue;
                                    if (!Directory.Exists(folder) && !(BackupFolderAllowedToCreate != null && BackupFolderAllowedToCreate(folder)))
                                        return Result(false, T("Klasör bulunamadı. Sürücüyü takın ya da klasörü oluşturup yeniden deneyin: ", "Folder not found. Connect the drive or create the folder, then try again: ") + folder);
                                    chosen.Add(folder);
                                }
                                foreach (var folder in chosen)
                                    if (!Directory.Exists(folder))
                                        try { Directory.CreateDirectory(folder); }
                                        catch (Exception e) { return Result(false, T("Klasör oluşturulamadı: ", "Could not create the folder: ") + folder + " (" + e.Message + ")"); }
                                a["BackupFolders"] = chosen.ToArray();
                                a["SecondBackupFolder"] = chosen.Count > 0 ? chosen[0] : "";
                                break;
                            }
                        case "cloudGoogleEnabled":
                        case "cloudOneDriveEnabled":
                            {
                                if (!local) return Result(false, T("Bulut yedeği yalnızca sunucu bilgisayarından değiştirilebilir.", "Cloud backup can only be changed on the server computer."));
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                var provider = kv.Key == "cloudGoogleEnabled" ? MinecraftServerPanel.Cloud.Providers.Google : MinecraftServerPanel.Cloud.Providers.OneDrive;
                                if (on.Value && !MinecraftServerPanel.Cloud.TokenStore.Exists(cloudDataDir, provider))
                                    return Result(false, T("Önce hesapla oturum açın.", "Sign in with the account first."));
                                a[MinecraftServerPanel.Cloud.Providers.SettingKey(provider)] = on.Value;
                                break;
                            }
                        case "autoUpdateEnabled":
                            {
                                // Only from the server computer: it downloads and installs server software on this computer.
                                if (!local) return Result(false, T("Otomatik güncelleme yalnızca sunucu bilgisayarından değiştirilebilir.", "Automatic updates can only be changed on the server computer."));
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["AutoUpdateEnabled"] = on.Value;
                                break;
                            }
                        case "autoUpdateRestartEnabled":
                            {
                                // Only from the server computer: it stops a running server to update it.
                                if (!local) return Result(false, T("Otomatik güncelleme yalnızca sunucu bilgisayarından değiştirilebilir.", "Automatic updates can only be changed on the server computer."));
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["AutoUpdateRestartEnabled"] = on.Value;
                                break;
                            }
                        case "autoUpdateRestartMinutes":
                            {
                                if (!local) return Result(false, T("Otomatik güncelleme yalnızca sunucu bilgisayarından değiştirilebilir.", "Automatic updates can only be changed on the server computer."));
                                int? minutes = ToIntOrNull(kv.Value);
                                if (!minutes.HasValue || !AutoUpdateRestartOptions.Contains(minutes.Value)) return Result(false, InvalidValue);
                                a["AutoUpdateRestartMinutes"] = minutes.Value;
                                break;
                            }
                        case "playerStatsEnabled":
                            {
                                // Only from the server computer: whether this computer records who plays when.
                                if (!local) return Result(false, StatsLocalOnly);
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["PlayerStatsEnabled"] = on.Value;
                                break;
                            }
                        case "crashRestartEnabled":
                            {
                                // Only from the server computer: it makes the server start again by itself.
                                if (!local) return Result(false, T("Çökünce yeniden başlatma ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "The crash restart setting can only be changed on the server computer."));
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["CrashRestartEnabled"] = on.Value;
                                break;
                            }
                        case "positionSampleMs":
                            {
                                // Only from the server computer: a short interval costs CPU on this computer.
                                if (!local) return Result(false, StatsLocalOnly);
                                int? ms = kv.Value is string ? null : ToIntOrNull(kv.Value);
                                if (!ms.HasValue || !PositionSampleOptions.Contains(ms.Value)) return Result(false, InvalidValue);
                                a["PositionSampleMs"] = ms.Value;
                                break;
                            }
                        case "runningBackupHours":
                            {
                                // Only from the server computer: it pauses the world saves and uses disk space on this computer.
                                if (!local) return Result(false, T("Çalışırken yedek ayarı yalnızca sunucu bilgisayarından değiştirilebilir.", "Backups while running can only be changed on the server computer."));
                                int? hours = kv.Value is string ? null : ToIntOrNull(kv.Value);   // a number only, like common.ps1
                                if (!hours.HasValue || !RunningBackupHoursOptions.Contains(hours.Value)) return Result(false, InvalidValue);
                                a["RunningBackupHours"] = hours.Value;
                                break;
                            }
                        case "updateCheckEnabled":
                            {
                                // Only from the server computer (like the second backup folder); phones still see the notice.
                                if (!local) return Result(false, T("Güncelleme denetimi yalnızca sunucu bilgisayarından değiştirilebilir.", "The update check can only be changed on the server computer."));
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["UpdateCheckEnabled"] = on.Value;
                                break;
                            }
                        case "minimapEnabled":
                            {
                                // Only from the server computer (the map costs disk space and CPU on this computer).
                                if (!local) return Result(false, MinimapLocalOnly);
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                a["MinimapEnabled"] = on.Value;
                                break;
                            }
                        case "minimapIntervalMinutes":
                            {
                                if (!local) return Result(false, MinimapLocalOnly);
                                int? minutes = MinimapIntervalOrNull(kv.Value);
                                if (!minutes.HasValue)
                                    return Result(false, T("Harita yenileme aralığı geçersiz.", "Invalid map refresh interval."));
                                a["MinimapIntervalMinutes"] = minutes.Value;
                                break;
                            }
                        case "world3dPackPath":
                            {
                                // Only from the server computer (a phone must not make the panel read files of this computer).
                                if (!local) return Result(false, T("3B görünümün doku paketi yalnızca sunucu bilgisayarından seçilebilir.", "The 3D view's texture pack can only be chosen on the server computer."));
                                var pack = kv.Value as string;
                                if (pack == null) return Result(false, InvalidValue);
                                pack = pack.Trim().Trim('"');
                                if (pack.Length > 0)
                                {
                                    bool zip = pack.EndsWith(".zip", StringComparison.OrdinalIgnoreCase) || pack.EndsWith(".mcpack", StringComparison.OrdinalIgnoreCase);
                                    if (!IsValidPackPath(pack))
                                        return Result(false, T("Doku paketi tam bir yol olmalı (örn. D:\\bedrock-samples ya da D:\\bedrock-samples.zip); ağ yolları kabul edilmez.",
                                            "The texture pack must be a full path (e.g. D:\\bedrock-samples or D:\\bedrock-samples.zip); network paths are not accepted."));
                                    if (!Directory.Exists(pack) && !(zip && File.Exists(pack)))
                                        return Result(false, T("Doku paketi bulunamadı: bir klasör ya da .zip dosyası seçin.", "Texture pack not found: choose a folder or a .zip file."));
                                }
                                if (pack.Length > 0 && (pack != (string)a["World3DPackPath"] || World3DAtlasKey(pack, World3DAtlasRun()) == null)) startAtlas = pack;
                                a["World3DPackPath"] = pack;
                                break;
                            }
                        case "javaMemoryMB":
                            {
                                int? mb = JavaMemoryOrNull(kv.Value);
                                if (!mb.HasValue) return Result(false, T("Java sunucusunun bellek miktarı geçersiz.", "Invalid memory size for the Java server."));
                                var memoryError = CheckJavaMemory(mb.Value);
                                if (memoryError != null) return Result(false, memoryError);
                                a["JavaMemoryMB"] = mb.Value;
                                break;
                            }
                        case "internetEnabled":
                            {
                                // Online play is turned on/off in its own section; the same value is ignored.
                                bool? on = ToBoolOrNull(kv.Value);
                                if (on.HasValue && on.Value == (bool)a["InternetEnabled"]) break;
                                return Result(false, T("İnternetten katılım bu bölümden değiştirilemez.", "Online play can't be changed from this section."));
                            }
                        case "language":
                        case "Language":
                            {
                                // Only "tr" or "en" (exact).
                                var language = kv.Value as string;
                                if (language != "tr" && language != "en") return Result(false, T("Dil \"tr\" ya da \"en\" olmalı.", "The language must be \"tr\" or \"en\"."));
                                a["Language"] = language;
                                break;
                            }
                        case "changePowerPlan":
                        case "ChangePowerPlan":
                            {
                                bool? on = ToBoolOrNull(kv.Value);
                                if (!on.HasValue) return Result(false, InvalidValue);
                                if (on.Value != ShouldChangePowerPlan(a)) powerChanged = true;
                                a["ChangePowerPlan"] = on.Value;
                                break;
                            }
                        default:
                            return Result(false, ReadOnlySetting(kv.Key));
                    }
                }
                WriteManagementSettings(a);   // if the language changed, texts from here on (including this response) are in the new language
                var message = T("Kaydedildi.", "Saved.");
                if (startAtlas != null)
                {
                    lock (world3dLock) world3dAtlasTried = startAtlas;
                    if (world3dAtlasStarter(startAtlas)) message += T(" Doku atlası hazırlanıyor.", " Preparing the texture atlas.");
                }
                if (IsHostRunning())
                {
                    if (otherSetting) message += T(" Sunucu birkaç saniye içinde yeni ayarı kullanır.", " The server picks up the new setting in a few seconds.");
                    if (powerChanged)
                        message += T(" Güç planı ayarı sunucunun bir sonraki açılışında geçerli olur.", " The power plan setting takes effect the next time the server starts.");
                }
                return Result(true, message);
            }
        }

        // ---------------------------------------------------------------- Online play (playit.gg)
        // Setup is only done from this computer: the panel starts internet.ps1 as a hidden process independent of itself
        // (-Operation Download: downloads and verifies the playit agent; Link: links it to a playit.gg account; Reset: removes
        // the link). The script writes its progress to setup.json and holds the Local\MinecraftServerPanel.Internet lock while it runs (one
        // operation at a time). Only the server manager runs the playit agent (playitd): if InternetEnabled is on it starts
        // it once the server is ready and writes its state to the Internet record in status.json. The panel never reads the secret key
        // (playit.toml); it gives the account claim URL to local requests only.

        // %LOCALAPPDATA%\MinecraftServerPanel\playit (same rule as $InternetDataDir in common.ps1).
        static string InternetDataDir()
        {
            string rootDir = null;
            try { rootDir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData); }
            catch { }
            if (string.IsNullOrEmpty(rootDir)) rootDir = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (string.IsNullOrEmpty(rootDir)) rootDir = AppDir;
            return Path.Combine(rootDir, "MinecraftServerPanel", "playit");
        }

        static string PlayitToml { get { return Path.Combine(internetDataDir, "playit.toml"); } }      // secret key: only its existence is checked
        static string InternetFile { get { return Path.Combine(internetDataDir, "internet.json"); } }
        static string SetupFile { get { return Path.Combine(internetDataDir, "setup.json"); } }
        static string CancelMarkerFile { get { return Path.Combine(internetDataDir, "cancel"); } }

        static string InternetBusy { get { return T("Başka bir internet işlemi sürüyor.", "Another online play operation is in progress."); } }
        static string AllowlistRequired
        {
            get
            {
                return T("İnternetten katılım için önce 'İzinli oyuncular' listesini açın ve en az bir oyuncu ekleyin.",
                    "To use online play, first turn on the allowlist and add at least one player.");
            }
        }
        static readonly TimeSpan InternetFirstRecordTimeout = TimeSpan.FromSeconds(10);
        static readonly TimeSpan ResetTimeout = TimeSpan.FromSeconds(30);

        // Has playitd.exe been downloaded? (It must have the pinned version's size; its hash and signature are checked during the download.)
        static bool IsAgentReady()
        {
            try
            {
                var f = new FileInfo(PlayitExe);
                return f.Exists && f.Length == Internet.AgentSize;
            }
            catch { return false; }
        }

        // Is this computer linked to a playit.gg account? The file's content (the secret key) is not read.
        static bool IsAccountLinked()
        {
            try { return File.Exists(PlayitToml); }
            catch { return false; }
        }

        static bool IsInternetOperationRunning()
        {
            try { return MutexExists(InternetMutexName); }
            catch (UnauthorizedAccessException) { return true; }   // the lock exists but this process cannot open it
        }

        static Dictionary<string, object> ReadSetupRecord() { return ReadJson(SetupFile) as Dictionary<string, object>; }
        static Dictionary<string, object> ReadInternetRecord() { return ReadJson(InternetFile) as Dictionary<string, object>; }

        // /api/status "internet" and GET /api/internet "tunnel". If the server manager is running, from the Internet record in
        // status.json; if not, status "off" ("error" if this install's playit agent is still running) and the last known address
        // from internet.json (internetRecord is only read then).
        static Dictionary<string, object> GetInternetInfo(Dictionary<string, object> settings, bool host, Dictionary<string, object> status, Dictionary<string, object> internetRecord)
        {
            var inner = host ? ValueOf(status, "Internet") as Dictionary<string, object> : null;
            return Internet.TunnelSummary((bool)settings["InternetEnabled"], host, inner, host ? Str(status, "Status") : null,
                host ? null : ValueOf(internetRecord, "LastAddress") as string, !host && PlayitProcessIds().Count > 0);
        }

        // The lock is checked first, then the file; if the file says "running" but there is no lock, check once more (a new
        // operation may have started right then). So a running operation never looks "interrupted".
        static Dictionary<string, object> GetSetupInfo(bool local)
        {
            bool running = IsInternetOperationRunning();
            var k = ReadSetupRecord();
            if (!running && Internet.StageName(k) == "running") running = IsInternetOperationRunning();
            return Internet.SetupSummary(k, running, local);
        }

        // GET /api/internet
        static Dictionary<string, object> GetInternetStatus(bool local)
        {
            var mgmtSettings = ReadManagementSettings();
            bool host = IsHostRunning();
            var internetRecord = ReadInternetRecord();
            var r = new Dictionary<string, object>();
            r["on"] = (bool)mgmtSettings["InternetEnabled"];
            r["agent"] = IsAgentReady();
            r["agentVersion"] = Internet.AgentVersion;
            r["agentSize"] = Internet.AgentSize;
            r["account"] = IsAccountLinked();
            r["allowlistEnabled"] = ReadProperty("allow-list") == "true";
            r["setup"] = GetSetupInfo(local);
            r["tunnel"] = GetInternetInfo(mgmtSettings, host, host ? ReadStatus() : null, internetRecord);
            r["agentId"] = Internet.AgentId(internetRecord);
            return r;
        }

        // Changes InternetEnabled in management-settings.json (read-modify-write; other settings, including the PIN hash, are kept).
        static void WriteInternetSetting(bool on)
        {
            lock (managementSettingsLock)
            {
                var a = ReadManagementSettingsForUpdate();
                if ((bool)a["InternetEnabled"] == on) return;
                a["InternetEnabled"] = on;
                WriteManagementSettings(a);
            }
        }

        // POST /api/internet { on } (local or phone session). To turn it on, setup must be complete and the allowlist on, with
        // at least one player in it (so not everyone on the internet can join). Turning it off is always allowed. Turning the allowlist off
        // (EnableAllowlist) also checks InternetEnabled under operationLock, so the two cannot interfere.
        static Dictionary<string, object> SetInternet(Dictionary<string, object> g)
        {
            bool? on = ToBoolOrNull(ValueOf(g, "on"));
            if (!on.HasValue) return Result(false, InvalidRequest);
            lock (operationLock)
            {
                if (!on.Value)
                {
                    WriteInternetSetting(false);
                    return Result(true, T("Kapatıldı.", "Turned off."));
                }
                if (IsInternetOperationRunning()) return Result(false, InternetBusy);
                if (!IsAgentReady() || !IsAccountLinked()) return Result(false, T("Önce kurulum adımlarını tamamlayın.", "Complete the setup steps first."));
                if (ReadProperty("allow-list") != "true") return Result(false, AllowlistRequired);
                var list = ReadAllowlist();
                if (list == null) return Result(false, AllowlistUnreadable);
                if (!list.Any(e => EntryName(e).Length > 0)) return Result(false, AllowlistRequired);
                WriteInternetSetting(true);
                return Result(true, IsHostRunning()
                    ? T("Açıldı. Adres birkaç saniye içinde burada görünür.", "Turned on. The address appears here in a few seconds.")
                    : T("Açıldı. Sunucu açılınca internetten katılım da başlar.", "Turned on. Online play starts when the server starts."));
            }
        }

        // Can a setup operation be started? null if so, otherwise the reason.
        static string GetInternetBlocker()
        {
            if (IsInternetOperationRunning()) return InternetBusy;
            if (!File.Exists(InternetScript)) return T("İnternet betiği (internet.ps1) bulunamadı; uygulamayı yeniden kurun.", "The online play script (internet.ps1) was not found; reinstall the app.");
            return null;
        }

        // Waits for the setup.json record of the internet.ps1 process with the given pid: until the final stage (done/error/cancel) if endUntil,
        // otherwise until its first record. Stops if the process exits or time runs out; returns the last record of this operation it saw (or null).
        static Dictionary<string, object> WaitForSetupRecord(Process p, DateTime start, DateTime endUtc, bool endUntil)
        {
            int pid = p.Id;
            Dictionary<string, object> last = null;
            while (true)
            {
                var k = ReadSetupRecord();
                if (k != null && Internet.IsThisOperation(k, pid, start))
                {
                    last = k;
                    if (!endUntil || Internet.StageName(k) != "running") return k;
                }
                bool done;
                try { done = p.HasExited; }
                catch { done = true; }
                if (done)
                {
                    k = ReadSetupRecord();   // it may have written just before exiting
                    return k != null && Internet.IsThisOperation(k, pid, start) ? k : last;
                }
                if (DateTime.UtcNow >= endUtc) return last;
                Thread.Sleep(150);
            }
        }

        static Dictionary<string, object> SetupResult(Dictionary<string, object> k, string okMessage, string errorMessage)
        {
            bool done = Internet.StageName(k) == "done";
            return Result(done, Internet.LastMessage(k) ?? (done ? okMessage : errorMessage));
        }

        // Starts internet.ps1 hidden and independent of the panel: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass
        // -WindowStyle Hidden -File "<app>\internet.ps1" -Operation <operation> (keeps running if the panel exits). The caller holds
        // operationLock. Waits (at most 10 s) for the script to write its first record for this operation, so status queries right after it
        // do not show the previous operation's record. Returns null if the script started: p is set (the caller disposes it), firstRecord is this
        // operation's first record we saw (null if it started slowly). If it could not be started, returns the result (p is null).
        static Dictionary<string, object> StartInternetScript(string operation, out Process p, out DateTime start, out Dictionary<string, object> firstRecord)
        {
            p = null;
            firstRecord = null;
            start = DateTime.Now;
            Process s;
            try
            {
                s = StartHiddenPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + InternetScript + "\" -Operation " + operation);
            }
            catch (Exception e)
            {
                LogError(e);
                return Result(false, T("İnternet işlemi başlatılamadı.", "The online play operation could not be started."));
            }
            firstRecord = WaitForSetupRecord(s, start, DateTime.UtcNow.Add(InternetFirstRecordTimeout), false);
            bool done;
            try { done = s.HasExited; }
            catch { done = true; }
            if (firstRecord == null && done)
            {
                var k = ReadSetupRecord();   // it may have written and exited just as time ran out
                if (k != null && Internet.IsThisOperation(k, s.Id, start)) firstRecord = k;
            }
            if (firstRecord != null || !done) { p = s; return null; }   // it wrote a record, or started slowly but is still running
            int code = -1;
            try { code = s.ExitCode; }
            catch { }
            s.Dispose();
            if (code == 3) return Result(false, InternetBusy);   // internet.ps1: the lock is held by another operation, nothing was written
            return Result(false, T("İnternet işlemi başlatılamadı (çıkış kodu " + code + ").", "The online play operation could not be started (exit code " + code + ")."));
        }

        // Download and account linking continue in the background: if the script started, the start message is returned (even if it already
        // finished successfully; the result is read like the others from the setup record in GET /api/internet). If it ended at once with an error or cancel, that result is returned.
        static Dictionary<string, object> StartSetupOperation(string operation, string startMessage)
        {
            Process p;
            DateTime start;
            Dictionary<string, object> first;
            var error = StartInternetScript(operation, out p, out start, out first);
            if (error != null) return error;
            p.Dispose();
            var stage = Internet.StageName(first);
            if (stage == "error" || stage == "cancel") return SetupResult(first, null, T("İnternet işlemi tamamlanamadı.", "The online play operation could not be completed."));
            return Result(true, startMessage);
        }

        // POST /api/internet/install (local only): downloads and verifies the playit agent; progress in GET /api/internet.
        static Dictionary<string, object> InstallAgent()
        {
            lock (operationLock)
            {
                var block = GetInternetBlocker();
                if (block != null) return Result(false, block);
                return StartSetupOperation("Download", T("İndirme başladı.", "Download started."));
            }
        }

        // POST /api/internet/link (local only): the account claim URL is in GET /api/internet (for local requests only).
        static Dictionary<string, object> LinkAccount()
        {
            lock (operationLock)
            {
                var block = GetInternetBlocker();
                if (block != null) return Result(false, block);
                if (!IsAgentReady()) return Result(false, T("Önce playit aracını indirin.", "Download the playit agent first."));
                if (IsAccountLinked())
                    return Result(false, T("Bu bilgisayar zaten bir playit.gg hesabına bağlı. Önce bağlantıyı kaldırın.", "This computer is already linked to a playit.gg account. Unlink it first."));
                return StartSetupOperation("Link", T("Hesap bağlama başladı.", "Account linking started."));
            }
        }

        // POST /api/internet/cancel (local only): a cancel marker is left; internet.ps1 (download and account linking) checks it
        // in every loop, deletes the marker and ends with "cancel".
        static Dictionary<string, object> CancelInternetOperation()
        {
            if (!IsInternetOperationRunning()) return Result(true, T("Sürmekte olan bir internet işlemi yok.", "No online play operation is in progress."));
            try
            {
                Directory.CreateDirectory(internetDataDir);
                File.WriteAllBytes(CancelMarkerFile, new byte[0]);
            }
            catch (Exception e)
            {
                LogError(e);
                return Result(false, T("İptal edilemedi; yeniden deneyin.", "Could not cancel; please try again."));
            }
            return Result(true, T("İptal ediliyor…", "Cancelling…"));
        }

        // POST /api/internet/reset (local only): InternetEnabled is turned off first, then internet.ps1 -Operation Reset stops the running
        // playit agent and deletes the link files. The result is awaited for at most 30 s (operationLock is only held until the script
        // writes its first record; after that other setup operations see the script's lock and are rejected).
        static Dictionary<string, object> ResetInternet()
        {
            Process p;
            DateTime start, end;
            Dictionary<string, object> first;
            lock (operationLock)
            {
                var block = GetInternetBlocker();
                if (block != null) return Result(false, block);
                WriteInternetSetting(false);
                end = DateTime.UtcNow.Add(ResetTimeout);
                var error = StartInternetScript("Reset", out p, out start, out first);
                if (error != null) return error;
            }
            using (p)
            {
                // Returns at once if the first record is already a result.
                var k = WaitForSetupRecord(p, start, end, true);
                var stage = Internet.StageName(k);
                if (stage != null && stage != "running")
                    return SetupResult(k, T("Bağlantı kaldırıldı.", "Account unlinked."), T("Bağlantı kaldırılamadı.", "Could not unlink the account."));
                bool done;
                try { done = p.HasExited; }
                catch { done = true; }
                if (!done)
                    return Result(false, T("Bağlantı kaldırma 30 saniyede bitmedi; işlem arka planda sürüyor olabilir.",
                        "Unlinking did not finish within 30 seconds; it may still be running in the background."));
                int code = -1;
                try { code = p.ExitCode; }
                catch { }
                return Result(false, T("Bağlantı kaldırılamadı (çıkış kodu " + code + ").", "Could not unlink the account (exit code " + code + ")."));
            }
        }

        // POST /api/internet/retry (local or phone session): the server manager resets the tunnel attempt's
        // wait times and retries at once (the command is not passed to the server).
        static Dictionary<string, object> RetryInternet()
        {
            lock (operationLock)
            {
                if (!IsHostRunning()) return Result(false, T("Sunucu kapalı.", "The server is stopped."));
                WriteCommandFile("__INTERNET_RETRY__");
                return Result(true, T("Yeniden deneniyor…", "Retrying…"));
            }
        }

        // ---------------------------------------------------------------- Phone access
        // While on, the panel listens on all IPv4 addresses; phones on the same network sign in with a PIN (session cookie 30 days, extended
        // while used). Requests from this computer (127.0.0.1) need no PIN. Turning it on needs firewall rules (if missing they are
        // created once with administrator permission). While on, the panel does not exit by itself and starts in the background at Windows logon.

        // GET /api/session (no session needed). language: UI language ("tr" or "en"); the sign-in screen is shown in it too.
        static Dictionary<string, object> GetSessionInfo(Request i)
        {
            var r = new Dictionary<string, object>();
            r["local"] = i.IsLocal;
            r["loginRequired"] = !i.IsLocal && !IsSessionValid(i);
            r["phoneAccess"] = phoneAccess;
            r["language"] = Localization.Language;
            return r;
        }

        // Does the request have a valid session cookie? While phone access is off no session is valid.
        static bool IsSessionValid(Request i)
        {
            if (!phoneAccess) return false;
            string cookie;
            if (!i.Headers.TryGetValue("Cookie", out cookie)) return false;
            var token = Access.CookieValue(cookie, Access.CookieName);
            if (!Access.IsValidTokenFormat(token)) return false;
            bool renewed;
            if (!ValidateSession(Access.HashToken(token), out renewed)) return false;
            if (renewed) i.RenewedToken = token;
            return true;
        }

        // POST /api/login { pin }: if the PIN is correct a new session is opened and its cookie is sent. Wrong attempts are limited
        // (once over the limit the PIN is not even checked).
        static Response Login(Request i, Dictionary<string, object> g)
        {
            // The session-close counter is read before the settings: if the PIN changes or access is turned off during sign-in,
            // no session is opened with the old PIN (see OpenSession).
            int generation;
            lock (sessionLock) generation = sessionsGeneration;
            var settings = ReadManagementSettings();
            var summary = settings["PinHash"] as string;
            if (!phoneAccess || !(bool)settings["PhoneAccess"] || summary == null)
                return JsonResponse(Result(false, PhoneAccessOff), 403);
            var pin = (Str(g, "pin") ?? "").Trim();
            lock (loginLock)
            {
                var now = DateTime.UtcNow;
                if (attemptLimiter.IsBlocked(i.RemoteIp, now))
                {
                    var y = JsonResponse(Result(false, T("Çok fazla hatalı deneme. 10 dakika sonra yeniden deneyin.", "Too many wrong attempts. Try again in 10 minutes.")), 429);
                    y.ExtraHeaders.Add("Retry-After: 600");
                    return y;
                }
                if (!Access.IsValidPinFormat(pin) || !Access.VerifyPin(pin, summary))
                {
                    attemptLimiter.AddFailure(i.RemoteIp, now);
                    return JsonResponse(Result(false, T("PIN hatalı.", "Wrong PIN.")));
                }
                attemptLimiter.Clear(i.RemoteIp);
            }
            var token = Access.NewToken();
            string browser;
            i.Headers.TryGetValue("User-Agent", out browser);
            if (!OpenSession(Access.HashToken(token), Access.DescribeDevice(browser), generation))
            {
                if (!phoneAccess) return JsonResponse(Result(false, PhoneAccessOff), 403);
                return JsonResponse(Result(false, T("Oturum açılamadı; yeniden deneyin.", "Could not sign in; please try again.")));
            }
            var response = JsonResponse(Result(true, T("Giriş yapıldı.", "Signed in.")));
            response.ExtraHeaders.Add(Access.CookieHeader(token));
            return response;
        }

        static string PhoneAccessOff
        {
            get { return T("Telefondan erişim kapalı. Sunucu bilgisayarındaki panelden açılabilir.", "Phone access is off. It can be turned on in the panel on the server computer."); }
        }

        // GET /api/phone (from this computer only)
        static Dictionary<string, object> GetPhoneInfo()
        {
            var a = ReadManagementSettings();
            var r = new Dictionary<string, object>();
            r["on"] = (bool)a["PhoneAccess"];
            r["hasPin"] = a["PinHash"] != null;
            r["listening"] = listener != null && listener.IsGlobal;   // is the panel reachable from the network right now (not just 127.0.0.1)
            r["addresses"] = PhoneAddresses();
            r["sessionCount"] = SessionCount();
            r["rule"] = PanelRulesExist(false);
            return r;
        }

        static List<string> PhoneAddresses()
        {
            return LocalIPs().Select(ip => "http://" + ip + ":" + Port).ToList();
        }

        // POST /api/phone { on?, pin? } (from this computer only). A PIN change closes all phone sessions.
        static Dictionary<string, object> SetPhone(Dictionary<string, object> g)
        {
            string pin = null;
            var pinValue = ValueOf(g, "pin");
            if (pinValue != null)
            {
                pin = (Convert.ToString(pinValue, CultureInfo.InvariantCulture) ?? "").Trim();
                if (!Access.IsValidPinFormat(pin)) return Result(false, T("PIN 6 ile 10 arasında rakamdan oluşmalı.", "The PIN must be 6 to 10 digits."));
            }
            bool? on = null;
            var onValue = ValueOf(g, "on");
            if (onValue != null)
            {
                on = ToBoolOrNull(onValue);
                if (!on.HasValue) return Result(false, InvalidRequest);
            }
            if (pin == null && !on.HasValue) return Result(false, NoChanges);
            lock (phoneLock)
            {
                string prefix = null;
                bool pinSaved = false, sessionsRemained = false;
                if (pin != null)
                {
                    var summary = Access.HashPin(pin);
                    lock (managementSettingsLock)
                    {
                        var a = ReadManagementSettingsForUpdate();
                        a["PinHash"] = summary;
                        WriteManagementSettings(a);
                    }
                    pinSaved = true;
                    sessionsRemained = !CloseSessions();
                    prefix = sessionsRemained
                        ? T("PIN kaydedildi, ancak eski telefon oturumları kalıcı olarak kapatılamadı (sessions.json yazılamadı). ",
                            "PIN saved, but the old phone sessions could not be closed permanently (sessions.json could not be written). ") + SessionWriteWarning
                        : phoneAccess ? T("PIN kaydedildi; telefonlarda yeniden giriş yapılması gerekir.", "PIN saved; phones need to sign in again.")
                        : T("PIN kaydedildi.", "PIN saved.");
                }
                Dictionary<string, object> r;
                try { r = !on.HasValue ? Result(true, prefix) : on.Value ? EnablePhoneAccess(prefix) : DisablePhoneAccess(prefix); }
                catch (Exception e)
                {
                    // If the PIN was saved, a later step's error is also reported in this response (with pinSaved); otherwise it is left to HandleClient.
                    if (!pinSaved) throw;
                    LogError(e);
                    r = Result(false, JoinPrefix(prefix, e is UnreadableFileException ? e.Message : UnexpectedError(e)));
                }
                // The UI clears the PIN fields accordingly: true if the PIN was written, even if later steps fail.
                if (pinSaved) r["pinSaved"] = true;
                if (sessionsRemained) r["done"] = false;
                return r;
            }
        }

        static string SessionWriteWarning
        {
            get
            {
                return T("Panel kaydetmeyi arka planda yeniden deniyor; o zamana kadar panel yeniden başlarsa eski oturumlar geri gelebilir.",
                    "The panel keeps trying to save in the background; if the panel restarts before then, the old sessions may come back.");
            }
        }

        static string PinRequired { get { return T("Önce bir PIN belirleyin (6-10 rakam).", "Set a PIN first (6-10 digits)."); } }

        // Order: is there a PIN → firewall rules (UAC if needed) → save → open to the network → Windows logon shortcut.
        static Dictionary<string, object> EnablePhoneAccess(string prefix)
        {
            if (ReadManagementSettingsForUpdate()["PinHash"] == null) return Result(false, JoinPrefix(prefix, PinRequired));
            if (!PanelRulesExist(true))
            {
                var error = CreatePanelRules();
                if (error != null) return Result(false, JoinPrefix(prefix, error));
                if (!PanelRulesExist(true))
                    return Result(false, JoinPrefix(prefix, T("Güvenlik duvarı kuralları oluşturulamadı; telefondan erişim açılamadı.",
                        "The firewall rules could not be created; phone access was not turned on.")));
            }
            WritePhoneSetting(true);
            if (!phoneAccess) return Result(false, JoinPrefix(prefix, PinRequired));
            var listenError = listener != null ? listener.Configure(true) : null;
            if (listenError != null)
            {
                try { WritePhoneSetting(false); }
                catch (Exception e) { LogError(e); phoneAccess = false; }
                return Result(false, JoinPrefix(prefix, T("Panel ağa açılamadı (" + Port + " numaralı bağlantı noktası): ",
                    "The panel could not open on the network (port " + Port + "): ") + listenError));
            }
            string shortcutError = null;
            try { CreateStartupShortcut(); }
            catch (Exception e) { LogError(e); shortcutError = e.Message; }
            var message = T("Telefondan erişim açıldı.", "Phone access is on.");
            message += shortcutError == null
                ? T(" Panel artık arka planda açık kalır ve Windows açılınca kendiliğinden başlar.",
                    " The panel now stays open in the background and starts automatically with Windows.")
                : T(" Panel arka planda açık kalır, ancak Windows açılışı için kısayol oluşturulamadı (" + shortcutError + ").",
                    " The panel stays open in the background, but the Windows startup shortcut could not be created (" + shortcutError + ").");
            var addresses = PhoneAddresses();
            if (addresses.Count == 0)
                message += T(" Bilgisayarın yerel ağ adresi şu an bulunamadı; Wi-Fi'ye bağlanınca adres burada görünür.",
                    " This computer's local network address can't be found right now; it appears here once you connect to Wi-Fi.");
            else if (addresses.Count == 1)
                message += T(" Telefon bu bilgisayarla aynı Wi-Fi ağındayken tarayıcıda şu adresi açın: ",
                    " With the phone on the same Wi-Fi network as this computer, open this address in its browser: ") + addresses[0];
            else
                message += T(" Telefon bu bilgisayarla aynı Wi-Fi ağındayken tarayıcıda şu adreslerden birini açın: ",
                    " With the phone on the same Wi-Fi network as this computer, open one of these addresses in its browser: ")
                    + string.Join(T(" ya da ", " or "), addresses);
            var r = Result(true, JoinPrefix(prefix, message));
            r["addresses"] = addresses;
            return r;
        }

        // Save → listen only on 127.0.0.1 → delete the shortcut → close phone sessions. Even if the setting cannot be saved, access
        // is turned off (in memory) and the other steps are done.
        static Dictionary<string, object> DisablePhoneAccess(string prefix)
        {
            string recordError = null;
            try { WritePhoneSetting(false); }
            catch (Exception e) { LogError(e); recordError = e.Message; phoneAccess = false; }
            Interlocked.Exchange(ref lastRequestTicks, DateTime.UtcNow.Ticks);   // the auto-exit timer runs from now on
            var listenError = listener != null ? listener.Configure(false) : null;
            string shortcutError = null;
            try { DeleteStartupShortcut(); }
            catch (Exception e) { LogError(e); shortcutError = e.Message; }
            bool sessionsClosed = CloseSessions();
            var message = T("Telefondan erişim kapatıldı; panel artık yalnızca bu bilgisayardan açılır. Telefon oturumları kapatıldı.",
                "Phone access is off; the panel now opens only on this computer. Phone sessions were closed.");
            if (listenError != null)
                message += T(" (Panelin bağlantı noktası yeniden açılırken sorun oluştu; panel birkaç saniye içinde yeniden dener.)",
                    " (There was a problem reopening the panel's port; the panel tries again in a few seconds.)");
            if (shortcutError != null) message += T(" (Windows açılış kısayolu silinemedi: ", " (The Windows startup shortcut could not be deleted: ") + shortcutError + ")";
            if (!sessionsClosed) message += T(" (Oturumlar sessions.json'a kaydedilemedi; panel yeniden deniyor.)", " (The sessions could not be saved to sessions.json; the panel keeps trying.)");
            if (recordError != null)
                return Result(false, JoinPrefix(prefix, T("Telefondan erişim şimdilik kapatıldı, ancak ayar kaydedilemedi: ", "Phone access is off for now, but the setting could not be saved: ")
                    + recordError + T(" Panel yeniden başlarsa erişim yeniden açık olabilir.", " If the panel restarts, access may be on again.")));
            return Result(true, JoinPrefix(prefix, message));
        }

        // POST /api/phone/close-sessions (from this computer only)
        static Dictionary<string, object> CloseAllPhoneSessions()
        {
            if (!CloseSessions())
                return Result(false, T("Telefon oturumları kapatıldı, ancak sessions.json yazılamadı. ", "Phone sessions were closed, but sessions.json could not be written. ")
                    + SessionWriteWarning);
            return Result(true, T("Telefon oturumları kapatıldı; telefonlarda yeniden PIN girilmesi gerekir.", "Phone sessions were closed; phones need to enter the PIN again."));
        }

        // Saves the PhoneAccess setting (it is not saved as on without a PIN) and updates the in-memory value. Throws if the settings file
        // cannot be read or written (the in-memory value is unchanged).
        static void WritePhoneSetting(bool on)
        {
            lock (managementSettingsLock)
            {
                var a = ReadManagementSettingsForUpdate();
                a["PhoneAccess"] = on && a["PinHash"] != null;
                WriteManagementSettings(a);
                phoneAccess = (bool)a["PhoneAccess"];
            }
        }

        static string JoinPrefix(string prefix, string message)
        {
            return string.IsNullOrEmpty(prefix) ? message : prefix + " " + message;
        }

        // ---- Phone sessions (sessions.json). The list is kept in memory; if the file changes from outside (e.g. it is deleted) it is read
        // again. Writes are atomic; a session's last-used time is written at most once an hour.

        static string FileStamp(string path)
        {
            try
            {
                var fi = new FileInfo(path);
                return fi.Exists ? fi.Length + ":" + fi.LastWriteTimeUtc.Ticks : "none";
            }
            catch { return "?"; }
        }

        static bool sessionsDirty;                                    // the in-memory list could not be written to sessions.json (retried)
        static DateTime sessionsWriteAttemptAt = DateTime.MinValue;      // last write attempt (UTC)
        static int sessionsGeneration;                                     // incremented each time the sessions are closed (see OpenSession)

        // Called inside sessionLock. If the last write failed (e.g. closed sessions could not be saved), the old list in the file
        // is not read: the in-memory list is valid and is rewritten at most every 10 seconds.
        static List<SessionRecord> GetSessions()
        {
            if (sessionsDirty && sessions != null)
            {
                var now = DateTime.UtcNow;
                if (now - sessionsWriteAttemptAt >= TimeSpan.FromSeconds(10) || now < sessionsWriteAttemptAt) WriteSessions();
                return sessions;
            }
            var stamp = FileStamp(SessionsFile);
            if (sessions != null && stamp == sessionsStamp) return sessions;
            var m = ReadText(SessionsFile);
            if (m == null && stamp != "none")
            {
                // The file exists but could not be read right now (e.g. a brief lock): continue with the in-memory list, read it again later.
                if (sessions == null) sessions = new List<SessionRecord>();
                return sessions;
            }
            object rootDir = null;
            if (!string.IsNullOrWhiteSpace(m))
            {
                try { rootDir = new JavaScriptSerializer().DeserializeObject(m); } catch { }
            }
            sessions = Access.ParseSessions(rootDir);
            sessionsStamp = stamp;
            return sessions;
        }

        // Called inside sessionLock. Returns false if it cannot write; the in-memory list stays valid and the write is retried (see
        // GetSessions, FlushPendingSessions).
        static bool WriteSessions()
        {
            bool done = false;
            try
            {
                WriteTextWithRetry(SessionsFile, new JavaScriptSerializer().Serialize(Access.SerializeSessions(sessions)));
                done = true;
            }
            catch (Exception e) { LogError(e); }
            sessionsDirty = !done;
            sessionsWriteAttemptAt = DateTime.UtcNow;
            sessionsStamp = FileStamp(SessionsFile);
            return done;
        }

        // Watchdog: if there is a session list that could not be written (e.g. closed sessions), tries to write it again.
        static void FlushPendingSessions()
        {
            lock (sessionLock)
                if (sessionsDirty) GetSessions();
        }

        static bool ValidateSession(string summary, out bool renewed)
        {
            lock (sessionLock)
            {
                bool changed;
                var o = Access.FindSession(GetSessions(), summary, DateTime.Now, out changed, out renewed);
                if (changed) WriteSessions();
                return o != null;
            }
        }

        // Opens a new session. generation: sessionsGeneration read at the start of sign-in (before the settings were read). If sessions were closed
        // in the meantime (PIN changed, access turned off or "Close phone sessions") or access is off, it is not opened and false is returned.
        static bool OpenSession(string summary, string device, int generation)
        {
            lock (sessionLock)
            {
                if (generation != sessionsGeneration || !phoneAccess) return false;
                var now = DateTime.Now;
                var k = new SessionRecord();
                k.Hash = summary;
                k.Created = now;
                k.LastUsed = now;
                k.Device = device;
                Access.AddSession(GetSessions(), k, now);
                WriteSessions();
                return true;
            }
        }

        // Closes all phone sessions (in memory at once). If sessions.json cannot be written, it tries to delete it; if that fails too, returns
        // false: the write is retried in the background; if the panel restarts before that, the old sessions may come back.
        static bool CloseSessions()
        {
            lock (sessionLock)
            {
                sessionsGeneration++;
                bool shouldWrite = File.Exists(SessionsFile) || (sessions != null && sessions.Count > 0);
                sessions = new List<SessionRecord>();
                if (shouldWrite && !WriteSessions())
                {
                    try { File.Delete(SessionsFile); } catch (Exception e) { LogError(e); }
                    if (File.Exists(SessionsFile)) return false;
                }
                sessionsDirty = false;
                sessionsStamp = FileStamp(SessionsFile);
                return true;
            }
        }

        static int SessionCount()
        {
            lock (sessionLock)
            {
                var list = GetSessions();
                if (Access.RemoveExpired(list, DateTime.Now)) WriteSessions();
                return list.Count;
            }
        }

        // ---- Firewall: group "Minecraft Server Panel", program this exe. TCP 19150 is allowed only on Private networks and from the local
        // subnet; every inbound connection is blocked on Domain and Public networks. Setup (setup.ps1) adds the same rules.

        const string FirewallGroup = "Minecraft Server Panel";

        // Are the rules in place? Read with a hidden PowerShell without administrator permission (takes a few seconds); the result is
        // kept for 10 minutes. fresh: the kept result is not used.
        static bool PanelRulesExist(bool fresh)
        {
            lock (firewallLock)
            {
                if (!fresh && DateTime.UtcNow - rulesCheckedAt < TimeSpan.FromMinutes(10)) return rulesExist;
                rulesExist = CheckRules();
                rulesCheckedAt = DateTime.UtcNow;
                return rulesExist;
            }
        }

        // Lists this program's rules in the group (no administrator permission needed); its output is checked with Access.IsRuleOutputOk.
        static string RuleCheckScript() { return RuleCheckScript(PanelExe); }

        static string RuleCheckScript(string program)
        {
            return "try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }\n"
                + "$ProgressPreference = 'SilentlyContinue'\n"
                + "$group = " + PsQuote(FirewallGroup) + "\n"
                + "$program = " + PsQuote(program) + "\n"
                + "try {\n"
                + "  foreach ($k in @(Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue)) {\n"
                + "    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)\n"
                + "    if (-not [string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { continue }\n"
                + "    $pf = $k | Get-NetFirewallPortFilter\n"
                + "    $af = $k | Get-NetFirewallAddressFilter\n"
                + "    $s = @([string]$k.Direction, [string]$k.Action, [string]$k.Enabled, [string][int]$k.Profile, [string]$pf.Protocol, (@($pf.LocalPort) -join ','), (@($af.RemoteAddress) -join ','))\n"
                + "    [Console]::Out.WriteLine('RULE|' + ($s -join '|'))\n"
                + "  }\n"
                + "  [Console]::Out.WriteLine('DONE')\n"
                + "} catch { [Console]::Out.WriteLine('ERROR|' + $_.Exception.Message) }\n";
        }

        static bool CheckRules() { return Access.IsRuleOutputOk(ruleCheckRunner(RuleCheckScript()), Port); }

        // Runs the rule check script with a hidden PowerShell (no administrator permission); its output, or null.
        static string RunRuleCheck(string script)
        {
            try
            {
                using (var p = StartHiddenPowerShell(EncodeCommand(script), true))
                {
                    var output = p.StandardOutput.ReadToEndAsync();   // output is read continuously; the process does not block on a full buffer
                    if (!p.WaitForExit(60000))
                    {
                        try { p.Kill(); } catch { }
                        LogError(T("Güvenlik duvarı kuralları 60 saniyede okunamadı.", "The firewall rules could not be read within 60 seconds."));
                        return null;
                    }
                    var text = output.Wait(5000) ? output.Result : null;
                    // If the check did not run to the end (an ERROR line or no output at all) the rules count as missing; the reason is logged.
                    if (text == null || !text.Contains("DONE"))
                        LogError(T("Güvenlik duvarı kuralları okunamadı (çıkış kodu " + p.ExitCode + "): ", "The firewall rules could not be read (exit code " + p.ExitCode + "): ")
                            + (text ?? "").Trim());
                    return text;
                }
            }
            catch (Exception e) { LogError(e); return null; }
        }

        // Script that deletes this program's rules in the group and recreates the two rules (run with administrator permission).
        static string RuleCreateScript()
        {
            return RuleCreateScript(PanelExe, "Minecraft Server Panel, phone access: " + PanelExe, PsQuote("Server Panel (phone access, TCP " + Port + ")"),
                PsQuote("Server Panel (blocked on public networks)"), Port);
        }

        // The same two rules for another program: TCP <port> allowed on Private networks from the local subnet, everything blocked on
        // Domain and Public networks. The rule names are given already quoted (PsQuote).
        static string RuleCreateScript(string program, string description, string allowNameQuoted, string blockNameQuoted, int port)
        {
            return "$ErrorActionPreference = 'Stop'\n"
                + "$group = " + PsQuote(FirewallGroup) + "\n"
                + "$program = " + PsQuote(program) + "\n"
                + "$description = " + PsQuote(description) + "\n"
                + "$code = 0\n"
                + "try {\n"
                + "  foreach ($k in @(Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue)) {\n"
                + "    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)\n"
                + "    if ([string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { $k | Remove-NetFirewallRule }\n"
                + "  }\n"
                + "  New-NetFirewallRule -DisplayName " + allowNameQuoted + " -Group $group -Description $description"
                + " -Direction Inbound -Action Allow -Profile Private -Program $program -Protocol TCP -LocalPort " + port + " -RemoteAddress LocalSubnet | Out-Null\n"
                + "  New-NetFirewallRule -DisplayName " + blockNameQuoted + " -Group $group -Description $description"
                + " -Direction Inbound -Action Block -Profile Domain,Public -Program $program | Out-Null\n"
                + "} catch { $code = 1 }\n"
                + "exit $code\n";
        }

        // Recreates the rules with administrator permission (UAC). Returns an error text if the user declines or it does not finish
        // in 2 minutes, otherwise null (the result must be checked again separately).
        static string CreatePanelRules()
        {
            return elevatedRunner(RuleCreateScript(), T("Bilgisayardaki izin penceresine 'Evet' demeden telefondan erişim açılamaz.", "Phone access can't be turned on unless you answer 'Yes' in the permission prompt on the computer."));
        }

        // ---- Java server firewall rules: group "Minecraft Server Panel", program java\runtime\bin\java.exe (the same names as setup.ps1
        // $JavaRules). TCP 25565 is allowed only on Private networks and from the local subnet; everything is blocked on Domain and Public.

        internal const int JavaPort = 25565;

        static string JavaRuleCreateScript()
        {
            return RuleCreateScript(JavaExe, "Minecraft Server Panel, Java server: " + JavaExe, PsQuote("Java Server - local network (TCP " + JavaPort + ")"),
                PsQuote("Java Server - blocked on public and domain networks"), JavaPort);
        }

        // The script the panel runs (one UAC prompt): the two Java rules above plus, for Bedrock players through Geyser, UDP and TCP 19132
        // (Geyser's NetherNet uses the port over both) on Private networks from the local subnet (the same names as setup.ps1 $GeyserRules).
        // java.exe stays blocked on Domain and Public networks by the block rule.
        static string JavaFirewallScript()
        {
            var extra = "";
            foreach (var protocol in new[] { "UDP", "TCP" })
                extra += "  New-NetFirewallRule -DisplayName " + PsQuote("Java Server - Bedrock players via Geyser (" + protocol + " " + GeyserPort + ")") + " -Group $group -Description $description"
                    + " -Direction Inbound -Action Allow -Profile Private -Program $program -Protocol " + protocol + " -LocalPort " + GeyserPort + " -RemoteAddress LocalSubnet | Out-Null\n";
            return ElevatedScriptWith(JavaRuleCreateScript(), extra);
        }

        // Adds lines at the end of the try block of an elevated script in the RuleCreateScript form; without a script, an empty one.
        static string ElevatedScriptWith(string script, string lines)
        {
            const string end = "} catch { $code = 1 }\n";
            if (script == null) script = "$ErrorActionPreference = 'Stop'\n$code = 0\ntry {\n" + end + "exit $code\n";
            int at = script.IndexOf(end, StringComparison.Ordinal);
            return script.Substring(0, at) + lines + script.Substring(at);
        }

        // ---- The Bedrock server's firewall rules, as setup.ps1 $ServerRules (the same names and values; the setup tests check that they
        // agree): UDP 19132, 19133 and 7551 and TCP 19132 allowed only on Private networks from the local subnet, everything blocked on
        // Domain and Public networks. Created again by the connection check's fix (POST /api/diagnostics/fix).

        static string BedrockExe { get { return Path.Combine(BedrockRoot, "bedrock_server.exe"); } }

        static string BedrockRuleCreateScript()
        {
            var udp = "  New-NetFirewallRule -DisplayName " + PsQuote("Bedrock Server - local network (UDP 19132, 19133, 7551)") + " -Group $group -Description $description"
                + " -Direction Inbound -Action Allow -Profile Private -Program $program -Protocol UDP -LocalPort 19132,19133,7551 -RemoteAddress LocalSubnet | Out-Null\n";
            return ElevatedScriptWith(RuleCreateScript(BedrockExe, "Minecraft Server Panel, Bedrock server: " + BedrockExe, PsQuote("Bedrock Server - local network (TCP 19132)"),
                PsQuote("Bedrock Server - blocked on public and domain networks"), 19132), udp);
        }

        // ---- POST /api/diagnostics/fix (local only): the connection check's fixes with ONE administrator (UAC) prompt.
        // network: the networks with a default gateway that are set to Public become Private (as setup does). firewall: the current
        // server's rules in the group are created again (other rules, including block rules Windows made, are left alone). What to change
        // is worked out here again from a fresh read-only check; the request only says which of the two fixes the user agreed to.

        static readonly object connectionFixLock = new object();

        static Dictionary<string, object> FixConnection(Dictionary<string, object> g)
        {
            object rn = ValueOf(g, "network"), rf = ValueOf(g, "firewall");
            if ((rn != null && !(rn is bool)) || (rf != null && !(rf is bool))) return Result(false, InvalidRequest);
            bool network = rn is bool && (bool)rn, firewall = rf is bool && (bool)rf;
            if (!network && !firewall) return Result(false, InvalidRequest);
            lock (connectionFixLock)
            {
                bool java = IsJava;
                string output = null;
                try { output = netCheckRunner(NetCheckScript()); }
                catch (Exception e) { LogError(e); }
                var net = Diag.NetCheck.Parse(output);
                if (net == null || !net.Done)
                    return Result(false, T("Ağ ve güvenlik duvarı durumu okunamadı; hiçbir şey değiştirilmedi.", "The network and firewall state could not be read; nothing was changed."));
                var interfaces = new List<int>();
                if (network)
                {
                    HashSet<int> gateways = null;
                    try { gateways = gatewayReader(); }
                    catch (Exception e) { LogError(e); }
                    if (gateways != null)
                        foreach (var p in net.Profiles)
                            if (p.Category == "Public" && gateways.Contains(p.Index) && !interfaces.Contains(p.Index)) interfaces.Add(p.Index);
                }
                bool rules = firewall && File.Exists(java ? JavaExe : BedrockExe)
                    && !(java ? Access.IsJavaRuleOutputOk(net.RuleOutput("java"), IsGeyserEnabled()) : Diag.NetCheck.IsBedrockRuleSetOk(net.RulesOf("bedrock")));
                Dictionary<string, object> r;
                if (!rules && interfaces.Count == 0)
                {
                    r = Result(true, T("Düzeltilecek bir şey kalmamış.", "There is nothing left to fix."));
                    r["diagnostics"] = GetDiagnostics(true, true);
                    return r;
                }
                var script = ElevatedScriptWith(rules ? (java ? JavaFirewallScript() : BedrockRuleCreateScript()) : null,
                    string.Concat(interfaces.Select(x => "  Set-NetConnectionProfile -InterfaceIndex " + x.ToString(CultureInfo.InvariantCulture) + " -NetworkCategory Private\n")));
                var error = elevatedRunner(script, T("Bilgisayardaki izin penceresine 'Evet' demeden düzeltme yapılamaz; hiçbir şey değiştirilmedi.",
                    "Nothing can be fixed unless you answer 'Yes' in the permission prompt on the computer; nothing was changed."));
                lock (javaFirewallLock) javaRulesCheckedAt = DateTime.MinValue;   // the Java banner reads the rules again
                if (error != null)
                {
                    lock (diagnosticsLock) diagnosticsCache = null;
                    return Result(false, error);
                }
                var after = GetDiagnostics(true, true);
                bool ok = (!rules || DiagnosticsStatus(after, "firewallRules") == "ok") && (interfaces.Count == 0 || DiagnosticsStatus(after, "networkProfile") == "ok");
                r = Result(ok, ok ? T("Düzeltildi. Oyuncular yeniden bağlanmayı deneyebilir.", "Fixed. Players can try to join again.")
                    : T("Değişiklik yapıldı ama doğrulanamadı; aşağıdaki sonuçlara bakın.", "The change was made but could not be verified; see the results below."));
                r["diagnostics"] = after;
                return r;
            }
        }

        static string DiagnosticsStatus(Dictionary<string, object> d, string id)
        {
            object items;
            if (d == null || !d.TryGetValue("items", out items) || !(items is IEnumerable<object>)) return null;
            foreach (var x in ((IEnumerable<object>)items).OfType<Dictionary<string, object>>())
                if (Str(x, "id") == id) return Str(x, "status");
            return null;
        }


        // For /api/status: the last known state of the Java rules (null: not known yet). A stale result (10 minutes) is refreshed in the
        // background, so the status answer never waits for PowerShell.
        static bool? JavaRulesState()
        {
            lock (javaFirewallLock)
            {
                if (DateTime.UtcNow - javaRulesCheckedAt < TimeSpan.FromMinutes(10) && javaRulesGeyser == IsGeyserEnabled()) return javaRulesExist;
            }
            if (Interlocked.CompareExchange(ref javaRulesChecking, 1, 0) == 0)
                ThreadPool.QueueUserWorkItem(_ =>
                {
                    try { RefreshJavaRules(); }
                    catch (Exception e) { LogError(e); }
                    finally { Interlocked.Exchange(ref javaRulesChecking, 0); }
                });
            lock (javaFirewallLock) return javaRulesExist;
        }

        // With Geyser on, the Geyser rules are needed too; without it the two Java rules are enough (both sets count as complete).
        static bool RefreshJavaRules()
        {
            bool geyser = IsGeyserEnabled();
            bool ok = Access.IsJavaRuleOutputOk(ruleCheckRunner(RuleCheckScript(JavaExe)), geyser);
            lock (javaFirewallLock)
            {
                javaRulesGeyser = geyser;
                javaRulesExist = ok;
                javaRulesCheckedAt = DateTime.UtcNow;
            }
            return ok;
        }

        // POST /api/java/firewall (local only): adds the Java server's rules with one administrator (UAC) prompt.
        static Dictionary<string, object> SetupJavaFirewall()
        {
            if (!IsJavaInstalled()) return Result(false, T("Java sunucusu kurulu değil; önce kurun.", "The Java server is not installed; install it first."));
            lock (javaFirewallSetupLock)
            {
                if (RefreshJavaRules()) return Result(true, T("Java sunucusunun güvenlik duvarı kuralları zaten var.", "The Java server's firewall rules are already in place."));
                var error = elevatedRunner(JavaFirewallScript(), T("Bilgisayardaki izin penceresine 'Evet' demeden güvenlik duvarı kuralları eklenemez.", "The firewall rules can't be added unless you answer 'Yes' in the permission prompt on the computer."));
                if (error != null) return Result(false, error);
                if (!RefreshJavaRules())
                    return Result(false, T("Güvenlik duvarı kuralları eklenemedi ya da doğrulanamadı.", "The firewall rules could not be added or verified."));
                return Result(true, T("Java sunucusu için güvenlik duvarı kuralları eklendi: yerel ağdaki oyuncular bağlanabilir.", "Firewall rules for the Java server were added: players on the local network can connect."));
            }
        }

        // ---- Connection check ("Why can't I join?", GET /api/diagnostics; phones may read it). Read-only: a hidden PowerShell lists
        // the firewall rules and network profiles without administrator rights, the listening ports are read in-process
        // (Diagnostics.cs). One run at a time, kept for 20 seconds, so phones cannot start many PowerShells; refresh (only from the
        // computer) runs it again at once. The texts are in panel.js (diag.<id>.<status>).

        static readonly object diagnosticsLock = new object();
        static Dictionary<string, object> diagnosticsCache;
        static DateTime diagnosticsAt = DateTime.MinValue;

        static Dictionary<string, object> GetDiagnostics(bool refresh, bool local)
        {
            Dictionary<string, object> r;
            lock (diagnosticsLock)
            {
                bool fresh = diagnosticsCache != null && DateTime.UtcNow - diagnosticsAt < TimeSpan.FromSeconds(20)
                    && (string)diagnosticsCache["edition"] == currentEdition;
                if (refresh || !fresh)
                {
                    try { diagnosticsCache = RunDiagnostics(); }
                    catch (Exception e) { LogError(e); return Result(false, UnexpectedError(e)); }
                    diagnosticsAt = DateTime.UtcNow;
                }
                r = new Dictionary<string, object>(diagnosticsCache);
            }
            r["local"] = local;
            return r;
        }

        // The read-only check script: the group's rules of the Bedrock and Java server programs, other programs' Block rules for
        // them, the network profiles and the Private firewall profile (see Diag.NetCheckResult for the lines).
        static string NetCheckScript()
        {
            var programs = new[] { new[] { "bedrock", BedrockExe }, new[] { "java", JavaExe } };
            return "try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }\n"
                + "$ProgressPreference = 'SilentlyContinue'\n"
                + "$group = " + PsQuote(FirewallGroup) + "\n"
                + "$programs = @(" + string.Join(", ", programs.Select(p => "@(" + PsQuote(p[0]) + ", " + PsQuote(p[1]) + ")")) + ")\n"
                + "function Write-CheckLine([string]$s) { [Console]::Out.WriteLine($s.Replace(\"`r\", ' ').Replace(\"`n\", ' ')) }\n"
                + "function Test-SameProgram([string]$a, [string]$b) { [string]::Equals([Environment]::ExpandEnvironmentVariables($a), $b, [StringComparison]::OrdinalIgnoreCase) }\n"
                + "try {\n"
                + "  foreach ($k in @(Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue)) {\n"
                + "    $p = [string]($k | Get-NetFirewallApplicationFilter).Program\n"
                + "    foreach ($e in $programs) {\n"
                + "      if (-not (Test-SameProgram $p $e[1])) { continue }\n"
                + "      $pf = $k | Get-NetFirewallPortFilter\n"
                + "      $af = $k | Get-NetFirewallAddressFilter\n"
                + "      $s = @($e[0], [string]$k.Direction, [string]$k.Action, [string]$k.Enabled, [string][int]$k.Profile, [string]$pf.Protocol, (@($pf.LocalPort) -join ','), (@($af.RemoteAddress) -join ','))\n"
                + "      Write-CheckLine ('RULE|' + ($s -join '|'))\n"
                + "    }\n"
                + "  }\n"
                + "  foreach ($e in $programs) {\n"
                + "    foreach ($f in @(Get-NetFirewallApplicationFilter -Program ([Management.Automation.WildcardPattern]::Escape($e[1])) -ErrorAction SilentlyContinue)) {\n"
                + "      if (-not (Test-SameProgram ([string]$f.Program) $e[1])) { continue }\n"
                + "      foreach ($k in @($f | Get-NetFirewallRule)) {\n"
                + "        if ([string]$k.Group -eq $group -or [string]$k.Direction -ne 'Inbound' -or [string]$k.Action -ne 'Block' -or [string]$k.Enabled -ne 'True') { continue }\n"
                + "        Write-CheckLine ('BLOCK|' + $e[0] + '|' + [int]$k.Profile)\n"
                + "      }\n"
                + "    }\n"
                + "  }\n"
                + "  foreach ($c in @(Get-NetConnectionProfile -ErrorAction SilentlyContinue)) {\n"
                + "    Write-CheckLine ('PROFILE|' + [int]$c.InterfaceIndex + '|' + [string]$c.NetworkCategory + '|' + ([string]$c.InterfaceAlias).Replace('|', ' '))\n"
                + "  }\n"
                + "  try {\n"
                + "    $w = Get-NetFirewallProfile -PolicyStore ActiveStore -Name Private -ErrorAction Stop\n"
                + "    Write-CheckLine ('FWPROFILE|Private|' + [string]$w.Enabled + '|' + [string]$w.AllowInboundRules)\n"
                + "  } catch { }\n"
                + "  Write-CheckLine 'DONE'\n"
                + "} catch { Write-CheckLine ('ERROR|' + $_.Exception.Message) }\n";
        }

        static Dictionary<string, object> RunDiagnostics()
        {
            var f = new Diag.Facts();
            bool host = IsHostRunning();
            var d = host ? ReadStatus() : null;
            if (d != null) currentEdition = NormalizeEdition(Str(d, "Edition"));   // the running server's edition
            bool java = IsJava;
            f.Edition = java ? "java" : "bedrock";
            f.Geyser = java && IsGeyserEnabled();
            var ds = Str(d, "Status");
            f.ServerState = host ? (ds == "running" ? "running" : ds == "stopping" || ds == "backingUp" ? "stopping" : "starting")
                : OrphanedServerCount() > 0 ? "orphaned" : "off";
            int pid;
            if (d != null && int.TryParse(Str(d, "ServerPid"), NumberStyles.None, CultureInfo.InvariantCulture, out pid)) f.ServerPids.Add(pid);
            var exe = ServerExe;
            foreach (var p in Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exe)))
            {
                try { if (string.Equals(p.MainModule.FileName, exe, StringComparison.OrdinalIgnoreCase)) f.ServerPids.Add(p.Id); }
                catch { }
                finally { p.Dispose(); }
            }
            try { f.Ports = portReader(); }
            catch (Exception e) { LogError(e); }
            f.ProcessName = ProcessNameOf;
            f.ServerPort = PortProperty("server-port", java ? JavaPort : 19132);
            f.ServerPortV6 = PortProperty("server-portv6", 19133);
            f.GeyserPort = GeyserPort;
            if (f.Geyser)
            {
                var geyserConfig = ReadGeyserConfig();
                f.GeyserPort = geyserConfig.EffectivePort;
                f.GeyserWarnings = geyserConfig.Warnings;
            }

            string output = null;
            try { output = netCheckRunner(NetCheckScript()); }
            catch (Exception e) { LogError(e); }
            f.Net = Diag.NetCheck.Parse(output);
            if (f.Net != null && f.Net.Done)
            {
                f.RulesOk = java ? Access.IsJavaRuleOutputOk(f.Net.RuleOutput("java"), f.Geyser) : Diag.NetCheck.IsBedrockRuleSetOk(f.Net.RulesOf("bedrock"));
                if (java && File.Exists(JavaExe))
                    lock (javaFirewallLock)
                    {
                        javaRulesGeyser = f.Geyser;
                        javaRulesExist = f.RulesOk;
                        javaRulesCheckedAt = DateTime.UtcNow;
                    }
            }
            try { f.GatewayInterfaces = gatewayReader(); }
            catch (Exception e) { LogError(e); }
            try { f.Addresses = lanAddressReader() ?? new List<string>(); }
            catch (Exception e) { LogError(e); }

            if (java)
            {
                f.JavaMinecraft = Str(ReadPaperInfo(), "MinecraftVersion");
                var record = ReadJson(VersionsJavaFile) as Dictionary<string, object>;
                object g;
                if (record != null && record.TryGetValue("GeyserUpdate", out g) && g is bool) f.GeyserUpdate = (bool)g;
            }
            else
            {
                f.Installed = InstalledVersion();
                var record = ReadJson(VersionsFile) as Dictionary<string, object>;
                f.Latest = Str(record, "stable");
                DateTime at;
                if (TryReadDate(Str(record, "lastCheck"), out at)) f.LatestCheckedAt = at;
                f.LanVisibility = ReadProperty("enable-lan-visibility");
            }
            f.Now = DateTime.Now;
            f.ServerName = java ? PropertiesUnescape(ReadProperty("motd")) : ReadProperty("server-name");
            f.AllowlistOn = ReadProperty(java ? "white-list" : "allow-list") == "true";
            var players = ArrayOf(d, "PlayerDetails") ?? ArrayOf(d, "Players");
            f.Players = players == null ? 0 : players.Length;
            f.MaxPlayers = ToIntOrNull(ReadProperty("max-players")) ?? 0;
            var disk = GetDiskInfo(true);
            f.DiskFree = disk["free"] as long?;
            f.BackupBytes = (long)disk["backupBytes"];
            f.Drive = (string)disk["drive"];

            var r = Diag.Report.Build(f);
            r["done"] = true;
            r["edition"] = f.Edition;
            r["checkedAt"] = f.Now.ToString("s");
            r["ips"] = f.Addresses;
            return r;
        }

        // A port from server.properties (1-65535), otherwise the default.
        static int PortProperty(string key, int fallback)
        {
            int n;
            var v = ReadProperty(key);
            return v != null && int.TryParse(v.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out n) && n >= 1 && n <= 65535 ? n : fallback;
        }

        static string ProcessNameOf(int pid)
        {
            try { using (var p = Process.GetProcessById(pid)) return p.ProcessName + ".exe"; }
            catch { return null; }
        }

        // Interfaces that have an IPv4 default gateway (the same rule as LocalIPs and setup.ps1 Get-GatewayInterfaces).
        static HashSet<int> GatewayInterfaceIndexes()
        {
            var h = new HashSet<int>();
            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                var p = ni.GetIPProperties();
                if (!p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any))) continue;
                try { h.Add(p.GetIPv4Properties().Index); } catch { }
            }
            return h;
        }

        // ---- Free disk space on the install drive (GET /api/status disk, the banner, the Backups card and the connection check):
        // measured against the newest backup of the current edition (Diag.DiskSpace). Kept for a minute.

        static readonly object diskLock = new object();
        static Dictionary<string, object> diskCache;
        static DateTime diskAt = DateTime.MinValue;
        static long worldsEstimate;
        static string worldsEstimateDir;
        static DateTime worldsEstimateAt = DateTime.MinValue;

        static Dictionary<string, object> GetDiskInfo(bool fresh)
        {
            lock (diskLock)
            {
                if (!fresh && diskCache != null && DateTime.UtcNow - diskAt < TimeSpan.FromMinutes(1)) return diskCache;
                long? free = null;
                try { free = diskFree(RootDir); }
                catch (Exception e) { LogError(e); }
                long backup = NewestBackupBytes();
                var r = new Dictionary<string, object>();
                string root = null;
                try { root = Path.GetPathRoot(RootDir); } catch { }
                r["drive"] = (root ?? "").TrimEnd('\\');
                r["free"] = free;
                r["backupBytes"] = backup;
                r["level"] = free.HasValue ? Diag.DiskSpace.Level(free.Value, backup) : null;
                diskCache = r;
                diskAt = DateTime.UtcNow;
                return r;
            }
        }

        static long? DriveFreeSpace(string path)
        {
            var root = Path.GetPathRoot(Path.GetFullPath(path));
            if (string.IsNullOrEmpty(root) || root.StartsWith(@"\\", StringComparison.Ordinal)) return null;
            var drive = new DriveInfo(root);
            return drive.IsReady ? (long?)drive.AvailableFreeSpace : null;
        }

        // Size of the newest backup; without one, the size of the worlds (an estimate of the next backup; kept for 10 minutes).
        static long NewestBackupBytes()
        {
            try
            {
                if (Directory.Exists(BackupsDir))
                {
                    var newest = new DirectoryInfo(BackupsDir).GetFiles("backup_*.zip").OrderByDescending(x => x.Name).FirstOrDefault();
                    if (newest != null) return newest.Length;
                }
                var worlds = WorldsDir;
                if (worldsEstimateDir == worlds && DateTime.UtcNow - worldsEstimateAt < TimeSpan.FromMinutes(10)) return worldsEstimate;
                long sum = 0;
                if (Directory.Exists(worlds))
                    foreach (var file in new DirectoryInfo(worlds).EnumerateFiles("*", SearchOption.AllDirectories)) sum += file.Length;
                worldsEstimate = sum;
                worldsEstimateDir = worlds;
                worldsEstimateAt = DateTime.UtcNow;
                return sum;
            }
            catch (Exception e) { LogError(e); return 0; }
        }

        // Runs a script with administrator permission (UAC). Returns cancelledText if the user declines, an error text if it cannot be
        // asked or does not finish in 2 minutes, otherwise null (the result must be checked again separately).
        static string RunElevated(string script, string cancelledText)
        {
            var psi = new ProcessStartInfo(PowerShellPath(), "-WindowStyle Hidden " + EncodeCommand(script));
            psi.UseShellExecute = true;
            psi.Verb = "runas";
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            psi.WorkingDirectory = AppDir;
            // The permission dialog is attached to the foreground window (the browser showing the panel); otherwise Windows opens it
            // as a flashing button on the taskbar.
            var front = ForegroundWindow();
            if (front != IntPtr.Zero)
            {
                psi.ErrorDialog = true;
                psi.ErrorDialogParentHandle = front;
            }
            Process p;
            try { p = Process.Start(psi); }
            catch (System.ComponentModel.Win32Exception e)
            {
                if (e.NativeErrorCode == 1223)   // ERROR_CANCELLED
                    return cancelledText;
                LogError(e);
                return T("Güvenlik duvarı kuralları için yönetici izni istenemedi: ", "Could not ask for administrator permission for the firewall rules: ") + e.Message;
            }
            if (p == null) return null;
            using (p)
            {
                if (!p.WaitForExit(120000)) return T("Güvenlik duvarı kuralları 2 dakikada oluşturulamadı.", "The firewall rules could not be created within 2 minutes.");
            }
            return null;
        }

        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern IntPtr GetForegroundWindow();

        static IntPtr ForegroundWindow()
        {
            try { return GetForegroundWindow(); }
            catch { return IntPtr.Zero; }
        }

        // ---- Start at Windows logon: "Minecraft Server Panel (phone).lnk" in the user's Startup folder →
        // <app>\ServerPanel.exe --no-browser (opens no window; only listens in the background).

        static string StartupShortcutPath()
        {
            try
            {
                var folder = Environment.GetFolderPath(Environment.SpecialFolder.Startup);
                return string.IsNullOrEmpty(folder) ? null : Path.Combine(folder, "Minecraft Server Panel (phone).lnk");
            }
            catch { return null; }
        }

        static void CreateStartupShortcut()
        {
            if (startupShortcut == null) throw new InvalidOperationException(T("Başlangıç klasörü bulunamadı.", "The Startup folder was not found."));
            Access.CreateShortcut(startupShortcut, PanelExe, "--no-browser", AppDir,
                T("Minecraft Sunucu Paneli: telefondan erişim için arka planda çalışır.", "Minecraft Server Panel: runs in the background for phone access."), PanelExe + ",0");
        }

        static void DeleteStartupShortcut()
        {
            if (startupShortcut != null && File.Exists(startupShortcut)) File.Delete(startupShortcut);
        }

        // ---------------------------------------------------------------- Versions

        static bool IsNewer(string candidate, string current)
        {
            Version a, m;
            return candidate != null && current != null && Version.TryParse(candidate, out a) && Version.TryParse(current, out m) && a > m;
        }

        static Dictionary<string, string> FetchVersions()
        {
            try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
            catch { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
            var request = (HttpWebRequest)WebRequest.Create(VersionsUrl);
            request.Timeout = 15000;
            request.ReadWriteTimeout = 15000;
            request.UserAgent = "MinecraftServerPanel/" + PanelVersion;
            request.Accept = "application/json";
            string text;
            using (var response = (HttpWebResponse)request.GetResponse())
            using (var sr = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
                text = sr.ReadToEnd();
            var rootDir = new JavaScriptSerializer().DeserializeObject(text) as Dictionary<string, object>;
            object[] links = null;
            if (rootDir != null)
            {
                object resultObject;
                var result = rootDir.TryGetValue("result", out resultObject) ? resultObject as Dictionary<string, object> : rootDir;
                links = ArrayOf(result, "links");
            }
            if (links == null) throw new Exception(T("Beklenmeyen yanıt biçimi.", "Unexpected response format."));
            var r = new Dictionary<string, string>();
            foreach (var o in links)
            {
                var l = o as Dictionary<string, object>;
                var type = Str(l, "downloadType");
                var url = Str(l, "downloadUrl");
                if (url == null) continue;
                var m = Regex.Match(url, @"bedrock-server-([0-9.]+)\.zip", RegexOptions.IgnoreCase);
                if (!m.Success) continue;
                if (type == "serverBedrockWindows") r["stable"] = m.Groups[1].Value;
                else if (type == "serverBedrockPreviewWindows") r["preview"] = m.Groups[1].Value;
            }
            if (!r.ContainsKey("stable")) throw new Exception(T("Windows sunucu sürümü bulunamadı.", "The Windows server version was not found."));
            return r;
        }

        static Dictionary<string, object> GetVersionStatus(bool refresh)
        {
            if (IsJava) return GetJavaVersionStatus(refresh);
            string error = null;
            Dictionary<string, object> record;
            lock (versionLock)
            {
                record = ReadJson(VersionsFile) as Dictionary<string, object> ?? new Dictionary<string, object>();
                DateTime lastCheck;
                bool required = refresh || !TryReadDate(Str(record, "lastCheck"), out lastCheck) || (DateTime.Now - lastCheck).TotalHours >= 6;
                if (required)
                {
                    try
                    {
                        var s = FetchVersions();
                        var now = DateTime.Now.ToString("s");
                        record["lastCheck"] = now;
                        record["stable"] = s.ContainsKey("stable") ? s["stable"] : null;
                        record["preview"] = s.ContainsKey("preview") ? s["preview"] : null;
                        var history = (ArrayOf(record, "history") ?? new object[0]).ToList();
                        foreach (var kv in s)
                        {
                            bool alreadyListed = history.Any(x => Str(x as Dictionary<string, object>, "version") == kv.Value);
                            if (alreadyListed) continue;
                            var e = new Dictionary<string, object>();
                            e["version"] = kv.Value;
                            e["type"] = kv.Key;
                            e["firstSeen"] = now;
                            history.Add(e);
                        }
                        record["history"] = history;
                        WriteJson(VersionsFile, record);
                    }
                    catch (Exception e)
                    {
                        error = T("En son sürüm öğrenilemedi (internet bağlantısını kontrol edin): ", "Could not check for the latest version (check your internet connection): ") + e.Message;
                    }
                }
            }
            var installed = InstalledVersion();
            var r = new Dictionary<string, object>();
            r["installed"] = installed;
            r["stable"] = Str(record, "stable");
            r["preview"] = Str(record, "preview");
            r["lastCheck"] = Str(record, "lastCheck");
            r["updateAvailable"] = IsNewer(Str(record, "stable"), installed);
            r["history"] = (ArrayOf(record, "history") ?? new object[0])
                .OfType<Dictionary<string, object>>()
                .OrderByDescending(x => { Version v; return Version.TryParse(Str(x, "version"), out v) ? v : new Version(0, 0); })
                .Cast<object>().ToList();
            r["error"] = error;
            r["update"] = GetUpdateStatus();
            r["auto"] = GetAutoUpdateStatus();
            r["off"] = IsServerOff();
            return r;
        }

        // ---------------------------------------------------------------- Panel update notice
        // While UpdateCheckEnabled is on (the default), the panel asks GitHub for this app's latest release at most once every 24 hours
        // (background round, so also right after the panel starts if the last check is older). Only the release's tag, name and page
        // address are kept, in app-update.json; if the tag is newer than this version the panel shows a notice with a link to the
        // release page (and, on the server computer, an "Update now" button: see StartAppUpdate). The check itself downloads or installs nothing.
        // The request carries only a generic User-Agent (MinecraftServerPanel/<version>).
        // A failed check is only logged; the next one is made 24 hours later.
        const string AppUpdateUrl = "https://api.github.com/repos/YusufTahirOrhan/minecraft-server-panel/releases/latest";
        const string ReleasePagePrefix = "https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/tag/";
        static readonly string AppUpdateFile = Path.Combine(AppDir, "app-update.json");
        static readonly TimeSpan AppUpdateInterval = TimeSpan.FromHours(24);
        static readonly object appUpdateLock = new object();
        static DateTime appUpdateDueUtc = DateTime.MinValue;   // no check (and no file read) before this time; MinValue: not known yet
        // Returns the response text of a GET request; the tests replace it with a fake (they never reach the network).
        internal static Func<string, string> AppUpdateFetch = FetchAppUpdate;

        // The version this exe was built with (AssemblyInformationalVersion written by build.ps1 from app\VERSION); "0.0.0" if missing.
        static string ReadOwnVersion()
        {
            try
            {
                var a = (System.Reflection.AssemblyInformationalVersionAttribute)Attribute.GetCustomAttribute(typeof(Program).Assembly, typeof(System.Reflection.AssemblyInformationalVersionAttribute));
                if (a != null && ParseAppVersion(a.InformationalVersion) != null) return a.InformationalVersion;
            }
            catch { }
            return "0.0.0";
        }

        // "X.Y" or "X.Y.Z", optionally with a leading "v" (release tags); each part 1-5 digits. A missing Z counts as 0. null if invalid
        // (for example a pre-release tag such as v3.1-beta).
        internal static int[] ParseAppVersion(string s)
        {
            if (s == null) return null;
            var m = Regex.Match(s, @"^v?([0-9]{1,5})\.([0-9]{1,5})(?:\.([0-9]{1,5}))?\z", RegexOptions.CultureInvariant);
            if (!m.Success) return null;
            return new[] {
                int.Parse(m.Groups[1].Value, CultureInfo.InvariantCulture),
                int.Parse(m.Groups[2].Value, CultureInfo.InvariantCulture),
                m.Groups[3].Success ? int.Parse(m.Groups[3].Value, CultureInfo.InvariantCulture) : 0 };
        }

        internal static bool IsNewerAppVersion(string tag, string current)
        {
            var a = ParseAppVersion(tag);
            var b = ParseAppVersion(current);
            if (a == null || b == null) return false;
            for (int i = 0; i < 3; i++) if (a[i] != b[i]) return a[i] > b[i];
            return false;
        }

        // Only this repository's release pages are ever linked: https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/tag/<tag>.
        internal static bool IsAllowedReleaseUrl(string url)
        {
            return url != null && url.StartsWith(ReleasePagePrefix, StringComparison.Ordinal)
                && Regex.IsMatch(url.Substring(ReleasePagePrefix.Length), @"^[A-Za-z0-9._-]{1,64}\z", RegexOptions.CultureInvariant);
        }

        // Release name for display: one line, at most 100 characters; the tag if it is empty.
        static string CleanReleaseName(string name, string tag)
        {
            var s = new string((name ?? "").Where(ch => !char.IsControl(ch)).ToArray()).Trim();
            if (s.Length > 100) s = s.Substring(0, 100).TrimEnd() + "…";
            return s.Length == 0 ? tag : s;
        }

        static bool TryReadUtc(string s, out DateTime t)
        {
            return DateTime.TryParseExact(s, "yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out t);
        }

        static string FetchAppUpdate(string url)
        {
            try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
            catch { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
            var request = (HttpWebRequest)WebRequest.Create(url);
            request.Timeout = 10000;
            request.ReadWriteTimeout = 10000;
            request.AllowAutoRedirect = false;
            request.UserAgent = "MinecraftServerPanel/" + PanelVersion;
            request.Accept = "application/vnd.github+json";
            using (var response = (HttpWebResponse)request.GetResponse())
            {
                if (response.StatusCode != HttpStatusCode.OK) throw new WebException("HTTP " + (int)response.StatusCode);
                using (var s = response.GetResponseStream())
                using (var ms = new MemoryStream())
                {
                    var buffer = new byte[16384];
                    int n;
                    while ((n = s.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        ms.Write(buffer, 0, n);
                        if (ms.Length > 1048576) throw new Exception(T("Yanıt çok büyük.", "The response is too large."));
                    }
                    return Encoding.UTF8.GetString(ms.ToArray());
                }
            }
        }

        // Runs a check if the setting is on and the last check (successful or not) is 24 hours old or more (or in the future: the clock
        // was changed). Returns true if a request was made. Never throws for a network or response problem (it is logged).
        internal static bool CheckForAppUpdate(DateTime nowUtc)
        {
            if (nowUtc < appUpdateDueUtc) return false;
            if (!(bool)ReadManagementSettings()["UpdateCheckEnabled"]) { appUpdateDueUtc = DateTime.MinValue; return false; }
            lock (appUpdateLock)
            {
                var old = ReadJson(AppUpdateFile) as Dictionary<string, object>;
                DateTime last;
                if (old != null && TryReadUtc(Str(old, "checkedAt"), out last) && nowUtc - last < AppUpdateInterval && last - nowUtc < AppUpdateInterval)
                {
                    appUpdateDueUtc = last + AppUpdateInterval;
                    return false;
                }
                var r = new Dictionary<string, object>();
                r["checkedAt"] = nowUtc.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);
                try
                {
                    var d = new JavaScriptSerializer().DeserializeObject(AppUpdateFetch(AppUpdateUrl)) as Dictionary<string, object>;
                    if (d == null) throw new Exception(T("Beklenmeyen yanıt biçimi.", "Unexpected response format."));
                    var tag = Str(d, "tag_name");
                    var url = Str(d, "html_url");
                    if (ParseAppVersion(tag) == null) throw new Exception(T("Sürüm etiketi anlaşılamadı: ", "Release tag not understood: ") + (tag == null ? "-" : tag.Length > 40 ? tag.Substring(0, 40) : tag));
                    if (!IsAllowedReleaseUrl(url)) throw new Exception(T("Beklenmeyen sürüm sayfası adresi.", "Unexpected release page address."));
                    r["ok"] = true;
                    r["tag"] = tag;
                    r["name"] = CleanReleaseName(Str(d, "name"), tag);
                    r["url"] = url;
                }
                catch (Exception e)
                {
                    LogError(T("Panel güncellemesi denetlenemedi (24 saat sonra yeniden denenir): ", "Could not check for a panel update (tried again in 24 hours): ") + e.Message);
                    r["ok"] = false;
                    // A release found earlier stays known (the notice does not disappear because of one failed check).
                    if (old != null && ParseAppVersion(Str(old, "tag")) != null && IsAllowedReleaseUrl(Str(old, "url")))
                    {
                        r["tag"] = Str(old, "tag");
                        r["name"] = CleanReleaseName(Str(old, "name"), Str(old, "tag"));
                        r["url"] = Str(old, "url");
                    }
                }
                try { WriteJson(AppUpdateFile, r); }
                catch (Exception e) { LogError(e); }
                appUpdateDueUtc = nowUtc + AppUpdateInterval;
                return true;
            }
        }

        // The notice shown in the panel (GET /api/management): null if the check is off or no newer release is known.
        static Dictionary<string, object> GetAppUpdateNotice(bool enabled)
        {
            if (!enabled) return null;
            var d = ReadJson(AppUpdateFile) as Dictionary<string, object>;
            var tag = Str(d, "tag");
            var url = Str(d, "url");
            if (!IsNewerAppVersion(tag, PanelVersion) || !IsAllowedReleaseUrl(url)) return null;
            var r = new Dictionary<string, object>();
            r["tag"] = tag;
            r["name"] = CleanReleaseName(Str(d, "name"), tag);
            r["url"] = url;
            r["current"] = PanelVersion;
            return r;
        }

        static Dictionary<string, object> GetUpdateStatus()
        {
            var d = ReadJson(UpdateFile) as Dictionary<string, object>;
            if (d == null) return null;
            // Only the update scripts' own lock: while auto-update.ps1 only checks, update.json still holds the last update's result.
            d["running"] = MutexExists(UpdateMutexName);
            return d;
        }

        // auto-update.json's Last { Time, Reason, Edition, Result, Message, Old, New } plus whether it runs now; for the panel's
        // Version and Status cards.
        static Dictionary<string, object> GetAutoUpdateStatus()
        {
            var d = new Dictionary<string, object>();
            d["enabled"] = ReadManagementSettings()["AutoUpdateEnabled"];
            d["running"] = IsAutoUpdateRunning();
            var record = ReadJson(AutoUpdateFile) as Dictionary<string, object>;
            d["last"] = record != null ? record.ContainsKey("Last") ? record["Last"] as Dictionary<string, object> : null : null;
            return d;
        }

        // POST /api/update { upgrade } (local only): update.ps1 for Bedrock; java-update.ps1 for Java (upgrade: newest Minecraft version).
        static Dictionary<string, object> StartUpdate(Dictionary<string, object> g)
        {
            lock (operationLock)
            {
                if (IsUpdateRunning()) return Result(true, T("Güncelleme zaten sürüyor.", "An update is already running."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (IsMaintenanceRunning()) return Result(false, T("Yedek geri yükleniyor; bitince güncelleyebilirsiniz.", "A backup is being restored; you can update when it finishes."));
                if (!IsServerOff()) return Result(false, T("Güncellemek için önce sunucuyu kapatın.", "Stop the server before updating."));
                if (IsJava)
                {
                    if (!IsJavaInstalled()) return Result(false, T("Java sunucusu kurulu değil; önce kurun.", "The Java server is not installed; install it first."));
                    var upgrade = ValueOf(g, "upgrade");
                    if (!javaUpdateStarter(upgrade is bool && (bool)upgrade ? " -Upgrade" : "")) return Result(false, T("Java güncelleme betiği başlatılamadı.", "The Java update script could not be started."));
                    WaitForUpdateStart();
                    return Result(true, T("Güncelleme başladı.", "Update started."));
                }
                if (!File.Exists(UpdateScript)) return Result(false, T("Güncelleme betiği bulunamadı.", "The update script was not found."));
                using (StartHiddenPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + UpdateScript + "\" -Panel")) { }
                var end = DateTime.UtcNow.AddSeconds(10);
                while (DateTime.UtcNow < end && !IsUpdateRunning()) Thread.Sleep(200);
                return Result(true, T("Güncelleme başladı.", "Update started."));
            }
        }

        // ---------------------------------------------------------------- Panel update ("Update now")
        // POST /api/app-update/install {tag} (server computer only), only after the user clicks the button in the new version notice.
        // The latest release is asked for again (the cached app-update.json is not trusted); its ZIP and .sha256 assets are downloaded
        // from this repository's release download addresses (redirects followed by hand, https only, only to GitHub's hosts); the
        // ZIP's SHA-256 must match the .sha256 file and GitHub's own digest when the API gives one; its file layout must be that of a
        // tools\make-release.ps1 ZIP (no programs). Both checksums come from the same release: they catch a damaged or changed
        // download, not a release published by someone who took over the repository (the app is not code-signed).
        // The ZIP is unpacked into app\app-update\x_<id> and app\app-update.ps1 runs its setup.ps1 silently over this install (app
        // files only), then starts the panel again; app-update-result.json tells the panel how it went.
        const string ReleaseDownloadPrefix = "https://github.com/YusufTahirOrhan/minecraft-server-panel/releases/download/";
        static readonly string[] ReleaseDownloadHosts = { "github.com", "objects.githubusercontent.com", "release-assets.githubusercontent.com" };
        const long ReleaseZipLimit = 20L * 1048576;
        const long ReleaseShaLimit = 1024;
        const long ReleaseUnpackedLimit = 100L * 1048576;
        // The top-level files of a release ZIP (tools\make-release.ps1 $TopFiles); everything else is under app/.
        static readonly string[] ReleaseTopFiles = { "Setup.cmd", "setup.ps1", "Uninstall.cmd", "README.md", "README.tr.md", "PRIVACY.md", "LICENSE", "LICENSE.md", "LICENSE.txt" };
        // setup.ps1 $RequiredFiles (tests\release\test-release.ps1 keeps the two lists equal).
        internal static readonly string[] ReleaseRequiredFiles = {
            "common.ps1", "server-host.ps1", "start.ps1", "stop.ps1", "update.ps1", "auto-update.ps1", "restore.ps1", "internet.ps1", "migrate.ps1", "uninstall.ps1", "java.ps1", "java-update.ps1", "app-update.ps1", "live-backup.ps1",
            @"panel\index.html", @"panel\panel.js", @"panel\theme.js", @"panel\panel.css", @"panel\world3d.js", @"panel\world3d-mesh.js", @"panel\world3d-worker.js", @"panel\manifest.webmanifest",
            @"src\Minimap.cs", @"src\JavaMap.cs", @"src\World3D.cs", @"src\BackupFolders.cs", @"src\Cloud.cs", @"src\CloudGoogle.cs", @"src\CloudMicrosoft.cs", @"src\Diagnostics.cs", @"src\MutexNames.cs", @"src\Stats.cs", @"src\ServerPanel.cs", @"src\build.ps1", "VERSION" };
        static readonly string AppUpdateWorkDir = Path.Combine(AppDir, "app-update");
        static readonly string AppUpdateScript = Path.Combine(AppDir, "app-update.ps1");
        static readonly string AppUpdateResultFile = Path.Combine(AppDir, "app-update-result.json");
        static readonly object appInstallLock = new object();
        // Set once the updater has been started: no map or cloud worker is started any more (the updater closes them with the panel).
        static volatile bool appUpdateStarted;
        // Downloads url into dest (a new file, at most maxBytes); returns null or an error text. The tests replace it (never the network).
        internal static Func<string, long, string, string> AppUpdateDownload = DownloadReleaseFile;
        // The addresses a download may use, checked for every redirect hop; the tests point it at their loopback server.
        internal static Func<string, bool> releaseDownloadRule = IsAllowedReleaseDownload;
        // Starts app-update.ps1 with the given arguments; the tests replace it (never a real update).
        internal static Func<string, bool> appUpdateStarter = StartAppUpdateScript;

        // https, the default port, no user name, and one of GitHub's release download hosts.
        internal static bool IsAllowedReleaseDownload(string url)
        {
            Uri u;
            if (url == null || !Uri.TryCreate(url, UriKind.Absolute, out u)) return false;
            return u.Scheme == Uri.UriSchemeHttps && u.IsDefaultPort && string.IsNullOrEmpty(u.UserInfo)
                && Array.IndexOf(ReleaseDownloadHosts, u.Host) >= 0 && url.StartsWith("https://" + u.Host + "/", StringComparison.Ordinal);
        }

        static string DownloadReleaseFile(string url, long maxBytes, string dest)
        {
            try
            {
                try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
                catch { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
                for (int hop = 0; hop <= 3; hop++)
                {
                    if (!releaseDownloadRule(url)) return T("Beklenmeyen indirme adresi.", "Unexpected download address.");
                    var request = (HttpWebRequest)WebRequest.Create(url);
                    request.Timeout = 30000;
                    request.ReadWriteTimeout = 30000;
                    request.AllowAutoRedirect = false;
                    request.UserAgent = "MinecraftServerPanel/" + PanelVersion;
                    request.Accept = "application/octet-stream";
                    HttpWebResponse response;
                    try { response = (HttpWebResponse)request.GetResponse(); }
                    catch (WebException e)
                    {
                        response = e.Response as HttpWebResponse;
                        if (response == null) return e.Message;
                    }
                    using (response)
                    {
                        int code = (int)response.StatusCode;
                        if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)
                        {
                            Uri next;
                            var location = response.Headers["Location"];
                            if (string.IsNullOrEmpty(location) || !Uri.TryCreate(new Uri(url), location, out next)) return "HTTP " + code;
                            url = next.AbsoluteUri;
                            continue;
                        }
                        if (code != 200) return "HTTP " + code;
                        if (response.ContentLength > maxBytes) return T("İndirilen dosya beklenenden büyük.", "The download is larger than expected.");
                        using (var s = response.GetResponseStream())
                        using (var fs = new FileStream(dest, FileMode.CreateNew, FileAccess.Write))
                        {
                            var buffer = new byte[65536];
                            long total = 0;
                            int n;
                            while ((n = s.Read(buffer, 0, buffer.Length)) > 0)
                            {
                                total += n;
                                if (total > maxBytes) return T("İndirilen dosya beklenenden büyük.", "The download is larger than expected.");
                                fs.Write(buffer, 0, n);
                            }
                        }
                        return null;
                    }
                }
                return T("Çok fazla yönlendirme.", "Too many redirects.");
            }
            catch (Exception e) { return e.Message; }
        }

        // The ZIP holds only the files of a make-release ZIP (top-level files and app/...; forward slashes; no programs or runtime
        // data), every file setup.ps1 requires, and app/VERSION = version. Returns an error text or null.
        internal static string CheckReleaseLayout(ZipArchive zip, string version)
        {
            var names = new HashSet<string>(StringComparer.Ordinal);
            foreach (var e in zip.Entries)
            {
                var n = e.FullName;
                bool top = n.IndexOf('/') < 0;
                if (n.IndexOf('\\') >= 0 || (top && Array.IndexOf(ReleaseTopFiles, n) < 0) || (!top && !n.StartsWith("app/", StringComparison.Ordinal))
                    || Regex.IsMatch(n, @"\.(exe|dll|pdb|json|zip|log|tmp|bat|vbs|msi|scr)\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant))
                    return T("Sürüm dosyasında beklenmeyen bir dosya var: ", "The release file contains an unexpected file: ") + ShowName(n);
                names.Add(n);
            }
            foreach (var f in new[] { "setup.ps1", "Setup.cmd" }.Concat(ReleaseRequiredFiles.Select(x => "app/" + x.Replace('\\', '/'))))
                if (!names.Contains(f)) return T("Sürüm dosyasında gerekli bir dosya eksik: ", "A required file is missing from the release file: ") + f;
            var v = zip.GetEntry("app/VERSION");
            string text;
            if (v.Length > 64) return T("Sürüm dosyasındaki app/VERSION geçersiz.", "app/VERSION in the release file is not valid.");
            using (var r = new StreamReader(v.Open(), Encoding.UTF8)) text = r.ReadToEnd().Trim();
            if (text != version) return T("Sürüm dosyasındaki app/VERSION beklenen sürüm değil: ", "app/VERSION in the release file is not the expected version: ") + ShowName(text);
            return null;
        }

        static string FileSha256(string path)
        {
            using (var h = SHA256.Create())
            using (var f = File.OpenRead(path))
                return string.Concat(h.ComputeHash(f).Select(x => x.ToString("x2", CultureInfo.InvariantCulture)));
        }

        static Dictionary<string, object> FindReleaseAsset(object assets, string name)
        {
            var list = assets as object[];
            if (list == null) return null;
            var found = list.OfType<Dictionary<string, object>>().Where(a => Str(a, "name") == name).ToList();
            return found.Count == 1 ? found[0] : null;
        }

        // Why the panel cannot be updated now, or null.
        static string AppUpdateRefusal()
        {
            if (IsAppUpdateRunning() || appUpdateStarted) return T("Panel güncellemesi zaten sürüyor.", "A panel update is already running.");
            if (IsUpdateRunning()) return T("Sunucu güncelleniyor; bitince yeniden deneyin.", "The server is being updated; try again when it finishes.");
            if (IsMaintenanceRunning()) return T("Yedek geri yükleniyor; bitince yeniden deneyin.", "A backup is being restored; try again when it finishes.");
            if (transferRunning != null) return TransferBusy;
            if (!IsServerOff()) return T("Paneli güncellemek için önce sunucuyu kapatın.", "Stop the server before updating the panel.");
            if (IsInternetOperationRunning()) return T("İnternetten katılım ayarlanıyor; bitince yeniden deneyin.", "Online play is being set up; try again when it finishes.");
            if (CloudWorkerRunning()) return T("Bir yedek buluta yükleniyor; bitince yeniden deneyin.", "A backup is being uploaded to the cloud; try again when it finishes.");
            if (MinimapWorkerRunning()) return T("Dünya haritası çiziliyor; biraz sonra yeniden deneyin.", "The world map is being drawn; try again in a moment.");
            if (RootDir.IndexOfAny(new[] { '[', ']' }) >= 0) return T("Kurulum klasörünün yolunda köşeli parantez var; paneli Setup.cmd ile güncelleyin.", "The install folder's path contains square brackets; update the panel with Setup.cmd.");
            if (!File.Exists(AppUpdateScript)) return T("Güncelleme betiği (app-update.ps1) bulunamadı; paneli Setup.cmd ile güncelleyin.", "The update script (app-update.ps1) was not found; update the panel with Setup.cmd.");
            return null;
        }

        // POST /api/app-update/install {tag}: see the section comment.
        static Dictionary<string, object> StartAppUpdate(Dictionary<string, object> g)
        {
            if (!Monitor.TryEnter(appInstallLock)) return Result(false, T("Panel güncellemesi zaten hazırlanıyor.", "A panel update is already being prepared."));
            string zipPath = null, shaPath = null, extract = null;
            bool started = false;
            try
            {
                var refusal = AppUpdateRefusal();
                if (refusal != null) return Result(false, refusal);
                var wanted = Str(g, "tag");
                Dictionary<string, object> release;
                try { release = new JavaScriptSerializer().DeserializeObject(AppUpdateFetch(AppUpdateUrl)) as Dictionary<string, object>; }
                catch (Exception e)
                {
                    LogError(T("Panel güncellemesi: GitHub'a ulaşılamadı: ", "Panel update: could not reach GitHub: ") + e.Message);
                    return Result(false, T("GitHub'a ulaşılamadı; internet bağlantısını denetleyip yeniden deneyin.", "Could not reach GitHub; check the internet connection and try again."));
                }
                var tag = Str(release, "tag_name");
                var parts = ParseAppVersion(tag);
                if (release == null || parts == null || !IsNewerAppVersion(tag, PanelVersion) || ValueOf(release, "draft") as bool? != false || ValueOf(release, "prerelease") as bool? != false)
                    return Result(false, T("GitHub'da daha yeni bir sürüm bulunamadı.", "No newer release was found on GitHub."));
                if (tag != wanted) return Result(false, T("GitHub'daki en yeni sürüm değişti (" + tag + "); sayfayı yenileyip yeniden deneyin.", "The newest release on GitHub has changed (" + tag + "); reload the page and try again."));
                var version = string.Join(".", parts.Select(x => x.ToString(CultureInfo.InvariantCulture)));
                var zipName = "minecraft-server-panel-" + version + ".zip";
                var shaName = zipName + ".sha256";
                var zipAsset = FindReleaseAsset(ValueOf(release, "assets"), zipName);
                var shaAsset = FindReleaseAsset(ValueOf(release, "assets"), shaName);
                int? zipSize = zipAsset == null ? null : ToIntOrNull(ValueOf(zipAsset, "size"));
                int? shaSize = shaAsset == null ? null : ToIntOrNull(ValueOf(shaAsset, "size"));
                if (zipAsset == null || shaAsset == null || Str(zipAsset, "browser_download_url") != ReleaseDownloadPrefix + tag + "/" + zipName
                    || Str(shaAsset, "browser_download_url") != ReleaseDownloadPrefix + tag + "/" + shaName
                    || zipSize == null || zipSize <= 0 || zipSize > ReleaseZipLimit || shaSize == null || shaSize <= 0 || shaSize > ReleaseShaLimit)
                    return Result(false, T("Bu sürümün indirme dosyaları beklenen biçimde değil; Setup.cmd ile elle güncelleyin.", "This release's download files are not as expected; update by hand with Setup.cmd."));
                var digest = Str(zipAsset, "digest");
                string digestHex = null;
                if (!string.IsNullOrEmpty(digest) && digest.StartsWith("sha256:", StringComparison.OrdinalIgnoreCase))
                {
                    digestHex = digest.Substring(7).ToLowerInvariant();
                    if (!Regex.IsMatch(digestHex, "^[0-9a-f]{64}\\z", RegexOptions.CultureInvariant)) return Result(false, T("GitHub'ın verdiği sağlama değeri geçersiz.", "The checksum GitHub gives is not valid."));
                }

                Directory.CreateDirectory(AppUpdateWorkDir);
                CleanAppUpdateDir();
                var id = Guid.NewGuid().ToString("N");
                zipPath = Path.Combine(AppUpdateWorkDir, "download_" + id + ".zip");
                shaPath = Path.Combine(AppUpdateWorkDir, "download_" + id + ".sha256");
                extract = Path.Combine(AppUpdateWorkDir, "x_" + id);
                var error = AppUpdateDownload(ReleaseDownloadPrefix + tag + "/" + shaName, ReleaseShaLimit, shaPath);
                if (error == null) error = AppUpdateDownload(ReleaseDownloadPrefix + tag + "/" + zipName, ReleaseZipLimit, zipPath);
                if (error != null)
                {
                    LogError(T("Panel güncellemesi indirilemedi: ", "Panel update download failed: ") + error);
                    return Result(false, T("Güncelleme indirilemedi: ", "The update could not be downloaded: ") + error);
                }
                var m = Regex.Match(File.ReadAllText(shaPath, new UTF8Encoding(false)), "^([0-9a-f]{64})  " + Regex.Escape(zipName) + "\n?\\z", RegexOptions.CultureInvariant);
                var actual = FileSha256(zipPath);
                if (!m.Success || m.Groups[1].Value != actual || (digestHex != null && digestHex != actual))
                {
                    LogError(T("Panel güncellemesi: indirilen dosyanın SHA-256 değeri tutmuyor (", "Panel update: the download's SHA-256 does not match (") + zipName + ").");
                    return Result(false, T("İndirilen dosya doğrulanamadı (SHA-256 tutmuyor); hiçbir şey değiştirilmedi.", "The download could not be verified (SHA-256 mismatch); nothing was changed."));
                }
                using (var zip = OpenZip(zipPath, T("sürüm", "release"), out error))
                {
                    if (zip == null) return Result(false, error);
                    error = CheckZip(zip, ReleaseUnpackedLimit) ?? CheckReleaseLayout(zip, version);
                    if (error != null) return Result(false, error);
                    ExtractZip(zip, "", extract);
                }

                lock (operationLock)
                {
                    refusal = AppUpdateRefusal();
                    if (refusal != null) return Result(false, refusal);
                    var arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + AppUpdateScript + "\" -SourceFolder \"" + extract + "\" -ToVersion " + version
                        + " -FromVersion " + PanelVersion + " -PanelProcessId " + Process.GetCurrentProcess().Id.ToString(CultureInfo.InvariantCulture);
                    if (!appUpdateStarter(arguments)) return Result(false, T("Güncelleme betiği başlatılamadı.", "The update script could not be started."));
                    started = true;
                    appUpdateStarted = true;
                    var end = DateTime.UtcNow.AddSeconds(updateStartWaitSeconds);
                    while (DateTime.UtcNow < end && !IsAppUpdateRunning()) Thread.Sleep(200);
                }
                var r = Result(true, T("Panel güncelleniyor; birkaç dakika içinde kendiliğinden yeniden açılır.", "The panel is updating; it reopens by itself within a few minutes."));
                r["restarting"] = true;
                r["from"] = PanelVersion;
                r["to"] = version;
                return r;
            }
            catch (InvalidDataException)
            {
                return Result(false, T("Sürüm dosyası açılamadı.", "The release file could not be unpacked."));
            }
            catch (Exception e)
            {
                LogError(e);
                return Result(false, T("Panel güncellenemedi: ", "The panel could not be updated: ") + e.Message);
            }
            finally
            {
                DeleteQuietly(zipPath, false);
                DeleteQuietly(shaPath, false);
                if (!started) DeleteQuietly(extract, true);
                Monitor.Exit(appInstallLock);
            }
        }

        static bool StartAppUpdateScript(string arguments)
        {
            if (!File.Exists(AppUpdateScript)) return false;
            try
            {
                using (StartHiddenPowerShell(arguments)) { }
                return true;
            }
            catch (Exception e) { LogError(e); return false; }
        }

        // Downloads and unpacked releases left by an interrupted update (older than 2 hours); kept rollback_* folders stay (the
        // update's log names them when the previous version could not be put back).
        static void CleanAppUpdateDir()
        {
            try
            {
                if (!Directory.Exists(AppUpdateWorkDir) || IsAppUpdateRunning() || appUpdateStarted) return;
                var limit = DateTime.UtcNow.AddHours(-2);
                foreach (var f in new DirectoryInfo(AppUpdateWorkDir).GetFiles("download_*"))
                    if (f.LastWriteTimeUtc < limit) try { f.Delete(); } catch { }
                foreach (var d in new DirectoryInfo(AppUpdateWorkDir).GetDirectories("x_*"))
                    if (d.LastWriteTimeUtc < limit) try { d.Delete(true); } catch { }
            }
            catch { }
        }

        // The last update's result (app-update-result.json written by app-update.ps1) for one day: { ok, from, to, time, reason, log };
        // the page shows it once per result (time). null if there is none or it is older.
        static Dictionary<string, object> GetAppUpdateResult()
        {
            try
            {
                var fi = new FileInfo(AppUpdateResultFile);
                if (!fi.Exists || DateTime.UtcNow - fi.LastWriteTimeUtc > TimeSpan.FromDays(1)) return null;
                var d = ReadJson(AppUpdateResultFile) as Dictionary<string, object>;
                if (d == null || !(ValueOf(d, "ok") is bool) || ParseAppVersion(Str(d, "to")) == null) return null;
                var r = new Dictionary<string, object>();
                r["ok"] = d["ok"];
                r["from"] = ParseAppVersion(Str(d, "from")) != null ? Str(d, "from") : "";
                r["to"] = Str(d, "to");
                r["time"] = Str(d, "time") ?? "";
                var reason = Str(d, "reason") ?? "";
                r["reason"] = reason.Length > 300 ? reason.Substring(0, 300) + "…" : reason;
                var log = Str(d, "log") ?? "";
                r["log"] = Regex.IsMatch(log, @"^app-update_[0-9_-]+\.log\z") ? log : "";
                return r;
            }
            catch { return null; }
        }

        // ---------------------------------------------------------------- Backups and folders

        // Java world types for a new world (level-type in server.properties).
        static readonly string[] JavaLevelTypes = { "minecraft:normal", "minecraft:flat", "minecraft:large_biomes", "minecraft:amplified" };

        // A Java dimension folder next to its world (<world>_nether, <world>_the_end): shown, backed up and restored as part of the world.
        static bool IsJavaDimensionOf(string folder, IEnumerable<string> all)
        {
            foreach (var suffix in new[] { "_nether", "_the_end" })
                if (folder.Length > suffix.Length && folder.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)
                    && all.Any(x => string.Equals(x, folder.Substring(0, folder.Length - suffix.Length), StringComparison.OrdinalIgnoreCase))) return true;
            return false;
        }

        // Worlds of a backup without the Java dimension folders (Bedrock: all).
        static List<string> RestorableWorlds(BackupSummary summary)
        {
            if (summary == null) return new List<string>();
            if (!IsJava) return summary.WorldsDir;
            return summary.WorldsDir.Where(x => !IsJavaDimensionOf(x, summary.WorldsDir)).ToList();
        }

        static Dictionary<string, object> GetBackups()
        {
            var list = new List<object>();
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (Directory.Exists(BackupsDir))
                foreach (var f in new DirectoryInfo(BackupsDir).GetFiles("backup_*.zip").OrderByDescending(x => x.Name))
                {
                    var r = new Dictionary<string, object>();
                    r["name"] = f.Name;
                    r["sizeMB"] = Math.Round(f.Length / 1048576.0, 1);
                    r["bytes"] = f.Length;
                    r["date"] = f.LastWriteTime.ToString("s");
                    // Manually named zips cannot be restored (the name must match backup_<date>.zip); they are not opened.
                    var summary = BackupNamePattern.IsMatch(f.Name) ? GetBackupSummary(f) : null;
                    r["worlds"] = RestorableWorlds(summary);
                    r["activeWorld"] = summary != null ? summary.ActiveWorld : null;
                    r["kind"] = summary != null ? summary.Kind : "stop";   // stop | running (made while the server ran) | crash (made after a crash)
                    names.Add(f.Name);
                    list.Add(r);
                }
            lock (backupLock)
                foreach (var old in backupCache.Keys.Where(k => !names.Contains(k)).ToList()) backupCache.Remove(old);
            var s = new Dictionary<string, object>();
            s["backups"] = list;
            s["maxCount"] = 10;
            s["second"] = GetSecondBackups();
            var folderCopies = new List<object>();
            foreach (var f in (string[])ReadManagementSettings()["BackupFolders"]) folderCopies.Add(GetFolderBackups(f));
            s["folders"] = folderCopies;
            return s;
        }

        static readonly Regex SecondBackupNamePattern = new Regex(@"^backup_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.zip\z");

        // The second backup folder (read-only list; restore always uses the local backups folder): null if the setting is off.
        // A drive that is not ready (USB drive unplugged) is not waited for: available = false.
        static Dictionary<string, object> GetSecondBackups()
        {
            var folder = (string)ReadManagementSettings()["SecondBackupFolder"];
            if (string.IsNullOrEmpty(folder)) return null;
            return GetFolderBackups(folder);
        }

        // A missing folder that may be created when it is chosen: only the suggested subfolder of a detected sync folder whose
        // root exists right now (a hand-typed folder must already exist). null = never (tests).
        internal static Func<string, bool> BackupFolderAllowedToCreate = IsDetectedSuggestedFolder;

        // Sync folder detection (OneDrive, Dropbox, Google Drive, iCloud Drive; app\src\BackupFolders.cs). Tests replace it with a fake list.
        internal static Func<IEnumerable<MinecraftServerPanel.Backup.SyncFolder>> syncFolderDetector =
            () => MinecraftServerPanel.Backup.SyncFolders.Detect(new MinecraftServerPanel.Backup.RealEnv());

        static List<MinecraftServerPanel.Backup.SyncFolder> DetectedSyncFolders()
        {
            try { return (syncFolderDetector() ?? new MinecraftServerPanel.Backup.SyncFolder[0]).Where(y => y != null && !string.IsNullOrEmpty(y.Root)).ToList(); }
            catch (Exception e) { LogError("sync folder detection: " + e.Message); return new List<MinecraftServerPanel.Backup.SyncFolder>(); }
        }

        static bool SameFolderPath(string a, string b)
        {
            return a != null && b != null && string.Equals(a.TrimEnd('\\'), b.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase);
        }

        static bool IsDetectedSuggestedFolder(string folder)
        {
            return DetectedSyncFolders().Any(y => y.Available && IsValidBackupFolder(y.Suggested) && SameFolderPath(y.Suggested, folder));
        }

        // GET /api/backup-folders/detect (server computer only): the sync folders found on this computer, with the folder that
        // would be used (Root\Minecraft Server Panel) and whether it is already one of the backup folders.
        static Dictionary<string, object> DetectBackupFolders()
        {
            var chosen = (string[])ReadManagementSettings()["BackupFolders"];
            var list = new List<object>();
            foreach (var y in DetectedSyncFolders())
            {
                var usable = IsValidBackupFolder(y.Suggested);
                list.Add(new Dictionary<string, object> {
                    { "kind", y.Kind ?? "" }, { "label", y.Label ?? "" }, { "root", y.Root }, { "suggested", y.Suggested ?? "" },
                    { "available", y.Available && usable },
                    { "chosen", chosen.Any(f => SameFolderPath(f, y.Suggested) || SameFolderPath(f, y.Root)) }
                });
            }
            var r = Result(true, "");
            r["folders"] = list;
            r["max"] = MaxBackupFolders;
            return r;
        }

        // The copies in one backup folder (read-only; restore always uses the local backups folder).
        static Dictionary<string, object> GetFolderBackups(string folder)
        {
            var r = new Dictionary<string, object>();
            // Each server's copies are in its own subfolder there, Bedrock\ or Java\ (common.ps1 Copy-BackupToFolder; created on the
            // first copy). Bedrock copies made before 3.4.2 lie directly in the folder: they are listed too.
            var copies = Path.Combine(folder, IsJava ? "Java" : "Bedrock");
            r["folder"] = copies;
            var list = new List<object>();
            bool available = false;
            try
            {
                available = new DriveInfo(folder.Substring(0, 1)).IsReady && Directory.Exists(folder);
                var files = new List<FileInfo>();
                if (available && Directory.Exists(copies)) files.AddRange(new DirectoryInfo(copies).GetFiles("backup_*.zip"));
                if (available && !IsJava) files.AddRange(new DirectoryInfo(folder).GetFiles("backup_*.zip").Where(x => !files.Any(y => string.Equals(y.Name, x.Name, StringComparison.OrdinalIgnoreCase))));
                if (available)
                    foreach (var f in files.Where(x => SecondBackupNamePattern.IsMatch(x.Name)).OrderByDescending(x => x.Name))
                    {
                        var b = new Dictionary<string, object>();
                        b["name"] = f.Name;
                        b["sizeMB"] = Math.Round(f.Length / 1048576.0, 1);
                        b["bytes"] = f.Length;
                        b["date"] = f.LastWriteTime.ToString("s");
                        list.Add(b);
                    }
            }
            catch { available = false; }   // not logged: the list is refreshed every 30 seconds
            r["available"] = available;
            r["backups"] = list;
            return r;
        }

        // A zip's contents come from the cache by file name, size and modification time (the list refreshes every 30 s).
        static BackupSummary GetBackupSummary(FileInfo f)
        {
            long size = f.Length, time = f.LastWriteTimeUtc.Ticks;
            BackupSummary summary;
            lock (backupLock)
                if (backupCache.TryGetValue(f.Name, out summary) && summary.Size == size && summary.Time == time) return summary;
            summary = ReadBackupContents(f.FullName);
            summary.Size = size;
            summary.Time = time;
            lock (backupLock) backupCache[f.Name] = summary;
            return summary;
        }

        // Only the zip's table of contents is read: world folders that contain worlds/<folder>/level.dat,
        // the level-name in the backup's server.properties (the world selected at the time) and the kind in backup-info.json
        // (common.ps1 New-Backup -Kind running | crash; a backup without it is a stop backup).
        static BackupSummary ReadBackupContents(string path)
        {
            var summary = new BackupSummary();
            try
            {
                using (var zip = ZipFile.OpenRead(path))
                {
                    var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var e in zip.Entries)
                    {
                        var name = e.FullName.Replace('\\', '/');
                        if (name.StartsWith("worlds/", StringComparison.Ordinal))
                        {
                            var part = name.Split('/');
                            if (part.Length == 3 && string.Equals(part[2], "level.dat", StringComparison.OrdinalIgnoreCase)
                                && IsRestorableWorldName(part[1]) && seen.Add(part[1]))
                                summary.WorldsDir.Add(part[1]);
                        }
                        else if (name == "server.properties" && e.Length <= 1024 * 1024)
                        {
                            using (var sr = new StreamReader(e.Open(), Encoding.UTF8, true))
                            {
                                var v = PropertyValue(sr.ReadToEnd(), "level-name");
                                summary.ActiveWorld = string.IsNullOrEmpty(v) ? null : v;
                            }
                        }
                        else if (name == "backup-info.json" && e.Length <= 65536)
                        {
                            using (var sr = new StreamReader(e.Open(), Encoding.UTF8, true))
                            {
                                Dictionary<string, object> info = null;
                                try { info = new JavaScriptSerializer().DeserializeObject(sr.ReadToEnd()) as Dictionary<string, object>; }
                                catch (ArgumentException) { }   // not JSON: a stop backup
                                catch (InvalidOperationException) { }
                                var kind = Str(info, "Kind");
                                if (kind == "running" || kind == "crash") summary.Kind = kind;
                            }
                        }
                    }
                }
            }
            catch (Exception error) { LogError(error); }
            summary.WorldsDir.Sort(StringComparer.CurrentCultureIgnoreCase);
            return summary;
        }

        // World folder name that can be restored (same rule as restore.ps1): a plain folder name; no "..",
        // does not end with a dot or space, is not a device name (CON, NUL, COM1 ...), at most 200 characters.
        static bool IsRestorableWorldName(string name)
        {
            if (!IsValidFolderName(name) || name.Length > 200 || name.Contains("..")) return false;
            char last = name[name.Length - 1];
            if (last == '.' || last == ' ') return false;
            return !Regex.IsMatch(name, @"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        }

        static string ValueText(Dictionary<string, object> d, string k)
        {
            var o = ValueOf(d, k);
            return o == null ? null : Convert.ToString(o, CultureInfo.InvariantCulture);
        }

        // Restores a single world from a backup with restore.ps1; the server must be fully stopped.
        // The script first takes a safety backup of the current state and replaces the world; then, while holding the maintenance lock, it
        // writes level-name to server.properties and (if switching to another world) that world's saved game mode and difficulty
        // (-GameMode/-Difficulty) in one go. So the result does not depend on the panel's request or process staying alive.
        // server.properties, allowlist.json and permissions.json are not restored from the backup.
        // The operation lock is only held until the script takes the maintenance lock (Local\MinecraftServerPanel.Restore); after that
        // other operations see the maintenance lock and are rejected, so panel requests are not kept waiting for minutes. Until the script ends
        // restoreRunning also stays set (IsMaintenanceRunning: the server cannot be started, worlds and settings cannot be changed). If the request
        // gets no answer within 15 minutes, the wait continues in the background.
        static Dictionary<string, object> Restore(string name, string world)
        {
            if (name == null || !BackupNamePattern.IsMatch(name)) return Result(false, T("Geçersiz yedek adı.", "Invalid backup name."));
            if (!IsRestorableWorldName(world)) return Result(false, T("Geçersiz dünya adı.", "Invalid world name."));
            Process p = null;
            Task<string> output;
            string selected;
            lock (operationLock)
            {
                if (IsMaintenanceRunning()) return Result(false, T("Bir geri yükleme zaten sürüyor.", "A restore is already running."));
                if (transferRunning != null) return Result(false, TransferBusy);
                if (IsUpdateRunning()) return Result(false, T("Güncelleme sürüyor; bitince geri yükleyebilirsiniz.", "An update is running; you can restore when it finishes."));
                if (!IsServerOff()) return Result(false, T("Geri yüklemek için önce sunucuyu kapatın.", "Stop the server before restoring."));
                var file = new FileInfo(Path.Combine(BackupsDir, name));
                if (!file.Exists || !IsUnder(file.FullName, BackupsDir)) return Result(false, T("Yedek bulunamadı.", "Backup not found."));
                selected = RestorableWorlds(GetBackupSummary(file)).FirstOrDefault(x => string.Equals(x, world, StringComparison.OrdinalIgnoreCase));
                if (selected == null) return Result(false, T("Bu yedekte \"" + world + "\" adlı dünya yok.", "This backup has no world named \"" + world + "\"."));
                if (!File.Exists(RestoreScript)) return Result(false, T("Geri yükleme betiği (restore.ps1) bulunamadı.", "The restore script (restore.ps1) was not found."));
                // The script switches level-name to the restored world; the currently selected world's game mode and difficulty are saved first
                // (as when switching worlds), so they are not lost when switching back. If switching to another world, that world's saved
                // game mode and difficulty (if it has no record the values in server.properties stay) are passed to the script; the script writes them
                // together with level-name while holding the maintenance lock. If the world settings cannot be read they are not saved (the file is not overwritten)
                // and only the world name is passed to the script.
                var previousWorld = ReadProperty("level-name");
                var target = new Dictionary<string, string>();
                try
                {
                    var settings = ReadWorldSettingsForUpdate();
                    StoreActiveWorldSettings(settings);
                    WriteWorldSettings(settings);
                    if (!string.Equals(selected, previousWorld, StringComparison.OrdinalIgnoreCase)) AddStoredWorldSettings(settings, selected, target);
                }
                catch (Exception e) { LogError(e); }
                // -EncodedCommand instead of -File: the path and world name are passed as single-quoted strings (a name starting with "-" is not
                // taken for a parameter) and the output is switched to UTF-8 (otherwise Turkish characters get garbled). Mode and difficulty only
                // come from the GameModes/Difficulties lists (lowercase; matches the script's case-sensitive check).
                var script = "try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }\n"
                    + "& " + PsQuote(RestoreScript) + " -Backup " + PsQuote(file.FullName) + " -World " + PsQuote(selected)
                    + (target.ContainsKey("gamemode") ? " -GameMode " + PsQuote(target["gamemode"]) : "")
                    + (target.ContainsKey("difficulty") ? " -Difficulty " + PsQuote(target["difficulty"]) : "")
                    + (IsJava ? " -Edition java" : "")
                    + " -Panel\n"
                    + "exit $LASTEXITCODE\n";
                restoreRunning = true;
                try
                {
                    p = StartHiddenPowerShell(EncodeCommand(script), true);
                    output = p.StandardOutput.ReadToEndAsync();   // output is read continuously; the script does not block on a full buffer
                }
                catch
                {
                    if (p != null) p.Dispose();
                    restoreRunning = false;
                    throw;
                }
                var lockEnd = DateTime.UtcNow.AddSeconds(60);
                while (DateTime.UtcNow < lockEnd && !MutexExists(MaintenanceMutexName) && !p.HasExited) Thread.Sleep(200);
            }
            bool handedOver = false;
            try
            {
                var end = DateTime.UtcNow + RestoreTimeout;
                while (!WaitForOutput(output, 1000))
                {
                    Interlocked.Exchange(ref lastRequestTicks, DateTime.UtcNow.Ticks);   // so the panel does not exit by itself while it runs
                    if (DateTime.UtcNow > end)
                    {
                        var process = p;
                        var t = new Thread(() => FinishRestoreInBackground(process, output));
                        t.IsBackground = true;
                        t.Start();
                        handedOver = true;
                        return Result(false, T("Geri yükleme 15 dakikada bitmedi; arka planda sürüyor olabilir. Bitince sunucuyu başlatabilirsiniz; ayrıntılar logs klasöründeki restore kaydında.",
                            "The restore did not finish within 15 minutes; it may still be running in the background. You can start the server when it finishes; details are in the restore log in the logs folder."));
                    }
                }
                return RestoreResult(p, OutputText(output));
            }
            finally
            {
                if (!handedOver)
                {
                    p.Dispose();
                    restoreRunning = false;
                }
            }
        }

        // Has output arrived (did the script finish and close its output)? A read error also counts as finished.
        static bool WaitForOutput(Task<string> output, int ms)
        {
            try { return output.Wait(ms); }
            catch (AggregateException) { return true; }
        }

        static string OutputText(Task<string> output)
        {
            if (!output.IsCompleted) return null;
            try { return output.Result; }
            catch (AggregateException e) { LogError(e); return null; }
        }

        // Restore running over 15 minutes: wait until the script ends (the panel does not exit by itself meanwhile), then its result is
        // logged. If the script has ended but its output does not close within 30 seconds, the result counts as unknown.
        static void FinishRestoreInBackground(Process p, Task<string> output)
        {
            try
            {
                var exitDuration = new Stopwatch();
                while (!WaitForOutput(output, 1000))
                {
                    Interlocked.Exchange(ref lastRequestTicks, DateTime.UtcNow.Ticks);
                    bool done;
                    try { done = p.HasExited; } catch { done = true; }
                    if (!done) continue;
                    if (!exitDuration.IsRunning) exitDuration.Start();
                    else if (exitDuration.Elapsed > TimeSpan.FromSeconds(30)) break;
                }
                var r = RestoreResult(p, OutputText(output));
                LogError(T("Süresi aşan geri yükleme bitti: ", "The restore that ran over time has finished: ") + Str(r, "message"));
            }
            catch (Exception e) { LogError(e); }
            finally
            {
                try { p.Dispose(); } catch { }
                restoreRunning = false;
            }
        }

        // Reads the result ({ Ok, Message, SafetyBackup }) from the script's last output line. The script wrote the restored world's saved game
        // mode and difficulty together with level-name while holding the maintenance lock (see Restore); no setting is written here.
        // Called while restoreRunning is still set.
        static Dictionary<string, object> RestoreResult(Process p, string text)
        {
            Interlocked.Exchange(ref lastRequestTicks, DateTime.UtcNow.Ticks);
            int code = -1;
            try { if (p.WaitForExit(10000)) code = p.ExitCode; } catch { }
            Dictionary<string, object> result = null;
            var lines = (text ?? "").Split('\n').Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
            if (lines.Count > 0)
            {
                try { result = new JavaScriptSerializer().DeserializeObject(lines[lines.Count - 1]) as Dictionary<string, object>; }
                catch { }
            }
            var done = ValueOf(result, "Ok") as bool?;
            if (!done.HasValue)
                return Result(false, T("Geri yükleme betiği sonuç bildirmedi (çıkış kodu " + code + "). Ayrıntılar logs klasöründeki restore kaydında.",
                    "The restore script did not report a result (exit code " + code + "). Details are in the restore log in the logs folder."));
            var message = ValueText(result, "Message");
            if (string.IsNullOrWhiteSpace(message)) message = done.Value ? T("Dünya yedekten geri yüklendi.", "The world was restored from the backup.") : T("Geri yükleme yapılamadı.", "The restore failed.");
            var r = Result(done.Value, message);
            r["safetyBackup"] = ValueText(result, "SafetyBackup");
            return r;
        }

        static Dictionary<string, object> OpenFolder(string which)
        {
            string path = null;
            switch (which)
            {
                case "backups": path = BackupsDir; break;
                case "worlds": path = WorldsDir; break;
                case "logs": path = LogsDir; break;
                case "server": path = ServerDir; break;
            }
            if (path == null || !Directory.Exists(path)) return Result(false, T("Klasör bulunamadı.", "Folder not found."));

            Process.Start("explorer.exe", "\"" + path + "\"");
            return Result(true, "");
        }

        // ---------------------------------------------------------------- Window

        // The panel opens in a separate window without an address bar (a Chromium browser's app mode). If the default
        // browser cannot do that (Firefox, for example), Edge or Chrome is used for the window; only when neither is
        // found does the panel open as a page in the default browser.
        static void OpenWindow()
        {
            var browser = AppModeBrowser();
            if (browser != null)
            {
                try
                {
                    var psi = new ProcessStartInfo(browser, "--app=" + Address + " --window-size=1320,900");
                    psi.UseShellExecute = false;
                    Process.Start(psi);
                    return;
                }
                catch (Exception e) { LogError(e); }
            }
            try { Process.Start(Address); } catch (Exception e) { LogError(e); }
        }

        static string AppModeBrowser()
        {
            string progId = null;
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice"))
                    if (k != null) progId = k.GetValue("ProgId") as string;
            }
            catch { }
            return ChooseAppBrowser(progId, FindBrowserExe);
        }

        // Default-browser ProgId prefixes of browsers with an app mode (stable, Beta, Dev and Canary share the prefix).
        static readonly string[][] AppModeBrowsers =
        {
            new[] { "MSEdge", "msedge.exe" },
            new[] { "Chrome", "chrome.exe" },
            new[] { "Brave", "brave.exe" },
            new[] { "Vivaldi", "vivaldi.exe" },
        };

        // The default browser if it has an app mode, else Edge (part of Windows 10/11), else Chrome; null if none is found.
        static string ChooseAppBrowser(string progId, Func<string, string> find)
        {
            var order = new List<string>();
            if (!string.IsNullOrEmpty(progId))
                foreach (var b in AppModeBrowsers)
                    if (progId.StartsWith(b[0], StringComparison.OrdinalIgnoreCase)) order.Add(b[1]);
            order.Add("msedge.exe");
            order.Add("chrome.exe");
            foreach (var exe in order)
            {
                var path = find(exe);
                if (!string.IsNullOrEmpty(path)) return path;
            }
            return null;
        }

        // Full path of a browser from App Paths (per user, then per machine); Edge also from its standard folders.
        static string FindBrowserExe(string exe)
        {
            foreach (var rootDir in new[] { Registry.CurrentUser, Registry.LocalMachine })
            {
                try
                {
                    using (var k = rootDir.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" + exe))
                    {
                        var path = k == null ? null : k.GetValue(null) as string;
                        if (!string.IsNullOrEmpty(path))
                        {
                            path = path.Trim('"');
                            if (File.Exists(path)) return path;
                        }
                    }
                }
                catch { }
            }
            if (exe == "msedge.exe")
                foreach (var folder in new[] { Environment.GetEnvironmentVariable("ProgramFiles(x86)"), Environment.GetEnvironmentVariable("ProgramFiles") })
                {
                    if (string.IsNullOrEmpty(folder)) continue;
                    var path = Path.Combine(folder, @"Microsoft\Edge\Application\msedge.exe");
                    if (File.Exists(path)) return path;
                }
            return null;
        }
    }
}

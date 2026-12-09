// Cloud backup: uploads the newest backup of each server to the signed-in cloud accounts (Google Drive, OneDrive) in a separate
// background process (ServerPanel.exe --cloud-worker), so a server stop never waits for the internet and the computer is never kept
// awake. Tokens: only the refresh token is stored, encrypted with DPAPI for the current Windows user; access tokens, codes, verifiers
// and upload session addresses are never logged, never written in plain text and never returned by the panel.
// Compiles without ServerPanel.cs (the tests build it alone with fake servers on 127.0.0.1).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

namespace MinecraftServerPanel.Cloud
{
    // OAuth clients of this app (public "installed app" clients: the IDs are not secrets). An empty ID means the provider is not
    // configured in this build: the panel shows "not configured in this build" and offers no sign-in. See docs\cloud-setup.md.
    public static class CloudClients
    {
        public const string GoogleClientId = "658077769490-9vnefkhmgb3b7eh5m3e7706t68fo1epr.apps.googleusercontent.com";        // Google Cloud Console, Desktop app client
        // Not confidential per Google for Desktop clients, but kept out of git: tools\make-release.ps1 writes it here in the release ZIP
        // from the git-ignored tools\google-client-secret.txt. Keep this line exactly as it is (make-release looks for it).
        public const string GoogleClientSecret = "";
        public const string MicrosoftClientId = "ade4e9d6-dae1-4a0c-b2b5-24b2f527ffe3";     // Application (client) ID GUID (Microsoft Entra app registration)
    }

    // Addresses of the providers. Tests replace them with http://127.0.0.1:<port>/... fakes (only allowed with AllowLoopbackHttpForTests).
    public static class Endpoints
    {
        public static string GoogleAuthorize = "https://accounts.google.com/o/oauth2/v2/auth";
        public static string GoogleToken = "https://oauth2.googleapis.com/token";
        public static string GoogleRevoke = "https://oauth2.googleapis.com/revoke";
        public static string GoogleApi = "https://www.googleapis.com";
        public static string MicrosoftAuthorize = "https://login.microsoftonline.com/common/oauth2/v2.0/authorize";
        public static string MicrosoftToken = "https://login.microsoftonline.com/common/oauth2/v2.0/token";
        public static string Graph = "https://graph.microsoft.com/v1.0";
        // Only tests set this (by reflection): then http://127.0.0.1:<port> is accepted besides https.
        internal static bool AllowLoopbackHttpForTests;
        public static string GoogleClientId = CloudClients.GoogleClientId;
        public static string GoogleClientSecret = CloudClients.GoogleClientSecret;
        public static string MicrosoftClientId = CloudClients.MicrosoftClientId;
    }

    public static class Providers
    {
        public const string Google = "google";
        public const string OneDrive = "onedrive";
        public static readonly string[] All = { Google, OneDrive };
        public static bool IsKnown(string p) { return p == Google || p == OneDrive; }
        public static bool IsConfigured(string p)
        {
            return p == Google ? !string.IsNullOrEmpty(Endpoints.GoogleClientId) : p == OneDrive && !string.IsNullOrEmpty(Endpoints.MicrosoftClientId);
        }
        public static string SettingKey(string p) { return p == Google ? "CloudGoogleEnabled" : "CloudOneDriveEnabled"; }
    }

    // Error codes shown by the panel (localised there): network, server, quota, signin, consent, verify, local.
    public sealed class CloudException : Exception
    {
        public readonly string Code;
        public readonly TimeSpan? RetryAfter;
        public CloudException(string code, string message) : this(code, message, null) { }
        public CloudException(string code, string message, TimeSpan? retryAfter) : base(message) { Code = code; RetryAfter = retryAfter; }
        public bool Transient { get { return Code == "network" || Code == "server" || Code == "verify" || Code == "local"; } }
    }

    // The worker stops because the server was started (the upload continues after the next stop).
    public sealed class PausedException : Exception { public PausedException() : base("paused") { } }

    // ------------------------------------------------------------------ files in %LOCALAPPDATA%\MinecraftServerPanel\cloud

    public sealed class TokenRecord
    {
        public string RefreshToken;
        public string Account;       // e-mail / user name, shown on the server computer only
        public string Scope;
        public string CreatedUtc;
        public long Generation;      // a new sign-in gets a new number; a rotated refresh token is stored only for the same number
        public Dictionary<string, object> Data = new Dictionary<string, object>();   // provider data (folder ids)
    }

    public static class TokenStore
    {
        public static readonly string MutexName = MutexNames.Of(@"Local\MinecraftServerPanel.CloudToken");

        static byte[] Entropy(string provider) { return Encoding.UTF8.GetBytes("MinecraftServerPanel.Cloud.v1." + provider); }

        public static string TokenFile(string dir, string provider) { return Path.Combine(dir, provider + ".token"); }
        public static string SessionFile(string dir, string provider) { return Path.Combine(dir, provider + ".session"); }

        public static bool Exists(string dir, string provider) { return File.Exists(TokenFile(dir, provider)); }

        public static TokenRecord Load(string dir, string provider)
        {
            var d = ReadProtected(TokenFile(dir, provider), provider);
            if (d == null) return null;
            var r = new TokenRecord();
            r.RefreshToken = Json.Str(d, "refresh_token");
            r.Account = Json.Str(d, "account");
            r.Scope = Json.Str(d, "scope");
            r.CreatedUtc = Json.Str(d, "createdUtc");
            object g;
            r.Generation = d.TryGetValue("generation", out g) && g != null ? Convert.ToInt64(g) : 0;
            object data;
            if (d.TryGetValue("data", out data) && data is Dictionary<string, object>) r.Data = (Dictionary<string, object>)data;
            return string.IsNullOrEmpty(r.RefreshToken) ? null : r;
        }

        public static void Save(string dir, string provider, TokenRecord r)
        {
            var d = new Dictionary<string, object>();
            d["refresh_token"] = r.RefreshToken;
            d["account"] = r.Account;
            d["scope"] = r.Scope;
            d["createdUtc"] = r.CreatedUtc;
            d["generation"] = r.Generation;
            d["data"] = r.Data ?? new Dictionary<string, object>();
            WriteProtected(TokenFile(dir, provider), provider, d);
        }

        // Writes the record only if the stored one still has the same generation (a sign-out or a new sign-in meanwhile wins).
        public static bool SaveIfSameGeneration(string dir, string provider, TokenRecord r)
        {
            return WithLock(() =>
            {
                var now = Load(dir, provider);
                if (now == null || now.Generation != r.Generation) return false;
                Save(dir, provider, r);
                return true;
            });
        }

        public static void Delete(string dir, string provider)
        {
            WithLock(() =>
            {
                foreach (var f in new[] { TokenFile(dir, provider), SessionFile(dir, provider) })
                    try { if (File.Exists(f)) File.Delete(f); } catch { }
                return true;
            });
        }

        public static T WithLock<T>(Func<T> f)
        {
            using (var m = new Mutex(false, MutexName))
            {
                bool owned = false;
                try
                {
                    try { owned = m.WaitOne(10000); } catch (AbandonedMutexException) { owned = true; }
                    return f();
                }
                finally { if (owned) m.ReleaseMutex(); }
            }
        }

        public static Dictionary<string, object> ReadProtected(string path, string provider)
        {
            try
            {
                if (!File.Exists(path)) return null;
                var plain = ProtectedData.Unprotect(File.ReadAllBytes(path), Entropy(provider), DataProtectionScope.CurrentUser);
                return new JavaScriptSerializer().DeserializeObject(Encoding.UTF8.GetString(plain)) as Dictionary<string, object>;
            }
            catch { return null; }   // unreadable (another Windows user, password reset by an administrator): sign in again
        }

        public static void WriteProtected(string path, string provider, Dictionary<string, object> d)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var blob = ProtectedData.Protect(Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(d)), Entropy(provider), DataProtectionScope.CurrentUser);
            Files.WriteAtomic(path, blob);
        }
    }

    public static class Files
    {
        public static void WriteAtomic(string path, byte[] bytes)
        {
            var temp = path + "." + Guid.NewGuid().ToString("N").Substring(0, 8) + ".tmp";
            try
            {
                using (var f = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    f.Write(bytes, 0, bytes.Length);
                    f.Flush(true);
                }
                for (int i = 0; ; i++)
                {
                    try
                    {
                        if (File.Exists(path)) File.Replace(temp, path, null);
                        else File.Move(temp, path);
                        return;
                    }
                    catch (IOException) { if (i >= 10) throw; Thread.Sleep(50); }
                    catch (UnauthorizedAccessException) { if (i >= 10) throw; Thread.Sleep(50); }
                }
            }
            finally { try { if (File.Exists(temp)) File.Delete(temp); } catch { } }
        }
    }

    public static class Json
    {
        public static string Str(Dictionary<string, object> d, string key)
        {
            object o;
            return d != null && d.TryGetValue(key, out o) ? o as string : null;
        }
        public static Dictionary<string, object> Obj(Dictionary<string, object> d, string key)
        {
            object o;
            return d != null && d.TryGetValue(key, out o) ? o as Dictionary<string, object> : null;
        }
        public static Dictionary<string, object> Parse(string text)
        {
            try { return new JavaScriptSerializer().DeserializeObject(text ?? "") as Dictionary<string, object>; } catch { return null; }
        }
        public static string Write(object o) { var s = new JavaScriptSerializer(); s.MaxJsonLength = int.MaxValue; return s.Serialize(o); }
    }

    // status.json: no secrets and no account names; written after each chunk and each state change (temp file, then replace).
    public static class StatusFile
    {
        static readonly object Gate = new object();
        public static string PathOf(string dir) { return Path.Combine(dir, "status.json"); }

        public static Dictionary<string, object> Read(string dir)
        {
            string text = null;
            for (int i = 0; i < 5 && text == null; i++)
                try { text = File.Exists(PathOf(dir)) ? File.ReadAllText(PathOf(dir)) : ""; } catch { Thread.Sleep(30); }
            var d = Json.Parse(text) ?? new Dictionary<string, object>();
            if (Json.Obj(d, "targets") == null) d["targets"] = new Dictionary<string, object>();
            return d;
        }

        public static Dictionary<string, object> Target(Dictionary<string, object> status, string provider)
        {
            var t = Json.Obj(status, "targets");
            var e = Json.Obj(t, provider);
            if (e == null) { e = new Dictionary<string, object>(); t[provider] = e; }
            return e;
        }

        public static void Update(string dir, Action<Dictionary<string, object>> change)
        {
            lock (Gate)
                TokenStore.WithLock(() =>
                {
                    var d = Read(dir);
                    change(d);
                    Directory.CreateDirectory(dir);
                    Files.WriteAtomic(PathOf(dir), Encoding.UTF8.GetBytes(Json.Write(d)));
                    return true;
                });
        }
    }

    // worker.log: one line per event; no headers, bodies, query strings or tokens (Redact); kept below 256 KB.
    public static class CloudLog
    {
        public static string Dir;
        static readonly object Gate = new object();
        static readonly Regex Query = new Regex(@"\?[^\s""']*", RegexOptions.CultureInvariant);
        static readonly Regex Secretish = new Regex(@"(?<![A-Za-z0-9_\-.~+])[A-Za-z0-9_\-.~+]{32,}(?![A-Za-z0-9_\-.~+])", RegexOptions.CultureInvariant);

        public static string Redact(string s)
        {
            if (s == null) return null;
            s = Query.Replace(s, "?...");
            return Secretish.Replace(s, "[redacted]");
        }

        public static void Write(string line)
        {
            if (Dir == null) return;
            try
            {
                lock (Gate)
                {
                    Directory.CreateDirectory(Dir);
                    var path = Path.Combine(Dir, "worker.log");
                    var info = new FileInfo(path);
                    if (info.Exists && info.Length > 256 * 1024)
                    {
                        var old = path + ".1";
                        if (File.Exists(old)) File.Delete(old);
                        File.Move(path, old);
                    }
                    File.AppendAllText(path, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + Redact(line) + "\r\n", new UTF8Encoding(false));
                }
            }
            catch { }
        }
    }

    // ------------------------------------------------------------------ HTTP

    public sealed class HttpRequestData
    {
        public string Method = "GET";
        public string Url;
        public string ContentType;
        public byte[] Body;
        public int BodyOffset;
        public int BodyCount = -1;
        public List<KeyValuePair<string, string>> Headers = new List<KeyValuePair<string, string>>();
        public void Header(string name, string value) { Headers.Add(new KeyValuePair<string, string>(name, value)); }
    }

    public sealed class HttpResponseData
    {
        public int Status;
        public WebHeaderCollection Headers = new WebHeaderCollection();
        public string Body = "";
        public Dictionary<string, object> JsonBody() { return Json.Parse(Body); }
        public TimeSpan? RetryAfter
        {
            get
            {
                int s;
                var v = Headers["Retry-After"];
                return v != null && int.TryParse(v.Trim(), out s) && s >= 0 ? (TimeSpan?)TimeSpan.FromSeconds(Math.Min(s, 86400)) : null;
            }
        }
    }

    public static class Http
    {
        public static string UserAgent = "MinecraftServerPanel";
        public static int TimeoutMs = 60000;

        static Http()
        {
            try { ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
            catch { try { ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12; } catch { } }
        }

        // Only https (or, in tests, http://127.0.0.1).
        public static void CheckUrl(string url)
        {
            Uri u;
            if (!Uri.TryCreate(url, UriKind.Absolute, out u)) throw new CloudException("server", "invalid address");
            if (u.Scheme == Uri.UriSchemeHttps) return;
            if (Endpoints.AllowLoopbackHttpForTests && u.Scheme == Uri.UriSchemeHttp && u.Host == "127.0.0.1") return;
            throw new CloudException("server", "refused: not https (" + u.Scheme + "://" + u.Host + ")");
        }

        public static HttpResponseData Send(HttpRequestData q)
        {
            CheckUrl(q.Url);
            var w = (HttpWebRequest)WebRequest.Create(q.Url);
            w.Method = q.Method;
            w.AllowAutoRedirect = false;
            w.UserAgent = UserAgent;
            w.Timeout = TimeoutMs;
            w.ReadWriteTimeout = TimeoutMs;
            w.KeepAlive = true;
            w.ServicePoint.Expect100Continue = false;
            w.AllowWriteStreamBuffering = false;
            foreach (var h in q.Headers)
            {
                if (string.Equals(h.Key, "Content-Range", StringComparison.OrdinalIgnoreCase) || !WebHeaderCollection.IsRestricted(h.Key)) w.Headers.Add(h.Key, h.Value);
                else if (string.Equals(h.Key, "Accept", StringComparison.OrdinalIgnoreCase)) w.Accept = h.Value;
            }
            var path = new Uri(q.Url).GetLeftPart(UriPartial.Path);
            try
            {
                int count = q.Body == null ? 0 : (q.BodyCount < 0 ? q.Body.Length - q.BodyOffset : q.BodyCount);
                if (q.ContentType != null) w.ContentType = q.ContentType;
                if (q.Body != null || q.Method == "PUT" || q.Method == "POST" || q.Method == "PATCH")
                {
                    w.ContentLength = count;
                    if (count > 0) using (var s = w.GetRequestStream()) s.Write(q.Body, q.BodyOffset, count);
                }
                using (var r = (HttpWebResponse)w.GetResponse()) return Read(r);
            }
            catch (WebException e)
            {
                var r = e.Response as HttpWebResponse;
                if (r != null) using (r) return Read(r);
                CloudLog.Write(q.Method + " " + path + " -> " + e.Status);
                throw new CloudException("network", "network error (" + e.Status + ")");
            }
            catch (IOException e)
            {
                CloudLog.Write(q.Method + " " + path + " -> " + e.GetType().Name);
                throw new CloudException("network", "network error");
            }
        }

        static HttpResponseData Read(HttpWebResponse r)
        {
            var d = new HttpResponseData();
            d.Status = (int)r.StatusCode;
            d.Headers = r.Headers;
            try
            {
                using (var s = r.GetResponseStream())
                using (var reader = new StreamReader(s, Encoding.UTF8))
                {
                    var buf = new char[8192];
                    var sb = new StringBuilder();
                    int n;
                    while ((n = reader.Read(buf, 0, buf.Length)) > 0 && sb.Length < 4 * 1024 * 1024) sb.Append(buf, 0, n);
                    d.Body = sb.ToString();
                }
            }
            catch { }
            return d;
        }

        public static string Form(params string[] pairs)
        {
            var sb = new StringBuilder();
            for (int i = 0; i + 1 < pairs.Length; i += 2)
            {
                if (pairs[i + 1] == null) continue;
                if (sb.Length > 0) sb.Append('&');
                sb.Append(Uri.EscapeDataString(pairs[i])).Append('=').Append(Uri.EscapeDataString(pairs[i + 1]));
            }
            return sb.ToString();
        }

        public static HttpResponseData PostForm(string url, string form)
        {
            var q = new HttpRequestData();
            q.Method = "POST";
            q.Url = url;
            q.ContentType = "application/x-www-form-urlencoded";
            q.Body = Encoding.UTF8.GetBytes(form);
            return Send(q);
        }

        // Maps a provider answer to an error: 401/400 invalid_grant -> signin, 429/5xx -> server (retried), quota -> quota.
        public static CloudException Error(string what, HttpResponseData r)
        {
            var body = r.Body ?? "";
            string code = "server";
            if (r.Status == 401 || body.Contains("invalid_grant") || body.Contains("interaction_required")) code = "signin";
            if (body.Contains("AADSTS65001") || body.Contains("AADSTS90094") || body.Contains("consent_required")) code = "consent";
            if (r.Status == 507 || body.Contains("storageQuotaExceeded") || body.Contains("quotaLimitReached")) code = "quota";
            if (r.Status == 403 && (body.Contains("rateLimitExceeded") || body.Contains("userRateLimitExceeded"))) code = "server";
            else if (r.Status == 403 && code == "server") code = "signin";
            if (r.Status == 404) code = "server";
            // The Drive API is turned off in the Google Cloud project of this build (docs/cloud-setup.md step 3): not the sign-in.
            if (body.Contains("accessNotConfigured") || body.Contains("SERVICE_DISABLED")) code = "api";
            var reason = Regex.Match(body, "\"reason\"\\s*:\\s*\"([A-Za-z_]{1,60})\"");
            CloudLog.Write(what + " -> HTTP " + r.Status + " (" + code + (reason.Success ? ", " + reason.Groups[1].Value : "") + ")");
            return new CloudException(code, what + ": HTTP " + r.Status, r.RetryAfter);
        }
    }

    public static class Pkce
    {
        static readonly RandomNumberGenerator Random = new RNGCryptoServiceProvider();
        public static string RandomString(int bytes)
        {
            var b = new byte[bytes];
            lock (Random) Random.GetBytes(b);
            return Base64Url(b);
        }
        public static string Base64Url(byte[] b) { return Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_'); }
        public static string Challenge(string verifier)
        {
            using (var sha = SHA256.Create()) return Base64Url(sha.ComputeHash(Encoding.ASCII.GetBytes(verifier)));
        }
        // Constant-time comparison (the sign-in state).
        public static bool SameText(string a, string b)
        {
            if (a == null || b == null) return false;
            int diff = a.Length ^ b.Length;
            for (int i = 0; i < Math.Min(a.Length, b.Length); i++) diff |= a[i] ^ b[i];
            return diff == 0;
        }
        // The id_token's payload (display only: the e-mail / user name of the account).
        public static Dictionary<string, object> IdTokenPayload(string idToken)
        {
            try
            {
                var parts = (idToken ?? "").Split('.');
                if (parts.Length < 2) return null;
                var p = parts[1].Replace('-', '+').Replace('_', '/');
                while (p.Length % 4 != 0) p += "=";
                return Json.Parse(Encoding.UTF8.GetString(Convert.FromBase64String(p)));
            }
            catch { return null; }
        }
    }

    // ------------------------------------------------------------------ upload engine

    public sealed class RemoteItem
    {
        public string Id;
        public string Name;
        public long Size = -1;
        public string Md5;       // Google (hex), null for OneDrive
        public string CreatedUtc; // when the provider stored it (ISO 8601, UTC); null if not known
    }

    public sealed class UploadSession
    {
        public string Edition, File, Url;
        public long Size;
    }

    public sealed class ChunkResult
    {
        public bool Done;
        public long Next;         // when not done: the next byte the provider expects
        public RemoteItem Item;   // when done
    }

    // One cloud account. Methods throw CloudException on errors.
    public interface ICloudTarget
    {
        void Prepare();                                                   // access token, folders
        UploadSession Start(string edition, string name, long size);
        long QueryOffset(UploadSession s);                                // -1: session gone (start again); s.Size: complete
        RemoteItem Completed(UploadSession s);                            // after QueryOffset returned s.Size
        ChunkResult PutChunk(UploadSession s, byte[] buffer, int count, long offset);
        bool Verify(RemoteItem item, string localPath, long size);
        List<RemoteItem> List(string edition);                            // our backups (name pattern; Google: our marker too)
        void Delete(RemoteItem item);
    }

    public static class Uploader
    {
        public const int ChunkSize = 5 * 1024 * 1024;     // a multiple of Google's 256 KiB and Graph's 320 KiB
        public const int KeepCount = 10;
        public static readonly Regex BackupName = new Regex(@"^backup_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.zip\z", RegexOptions.CultureInvariant);
        public static readonly string[] Editions = { "bedrock", "java" };
        // The subfolder of each edition in the cloud folder ("Minecraft Server Panel\Bedrock", "...\Java").
        public static string EditionFolder(string edition) { return edition == "java" ? "Java" : "Bedrock"; }
        static readonly int[] BackoffMinutes = { 1, 5, 15, 30, 60, 120 };
        public static Func<DateTime> Now = () => DateTime.UtcNow;
        public static Func<bool> HostRunning = () => false;    // the worker sets the real check (the server's mutex)

        public static TimeSpan Backoff(int attempt)
        {
            if (attempt < 1) attempt = 1;
            return TimeSpan.FromMinutes(attempt <= BackoffMinutes.Length ? BackoffMinutes[attempt - 1] : 360);
        }

        // Backups added with the panel's "Restore from a file…" (app\imported-backups.txt, lines "<edition>/<name>"): they came from
        // somewhere else (often this cloud) and are never uploaded again.
        public const string ImportedListFile = "imported-backups.txt";

        public static HashSet<string> ImportedBackups(string rootDir)
        {
            var r = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            try
            {
                var f = Path.Combine(Path.Combine(rootDir, "app"), ImportedListFile);
                if (File.Exists(f)) foreach (var l in File.ReadAllLines(f)) if (l.Trim().Length > 0) r.Add(l.Trim());
            }
            catch { }
            return r;
        }

        // The newest local backup of each edition (rootDir\bedrock\backups, rootDir\java\backups); imported backups are skipped,
        // and so are backups made while the server runs or after a crash: they stay on this computer.
        public static Dictionary<string, string> NewestBackups(string rootDir)
        {
            var r = new Dictionary<string, string>();
            var imported = ImportedBackups(rootDir);
            foreach (var e in Editions)
            {
                var dir = Path.Combine(Path.Combine(rootDir, e), "backups");
                try
                {
                    if (!Directory.Exists(dir)) continue;
                    var newest = new DirectoryInfo(dir).GetFiles("backup_*.zip").Where(f => BackupName.IsMatch(f.Name) && !imported.Contains(e + "/" + f.Name)).OrderByDescending(f => f.Name).FirstOrDefault(f => !IsLocalOnlyBackup(f.FullName));
                    if (newest != null) r[e] = newest.FullName;
                }
                catch { }
            }
            return r;
        }

        // A backup made while the server ran or after a crash: its zip has a backup-info.json entry with Kind "running" or "crash"
        // (common.ps1 New-Backup). Only the zip's table of contents and that small entry are read; false for anything unreadable.
        public static bool IsLocalOnlyBackup(string path)
        {
            try
            {
                using (var z = ZipFile.OpenRead(path))
                {
                    var e = z.GetEntry("backup-info.json");
                    if (e == null || e.Length > 65536) return false;
                    using (var r = new StreamReader(e.Open(), Encoding.UTF8, true))
                    {
                        var d = new JavaScriptSerializer().DeserializeObject(r.ReadToEnd()) as Dictionary<string, object>;
                        object k;
                        if (d == null || !d.TryGetValue("Kind", out k)) return false;
                        var kind = k as string;
                        return kind == "running" || kind == "crash";
                    }
                }
            }
            catch { return false; }
        }

        static string LastUploaded(Dictionary<string, object> t, string edition) { return Json.Str(Json.Obj(t, "lastUploaded"), edition); }
        static string Blocked(Dictionary<string, object> t, string edition) { return Json.Str(Json.Obj(t, "blocked"), edition); }

        // Is there something to upload now for this target (a newer backup, the retry time has come)?
        public static bool IsDue(Dictionary<string, object> t, Dictionary<string, string> newest, DateTime now)
        {
            if (Json.Str(t, "state") == "needsSignIn") return false;
            bool pending = newest.Any(kv =>
            {
                var name = Path.GetFileName(kv.Value);
                return name != LastUploaded(t, kv.Key) && name != Blocked(t, kv.Key);
            });
            if (!pending) return false;
            DateTime next;
            var n = Json.Str(t, "nextRetryUtc");
            return n == null || !DateTime.TryParse(n, null, System.Globalization.DateTimeStyles.RoundtripKind, out next) || next.ToUniversalTime() <= now;
        }

        // Nothing to upload, but the list of what is in the cloud is wanted: "Upload now" was pressed (listNow), or none was read
        // yet (a new sign-in, an update from before 3.5.1) and no listing failed in the last hour (no worker start every minute
        // while offline).
        public static bool NeedsList(Dictionary<string, object> t, DateTime now)
        {
            if (Json.Str(t, "state") == "needsSignIn") return false;
            object o;
            if (t.TryGetValue("listNow", out o) && o is bool && (bool)o) return true;
            if (t.ContainsKey("remote")) return false;
            DateTime failed;
            var f = Json.Str(t, "listFailedUtc");
            return f == null || !DateTime.TryParse(f, null, System.Globalization.DateTimeStyles.RoundtripKind, out failed) || now - failed.ToUniversalTime() >= TimeSpan.FromHours(1);
        }

        // Only reads the list (no upload); an error is only logged and leaves the state as it is.
        public static void ListOnly(ICloudTarget target, string provider, string dataDir, Dictionary<string, string> newest)
        {
            try
            {
                target.Prepare();
                RecordRemote(target, provider, dataDir, newest);
            }
            catch (CloudException x) { CloudLog.Write(provider + ": could not list the backups there (" + x.Code + ")"); }
            catch (Exception x) { CloudLog.Write(provider + ": could not list the backups there (" + x.GetType().Name + ")"); }
            Set(dataDir, provider, t =>
            {
                t.Remove("listNow");
                if (!t.ContainsKey("remote")) t["listFailedUtc"] = Iso(Now());
            });
        }

        static void Set(string dir, string provider, Action<Dictionary<string, object>> change)
        {
            StatusFile.Update(dir, d => change(StatusFile.Target(d, provider)));
        }

        static Dictionary<string, object> Sub(Dictionary<string, object> t, string key)
        {
            var o = Json.Obj(t, key);
            if (o == null) { o = new Dictionary<string, object>(); t[key] = o; }
            return o;
        }

        static string Iso(DateTime t) { return t.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ"); }

        // Uploads what is due for one target. Returns the state written to status.json.
        public static string Run(ICloudTarget target, string provider, string dataDir, Dictionary<string, string> newest)
        {
            try
            {
                target.Prepare();
                foreach (var e in Editions)
                {
                    string path;
                    if (!newest.TryGetValue(e, out path)) continue;
                    var name = Path.GetFileName(path);
                    var st = StatusFile.Target(StatusFile.Read(dataDir), provider);
                    if (name == LastUploaded(st, e) || name == Blocked(st, e)) continue;
                    UploadOne(target, provider, dataDir, e, path);
                }
                RecordRemote(target, provider, dataDir, newest);
                Set(dataDir, provider, t =>
                {
                    t["state"] = "idle";
                    t["attempt"] = 0;
                    t.Remove("nextRetryUtc");
                    t.Remove("file"); t.Remove("bytes"); t.Remove("total"); t.Remove("edition");
                });
                return "idle";
            }
            catch (PausedException)
            {
                Set(dataDir, provider, t => { t["state"] = "paused"; t.Remove("nextRetryUtc"); });
                CloudLog.Write(provider + ": paused (the server was started)");
                return "paused";
            }
            catch (CloudException x)
            {
                return Fail(provider, dataDir, x, newest);
            }
            catch (Exception x)
            {
                return Fail(provider, dataDir, new CloudException("local", x.GetType().Name), newest);
            }
        }

        // What is in the cloud now, for the panel ("remote" in status.json): our backups of each server, newest first, with size
        // and upload time. Only the servers with a local backup or an earlier upload are listed (listing creates the server's folder
        // there). A listing that fails is only logged: the last list stays.
        static void RecordRemote(ICloudTarget target, string provider, string dataDir, Dictionary<string, string> newest)
        {
            try
            {
                var st = StatusFile.Target(StatusFile.Read(dataDir), provider);
                var remote = new Dictionary<string, object>();
                foreach (var e in Editions)
                {
                    if (!newest.ContainsKey(e) && LastUploaded(st, e) == null) continue;
                    var items = new List<object>();
                    foreach (var x in target.List(e).Where(x => x.Name != null && BackupName.IsMatch(x.Name)).OrderByDescending(x => x.Name))
                    {
                        var d = new Dictionary<string, object>();
                        d["name"] = x.Name;
                        d["size"] = x.Size;
                        d["createdUtc"] = x.CreatedUtc;
                        items.Add(d);
                    }
                    remote[e] = items.ToArray();
                }
                remote["checkedUtc"] = Iso(Now());
                Set(dataDir, provider, t => { t["remote"] = remote; t.Remove("listNow"); t.Remove("listFailedUtc"); });
            }
            catch (CloudException x) { CloudLog.Write(provider + ": could not list the backups there (" + x.Code + ")"); }
        }

        static string Fail(string provider, string dataDir, CloudException x, Dictionary<string, string> newest)
        {
            string state = null;
            Set(dataDir, provider, t =>
            {
                var err = new Dictionary<string, object>();
                err["timeUtc"] = Iso(Now());
                err["code"] = x.Code;
                t["lastError"] = err;
                if (x.Code == "signin" || x.Code == "consent")
                {
                    state = "needsSignIn";
                    t.Remove("nextRetryUtc");
                }
                else if (x.Code == "quota")
                {
                    // Not retried in a loop: only when there is a newer backup.
                    state = "error";
                    var blocked = Sub(t, "blocked");
                    foreach (var kv in newest) if (Path.GetFileName(kv.Value) != LastUploaded(t, kv.Key)) blocked[kv.Key] = Path.GetFileName(kv.Value);
                    t.Remove("nextRetryUtc");
                }
                else
                {
                    state = "waiting";
                    int attempt = 1;
                    object a;
                    if (t.TryGetValue("attempt", out a) && a != null) attempt = Convert.ToInt32(a) + 1;
                    t["attempt"] = attempt;
                    var wait = Backoff(attempt);
                    if (x.RetryAfter.HasValue && x.RetryAfter.Value > wait) wait = x.RetryAfter.Value;
                    t["nextRetryUtc"] = Iso(Now() + wait);
                }
                t["state"] = state;
            });
            CloudLog.Write(provider + ": " + state + " (" + x.Code + ") " + x.Message);
            return state;
        }

        static UploadSession LoadSession(string dataDir, string provider)
        {
            var d = TokenStore.ReadProtected(TokenStore.SessionFile(dataDir, provider), provider);
            if (d == null) return null;
            var s = new UploadSession();
            s.Edition = Json.Str(d, "edition"); s.File = Json.Str(d, "file"); s.Url = Json.Str(d, "url");
            object size;
            s.Size = d.TryGetValue("size", out size) && size != null ? Convert.ToInt64(size) : -1;
            return s.Url == null ? null : s;
        }

        static void SaveSession(string dataDir, string provider, UploadSession s)
        {
            var d = new Dictionary<string, object>();
            d["edition"] = s.Edition; d["file"] = s.File; d["url"] = s.Url; d["size"] = s.Size;
            TokenStore.WriteProtected(TokenStore.SessionFile(dataDir, provider), provider, d);
        }

        static void DeleteSession(string dataDir, string provider)
        {
            try { File.Delete(TokenStore.SessionFile(dataDir, provider)); } catch { }
        }

        static void UploadOne(ICloudTarget target, string provider, string dataDir, string edition, string path)
        {
            var name = Path.GetFileName(path);
            // FileShare.Delete: if the backup rotation deletes the file meanwhile, this handle still reads it.
            using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
            {
                long size = f.Length;
                Set(dataDir, provider, t => { t["state"] = "uploading"; t["edition"] = edition; t["file"] = name; t["bytes"] = 0L; t["total"] = size; });
                CloudLog.Write(provider + ": uploading " + edition + "/" + name + " (" + size + " bytes)");
                RemoteItem item = null;
                long offset = 0;
                var session = LoadSession(dataDir, provider);
                if (session != null && session.Edition == edition && session.File == name && session.Size == size)
                {
                    offset = target.QueryOffset(session);
                    if (offset < 0) session = null;
                    else if (offset >= size) item = target.Completed(session);
                    else CloudLog.Write(provider + ": resuming at " + offset);
                }
                else session = null;
                if (session == null)
                {
                    DeleteSession(dataDir, provider);
                    session = target.Start(edition, name, size);
                    SaveSession(dataDir, provider, session);
                    offset = 0;
                }
                var buffer = new byte[ChunkSize];
                int restarts = 0;
                while (item == null)
                {
                    if (HostRunning()) throw new PausedException();
                    int count = (int)Math.Min(ChunkSize, size - offset);
                    f.Position = offset;
                    int read = 0;
                    while (read < count)
                    {
                        int n = f.Read(buffer, read, count - read);
                        if (n <= 0) throw new CloudException("local", "the backup file ended early");
                        read += n;
                    }
                    ChunkResult r;
                    try { r = target.PutChunk(session, buffer, count, offset); }
                    catch (CloudException x)
                    {
                        if (x.Code != "network" && x.Code != "server") throw;
                        // Ask where the provider stands and continue from there (once per failure; then the normal backoff).
                        long now = target.QueryOffset(session);
                        if (now < 0)
                        {
                            if (++restarts > 2) throw;
                            DeleteSession(dataDir, provider);
                            session = target.Start(edition, name, size);
                            SaveSession(dataDir, provider, session);
                            offset = 0;
                            continue;
                        }
                        if (now >= size) { item = target.Completed(session); break; }
                        if (now <= offset) throw;
                        offset = now;
                        continue;
                    }
                    if (r.Done) { item = r.Item; break; }
                    if (r.Next < 0)
                    {
                        // The session expired: start again from the beginning.
                        if (++restarts > 2) throw new CloudException("server", "the upload session keeps expiring");
                        DeleteSession(dataDir, provider);
                        session = target.Start(edition, name, size);
                        SaveSession(dataDir, provider, session);
                        offset = 0;
                        continue;
                    }
                    offset = r.Next;
                    long done = offset;
                    Set(dataDir, provider, t => { t["bytes"] = done; });
                }
                DeleteSession(dataDir, provider);
                if (item == null || !target.Verify(item, path, size))
                {
                    if (item != null) try { target.Delete(item); } catch { }
                    throw new CloudException("verify", "the uploaded file does not match the backup");
                }
                Set(dataDir, provider, t =>
                {
                    Sub(t, "lastUploaded")[edition] = name;
                    var b = Json.Obj(t, "blocked");
                    if (b != null) b.Remove(edition);
                    var ok = new Dictionary<string, object>();
                    ok["timeUtc"] = Iso(Now());
                    ok["file"] = name;
                    ok["edition"] = edition;
                    t["lastSuccess"] = ok;
                    t.Remove("lastError");
                    t["bytes"] = size;
                });
                CloudLog.Write(provider + ": uploaded " + edition + "/" + name);
            }
            // Keep the 10 newest of our backups there; never touch other files.
            var mine = target.List(edition).Where(x => x.Name != null && BackupName.IsMatch(x.Name)).OrderByDescending(x => x.Name).ToList();
            foreach (var old in mine.Skip(KeepCount))
            {
                if (old.Name == name) continue;
                try { target.Delete(old); CloudLog.Write(provider + ": deleted old " + edition + "/" + old.Name); }
                catch (CloudException x) { CloudLog.Write(provider + ": could not delete " + old.Name + " (" + x.Code + ")"); }
            }
        }

        public static string Md5Hex(string path)
        {
            using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
            using (var md5 = MD5.Create())
                return BitConverter.ToString(md5.ComputeHash(f)).Replace("-", "").ToLowerInvariant();
        }
    }

    // ------------------------------------------------------------------ the worker process

    public static class Worker
    {
        public static readonly string MutexName = MutexNames.Of(@"Local\MinecraftServerPanel.CloudWorker");
        public static readonly string HostMutexName = MutexNames.Of(@"Local\MinecraftServerPanel.Host");
        public static string WorkerMutex = MutexName;
        // provider, data folder -> target (null if the provider is not available in this build). Set by the provider classes.
        public static Func<string, string, ICloudTarget> TargetFactory = CreateTarget;
        public static Action<TimeSpan> Sleep = t => Thread.Sleep(t);
        public static TimeSpan MaxRun = TimeSpan.FromHours(3);
        public static TimeSpan StayFor = TimeSpan.FromMinutes(30);

        static ICloudTarget CreateTarget(string provider, string dataDir)
        {
            if (!Providers.IsConfigured(provider)) return null;
            if (provider == Providers.Google) return new GoogleDriveTarget(dataDir);
            if (provider == Providers.OneDrive) return new OneDriveTarget(dataDir);
            return null;
        }

        // ServerPanel.exe --cloud-worker --app <app folder> [--data <cloud data folder>]. Exit 0 done, 2 bad arguments, 3 already running.
        public static int Run(string[] args, TextWriter output)
        {
            string app = null, data = null;
            for (int i = 1; i + 1 < args.Length; i += 2)
            {
                if (args[i] == "--app") app = args[i + 1];
                else if (args[i] == "--data") data = args[i + 1];
            }
            if (string.IsNullOrEmpty(app) || !Directory.Exists(app)) { output.WriteLine("usage: --cloud-worker --app <folder> [--data <folder>]"); return 2; }
            if (string.IsNullOrEmpty(data)) data = DefaultDataDir(app);
            bool created;
            using (var m = new Mutex(true, WorkerMutex, out created))
            {
                if (!created) return 3;
                try
                {
                    NativeMethods.EnterBackgroundMode();
                    Uploader.HostRunning = () => MutexExists(HostMutexName);
                    return Loop(app, data);
                }
                finally { try { m.ReleaseMutex(); } catch { } }
            }
        }

        // ServerPanel.exe --cloud-signout-all [--data <cloud data folder>] (uninstall): Google access is revoked where it can be
        // (Microsoft has no revocation), then every token and upload session file is deleted. Exit 0; best effort, quick timeouts.
        public static int SignOutAll(string[] args, TextWriter output)
        {
            string data = null;
            for (int i = 1; i + 1 < args.Length; i += 2)
                if (args[i] == "--data") data = args[i + 1];
            if (string.IsNullOrEmpty(data)) data = DefaultDataDir(AppDomain.CurrentDomain.BaseDirectory);
            if (!Directory.Exists(data)) return 0;
            Http.TimeoutMs = 8000;
            foreach (var p in Providers.All)
            {
                if (!TokenStore.Exists(data, p)) continue;
                bool revoked = false;
                try
                {
                    var t = TokenStore.Load(data, p);
                    if (p == Providers.Google && t != null && Providers.IsConfigured(p)) revoked = GoogleAuth.Revoke(t.RefreshToken);
                }
                catch (Exception e) { CloudLog.Write(p + ": sign-out " + e.GetType().Name); }
                TokenStore.Delete(data, p);
                output.WriteLine(p + ": signed out" + (revoked ? " (access revoked)" : ""));
            }
            StatusFile.Update(data, d =>
            {
                foreach (var p in Providers.All)
                {
                    var t = StatusFile.Target(d, p);
                    t.Clear();
                    t["state"] = "signedOut";
                }
            });
            return 0;
        }

        public static string DefaultDataDir(string appDir)
        {
            string root = null;
            try { root = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData); } catch { }
            if (string.IsNullOrEmpty(root)) root = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (string.IsNullOrEmpty(root)) root = appDir;
            return Path.Combine(Path.Combine(root, "MinecraftServerPanel"), "cloud");
        }

        static bool MutexExists(string name)
        {
            Mutex m;
            if (Mutex.TryOpenExisting(name, out m)) { m.Dispose(); return true; }
            return false;
        }

        // Settings the worker needs from management-settings.json: which accounts upload (CloudGoogleEnabled, CloudOneDriveEnabled).
        public static bool Enabled(string appDir, string provider)
        {
            try
            {
                var d = Json.Parse(File.ReadAllText(Path.Combine(appDir, "management-settings.json")));
                object o;
                return d != null && d.TryGetValue(Providers.SettingKey(provider), out o) && o is bool && (bool)o;
            }
            catch { return false; }
        }

        public static int Loop(string appDir, string dataDir)
        {
            CloudLog.Dir = dataDir;
            var root = Path.GetDirectoryName(Path.GetFullPath(appDir).TrimEnd('\\')) ?? appDir;
            var started = Uploader.Now();
            StatusFile.Update(dataDir, d =>
            {
                var w = new Dictionary<string, object>();
                w["pid"] = System.Diagnostics.Process.GetCurrentProcess().Id;
                w["startedUtc"] = started.ToString("yyyy-MM-ddTHH:mm:ssZ");
                d["worker"] = w;
            });
            try
            {
                while (Uploader.Now() - started < MaxRun)
                {
                    if (Uploader.HostRunning()) break;
                    var newest = Uploader.NewestBackups(root);
                    DateTime? earliest = null;
                    foreach (var p in Providers.All)
                    {
                        if (!Enabled(appDir, p) || !TokenStore.Exists(dataDir, p)) continue;
                        var t = StatusFile.Target(StatusFile.Read(dataDir), p);
                        if (Uploader.IsDue(t, newest, Uploader.Now()))
                        {
                            var target = TargetFactory(p, dataDir);
                            if (target == null) continue;
                            if (Uploader.Run(target, p, dataDir, newest) == "paused") return 0;
                            t = StatusFile.Target(StatusFile.Read(dataDir), p);
                        }
                        else if (Uploader.NeedsList(t, Uploader.Now()))
                        {
                            var target = TargetFactory(p, dataDir);
                            if (target != null) Uploader.ListOnly(target, p, dataDir, newest);
                            t = StatusFile.Target(StatusFile.Read(dataDir), p);
                        }
                        DateTime next;
                        var n = Json.Str(t, "nextRetryUtc");
                        if (Json.Str(t, "state") == "waiting" && n != null && DateTime.TryParse(n, null, System.Globalization.DateTimeStyles.RoundtripKind, out next))
                            if (earliest == null || next.ToUniversalTime() < earliest.Value) earliest = next.ToUniversalTime();
                    }
                    // A retry soon: wait for it (a sleeping process costs no CPU); otherwise stop. The panel or the next server
                    // stop starts the worker again.
                    if (earliest == null || earliest.Value - Uploader.Now() > StayFor) break;
                    var wait = earliest.Value - Uploader.Now();
                    if (wait > TimeSpan.Zero) Sleep(wait);
                }
            }
            finally
            {
                StatusFile.Update(dataDir, d => d.Remove("worker"));
            }
            return 0;
        }
    }

    static class NativeMethods
    {
        [DllImport("kernel32.dll")]
        static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll")]
        static extern bool SetPriorityClass(IntPtr process, uint priorityClass);
        const uint ProcessModeBackgroundBegin = 0x00100000;

        // Background processing mode (lower CPU, I/O and memory priority). Nothing here asks Windows to stay awake.
        internal static void EnterBackgroundMode()
        {
            try { SetPriorityClass(GetCurrentProcess(), ProcessModeBackgroundBegin); } catch (Exception) { }
            try { Thread.CurrentThread.Priority = ThreadPriority.Lowest; } catch (Exception) { }
        }
    }
}

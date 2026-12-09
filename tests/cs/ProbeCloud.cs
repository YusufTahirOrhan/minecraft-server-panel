// Cloud backup engine (app\src\Cloud.cs) without the panel: token store (DPAPI), status file, HTTP rules, the upload loop with resume,
// backoff and rotation against an in-memory fake target, and the worker loop. Everything is written below the given work folder;
// nothing goes to the internet (provider tests use fake servers on 127.0.0.1, see ProbeCloudProviders.cs).
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using MinecraftServerPanel.Cloud;

static partial class ProbeCloud
{
    static int good, bad;
    static string Work;

    static void Check(bool ok, string name, object detail)
    {
        if (ok) { good++; Console.WriteLine("  ok   " + name); }
        else { bad++; Console.WriteLine("  BAD  " + name + (detail == null ? "" : "  -> " + Show(detail))); }
    }

    static string Show(object o)
    {
        if (o == null) return "null";
        if (o is string) return (string)o;
        try { return Json.Write(o); } catch { return o.ToString(); }
    }

    static void Allow(bool on)
    {
        typeof(Endpoints).GetField("AllowLoopbackHttpForTests", BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public).SetValue(null, on);
    }

    // ------------------------------------------------------------------ in-memory target
    sealed class FakeTarget : ICloudTarget
    {
        public Dictionary<string, byte[]> Received = new Dictionary<string, byte[]>();    // session url -> bytes so far
        public List<RemoteItem> Items = new List<RemoteItem>();
        public Dictionary<string, string> EditionOf = new Dictionary<string, string>();
        public List<int> Chunks = new List<int>();
        public int Sessions, Deletes;
        public int FailChunkAt = -1;          // throw network on this chunk index (once)
        public bool AcceptBeforeFail;         // the failing chunk was actually received
        public int ExpireAtChunk = -1;        // PutChunk returns Next = -1 (session expired) on this chunk index (once)
        public string FailPrepare;            // error code thrown by Prepare
        public bool CorruptMd5;
        public Func<bool> DuringChunk;

        public void Prepare() { if (FailPrepare != null) throw new CloudException(FailPrepare, "fake " + FailPrepare, FailPrepare == "server" ? (TimeSpan?)TimeSpan.FromMinutes(90) : null); }

        public UploadSession Start(string edition, string name, long size)
        {
            Sessions++;
            var s = new UploadSession();
            s.Edition = edition; s.File = name; s.Size = size;
            s.Url = "https://fake.invalid/upload?upload_id=SESSIONSECRET" + Sessions;
            Received[s.Url] = new byte[0];
            EditionOf[s.Url] = edition;
            return s;
        }

        public long QueryOffset(UploadSession s)
        {
            byte[] b;
            return Received.TryGetValue(s.Url, out b) ? b.Length : -1;
        }

        public RemoteItem Completed(UploadSession s) { return Finish(s); }

        RemoteItem Finish(UploadSession s)
        {
            var it = new RemoteItem();
            it.Id = "id-" + Items.Count + "-" + s.File;
            it.Name = s.File;
            var data = Received[s.Url];
            it.Size = data.Length;
            using (var md5 = System.Security.Cryptography.MD5.Create()) it.Md5 = BitConverter.ToString(md5.ComputeHash(data)).Replace("-", "").ToLowerInvariant();
            if (CorruptMd5) it.Md5 = "00";
            Items.RemoveAll(x => x.Name == it.Name && EditionOf.ContainsKey(x.Id) && EditionOf[x.Id] == s.Edition);
            EditionOf[it.Id] = s.Edition;
            Items.Add(it);
            Received.Remove(s.Url);
            return it;
        }

        public ChunkResult PutChunk(UploadSession s, byte[] buffer, int count, long offset)
        {
            int index = Chunks.Count;
            Chunks.Add(count);
            if (DuringChunk != null && DuringChunk()) { }
            byte[] have;
            if (!Received.TryGetValue(s.Url, out have)) return new ChunkResult { Next = -1 };
            if (index == ExpireAtChunk) { ExpireAtChunk = -1; Received.Remove(s.Url); return new ChunkResult { Next = -1 }; }
            if (offset != have.Length) throw new CloudException("server", "wrong offset " + offset + " / " + have.Length);
            var all = new byte[have.Length + count];
            Buffer.BlockCopy(have, 0, all, 0, have.Length);
            Buffer.BlockCopy(buffer, 0, all, have.Length, count);
            if (index == FailChunkAt)
            {
                FailChunkAt = -1;
                if (AcceptBeforeFail) Received[s.Url] = all;
                throw new CloudException("network", "dropped");
            }
            Received[s.Url] = all;
            if (all.Length >= s.Size) return new ChunkResult { Done = true, Item = Finish(s) };
            return new ChunkResult { Next = all.Length };
        }

        public bool Verify(RemoteItem item, string localPath, long size) { return item.Size == size && item.Md5 == Uploader.Md5Hex(localPath); }

        public List<RemoteItem> List(string edition) { return Items.Where(x => EditionOf.ContainsKey(x.Id) && EditionOf[x.Id] == edition).ToList(); }

        public void Delete(RemoteItem item) { Deletes++; Items.RemoveAll(x => x.Id == item.Id); }
    }

    static string Root, Data;

    static string MakeBackup(string edition, string name, int size, int seed)
    {
        var dir = Path.Combine(Path.Combine(Root, edition), "backups");
        Directory.CreateDirectory(dir);
        var b = new byte[size];
        new Random(seed).NextBytes(b);
        var p = Path.Combine(dir, name);
        File.WriteAllBytes(p, b);
        return p;
    }

    static Dictionary<string, object> Target(string provider) { return StatusFile.Target(StatusFile.Read(Data), provider); }

    static void Reset()
    {
        foreach (var d in new[] { Root, Data }) if (Directory.Exists(d)) Directory.Delete(d, true);
        Directory.CreateDirectory(Root);
        Directory.CreateDirectory(Path.Combine(Root, "app"));
        Directory.CreateDirectory(Data);
        CloudLog.Dir = Data;
        Uploader.HostRunning = () => false;
        Uploader.Now = () => DateTime.UtcNow;
    }

    static int Main(string[] args)
    {
        Work = Path.GetFullPath(args[0]);
        Root = Path.Combine(Work, "root");
        Data = Path.Combine(Work, "cloud");
        Directory.CreateDirectory(Work);
        try
        {
            CoreTests();
            UploadTests();
            WorkerTests();
            ProviderTests();
        }
        catch (Exception e)
        {
            Check(false, "unexpected exception", e.ToString());
        }
        Check(!LeakedSecrets(), "no token, code or session address in status.json, worker.log or the token/session files", null);
        Console.WriteLine("RESULT good=" + good + " bad=" + bad);
        return bad == 0 ? 0 : 1;
    }

    // Strings the fakes hand out as secrets: none of them may appear in plain text in the data folder.
    static readonly List<string> Secrets = new List<string> { "SESSIONSECRET", "REFRESHSECRET", "ACCESSSECRET" };

    static bool LeakedSecrets()
    {
        if (!Directory.Exists(Work)) return false;
        foreach (var f in Directory.GetFiles(Work, "*", SearchOption.AllDirectories))
        {
            var name = Path.GetFileName(f);
            if (!(name.EndsWith(".json") || name.EndsWith(".log") || name.EndsWith(".1") || name.EndsWith(".token") || name.EndsWith(".session"))) continue;
            var text = Encoding.UTF8.GetString(File.ReadAllBytes(f));
            foreach (var s in Secrets) if (text.Contains(s)) { Console.WriteLine("  secret " + s + " found in " + f); return true; }
        }
        return false;
    }

    static void CoreTests()
    {
        Console.WriteLine("--- cloud: backups made while running or after a crash are never uploaded");
        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 100, 1);
        Action<string, string> live = (name, info) =>
        {
            var dir = Path.Combine(Path.Combine(Root, "bedrock"), "backups");
            Directory.CreateDirectory(dir);
            using (var z = ZipFile.Open(Path.Combine(dir, name), ZipArchiveMode.Create))
            using (var w = new StreamWriter(z.CreateEntry("backup-info.json").Open())) w.Write(info);
        };
        live("backup_2026-12-01_11-00-00.zip", "{\"Kind\":\"running\"}");
        live("backup_2026-12-01_12-00-00.zip", "{\"Kind\":\"crash\"}");
        var nb = Uploader.NewestBackups(Root);
        Check(nb.ContainsKey("bedrock") && Path.GetFileName(nb["bedrock"]) == "backup_2026-12-01_10-00-00.zip", "NewestBackups skips running and crash backups", nb);
        live("backup_2026-12-01_13-00-00.zip", "{\"Kind\":\"stop\"}");
        nb = Uploader.NewestBackups(Root);
        Check(Path.GetFileName(nb["bedrock"]) == "backup_2026-12-01_13-00-00.zip", "another kind counts as a normal backup", nb);
        Reset();
        live("backup_2026-12-01_14-00-00.zip", "{\"Kind\":\"running\"}");
        Check(!Uploader.NewestBackups(Root).ContainsKey("bedrock"), "only running backups: nothing to upload", null);

        Console.WriteLine("--- cloud: token store, status file, HTTP rules");
        Reset();
        var r = new TokenRecord();
        r.RefreshToken = "REFRESHSECRET-1"; r.Account = "someone@example.com"; r.Scope = "drive.file"; r.Generation = 7; r.CreatedUtc = "2026-12-08T10:00:00Z";
        r.Data["folder"] = "abc";
        TokenStore.Save(Data, "google", r);
        var raw = File.ReadAllBytes(TokenStore.TokenFile(Data, "google"));
        Check(!Encoding.UTF8.GetString(raw).Contains("REFRESHSECRET") && !Encoding.Unicode.GetString(raw).Contains("REFRESHSECRET"), "token file is DPAPI-encrypted (no plain refresh token)", null);
        var back = TokenStore.Load(Data, "google");
        Check(back != null && back.RefreshToken == "REFRESHSECRET-1" && back.Account == "someone@example.com" && back.Generation == 7 && (string)back.Data["folder"] == "abc", "token round trip", null);
        Check(TokenStore.Load(Data, "onedrive") == null, "the other provider's key does not open it (entropy per provider)", null);
        File.Copy(TokenStore.TokenFile(Data, "google"), TokenStore.TokenFile(Data, "onedrive"));
        Check(TokenStore.Load(Data, "onedrive") == null, "a google token file copied as onedrive.token cannot be read", null);
        File.Delete(TokenStore.TokenFile(Data, "onedrive"));
        back.RefreshToken = "REFRESHSECRET-2";
        Check(TokenStore.SaveIfSameGeneration(Data, "google", back) && TokenStore.Load(Data, "google").RefreshToken == "REFRESHSECRET-2", "rotated refresh token stored for the same sign-in", null);
        back.Generation = 6;
        back.RefreshToken = "REFRESHSECRET-3";
        Check(!TokenStore.SaveIfSameGeneration(Data, "google", back) && TokenStore.Load(Data, "google").RefreshToken == "REFRESHSECRET-2", "a token of an older sign-in is not stored", null);
        TokenStore.Delete(Data, "google");
        Check(!TokenStore.SaveIfSameGeneration(Data, "google", back) && !File.Exists(TokenStore.TokenFile(Data, "google")), "after sign-out a rotated token is not written back", null);
        File.WriteAllText(TokenStore.TokenFile(Data, "google"), "garbage");
        Check(TokenStore.Load(Data, "google") == null, "an unreadable token file -> not signed in", null);

        StatusFile.Update(Data, d => StatusFile.Target(d, "google")["state"] = "idle");
        Check((string)Target("google")["state"] == "idle" && Directory.GetFiles(Data, "*.tmp").Length == 0, "status.json written atomically (no temp file left)", null);
        File.WriteAllText(StatusFile.PathOf(Data), "{broken");
        Check(StatusFile.Read(Data) != null && Json.Obj(StatusFile.Read(Data), "targets") != null, "a broken status.json reads as empty", null);

        Allow(false);
        Func<string, bool> refused = u => { try { Http.CheckUrl(u); return false; } catch (CloudException) { return true; } };
        Check(!refused("https://www.googleapis.com/drive/v3/files") && refused("http://www.googleapis.com/x") && refused("http://127.0.0.1:5/x") && refused("ftp://x/y") && refused("nonsense"),
            "only https is accepted", null);
        Allow(true);
        Check(!refused("http://127.0.0.1:5/x") && refused("http://localhost:5/x") && refused("http://example.com/x"), "tests: http://127.0.0.1 only", null);
        var red = CloudLog.Redact("PUT https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&upload_id=SESSIONSECRETABC -> 308 token ya29.ACCESSSECRET0123456789012345678901234567890123456789");
        Check(!red.Contains("SESSIONSECRET") && !red.Contains("ACCESSSECRET") && red.Contains("/upload/drive/v3/files") && red.Contains("308"), "Redact: no query string, no token-like text; method, path and status stay", red);
        Check(Pkce.Challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "PKCE S256 (RFC 7636 test vector)", null);
        Check(Pkce.RandomString(32).Length == 43 && Pkce.RandomString(32) != Pkce.RandomString(32), "random state / verifier: 43 base64url characters", null);
        Check(Pkce.SameText("abc", "abc") && !Pkce.SameText("abc", "abd") && !Pkce.SameText("abc", "ab") && !Pkce.SameText(null, "a"), "constant-time comparison", null);
        var payload = Pkce.IdTokenPayload("x." + Pkce.Base64Url(Encoding.UTF8.GetBytes("{\"email\":\"a@b.c\"}")) + ".y");
        Check(payload != null && (string)payload["email"] == "a@b.c", "id_token payload decoded for the account label", null);
        Check(Uploader.Backoff(1) == TimeSpan.FromMinutes(1) && Uploader.Backoff(2) == TimeSpan.FromMinutes(5) && Uploader.Backoff(6) == TimeSpan.FromMinutes(120) && Uploader.Backoff(7) == TimeSpan.FromHours(6) && Uploader.Backoff(30) == TimeSpan.FromHours(6),
            "backoff: 1, 5, 15, 30, 60, 120 minutes, then every 6 hours", null);
        Check(Uploader.ChunkSize % 262144 == 0 && Uploader.ChunkSize % 327680 == 0, "chunk size is a multiple of 256 KiB and 320 KiB", null);
    }

    static void UploadTests()
    {
        Console.WriteLine("--- cloud: upload loop (in-memory target)");
        foreach (var size in new[] { 1, Uploader.ChunkSize, (int)(12.3 * 1024 * 1024) })
        {
            Reset();
            var path = MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", size, size);
            var t = new FakeTarget();
            var state = Uploader.Run(t, "google", Data, Uploader.NewestBackups(Root));
            var it = t.Items.FirstOrDefault();
            Check(state == "idle" && it != null && it.Size == size && it.Md5 == Uploader.Md5Hex(path) && t.Chunks.All(c => c == Uploader.ChunkSize || c == t.Chunks.Last()) && t.Chunks.Sum() == size,
                "upload " + size + " bytes: chunks of 5 MiB, verified (" + string.Join(",", t.Chunks.Select(c => c.ToString()).ToArray()) + ")", state);
            var st = Target("google");
            Check((string)Json.Obj(st, "lastUploaded")["bedrock"] == "backup_2026-12-01_10-00-00.zip" && Json.Obj(st, "lastSuccess") != null && !File.Exists(TokenStore.SessionFile(Data, "google")),
                "status: lastUploaded and lastSuccess; the session file is removed", st);
        }

        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 12 * 1024 * 1024, 3);
        var f = new FakeTarget();
        f.FailChunkAt = 1; f.AcceptBeforeFail = true;
        var s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "idle" && f.Sessions == 1 && f.Items.Count == 1 && f.Items[0].Size == 12 * 1024 * 1024, "a dropped connection after the chunk arrived: resumed from the provider's offset, same session", f.Chunks);
        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 12 * 1024 * 1024, 3);
        f = new FakeTarget();
        f.FailChunkAt = 1;
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        var st2 = Target("google");
        Check(s == "waiting" && (string)Json.Obj(st2, "lastError")["code"] == "network" && Convert.ToInt32(st2["attempt"]) == 1 && File.Exists(TokenStore.SessionFile(Data, "google")),
            "a dropped chunk that did not arrive: waiting (attempt 1), the session kept for resuming", st2);
        var raw = File.ReadAllBytes(TokenStore.SessionFile(Data, "google"));
        Check(!Encoding.UTF8.GetString(raw).Contains("SESSIONSECRET"), "the session file is encrypted (the address is a credential)", null);
        f.Chunks.Clear();
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "idle" && f.Sessions == 1 && f.Chunks.Count == 2 && f.Items.Count == 1, "the next run resumes the saved session at the received offset (no new session)", f.Chunks);

        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 11 * 1024 * 1024, 4);
        f = new FakeTarget();
        f.ExpireAtChunk = 1;
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "idle" && f.Sessions == 2 && f.Items.Count == 1 && f.Items[0].Size == 11 * 1024 * 1024, "an expired session (404) starts again from the beginning", f.Chunks);

        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 1000, 5);
        f = new FakeTarget();
        f.CorruptMd5 = true;
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "waiting" && f.Items.Count == 0 && (string)Json.Obj(Target("google"), "lastError")["code"] == "verify", "checksum mismatch: the remote file is deleted, error 'verify', retried later", Target("google"));

        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 1000, 5);
        var fixedNow = new DateTime(2026, 12, 8, 10, 0, 0, DateTimeKind.Utc);
        Uploader.Now = () => fixedNow;
        f = new FakeTarget();
        f.FailPrepare = "server";   // with Retry-After 90 minutes
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "waiting" && (string)Target("google")["nextRetryUtc"] == "2026-12-08T11:30:00Z", "Retry-After larger than the backoff is honoured", Target("google"));
        f.FailPrepare = "network";
        Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check((string)Target("google")["nextRetryUtc"] == "2026-12-08T10:05:00Z" && Convert.ToInt32(Target("google")["attempt"]) == 2, "second failure: 5 minutes", Target("google"));
        var newest = Uploader.NewestBackups(Root);
        Check(!Uploader.IsDue(Target("google"), newest, fixedNow.AddMinutes(4)) && Uploader.IsDue(Target("google"), newest, fixedNow.AddMinutes(5)), "IsDue: not before nextRetryUtc, then due", null);
        f.FailPrepare = "signin";
        s = Uploader.Run(f, "google", Data, newest);
        Check(s == "needsSignIn" && !Uploader.IsDue(Target("google"), newest, fixedNow.AddDays(1)), "invalid_grant -> needsSignIn, never retried by itself", Target("google"));
        StatusFile.Update(Data, d => Json.Obj(d, "targets").Remove("google"));
        f.FailPrepare = "quota";
        s = Uploader.Run(f, "google", Data, newest);
        Check(s == "error" && !Uploader.IsDue(Target("google"), newest, fixedNow.AddDays(1)), "quota full -> error, not retried for the same backup", Target("google"));
        MakeBackup("bedrock", "backup_2026-12-02_10-00-00.zip", 1000, 6);
        Check(Uploader.IsDue(Target("google"), Uploader.NewestBackups(Root), fixedNow), "quota: tried again when there is a newer backup", null);
        Uploader.Now = () => DateTime.UtcNow;

        // only the newest backup; Java to its own place; rotation keeps 10 of ours and never touches anything else
        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 100, 1);
        MakeBackup("bedrock", "backup_2026-12-02_10-00-00.zip", 100, 2);
        MakeBackup("bedrock", "backup_manual.zip", 100, 3);
        MakeBackup("java", "backup_2026-12-03_10-00-00.zip", 100, 4);
        f = new FakeTarget();
        for (int i = 0; i < 12; i++)
        {
            var it = new RemoteItem { Id = "old" + i, Name = "backup_2025-01-" + (10 + i) + "_10-00-00.zip", Size = 1 };
            f.Items.Add(it); f.EditionOf[it.Id] = "bedrock";
        }
        foreach (var n in new[] { "notes.txt", "backup_x.zip" }) { var it = new RemoteItem { Id = n, Name = n }; f.Items.Add(it); f.EditionOf[it.Id] = "bedrock"; }
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        var bedrockNames = f.List("bedrock").Select(x => x.Name).OrderBy(x => x).ToList();
        Check(s == "idle" && f.List("java").Count == 1 && f.List("java")[0].Name == "backup_2026-12-03_10-00-00.zip", "Java's newest backup goes to its own place", f.List("java").Select(x => x.Name).ToList());
        Check(bedrockNames.Contains("backup_2026-12-02_10-00-00.zip") && !bedrockNames.Contains("backup_2026-12-01_10-00-00.zip") && bedrockNames.Contains("notes.txt") && bedrockNames.Contains("backup_x.zip")
            && bedrockNames.Count(x => Uploader.BackupName.IsMatch(x)) == 10, "only the newest backup is uploaded; rotation keeps our 10 newest and leaves other files alone", bedrockNames);
        var before = f.Sessions;
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "idle" && f.Sessions == before && !Uploader.IsDue(Target("google"), Uploader.NewestBackups(Root), DateTime.UtcNow), "nothing new: no upload, not due", null);
        var rem = Json.Obj(Target("google"), "remote");
        var rj = rem == null ? null : rem["java"] as object[];
        Check(rj != null && rj.Length == 1 && Json.Str(rj[0] as Dictionary<string, object>, "name") == "backup_2026-12-03_10-00-00.zip" && ((object[])rem["bedrock"]).Length == 10
            && !Uploader.NeedsList(Target("google"), DateTime.UtcNow), "remote: listed after the run (our 10 Bedrock, 1 Java; other files not listed); no extra listing wanted", rem);

        // The list without an upload: none read yet (an update from before 3.5.1) or "Upload now" (listNow); a failed listing waits an hour.
        StatusFile.Update(Data, d => Json.Obj(Json.Obj(d, "targets"), "google").Remove("remote"));
        var t0 = DateTime.UtcNow;
        Check(Uploader.NeedsList(Target("google"), t0) && !Uploader.IsDue(Target("google"), Uploader.NewestBackups(Root), t0), "no list yet: wanted, though nothing is due", null);
        before = f.Sessions;
        f.FailPrepare = "network";
        Uploader.ListOnly(f, "google", Data, Uploader.NewestBackups(Root));
        Check(Json.Obj(Target("google"), "remote") == null && Json.Str(Target("google"), "state") == "idle" && Json.Str(Target("google"), "listFailedUtc") != null
            && !Uploader.NeedsList(Target("google"), t0.AddMinutes(30)) && Uploader.NeedsList(Target("google"), t0.AddMinutes(61)), "a failed listing: state kept, tried again only after an hour", Target("google"));
        f.FailPrepare = null;
        Uploader.ListOnly(f, "google", Data, Uploader.NewestBackups(Root));
        Check(Json.Obj(Target("google"), "remote") != null && f.Sessions == before && Json.Str(Target("google"), "listFailedUtc") == null && !Uploader.NeedsList(Target("google"), t0),
            "list only: the list is stored, nothing uploaded", Target("google"));
        StatusFile.Update(Data, d => Json.Obj(Json.Obj(d, "targets"), "google")["listNow"] = true);
        Check(Uploader.NeedsList(Target("google"), t0), "\"Upload now\" (listNow): the list is read again", null);
        Uploader.ListOnly(f, "google", Data, Uploader.NewestBackups(Root));
        Check(!Uploader.NeedsList(Target("google"), t0) && !Target("google").ContainsKey("listNow"), "after reading: listNow cleared", Target("google"));
        StatusFile.Update(Data, d => { var g = Json.Obj(Json.Obj(d, "targets"), "google"); g.Remove("remote"); g["state"] = "needsSignIn"; });
        Check(!Uploader.NeedsList(Target("google"), t0), "needs a sign-in: no listing", null);

        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 11 * 1024 * 1024, 9);
        f = new FakeTarget();
        int chunks = 0;
        Uploader.HostRunning = () => ++chunks > 1;
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "paused" && f.Items.Count == 0 && File.Exists(TokenStore.SessionFile(Data, "google")), "the server starts: paused after the current chunk, session kept", Target("google"));
        Uploader.HostRunning = () => false;
        s = Uploader.Run(f, "google", Data, Uploader.NewestBackups(Root));
        Check(s == "idle" && f.Sessions == 1 && f.Items.Count == 1, "after the stop it continues the same session", null);

        // A backup added with "Restore from a file…" (app\imported-backups.txt) is never uploaded again, even when it is the newest.
        Reset();
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 100, 1);
        MakeBackup("bedrock", "backup_2026-12-05_10-00-00.zip", 100, 2);
        MakeBackup("java", "backup_2026-12-06_10-00-00.zip", 100, 3);
        File.WriteAllText(Path.Combine(Path.Combine(Root, "app"), Uploader.ImportedListFile), "bedrock/backup_2026-12-05_10-00-00.zip\r\njava/backup_2026-12-06_10-00-00.zip\r\n");
        newest = Uploader.NewestBackups(Root);
        Check(newest.Count == 1 && Path.GetFileName(newest["bedrock"]) == "backup_2026-12-01_10-00-00.zip", "imported backups are skipped: the newest own backup per edition (none left for Java)", newest);
        f = new FakeTarget();
        s = Uploader.Run(f, "google", Data, newest);
        Check(s == "idle" && f.Items.Count == 1 && f.Items[0].Name == "backup_2026-12-01_10-00-00.zip", "only the own backup is uploaded", f.Items.Select(x => x.Name).ToList());
        MakeBackup("bedrock", "backup_2026-12-07_10-00-00.zip", 100, 4);
        Check(Path.GetFileName(Uploader.NewestBackups(Root)["bedrock"]) == "backup_2026-12-07_10-00-00.zip", "a newer own backup is uploaded as usual", null);
    }

    static void WorkerTests()
    {
        Console.WriteLine("--- cloud: worker loop");
        Reset();
        var app = Path.Combine(Root, "app");
        File.WriteAllText(Path.Combine(app, "management-settings.json"), "{\"CloudGoogleEnabled\":true,\"CloudOneDriveEnabled\":false}");
        MakeBackup("bedrock", "backup_2026-12-01_10-00-00.zip", 1000, 1);
        var r = new TokenRecord { RefreshToken = "REFRESHSECRET-W", Generation = 1 };
        TokenStore.Save(Data, "google", r);
        TokenStore.Save(Data, "onedrive", r);
        var targets = new List<string>();
        var fake = new FakeTarget();
        var oldFactory = Worker.TargetFactory;
        var sleeps = new List<TimeSpan>();
        var clock = new DateTime(2026, 12, 8, 10, 0, 0, DateTimeKind.Utc);
        Uploader.Now = () => clock;
        Worker.Sleep = t => { sleeps.Add(t); clock = clock + t; fake.FailPrepare = null; };
        Worker.TargetFactory = (p, d) => { targets.Add(p); return fake; };
        try
        {
            fake.FailPrepare = "network";
            Worker.Loop(app, Data);
            Check(targets.SequenceEqual(new[] { "google", "google" }) && sleeps.Count == 1 && sleeps[0] == TimeSpan.FromMinutes(1) && fake.Items.Count == 1,
                "worker: only the enabled account; a retry within 30 minutes is waited for (1 min), then uploaded", new object[] { targets, sleeps.Select(x => x.ToString()).ToList() });
            Check(!StatusFile.Read(Data).ContainsKey("worker"), "worker: its entry is removed from status.json at the end", null);
            targets.Clear(); sleeps.Clear();
            Worker.Loop(app, Data);
            Check(targets.Count == 0 && sleeps.Count == 0, "worker: nothing due -> exits at once", targets);
            MakeBackup("bedrock", "backup_2026-12-02_10-00-00.zip", 1000, 2);
            fake.FailPrepare = "network";
            StatusFile.Update(Data, d => StatusFile.Target(d, "google")["attempt"] = 5);
            Worker.Sleep = t => { sleeps.Add(t); clock = clock + t; };
            Worker.Loop(app, Data);
            Check(targets.Count == 1 && sleeps.Count == 0 && (string)Target("google")["state"] == "waiting", "worker: the next retry is 2 hours away -> exits (the panel or the next stop starts it again)", Target("google"));
            Uploader.HostRunning = () => true;
            targets.Clear();
            Worker.Loop(app, Data);
            Check(targets.Count == 0, "worker: does nothing while the server runs", targets);
        }
        finally
        {
            Worker.TargetFactory = oldFactory;
            Worker.Sleep = t => System.Threading.Thread.Sleep(t);
            Uploader.HostRunning = () => false;
            Uploader.Now = () => DateTime.UtcNow;
        }
    }

    static partial void ProviderTestsImpl();
    static void ProviderTests() { ProviderTestsImpl(); }
}

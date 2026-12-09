// Provider parts of the cloud backup against fake servers on 127.0.0.1 (ProbeCloudFake.cs): Microsoft sign-in (token rotation) and OneDrive uploads, Google sign-in (code exchange, refresh,
// revocation) and Google Drive uploads (folders, resumable chunks, resume, verify, rotation). Nothing here reaches Google or Microsoft.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using MinecraftServerPanel.Cloud;

static partial class ProbeCloud
{
    static partial void ProviderTestsImpl()
    {
        GoogleAuthTests();
        GoogleDriveTests();
        MicrosoftAuthTests();
        OneDriveTests();
    }

    internal static string FakeIdToken(string json)
    {
        return Pkce.Base64Url(Encoding.UTF8.GetBytes("{\"alg\":\"none\"}")) + "." + Pkce.Base64Url(Encoding.UTF8.GetBytes(json)) + ".sig";
    }

    static void GoogleAuthTests()
    {
        Console.WriteLine("== Google sign-in (fake token server)");
        var saved = new[] { Endpoints.GoogleAuthorize, Endpoints.GoogleToken, Endpoints.GoogleRevoke, Endpoints.GoogleClientId, Endpoints.GoogleClientSecret };
        using (var fake = new FakeHttp())
        {
            try
            {
                Allow(true);
                Endpoints.GoogleAuthorize = "https://accounts.google.com/o/oauth2/v2/auth";
                Endpoints.GoogleToken = fake.Base + "/token";
                Endpoints.GoogleRevoke = fake.Base + "/revoke";
                Endpoints.GoogleClientId = "test-client.apps.googleusercontent.com";
                Endpoints.GoogleClientSecret = "";
                Check(Providers.IsConfigured(Providers.Google), "a client ID makes Google available", null);

                var url = GoogleAuth.AuthorizeUrl("STATE123", "CHALLENGE456");
                var query = FakeRequest.ParseForm(url.Substring(url.IndexOf('?') + 1));
                Check(url.StartsWith("https://accounts.google.com/o/oauth2/v2/auth?") && query["client_id"] == Endpoints.GoogleClientId
                    && query["redirect_uri"] == "http://127.0.0.1:19150/oauth/callback" && query["response_type"] == "code"
                    && query["scope"] == "openid email https://www.googleapis.com/auth/drive.file" && query["code_challenge"] == "CHALLENGE456"
                    && query["code_challenge_method"] == "S256" && query["state"] == "STATE123" && query["access_type"] == "offline" && query["prompt"] == "consent",
                    "authorize address: loopback redirect, drive.file only, PKCE S256, offline access", url);

                fake.Handler = q =>
                {
                    var f = q.Form();
                    if (q.Path == "/token" && f["grant_type"] == "authorization_code" && f["code"] == "GOODCODE")
                        return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-1\",\"refresh_token\":\"REFRESHSECRET-1\",\"scope\":\"openid email https://www.googleapis.com/auth/drive.file\",\"id_token\":\"" + FakeIdToken("{\"email\":\"player@example.com\"}") + "\"}");
                    if (q.Path == "/token" && f["grant_type"] == "refresh_token" && f["refresh_token"] == "REFRESHSECRET-1")
                        return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-2\",\"expires_in\":3599}");
                    if (q.Path == "/revoke") return FakeResponse.Json(f.ContainsKey("token") && f["token"] == "REFRESHSECRET-1" ? 200 : 400, "{}");
                    return FakeResponse.Json(400, "{\"error\":\"invalid_grant\"}");
                };
                var token = GoogleAuth.Exchange("GOODCODE", "VERIFIER789");
                var form = fake.Snapshot().Last().Form();
                Check(token.RefreshToken == "REFRESHSECRET-1" && token.Account == "player@example.com" && token.Scope.Contains("drive.file"), "code exchange: refresh token and the e-mail from the id_token", token.Account);
                Check(form["code_verifier"] == "VERIFIER789" && form["redirect_uri"] == "http://127.0.0.1:19150/oauth/callback" && form["client_id"] == Endpoints.GoogleClientId
                    && !form.ContainsKey("client_secret"), "code exchange: verifier, the same redirect and no client_secret while it is empty", form);
                Endpoints.GoogleClientSecret = "GOCSPX-test";
                GoogleAuth.Exchange("GOODCODE", "VERIFIER789");
                Check(fake.Snapshot().Last().Form()["client_secret"] == "GOCSPX-test", "code exchange: client_secret sent once it is set", null);
                Endpoints.GoogleClientSecret = "";
                string code = null;
                try { GoogleAuth.Exchange("BADCODE", "VERIFIER789"); } catch (CloudException e) { code = e.Code; }
                Check(code == "signin", "a refused code: CloudException signin", code);
                Check(GoogleAuth.AccessToken(token) == "ACCESSSECRET-2", "refresh: a new access token", null);
                token.RefreshToken = "REFRESHSECRET-old";
                code = null;
                try { GoogleAuth.AccessToken(token); } catch (CloudException e) { code = e.Code; }
                Check(code == "signin", "refresh with a revoked token: signin (needs a new sign-in)", code);
                token.RefreshToken = "REFRESHSECRET-1";
                Check(GoogleAuth.Revoke(token.RefreshToken) && fake.Snapshot().Last().Path == "/revoke", "revoke: 200", null);
                Check(GoogleAuth.Revoke("unknown"), "revoke: 400 (already revoked) counts as done", null);
                fake.Handler = q => new FakeResponse { Status = -1 };
                Check(!GoogleAuth.Revoke(token.RefreshToken), "revoke: no answer -> false (the local token is still deleted by the panel)", null);
            }
            finally
            {
                Endpoints.GoogleAuthorize = saved[0]; Endpoints.GoogleToken = saved[1]; Endpoints.GoogleRevoke = saved[2];
                Endpoints.GoogleClientId = saved[3]; Endpoints.GoogleClientSecret = saved[4];
                Allow(false);
            }
        }
    }

    // ------------------------------------------------------------------ fake Google Drive (folders, resumable uploads, list, delete)
    sealed class FakeDrive
    {
        public sealed class Entry { public string Id, Name, Parent, Mime; public byte[] Data = new byte[0]; public Dictionary<string, object> Props; }
        sealed class Session { public string Name, Parent; public long Size; public Dictionary<string, object> Props; public string DoneId; public System.IO.MemoryStream Got = new System.IO.MemoryStream(); }
        public readonly Dictionary<string, Entry> Items = new Dictionary<string, Entry>();
        readonly Dictionary<string, Session> sessions = new Dictionary<string, Session>();
        int next;
        public string Base;
        public Func<FakeRequest, FakeResponse> Before;   // a test's interference (drop, 404, quota); null = none
        public bool CorruptMd5;
        public int Chunks;
        public int DropAtChunk;   // store that chunk, then drop the connection without an answer (the answer is lost)

        public string Add(string name, string parent, string mime, byte[] data, Dictionary<string, object> props)
        {
            var e = new Entry { Id = "id" + (++next), Name = name, Parent = parent, Mime = mime, Data = data ?? new byte[0], Props = props };
            Items[e.Id] = e;
            return e.Id;
        }

        public List<Entry> In(string parent) { return Items.Values.Where(x => x.Parent == parent).OrderBy(x => x.Name).ToList(); }
        public Entry Folder(string name, string parent) { return Items.Values.FirstOrDefault(x => x.Name == name && x.Parent == parent && x.Mime == "application/vnd.google-apps.folder"); }

        static string FileJson(Entry e, bool md5Bad)
        {
            var d = new Dictionary<string, object>();
            d["id"] = e.Id; d["name"] = e.Name; d["size"] = e.Data.Length.ToString(); d["createdTime"] = "2031-01-01T08:00:00.000Z";
            using (var md5 = System.Security.Cryptography.MD5.Create())
                d["md5Checksum"] = md5Bad ? "00000000000000000000000000000000" : BitConverter.ToString(md5.ComputeHash(e.Data)).Replace("-", "").ToLowerInvariant();
            if (e.Props != null) d["appProperties"] = e.Props;
            return Json.Write(d);
        }

        static FakeResponse Resume(Session s)
        {
            var r = FakeResponse.Json(308, "");
            if (s.Got.Length > 0) r.Headers["Range"] = "bytes=0-" + (s.Got.Length - 1);
            return r;
        }

        public FakeResponse Handle(FakeRequest q)
        {
            if (q.Path == "/token") return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-D\",\"expires_in\":3599}");
            if (q.Header("Authorization") != "Bearer ACCESSSECRET-D") return FakeResponse.Json(401, "{\"error\":\"unauthenticated\"}");
            if (Before != null) { var b = Before(q); if (b != null) return b; }
            var v = q.QueryValues();
            if (q.Method == "GET" && q.Path == "/drive/v3/files")
            {
                var query = v["q"];
                var m = System.Text.RegularExpressions.Regex.Match(query, "'([^']+)' in parents");
                var parent = m.Groups[1].Value;
                var nameMatch = System.Text.RegularExpressions.Regex.Match(query, "name='([^']+)'");
                var list = In(parent).Where(x => !nameMatch.Success || (x.Name == nameMatch.Groups[1].Value && x.Mime == "application/vnd.google-apps.folder")).ToList();
                int start = v.ContainsKey("pageToken") ? int.Parse(v["pageToken"]) : 0;
                var page = list.Skip(start).Take(5).ToList();   // small pages: the panel must follow nextPageToken
                var body = "{\"files\":[" + string.Join(",", page.Select(e => FileJson(e, false))) + "]" + (start + 5 < list.Count ? ",\"nextPageToken\":\"" + (start + 5) + "\"" : "") + "}";
                return FakeResponse.Json(200, body);
            }
            if (q.Method == "POST" && q.Path == "/drive/v3/files")
            {
                var d = Json.Parse(q.Text);
                var id = Add(Json.Str(d, "name"), (string)((object[])d["parents"])[0], Json.Str(d, "mimeType"), null, null);
                return FakeResponse.Json(200, "{\"id\":\"" + id + "\"}");
            }
            if (q.Method == "POST" && q.Path == "/upload/drive/v3/files" && v["uploadType"] == "resumable")
            {
                var d = Json.Parse(q.Text);
                var s = new Session { Name = Json.Str(d, "name"), Parent = (string)((object[])d["parents"])[0], Size = long.Parse(q.Header("X-Upload-Content-Length")), Props = Json.Obj(d, "appProperties") };
                var url = "/session/" + (++next);
                sessions[url] = s;
                var r = FakeResponse.Json(200, "{}");
                r.Headers["Location"] = Base + url + "?upload_id=SESSIONSECRET-" + next;
                return r;
            }
            if (q.Method == "PUT" && q.Path.StartsWith("/session/"))
            {
                Session s;
                if (!sessions.TryGetValue(q.Path, out s)) return FakeResponse.Json(404, "{}");
                var range = q.Header("Content-Range");
                if (range.StartsWith("bytes */"))
                {
                    if (s.Got.Length < s.Size) return Resume(s);
                }
                else
                {
                    var m = System.Text.RegularExpressions.Regex.Match(range, @"^bytes (\d+)-(\d+)/(\d+)$");
                    long from = long.Parse(m.Groups[1].Value);
                    if (from != s.Got.Length) return Resume(s);
                    s.Got.Write(q.Body, 0, q.Body.Length);
                    Chunks++;
                    if (Chunks == DropAtChunk) return new FakeResponse { Status = -1 };
                    if (s.Got.Length < s.Size) return Resume(s);
                }
                if (s.DoneId == null || !Items.ContainsKey(s.DoneId)) s.DoneId = Add(s.Name, s.Parent, "application/zip", s.Got.ToArray(), s.Props);
                return FakeResponse.Json(200, FileJson(Items[s.DoneId], CorruptMd5));
            }
            if (q.Method == "DELETE" && q.Path.StartsWith("/drive/v3/files/"))
            {
                var id = Uri.UnescapeDataString(q.Path.Substring("/drive/v3/files/".Length));
                return FakeResponse.Json(Items.Remove(id) ? 204 : 404, "");
            }
            return FakeResponse.Json(400, "{\"error\":\"fake: unknown request\"}");
        }
    }

    static void GoogleDriveTests()
    {
        Console.WriteLine("== Google Drive uploads (fake Drive)");
        var saved = new[] { Endpoints.GoogleToken, Endpoints.GoogleApi, Endpoints.GoogleClientId };
        var dir = Path.Combine(Work, "gdrive-data");
        var root = Path.Combine(Work, "gdrive-root");
        foreach (var d in new[] { dir, root }) if (Directory.Exists(d)) Directory.Delete(d, true);   // a fresh start on every run
        Directory.CreateDirectory(Path.Combine(root, "bedrock", "backups"));
        Directory.CreateDirectory(Path.Combine(root, "java", "backups"));
        using (var fake = new FakeHttp())
        {
            var drive = new FakeDrive();
            drive.Base = fake.Base;
            fake.Handler = q => { lock (drive) return drive.Handle(q); };
            try
            {
                Allow(true);
                Endpoints.GoogleToken = fake.Base + "/token";
                Endpoints.GoogleApi = fake.Base;
                Endpoints.GoogleClientId = "test-client.apps.googleusercontent.com";
                var t = new TokenRecord { RefreshToken = "REFRESHSECRET-D", Account = "player@example.com", Generation = 1 };
                TokenStore.Save(dir, "google", t);
                var target = Worker.TargetFactory("google", dir);
                Check(target is GoogleDriveTarget, "worker: the Google target once a client ID is set", target == null ? null : target.GetType().Name);

                var rnd = new Random(5);
                var data = new byte[11 * 1024 * 1024 + 123];
                rnd.NextBytes(data);
                var b1 = Path.Combine(root, "bedrock", "backups", "backup_2031-01-02_10-00-00.zip");
                File.WriteAllBytes(b1, data);
                // a user's own file and an unmarked look-alike in the folder are never touched; 11 old backups of ours
                var appFolder = drive.Add(GoogleDriveTarget.FolderName, "root", "application/vnd.google-apps.folder", null, null);
                var folder = drive.Add("Bedrock", appFolder, "application/vnd.google-apps.folder", null, null);   // Bedrock backups: "Minecraft Server Panel\Bedrock"
                drive.Add("notes.txt", folder, "text/plain", new byte[] { 1 }, null);
                drive.Add("backup_2000-01-01_00-00-00.zip", folder, "application/zip", new byte[] { 2 }, null);
                for (int i = 0; i < 11; i++)
                    drive.Add(string.Format("backup_2030-01-{0:00}_00-00-00.zip", i + 1), folder, "application/zip", new byte[] { 3 }, new Dictionary<string, object> { { "mcspBackup", "1" }, { "edition", "bedrock" } });
                fake.Clear();
                var state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                var reqs = fake.Snapshot();
                var mine = drive.In(folder).Where(x => x.Props != null).Select(x => x.Name).ToList();
                var uploaded = drive.In(folder).FirstOrDefault(x => x.Name == "backup_2031-01-02_10-00-00.zip");
                Check(state == "idle" && uploaded != null && uploaded.Data.SequenceEqual(data), "upload: the backup arrives complete in the existing folder", state);
                Check(drive.Chunks == 3 && reqs.Where(q => q.Method == "PUT").All(q => q.Body.Length <= Uploader.ChunkSize), "upload: three 5 MiB chunks", drive.Chunks);
                Check(reqs.Where(q => q.Path != "/token").All(q => q.Header("Authorization") == "Bearer ACCESSSECRET-D"), "every Drive request carries the access token", null);
                var start = reqs.First(q => q.Path == "/upload/drive/v3/files");
                var sd = Json.Parse(start.Text);
                Check(start.Header("X-Upload-Content-Length") == data.Length.ToString() && start.Header("X-Upload-Content-Type") == "application/zip"
                    && Json.Str(Json.Obj(sd, "appProperties"), "mcspBackup") == "1" && (string)((object[])sd["parents"])[0] == folder, "upload start: size, type, our marker, the panel's Bedrock folder", start.Text);
                Check(drive.In(appFolder).All(x => x.Mime == "application/vnd.google-apps.folder"), "no backup lands directly in the panel's folder (only the Bedrock and Java subfolders)", drive.In(appFolder).Select(x => x.Name).ToList());
                Check(mine.Count == 10 && mine.Contains("backup_2031-01-02_10-00-00.zip") && !mine.Contains("backup_2030-01-01_00-00-00.zip"), "rotation: 10 newest of ours kept", mine);
                Check(drive.In(folder).Any(x => x.Name == "notes.txt") && drive.In(folder).Any(x => x.Name == "backup_2000-01-01_00-00-00.zip"), "rotation: files without our marker are never deleted", null);
                Check(reqs.Count(q => q.Method == "POST" && q.Path == "/drive/v3/files") == 0, "an existing folder is reused (not created again)", null);
                var st = StatusFile.Target(StatusFile.Read(dir), "google");
                Check(Json.Str(Json.Obj(st, "lastUploaded"), "bedrock") == "backup_2031-01-02_10-00-00.zip" && !File.ReadAllText(StatusFile.PathOf(dir)).Contains("SESSIONSECRET"), "status: last uploaded recorded, no session address", null);
                var remote = Json.Obj(st, "remote");
                var rb = remote == null ? null : remote["bedrock"] as object[];
                var r0 = rb == null || rb.Length == 0 ? null : rb[0] as Dictionary<string, object>;
                Check(rb != null && rb.Length == 10 && Json.Str(r0, "name") == "backup_2031-01-02_10-00-00.zip" && Convert.ToInt64(r0["size"]) == data.Length && Json.Str(r0, "createdUtc") == "2031-01-01T08:00:00.000Z"
                    && !remote.ContainsKey("java") && Json.Str(remote, "checkedUtc") != null && drive.Folder("Java", appFolder) == null,
                    "status remote: our 10 backups there, newest first, with size and upload time; no Java list (and no Java folder) without a Java backup", remote);

                // Java edition: the "Java" subfolder is created next to "Bedrock"; a dropped connection mid-upload is resumed from Google's Range
                var j1 = Path.Combine(root, "java", "backups", "backup_2031-01-03_10-00-00.zip");
                File.WriteAllBytes(j1, data.Take(7 * 1024 * 1024).ToArray());
                drive.DropAtChunk = drive.Chunks + 2;
                fake.Clear();
                state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                var java = drive.Folder("Java", appFolder);
                Check(state == "idle" && java != null && drive.In(java.Id).Count == 1 && drive.In(java.Id)[0].Data.Length == 7 * 1024 * 1024, "java: uploaded into the Java subfolder after a dropped connection", state);
                Check(fake.Snapshot().Any(q => q.Method == "PUT" && q.Header("Content-Range").StartsWith("bytes */")), "resume: the upload status is asked with bytes */total", null);

                // the session expired (404) at the second chunk: started again from the first byte
                drive.DropAtChunk = 0;
                var b2 = Path.Combine(root, "bedrock", "backups", "backup_2031-01-04_10-00-00.zip");
                File.WriteAllBytes(b2, data);
                int puts = 0;
                drive.Before = q => q.Method == "PUT" && q.Body.Length > 0 && ++puts == 2 ? FakeResponse.Json(404, "{}") : null;
                state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                Check(state == "idle" && drive.In(folder).Any(x => x.Name == "backup_2031-01-04_10-00-00.zip" && x.Data.Length == data.Length), "an expired session: started again and completed", state);

                // MD5 mismatch: the remote file is deleted and the run reports verify
                drive.Before = null;
                drive.CorruptMd5 = true;
                var b3 = Path.Combine(root, "bedrock", "backups", "backup_2031-01-05_10-00-00.zip");
                File.WriteAllBytes(b3, data.Take(1000).ToArray());
                state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                st = StatusFile.Target(StatusFile.Read(dir), "google");
                Check(state == "waiting" && Json.Str(Json.Obj(st, "lastError"), "code") == "verify" && !drive.In(folder).Any(x => x.Name == "backup_2031-01-05_10-00-00.zip"), "a wrong checksum: verify error, the remote copy deleted", state);
                drive.CorruptMd5 = false;

                // Drive full: quota, not retried until a newer backup exists
                drive.Before = q => q.Path == "/upload/drive/v3/files" ? FakeResponse.Json(403, "{\"error\":{\"errors\":[{\"reason\":\"storageQuotaExceeded\"}]}}") : null;
                state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                st = StatusFile.Target(StatusFile.Read(dir), "google");
                Check(state == "error" && Json.Str(Json.Obj(st, "lastError"), "code") == "quota" && !Uploader.IsDue(st, Uploader.NewestBackups(root), DateTime.UtcNow), "a full Drive: quota error, not retried for the same backup", state);

                // the Drive API turned off in the Google project: its own code, retried later (the sign-in stays)
                drive.Before = q => q.Path.StartsWith("/drive/v3/files") ? FakeResponse.Json(403, "{\"error\":{\"code\":403,\"errors\":[{\"domain\":\"usageLimits\",\"reason\":\"accessNotConfigured\"}],\"status\":\"PERMISSION_DENIED\",\"details\":[{\"reason\":\"SERVICE_DISABLED\"}]}}") : null;
                target = Worker.TargetFactory("google", dir);   // folders looked up again
                CloudLog.Dir = dir;
                File.WriteAllBytes(Path.Combine(root, "bedrock", "backups", "backup_2031-01-05_11-00-00.zip"), new byte[] { 8 });
                state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                st = StatusFile.Target(StatusFile.Read(dir), "google");
                Check(state == "waiting" && Json.Str(Json.Obj(st, "lastError"), "code") == "api" && Json.Str(st, "nextRetryUtc") != null && TokenStore.Exists(dir, "google"), "Drive API turned off: error api, retried later, still signed in", st);
                Check(File.ReadAllText(Path.Combine(dir, "worker.log")).Contains("accessNotConfigured"), "the log names Google's reason", null);
                CloudLog.Dir = null;
                drive.Before = null;

                // the token was revoked at Google: needsSignIn
                drive.Before = null;
                fake.Handler = q => q.Path == "/token" ? FakeResponse.Json(400, "{\"error\":\"invalid_grant\"}") : drive.Handle(q);
                File.WriteAllBytes(Path.Combine(root, "bedrock", "backups", "backup_2031-01-06_10-00-00.zip"), new byte[] { 9 });
                state = Uploader.Run(target, "google", dir, Uploader.NewestBackups(root));
                Check(state == "needsSignIn", "a revoked sign-in: needsSignIn (no retry loop)", state);
            }
            finally
            {
                Endpoints.GoogleToken = saved[0]; Endpoints.GoogleApi = saved[1]; Endpoints.GoogleClientId = saved[2];
                Allow(false);
            }
        }
    }

    static void MicrosoftAuthTests()
    {
        Console.WriteLine("== Microsoft sign-in (fake token server)");
        var saved = new[] { Endpoints.MicrosoftToken, Endpoints.MicrosoftClientId };
        var dir = Path.Combine(Work, "ms-auth");
        if (Directory.Exists(dir)) Directory.Delete(dir, true);
        using (var fake = new FakeHttp())
        {
            try
            {
                Allow(true);
                Endpoints.MicrosoftToken = fake.Base + "/common/oauth2/v2.0/token";
                Endpoints.MicrosoftClientId = "00000000-1111-2222-3333-444444444444";
                Check(Providers.IsConfigured(Providers.OneDrive), "a client ID makes OneDrive available", null);
                var url = MicrosoftAuth.AuthorizeUrl("STATE1", "CHALLENGE2");
                var query = FakeRequest.ParseForm(url.Substring(url.IndexOf('?') + 1));
                Check(url.StartsWith("https://login.microsoftonline.com/common/oauth2/v2.0/authorize?") && query["client_id"] == Endpoints.MicrosoftClientId
                    && query["redirect_uri"] == "http://localhost:19150/oauth/callback" && query["scope"] == "openid profile offline_access Files.ReadWrite.AppFolder"
                    && query["code_challenge_method"] == "S256" && query["code_challenge"] == "CHALLENGE2" && query["state"] == "STATE1" && query["response_mode"] == "query"
                    && query["prompt"] == "select_account", "authorize address: common authority, localhost redirect, app folder only, PKCE", url);

                int n = 0;
                fake.Handler = q =>
                {
                    var f = q.Form();
                    if (f["grant_type"] == "authorization_code" && f["code"] == "MSCODE")
                        return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-M\",\"refresh_token\":\"REFRESHSECRET-M0\",\"scope\":\"Files.ReadWrite.AppFolder\",\"id_token\":\"" + FakeIdToken("{\"preferred_username\":\"player@outlook.com\"}") + "\"}");
                    if (f["grant_type"] == "refresh_token" && f["refresh_token"].StartsWith("REFRESHSECRET-M"))
                        return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-M\",\"refresh_token\":\"REFRESHSECRET-M" + (++n) + "\"}");
                    return FakeResponse.Json(400, "{\"error\":\"invalid_grant\",\"error_description\":\"AADSTS70000\"}");
                };
                var t = MicrosoftAuth.Exchange("MSCODE", "VERIFIERX");
                var form = fake.Snapshot().Last().Form();
                Check(t.RefreshToken == "REFRESHSECRET-M0" && t.Account == "player@outlook.com", "code exchange: refresh token and the account name", t.Account);
                Check(form["code_verifier"] == "VERIFIERX" && form["redirect_uri"] == "http://localhost:19150/oauth/callback" && form["scope"].Contains("offline_access")
                    && !form.ContainsKey("client_secret"), "code exchange: verifier, the same redirect, no secret", form);
                t.Generation = 7;
                TokenStore.Save(dir, Providers.OneDrive, t);
                var loaded = TokenStore.Load(dir, Providers.OneDrive);
                Check(MicrosoftAuth.AccessToken(loaded, dir) == "ACCESSSECRET-M" && TokenStore.Load(dir, Providers.OneDrive).RefreshToken == "REFRESHSECRET-M1", "refresh: the rotated refresh token is stored", null);
                var stale = TokenStore.Load(dir, Providers.OneDrive);
                var fresh = new TokenRecord { RefreshToken = "REFRESHSECRET-new", Account = "other@outlook.com", Generation = 8 };
                TokenStore.Save(dir, Providers.OneDrive, fresh);   // a new sign-in meanwhile
                string code = null;
                try { MicrosoftAuth.AccessToken(stale, dir); } catch (CloudException e) { code = e.Code; }
                Check(code == "signin" && TokenStore.Load(dir, Providers.OneDrive).RefreshToken == "REFRESHSECRET-new", "a rotated token of an older sign-in is not written over the new one", code);
                TokenStore.Delete(dir, Providers.OneDrive);
                code = null;
                try { MicrosoftAuth.AccessToken(stale, dir); } catch (CloudException e) { code = e.Code; }
                Check(code == "signin" && !File.Exists(TokenStore.TokenFile(dir, Providers.OneDrive)), "signed out during an upload: the token is not written back", code);
                stale.RefreshToken = "expired";
                code = null;
                try { MicrosoftAuth.AccessToken(stale, dir); } catch (CloudException e) { code = e.Code; }
                Check(code == "signin", "an expired refresh token: signin", code);
            }
            finally
            {
                Endpoints.MicrosoftToken = saved[0]; Endpoints.MicrosoftClientId = saved[1];
                Allow(false);
            }
        }
    }

    // ------------------------------------------------------------------ fake OneDrive (Graph app folder, upload sessions)
    sealed class FakeGraph
    {
        public sealed class Entry { public string Id, Name, Folder; public bool IsFolder; public byte[] Data = new byte[0]; }
        sealed class Session { public string Name, Folder; public long Size; public string DoneId; public MemoryStream Got = new MemoryStream(); }
        public readonly Dictionary<string, Entry> Items = new Dictionary<string, Entry>();
        readonly Dictionary<string, Session> sessions = new Dictionary<string, Session>();
        int next;
        public string Base;
        public bool AppRootCreated;
        public int Chunks, DropAtChunk;
        public Func<FakeRequest, FakeResponse> Before;
        public List<string> AuthOnUpload = new List<string>();

        public string Add(string name, string folder, byte[] data, bool isFolder)
        {
            var e = new Entry { Id = "item" + (++next), Name = name, Folder = folder, IsFolder = isFolder, Data = data ?? new byte[0] };
            Items[e.Id] = e;
            return e.Id;
        }
        public List<Entry> In(string folder) { return Items.Values.Where(x => x.Folder == folder && !x.IsFolder).OrderBy(x => x.Name).ToList(); }

        static string ItemJson(Entry e)
        {
            return "{\"id\":\"" + e.Id + "\",\"name\":\"" + e.Name + "\",\"size\":" + e.Data.Length + ",\"createdDateTime\":\"2031-02-01T09:00:00Z\"" + (e.IsFolder ? ",\"folder\":{}" : ",\"file\":{}") + "}";
        }
        static FakeResponse Ranges(Session s, int status)
        {
            return FakeResponse.Json(status, "{\"expirationDateTime\":\"2099-01-01T00:00:00Z\",\"nextExpectedRanges\":[\"" + s.Got.Length + "-\"]}");
        }

        public FakeResponse Handle(FakeRequest q)
        {
            if (q.Path == "/token") return FakeResponse.Json(200, "{\"access_token\":\"ACCESSSECRET-G\",\"refresh_token\":\"REFRESHSECRET-G" + (++next) + "\"}");
            if (q.Path.StartsWith("/upload/"))
            {
                AuthOnUpload.Add(q.Header("Authorization") ?? "");
                if (Before != null) { var b = Before(q); if (b != null) return b; }
                Session s;
                if (!sessions.TryGetValue(q.Path, out s)) return FakeResponse.Json(404, "{\"error\":{\"code\":\"itemNotFound\"}}");
                if (q.Method == "GET") return s.DoneId != null ? FakeResponse.Json(200, ItemJson(Items[s.DoneId])) : Ranges(s, 200);
                var m = System.Text.RegularExpressions.Regex.Match(q.Header("Content-Range"), @"^bytes (\d+)-(\d+)/(\d+)$");
                long from = long.Parse(m.Groups[1].Value);
                s.Size = long.Parse(m.Groups[3].Value);
                if (from != s.Got.Length) return FakeResponse.Json(416, "{\"error\":{\"code\":\"invalidRange\"}}");
                s.Got.Write(q.Body, 0, q.Body.Length);
                Chunks++;
                if (Chunks == DropAtChunk) return new FakeResponse { Status = -1 };
                if (s.Got.Length < s.Size) return Ranges(s, 202);
                var old = Items.Values.FirstOrDefault(x => x.Folder == s.Folder && x.Name == s.Name);
                if (old != null) Items.Remove(old.Id);   // conflictBehavior replace
                s.DoneId = Add(s.Name, s.Folder, s.Got.ToArray(), false);
                return FakeResponse.Json(201, ItemJson(Items[s.DoneId]));
            }
            if (q.Header("Authorization") != "Bearer ACCESSSECRET-G") return FakeResponse.Json(401, "{\"error\":{\"code\":\"InvalidAuthenticationToken\"}}");
            if (Before != null) { var b = Before(q); if (b != null) return b; }
            var path = Uri.UnescapeDataString(q.Path);
            const string approot = "/me/drive/special/approot";
            if (q.Method == "GET" && path == approot) { AppRootCreated = true; return FakeResponse.Json(200, "{\"id\":\"approot\"}"); }
            if (q.Method == "POST" && path == approot + "/children")
            {
                var d = Json.Parse(q.Text);
                if (Items.Values.Any(x => x.IsFolder && x.Name == Json.Str(d, "name") && x.Folder == "")) return FakeResponse.Json(409, "{\"error\":{\"code\":\"nameAlreadyExists\"}}");
                Add(Json.Str(d, "name"), "", null, true);
                return FakeResponse.Json(201, "{}");
            }
            if (q.Method == "POST" && path.StartsWith(approot + ":/") && path.EndsWith(":/createUploadSession"))
            {
                var rel = path.Substring((approot + ":/").Length);
                rel = rel.Substring(0, rel.Length - ":/createUploadSession".Length);
                var slash = rel.IndexOf('/');
                var folder = slash > 0 ? rel.Substring(0, slash) : "";
                if (folder != "" && !Items.Values.Any(x => x.IsFolder && x.Name == folder && x.Folder == "")) return FakeResponse.Json(404, "{}");
                var s = new Session { Name = folder == "" ? rel : rel.Substring(slash + 1), Folder = folder, Size = -1 };
                var url = "/upload/" + (++next);
                sessions[url] = s;
                return FakeResponse.Json(200, "{\"uploadUrl\":\"" + Base + url + "?tempauth=SESSIONSECRET" + next + "\",\"expirationDateTime\":\"2099-01-01T00:00:00Z\"}");
            }
            if (q.Method == "GET" && (path == approot + "/children" || (path.StartsWith(approot + ":/") && path.EndsWith(":/children"))))
            {
                var folder = path == approot + "/children" ? "" : path.Substring((approot + ":/").Length, path.Length - (approot + ":/").Length - ":/children".Length);
                if (folder != "" && !Items.Values.Any(x => x.IsFolder && x.Name == folder && x.Folder == "")) return FakeResponse.Json(404, "{}");
                var all = In(folder).Concat(Items.Values.Where(x => x.IsFolder && x.Folder == folder)).ToList();
                var v = q.QueryValues();
                int skip = v.ContainsKey("skip") ? int.Parse(v["skip"]) : 0;
                var page = all.Skip(skip).Take(4).ToList();
                var more = skip + 4 < all.Count ? ",\"@odata.nextLink\":\"" + Base + q.Path + "?$select=id,name,size,file&skip=" + (skip + 4) + "\"" : "";
                return FakeResponse.Json(200, "{\"value\":[" + string.Join(",", page.Select(ItemJson)) + "]" + more + "}");
            }
            if (q.Method == "DELETE" && path.StartsWith("/me/drive/items/"))
                return FakeResponse.Json(Items.Remove(path.Substring("/me/drive/items/".Length)) ? 204 : 404, "");
            return FakeResponse.Json(400, "{\"error\":{\"code\":\"fake: unknown request\"}}");
        }
    }

    static void OneDriveTests()
    {
        Console.WriteLine("== OneDrive uploads (fake Graph)");
        var saved = new[] { Endpoints.MicrosoftToken, Endpoints.Graph, Endpoints.MicrosoftClientId };
        var dir = Path.Combine(Work, "onedrive-data");
        var root = Path.Combine(Work, "onedrive-root");
        foreach (var d in new[] { dir, root }) if (Directory.Exists(d)) Directory.Delete(d, true);
        Directory.CreateDirectory(Path.Combine(root, "bedrock", "backups"));
        Directory.CreateDirectory(Path.Combine(root, "java", "backups"));
        using (var fake = new FakeHttp())
        {
            var graph = new FakeGraph();
            graph.Base = fake.Base;
            fake.Handler = q => { lock (graph) return graph.Handle(q); };
            try
            {
                Allow(true);
                Endpoints.MicrosoftToken = fake.Base + "/token";
                Endpoints.Graph = fake.Base;
                Endpoints.MicrosoftClientId = "00000000-1111-2222-3333-444444444444";
                TokenStore.Save(dir, Providers.OneDrive, new TokenRecord { RefreshToken = "REFRESHSECRET-G0", Account = "player@outlook.com", Generation = 3 });
                var target = Worker.TargetFactory(Providers.OneDrive, dir);
                Check(target is OneDriveTarget, "worker: the OneDrive target once a client ID is set", target == null ? null : target.GetType().Name);

                var data = new byte[11 * 1024 * 1024 + 7];
                new Random(9).NextBytes(data);
                File.WriteAllBytes(Path.Combine(root, "bedrock", "backups", "backup_2031-02-01_10-00-00.zip"), data);
                graph.Add("Bedrock", "", null, true);   // Bedrock backups: "Apps\Minecraft Server Panel\Bedrock" (exists: 409 is fine)
                graph.Add("notes.txt", "Bedrock", new byte[] { 1 }, false);
                for (int i = 0; i < 11; i++) graph.Add(string.Format("backup_2030-02-{0:00}_00-00-00.zip", i + 1), "Bedrock", new byte[] { 2 }, false);
                fake.Clear();
                var state = Uploader.Run(target, Providers.OneDrive, dir, Uploader.NewestBackups(root));
                var names = graph.In("Bedrock").Select(x => x.Name).ToList();
                var up = graph.In("Bedrock").FirstOrDefault(x => x.Name == "backup_2031-02-01_10-00-00.zip");
                Check(state == "idle" && up != null && up.Data.SequenceEqual(data) && graph.AppRootCreated, "upload: the backup arrives complete in the app folder's Bedrock folder", state);
                Check(graph.In("").Count == 0, "no backup lands directly in the app folder (only the Bedrock and Java subfolders)", graph.In("").Select(x => x.Name).ToList());
                Check(graph.Chunks == 3 && graph.AuthOnUpload.All(a => a == ""), "upload: three 5 MiB fragments, never with the Authorization header", graph.AuthOnUpload.Count);
                Check(names.Count(n => Uploader.BackupName.IsMatch(n)) == 10 && names.Contains("notes.txt") && !names.Contains("backup_2030-02-01_00-00-00.zip"), "rotation: 10 newest backups kept (all pages read), other files untouched", names);
                Check(TokenStore.Load(dir, Providers.OneDrive).RefreshToken.StartsWith("REFRESHSECRET-G") && TokenStore.Load(dir, Providers.OneDrive).RefreshToken != "REFRESHSECRET-G0", "the rotated refresh token was stored", null);
                Check(!File.ReadAllText(StatusFile.PathOf(dir)).Contains("SESSIONSECRET") && !File.ReadAllText(StatusFile.PathOf(dir)).Contains("tempauth"), "status: no upload address", null);
                var oremote = Json.Obj(StatusFile.Target(StatusFile.Read(dir), Providers.OneDrive), "remote");
                var ob = oremote == null ? null : oremote["bedrock"] as object[];
                Check(ob != null && ob.Length == 10 && Json.Str(ob[0] as Dictionary<string, object>, "name") == "backup_2031-02-01_10-00-00.zip" && Json.Str(ob[0] as Dictionary<string, object>, "createdUtc") == "2031-02-01T09:00:00Z"
                    && !((object[])oremote["bedrock"]).Any(x => Json.Str(x as Dictionary<string, object>, "name") == "notes.txt"), "status remote (OneDrive): our 10 backups, newest first, with upload time; other files not listed", oremote);

                // Java: the "Java" folder is created (409 when it exists is fine); a lost answer is resumed from nextExpectedRanges
                File.WriteAllBytes(Path.Combine(root, "java", "backups", "backup_2031-02-02_10-00-00.zip"), data.Take(8 * 1024 * 1024).ToArray());
                graph.DropAtChunk = graph.Chunks + 1;
                state = Uploader.Run(target, Providers.OneDrive, dir, Uploader.NewestBackups(root));
                Check(state == "idle" && graph.In("Java").Count == 1 && graph.In("Java")[0].Data.Length == 8 * 1024 * 1024, "java: uploaded into the Java folder after a lost answer", state);
                graph.DropAtChunk = 0;

                // a fragment that was already received (416): ask, then continue
                int puts = 0;
                graph.Before = q => q.Method == "PUT" && ++puts == 2 ? FakeResponse.Json(416, "{\"error\":{\"code\":\"invalidRange\"}}") : null;
                File.WriteAllBytes(Path.Combine(root, "bedrock", "backups", "backup_2031-02-03_10-00-00.zip"), data);
                state = Uploader.Run(target, Providers.OneDrive, dir, Uploader.NewestBackups(root));
                Check(state == "idle" && graph.In("Bedrock").Any(x => x.Name == "backup_2031-02-03_10-00-00.zip" && x.Data.Length == data.Length), "416: the status is asked and the upload continues", state);

                // the session is gone (404): a new session from the start
                puts = 0;
                graph.Before = q => q.Method == "PUT" && ++puts == 2 ? FakeResponse.Json(404, "{}") : null;
                File.WriteAllBytes(Path.Combine(root, "bedrock", "backups", "backup_2031-02-04_10-00-00.zip"), data);
                state = Uploader.Run(target, Providers.OneDrive, dir, Uploader.NewestBackups(root));
                Check(state == "idle" && graph.In("Bedrock").Any(x => x.Name == "backup_2031-02-04_10-00-00.zip" && x.Data.Length == data.Length), "404 on the upload address: started again and completed", state);

                // OneDrive full (507): quota
                graph.Before = q => q.Path.EndsWith(":/createUploadSession") ? FakeResponse.Json(507, "{\"error\":{\"code\":\"quotaLimitReached\"}}") : null;
                File.WriteAllBytes(Path.Combine(root, "bedrock", "backups", "backup_2031-02-05_10-00-00.zip"), new byte[] { 5 });
                state = Uploader.Run(target, Providers.OneDrive, dir, Uploader.NewestBackups(root));
                Check(state == "error" && Json.Str(Json.Obj(StatusFile.Target(StatusFile.Read(dir), Providers.OneDrive), "lastError"), "code") == "quota", "a full OneDrive: quota", state);
                graph.Before = null;

                // uninstall: --cloud-signout-all deletes every sign-in (Google revoked; Microsoft has no revocation)
                TokenStore.Save(dir, Providers.Google, new TokenRecord { RefreshToken = "REFRESHSECRET-X", Generation = 1 });
                var savedGoogle = new[] { Endpoints.GoogleRevoke, Endpoints.GoogleClientId };
                Endpoints.GoogleRevoke = fake.Base + "/revoke";
                Endpoints.GoogleClientId = "test-client.apps.googleusercontent.com";
                fake.Clear();
                fake.Handler = q => q.Path == "/revoke" ? FakeResponse.Json(200, "{}") : FakeResponse.Json(400, "{}");
                var output = new StringWriter();
                int code = Worker.SignOutAll(new[] { "--cloud-signout-all", "--data", dir }, output);
                var revoke = fake.Snapshot().FirstOrDefault(q => q.Path == "/revoke");
                Endpoints.GoogleRevoke = savedGoogle[0]; Endpoints.GoogleClientId = savedGoogle[1];
                Check(code == 0 && revoke != null && revoke.Form()["token"] == "REFRESHSECRET-X" && !TokenStore.Exists(dir, Providers.Google) && !TokenStore.Exists(dir, Providers.OneDrive)
                    && Json.Str(StatusFile.Target(StatusFile.Read(dir), Providers.OneDrive), "state") == "signedOut", "sign-out-all: Google revoked, both sign-ins deleted", output.ToString());
                Check(Worker.SignOutAll(new[] { "--cloud-signout-all", "--data", Path.Combine(Work, "no-such-folder") }, new StringWriter()) == 0, "sign-out-all without data: exit 0", null);
            }
            finally
            {
                Endpoints.MicrosoftToken = saved[0]; Endpoints.Graph = saved[1]; Endpoints.MicrosoftClientId = saved[2];
                Http.TimeoutMs = 60000;
                Allow(false);
            }
        }
    }
}

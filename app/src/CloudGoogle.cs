// Google Drive for the cloud backup: sign-in (authorization code + PKCE, loopback redirect to the panel): authorization address, code
// exchange, access token refresh and revocation; and the uploads (GoogleDriveTarget). Scopes: openid, email and drive.file (only
// files this app creates).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace MinecraftServerPanel.Cloud
{
    public static class GoogleAuth
    {
        public const string Scope = "openid email https://www.googleapis.com/auth/drive.file";
        // Google desktop clients: a loopback address with the panel's port (registered nowhere; any loopback port is accepted).
        public const string RedirectUri = "http://127.0.0.1:19150/oauth/callback";

        public static string AuthorizeUrl(string state, string challenge)
        {
            return Endpoints.GoogleAuthorize + "?" + Http.Form(
                "client_id", Endpoints.GoogleClientId,
                "redirect_uri", RedirectUri,
                "response_type", "code",
                "scope", Scope,
                "code_challenge", challenge,
                "code_challenge_method", "S256",
                "state", state,
                "access_type", "offline",
                "prompt", "consent");
        }

        static string Secret() { return string.IsNullOrEmpty(Endpoints.GoogleClientSecret) ? null : Endpoints.GoogleClientSecret; }

        // Code -> refresh token and the account's e-mail (from the id_token, display only).
        public static TokenRecord Exchange(string code, string verifier)
        {
            var r = Http.PostForm(Endpoints.GoogleToken, Http.Form(
                "grant_type", "authorization_code",
                "code", code,
                "code_verifier", verifier,
                "redirect_uri", RedirectUri,
                "client_id", Endpoints.GoogleClientId,
                "client_secret", Secret()));
            var d = r.JsonBody();
            var refresh = Json.Str(d, "refresh_token");
            if (r.Status != 200 || string.IsNullOrEmpty(refresh)) throw Http.Error("google token", r);
            var t = new TokenRecord();
            t.RefreshToken = refresh;
            t.Scope = Json.Str(d, "scope");
            var id = Pkce.IdTokenPayload(Json.Str(d, "id_token"));
            t.Account = Json.Str(id, "email");
            t.CreatedUtc = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ");
            return t;
        }

        public static string AccessToken(TokenRecord t)
        {
            var r = Http.PostForm(Endpoints.GoogleToken, Http.Form(
                "grant_type", "refresh_token",
                "refresh_token", t.RefreshToken,
                "client_id", Endpoints.GoogleClientId,
                "client_secret", Secret()));
            var access = Json.Str(r.JsonBody(), "access_token");
            if (r.Status != 200 || string.IsNullOrEmpty(access)) throw Http.Error("google refresh", r);
            return access;
        }

        // Revokes the refresh token (and the access tokens made from it). Best effort: false if Google could not be reached.
        public static bool Revoke(string refreshToken)
        {
            try
            {
                var r = Http.PostForm(Endpoints.GoogleRevoke, Http.Form("token", refreshToken));
                CloudLog.Write("google: revoke -> HTTP " + r.Status);
                return r.Status == 200 || r.Status == 400;   // 400 invalid_token: already revoked or expired
            }
            catch (CloudException) { return false; }
        }
    }

    // Google Drive uploads (Drive API v3, drive.file): a "Minecraft Server Panel" folder in My Drive with a "Bedrock" and a "Java"
    // subfolder (Uploader.EditionFolder), resumable uploads in 5 MiB chunks, size + MD5 check, and rotation of our own files only (name pattern and the
    // mcspBackup app property). With drive.file the app sees nothing but the files it created.
    public sealed class GoogleDriveTarget : ICloudTarget
    {
        public const string FolderName = "Minecraft Server Panel";
        const string FolderType = "application/vnd.google-apps.folder";
        readonly string dataDir;
        string access;
        string rootId;
        readonly Dictionary<string, string> editionIds = new Dictionary<string, string>();
        RemoteItem completed;

        public GoogleDriveTarget(string dataDir) { this.dataDir = dataDir; }

        static string Files { get { return Endpoints.GoogleApi + "/drive/v3/files"; } }

        HttpRequestData Request(string method, string url)
        {
            var q = new HttpRequestData();
            q.Method = method;
            q.Url = url;
            q.Header("Authorization", "Bearer " + access);
            return q;
        }

        static void JsonBody(HttpRequestData q, object body)
        {
            q.ContentType = "application/json; charset=UTF-8";
            q.Body = Encoding.UTF8.GetBytes(Json.Write(body));
        }

        public void Prepare()
        {
            var token = TokenStore.Load(dataDir, Providers.Google);
            if (token == null || string.IsNullOrEmpty(token.RefreshToken)) throw new CloudException("signin", "not signed in");
            access = GoogleAuth.AccessToken(token);
            rootId = FindOrCreateFolder(FolderName, "root");
            editionIds.Clear();
        }

        static string Quote(string s) { return "'" + s.Replace("\\", "\\\\").Replace("'", "\\'") + "'"; }

        string FindOrCreateFolder(string name, string parent)
        {
            var query = "name=" + Quote(name) + " and mimeType=" + Quote(FolderType) + " and " + Quote(parent) + " in parents and trashed=false";
            var r = Http.Send(Request("GET", Files + "?q=" + Uri.EscapeDataString(query) + "&fields=" + Uri.EscapeDataString("files(id)") + "&pageSize=10"));
            if (r.Status != 200) throw Http.Error("google folder", r);
            var files = (r.JsonBody() ?? new Dictionary<string, object>()).ContainsKey("files") ? r.JsonBody()["files"] as object[] : null;
            if (files != null)
                foreach (var o in files)
                {
                    var id = Json.Str(o as Dictionary<string, object>, "id");
                    if (!string.IsNullOrEmpty(id)) return id;
                }
            var q = Request("POST", Files + "?fields=id");
            var body = new Dictionary<string, object>();
            body["name"] = name;
            body["mimeType"] = FolderType;
            body["parents"] = new[] { parent };
            JsonBody(q, body);
            r = Http.Send(q);
            var created = Json.Str(r.JsonBody(), "id");
            if (r.Status != 200 || string.IsNullOrEmpty(created)) throw Http.Error("google folder create", r);
            CloudLog.Write("google: folder created");
            return created;
        }

        string Folder(string edition)
        {
            string id;
            if (!editionIds.TryGetValue(edition, out id)) { id = FindOrCreateFolder(Uploader.EditionFolder(edition), rootId); editionIds[edition] = id; }
            return id;
        }

        public UploadSession Start(string edition, string name, long size)
        {
            var q = Request("POST", Endpoints.GoogleApi + "/upload/drive/v3/files?uploadType=resumable&fields=" + Uri.EscapeDataString("id,name,size,md5Checksum"));
            q.Header("X-Upload-Content-Type", "application/zip");
            q.Header("X-Upload-Content-Length", size.ToString(CultureInfo.InvariantCulture));
            var body = new Dictionary<string, object>();
            body["name"] = name;
            body["parents"] = new[] { Folder(edition) };
            var props = new Dictionary<string, object>();
            props["mcspBackup"] = "1";
            props["edition"] = edition;
            body["appProperties"] = props;
            JsonBody(q, body);
            var r = Http.Send(q);
            var location = r.Headers == null ? null : r.Headers["Location"];
            if (r.Status != 200 || string.IsNullOrEmpty(location)) throw Http.Error("google upload start", r);
            Http.CheckUrl(location);
            var s = new UploadSession();
            s.Edition = edition;
            s.File = name;
            s.Size = size;
            s.Url = location;
            completed = null;
            return s;
        }

        static RemoteItem ItemOf(Dictionary<string, object> d)
        {
            if (d == null || string.IsNullOrEmpty(Json.Str(d, "id"))) return null;
            var x = new RemoteItem();
            x.Id = Json.Str(d, "id");
            x.Name = Json.Str(d, "name");
            long size;
            if (long.TryParse(Json.Str(d, "size"), NumberStyles.None, CultureInfo.InvariantCulture, out size)) x.Size = size;
            x.Md5 = Json.Str(d, "md5Checksum");
            x.CreatedUtc = Json.Str(d, "createdTime");
            return x;
        }

        // 308 Resume Incomplete: "Range: bytes=0-N" -> N + 1; no Range header -> nothing stored yet.
        static long NextOf(HttpResponseData r)
        {
            var range = r.Headers == null ? null : r.Headers["Range"];
            if (string.IsNullOrEmpty(range)) return 0;
            int dash = range.LastIndexOf('-');
            long last;
            if (dash < 0 || !long.TryParse(range.Substring(dash + 1).Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out last))
                throw new CloudException("server", "google: unreadable Range");
            return last + 1;
        }

        public long QueryOffset(UploadSession s)
        {
            var q = Request("PUT", s.Url);
            q.Header("Content-Range", "bytes */" + s.Size.ToString(CultureInfo.InvariantCulture));
            var r = Http.Send(q);
            if (r.Status == 308) return NextOf(r);
            if (r.Status == 200 || r.Status == 201)
            {
                completed = ItemOf(r.JsonBody());
                return s.Size;
            }
            if (r.Status == 404 || r.Status == 410) return -1;
            throw Http.Error("google upload status", r);
        }

        public RemoteItem Completed(UploadSession s)
        {
            if (completed == null && QueryOffset(s) != s.Size) throw new CloudException("server", "google: upload not complete");
            if (completed == null) throw new CloudException("server", "google: no file in the answer");
            return completed;
        }

        public ChunkResult PutChunk(UploadSession s, byte[] buffer, int count, long offset)
        {
            var q = Request("PUT", s.Url);
            q.Header("Content-Range", "bytes " + offset.ToString(CultureInfo.InvariantCulture) + "-" + (offset + count - 1).ToString(CultureInfo.InvariantCulture) + "/" + s.Size.ToString(CultureInfo.InvariantCulture));
            q.ContentType = "application/zip";
            q.Body = buffer;
            q.BodyOffset = 0;
            q.BodyCount = count;
            var r = Http.Send(q);
            var c = new ChunkResult();
            if (r.Status == 308) { c.Next = NextOf(r); return c; }
            if (r.Status == 200 || r.Status == 201)
            {
                c.Done = true;
                c.Item = ItemOf(r.JsonBody());
                if (c.Item == null) throw new CloudException("server", "google: no file in the answer");
                return c;
            }
            if (r.Status == 404 || r.Status == 410) { c.Next = -1; return c; }
            throw Http.Error("google upload", r);
        }

        public bool Verify(RemoteItem item, string localPath, long size)
        {
            return item != null && item.Size == size && !string.IsNullOrEmpty(item.Md5)
                && string.Equals(item.Md5, Uploader.Md5Hex(localPath), StringComparison.OrdinalIgnoreCase);
        }

        public List<RemoteItem> List(string edition)
        {
            var list = new List<RemoteItem>();
            string page = null;
            for (int n = 0; n < 50; n++)
            {
                var url = Files + "?q=" + Uri.EscapeDataString(Quote(Folder(edition)) + " in parents and trashed=false")
                    + "&fields=" + Uri.EscapeDataString("nextPageToken,files(id,name,size,md5Checksum,createdTime,appProperties)") + "&pageSize=100"
                    + (page == null ? "" : "&pageToken=" + Uri.EscapeDataString(page));
                var r = Http.Send(Request("GET", url));
                if (r.Status != 200) throw Http.Error("google list", r);
                var d = r.JsonBody();
                var files = d != null && d.ContainsKey("files") ? d["files"] as object[] : null;
                if (files != null)
                    foreach (var o in files)
                    {
                        var f = o as Dictionary<string, object>;
                        var item = ItemOf(f);
                        // Only our own backups: the name pattern and the marker set at upload.
                        if (item != null && item.Name != null && Uploader.BackupName.IsMatch(item.Name) && Json.Str(Json.Obj(f, "appProperties"), "mcspBackup") == "1") list.Add(item);
                    }
                page = Json.Str(d, "nextPageToken");
                if (string.IsNullOrEmpty(page)) break;
            }
            return list;
        }

        public void Delete(RemoteItem item)
        {
            var r = Http.Send(Request("DELETE", Files + "/" + Uri.EscapeDataString(item.Id)));
            if (r.Status == 204 || r.Status == 200 || r.Status == 404) return;
            throw Http.Error("google delete", r);
        }
    }
}

// OneDrive for the cloud backup: Microsoft sign-in (Microsoft identity platform, "common" authority for personal and work or school
// accounts; authorization code + PKCE, redirect to the panel on localhost). Scopes: openid, profile, offline_access and
// Files.ReadWrite.AppFolder (only the app's own folder, Apps\Minecraft Server Panel). Microsoft rotates refresh tokens: each new
// one is stored, but only for the same sign-in (a sign-out during an upload is never undone). And the uploads (OneDriveTarget).
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

namespace MinecraftServerPanel.Cloud
{
    public static class MicrosoftAuth
    {
        public const string Scope = "openid profile offline_access Files.ReadWrite.AppFolder";
        // For localhost the port is not compared, so the registered http://localhost/oauth/callback matches this address.
        public const string RedirectUri = "http://localhost:19150/oauth/callback";

        public static string AuthorizeUrl(string state, string challenge)
        {
            return Endpoints.MicrosoftAuthorize + "?" + Http.Form(
                "client_id", Endpoints.MicrosoftClientId,
                "response_type", "code",
                "response_mode", "query",
                "redirect_uri", RedirectUri,
                "scope", Scope,
                "code_challenge", challenge,
                "code_challenge_method", "S256",
                "state", state,
                "prompt", "select_account");
        }

        // Code -> refresh token and the account name (preferred_username or email from the id_token, display only).
        public static TokenRecord Exchange(string code, string verifier)
        {
            var r = Http.PostForm(Endpoints.MicrosoftToken, Http.Form(
                "client_id", Endpoints.MicrosoftClientId,
                "grant_type", "authorization_code",
                "scope", Scope,
                "code", code,
                "redirect_uri", RedirectUri,
                "code_verifier", verifier));
            var d = r.JsonBody();
            var refresh = Json.Str(d, "refresh_token");
            if (r.Status != 200 || string.IsNullOrEmpty(refresh)) throw Http.Error("microsoft token", r);
            var t = new TokenRecord();
            t.RefreshToken = refresh;
            t.Scope = Json.Str(d, "scope");
            var id = Pkce.IdTokenPayload(Json.Str(d, "id_token"));
            t.Account = Json.Str(id, "preferred_username") ?? Json.Str(id, "email");
            t.CreatedUtc = DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ");
            return t;
        }

        // A new access token. A rotated refresh token is written back to the token file of the same sign-in (dataDir).
        public static string AccessToken(TokenRecord t, string dataDir)
        {
            var r = Http.PostForm(Endpoints.MicrosoftToken, Http.Form(
                "client_id", Endpoints.MicrosoftClientId,
                "grant_type", "refresh_token",
                "scope", Scope,
                "refresh_token", t.RefreshToken));
            var d = r.JsonBody();
            var access = Json.Str(d, "access_token");
            if (r.Status != 200 || string.IsNullOrEmpty(access)) throw Http.Error("microsoft refresh", r);
            var rotated = Json.Str(d, "refresh_token");
            if (!string.IsNullOrEmpty(rotated) && rotated != t.RefreshToken)
            {
                t.RefreshToken = rotated;
                if (dataDir != null && !TokenStore.SaveIfSameGeneration(dataDir, Providers.OneDrive, t))
                    throw new CloudException("signin", "signed out meanwhile");
            }
            return access;
        }
    }

    // OneDrive uploads (Microsoft Graph, Files.ReadWrite.AppFolder): the app folder Apps\Minecraft Server Panel with a "Bedrock"
    // and a "Java" subfolder (Uploader.EditionFolder), upload sessions in 5 MiB fragments (sent without the Authorization header, as Graph asks), size
    // check, and rotation of backup-named files in the app folder only (the app cannot reach anything else).
    public sealed class OneDriveTarget : ICloudTarget
    {
        readonly string dataDir;
        string access;
        readonly HashSet<string> foldersReady = new HashSet<string>();
        RemoteItem completed;

        public OneDriveTarget(string dataDir) { this.dataDir = dataDir; }

        HttpRequestData Request(string method, string url, bool auth)
        {
            var q = new HttpRequestData();
            q.Method = method;
            q.Url = url;
            if (auth) q.Header("Authorization", "Bearer " + access);
            return q;
        }

        static void JsonBody(HttpRequestData q, object body)
        {
            q.ContentType = "application/json";
            q.Body = Encoding.UTF8.GetBytes(Json.Write(body));
        }

        static string AppRoot { get { return Endpoints.Graph + "/me/drive/special/approot"; } }

        public void Prepare()
        {
            var token = TokenStore.Load(dataDir, Providers.OneDrive);
            if (token == null || string.IsNullOrEmpty(token.RefreshToken)) throw new CloudException("signin", "not signed in");
            access = MicrosoftAuth.AccessToken(token, dataDir);
            // The first request to the app folder creates it.
            var r = Http.Send(Request("GET", AppRoot + "?$select=id", true));
            if (r.Status != 200) throw Http.Error("onedrive app folder", r);
            foldersReady.Clear();
        }

        void EnsureFolder(string edition)
        {
            if (foldersReady.Contains(edition)) return;
            var q = Request("POST", AppRoot + "/children", true);
            var body = new Dictionary<string, object>();
            body["name"] = Uploader.EditionFolder(edition);
            body["folder"] = new Dictionary<string, object>();
            body["@microsoft.graph.conflictBehavior"] = "fail";
            JsonBody(q, body);
            var r = Http.Send(q);
            if (r.Status != 201 && r.Status != 200 && r.Status != 409) throw Http.Error("onedrive edition folder", r);
            foldersReady.Add(edition);
        }

        static string ItemPath(string edition, string name)
        {
            return Uploader.EditionFolder(edition) + "/" + Uri.EscapeDataString(name);
        }

        public UploadSession Start(string edition, string name, long size)
        {
            EnsureFolder(edition);
            var q = Request("POST", AppRoot + ":/" + ItemPath(edition, name) + ":/createUploadSession", true);
            var item = new Dictionary<string, object>();
            item["@microsoft.graph.conflictBehavior"] = "replace";
            var body = new Dictionary<string, object>();
            body["item"] = item;
            JsonBody(q, body);
            var r = Http.Send(q);
            var url = Json.Str(r.JsonBody(), "uploadUrl");
            if (r.Status != 200 || string.IsNullOrEmpty(url)) throw Http.Error("onedrive upload start", r);
            Http.CheckUrl(url);
            completed = null;
            var s = new UploadSession();
            s.Edition = edition;
            s.File = name;
            s.Size = size;
            s.Url = url;
            return s;
        }

        static RemoteItem ItemOf(Dictionary<string, object> d)
        {
            if (d == null || string.IsNullOrEmpty(Json.Str(d, "id"))) return null;
            var x = new RemoteItem();
            x.Id = Json.Str(d, "id");
            x.Name = Json.Str(d, "name");
            object size;
            if (d.TryGetValue("size", out size) && size != null)
                try { x.Size = Convert.ToInt64(size, CultureInfo.InvariantCulture); } catch { }
            x.CreatedUtc = Json.Str(d, "createdDateTime");
            return x;
        }

        // nextExpectedRanges: ["12345-"] -> 12345 (the first missing byte).
        static long NextOf(Dictionary<string, object> d)
        {
            var ranges = d == null ? null : (d.ContainsKey("nextExpectedRanges") ? d["nextExpectedRanges"] as object[] : null);
            if (ranges == null || ranges.Length == 0) throw new CloudException("server", "onedrive: no expected range");
            var first = ranges[0] as string ?? "";
            int dash = first.IndexOf('-');
            long next;
            if (!long.TryParse(dash < 0 ? first : first.Substring(0, dash), NumberStyles.None, CultureInfo.InvariantCulture, out next))
                throw new CloudException("server", "onedrive: unreadable expected range");
            return next;
        }

        public long QueryOffset(UploadSession s)
        {
            var r = Http.Send(Request("GET", s.Url, false));
            if (r.Status == 404) return -1;
            if (r.Status != 200) throw Http.Error("onedrive upload status", r);
            var d = r.JsonBody();
            if (d != null && d.ContainsKey("nextExpectedRanges")) return NextOf(d);
            var item = ItemOf(d);
            if (item != null) { completed = item; return s.Size; }
            throw new CloudException("server", "onedrive: unreadable upload status");
        }

        public RemoteItem Completed(UploadSession s)
        {
            if (completed != null) return completed;
            // The session is gone once the file is complete: look the file up by its path.
            var r = Http.Send(Request("GET", AppRoot + ":/" + ItemPath(s.Edition, s.File) + "?$select=id,name,size", true));
            if (r.Status != 200) throw Http.Error("onedrive uploaded file", r);
            completed = ItemOf(r.JsonBody());
            if (completed == null) throw new CloudException("server", "onedrive: no file in the answer");
            return completed;
        }

        public ChunkResult PutChunk(UploadSession s, byte[] buffer, int count, long offset)
        {
            var q = Request("PUT", s.Url, false);   // no Authorization header on the upload address (Graph may answer 401)
            q.Header("Content-Range", "bytes " + offset.ToString(CultureInfo.InvariantCulture) + "-" + (offset + count - 1).ToString(CultureInfo.InvariantCulture) + "/" + s.Size.ToString(CultureInfo.InvariantCulture));
            q.Body = buffer;
            q.BodyOffset = 0;
            q.BodyCount = count;
            var r = Http.Send(q);
            var c = new ChunkResult();
            if (r.Status == 202) { c.Next = NextOf(r.JsonBody()); return c; }
            if (r.Status == 200 || r.Status == 201)
            {
                c.Done = true;
                c.Item = ItemOf(r.JsonBody());
                if (c.Item == null) throw new CloudException("server", "onedrive: no file in the answer");
                return c;
            }
            if (r.Status == 404) { c.Next = -1; return c; }
            if (r.Status == 416)
            {
                // This fragment was already received: ask where to continue.
                long next = QueryOffset(s);
                if (next >= s.Size) { c.Done = true; c.Item = Completed(s); return c; }
                c.Next = next;
                return c;
            }
            throw Http.Error("onedrive upload", r);
        }

        public bool Verify(RemoteItem item, string localPath, long size)
        {
            return item != null && item.Size == size;
        }

        public List<RemoteItem> List(string edition)
        {
            var list = new List<RemoteItem>();
            EnsureFolder(edition);
            string url = AppRoot + ":/" + Uploader.EditionFolder(edition) + ":/children?$select=id,name,size,file,createdDateTime&$top=200";
            for (int n = 0; n < 50 && url != null; n++)
            {
                Http.CheckUrl(url);
                var r = Http.Send(Request("GET", url, true));
                if (r.Status != 200) throw Http.Error("onedrive list", r);
                var d = r.JsonBody();
                var items = d != null && d.ContainsKey("value") ? d["value"] as object[] : null;
                if (items != null)
                    foreach (var o in items)
                    {
                        var f = o as Dictionary<string, object>;
                        var item = ItemOf(f);
                        if (item != null && Json.Obj(f, "file") != null && item.Name != null && Uploader.BackupName.IsMatch(item.Name)) list.Add(item);
                    }
                url = Json.Str(d, "@odata.nextLink");
            }
            return list;
        }

        public void Delete(RemoteItem item)
        {
            var r = Http.Send(Request("DELETE", Endpoints.Graph + "/me/drive/items/" + Uri.EscapeDataString(item.Id), true));
            if (r.Status == 204 || r.Status == 200 || r.Status == 404) return;
            throw Http.Error("onedrive delete", r);
        }
    }
}

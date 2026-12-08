// Provider parts of the cloud backup against fake servers on 127.0.0.1 (ProbeCloudFake.cs): Google sign-in (code exchange, refresh,
// revocation). Nothing here reaches Google or Microsoft.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using MinecraftServerPanel.Cloud;

static partial class ProbeCloud
{
    static partial void ProviderTestsImpl()
    {
        GoogleAuthTests();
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
}

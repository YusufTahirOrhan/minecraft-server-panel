// Google sign-in for the cloud backup (authorization code + PKCE, loopback redirect to the panel): authorization address, code
// exchange, access token refresh and revocation. Scopes: openid, email and drive.file (only files this app creates).
using System;
using System.Collections.Generic;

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
}

// OneDrive for the cloud backup: Microsoft sign-in (Microsoft identity platform, "common" authority for personal and work or school
// accounts; authorization code + PKCE, redirect to the panel on localhost). Scopes: openid, profile, offline_access and
// Files.ReadWrite.AppFolder (only the app's own folder, Apps\Minecraft Server Panel). Microsoft rotates refresh tokens: each new
// one is stored, but only for the same sign-in (a sign-out during an upload is never undone).
using System;
using System.Collections.Generic;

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
}

# Cloud backup: registering the app (for maintainers)

*Türkçe: [cloud-setup.tr.md](cloud-setup.tr.md)*

The panel can upload the newest backup to Google Drive and OneDrive. For that, Google and Microsoft must know the app:
each needs a one-time registration that gives a **client ID**. Users never do this; it is done once by whoever publishes
the build. Without a client ID the panel shows the provider as **"not configured in this build"**. Backup folders
(USB drives, sync folders) work either way.

The IDs go into `app\src\Cloud.cs`:

```csharp
public static class CloudClients
{
    public const string GoogleClientId = "";        // xxxxxxxx.apps.googleusercontent.com
    public const string GoogleClientSecret = "";    // only if Google requires it (see step 9)
    public const string MicrosoftClientId = "";     // Application (client) ID GUID
}
```

Both are *public clients*: the panel runs on the user's computer and cannot keep a secret, so it uses the
authorization code flow with PKCE and a loopback redirect to the panel itself (`http://127.0.0.1:19150/oauth/callback`
for Google, `http://localhost:19150/oauth/callback` for Microsoft). A client ID is not a secret and may be committed.

## Google Drive (Google Cloud Console)

The app asks only for `drive.file`: it can see and change only the files it creates itself (a
`Minecraft Server Panel` folder in My Drive), plus `openid` and `email` to show which account is signed in.
`drive.file` is a non-sensitive scope, so the app can be published without Google's security review.

1. Open https://console.cloud.google.com/ and sign in with the Google account that will own the app. Accept the
   terms if asked.
2. In the project picker in the top bar choose **New project**. Name: `Minecraft Server Panel`. Click **Create**,
   then select the new project.
3. Menu → **APIs & Services** → **Library** → search **Google Drive API** → **Enable**.
4. Menu → **Google Auth Platform** (older consoles: **APIs & Services** → **OAuth consent screen**) → **Get started**:
   - App name `Minecraft Server Panel`, user support email = your address → **Next**.
   - Audience: **External** → **Next**.
   - Contact email → **Next**.
   - Agree to the user data policy → **Create**.
5. **Branding**: optionally add the GitHub repository as the home page and a privacy policy link (`PRIVACY.md` in
   the repository). They are needed only if you later apply for brand verification.
6. **Data Access** → **Add or remove scopes**: tick `.../auth/userinfo.email` and `openid`, and add
   `https://www.googleapis.com/auth/drive.file` by hand → **Update** → **Save**. Check that `drive.file` is listed
   under the non-sensitive scopes.
7. **Audience** → under *Publishing status* click **Publish app** and confirm. This matters: while the app is in
   *Testing*, only listed test users can sign in and their sign-ins expire after 7 days.
8. **Clients** → **Create client** → Application type **Desktop app**, name `Minecraft Server Panel (desktop)` →
   **Create**. Copy the **Client ID** into `GoogleClientId`. Leave `GoogleClientSecret` empty for now. Desktop
   clients need no redirect URI in the console; the loopback address with the panel's port is accepted.
9. Build (run `Setup.cmd` again, or `app\src\build.ps1`), open the panel on the server computer, and in **Backups** →
   **Cloud accounts** click **Sign in** next to Google Drive. If you can sign in at Google but the page that follows
   says "Google Drive did not accept the sign-in", Google probably wants the client secret: copy the secret of the
   same client (it starts with `GOCSPX-`) into `GoogleClientSecret` and build again. Google documents that a desktop
   client's secret is not treated as confidential; GitHub secret scanning may still warn when you push. This repository
   therefore keeps it out of git: put the secret alone in `tools\google-client-secret.txt` (git-ignored) and
   `tools\make-release.ps1` writes it into `Cloud.cs` in the release ZIP only. To test a local build, write it into
   `Cloud.cs` temporarily and do not commit that line.
   Note for OneDrive: without a verified publisher, work or school accounts whose organisation blocks user consent
   cannot sign in (their admin must approve the app); personal Microsoft accounts are not affected.
10. Stop and start the server once and check that the backup appears in My Drive → `Minecraft Server Panel`.
11. Commit `Cloud.cs` with the ID(s).

To check or remove the access later as a user: Google Account → **Security** → **Third-party apps & services**.
**Sign out** in the panel also revokes the access at Google.

## OneDrive (Microsoft Entra)

The app asks for `Files.ReadWrite.AppFolder`: it can reach only its own folder, `Apps\Minecraft Server Panel` in the
user's OneDrive (the folder is named after the app registration), plus `openid`, `profile` and `offline_access` to
show the account and keep the sign-in. Personal Microsoft accounts and work or school accounts both work (the
`common` authority).

1. Open https://entra.microsoft.com/ and sign in. App registrations live in a directory (tenant); if your account
   has none, create one, for example with a free Azure account.
2. **Identity** → **Applications** → **App registrations** → **New registration**.
3. Name: `Minecraft Server Panel`. This becomes the OneDrive folder name `Apps\Minecraft Server Panel`, so do not
   rename it later.
4. Supported account types: **Accounts in any organizational directory and personal Microsoft accounts**.
5. Redirect URI: platform **Public client/native (mobile & desktop)**, address `http://localhost/oauth/callback`.
   Click **Register**. (For `localhost` Microsoft ignores the port, so this matches the panel's
   `http://localhost:19150/oauth/callback`.)
6. On the **Overview** page copy the **Application (client) ID** into `MicrosoftClientId`.
7. **API permissions** → **Add a permission** → **Microsoft Graph** → **Delegated permissions** → tick
   `Files.ReadWrite.AppFolder`, `offline_access`, `openid` and `profile` → **Add permissions**. Do not click
   "Grant admin consent"; users consent themselves when they sign in.
8. **Authentication**: leave **Allow public client flows** at **No**. If a sign-in later fails with error
   AADSTS7000218, set it to **Yes** and save.
9. Optional, more robust: the panel listens on IPv4 only. Browsers that try `localhost` over IPv6 first fall back to
   IPv4, but if a browser does not, add `http://127.0.0.1/oauth/callback` in the **Manifest** (the portal's text box
   does not accept `127.0.0.1`) and change `MicrosoftAuth.RedirectUri` in `app\src\CloudMicrosoft.cs` to
   `http://127.0.0.1:19150/oauth/callback`.
10. Optional, for work accounts: **Branding & properties** → publisher domain. Without a verified publisher some
    organizations require an administrator to approve the app.
11. Build, sign in from **Backups** → **Cloud accounts** → OneDrive with a personal account and, if possible, a work
    account, stop the server once and check `Apps\Minecraft Server Panel` in OneDrive. Commit `Cloud.cs`.

Microsoft has no way to revoke a single sign-in from the app. **Sign out** in the panel deletes the sign-in on the
server computer; to remove the permission completely, a personal account uses https://account.live.com/consent/Manage
and a work or school account https://myapps.microsoft.com.

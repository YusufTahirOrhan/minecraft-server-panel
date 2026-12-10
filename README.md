# Minecraft Server Panel

**English** | [Türkçe](README.tr.md)

Turns a Windows computer at home into a **Minecraft Bedrock server** that phones and tablets can join.
Setup takes one click; the server is started and stopped with desktop shortcuts, and everything else is
managed from a panel available in English and Turkish (the Turkish interface calls it *Sunucu Paneli*).

> This repository contains only the management app. The Minecraft server software is downloaded directly
> from minecraft.net during setup. The repository contains no worlds, backups or personal data.

## What it does

- **One-click start and stop.** When stopping, players are warned 30 seconds in advance, the world is saved and (unless Windows is shutting down) a backup is made automatically.
- **Automatic shutdown when nobody is playing.** If the server stays empty for a while, it stops by itself. The default is 2 hours for new installations; in the panel you can choose between 30 minutes and 4 hours, or turn it off.
- **Scheduled nightly stop (optional, off by default).** The server can also stop every day at a time you choose (for example 23:00), with the same warning, save and backup. It never starts the server. See below.
- **Keeps the computer awake.** The computer does not go to sleep while the server is running. Optionally (off by default) the computer also switches to the High Performance power plan while the server runs, and the server keeps running when you close the lid of a plugged-in laptop; the power settings are restored when the server stops. See below.
- **Two languages.** Setup and the panel are available in English and Turkish; you pick the language during setup and can change it later in the panel.
- **Panel** (on this computer; optionally also from phones on the same Wi-Fi, with a PIN):
  - status, the address phones use to connect, CPU and memory usage
  - **connection check** ("Can't join?"): a read-only check of what can stop players from joining, and a warning
    when the disk is nearly full
  - connected players and players who joined before, player positions
  - **player statistics** (on by default): hours played per day or week and by hour of the day, per player and world;
    how far each player got and a heatmap of where they spent time
  - **world map** (optional, off by default): a top-down view of the world with the players online that turns
    **3D** when you zoom in (textured only with your own copy of the game's resource pack)
  - quick commands (time, weather, difficulty, heal everyone) and game rules
  - per-player actions: teleport, game mode, heal, make operator
  - **Allowlist**: optionally only players on the list can join
  - **welcome message** for players who join
  - server settings: name, game mode, difficulty, player count, view distance and more
  - console and messages to all players
  - worlds: choose a world, create a new world, **import and export worlds** (`.mcworld`)
  - **resource and behavior packs** (`.mcpack` / `.mcaddon`): install, turn on/off per world, remove
  - backups and **restore from backup**, optionally copied to **backup folders** (USB drive, OneDrive / Google Drive / Dropbox / iCloud folder)
    and uploaded to **Google Drive or OneDrive** (cloud accounts, when this build has them configured)
  - one-click Minecraft server updates (Microsoft's signature is verified)
- **Open the panel from a phone (optional, off by default).** The panel can be opened with a PIN from a phone's browser on the same Wi-Fi; details below.
- **Java Edition server (optional).** Instead of the Bedrock server, the panel can also install and run a Paper server for Minecraft: Java Edition players; details below.
- **Online play (optional, off by default).** Friends who are not at your home can join too; details below.

## Requirements

- Windows 10 or Windows 11, **64-bit**
- About **2 GB** of free disk space (grows over time with worlds and backups)
- A home network (Wi-Fi) for the phones. The computer may also be connected to the same router by cable.
- **Minecraft (Bedrock)** on the phones or tablets: the Google Play / App Store version
- An internet connection during setup (the server software is downloaded)

You do not need to install anything else: the panel is built on your computer with the .NET Framework that
already comes with Windows.

## Installation

1. On the project's GitHub page (an address like `https://github.com/<user-name>/minecraft-server-panel`),
   choose **Code > Download ZIP**, then right-click the ZIP file and choose **Extract All**.
   If you use Git: `git clone https://github.com/<user-name>/minecraft-server-panel.git`
2. Double-click **`Setup.cmd`** in the extracted folder.
   If Windows shows a security warning (*Windows protected your PC* or *Unknown publisher*), choose
   **More info > Run anyway** or **Run**.
3. Choose the language: **1** Türkçe, **2** English. The suggestion is your Windows display language (press Enter
   to accept it). Setup continues in that language and the panel is installed with it; you can change the
   language later in the panel.
4. Choose the install folder. Recommended: `C:\mcserver`. If you choose a folder that is not empty, or a drive
   (for example `D:\`), setup installs into a separate `mcserver` folder inside it. Program Files and Windows
   folders are refused. Folders whose path contains square brackets (`[` or `]`) are refused too: Windows
   PowerShell treats these characters as wildcards and the server does not work properly in such a folder.
5. Read the Minecraft license (EULA) and accept it with **Y**. The server software is downloaded from minecraft.net.
6. Type a server name; phones show this name in their list (you can change it later in the panel).
7. Windows shows a permission prompt (User Account Control): it adds firewall rules for the server and the
   panel, so choose **Yes**. If your home network is set to "Public", setup also offers to make it "Private";
   accept this with **Y** only on your own home network.
8. When setup finishes, there are three shortcuts on the desktop: **Server Panel**, **Start Server**,
   **Stop Server** (in a Turkish installation: **Sunucu Paneli**, **Sunucuyu Başlat**, **Sunucuyu Kapat**).

You do not need to run setup as administrator; only the firewall step asks for permission, once.

<details>
<summary>Command-line options</summary>

The option names work the same in both languages. The Turkish option names of version 2.x (`-Dil`, `-Klasor`,
`-Sessiz`, `-EulaKabul`, `-SunucuIndirme`, `-GuvenlikDuvariAtla`, `-KisayolAtla`) are still accepted for now.

| Option | What it does |
|---|---|
| `-Language en` or `-Language tr` | Language of setup and the panel (`en` English, `tr` Turkish); skips the language question. Without it, setup asks (with `-Silent` it does not ask and uses the Windows display language) |
| `-Folder <path>` | Skips the folder picker and installs into this folder |
| `-Silent` | Silent: asks no questions and uses the defaults (`-AcceptEula` is also needed if the server must be downloaded) |
| `-AcceptEula` | States that you accept the Minecraft license and the Microsoft Privacy Statement |
| `-SkipServerDownload` | Does not download the Minecraft server (for testing or an offline install) |
| `-SkipFirewall` | Skips the firewall step |
| `-SkipShortcuts` | Does not create desktop shortcuts |

Example: `Setup.cmd -Folder D:\Games\mcserver -Language en`

</details>

## Everyday use

- **Start Server**: starts the server and shows its console. Closing this window does not stop the server.
- **Stop Server**: warns the players, saves the world, makes a backup and stops the server.
- **Server Panel**: the panel where you manage everything, at `http://127.0.0.1:19150`. By default the panel
  opens only on this computer; you can also allow phones to open it (below). Closing the panel window does
  not affect the server. The panel opens in its own window without an address bar: in your default browser
  if it is Edge, Chrome, Brave or Vivaldi, otherwise in Edge (or Chrome). If none of these is installed, it
  opens as a page in your default browser.

The server runs only while the computer is on and the server has been started. If you take a break (say, for
dinner) and come back later, check the panel to see whether the server is still running: once everyone has
left, the server stops by itself when the **automatic shutdown** time runs out; start it again with
**Start Server**. If you do not want it to stop during long breaks, choose a longer time in the panel or turn
automatic shutdown off.

### Scheduled nightly stop

In the panel's **Management** section, turn on **Stop every day at a set time** and choose the time (24-hour
clock, the computer's local time; off by default). If the server is running at that time, players online are
warned 30 seconds in advance, the world is saved, a backup is made and the power settings are restored, exactly
as with **Stop Server**. A player joining at the last moment does not cancel it. It only stops a running server
and never starts one. If the server is started after the time (or is still loading at that time), it stops at
the same time the next day; a time missed while the computer was asleep is skipped until the next day too.
While the server runs, the panel's status shows the next scheduled stop.

### Restart after a crash (optional)

With **Restart the server if it stops unexpectedly** (off by default; **Management**, on this computer only) the
server manager starts the server again 10 seconds after it stops on its own, for example after a crash. It tries at
most 3 times in 30 minutes; after that the server stays stopped and the panel's last-shutdown line says so. Players
online at the crash have their session ended. Stopping from the panel or the shortcut, the nightly stop, the automatic
shutdown, a `/stop` typed in the game or on the console, and Windows shutting down never trigger it, and a server
whose first start never got ready (a settings or world problem) is not restarted. Ending the server in Task Manager
counts as a crash: use **Stop Server** instead. The **Stop Server** button also cancels a restart that is waiting.
If the server had been ready before the crash, its world is backed up right away, before the wait (shown as *after a
crash* in the Backups card); when the restart is then cancelled, that backup is the backup of this stop and no second
one is made.

### Connecting from phones

The phone and the computer must be on the **same home network**.

1. Open Minecraft: under **Play > Friends**, the server appears under **LAN Games** with its server name.
2. If it does not appear, add it with **Servers > Add Server**:
   - Server address: the IP shown in the panel as the address for phones (for example `192.168.1.x`)
   - Port: `19132`

The IP address can change when the router restarts; the panel always shows the current address.

**Add to Minecraft.** The Status card can add the server to Minecraft on a phone in one step: on the computer it
shows a QR code to scan with the phone's camera, and on a phone that opened the panel it shows **Add to Minecraft
(on this phone)**. Both use the `minecraft://?addExternalServer=<name>|<address>:<port>` link of Bedrock Edition:
Minecraft opens and the server is added to the Servers list without joining. The link is documented by the
community, not by Mojang; on some devices (seen on iPhone) it only opens the game, and it does not work on consoles. The address
is always shown as text next to it, so it can also be entered by hand.

If a phone cannot join, press **Can't join? Run a check** in the panel's Status card. The check only reads and
changes nothing; it looks at:

- whether the server is running and listening on its port, and whether another program (for example Minecraft
  open on the same computer) holds that port;
- the firewall: the panel's allow rules, block rules made for the server (usually when Cancel was chosen in the
  Windows "allow access" prompt), and "Block all incoming connections" on private networks;
- whether the network is set to Public, the computer's local addresses, the server version against the newest
  one, LAN visibility, the allowlist, a full server, and the free disk space.

Every item says what to do. Things on the phone or the router (a guest network, client isolation, the Local
Network permission on iPhone and iPad) cannot be seen from the computer; the card lists them as notes.

When the network is set to Public or the server's firewall rules are missing, the panel on the computer offers
**Fix it**: after one Windows permission prompt, networks with a default gateway that are set to Public become
Private and the server's allow rules are created again (the same rules setup creates). Do this only on your home
network, not on public networks such as cafes, schools or hotels. Block rules made by Windows and other security
programs are never changed; the check explains how to turn them off.

### Opening the panel from a phone (optional)

You can also use the panel from a phone's browser on the same home network, without going to the computer.
No app needs to be installed.

1. On the computer, set a 6–10 digit PIN in the panel's **Phone access** card and turn access on.
   If there is no firewall rule yet, Windows asks for permission once; choose **Yes**.
2. On the phone's browser, open the address shown on the card (for example `http://192.168.1.x:19150`) and enter the PIN.
3. Optionally add it to the home screen: on iPhone, Safari **Share > Add to Home Screen**; on Android, Chrome
   **⋮ > Add to Home screen**.

- Only devices on the same home network can open it; it is blocked on "Public" networks.
- While it is on, the panel keeps running in the background and starts automatically when Windows starts.
  Turning it off stops both.
- This connection inside your home network is not encrypted: do not use an important PIN that you also use elsewhere.
- Some actions, such as updates, opening folders and setting up online play, are only available on the computer.
- **Sign out phones** signs out every phone; changing the PIN does the same.

## Theme

The **Theme** choice at the bottom of the panel changes its colours on that device only (the computer and each
phone keep their own): **System setting** (light or dark, following the device), **Light**, **Dark**, and three
Minecraft-style themes: **Grass**, **Nether** and **End**. They are colour schemes only and use no textures or
other game files.

## Language and power plan

Both are in the panel, in the **Management** section of the **Server settings** card.

- **Language (Dil):** English or Türkçe. A change takes effect in the panel immediately and in the scripts (start,
  stop, update) the next time they run. Log lines that were already written stay in the language they were
  written in. If you never changed the welcome message, it switches to the new language as well.
- **Power plan:** "Switch to the High Performance power plan while the server runs, and switch back when it stops".
  When on, the High Performance plan is used while the server runs, and closing the lid of a plugged-in laptop
  does not stop the server; the previous plan and lid setting come back when the server stops. When off (the
  default for new installations), the Windows power settings are never touched. In both cases the computer
  does not go to sleep while the server is running.

## Online play (optional)

By default only devices on your home network can join the server. To let friends elsewhere (on mobile data,
at their own homes) join too, turn on **Online play** in the panel. The connection goes through
[playit.gg](https://playit.gg); no router settings (port forwarding) are needed.

**You need:** a free playit.gg account (with an e-mail address) and the **Allowlist** turned on
(only players on the list can join over the internet).

**One-time setup** (on the server computer, in the panel's **Online play (playit.gg)** card):

1. **Download the playit agent**: playit's official, signed agent (`playitd` 2.1.0, about 7.5 MB) is downloaded
   from GitHub; its checksum and signature are verified.
2. **Link a playit.gg account**: press **Link**; on the page that opens, sign in to playit.gg (create a free account if
   you do not have one) and approve the computer with **Continue > Add Agent**.
3. Turn on the **Online play** switch.

While the server is running, the card shows the **server address** and the **port (19132)** within a few
seconds. Your friends enter both under **Play > Servers > Add Server**. The address is created once and stays
the same the next times.

- While the switch is off, playit does not run at all; the server cannot be seen from the internet.
- To remove the connection completely, press **Unlink** on the card. To also remove the computer
  from your account: playit.gg > Account > Agents.
- The secret connection key is stored only on this computer, in your user folder
  (`%LOCALAPPDATA%\MinecraftServerPanel`); it never goes into the repository, the install folder or backups. Each
  user links their own playit.gg account.
- This feature uses playit's new "Bedrock Dedicated Server" tunnel type. The first time, try it with a friend
  on mobile data.

## Updating the app

1. Get the new version: `git pull`, or download and extract the new ZIP.
2. Stop the server, then run **`Setup.cmd`** again and choose **the same folder**.

Setup recognizes the existing installation in the folder and replaces only the app files. Worlds, backups,
settings and logs stay as they are.

- The panel language is kept. Installations older than 2.1 have no language setting (they are Turkish); if
  you choose a language during setup, the panel continues in that language.
- Versions before 2.1 always changed the power plan. When you update such an installation, the power plan
  option stays **on** (the previous behaviour); turn it off in the panel if you do not want it.
- The automatic shutdown time is kept. Installations that never changed it keep the old default of 1 hour
  (new installations start with 2 hours); you can change it in the panel.
- The desktop shortcuts are recreated with names in the panel's language (the scripts and the panel refer to
  them by these names). This installation's old shortcuts (in the other language, or even if you renamed them)
  are removed, so no duplicates are left.
- **Updating from version 2.x:** version 3.0 uses a new folder layout: `app` holds the panel and its data,
  `bedrock` holds the Minecraft server with its worlds, settings and backups (a `java` folder is reserved for later).
  Setup lists what will be moved where and asks first. It then moves everything once inside the install folder
  (nothing is copied or deleted; backups are renamed to `backup_<date>.zip`), converts the panel's settings
  and data (the phone PIN, the language and the power plan option are kept) and replaces the firewall rules and the
  shortcuts. If a step fails, everything is undone. If the move is interrupted (for example by a power cut),
  running setup again offers to finish it or to undo it. The old app files are kept in `app\migration\v2-app`;
  you can delete that folder once the panel works. Phones sign in to the panel again with the same PIN. If you
  decline the administrator prompt during this update, phone access is turned off until you turn it on again in
  the panel.

### New version notice

The panel tells you when a new version of this app is out: at most once a day (and when the panel starts, if the
last check is older than a day) it asks GitHub for the latest release of this repository. If it is newer than the
installed version, a small notice with a link to the release page appears at the top of the panel (also on phones).
Nothing is downloaded or installed automatically; to update, click **Update now** in the notice (on the server
computer, while the server is stopped) or follow the steps above.

- The request carries nothing but the panel's version number (as `MinecraftServerPanel/<version>`); only the
  release's version, name and page address are kept, in `app\app-update.json`.
- **Dismiss** hides the notice for that release on that browser; a later release shows it again.
- If there is no internet connection or GitHub does not answer, nothing is shown (the panel's error log gets one
  line) and the next check is made a day later.
- To turn it off, clear **Tell me when a new version of the panel is out** in the panel's **Management** section
  (on the server computer only).

**Update now** downloads the release's ZIP and its .sha256 file from this repository's GitHub releases page, only
when you click it, and installs them the same way as running Setup.cmd by hand: only the app files are replaced;
worlds, backups, settings and shortcuts are kept, the Minecraft server is not downloaded and the firewall is not
touched. The panel closes for a few minutes and reopens by itself; the page reloads when it is back.

- Before anything is installed, the ZIP's SHA-256 must match the .sha256 file (and GitHub's own checksum of the
  file), and the ZIP may only contain the files of a release (no programs). Both checksums come from the same
  release: they catch a damaged or altered download, not a release published by someone who took over the
  repository. The app is not code-signed.
- If setup fails or the panel does not build, the previous version is put back by itself. The result is shown once
  in the panel; the details are in pp\logs\app-update_<time>.log.
- It is refused while the server runs, while an update, a restore, a cloud upload or an online-play setup runs, and
  while it runs the server cannot be started (also not with the shortcut).

## Updating the Minecraft server

When Minecraft is updated on the phones, the server may need an update too (the phone shows a version mismatch
message). While the server is stopped, update it with one click in the panel's **Version** card: a backup is
made first, the new version is downloaded only from minecraft.net and Microsoft's signature is verified;
worlds and settings are kept.

**Automatic updates** (off by default; **Management** → **Keep the server up to date automatically**, on this computer
only): every time the server starts (from the panel, a phone or the Start Server shortcut), the panel first checks for a
newer stable version and installs it the same way, backup first. It never installs a Preview version and, for the Java
server, never a newer Minecraft version (only a newer Paper build of the installed version, and Geyser/Floodgate while
Geyser is on). If the check or the update fails, the server starts with the version it has; a version whose update
failed twice within 24 hours is not tried again until then. **Stop** during the check cancels the pending start (a
running update still finishes safely). After a Bedrock update a world cannot be opened with the older server again;
the backup made before the update is the way back. Each run is logged in `app\logs\auto-update.log`.

With **Update and restart while nobody is online** (off by default; only while automatic updates are on) a running server
also checks for a newer stable version 10 minutes after it starts and then every two hours. When there is one and nobody
has been online for the chosen time (5, 10 or 30 minutes), the server stops as usual (backup), is updated and starts
again by itself; the Status card shows when. If someone joins first it is cancelled, and **Stop** cancels the restart.
It is skipped when the scheduled nightly stop or the automatic shutdown is due within 30 minutes anyway (the next start
updates), for a version that failed in the last 24 hours, and more than once in 6 hours. After the restart the
automatic shutdown keeps counting from when the last player left.

## Java Edition server (optional)

Besides the Bedrock server for phones and tablets, the panel can run a **Java Edition** server
([Paper](https://papermc.io)) for players with Minecraft: Java Edition on a computer. Only one of the two runs at a
time; the Bedrock server, its worlds and its backups stay as they are.

1. While the server is stopped, choose **Java** in the **Bedrock | Java** switch at the top of the panel (on this
   computer).
2. The **Install the Java server (Paper)** card appears. Read and accept the Minecraft EULA, choose how much memory
   the server may use (4 GB is enough for up to 10 players; at most half of the computer's memory) and press
   **Install**. The newest stable Paper build is downloaded from `fill-data.papermc.io` and the Java runtime it
   needs (Eclipse Temurin) from Adoptium, about 100 MB in total; the SHA-256 checksum of every download is
   verified. Everything is kept in the `java` folder inside the install folder.
3. Start the server as usual with **Start Server** or in the panel. Players add the server in Minecraft under
   *Multiplayer > Add Server* with the address shown in the panel and port **25565**. The first start creates the
   world and takes longer.
4. Windows firewall: if the rules for the Java server are missing, the panel shows a notice. **Add the rules**
   asks Windows for permission once and adds two rules to the "Minecraft Server Panel" group: TCP 25565 allowed
   only on private networks and only from the local network, everything blocked on public and domain networks.
   Running setup again also adds them when the Java server is installed.

What is different for the Java server:

- **Server settings**: server description (shown in the server list), view and simulation distance, spawn
  protection, flying and PvP (only if the server's settings file has it). The memory size is in **Management**
  and takes effect on the next start.
- **Allowlist**: names are Java usernames. While the server is stopped, only players who have joined this server
  before can be added; start the server to add a new player. The server checks names with Mojang's account
  servers (online-mode); the panel does not change that setting and shows a warning if it was turned off.
- **Worlds**: a new world can be Normal, Flat, Large biomes or Amplified. A world's Nether and End folders are
  shown, backed up and restored together with it.
- Not available for the Java server: the world map and 3D view, online play (playit.gg), `.mcworld` import and
  export, and packs.
- **Version** card: a new Paper build of the same Minecraft version is installed with **Update server** (a
  backup is made first; if the new build does not start, the old one is put back). A newer Minecraft version is
  offered separately: moving to it converts the worlds and cannot be undone, and players need to pick the same
  version in their launcher.
- To go back, stop the server and choose **Bedrock**. Each server keeps its own worlds, backups and settings.

### Bedrock players on the Java server (Geyser, optional)

Phones and tablets (Minecraft: Bedrock Edition) can also join the Java server through
[Geyser](https://geysermc.org) and [Floodgate](https://geysermc.org/wiki/floodgate/). Consoles (Xbox,
PlayStation, Switch) cannot, because they cannot add their own servers to the Servers list.

1. Stop the server. In the **Bedrock players (Geyser)** card turn on *Allow joining from phones and tablets*
   (on this computer). The panel downloads `Geyser-Spigot.jar` and `floodgate-spigot.jar` from GeyserMC's
   official download API (`download.geysermc.org`), checks their SHA-256 checksums and puts them into
   `java\plugins`. Geyser's settings are written with Bedrock port **19132** and `auth-type: floodgate` (an
   existing `config.yml` is never overwritten).
2. Start the server. On the phone: *Play > Servers > Add Server*, address: **this computer's IP address** (shown in
   the panel), port **19132**. The phone must be on the same network. Bedrock players sign in with their Xbox
   account; no Java account is needed. Unlike the Bedrock server, the Java server does not appear under **LAN
   Games**: each player adds it once this way (or with **Add to Minecraft**, see *Connecting from phones*) and
   then joins from the Servers tab. On the first join the game asks once whether to trust the server
   ("Trust"); answer Yes.
3. Windows firewall: **Add the rules** (the panel notice) and setup add two more rules for the Java server's
   `java.exe` in the same single prompt: UDP and TCP 19132 allowed only on private networks and only from the local
   network (Geyser uses the port over both). The Java server's block rule keeps public and domain networks closed.

- Bedrock players' names start with Floodgate's prefix (default `.`, e.g. `.Alex`; spaces become `_`). They are
  marked **Bedrock** in the player lists. To put them on the **Allowlist**, write the name with the prefix; the
  panel uses Floodgate's `fwhitelist` while the server runs.
- **Update Geyser** checks GeyserMC for newer builds (the old plugin files are kept in `java\update\old-geyser`).
- Turning it off moves both plugins to `java\plugins-disabled`; nothing is deleted, and turning it on again
  takes them back (and updates them if a newer build exists).
- The Bedrock server also uses port 19132, but only one of the two servers can run at a time; the panel and
  **Start Server** refuse to start one while the other is running.
- The panel reads Geyser's settings file `java\plugins\Geyser-Spigot\config.yml` but never changes it. The card
  shows the Bedrock port written there and warns about settings that can stop phones on the local network from
  joining: `bedrock.address` set to `127.0.0.1`, a `bedrock.port` other than 19132 (the firewall rules allow only
  19132), a `bedrock.transport` other than `nethernet`, and the `nxs` signaling mode.

## Backups and restore

- The server is backed up automatically every time it stops and before every update. Exceptions: if Windows
  shuts down while the server is running, the world is saved but no backup is made; no backup is made either
  if the server stops before it was ever ready (older backups are kept). Backups are in the
  `bedrock\backups` folder inside the install folder; the 10 newest backups are kept.
- In the panel's **Backups** card, **Restore** next to a backup brings a world back to its state in that
  backup (while the server is stopped). The current state of the world is backed up separately first; the
  restored world is selected for the next start. Server settings and the allowlist are not
  restored from backups.
- The Backups card shows the free space on the install drive. When it gets low compared with the size of
  the newest backup (less than about three backups plus 1 GB, and at least 5 GB), the panel shows a warning;
  when the next backup may not fit (at least 1 GB), the warning turns red. Free up space on that drive.
- **Restore from a file…** in the **Backups** card (on the server computer only) restores a panel backup you keep
  somewhere else, for example one downloaded from Google Drive or OneDrive or copied from a USB drive. Choose the
  `backup_<date>.zip` file (at most 4 GB): the panel checks that it is a backup of this server type (Bedrock or
  Java) with the usual layout, adds it to the backup list under its original date and then asks which world to
  restore, as **Restore** does. Nothing is overwritten (the same file again is recognized). An added backup is not
  uploaded to the cloud again; like every backup, it is deleted once 10 newer backups exist.

### Backups while the server runs (optional)

Off by default. Under **Management** (on the server computer only), **Back up regularly while the server runs** makes
a backup every 1, 2, 4 or 6 hours without stopping the server, and **Back up now** in the Backups card (also on the
server computer only) makes one at once.

- The server keeps running; it only pauses saving the world for a few seconds while the files are copied (Bedrock:
  `save hold` / `save resume`, Java: `save-off` / `save-all flush` / `save-on`), then the copy is zipped in the
  background at low priority. Players are not interrupted.
- A scheduled one is made only if someone played since the last one, not during a shutdown, not within 15 minutes of
  the nightly stop (that stop makes its backup anyway) and not while a world map snapshot runs or saving was paused on
  the console. It needs about twice the world's size plus 512 MB free on the install drive.
- These backups are marked *taken while running* in the Backups card. Together with the backups made after a crash,
  only the newest 3 of them are kept, inside the overall 10, so they never push out the backups made at a stop.
- They stay on this computer: they are not copied to the backup folders and not uploaded to the cloud (the backup
  made when the server stops still is). Restore works with them like with any other backup.
- If a server version ever kept the world files locked while it runs, the panel says so and the backup is simply made
  at shutdown, as before.

### Backup folders (optional)

None by default. In the panel's **Management** section (on the server computer only) you can add up to five
folders on other drives, for example a USB drive (`E:\Minecraft backups`) or your OneDrive, Google Drive, Dropbox
or iCloud folder. After every backup made when the server stops, the backup is also copied to each of them,
checked (size and SHA-256 must match) and the 10 newest copies are kept in each; only files named
`backup_<date>.zip` are ever deleted from those folders.

- A folder must be a full path on a drive letter outside the install folder; a drive root such as `E:\` is
  allowed, network paths (`\server\share`) are not. It must exist when you add it.
- **Sync folders found on this computer**: the panel looks for the OneDrive (personal and work), Dropbox,
  Google Drive for desktop and iCloud Drive folders and lists them with a tick box. Ticking one adds its
  `Minecraft Server Panel` subfolder, which is created when you save. The sync app then uploads the copies to the
  cloud on its own. Folders are found by their usual names and settings (Google Drive's drive name and its
  "My Drive" folder are a best guess), so check the path before ticking it; any other folder can still be typed in.
  For iCloud Drive install iCloud for Windows; Apple offers no direct sign-in for iCloud Drive.
- Each folder is copied on its own: if a drive is not connected or a folder is missing when the server stops,
  that copy is skipped and the others still get theirs; the server still stops normally, the server log gets a
  warning and the panel shows it next to **Last shutdown**. The next backup is copied again once the drive is back.
- The **Backups** card shows each folder and how many copies it holds (read-only). Restores always use the
  backups on this computer; to restore from a copy, use **Restore from a file…**.
- Only the backup made when the server stops is copied (not the backups made before an update or a restore).
- Each server's backups go to its own subfolder there, `Bedrock` or `Java` (created on the first copy), and each
  keeps its own 10 newest copies. Copies made before 3.4.2 stay where they are.
- The 3.1 "second backup folder" becomes the first entry of the list automatically.

### Cloud backup: Google Drive and OneDrive (optional)

Off by default. In the **Backups** card, under **Cloud accounts**, click **Sign in** next to Google Drive or
OneDrive (on the server computer only). Your browser opens the Google or Microsoft sign-in page; after you allow
access, the page says you are signed in and you can close it. From then on, every time the server stops, the
newest backup is also uploaded to that account in the background.

- What the panel can reach: on Google Drive only the files it creates itself (a `Minecraft Server Panel` folder in
  My Drive, permission `drive.file`); on OneDrive only its own app folder (`Apps\Minecraft Server Panel`). It
  cannot see your other files.
- Only the newest backup of each server is uploaded, into a `Bedrock` or a `Java` subfolder; missed older ones are not
  uploaded afterwards. The 10 newest uploaded backups are kept there; only backups the panel uploaded are ever
  deleted.
- Uploads run in a separate background process with low priority. They pause while the server runs, never keep
  the computer awake, never delay the server's stop, and continue later where they stopped. If the internet is
  down, the panel tries again later (after 1 minute, then less and less often); **Upload now** tries at once.
- Each account row shows the account, the last upload, the progress and any problem. Under it, **In the cloud** lists
  the backups there for each server: how many, and each one's time, size and upload time (read again after every upload). **Pause** stops uploading
  without signing out. **Sign out** deletes the sign-in on this computer (on Google it also removes the access);
  the backups already uploaded stay in your account.
- The sign-in is stored encrypted for your Windows user (Windows DPAPI) in
  `%LOCALAPPDATA%\MinecraftServerPanel\cloud`. It is never shown in the panel, never sent to phones, and phones
  only see the upload status. See [PRIVACY.md](PRIVACY.md).
- Restores always use the backups on this computer; to restore from the cloud, download the backup and use
  **Restore from a file…** in the **Backups** card.
- iCloud Drive has no sign-in here: install iCloud for Windows and tick its folder under **Backup folders**.
- If a provider shows **not configured in this build**, that build was made without its app registration
  (maintainers: see [docs/cloud-setup.md](docs/cloud-setup.md)). Backup folders work either way.

## Player statistics

The **Player statistics** card shows who played when and for how long: hours per day (per week over 90 days) stacked
by player, the hours of the day when people play, and for each player the time and sessions in the chosen period, the
longest session, first and last seen and the total of all time. Pick the world, the period (7, 30 or 90 days) and a
player at the top; clicking a player in the list does the same.

- Statistics are on by default; turn them off under **Management** → *Collect player statistics* (server computer
  only). The server manager writes one line per session (world, name, Xbox user ID or Java UUID, start and end) to
  pp\stats\sessions.jsonl (pp\java\stats for the Java server). The records are kept until you delete them with
  **Reset statistics** (server computer only); the Players card's totals and the worlds are not touched.
- Daily records start when this version is installed; earlier play time is only in the all-time total. If the computer
  loses power while players are online, their sessions are closed at their last minute the next time the server
  starts.
- **How far they got:** for each player, the dimensions visited (with the first visit), the farthest distance from
  0, 0, the deepest and highest Y and, on the Java server, the XP level.
- **Where they spent time:** a heatmap of the time spent per 16 × 16 block square, for everyone or the chosen player,
  per dimension. On the Bedrock server the **World map** card can show it over the map too (**Heatmap**, with a player
  choice; for the dimension shown).
- Both are worked out from position samples: while players are online and statistics are on, the server manager takes
  their positions every second by default (**Management** → *How often player positions are taken*: 0.1 seconds to
  1 minute, server computer only). The same setting makes the player dots on the map move smoothly. Only aggregates
  are stored (farthest distance, lowest and highest Y, seconds per square), never a trail of positions, in
  app\stats\progress-<world>.json. The values are **approximate**: moves between two samples are not seen.
- **Java server: advancements and game statistics.** For each player, the advancements done out of all of them (per
  tab when one player is chosen, with the latest ones) and a few of the game's own statistics: play time, distance,
  deaths, mobs killed and blocks mined. They are read from the world's player files (the game writes them every few
  minutes and when a player leaves); the total comes from the installed server jar and appears after the server's first
  start. Advancements are shown by their ids made readable (*Mine stone*), and recipe advancements are not counted.
  On Bedrock, achievements are kept on the players' Xbox accounts, which the server cannot see.
- Phones signed in to the panel see the card too. Player IDs never leave the computer.

## World map (optional)

Off by default. Turn on **World map** in the panel's **Management** section (on the server computer only) and pick
how often it refreshes (1, 5, 15, 30 or 60 minutes; 15 by default). A **World map** card then shows the selected
world from above: drag to move, zoom with the mouse wheel, two fingers or the +/− buttons, and pick a player to
follow. The dots are the players online (with the direction they face). The Overworld, the Nether and the End are
drawn separately; once the Nether or the End has been visited and drawn, a list on the card switches between them
(the Overworld is shown first, and the dots and the heatmap follow the dimension shown). The Nether is drawn below its
roof: the bedrock ceiling and everything solid up to the first open space under it are left out, so the map shows the
first floor below the roof. Zoomed in close, the Overworld map turns 3D (see **3D view** below); the Nether and the
End are shown in 2D only.

- **It refreshes only while the panel is running** (the panel window is open, or phone access keeps the panel
  running in the background). The drawing runs as a separate low-priority background process on this computer;
  **Refresh now** starts it at once (at most once a minute).
- **While the server is running**, the server's saving is paused for a very short moment (save hold) so that a
  consistent copy of the world files can be taken, then resumed right away (save resume, always, even on errors);
  the game is not affected. The pause happens at most once a minute and never while the server is starting,
  stopping or making a backup. If your server version keeps the world files locked during that pause, the panel
  says so and the map refreshes only while the server is stopped.
- **Disk space:** the copy of the world and the map pictures are kept in app\minimap and take roughly as much
  space as the world itself. The folder is not part of the backups; it is rebuilt when missing and removed when
  the app is uninstalled.
- A refresh is skipped while nobody has played and the world files are unchanged. Only the parts of the world
  written since the last refresh are read, and on a world that takes long to draw the interval is stretched to five
  times the last drawing time.
- **Colours:** the map has its own colour table. Once a texture pack is set for the 3D view (see below), the map
  takes its block colours from that pack instead, so that it matches the 3D view: each block gets the average colour
  of its top texture, with the same grass, leaf and water tint. Blocks the pack does not have keep the map's own
  colours. When the colours change (a pack is set, changed or removed), the map already drawn is redrawn in the
  background a few areas per refresh; until then the old pictures stay on screen. The colours are kept next to the
  texture atlas in app\world3d, never in a release, a backup or anything the panel sends elsewhere.
- The map only reads the world; it never changes it.

### 3D view (optional)

> **NOT AN OFFICIAL MINECRAFT PRODUCT. NOT APPROVED BY OR ASSOCIATED WITH MOJANG OR MICROSOFT.**

The map and the 3D view are one view. Zoomed out it is the 2D map, seen straight from above. **Zoom in close
(about 3 screen pixels per block) and the visible area turns 3D by itself**: the parts of the world in view are
loaded in squares of 64 x 64 blocks, nearest first, and the camera tilts a little the closer you zoom. Zoom out
again and the squares already loaded stay 3D, with the 2D map around them. **3D here** on the map card (or **3D**
next to a player in the Overworld) centres the map there and zooms in until it is 3D. Drag to move, drag with Shift
or the right mouse button to rotate (or hold the rotate buttons or Q/E to turn smoothly; a short press turns a
quarter), zoom with the wheel, two fingers or +/−.
The **Cut** slider cuts the world at a height so that caves and tunnels below it can be seen; all the way to the
right is the surface. At a cut of, say, Y = 50 nothing above Y 50 is shown anywhere: the whole layer at Y 50 (stone,
ores, dirt, with caves as holes) is drawn at full brightness, what lies below it gets darker with depth, and the
view loads at least 32 blocks below the cut; where the loaded part ends, a dark floor is drawn. While a cut is set,
the squares load at any zoom and the 2D map (which shows the surface) is not drawn: outside the loaded squares the
view stays empty.

- **Memory:** at most 32 squares (about 600,000 block faces) stay loaded on a computer, 12 (about 160,000) on a
  phone; beyond that, the squares used longest ago are dropped (and loaded again when you come back).

- It reads the same copy of the world as the map, so it is **as fresh as the last map refresh**; opening it never
  pauses the server's saving and never changes the world.
- It needs a browser with WebGL2 (current Chrome, Edge, Firefox, Safari). Without it the map stays the plain 2D
  map, without the 3D controls.
- **Textures come only from your own copy of the game's resource pack.** The panel contains no Minecraft textures
  and downloads none. In **Management**, on the server computer, you can set **Texture pack for the 3D view** to
  a folder or a .zip of the official Bedrock vanilla resource pack that you already have on this computer (for
  example the `resource_packs\vanilla` folder of an installed game, or Mojang's `bedrock-samples` download). The
  panel then prepares a texture atlas from it once, in app\world3d on this computer, and shows it only in your own
  panel (on this computer and on phones you signed in). Without a pack the blocks are drawn in flat map colours.
  The atlas is never part of a release, a backup or anything the panel sends elsewhere.
- Drawn: full blocks, slabs, stairs, plants, water and lava, snow layers, carpets, rails, fences and walls as
  posts, torches, lanterns, doors, chests and beds as simple boxes. Not drawn (yet): mobs and players, signs'
  text, connected fences, redstone wire, biome colours, animation, the Nether and the End.
- app\world3d is removed when the app is uninstalled.

## Importing and exporting worlds (.mcworld)

- **Export:** in the panel's **Worlds** card, **Export** next to a world downloads it as a `.mcworld` file
  (open it on a phone, tablet or PC and Minecraft imports it). Only while the server is stopped, so the files
  do not change while they are packed. The file is prepared in `app\transfer` and deleted after the download
  (an unused download link expires after 10 minutes).
- **Import:** under **Import a world (.mcworld)** choose a `.mcworld` file (at most 1 GB). The panel checks it
  first: it must be a zip with `level.dat` at the top or inside a single folder; files with unsafe paths
  (`..`, absolute paths, drive letters, device names, duplicate names) are refused as a whole. The world always
  goes into a **new** folder in `bedrock\worlds` (named after the world, `-2`, `-3` ... if taken); existing worlds
  are never overwritten. Importing works while the server is running too.
- Tick **Select this world after importing** to make it the world of the next start; this is only possible while
  the server is stopped, and `bedrock\server.properties` is copied to `server.properties.bak` first.
- Import and export are allowed from a phone that is signed in with the PIN, like the panel's other actions.

## Resource and behavior packs (.mcpack / .mcaddon)

- In the panel's **Resource and behavior packs** card, **Upload a pack** installs a `.mcpack` or `.mcaddon`
  (at most 256 MB; an `.mcaddon` may hold several packs, as folders or as `.mcpack` files inside it). Every pack
  is checked first (safe paths as for worlds, a readable `manifest.json` with a `uuid`, a version and resource or
  behavior modules); if one pack in the file is invalid, nothing is installed.
- Each pack goes into a new folder named `msp_<name>_<uuid>` in `bedrock\resource_packs` or
  `bedrock\behavior_packs` and is recorded in `app\installed-packs.json`. It is turned on for the selected world
  by adding it to the world's `world_resource_packs.json` / `world_behavior_packs.json` (created if missing,
  copied to `.bak` before every change, one entry per pack). A pack that is already installed with the same
  version is only turned on; another version of an installed pack, or a pack whose uuid is already in the server's
  folder from elsewhere, is refused.
- The list shows the packs installed from the panel for the chosen world: **Turn on / Turn off** per world, and
  **Remove** (turned off in every world first, then only the folder the panel installed is deleted). Packs added
  by hand are shown read-only and never touched.
- Packs can only be changed while the server is stopped. Players download the resource packs that are on
  automatically when they join; with `texturepack-required=true` in `server.properties`, players who decline them
  cannot join.

## Uninstalling

1. Stop the server. If **Phone access** or **Online play** is on in the panel, turn it off (for online play,
   also press **Unlink**), then close the panel window. The panel keeps running in the
   background for about 10 more minutes and then exits by itself. If you do not want to wait, open Task Manager
   (Ctrl+Shift+Esc), select `ServerPanel.exe` on the **Details** tab and choose **End task**.
2. Double-click **`Uninstall.cmd`** in the install folder (for example `C:\mcserver\Uninstall.cmd`). It stops
   nothing: if the server, an update, a restore, online play or the panel is still running, it says so and
   changes nothing. Otherwise it lists what it will remove and asks for confirmation. Windows then shows one
   permission prompt for the firewall rules; click **Yes**.
3. It removes this installation's firewall rules, its desktop and Startup shortcuts (found by where they point,
   even if you renamed them), the `%LOCALAPPDATA%\MinecraftServerPanel` folder (online play data and cloud
   sign-ins: it signs out of Google Drive and OneDrive first; backups already uploaded stay there), the `app`
   folder and `Uninstall.cmd` itself. At the end it prints what was removed and what was kept. If Windows says the
   folder or `ServerPanel.exe` is in use, the panel has not exited yet: wait a little or end it in Task Manager, then
   delete what is left of the `app` folder by hand.

**Your worlds and backups are kept.** The whole `bedrock` folder (the Minecraft server, `bedrock\worlds`,
`bedrock\backups`) and `java` stay where they are; delete the install folder by hand later if you do not need
them. If you install again into the same folder, everything continues where it left off. To delete the worlds
and backups as well, run it from a command prompt in the install folder as `Uninstall.cmd -RemoveWorlds`: it
asks a second time, names the folders, and deletes them only if you type `delete`.

If you cannot use `Uninstall.cmd` (for example you already deleted the `app` folder), remove the rest by hand:
delete the shortcuts (on the desktop, and in the Startup folder: Windows+R, `shell:startup`), the
`%LOCALAPPDATA%\MinecraftServerPanel` folder, and the firewall rules from **Terminal (Admin)** or
**Windows PowerShell (Admin)**:
```powershell
Remove-NetFirewallRule -Group 'Minecraft Server Panel'
```

## Troubleshooting

**The server does not appear on the phone, or the phone cannot connect**

Start with **Can't join? Run a check** in the panel's Status card; it finds most of the causes below.

- The computer's network profile may be **Public**. Change it to **Private** under *Settings > Network &
  internet > Wi-Fi (or Ethernet) > your network > Network profile type*, or use **Fix it** in the panel's
  connection check. Setup offers to do this for you too; if you skipped that step, you can run setup again
  with the same folder.
- The phone and the computer may be on different networks: a guest network, the phone being on mobile data,
  or "client isolation / AP isolation" turned on in the router. Connect the phone to the Wi-Fi network the
  computer uses.
- A **VPN** turned on on the computer or the phone (including Cloudflare WARP / 1.1.1.1) can block local network
  connections; turn it off and try again.
- If you use a separate security program (an antivirus with its own firewall), allow `bedrock_server.exe` on
  the local network.
- If the server does not appear in the LAN list, enter the IP address and port `19132` by hand with
  **Servers > Add Server**.

**I see other servers or "LAN world" entries in the list**
The big public servers on the Servers tab and LAN worlds opened by other devices have nothing to do with this
server. Your own server appears with the name you gave it during setup.

**Version mismatch ("outdated server" / "outdated client")**
The game on the phone and the server have different versions. Update the server in the panel's Version card,
or update the game on the phone. Phones running a Preview version cannot join this server.

**The panel does not open**
Another program may be using port `19150`. Restart the computer and try again.

**The panel does not open from a phone**
The phone and the computer must be on the same Wi-Fi network, and the computer's network profile must be
**Private**. Turn off any VPN on the phone. The address is the one shown on the panel's **Phone access**
card; it can change when the router restarts.

**My friend cannot join through online play**
Check that the **Online play** card shows the status **On** and that your friend is on the **Allowlist**. The port
is always `19132`. If the card shows a problem, follow its instructions (for example the playit.gg e-mail
verification), then press **Try again**.

**Setup showed an error**
The message on the screen gives the reason. In most cases it is enough to fix the problem and run
`Setup.cmd` again with the same folder. Server logs are in the install folder under `app\logs`.

## Making a release

For maintainers. Set the new version in `app\VERSION` (`X.Y.Z`; the panel, setup and the update notice all read it),
commit, then run from the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-release.ps1
```

This builds the panel once in a temporary folder (to check that the source compiles and has the right version) and
writes `dist\minecraft-server-panel-<version>.zip` plus `dist\minecraft-server-panel-<version>.zip.sha256`. The ZIP holds
the git-tracked `Setup.cmd`, `setup.ps1`, `Uninstall.cmd`, the READMEs, `LICENSE` (if present) and the `app` folder;
no compiled panel (setup builds it on the user's computer) and no tests or tools. The same commit always gives the
same ZIP. The script refuses to run with uncommitted changes or untracked files unless `-AllowDirty` is given.
Tag the commit as `v<version>` and attach both files to the GitHub release; the panel's update notice compares that
tag with `app\VERSION`.

Cloud backup needs a Google and a Microsoft app registration whose public client IDs go into `app\src\Cloud.cs`;
without them the providers show "not configured in this build". The one-time steps are in
[docs/cloud-setup.md](docs/cloud-setup.md).

## License and third-party components

This project is released under the [MIT License](LICENSE) (Copyright (c) 2026 Minecraft Server Panel contributors).

None of the programs below is included in this repository or in the release ZIP. Each one is downloaded by your own
copy of the app from its official source, only when you use the feature, and its SHA-256 checksum (or, for the Bedrock
server, Microsoft's digital signature) is checked before it is used.

| Component | Used for | Downloaded from | License |
|---|---|---|---|
| Minecraft Bedrock Dedicated Server | the Bedrock server | minecraft.net | [Minecraft EULA](https://www.minecraft.net/eula) and [Microsoft Privacy Statement](https://go.microsoft.com/fwlink/?LinkId=521839): every user accepts them during setup |
| Paper | the Java Edition server (optional) | fill-data.papermc.io | GPL-3.0; it runs the Minecraft server, which needs the [Minecraft EULA](https://aka.ms/MinecraftEULA): every user accepts it in the panel |
| Eclipse Temurin (Java runtime) | running Paper | Adoptium (api.adoptium.net) | GPLv2 with the Classpath Exception |
| Geyser and Floodgate | Bedrock players on the Java server (optional) | download.geysermc.org | MIT |

Network notes:
- On its first start, Paper downloads the Minecraft server files from Mojang; Geyser does the same on its first start.
- While Geyser is on, it asks public STUN servers (Cloudflare, Google) for this network's address so that Bedrock
  players can connect. No game data is sent there.
- Cloud backup (optional) talks only to Google Drive and/or OneDrive, only after you sign in, and can only see the files
  it uploads itself. Details: [PRIVACY.md](PRIVACY.md).

This project is not affiliated with Mojang Studios or Microsoft. Minecraft is a trademark of Mojang Synergies AB.

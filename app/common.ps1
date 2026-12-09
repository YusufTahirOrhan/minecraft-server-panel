# Minecraft Bedrock server - shared settings and helper functions.
# Loaded by start.ps1, stop.ps1, server-host.ps1, update.ps1, restore.ps1, internet.ps1 and the setup program.
# The install folder is not fixed: this file lives in <install folder>\app, and the root is its parent folder.
# Layout (3.0): <root>\app (this app), <root>\bedrock (the Bedrock Dedicated Server with its worlds, settings and backups).

$RootDir         = Split-Path -Parent $PSScriptRoot
$AppDir     = Join-Path $RootDir 'app'
$BedrockDir = Join-Path $RootDir 'bedrock'   # Bedrock server root: bedrock_server.exe, worlds, server.properties, ...
$CommandsDir    = Join-Path $AppDir 'commands'
$LogsDir      = Join-Path $AppDir 'logs'
$BackupsDir    = Join-Path $BedrockDir 'backups'
$WorldsDir     = Join-Path $BedrockDir 'worlds'
$StatusFile  = Join-Path $AppDir 'status.json'
$LastShutdownFile  = Join-Path $AppDir 'last-shutdown.json'
$HostErrorFile    = Join-Path $AppDir 'host-error.txt'
$HostScript   = Join-Path $AppDir 'server-host.ps1'
$ServerExe   = Join-Path $BedrockDir 'bedrock_server.exe'
$PropertiesFile     = Join-Path $BedrockDir 'server.properties'
$PlayersFile = Join-Path $AppDir 'players.json'   # history of players who have connected before
$PositionsFile  = Join-Path $AppDir 'positions.json'    # last positions of connected players (for the panel)
$StatsDir       = Join-Path $AppDir 'stats'             # player statistics: sessions.jsonl, open-sessions.json (Use-Edition)
$WorldSettingsFile = Join-Path $AppDir 'world-settings.json'   # per-world settings kept by the panel
$ServerDir = $BedrockDir   # root of the server of the current edition (see Use-Edition)
# Java Edition (Paper) layout: <root>\java (paper.jar, worlds, settings, backups); created only by the Java setup.
$JavaDir        = Join-Path $RootDir 'java'
$JavaRuntimeDir = Join-Path $JavaDir 'runtime'                  # fixed name: the firewall rules name its java.exe
$JavaExe        = [IO.Path]::Combine($JavaRuntimeDir, 'bin', 'java.exe')
$PaperJar       = Join-Path $JavaDir 'paper.jar'
$PaperInfoFile  = Join-Path $JavaDir 'paper.json'                # installed Paper/runtime record (java-update.ps1)
$JavaWorldsDir  = Join-Path $JavaDir 'worlds'
$JavaBackupsDir = Join-Path $JavaDir 'backups'
$JavaStateDir   = Join-Path $AppDir 'java'                       # Java player history, positions, world settings
$ServerEditions = @('bedrock', 'java')
$JavaMemoryOptions = @(2048, 3072, 4096, 6144, 8192)            # MB (JavaMemoryMB; 4096 if missing or invalid)
$Edition = 'bedrock'
# Test isolation (MSP_TEST_MUTEX_SUFFIX): tests\run-tests.ps1 sets this environment variable so that a test run uses its own mutex
# names and never takes or sees the locks of a real install on the same computer. A value of 1-16 characters [A-Za-z0-9-] is
# appended as '.<value>' to every mutex name; any other value is ignored. A real install never sets it, so its names stay as they
# are. The same rule is in setup.ps1, migrate.ps1 and app\src\MutexNames.cs (the tests check that they agree).
function Get-MutexNameSuffix([string]$Value = $env:MSP_TEST_MUTEX_SUFFIX) {
  if ($Value -cmatch '^[A-Za-z0-9-]{1,16}\z') { return '.' + $Value }
  return ''
}
$MutexNameSuffix = Get-MutexNameSuffix
$HostMutexName   = 'Local\MinecraftServerPanel.Host' + $MutexNameSuffix
$UpdateMutexName = 'Local\MinecraftServerPanel.Update' + $MutexNameSuffix   # held while update.ps1 runs
$MaintenanceMutexName      = 'Local\MinecraftServerPanel.Restore' + $MutexNameSuffix   # held while restore.ps1 restores from a backup
$PanelMutexName      = 'Local\MinecraftServerPanel.Panel' + $MutexNameSuffix   # held while ServerPanel.exe is open
$AutoUpdateMutexName = 'Local\MinecraftServerPanel.AutoUpdate' + $MutexNameSuffix   # held while auto-update.ps1 checks, updates and then starts the server
$AppUpdateMutexName = 'Local\MinecraftServerPanel.AppUpdate' + $MutexNameSuffix   # held while app-update.ps1 installs a new version of this app
$AutoUpdateFile       = Join-Path $AppDir 'auto-update.json'     # automatic updates: last check, last result, failure counts (auto-update.ps1)
$AutoUpdateCancelFile = Join-Path $AppDir 'auto-update.cancel'   # a stop request while auto-update.ps1 runs: no start (or a stop right after it)
$AutoUpdateCheckFile  = Join-Path $AppDir 'auto-update-check.json'   # newest check while the server runs (auto-update.ps1 -CheckOnly, read by the host)
# Crash auto-restart (CrashRestartEnabled): at most this many restarts in the window, each after the delay.
$CrashRestartLimit = 3
$CrashRestartWindowMinutes = 30
$CrashRestartDelaySeconds = 10
# Backups while the server runs (RunningBackupHours; server-host.ps1 drives the save pause, live-backup.ps1 copies and zips).
$RunningBackupHoursOptions = @(0, 1, 2, 4, 6)   # hours between backups while the server runs; 0 = off (also when missing or invalid)
$RunningBackupKeep = 3                         # backups made while running or after a crash: the newest 3 are kept (inside the cap of 10)
$BackupKinds = @('stop', 'running', 'crash')   # New-Backup -Kind ('stop': a stop, an update or a restore; kept only by the cap of 10)
$BackupStagingDir = Join-Path $AppDir 'backup-staging'   # live-backup.ps1 copies the world here before zipping it; emptied at host start
$LiveBackupScript = Join-Path $AppDir 'live-backup.ps1'
$LiveBackupSpareBytes = 512MB                  # free space needed on the drive on top of twice the world's size
$AutoUpdateRestartOptions = @(5, 10, 30)   # minutes with nobody online before an idle restart to update (AutoUpdateRestartMinutes; 10 if missing or invalid)
$PanelExe           = Join-Path $AppDir 'ServerPanel.exe'
$PanelPort          = 19150                                       # the panel's HTTP port (same as Port in ServerPanel.cs)
$ManagementSettingsFile   = Join-Path $AppDir 'management-settings.json'   # management settings written by the panel
$AutoShutdownOptions = @(0, 30, 60, 90, 120, 180, 240)          # minutes; 0 = automatic shutdown off
$DefaultScheduledStopTime = '23:00'                                # scheduled nightly stop: default time (the setting itself is off by default)
$DefaultWelcome   = 'Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.'   # Turkish default (the panel uses the same text)
$DefaultWelcomeEn = 'Welcome, {ad}! Players online: {sayi}.'            # English default
$BackupCount = 10
$LogCount   = 20
$AppVersionFile = Join-Path $AppDir 'VERSION'   # the app's version (X.Y.Z); its only source (build.ps1 puts it into ServerPanel.exe)
$MinimapDir = Join-Path $AppDir 'minimap'   # map cache: minimap\<world key>\ (snapshot, tiles); never copied by setup, removed with the app folder
$MinimapIntervalOptions = @(1, 5, 15, 30, 60)   # minutes between map refreshes (MinimapIntervalMinutes; 15 if missing or invalid)
# Milliseconds between position samples (PositionSampleMs; 1000 if missing or invalid): the statistics and the live player dots
# on the map. The same list as ServerPanel.cs PositionSampleOptions.
$PositionSampleOptions = @(100, 250, 500, 1000, 2000, 5000, 10000, 20000, 30000, 60000)

# The app's version from app\VERSION ('X.Y.Z'), or $null if the file is missing or invalid; never throws.
function Get-AppVersion {
  try {
    $v = ([IO.File]::ReadAllText($AppVersionFile)).Trim()
    if ($v -cmatch '^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}$') { return $v }
  } catch { }
  return $null
}

# --- Language: management-settings.json "Language" = "tr" or "en" ("tr" if missing or any other value) ---
# Every text the scripts show to the user or write to the log is chosen with Get-LocalizedText 'Turkish' 'English'. The
# settings file is checked at most once a second; if it has not changed (same write time and size) it is not read
# again. When the language is changed in the panel, running scripts switch to it within a second.
$script:LanguageCache = $null   # @{ Language; Stamp; Time }

function Get-LanguageStamp {
  try {
    $f = New-Object IO.FileInfo($ManagementSettingsFile)
    if ($f.Exists) { return ([string]$f.LastWriteTimeUtc.Ticks + '|' + [string]$f.Length) }
  } catch { }
  return ''
}

# Language in the file: 'en' or 'tr'. $null if the file could not be read (the panel is writing it).
function Read-Language {
  try {
    if (-not [IO.File]::Exists($ManagementSettingsFile)) { return 'tr' }
    $text = [IO.File]::ReadAllText($ManagementSettingsFile, [Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($text)) { return 'tr' }
    $j = ConvertFrom-Json -InputObject $text
    if ($j -is [Management.Automation.PSCustomObject]) {
      $p = $j.PSObject.Properties['Language']
      if ($p -and $p.Value -is [string] -and [string]$p.Value -ceq 'en') { return 'en' }
    }
    return 'tr'
  } catch { return $null }
}

# Current language ('tr' or 'en'); never throws.
function Get-CurrentLanguage {
  try {
    $now = [DateTime]::UtcNow
    $o = $script:LanguageCache
    if ($o -and $now -ge $o.Time -and ($now - $o.Time).TotalMilliseconds -lt 1000) { return $o.Language }
    $stamp = Get-LanguageStamp
    # While the panel replaces the file, the name can briefly look missing (only waited for if the file existed a moment ago).
    for ($i = 0; $i -lt 3 -and $stamp -eq '' -and $o -and $o.Stamp -ne ''; $i++) { Start-Sleep -Milliseconds 50; $stamp = Get-LanguageStamp }
    if ($o -and $o.Stamp -ceq $stamp) { $o.Time = $now; return $o.Language }
    $language = 'tr'
    if ($stamp -ne '') { $language = Read-Language }
    if ($null -eq $language) {
      # Could not read: keep the old value; it is retried shortly.
      if ($o) { return $o.Language }
      return 'tr'
    }
    $script:LanguageCache = @{ Language = $language; Stamp = $stamp; Time = $now }
    return $language
  } catch { return 'tr' }
}

# Returns the Turkish or the English text depending on the current language.
function Get-LocalizedText([string]$tr, [string]$en) {
  if ((Get-CurrentLanguage) -ceq 'en') { return $en }
  return $tr
}

# Default welcome message in the current language.
function Get-DefaultWelcome {
  if ((Get-CurrentLanguage) -ceq 'en') { return $DefaultWelcomeEn }
  return $DefaultWelcome
}

# --- Online play (playit.gg) - the panel (C#) uses the same names and paths ---
# playitd.exe lives in the app folder; the secret key and the state files are in a per-user folder (never in the
# shared app folder or in git). None of them is created on load; internet.ps1 creates them when needed.
function Get-PlayitPipeName([string]$user) {
  # Pipe name: every character (UTF-16 unit) of the user name outside [A-Za-z0-9] becomes '_'.
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in ([string]$user).ToCharArray()) {
    $k = [int]$ch
    if (($k -ge 48 -and $k -le 57) -or ($k -ge 65 -and $k -le 90) -or ($k -ge 97 -and $k -le 122)) { [void]$sb.Append($ch) } else { [void]$sb.Append('_') }
  }
  'minecraftserverpanel-playitd-' + $sb.ToString()
}
$LocalAppData  = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
if ([string]::IsNullOrEmpty($LocalAppData)) { $LocalAppData = $env:LOCALAPPDATA }
if ([string]::IsNullOrEmpty($LocalAppData)) { $LocalAppData = $AppDir }
$PlayitDir      = Join-Path $AppDir 'playit'                     # only playitd.exe (not in git)
$PlayitExe         = Join-Path $PlayitDir 'playitd.exe'
$InternetScript     = Join-Path $AppDir 'internet.ps1'
$InternetDataDir      = [IO.Path]::Combine($LocalAppData, 'MinecraftServerPanel', 'playit')   # %LOCALAPPDATA%\MinecraftServerPanel\playit
$CloudDataDir      = [IO.Path]::Combine($LocalAppData, 'MinecraftServerPanel', 'cloud')   # %LOCALAPPDATA%\MinecraftServerPanel\cloud (encrypted cloud tokens, upload status)
$PlayitToml        = Join-Path $InternetDataDir 'playit.toml'           # secret agent key: never logged, never put on a command line
$InternetFile     = Join-Path $InternetDataDir 'internet.json'         # non-secret state (AgentId, TunnelId, LastAddress, rejection info)
$SetupFile      = Join-Path $InternetDataDir 'setup.json'          # progress of the last setup operation (read by the panel)
$InternetCancelFile     = Join-Path $InternetDataDir 'cancel'                 # cancel marker left by the panel
$InternetLogsDir    = Join-Path $InternetDataDir 'logs'
$PlayitLogFile         = Join-Path $InternetLogsDir 'playitd.log'         # playitd's own (rotating) log
$InternetLogFile       = Join-Path $InternetLogsDir 'internet.log'        # internet.ps1's log (contains no secrets)
$InternetMutexName  = 'Local\MinecraftServerPanel.Internet' + $MutexNameSuffix   # held while an internet.ps1 setup operation (Download/Link/Reset) runs
$PlayitPipeName     = Get-PlayitPipeName ([Environment]::UserName)       # \\.\pipe\<name>; NamedPipeClientStream takes only <name>
$PlayitVersion       = '2.1.0'
$PlayitUrl       = 'https://github.com/playit-cloud/playit-agent/releases/download/v2.1.0/playitd-windows-x86_64-signed.exe'
$PlayitSize       = 7868512
$PlayitSha256      = '0D41B44091894FA9F4648264BF6A5DD3E11D17BA2EBCB9EBF7F5F5E0D7613FD6'
$PlayitSigner      = 'O=Developed Methods LLC'
$PlayitProgramName  = 'Minecraft Server Panel 3.0'                    # shown as "Program" on playit.gg (ASCII, at most 30 chars: the API rejects longer ones)
$PlayitTunnelName    = 'Minecraft Bedrock'                              # ASCII only
$PlayitApi         = 'https://api.playit.gg'
$InternetPort      = 19132                                            # port players type in (playit always uses 19132 for this type)

$PlanHighPerformance = [Guid]'8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$SubgroupButtons      = [Guid]'4f971e89-eebd-4455-a8de-9e59040e7347'   # Power buttons and lid
$LidActionSetting      = [Guid]'5ca83367-6e45-459f-a27b-476b1d01c936'   # Lid close action (0 = do nothing)

function Initialize-PowerApi {
  if ('MinecraftServerPanel.PowerApi' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace MinecraftServerPanel {
  public static class PowerApi {
    [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr guid);
    [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid scheme);
    [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
    [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr h);
    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);

    public static Guid ActivePlan() {
      IntPtr p;
      uint r = PowerGetActiveScheme(IntPtr.Zero, out p);
      if (r != 0) throw new Win32Exception((int)r);
      try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); } finally { LocalFree(p); }
    }
    public static void SetActivePlan(Guid plan) {
      uint r = PowerSetActiveScheme(IntPtr.Zero, ref plan);
      if (r != 0) throw new Win32Exception((int)r);
    }
    public static uint ReadAcValue(Guid plan, Guid subgroup, Guid setting) {
      uint v;
      uint r = PowerReadACValueIndex(IntPtr.Zero, ref plan, ref subgroup, ref setting, out v);
      if (r != 0) throw new Win32Exception((int)r);
      return v;
    }
    public static void WriteAcValue(Guid plan, Guid subgroup, Guid setting, uint value) {
      uint r = PowerWriteACValueIndex(IntPtr.Zero, ref plan, ref subgroup, ref setting, value);
      if (r != 0) throw new Win32Exception((int)r);
    }
    // ES_CONTINUOUS | ES_SYSTEM_REQUIRED: while this thread lives the system does not idle-sleep.
    public static bool PreventSleep() { return SetThreadExecutionState(0x80000001u) != 0; }
    public static void AllowSleep() { SetThreadExecutionState(0x80000000u); }
  }
}
'@
}

function Get-PowerPlanName([string]$guid) {
  switch ($guid) {
    '381b4222-f694-41f0-9685-ff5bb260df2e' { Get-LocalizedText 'Dengeli' 'Balanced' }
    '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' { Get-LocalizedText 'Yüksek performans' 'High performance' }
    'a1841308-3541-4fab-bc81-f71556f20b4a' { Get-LocalizedText 'Güç tasarrufu' 'Power saver' }
    'e9a42b02-d5df-448d-aa00-03f14749eb61' { Get-LocalizedText 'Nihai performans' 'Ultimate Performance' }
    default { $guid }
  }
}

function Initialize-Folders {
  foreach ($k in $CommandsDir, $LogsDir) {
    if (-not (Test-Path -LiteralPath $k)) { New-Item -ItemType Directory -Path $k -Force | Out-Null }
  }
  # Java: only inside an existing java\ folder (it is created by the Java setup, never here). Bedrock: always (a fresh install creates bedrock\ this way).
  if (($Edition -cne 'java' -or (Test-Path -LiteralPath $ServerDir)) -and -not (Test-Path -LiteralPath $BackupsDir)) { New-Item -ItemType Directory -Path $BackupsDir -Force | Out-Null }
}

function Read-Status {
  if (-not (Test-Path -LiteralPath $StatusFile)) { return $null }
  for ($i = 0; $i -lt 10; $i++) {
    try { return ([IO.File]::ReadAllText($StatusFile, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { Start-Sleep -Milliseconds 100 }
  }
  return $null
}

# Writes the text as UTF-8 (no BOM) and flushes it to disk: even after a power cut the file is not empty or partial. Throws on error.
function Write-FileDurable([string]$path, [string]$text) {
  $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($text)
  $fs = New-Object IO.FileStream($path, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
  try { $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
}

# Puts the temp file (in the same folder) in place of the target: MoveFileEx(REPLACE_EXISTING | WRITE_THROUGH). The target
# is never missing (Move-Item -Force and File.Replace delete it for a moment; a reader would see "file not found"). If the
# target is being read, retries at short intervals; otherwise throws the last error.
function Move-FileReplace([string]$temp, [string]$target) {
  if (-not ('Microsoft.VisualBasic.FileIO.FileSystem' -as [type])) { Add-Type -AssemblyName Microsoft.VisualBasic }
  for ($i = 0; ; $i++) {
    try { [Microsoft.VisualBasic.FileIO.FileSystem]::MoveFile($temp, $target, $true); return }
    catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 50 }
  }
}

function Write-Status($status) {
  $temp = $StatusFile + '.tmp'
  Write-FileDurable $temp ($status | ConvertTo-Json -Depth 5)
  # If the replace fails (the file is being read for a long time) this write is skipped; no throw, so the main loop keeps going.
  try { Move-FileReplace $temp $StatusFile } catch { }
}

function Read-ServerProperty([string]$key) {
  if (-not (Test-Path -LiteralPath $PropertiesFile)) { return $null }
  foreach ($s in [IO.File]::ReadAllLines($PropertiesFile, [Text.Encoding]::UTF8)) {
    if ($s -match ('^\s*' + [regex]::Escape($key) + '\s*=(.*)$')) { return $Matches[1].Trim() }
  }
  return $null
}

# Changes only the lines of the given keys in server.properties (like the panel's WriteProperty): other
# lines, comments, line endings (CRLF/LF) and any BOM are kept byte for byte; a key missing from the file is appended.
# The file is first written to a temp file, then put in place of the old one. Throws on error.
# Usage: Write-ServerProperty 'level-name' 'MyWorld'   or   Write-ServerProperty @{ 'server-name' = 'MyServer'; 'max-players' = '10' }
function Write-ServerProperty {
  param($Key, [string]$Value)
  $values = New-Object 'System.Collections.Generic.Dictionary[string,string]'   # keys are case-sensitive
  if ($Key -is [Collections.IDictionary]) {
    foreach ($k in $Key.Keys) { $values[[string]$k] = [string]$Key[$k] }
  } else {
    if (-not $PSBoundParameters.ContainsKey('Value')) { throw (Get-LocalizedText 'Write-ServerProperty: değer verilmedi.' 'Write-ServerProperty: no value given.') }
    $values[[string]$Key] = $Value
  }
  foreach ($k in $values.Keys) {
    if ($k -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw ((Get-LocalizedText 'Geçersiz ayar adı: ' 'Invalid setting name: ') + $k) }
    if ($values[$k].IndexOfAny([char[]]@([char]13, [char]10)) -ge 0) { throw ((Get-LocalizedText 'Ayar değeri tek satır olmalı: ' 'Setting value must be a single line: ') + $k) }
  }
  if ($values.Count -eq 0) { return }

  # Latin-1 maps every byte to one character: untouched lines (even if not UTF-8) are written back unchanged.
  $latin1 = [Text.Encoding]::GetEncoding(28591)
  $text = ''
  if (Test-Path -LiteralPath $PropertiesFile) {
    $bytes = $null
    for ($i = 0; $null -eq $bytes; $i++) {
      try { $bytes = [IO.File]::ReadAllBytes($PropertiesFile) } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
    }
    $text = $latin1.GetString($bytes)
  }
  $bom = ''
  $bomText = $latin1.GetString([byte[]]@(0xEF, 0xBB, 0xBF))
  if ($text.StartsWith($bomText, [StringComparison]::Ordinal)) { $bom = $bomText; $text = $text.Substring(3) }

  # Lines and each line's own ending ("`r`n", "`n", or empty on the last line).
  $lines = New-Object 'System.Collections.Generic.List[string]'
  $endings = New-Object 'System.Collections.Generic.List[string]'
  $i = 0
  while ($i -lt $text.Length) {
    $j = $text.IndexOf([char]10, $i)
    if ($j -lt 0) { $lines.Add($text.Substring($i)); $endings.Add(''); break }
    if ($j -gt $i -and $text[$j - 1] -eq [char]13) { $lines.Add($text.Substring($i, $j - 1 - $i)); $endings.Add("`r`n") }
    else { $lines.Add($text.Substring($i, $j - $i)); $endings.Add("`n") }
    $i = $j + 1
  }

  $found = New-Object 'System.Collections.Generic.HashSet[string]'
  $changed = $false
  for ($n = 0; $n -lt $lines.Count; $n++) {
    $s = $lines[$n]
    if ($s.TrimStart().StartsWith('#', [StringComparison]::Ordinal)) { continue }
    $e = $s.IndexOf([char]'=')
    if ($e -le 0) { continue }
    $k = $s.Substring(0, $e).Trim()
    if (-not $values.ContainsKey($k)) { continue }
    [void]$found.Add($k)
    $new = $k + '=' + $latin1.GetString([Text.Encoding]::UTF8.GetBytes($values[$k]))
    if ($new -cne $s) { $lines[$n] = $new; $changed = $true }
  }
  $missing = @($values.Keys | Where-Object { -not $found.Contains($_) })
  if ($missing.Count -gt 0) {
    $nl = "`r`n"
    if (-not $endings.Contains("`r`n") -and $endings.Contains("`n")) { $nl = "`n" }
    if ($endings.Count -gt 0 -and $endings[$endings.Count - 1] -eq '') { $endings[$endings.Count - 1] = $nl }
    foreach ($k in $missing) {
      $lines.Add($k + '=' + $latin1.GetString([Text.Encoding]::UTF8.GetBytes($values[$k])))
      $endings.Add($nl)
    }
    $changed = $true
  }
  if (-not $changed) { return }

  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append($bom)
  for ($n = 0; $n -lt $lines.Count; $n++) { [void]$sb.Append($lines[$n]).Append($endings[$n]) }
  $temp = $PropertiesFile + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  [IO.File]::WriteAllBytes($temp, $latin1.GetBytes($sb.ToString()))
  try {
    for ($i = 0; ; $i++) {
      try {
        # [NullString]::Value: PowerShell passes $null to a string parameter as ""; Replace needs a real null.
        if ([IO.File]::Exists($PropertiesFile)) { [IO.File]::Replace($temp, $PropertiesFile, [NullString]::Value) } else { [IO.File]::Move($temp, $PropertiesFile) }
        break
      } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
    }
  } finally {
    if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
  }
}

# Management settings written by the panel (management-settings.json). If the file or a key is missing, or a value is
# invalid, the default is used for that key; never throws. Returns a hashtable with 26 keys
# (keys used only by the panel, such as PinHash, are not read here).
# If the welcome text is missing, invalid or one of the two language defaults, the current language's default is used;
# text the user wrote stays as it is.
# -Strict: if the file exists but could not be read (the panel is writing it), returns $null instead of the defaults; the
# caller keeps its old settings and retries later (e.g. so online play is not turned off by a momentary read error).
function Get-ManagementSettings([switch]$Strict) {
  $a = @{
    AutoShutdownMinutes = 60                     # 0 (off), 30, 60, 90, 120, 180, 240; 60 only if the key is missing (installs from before 3.x keep their old default; setup writes 120 for new installs)
    WelcomeEnabled    = $true
    WelcomeText   = $null                  # 1-200 characters, single line; {ad} and {sayi} placeholders
    InternetEnabled     = $false                 # can only be turned on while allow-list=true (checked by the panel)
    PhoneAccess   = $false                 # the panel can be opened from a phone (local network); only with a PIN set (checked by the panel)
    Language              = 'tr'                   # 'tr' or 'en'; any other value means 'tr'
    ChangePowerPlan = $false                 # High performance power plan and lid setting while the server runs (off if missing)
    ScheduledStopEnabled = $false            # scheduled nightly stop (off if missing)
    ScheduledStopTime    = $DefaultScheduledStopTime   # 'HH:mm' (local time, 24-hour clock)
    SecondBackupFolder   = ''                    # first entry of BackupFolders (kept for 3.1 compatibility; the panel writes both)
    BackupFolders        = @()                   # backup copy folders (0-5 absolute drive paths: USB drive, OneDrive / Google Drive / Dropbox / iCloud folder); missing = [SecondBackupFolder]
    UpdateCheckEnabled   = $true                 # the panel checks GitHub once a day for a newer app release and shows a notice (on if missing)
    MinimapEnabled       = $false                # world map card: the panel renders the world into tiles while it runs (off if missing)
    MinimapIntervalMinutes = 15                  # map refresh interval: 1, 5, 15, 30 or 60 minutes (15 if missing or invalid)
    ServerEdition        = 'bedrock'             # 'bedrock' or 'java'; any other value means 'bedrock'
    JavaMemoryMB         = 4096                  # Java server memory: 2048, 3072, 4096, 6144 or 8192 MB (4096 if missing or invalid)
    JavaGeyserEnabled    = $false                # Java server: Bedrock players join through Geyser + Floodgate (off if missing; set by java-update.ps1 -Geyser / the panel)
    CloudGoogleEnabled   = $false                # upload the newest backup to Google Drive after a stop (set by the panel's sign-in)
    CloudOneDriveEnabled = $false                # the same for OneDrive
    AutoUpdateEnabled    = $false                # before each start, install a newer stable server version first (auto-update.ps1; off if missing)
    AutoUpdateRestartEnabled = $false            # while AutoUpdateEnabled is on: restart a running, empty server to update it (off if missing)
    AutoUpdateRestartMinutes = 10                # minutes with nobody online before that restart: 5, 10 or 30 (10 if missing or invalid)
    PlayerStatsEnabled   = $true                 # player statistics: the host logs each session (stats\sessions.jsonl; on if missing)
    CrashRestartEnabled  = $false                # start the server again if it stops unexpectedly (at most $CrashRestartLimit times in $CrashRestartWindowMinutes minutes; off if missing)
    PositionSampleMs     = 1000                  # position sampling interval in ms ($PositionSampleOptions; 1000 if missing or invalid)
    RunningBackupHours   = 0                     # back up while the server runs every 1, 2, 4 or 6 hours; 0 = off (if missing or invalid; a number only, never a string)
  }
  $a = Read-ManagementSettingsFile $a ([bool]$Strict.IsPresent)
  if ($null -ne $a) {
    $a.SecondBackupFolder = $(if (@($a.BackupFolders).Count -gt 0) { [string]@($a.BackupFolders)[0] } else { '' })
    $m = [string]$a.WelcomeText
    if (-not $m -or $m -ceq $DefaultWelcome -or $m -ceq $DefaultWelcomeEn) {
      if ($a.Language -ceq 'en') { $a.WelcomeText = $DefaultWelcomeEn } else { $a.WelcomeText = $DefaultWelcome }
    }
  }
  return $a
}

# Edition chosen in the panel ('bedrock' or 'java'; 'bedrock' if missing or invalid); never throws.
function Get-ServerEdition { return [string](Get-ManagementSettings).ServerEdition }

# Points the server path variables ($ServerDir, $WorldsDir, $BackupsDir, $PropertiesFile, $ServerExe, $PlayersFile,
# $PositionsFile, $WorldSettingsFile, $Edition) at the given edition's files. Bedrock is the default when this file loads;
# scripts that can serve both editions call it explicitly. Any value other than 'java' means Bedrock.
function Use-Edition([string]$Name) {
  if ($Name -ceq 'java') {
    $script:Edition = 'java'
    $script:ServerDir = $JavaDir
    $script:WorldsDir = $JavaWorldsDir
    $script:BackupsDir = $JavaBackupsDir
    $script:PropertiesFile = Join-Path $JavaDir 'server.properties'
    $script:ServerExe = $JavaExe
    $script:PlayersFile = Join-Path $JavaStateDir 'players.json'
    $script:PositionsFile = Join-Path $JavaStateDir 'positions.json'
    $script:WorldSettingsFile = Join-Path $JavaStateDir 'world-settings.json'
    $script:StatsDir = Join-Path $JavaStateDir 'stats'
  } else {
    $script:Edition = 'bedrock'
    $script:ServerDir = $BedrockDir
    $script:WorldsDir = Join-Path $BedrockDir 'worlds'
    $script:BackupsDir = Join-Path $BedrockDir 'backups'
    $script:PropertiesFile = Join-Path $BedrockDir 'server.properties'
    $script:ServerExe = Join-Path $BedrockDir 'bedrock_server.exe'
    $script:PlayersFile = Join-Path $AppDir 'players.json'
    $script:PositionsFile = Join-Path $AppDir 'positions.json'
    $script:WorldSettingsFile = Join-Path $AppDir 'world-settings.json'
    $script:StatsDir = Join-Path $AppDir 'stats'
  }
}

# Is the text a valid scheduled stop time ('HH:mm', 00:00-23:59, two digits each; the same rule as the panel)?
function Test-ScheduledStopTime([string]$s) { return ($s -cmatch '^([01][0-9]|2[0-3]):[0-5][0-9]$') }

# Is the text a valid second backup folder (the same rule as the panel's IsValidSecondBackupFolder)? An absolute path on a drive
# letter (D:\Backups, E:\ - a drive root is allowed), at most 200 characters; no network (\\server) or relative paths, no "." / ".." / empty
# parts, no part ending in a dot or space, no device names (CON, NUL, ...), no characters Windows does not allow; not the install
# folder or anything inside it (bedrock\backups included). Whether the folder exists is checked when copying (USB drive unplugged = skipped).
function Test-BackupFolder([string]$s) {
  if (-not $s -or $s.Length -lt 3 -or $s.Length -gt 200) { return $false }
  if ($s -cnotmatch '^[A-Za-z]:\\' -or $s.Contains('\\')) { return $false }
  $rest = $s.Substring(3)
  if ($rest.EndsWith('\')) { $rest = $rest.Substring(0, $rest.Length - 1) }
  if ($rest.Length -gt 0) {
    foreach ($part in $rest.Split('\')) {
      if ($part.Length -eq 0 -or $part -eq '.' -or $part -eq '..' -or $part.EndsWith('.') -or $part.EndsWith(' ')) { return $false }
      if ($part.IndexOfAny([char[]]'<>:"/|?*') -ge 0) { return $false }
      foreach ($ch in $part.ToCharArray()) { if ([int]$ch -lt 32) { return $false } }
      if ($part -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?$') { return $false }
    }
  }
  $folder = $s.TrimEnd('\') + '\'
  $root = ([string]$RootDir).TrimEnd('\') + '\'
  if ($folder.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $false }
  return $true
}

# Old name (3.1): the same rule.
function Test-SecondBackupFolder([string]$s) { return (Test-BackupFolder $s) }

# BackupFolders from the settings file: at most $MaxBackupFolders valid folders; invalid entries are dropped one by one, duplicates
# (case-insensitive, a trailing \ ignored) removed. The same rule as the panel's NormalizeBackupFolders.
$MaxBackupFolders = 5
function Get-ValidBackupFolders($list) {
  $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  $out = New-Object System.Collections.Generic.List[string]
  foreach ($x in @($list)) {
    if ($out.Count -ge $MaxBackupFolders) { break }
    if ($x -isnot [string] -or -not (Test-BackupFolder ([string]$x))) { continue }
    $key = ([string]$x).TrimEnd('\')
    if ($seen.Add($key)) { $out.Add([string]$x) }
  }
  return ,$out.ToArray()
}

function Read-ManagementSettingsFile($a, [bool]$Strict) {
  try {
    # While the panel replaces the file, the name can briefly look missing: check a few times before saying "missing".
    $exists = Test-Path -LiteralPath $ManagementSettingsFile
    for ($i = 0; $i -lt 3 -and -not $exists; $i++) { Start-Sleep -Milliseconds 50; $exists = Test-Path -LiteralPath $ManagementSettingsFile }
    if (-not $exists) { return $a }
    $text = $null
    for ($i = 0; $i -lt 5 -and $null -eq $text; $i++) {
      try { $text = [IO.File]::ReadAllText($ManagementSettingsFile, [Text.Encoding]::UTF8) } catch { Start-Sleep -Milliseconds 50 }
    }
    if ($null -eq $text -and $Strict) { return $null }
    if ([string]::IsNullOrWhiteSpace($text)) { return $a }
    $j = ConvertFrom-Json -InputObject $text
    if ($j -isnot [Management.Automation.PSCustomObject]) { return $a }
    $o = $j.PSObject.Properties

    $p = $o['AutoShutdownMinutes']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 0 -and $d -le 100000 -and $d -eq [math]::Floor($d) -and $AutoShutdownOptions -contains [int]$d) { $a.AutoShutdownMinutes = [int]$d }
    }
    $p = $o['WelcomeEnabled']
    if ($p -and $p.Value -is [bool]) { $a.WelcomeEnabled = [bool]$p.Value }
    $p = $o['WelcomeText']
    if ($p -and $p.Value -is [string]) {
      $m = [string]$p.Value
      if ($m.Length -ge 1 -and $m.Length -le 200 -and $m.IndexOfAny([char[]]@([char]13, [char]10)) -lt 0 -and $m.Trim().Length -gt 0) { $a.WelcomeText = $m }
    }
    $p = $o['InternetEnabled']
    if ($p -and $p.Value -is [bool]) { $a.InternetEnabled = [bool]$p.Value }
    $p = $o['PhoneAccess']
    if ($p -and $p.Value -is [bool]) { $a.PhoneAccess = [bool]$p.Value }
    $p = $o['Language']
    if ($p -and $p.Value -is [string] -and [string]$p.Value -ceq 'en') { $a.Language = 'en' }
    $p = $o['ChangePowerPlan']
    if ($p -and $p.Value -is [bool]) { $a.ChangePowerPlan = [bool]$p.Value }
    $p = $o['ScheduledStopEnabled']
    if ($p -and $p.Value -is [bool]) { $a.ScheduledStopEnabled = [bool]$p.Value }
    $p = $o['ScheduledStopTime']
    if ($p -and $p.Value -is [string] -and (Test-ScheduledStopTime ([string]$p.Value))) { $a.ScheduledStopTime = [string]$p.Value }
    # BackupFolders (3.3); if the key is missing, the 3.1 SecondBackupFolder is the list (migration on read; setup also writes it).
    $p = $o['BackupFolders']
    if ($p) {
      if ($p.Value -is [array]) { $a.BackupFolders = Get-ValidBackupFolders $p.Value }
    } else {
      $p = $o['SecondBackupFolder']
      if ($p -and $p.Value -is [string] -and (Test-BackupFolder ([string]$p.Value))) { $a.BackupFolders = @([string]$p.Value) }
    }
    $p = $o['UpdateCheckEnabled']
    if ($p -and $p.Value -is [bool]) { $a.UpdateCheckEnabled = [bool]$p.Value }
    $p = $o['MinimapEnabled']
    if ($p -and $p.Value -is [bool]) { $a.MinimapEnabled = [bool]$p.Value }
    $p = $o['MinimapIntervalMinutes']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 1 -and $d -le 60 -and $d -eq [math]::Floor($d) -and $MinimapIntervalOptions -contains [int]$d) { $a.MinimapIntervalMinutes = [int]$d }
    }
    $p = $o['ServerEdition']
    if ($p -and $p.Value -is [string] -and [string]$p.Value -ceq 'java') { $a.ServerEdition = 'java' }
    $p = $o['JavaMemoryMB']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 1 -and $d -le 100000 -and $d -eq [math]::Floor($d) -and $JavaMemoryOptions -contains [int]$d) { $a.JavaMemoryMB = [int]$d }
    }
    $p = $o['JavaGeyserEnabled']
    if ($p -and $p.Value -is [bool]) { $a.JavaGeyserEnabled = [bool]$p.Value }
    $p = $o['CloudGoogleEnabled']
    if ($p -and $p.Value -is [bool]) { $a.CloudGoogleEnabled = [bool]$p.Value }
    $p = $o['CloudOneDriveEnabled']
    if ($p -and $p.Value -is [bool]) { $a.CloudOneDriveEnabled = [bool]$p.Value }
    $p = $o['AutoUpdateEnabled']
    if ($p -and $p.Value -is [bool]) { $a.AutoUpdateEnabled = [bool]$p.Value }
    $p = $o['AutoUpdateRestartEnabled']
    if ($p -and $p.Value -is [bool]) { $a.AutoUpdateRestartEnabled = [bool]$p.Value }
    $p = $o['AutoUpdateRestartMinutes']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 1 -and $d -le 60 -and $d -eq [math]::Floor($d) -and $AutoUpdateRestartOptions -contains [int]$d) { $a.AutoUpdateRestartMinutes = [int]$d }
    }
    $p = $o['PlayerStatsEnabled']
    if ($p -and $p.Value -is [bool]) { $a.PlayerStatsEnabled = [bool]$p.Value }
    $p = $o['CrashRestartEnabled']
    if ($p -and $p.Value -is [bool]) { $a.CrashRestartEnabled = [bool]$p.Value }
    $p = $o['PositionSampleMs']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 1 -and $d -le 100000 -and $d -eq [math]::Floor($d) -and $PositionSampleOptions -contains [int]$d) { $a.PositionSampleMs = [int]$d }
    }
    $p = $o['RunningBackupHours']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 0 -and $d -le 24 -and $d -eq [math]::Floor($d) -and $RunningBackupHoursOptions -contains [int]$d) { $a.RunningBackupHours = [int]$d }
    }
  } catch { }
  return $a
}

# Writes only the given keys to management-settings.json (read-modify-write): other keys (PinHash included) are
# kept. Usage: Write-ManagementSetting @{ Language = 'en'; ChangePowerPlan = $false }
# -OnlyIfMissing: keys already in the file are not touched (e.g. to add a missing setting during an update).
# The text is written to a temp file, flushed to disk, then put in place of the old one (the file is never missing or
# partial); non-ASCII characters are written as \uXXXX (as the panel writes them). If the file exists but cannot be read
# or is not a JSON object, throws without writing anything (so its settings are not lost). Returns $true if the file changed, $false if not needed.
function Write-ManagementSetting([Collections.IDictionary]$Values, [switch]$OnlyIfMissing) {
  $j = $null
  if ([IO.File]::Exists($ManagementSettingsFile)) {
    $text = $null
    for ($i = 0; $null -eq $text; $i++) {
      try { $text = [IO.File]::ReadAllText($ManagementSettingsFile, [Text.Encoding]::UTF8) } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
    }
    if (-not [string]::IsNullOrWhiteSpace($text)) {
      $j = ConvertFrom-Json -InputObject $text
      if ($j -isnot [Management.Automation.PSCustomObject]) {
        throw ((Get-LocalizedText 'Yönetim ayarları dosyası okunamadı (beklenmeyen biçim): ' 'Could not read the management settings file (unexpected format): ') + $ManagementSettingsFile)
      }
    }
  }
  if ($null -eq $j) { $j = New-Object PSObject }
  $changed = $false
  foreach ($k in @($Values.Keys)) {
    $p = $j.PSObject.Properties[[string]$k]
    if ($p) {
      if ($OnlyIfMissing) { continue }
      $p.Value = $Values[$k]
    } else {
      $j | Add-Member -NotePropertyName ([string]$k) -NotePropertyValue $Values[$k]
    }
    $changed = $true
  }
  if (-not $changed) { return $false }
  $json = ConvertTo-Json -InputObject $j -Depth 10
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $json.ToCharArray()) {
    if ([int]$ch -gt 126) { [void]$sb.Append('\u' + ([int]$ch).ToString('x4')) } else { [void]$sb.Append($ch) }
  }
  $folder = Split-Path -Parent $ManagementSettingsFile
  if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
  $temp = $ManagementSettingsFile + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  try {
    Write-FileDurable $temp $sb.ToString()
    Move-FileReplace $temp $ManagementSettingsFile
  } finally {
    if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
  }
  $script:LanguageCache = $null   # apply a language change right away
  return $true
}

function Test-PanelRunning {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($PanelMutexName, [ref]$m)) { $m.Dispose(); return $true }
  } catch [System.UnauthorizedAccessException] { return $true }
  return $false
}

function Test-HostRunning {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($HostMutexName, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

function Test-UpdateRunning {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($UpdateMutexName, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

# Is a restore from backup (restore.ps1) running? While it runs the server is not started and no update is done.
function Test-MaintenanceRunning {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($MaintenanceMutexName, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

# Is auto-update.ps1 running (checking, updating, or about to start the server)? Kept apart from Test-UpdateRunning on purpose:
# server-host.ps1 refuses to start during an update, but auto-update.ps1 itself starts the host while it holds this lock.
function Test-AutoUpdateRunning {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($AutoUpdateMutexName, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

# Is app-update.ps1 installing a new version of this app ("Update now" in the panel)? It runs setup.ps1 over the app files, so
# the server, an update and a restore must not start meanwhile.
function Test-AppUpdateRunning {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($AppUpdateMutexName, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

# Newest Windows Bedrock Dedicated Server on Mojang's download links API ($Url: the API address; update.ps1 and auto-update.ps1
# each keep it). Only an https address on www.minecraft.net named bedrock-server-<version>.zip is accepted; preview builds have
# their own download type and are never used. Returns @{ Url; Version }; throws on any problem (offline included).
function Get-LatestBedrockServer([string]$Url, [string]$UserAgent, [int]$TimeoutSec = 30) {
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
  $list = Invoke-RestMethod -Uri $Url -UserAgent $UserAgent -TimeoutSec $TimeoutSec
  $address = @($list.result.links | Where-Object { $_.downloadType -eq 'serverBedrockWindows' } | ForEach-Object { [string]$_.downloadUrl })[0]
  if (-not $address) { throw (Get-LocalizedText 'Windows sunucusunun indirme adresi bulunamadı.' 'Could not find the download address of the Windows server.') }
  $u = [Uri]$address
  if ($u.Scheme -ne 'https' -or $u.Host -ne 'www.minecraft.net') { throw ((Get-LocalizedText 'Beklenmeyen indirme adresi: ' 'Unexpected download address: ') + $address) }
  $m = [regex]::Match($u.AbsolutePath, '/bedrock-server-(\d+(?:\.\d+){1,3})\.zip$')
  if (-not $m.Success) { throw ((Get-LocalizedText 'İndirme adresinden sürüm okunamadı: ' 'Could not read the version from the download address: ') + $address) }
  return [pscustomobject]@{ Url = $address; Version = $m.Groups[1].Value }
}

# This installation's server processes of the current edition (full path equal to $ServerExe: bedrock_server.exe, or the
# Java runtime's java.exe inside the install folder; case-insensitive).
function Get-ServerProcesses {
  @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($ServerExe)) -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -ieq $ServerExe })
}

# This installation's server processes of the OTHER edition (the Java server's java.exe while the Bedrock server is the current
# edition, and the other way round). Both editions can use port 19132 (Bedrock, and Java with Geyser), so the host never starts
# while one of them runs.
function Get-OtherEditionProcesses {
  $other = $JavaExe
  if ($Edition -ceq 'java') { $other = Join-Path $BedrockDir 'bedrock_server.exe' }
  @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($other)) -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -ieq $other })
}

# This installation's playitd processes (full path equal to $PlayitExe; case-insensitive).
function Get-PlayitProcesses {
  @(Get-Process -Name 'playitd' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -ieq $PlayitExe })
}

function Write-CommandFile([string]$command) {
  Initialize-Folders
  $name = (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6)
  $temp = Join-Path $CommandsDir ($name + '.tmp')
  [IO.File]::WriteAllText($temp, $command, (New-Object Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $temp -Destination (Join-Path $CommandsDir ($name + '.cmd.txt'))
}

# Is a stop command (__STOP__) waiting in app\commands? The host reads commands only while the server runs: one written while it
# backs up after the server stopped is never read, but it still means "stay stopped" (an idle restart to update is not done).
function Test-StopCommandPending {
  foreach ($f in @(Get-ChildItem -LiteralPath $CommandsDir -File -Filter '*.cmd.txt' -ErrorAction SilentlyContinue)) {
    try { if ([IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) -match '(?m)^\s*__STOP__') { return $true } } catch { }
  }
  return $false
}

# Map cache folder name of a world: the first 12 hex digits (lower case) of SHA-1 over the world folder name in UTF-8
# (the same rule as the panel's MinimapWorldKey), so names with spaces or non-ASCII letters never appear in a path.
function Get-MinimapWorldKey([string]$world) {
  $sha = [Security.Cryptography.SHA1]::Create()
  try { $h = $sha.ComputeHash((New-Object Text.UTF8Encoding($false)).GetBytes($world)) } finally { $sha.Dispose() }
  return (-join ($h[0..5] | ForEach-Object { $_.ToString('x2') }))
}

# Map folder name of a world: Get-MinimapWorldKey of its name, of "java:" + its name for the Java server's worlds (':' is never part of
# a folder name, so a Bedrock and a Java world of the same name never share a map; the panel's PanelWorker.DirKey).
function Get-MinimapDirKey([string]$world, [bool]$java) {
  if ($java) { return (Get-MinimapWorldKey ('java:' + $world)) }
  return (Get-MinimapWorldKey $world)
}

# Escapes text to go inside a JSON string (without the surrounding quotes). Non-ASCII characters become
# \uXXXX, so tellraw texts sent to the game and restore.ps1's result line survive whatever code
# page they are read with.
function ConvertTo-JsonEscaped([string]$s) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $s.ToCharArray()) {
    $c = [int]$ch
    if ($c -eq 34) { [void]$sb.Append('\"') }
    elseif ($c -eq 92) { [void]$sb.Append('\\') }
    elseif ($c -lt 32 -or $c -gt 126) { [void]$sb.Append('\u' + $c.ToString('x4')) }
    else { [void]$sb.Append($ch) }
  }
  $sb.ToString()
}

# Plan whose lid action was changed: status.json LidPlan (if the High performance plan does not exist on this computer, the
# active plan is used and written there); if missing or unreadable, High performance (older status.json files).
function Get-LidPlan($status) {
  $g = [Guid]::Empty
  if ($status -and [Guid]::TryParse([string]$status.LidPlan, [ref]$g)) { return $g }
  return $PlanHighPerformance
}

# Restores the previous power plan and lid setting (status.json PreviousPlan / PreviousLidAc / LidPlan). The ChangePowerPlan
# setting is not checked: a change made earlier is always undone. Returns: lines to show to the user.
# $counter (optional hashtable): $counter.ErrorCount = number of settings that could not be restored.
function Restore-PowerSettings($status, $counter = $null) {
  Initialize-PowerApi
  $result = New-Object System.Collections.Generic.List[string]
  $errorCount = 0
  $lidPlan = Get-LidPlan $status
  $planUnchanged = $false   # High performance did not exist: the plan was never changed, only that plan's lid setting
  if ($lidPlan -ne $PlanHighPerformance -and $status.PreviousPlan) {
    try { $planUnchanged = ([Guid][string]$status.PreviousPlan) -eq $lidPlan } catch { }
  }
  if ($null -ne $status.PreviousLidAc) {
    try {
      [MinecraftServerPanel.PowerApi]::WriteAcValue($lidPlan, $SubgroupButtons, $LidActionSetting, [uint32]$status.PreviousLidAc)
      # A value written to the active plan only takes effect when the plan is selected again.
      if ($lidPlan -ne $PlanHighPerformance) {
        try { if ([MinecraftServerPanel.PowerApi]::ActivePlan() -eq $lidPlan) { [MinecraftServerPanel.PowerApi]::SetActivePlan($lidPlan) } } catch { }
      }
      $result.Add((Get-LocalizedText 'Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).' 'Lid setting restored (closing the lid while plugged in will put the computer to sleep again).'))
    } catch { $errorCount++; $result.Add((Get-LocalizedText 'WARNING: kapak ayarı geri alınamadı: ' 'WARNING: could not restore the lid setting: ') + $_.Exception.Message) }
  }
  if ($status.PreviousPlan -and -not $planUnchanged) {
    try {
      [MinecraftServerPanel.PowerApi]::SetActivePlan([Guid]$status.PreviousPlan)
      $result.Add((Get-LocalizedText 'Güç planı eski haline döndü: ' 'Power plan restored: ') + (Get-PowerPlanName $status.PreviousPlan) + '.')
    } catch { $errorCount++; $result.Add((Get-LocalizedText 'WARNING: güç planı geri alınamadı: ' 'WARNING: could not restore the power plan: ') + $_.Exception.Message) }
  }
  if ($counter -is [hashtable]) { $counter.ErrorCount = $errorCount }
  return , $result
}

# Backs up the worlds and the settings files of the current edition; the newest $BackupCount backups are kept. -Keep <zip name>: that backup
# (e.g. the one being restored) is not deleted even if its turn comes; until the next backup one more than the limit may remain (Kept is set).
# -WorldsSource: the folder whose contents go into the zip's worlds/ ($WorldsDir if not given; live-backup.ps1 gives its staging copy).
# -Kind: 'stop' (the default: a stop, an update or a restore; the zip is exactly as before), 'running' (made while the server runs) or
# 'crash' (made after the server stopped unexpectedly). A running or crash backup gets a backup-info.json entry {Kind, Edition, Time};
# of those only the newest $RunningBackupKeep are kept (found through that entry), inside the cap of $BackupCount, so they never push
# the stop backups out. 'running' is zipped with CompressionLevel Fastest to keep the CPU load low while the server runs.
# -NoTempCleanup: leftover backup_*.zip.tmp files are left alone (live-backup.ps1; the next stop backup removes them).
function New-Backup([string]$Keep, [string]$WorldsSource, [string]$Kind = 'stop', [switch]$NoTempCleanup) {
  if ($BackupKinds -cnotcontains $Kind) { throw ('New-Backup: unknown kind ' + $Kind) }
  if (-not $WorldsSource) { $WorldsSource = $WorldsDir }
  Initialize-Folders
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  if (-not $NoTempCleanup) { Get-ChildItem -LiteralPath $BackupsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'backup_*.zip.tmp' } | Remove-Item -Force -ErrorAction SilentlyContinue }
  $level = [IO.Compression.CompressionLevel]::Optimal
  if ($Kind -ceq 'running') { $level = [IO.Compression.CompressionLevel]::Fastest }
  # Backup names have one-second resolution (other code expects exactly this form): a backup made in the same second as
  # the previous one (e.g. a shutdown backup right before an update's backup) waits for the next second instead of failing.
  $target = Join-Path $BackupsDir ('backup_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.zip')
  for ($i = 0; $i -lt 30 -and [IO.File]::Exists($target); $i++) {
    Start-Sleep -Milliseconds 100
    $target = Join-Path $BackupsDir ('backup_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.zip')
  }
  $temp = $target + '.tmp'
  $count = 0
  $zip = [IO.Compression.ZipFile]::Open($temp, [IO.Compression.ZipArchiveMode]::Create)
  try {
    $worlds = $WorldsSource.TrimEnd('\')
    if (Test-Path -LiteralPath $worlds) {
      foreach ($f in @(Get-ChildItem -LiteralPath $worlds -Recurse -File -Force)) {
        $inner = 'worlds/' + $f.FullName.Substring($worlds.Length + 1).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $inner, $level)
        $count++
      }
    }
    if ($Kind -cne 'stop') {
      $info = '{"Kind":"' + $Kind + '","Edition":"' + $Edition + '","Time":"' + (Get-Date).ToString('s') + '"}'
      $w = New-Object IO.StreamWriter(($zip.CreateEntry('backup-info.json', $level)).Open(), (New-Object Text.UTF8Encoding($false)))
      try { $w.Write($info) } finally { $w.Dispose() }
    }
    $names = @('server.properties', 'allowlist.json', 'permissions.json')
    if ($Edition -ceq 'java') {
      # Java (Paper): the settings files next to paper.jar and the Paper settings in config\*.yml.
      $names = @('server.properties', 'whitelist.json', 'ops.json', 'banned-players.json', 'banned-ips.json', 'bukkit.yml', 'spigot.yml')
      foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $ServerDir 'config') -File -Filter '*.yml' -ErrorAction SilentlyContinue)) { $names += 'config/' + $f.Name }
    }
    foreach ($n in $names) {
      $f = Join-Path $ServerDir $n.Replace('/', '\')
      if (Test-Path -LiteralPath $f) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f, $n, $level); $count++ }
    }
  } finally { $zip.Dispose() }
  Move-Item -LiteralPath $temp -Destination $target
  $deleted = @()
  $kept = $null
  if ($Kind -cne 'stop') {
    # Running and crash backups beyond the newest $RunningBackupKeep (the new one included) go first.
    $own = 0
    foreach ($old in @(Get-ChildItem -LiteralPath $BackupsDir -File | Where-Object { $_.Name -like 'backup_*.zip' } | Sort-Object Name -Descending)) {
      if ((Get-BackupKind $old.FullName) -ceq 'stop') { continue }
      $own++
      if ($own -le $RunningBackupKeep) { continue }
      if ($Keep -and $old.Name -ieq $Keep) { $kept = $old.Name; continue }
      Remove-Item -LiteralPath $old.FullName -Force; $deleted += $old.Name
    }
  }
  $all = @(Get-ChildItem -LiteralPath $BackupsDir -File | Where-Object { $_.Name -like 'backup_*.zip' } | Sort-Object Name -Descending)
  $capped = 0
  if ($all.Count -gt $BackupCount) {
    foreach ($old in $all[$BackupCount..($all.Count - 1)]) {
      if ($Keep -and $old.Name -ieq $Keep) { $kept = $old.Name; continue }
      Remove-Item -LiteralPath $old.FullName -Force; $deleted += $old.Name; $capped++
    }
  }
  [pscustomobject]@{
    Path     = $target
    MB      = [math]::Round((Get-Item -LiteralPath $target).Length / 1MB, 1)
    File   = $count
    Deleted = $deleted
    Kept = $kept
    Total  = $all.Count - $capped
    Kind = $Kind
  }
}

# Kind of a backup zip: 'running' or 'crash' from its backup-info.json entry; 'stop' for every other backup (stop, update and restore
# backups have no such entry) and for a zip that cannot be read. Reads only the table of contents and that small entry.
function Get-BackupKind([string]$Path) {
  $kind = 'stop'
  try {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
      $e = $z.GetEntry('backup-info.json')
      if ($e -and $e.Length -le 65536) {
        $r = New-Object IO.StreamReader($e.Open(), [Text.Encoding]::UTF8)
        try { $j = ConvertFrom-Json -InputObject $r.ReadToEnd() } finally { $r.Dispose() }
        $k = [string]$j.Kind
        if ($k -ceq 'running' -or $k -ceq 'crash') { $kind = $k }
      }
    } finally { $z.Dispose() }
  } catch { }
  return $kind
}

# Total size in bytes of the files below a folder (0 if it does not exist); never throws.
function Get-FolderBytes([string]$Path) {
  try {
    if (-not [IO.Directory]::Exists($Path)) { return [long]0 }
    $sum = [long]0
    foreach ($f in (New-Object IO.DirectoryInfo $Path).EnumerateFiles('*', [IO.SearchOption]::AllDirectories)) { $sum += $f.Length }
    return $sum
  } catch { return [long]0 }
}

# Is there room for a backup while the server runs? The drive of $Folder needs twice the world's size (the staging copy and the zip)
# plus $Spare free. $null if there is, otherwise the reason to show.
function Get-LiveBackupSpaceProblem([long]$WorldBytes, [string]$Folder, [long]$Spare = $LiveBackupSpareBytes) {
  $free = $null
  try { $d = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Folder))); if ($d.IsReady) { $free = [long]$d.AvailableFreeSpace } } catch { }
  if ($null -eq $free) { return (Get-LocalizedText 'Diskteki boş yer okunamadı.' 'Could not read the free disk space.') }
  $needed = $WorldBytes * 2 + $Spare
  if ($free -ge $needed) { return $null }
  return ((Get-LocalizedText 'Diskte yeterli boş yer yok ({0} MB gerekli, {1} MB boş).' 'Not enough free disk space ({0} MB needed, {1} MB free).') -f [math]::Ceiling($needed / 1MB), [math]::Floor($free / 1MB))
}

# Name of a backup made by New-Backup (backup_yyyy-MM-dd_HH-mm-ss.zip): only files with exactly this name are ever deleted from the second folder.
$BackupFilePattern = '^backup_[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}\.zip$'

# Copies a backup made by New-Backup to one backup folder (a BackupFolders entry) and keeps the newest $BackupCount backups there too.
# Never throws and never waits for a missing drive: if the drive or folder is not there right now (USB drive unplugged, OneDrive
# folder removed), Status = 'unavailable' and nothing is written; on any other problem Status = 'error'. The copy is written as
# <name>.tmp, checked (size and SHA-256 equal to the local backup) and only then renamed; only files whose name matches
# $BackupFilePattern (and our own leftover .tmp files) are ever deleted there. Each server's backups go to its own subfolder there,
# Bedrock\ or Java\ (created when needed), so the two servers' copies and their retention stay apart. Copies made before 3.4.2
# (Bedrock ones directly in the folder) are left where they are.
function Copy-BackupToFolder([string]$BackupPath, [string]$Folder) {
  $r = [pscustomobject]@{ Status = 'off'; Folder = $null; File = $null; Message = $null; Deleted = @() }
  try {
    if (-not $Folder) { return $r }
    $folder = $Folder
    $r.Folder = $folder
    $name = [IO.Path]::GetFileName($BackupPath)
    if ($name -notmatch $BackupFilePattern -or -not [IO.File]::Exists($BackupPath)) { throw ((Get-LocalizedText 'Yedek dosyası bulunamadı: ' 'Backup file not found: ') + $BackupPath) }
    $drive = New-Object IO.DriveInfo ($folder.Substring(0, 1))
    if (-not $drive.IsReady -or -not [IO.Directory]::Exists($folder)) {
      $r.Status = 'unavailable'
      $r.Message = (Get-LocalizedText 'Yedek klasörüne ulaşılamadı (sürücü takılı değil ya da klasör yok): {0}' 'The backup folder is not available (drive not connected or folder missing): {0}') -f $folder
      return $r
    }
    $folder = Join-Path $folder $(if ($Edition -ceq 'java') { 'Java' } else { 'Bedrock' })
    [void][IO.Directory]::CreateDirectory($folder)
    $r.Folder = $folder
    $size = (New-Object IO.FileInfo $BackupPath).Length
    if ($drive.AvailableFreeSpace -lt ($size + 1MB)) { throw ((Get-LocalizedText 'Yedek klasöründe yeterli boş yer yok.' 'Not enough free space in the backup folder.')) }
    foreach ($old in @([IO.Directory]::GetFiles($folder, 'backup_*.zip.tmp'))) {
      if ([IO.Path]::GetFileName($old) -match ($BackupFilePattern.TrimEnd('$') + '\.tmp$')) { try { [IO.File]::Delete($old) } catch { } }
    }
    $target = Join-Path $folder $name
    $temp = $target + '.tmp'
    try {
      [IO.File]::Copy($BackupPath, $temp, $true)
      $copied = (New-Object IO.FileInfo $temp).Length
      $same = $copied -eq $size -and (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $BackupPath -Algorithm SHA256).Hash
      if (-not $same) { throw (Get-LocalizedText 'Kopya doğrulanamadı (boyut ya da SHA-256 farklı).' 'The copy could not be verified (size or SHA-256 differs).') }
      if ([IO.File]::Exists($target)) { [IO.File]::Delete($target) }
      [IO.File]::Move($temp, $target)
    } finally {
      if ([IO.File]::Exists($temp)) { try { [IO.File]::Delete($temp) } catch { } }
    }
    $r.File = $target
    $all = @([IO.Directory]::GetFiles($folder, 'backup_*.zip') | ForEach-Object { [IO.Path]::GetFileName($_) } | Where-Object { $_ -match $BackupFilePattern } | Sort-Object -Descending)
    if ($all.Count -gt $BackupCount) {
      foreach ($old in $all[$BackupCount..($all.Count - 1)]) {
        if ($old -ieq $name) { continue }
        try { [IO.File]::Delete((Join-Path $folder $old)); $r.Deleted += $old } catch { }
      }
    }
    $r.Status = 'ok'
  } catch {
    $r.Status = 'error'
    $r.Message = (Get-LocalizedText 'Yedek klasörüne kopyalanamadı: ' 'Could not copy to the backup folder: ') + $_.Exception.Message
  }
  return $r
}

# Copies a backup to every folder of the BackupFolders setting, one after the other: an unavailable or failing folder never stops
# the others. One result per folder (nothing when the setting is empty).
function Copy-BackupToFolders([string]$BackupPath) {
  $list = @()
  try { $list = @((Get-ManagementSettings).BackupFolders) } catch { }
  $results = @()
  foreach ($f in $list) { $results += Copy-BackupToFolder $BackupPath ([string]$f) }
  return $results   # callers wrap it in @()
}

# Starts the cloud upload worker (ServerPanel.exe --cloud-worker) in the background and returns at once: the stop never waits for
# the internet. The worker uploads the newest backup to the signed-in accounts, pauses while a server runs and never keeps the
# computer awake. $false if the panel program is missing or could not be started.
function Start-CloudWorker {
  $exe = Join-Path $AppDir 'ServerPanel.exe'
  if (-not [IO.File]::Exists($exe)) { return $false }
  $psi = New-Object System.Diagnostics.ProcessStartInfo($exe, ('--cloud-worker --app "' + $AppDir + '" --data "' + $CloudDataDir + '"'))
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  $p = [System.Diagnostics.Process]::Start($psi)
  if ($p) { $p.Dispose(); return $true }
  return $false
}

# 3.1 name: the copy to the first backup folder (Status 'off' when there is none).
function Copy-BackupToSecondFolder([string]$BackupPath) {
  $folder = ''
  try { $folder = [string](Get-ManagementSettings).SecondBackupFolder } catch { }
  return (Copy-BackupToFolder $BackupPath $folder)
}

function Remove-OldLogs {
  $all = @(Get-ChildItem -LiteralPath $LogsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'server_*.log' } | Sort-Object Name -Descending)
  if ($all.Count -gt $LogCount) {
    $all[$LogCount..($all.Count - 1)] | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
  }
}

function Get-LocalIPs {
  # IPv4 addresses of up adapters that have a default network (an IPv4 gateway).
  # Read with .NET; Get-NetIPConfiguration is not used because its first call takes ~8 s.
  try {
    @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
      Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -ne 'Loopback' } |
      ForEach-Object {
        $property = $_.GetIPProperties()
        $gateway = @($property.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
        if ($gateway.Count -gt 0) {
          $property.UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.Address.ToString() }
        }
      })
  } catch { @() }
}

function Write-ColoredLine([string]$s) {
  $color = 'Gray'
  if ($s -like '`[Yönetim*' -or $s -like '`[Manager *') { $color = 'Cyan' }   # lines of the management process (both languages)
  elseif ($s -match '\bERROR\b|\bHATA\b') { $color = 'Red' }
  elseif ($s -match '\bWARN') { $color = 'Yellow' }
  elseif ($s -match 'Player connected|Server started') { $color = 'Green' }
  elseif ($s -match 'Player disconnected') { $color = 'DarkYellow' }
  Write-Host $s -ForegroundColor $color
}

function Open-Log([string]$path, [bool]$fromEnd) {
  $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
  if ($fromEnd) { [void]$fs.Seek(0, [IO.SeekOrigin]::End) }
  New-Object IO.StreamReader($fs, (New-Object Text.UTF8Encoding($false)))
}

function Show-NewLogLines($reader) {
  if (-not $reader) { return }
  $s = $reader.ReadLine()
  while ($null -ne $s) { Write-ColoredLine $s; $s = $reader.ReadLine() }
}

function Wait-WindowClose([int]$seconds = 30) {
  Write-Host ''
  Write-Host ((Get-LocalizedText 'Bu pencere {0} saniye sonra kapanacak (hemen kapatmak için bir tuşa basın).' 'This window will close in {0} seconds (press any key to close it now).') -f $seconds) -ForegroundColor DarkGray
  $end = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $end) {
    try { if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); break } } catch { }
    Start-Sleep -Milliseconds 200
  }
}

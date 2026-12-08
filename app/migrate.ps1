# Minecraft Server Panel 3.0 - one-time migration of a 2.x installation to the 3.0 layout.
#
# Dot-sourced by setup.ps1: only constants and functions are defined, nothing runs on load (so it can be tested on its own).
#   <root>\bedrock_server.exe, worlds\, server.properties, ... -> <root>\bedrock\<same names>
#   <root>\yedekler\yedek_<ts>.zip                             -> <root>\bedrock\backups\backup_<ts>.zip
#   <root>\_yonetim\<runtime data>                             -> <root>\app\<new names> (JSON keys and values converted)
#   <root>\_yonetim (what is left: the 2.x app code)           -> <root>\app\migration\v2-app (kept; the user may delete it)
#   %LOCALAPPDATA%\MCSunucuPaneli                              -> %LOCALAPPDATA%\MinecraftServerPanel (playit.toml untouched)
# Every step is a rename/move inside the same folder tree (no copies of worlds or backups). A converted JSON file is written
# under its new name and the 2.x original is moved to app\migration\v2-data (or ...\MinecraftServerPanel\migration-v2), so
# nothing is deleted. The steps are recorded in <root>\app\migration\journal.json (before the first step, before every move
# and after every step), so an interrupted migration can be resumed or rolled back on the next setup run. A rollback moves
# everything back, deletes what the migration wrote and removes the journal: the exact 2.x state.
# Firewall rules, shortcuts and the running-process checks around it are done by setup.ps1 (with the helpers below).

$MigrationLegacyAppName      = '_yonetim'
$MigrationLegacyBackupsName  = 'yedekler'
$MigrationLegacyDataName     = 'MCSunucuPaneli'          # %LOCALAPPDATA%\MCSunucuPaneli (2.x)
$MigrationNewDataName        = 'MinecraftServerPanel'      # %LOCALAPPDATA%\MinecraftServerPanel (3.0)
$MigrationLegacyFirewallGroup = 'Minecraft Sunucu Paneli'
$MigrationLegacyStartupName  = 'Sunucu Paneli (telefon).lnk'
$MigrationStartupName        = 'Minecraft Server Panel (phone).lnk'
$MigrationHashLimit          = 4MB                       # moved files up to this size are also compared by SHA-256
$MigrationPathLimit          = 259                       # longest full file path allowed after a move
# Test isolation (MSP_TEST_MUTEX_SUFFIX, set only by tests\run-tests.ps1): a value of 1-16 characters [A-Za-z0-9-] is appended as
# '.<value>' to every mutex name so that a test run never sees the locks of a real install; any other value is ignored. Same rule
# as app\common.ps1, setup.ps1 and app\src\MutexNames.cs.
function Get-MigrationMutexSuffix([string]$Value = $env:MSP_TEST_MUTEX_SUFFIX) {
  if ($Value -cmatch '^[A-Za-z0-9-]{1,16}\z') { return '.' + $Value }
  return ''
}
$MigrationMutexSuffix = Get-MigrationMutexSuffix
$MigrationLegacyMutexes = [ordered]@{
  Host = 'Local\MCBedrockSunucuHost' + $MigrationMutexSuffix; Update = 'Local\MCBedrockSunucuGuncelleme' + $MigrationMutexSuffix
  Restore = 'Local\MCBedrockSunucuBakim' + $MigrationMutexSuffix; Internet = 'Local\MCBedrockSunucuInternet' + $MigrationMutexSuffix
  Panel = 'Local\MCBedrockSunucuPaneli' + $MigrationMutexSuffix
}
# Bedrock Dedicated Server items at the 2.x root (the BDS set of the 2.x .gitignore). Other root files with these
# extensions are BDS files too; anything else is left where it is and reported.
$MigrationBdsFiles = @('bedrock_server.exe', 'bedrock_server_how_to.html', 'release-notes.txt', 'server.properties', 'allowlist.json',
                       'whitelist.json', 'permissions.json', 'packetlimitconfig.json', 'profanity_filter.wlist', 'packet-statistics.txt',
                       'valid_known_packs.json')
$MigrationBdsFolders = @('worlds', 'behavior_packs', 'resource_packs', 'development_behavior_packs', 'development_resource_packs',
                         'development_skin_packs', 'world_templates', 'config', 'definitions', 'data', 'premium_cache', 'treatments', 'minecraftpe')
$MigrationBdsExtensions = @('.exe', '.dll', '.pdb', '.json', '.txt', '.html', '.properties', '.wlist', '.log')
$MigrationKeptNames = @('app', 'bedrock', 'java', '.git', '.gitignore', '.gitattributes', 'LICENSE', 'desktop.ini', 'Thumbs.db')

$script:MigrationLocalAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
if (-not $script:MigrationLocalAppData) { $script:MigrationLocalAppData = $env:LOCALAPPDATA }
# For tests only: called as & $hook <op> 'before'|'after' around every step (a throw there stops the migration at that point).
$script:MigrationStepHook = $null

# Text in the setup language (setup.ps1 defines Get-SetupText; this fallback is for running this file on its own).
if (-not (Get-Command Get-SetupText -CommandType Function -ErrorAction SilentlyContinue)) {
  function Get-SetupText([string]$tr, [string]$en) { if ($script:SetupLanguage -ceq 'en') { return $en }; return $tr }
}

# ---------------------------------------------------------------- Paths and state

function Join-MigrationPath([string]$a, [string]$b) { [IO.Path]::Combine($a, $b) }

function Test-MigrationPathUnder([string]$path, [string]$parent) {
  if (-not $path -or -not $parent) { return $false }
  $u = $parent.TrimEnd('\')
  if ([string]::Equals($path.TrimEnd('\'), $u, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  return $path.StartsWith($u + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Get-MigrationPaths([string]$root, [string]$localAppData) {
  if (-not $localAppData) { $localAppData = $script:MigrationLocalAppData }
  $app = Join-MigrationPath $root 'app'
  $migration = Join-MigrationPath $app 'migration'
  $bedrock = Join-MigrationPath $root 'bedrock'
  $ladNew = Join-MigrationPath $localAppData $MigrationNewDataName
  [pscustomobject]@{
    Root = $root; Old = (Join-MigrationPath $root $MigrationLegacyAppName); App = $app
    Bedrock = $bedrock; Backups = (Join-MigrationPath $bedrock 'backups'); OldBackups = (Join-MigrationPath $root $MigrationLegacyBackupsName)
    Migration = $migration; Journal = (Join-MigrationPath $migration 'journal.json')
    V2App = (Join-MigrationPath $migration 'v2-app'); V2Data = (Join-MigrationPath $migration 'v2-data')
    LocalAppData = $localAppData; LadOld = (Join-MigrationPath $localAppData $MigrationLegacyDataName); LadNew = $ladNew
    LadHold = (Join-MigrationPath $ladNew 'migration-v2')
  }
}

function Test-MigrationItem([string]$path) { [IO.File]::Exists($path) -or [IO.Directory]::Exists($path) }

# $true if the folder still has the 2.x layout (or part of it).
function Test-LegacyLayout([string]$root) {
  if (-not $root) { return $false }
  return ([IO.Directory]::Exists((Join-MigrationPath $root $MigrationLegacyAppName)) -or
          [IO.File]::Exists((Join-MigrationPath $root 'bedrock_server.exe')) -or
          [IO.Directory]::Exists((Join-MigrationPath $root $MigrationLegacyBackupsName)))
}

# 'none' | 'needed' (2.x layout) | 'interrupted' (a journal of an unfinished migration or rollback) | 'done' | 'corrupt'
function Get-MigrationState([string]$root) {
  $journalPath = Join-MigrationPath $root 'app\migration\journal.json'
  $journal = $null
  if ([IO.File]::Exists($journalPath)) {
    try { $journal = Read-MigrationJournal $journalPath } catch { return 'corrupt' }
    if (@('running', 'rollingBack', 'rollbackFailed') -contains [string]$journal['State']) { return 'interrupted' }
  }
  if (Test-LegacyLayout $root) { return 'needed' }
  if ($journal) { return 'done' }
  return 'none'
}

# ---------------------------------------------------------------- Small helpers

function New-MigrationSerializer {
  Add-Type -AssemblyName System.Web.Extensions
  $s = New-Object System.Web.Script.Serialization.JavaScriptSerializer
  $s.MaxJsonLength = [int]::MaxValue
  $s.RecursionLimit = 256
  return $s
}

function New-MigrationDictionary { New-Object 'System.Collections.Generic.Dictionary[string,object]' }

function New-OrdinalMap([string[]]$pairs) {
  $h = New-Object System.Collections.Hashtable ([StringComparer]::Ordinal)
  for ($i = 0; $i -lt $pairs.Count; $i += 2) { $h[$pairs[$i]] = $pairs[$i + 1] }
  return $h
}

function Test-MigrationDictionary($v) { $v -is [System.Collections.Generic.Dictionary[string, object]] }

function Read-MigrationJournal([string]$path) {
  $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
  $j = (New-MigrationSerializer).DeserializeObject($text)
  if (-not (Test-MigrationDictionary $j) -or -not $j.ContainsKey('Ops')) { throw 'journal.json has an unexpected format' }
  return $j
}

# Durable write: temp file with write-through, then replace.
function Write-MigrationFile([string]$path, [byte[]]$bytes) {
  $tmp = $path + '.migtmp'
  $fs = New-Object IO.FileStream($tmp, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None, 4096, [IO.FileOptions]::WriteThrough)
  try { $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
  if ([IO.File]::Exists($path)) {
    try { [IO.File]::Replace($tmp, $path, $null) } catch { [IO.File]::Delete($path); [IO.File]::Move($tmp, $path) }
  } else { [IO.File]::Move($tmp, $path) }
}

# Copy of a value with plain .NET dictionaries / arrays only. Function results stored in a dictionary are PSObject
# wrappers, which JavaScriptSerializer cannot serialize (it walks the wrapper's properties).
function ConvertTo-MigrationPlain($v) {
  if ($null -eq $v) { return $null }
  $v = $v.psobject.BaseObject
  if ($v -is [System.Collections.IDictionary]) {
    $n = New-MigrationDictionary
    foreach ($k in @($v.Keys)) {
      $x = ConvertTo-MigrationPlain $v[$k]
      if ($null -eq $x) { $n[[string]$k] = $null } else { $n[[string]$k] = $x.psobject.BaseObject }
    }
    return $n
  }
  if ($v -is [string]) { return $v }
  if ($v -is [System.Collections.IEnumerable]) {
    $l = New-Object System.Collections.Generic.List[object]
    foreach ($e in $v) {
      $x = ConvertTo-MigrationPlain $e
      if ($null -eq $x) { $l.Add($null) } else { $l.Add($x.psobject.BaseObject) }
    }
    return , $l.ToArray()
  }
  return $v
}

function Save-MigrationJournal($journal, [string]$path) {
  $journal['Updated'] = (Get-Date).ToString('s')
  $ser = New-MigrationSerializer
  # The steps store plain values (see Invoke-MigrationOp); the deep copy is only a fallback.
  try { $text = $ser.Serialize($journal) } catch { $text = $ser.Serialize((ConvertTo-MigrationPlain $journal)) }
  Write-MigrationFile $path ((New-Object Text.UTF8Encoding($false)).GetBytes($text))
}

function Get-MigrationHash([string]$path) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try {
    $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try { return [BitConverter]::ToString($sha.ComputeHash($fs)).Replace('-', '') } finally { $fs.Dispose() }
  } finally { $sha.Dispose() }
}

# File count, total size and (single small files only) SHA-256 of a file or a folder tree.
function Get-MigrationStats([string]$path, [bool]$noHash) {
  $d = New-MigrationDictionary
  if ([IO.File]::Exists($path)) {
    $len = (New-Object IO.FileInfo($path)).Length
    $d['Count'] = 1; $d['Bytes'] = $len
    $d['Hash'] = $null
    if (-not $noHash -and $len -le $MigrationHashLimit) { $d['Hash'] = Get-MigrationHash $path }
    return $d
  }
  $count = 0; $bytes = [long]0
  foreach ($f in [IO.Directory]::GetFiles($path, '*', [IO.SearchOption]::AllDirectories)) { $count++; $bytes += (New-Object IO.FileInfo($f)).Length }
  $d['Count'] = $count; $d['Bytes'] = $bytes; $d['Hash'] = $null
  return $d
}

function Test-MigrationStatsEqual($a, $b) {
  if ([long]$a['Count'] -ne [long]$b['Count'] -or [long]$a['Bytes'] -ne [long]$b['Bytes']) { return $false }
  if ($a['Hash'] -and $b['Hash'] -and [string]$a['Hash'] -cne [string]$b['Hash']) { return $false }
  return $true
}

# Rename/move on the same volume, retried 3 times (antivirus, Explorer preview...).
function Move-MigrationItem([string]$from, [string]$to) {
  for ($i = 0; ; $i++) {
    try {
      if ([IO.Directory]::Exists($from)) { [IO.Directory]::Move($from, $to) } else { [IO.File]::Move($from, $to) }
      return
    } catch {
      if ($i -ge 2) { throw }
      Start-Sleep -Milliseconds 500
    }
  }
}

# Free bytes on the drive of $path (a function so tests can replace it).
function Get-MigrationFreeSpace([string]$path) {
  (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($path))).AvailableFreeSpace
}

function Test-MigrationMutex([string]$name) {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($name, [ref]$m)) { $m.Dispose(); return $true }
    return $false
  } catch [System.UnauthorizedAccessException] { return $true }
}

function Get-MigrationProcesses([string]$name, [string]$path) {
  @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object {
      $p = $null
      try { $p = $_.Path } catch { }
      $p -and [string]::Equals($p.TrimEnd('\'), $path.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
    })
}

# ---------------------------------------------------------------- Running 2.x processes

# Texts (setup language) for everything of the 2.x installation that must be stopped by the user first. The 2.x panel is
# not in this list: it is stateless and setup closes it (Get-LegacyPanelExe).
function Get-LegacyRunningProblems([string]$root) {
  $result = New-Object System.Collections.Generic.List[string]
  $old = Join-MigrationPath $root $MigrationLegacyAppName
  if ((Test-MigrationMutex $MigrationLegacyMutexes.Host) -or @(Get-MigrationProcesses 'bedrock_server' (Join-MigrationPath $root 'bedrock_server.exe')).Count -gt 0) {
    $result.Add((Get-SetupText 'Minecraft sunucusu (2.x) çalışıyor. Önce masaüstündeki "Sunucuyu Kapat" kısayoluyla ya da panelden kapatın.' 'The Minecraft server (2.x) is running. Stop it first with the "Stop Server" shortcut on the desktop or from the panel.'))
  }
  $updateRunning = Test-MigrationMutex $MigrationLegacyMutexes.Update
  if (-not $updateRunning) {
    try {
      $u = Join-MigrationPath $old 'guncelleme.json'
      if ([IO.File]::Exists($u)) {
        $j = (New-MigrationSerializer).DeserializeObject([IO.File]::ReadAllText($u, [Text.Encoding]::UTF8))
        if ((Test-MigrationDictionary $j) -and [string]$j['Durum'] -ceq 'calisiyor' -and $j['Pid']) {
          if (Get-Process -Id ([int]$j['Pid']) -ErrorAction SilentlyContinue) { $updateRunning = $true }
        }
      }
    } catch { }
  }
  if ($updateRunning) { $result.Add((Get-SetupText 'Minecraft sunucusu (2.x) şu anda güncelleniyor. Güncelleme bitince kurulumu yeniden çalıştırın.' 'The Minecraft server (2.x) is being updated right now. Run setup again when the update has finished.')) }
  if (Test-MigrationMutex $MigrationLegacyMutexes.Restore) {
    $result.Add((Get-SetupText 'Şu anda bir yedek geri yükleniyor (2.x). Bitince kurulumu yeniden çalıştırın.' 'A backup is being restored right now (2.x). Run setup again when it has finished.'))
  }
  if ((Test-MigrationMutex $MigrationLegacyMutexes.Internet) -or @(Get-MigrationProcesses 'playitd' (Join-MigrationPath $old 'playit\playitd.exe')).Count -gt 0) {
    $result.Add((Get-SetupText 'İnternet paylaşımı (playit) çalışıyor. Önce sunucuyu kapatın ya da paneldeki internet işleminin bitmesini bekleyin.' 'Online play (playit) is running. Stop the server first or wait for the online play task in the panel to finish.'))
  }
  return $result.ToArray()
}

function Get-LegacyPanelExe([string]$root) { Join-MigrationPath $root ($MigrationLegacyAppName + '\SunucuPaneli.exe') }

# ---------------------------------------------------------------- JSON conversion (2.x keys and values -> 3.0)

$MigrationMaps = @{
  Settings       = New-OrdinalMap @('OtoKapanmaDakika', 'AutoShutdownMinutes', 'HosgeldinAcik', 'WelcomeEnabled', 'HosgeldinMetni', 'WelcomeText',
                                    'InternetAcik', 'InternetEnabled', 'TelefonErisimi', 'PhoneAccess', 'Dil', 'Language',
                                    'GucPlaniDegistir', 'ChangePowerPlan', 'PinOzet', 'PinHash')
  Status         = New-OrdinalMap @('SunucuPid', 'ServerPid', 'Durum', 'Status', 'Baslangic', 'Start', 'Hazir', 'Ready', 'Surum', 'Version',
                                    'Dunya', 'World', 'Oyuncular', 'Players', 'OyuncuDetay', 'PlayerDetails', 'OtoKapanmaDakika', 'AutoShutdownMinutes',
                                    'BosBaslangic', 'IdleSince', 'OncekiPlan', 'PreviousPlan', 'OncekiKapakAC', 'PreviousLidAc', 'KapakPlani', 'LidPlan')
  StatusValues   = New-OrdinalMap @('basliyor', 'starting', 'calisiyor', 'running', 'kapaniyor', 'stopping', 'yedekleniyor', 'backingUp', 'kapali', 'off')
  InternetStatus = New-OrdinalMap @('Durum', 'Status', 'Adres', 'Address', 'Mesaj', 'Message', 'WebSitesiBaglantisi', 'WebsiteLink')
  InternetValues = New-OrdinalMap @('kapali', 'off', 'baslatiliyor', 'connecting', 'acik', 'on', 'hata', 'error')
  PlayerDetail   = New-OrdinalMap @('Ad', 'Name', 'Giris', 'Joined')
  LastShutdown   = New-OrdinalMap @('Zaman', 'Time', 'CikisKodu', 'ExitCode', 'Zorla', 'Forced', 'Otomatik', 'Automatic', 'Yedek', 'Backup',
                                    'YedekMB', 'BackupMB', 'YedekSayisi', 'BackupCount', 'SilinenYedekler', 'DeletedBackups', 'Guc', 'Power', 'Hatalar', 'Errors')
  Player         = New-OrdinalMap @('Ad', 'Name', 'IlkGiris', 'FirstJoin', 'SonGiris', 'LastJoin', 'SonCikis', 'LastLeave',
                                    'ToplamDakika', 'TotalMinutes', 'OturumSayisi', 'SessionCount')
  Positions      = New-OrdinalMap @('Zaman', 'Time', 'Oyuncular', 'Players')
  Position       = New-OrdinalMap @('Ad', 'Name', 'Boyut', 'Dimension', 'Yon', 'Yaw')
  WorldSetting   = New-OrdinalMap @('mod', 'mode', 'zorluk', 'difficulty')
  Versions       = New-OrdinalMap @('sonKontrol', 'lastCheck', 'kararli', 'stable', 'onizleme', 'preview', 'gecmis', 'history')
  VersionEntry   = New-OrdinalMap @('surum', 'version', 'tur', 'type', 'ilkGorulme', 'firstSeen')
  VersionTypes   = New-OrdinalMap @('kararli', 'stable', 'onizleme', 'preview')
  Update         = New-OrdinalMap @('Durum', 'Status', 'Asama', 'Stage', 'Yuzde', 'Percent', 'Mesaj', 'Message', 'Eski', 'Old', 'Yeni', 'New',
                                    'Baslangic', 'Start', 'Bitis', 'End')
  UpdateValues   = New-OrdinalMap @('calisiyor', 'running', 'bitti', 'done', 'guncel', 'upToDate', 'hata', 'error')
  Internet       = New-OrdinalMap @('TunelId', 'TunnelId', 'SonAdres', 'LastAddress', 'SonAdresZamani', 'LastAddressTime', 'Reddedildi', 'Rejected',
                                    'RedMesaji', 'RejectionMessage', 'SonDeneme', 'LastAttempt', 'WebSitesiGerekli', 'WebsiteRequired')
  Setup          = New-OrdinalMap @('Islem', 'Operation', 'Asama', 'Stage', 'Adim', 'Step', 'Baglanti', 'ClaimUrl', 'Mesaj', 'Message', 'Zaman', 'Time')
  SetupOperation = New-OrdinalMap @('indir', 'download', 'bagla', 'link', 'sifirla', 'reset', 'tunel', 'tunnel')
  SetupStage     = New-OrdinalMap @('calisiyor', 'running', 'tamam', 'done', 'hata', 'error', 'iptal', 'cancel')
}
$MigrationLogPrefixes = @(@('sunucu_', 'server_'), @('guncelleme_', 'update_'), @('geri-yukleme_', 'restore_'))

# Same object with renamed keys (order and unknown keys kept; values untouched).
function Rename-MigrationKeys($obj, $map) {
  if (-not (Test-MigrationDictionary $obj)) { return , $obj }
  $n = New-MigrationDictionary
  foreach ($kv in $obj.GetEnumerator()) {
    $k = [string]$kv.Key
    if ($map.ContainsKey($k)) { $k = [string]$map[$k] }
    if (-not $n.ContainsKey($k)) { $n[$k] = $kv.Value }
  }
  return $n
}

function Convert-MigrationValue($value, $map) {
  if ($value -is [string] -and $map.ContainsKey($value)) { return [string]$map[$value] }
  return , $value
}

function Convert-LegacyLogName([string]$name) {
  foreach ($p in $MigrationLogPrefixes) {
    if ($name.StartsWith($p[0], [StringComparison]::OrdinalIgnoreCase) -and $name.EndsWith('.log', [StringComparison]::OrdinalIgnoreCase)) { return $p[1] + $name.Substring($p[0].Length) }
  }
  return $name
}

function Convert-LegacyBackupName([string]$name) {
  if ($name.StartsWith('yedek_', [StringComparison]::OrdinalIgnoreCase)) { return 'backup_' + $name.Substring(6) }
  return $name
}

# Absolute 2.x paths stored in status.json / last-shutdown.json -> the same files after the migration.
function Convert-LegacyPath([string]$path, $P) {
  if (-not $path) { return $path }
  $logs = (Join-MigrationPath $P.Old 'loglar') + '\'
  if ($path.StartsWith($logs, [StringComparison]::OrdinalIgnoreCase)) {
    $name = $path.Substring($logs.Length)
    if ($name.IndexOf('\') -lt 0) { $name = Convert-LegacyLogName $name }
    return (Join-MigrationPath (Join-MigrationPath $P.App 'logs') $name)
  }
  $backups = $P.OldBackups + '\'
  if ($path.StartsWith($backups, [StringComparison]::OrdinalIgnoreCase)) {
    $name = $path.Substring($backups.Length)
    if ($name.IndexOf('\') -lt 0) { $name = Convert-LegacyBackupName $name }
    return (Join-MigrationPath $P.Backups $name)
  }
  return $path
}

# Converts a parsed 2.x JSON value of the given kind to its 3.0 form.
function Convert-LegacyJson([string]$kind, $v, $P) {
  $M = $MigrationMaps
  switch ($kind) {
    'settings' { return (Rename-MigrationKeys $v $M.Settings) }
    'status' {
      $n = Rename-MigrationKeys $v $M.Status
      if (Test-MigrationDictionary $n) {
        if ($n.ContainsKey('Status')) { $n['Status'] = Convert-MigrationValue $n['Status'] $M.StatusValues }
        if ($n['Log'] -is [string]) { $n['Log'] = Convert-LegacyPath $n['Log'] $P }
        if (Test-MigrationDictionary $n['Internet']) {
          $i = Rename-MigrationKeys $n['Internet'] $M.InternetStatus
          if ($i.ContainsKey('Status')) { $i['Status'] = Convert-MigrationValue $i['Status'] $M.InternetValues }
          $n['Internet'] = $i
        }
        if ($n['PlayerDetails'] -is [object[]]) { $n['PlayerDetails'] = @(foreach ($x in $n['PlayerDetails']) { Rename-MigrationKeys $x $M.PlayerDetail }) }
      }
      return $n
    }
    'lastShutdown' {
      $n = Rename-MigrationKeys $v $M.LastShutdown
      if (Test-MigrationDictionary $n) {
        if ($n['Backup'] -is [string]) { $n['Backup'] = Convert-LegacyPath $n['Backup'] $P }
        if ($n['DeletedBackups'] -is [object[]]) { $n['DeletedBackups'] = @(foreach ($x in $n['DeletedBackups']) { if ($x -is [string]) { Convert-LegacyBackupName $x } else { , $x } }) }
      }
      return $n
    }
    'players' {
      if ($v -is [object[]]) { return , @(foreach ($x in $v) { Rename-MigrationKeys $x $M.Player }) }
      return (Rename-MigrationKeys $v $M.Player)
    }
    'positions' {
      $n = Rename-MigrationKeys $v $M.Positions
      if ((Test-MigrationDictionary $n) -and $n['Players'] -is [object[]]) { $n['Players'] = @(foreach ($x in $n['Players']) { Rename-MigrationKeys $x $M.Position }) }
      return $n
    }
    'worldSettings' {
      if (-not (Test-MigrationDictionary $v)) { return , $v }
      $n = New-MigrationDictionary
      foreach ($kv in $v.GetEnumerator()) { $n[[string]$kv.Key] = Rename-MigrationKeys $kv.Value $M.WorldSetting }
      return $n
    }
    'versions' {
      $n = Rename-MigrationKeys $v $M.Versions
      if ((Test-MigrationDictionary $n) -and $n['history'] -is [object[]]) {
        $n['history'] = @(foreach ($x in $n['history']) {
            $e = Rename-MigrationKeys $x $M.VersionEntry
            if (Test-MigrationDictionary $e) { if ($e.ContainsKey('type')) { $e['type'] = Convert-MigrationValue $e['type'] $M.VersionTypes } }
            $e
          })
      }
      return $n
    }
    'update' {
      $n = Rename-MigrationKeys $v $M.Update
      if ((Test-MigrationDictionary $n) -and $n.ContainsKey('Status')) { $n['Status'] = Convert-MigrationValue $n['Status'] $M.UpdateValues }
      return $n
    }
    'internet' { return (Rename-MigrationKeys $v $M.Internet) }
    'setup' {
      $n = Rename-MigrationKeys $v $M.Setup
      if (Test-MigrationDictionary $n) {
        if ($n.ContainsKey('Operation')) { $n['Operation'] = Convert-MigrationValue $n['Operation'] $M.SetupOperation }
        if ($n.ContainsKey('Stage')) { $n['Stage'] = Convert-MigrationValue $n['Stage'] $M.SetupStage }
      }
      return $n
    }
  }
  throw ('unknown JSON kind: ' + $kind)
}

# Reads and converts a 2.x JSON file. Returns the new UTF-8 text, or $null if the file is empty or cannot be parsed.
function Get-ConvertedJsonText([string]$path, [string]$kind, $P) {
  try {
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $ser = New-MigrationSerializer
    $v = $ser.DeserializeObject($text)
    if ($null -eq $v) { return $null }
    $n = Convert-LegacyJson $kind $v $P
    return $ser.Serialize((ConvertTo-MigrationPlain $n))
  } catch { return $null }
}

# ---------------------------------------------------------------- Plan and pre-flight checks

function New-MigrationOp([string]$op, [hashtable]$values) {
  $d = New-MigrationDictionary
  $d['Op'] = $op
  foreach ($k in $values.Keys) { $d[$k] = $values[$k] }
  $d['Done'] = $false
  return $d
}

function Add-MigrationSummary($plan, [string]$tr, [string]$en) { $plan.SummaryTr.Add($tr); $plan.SummaryEn.Add($en) }

# Builds the list of steps for the 2.x installation in $root and runs the pre-flight checks (nothing is changed).
# Returns: Paths, Ops, Problems (texts; any problem = do not migrate), Notes (texts), SummaryTr/SummaryEn, Left (names),
#          PhoneAccess (2.x TelefonErisimi).
function New-MigrationPlan([string]$root, [string]$localAppData, [string[]]$IgnoreLocked) {
  $P = Get-MigrationPaths $root $localAppData
  $plan = [pscustomobject]@{
    Paths = $P; Ops = (New-Object System.Collections.Generic.List[object]); Problems = (New-Object System.Collections.Generic.List[string])
    Notes = (New-Object System.Collections.Generic.List[string]); SummaryTr = (New-Object System.Collections.Generic.List[string])
    SummaryEn = (New-Object System.Collections.Generic.List[string]); Left = (New-Object System.Collections.Generic.List[string]); PhoneAccess = $false
  }
  $planned = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)   # paths that will exist
  $gone = New-Object System.Collections.Generic.HashSet[string] ([StringComparer]::OrdinalIgnoreCase)      # paths that will be moved away
  $checks = New-Object System.Collections.Generic.List[object]   # @(source, target) of every move, for the file checks
  $writeBytes = [long]0
  $ladWriteBytes = [long]0

  $exists = { param([string]$p) ($planned.Contains($p) -or (Test-MigrationItem $p)) -and -not $gone.Contains($p) }
  $addMkdir = {
    param([string]$p, [bool]$boot)
    if (& $exists $p) { return }
    $plan.Ops.Add((New-MigrationOp 'mkdir' @{ Path = $p; Bootstrap = $boot })); [void]$planned.Add($p)
  }
  # $check: source path whose files are checked (locked / read-only / path length); $null = same as $from (not moved yet).
  $addMove = {
    param([string]$from, [string]$to, [bool]$secret, [string]$checkSource)
    if (& $exists $to) {
      $plan.Problems.Add((Get-SetupText ('Hedef zaten var, üzerine yazılmaz: ' + $to) ('The target already exists and is never overwritten: ' + $to)))
      return
    }
    $plan.Ops.Add((New-MigrationOp 'move' @{ From = $from; To = $to; Secret = $secret })); [void]$planned.Add($to); [void]$gone.Add($from)
    if ($checkSource) { $checks.Add(@($checkSource, $to)) }
  }
  $addConvert = {
    param([string]$oldPath, [string]$newPath, [string]$kind, [string]$holdDir, [string]$checkSource)
    $content = $null
    if ($kind) { $content = Get-ConvertedJsonText $checkSource $kind $P }
    $hold = Join-MigrationPath $holdDir ([IO.Path]::GetFileName($oldPath))
    if ($newPath -and $null -ne $content) {
      if ([string]::Equals($oldPath, $newPath, [StringComparison]::OrdinalIgnoreCase)) {
        & $addMove $oldPath $hold $false $checkSource
        $plan.Ops.Add((New-MigrationOp 'write' @{ Path = $newPath; Content = $content })); [void]$planned.Add($newPath); [void]$gone.Remove($newPath)
      } else {
        if (& $exists $newPath) { $plan.Problems.Add((Get-SetupText ('Hedef zaten var, üzerine yazılmaz: ' + $newPath) ('The target already exists and is never overwritten: ' + $newPath))); return }
        $plan.Ops.Add((New-MigrationOp 'write' @{ Path = $newPath; Content = $content })); [void]$planned.Add($newPath)
        & $addMove $oldPath $hold $false $checkSource
      }
      return [long]([Text.Encoding]::UTF8.GetByteCount($content))
    }
    & $addMove $oldPath $hold $false $checkSource
    if ($kind) {
      $plan.Notes.Add((Get-SetupText ([IO.Path]::GetFileName($oldPath) + ' okunamadı; dönüştürülmedi, özgün hali şurada saklandı: ' + $hold) `
                                     ([IO.Path]::GetFileName($oldPath) + ' could not be read; it was not converted, the original was kept here: ' + $hold)))
    }
    return [long]0
  }

  # 0. Conflicts with an existing 3.0 layout: app\ may only be missing or hold an empty migration folder left by a crash
  #    before the journal was written.
  if ([IO.Directory]::Exists($P.App)) {
    foreach ($e in @(Get-ChildItem -LiteralPath $P.App -Force)) {
      $ok = ($e.Name -ieq 'migration' -and $e.PSIsContainer -and @(Get-ChildItem -LiteralPath $e.FullName -Force | Where-Object { $_.Name -notlike 'journal.json*tmp' }).Count -eq 0)
      if (-not $ok) {
        $plan.Problems.Add((Get-SetupText ('Klasörde hem 2.x (' + $P.Old + ') hem de 3.0 (' + $P.App + ') uygulama klasörü var. Hangisinin geçerli olduğu bilinmediği için hiçbir şey taşınmadı; fazla olanı klasörün dışına taşıyıp kurulumu yeniden çalıştırın.') `
                                          ('The folder has both a 2.x (' + $P.Old + ') and a 3.0 (' + $P.App + ') app folder. It is not clear which one is in use, so nothing was moved; move the extra one out of the folder and run setup again.')))
        break
      }
    }
  }

  # 1. Bootstrap: the journal lives in app\migration.
  & $addMkdir $P.App $true
  & $addMkdir $P.Migration $true

  # 2. Bedrock server files at the root -> bedrock\
  $bds = New-Object System.Collections.Generic.List[object]
  foreach ($e in @(Get-ChildItem -LiteralPath $P.Root -Force)) {
    $n = $e.Name
    if ($n -ieq $MigrationLegacyAppName -or $n -ieq $MigrationLegacyBackupsName) { continue }
    if ($MigrationKeptNames -contains $n -or $n -like 'README*.md') { continue }
    if ($e.PSIsContainer) { if ($MigrationBdsFolders -contains $n) { $bds.Add($e) } else { $plan.Left.Add($n) } }
    elseif ($MigrationBdsFiles -contains $n -or $MigrationBdsExtensions -contains $e.Extension.ToLowerInvariant()) { $bds.Add($e) }
    else { $plan.Left.Add($n) }
  }
  if ($bds.Count -gt 0 -or [IO.Directory]::Exists($P.OldBackups)) { & $addMkdir $P.Bedrock $false }
  foreach ($e in $bds) { & $addMove $e.FullName (Join-MigrationPath $P.Bedrock $e.Name) $false $e.FullName }
  if ($bds.Count -gt 0) {
    Add-MigrationSummary $plan ('Minecraft sunucusu, dünyalar ve sunucu ayarları (' + $bds.Count + ' öğe): ' + $P.Root + '  ->  ' + $P.Bedrock) `
                               ('Minecraft server, worlds and server settings (' + $bds.Count + ' items): ' + $P.Root + '  ->  ' + $P.Bedrock)
  }

  # 3. Backups: yedekler\ -> bedrock\backups\, yedek_* -> backup_*
  if ([IO.Directory]::Exists($P.OldBackups)) {
    & $addMove $P.OldBackups $P.Backups $false $P.OldBackups
    $zips = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $P.OldBackups -File -Force | Where-Object { $_.Name -match '^yedek_.+\.zip(\.tmp)?$' } | Sort-Object Name)) {
      $to = Join-MigrationPath $P.Backups (Convert-LegacyBackupName $f.Name)
      if (& $exists $to) { continue }
      & $addMove (Join-MigrationPath $P.Backups $f.Name) $to $false $null
      if ($f.Name -like '*.zip') { $zips++ }
    }
    Add-MigrationSummary $plan ('Yedekler (' + $zips + ' yedek; yedek_* adları backup_* olur): ' + $P.OldBackups + '  ->  ' + $P.Backups) `
                               ('Backups (' + $zips + ' backups; yedek_* names become backup_*): ' + $P.OldBackups + '  ->  ' + $P.Backups)
  }

  # 4. Runtime data in _yonetim -> app (new names), the rest of _yonetim -> app\migration\v2-app
  if ([IO.Directory]::Exists($P.Old)) {
    $O = $P.Old
    $logs = Join-MigrationPath $O 'loglar'
    if ([IO.Directory]::Exists($logs)) {
      $newLogs = Join-MigrationPath $P.App 'logs'
      & $addMove $logs $newLogs $false $logs
      foreach ($f in @(Get-ChildItem -LiteralPath $logs -File -Force | Sort-Object Name)) {
        $nn = Convert-LegacyLogName $f.Name
        if ($nn -ceq $f.Name) { continue }
        $to = Join-MigrationPath $newLogs $nn
        if (& $exists $to) { continue }
        & $addMove (Join-MigrationPath $newLogs $f.Name) $to $false $null
      }
      Add-MigrationSummary $plan ('Kayıtlar (sunucu_*, guncelleme_*, geri-yukleme_* adları server_*, update_*, restore_* olur): ' + $logs + '  ->  ' + $newLogs) `
                                 ('Logs (sunucu_*, guncelleme_*, geri-yukleme_* names become server_*, update_*, restore_*): ' + $logs + '  ->  ' + $newLogs)
    }
    $playit = Join-MigrationPath $O 'playit'
    if ([IO.Directory]::Exists($playit)) {
      & $addMove $playit (Join-MigrationPath $P.App 'playit') $false $playit
      Add-MigrationSummary $plan ('playit aracı: ' + $playit + '  ->  ' + (Join-MigrationPath $P.App 'playit')) ('playit agent: ' + $playit + '  ->  ' + (Join-MigrationPath $P.App 'playit'))
    }
    $conversions = @(
      @('yonetim-ayarlari.json', 'management-settings.json', 'settings'), @('durum.json', 'status.json', 'status'),
      @('son-kapanis.json', 'last-shutdown.json', 'lastShutdown'), @('oyuncular.json', 'players.json', 'players'),
      @('konumlar.json', 'positions.json', 'positions'), @('dunya-ayarlari.json', 'world-settings.json', 'worldSettings'),
      @('surumler.json', 'versions.json', 'versions'), @('guncelleme.json', 'update.json', 'update'),
      @('oturumlar.json', $null, $null)   # phone sessions are not migrated (decision 6): phones sign in again with the same PIN
    )
    $converted = New-Object System.Collections.Generic.List[string]
    foreach ($c in $conversions) {
      $src = Join-MigrationPath $O $c[0]
      if (-not [IO.File]::Exists($src)) { continue }
      & $addMkdir $P.V2Data $false
      $newPath = $null
      if ($c[1]) { $newPath = Join-MigrationPath $P.App $c[1] }
      $writeBytes += [long](& $addConvert $src $newPath $c[2] $P.V2Data $src)
      if ($c[1]) { $converted.Add($c[0] + ' -> ' + $c[1]) }
      if ($c[0] -eq 'yonetim-ayarlari.json') {
        try {
          $j = (New-MigrationSerializer).DeserializeObject([IO.File]::ReadAllText($src, [Text.Encoding]::UTF8))
          if ((Test-MigrationDictionary $j) -and $j['TelefonErisimi'] -is [bool]) { $plan.PhoneAccess = [bool]$j['TelefonErisimi'] }
        } catch { }
      }
      if ($c[0] -eq 'oturumlar.json') {
        $plan.Notes.Add((Get-SetupText 'Telefon oturumları taşınmadı: telefonlar panele aynı PIN ile yeniden giriş yapar.' 'Phone sessions were not migrated: phones sign in to the panel again with the same PIN.'))
      }
    }
    if ($converted.Count -gt 0) {
      Add-MigrationSummary $plan ('Panel ayarları ve verileri (yeni adlarla; PIN, dil ve güç planı ayarı aynen korunur): ' + ($converted -join ', ') + '  ->  ' + $P.App) `
                                 ('Panel settings and data (new names; PIN, language and power plan setting kept as they are): ' + ($converted -join ', ') + '  ->  ' + $P.App)
    }
    foreach ($r in @(@('host-hata.txt', 'host-error.txt'), @('panel-hata.log', 'panel-error.log'))) {
      $src = Join-MigrationPath $O $r[0]
      if ([IO.File]::Exists($src)) { & $addMove $src (Join-MigrationPath $P.App $r[1]) $false $src }
    }
    # update\: pre-setup safety copies and the previous server version (deleted by update.ps1 at the next update, as in 2.x)
    $upd = Join-MigrationPath $O 'guncelleme'
    if ([IO.Directory]::Exists($upd)) {
      foreach ($d in @(Get-ChildItem -LiteralPath $upd -Directory -Force | Sort-Object Name)) {
        $nn = $null
        if ($d.Name -like 'kurulum-oncesi_*') { $nn = 'pre-setup_' + $d.Name.Substring(15) }
        elseif ($d.Name -like 'eski-*') { $nn = 'old-' + $d.Name.Substring(5) }
        if (-not $nn) { continue }
        & $addMkdir (Join-MigrationPath $P.App 'update') $false
        & $addMove $d.FullName (Join-MigrationPath (Join-MigrationPath $P.App 'update') $nn) $false $d.FullName
      }
    }
    # restore\: world copies the user may still need (never deleted)
    $res = Join-MigrationPath $O 'geri-yukleme'
    if ([IO.Directory]::Exists($res)) {
      foreach ($d in @(Get-ChildItem -LiteralPath $res -Directory -Force | Sort-Object Name)) {
        $nn = $null; $keep = $false
        if ($d.Name -like 'onceki-*') { $nn = 'previous-' + $d.Name.Substring(7) }
        elseif ($d.Name -like 'kurtarilan-*') { $nn = 'recovered-' + $d.Name.Substring(11) }
        elseif ([IO.File]::Exists((Join-MigrationPath $d.FullName 'KORUNUYOR.txt'))) { $nn = $d.Name; $keep = $true }
        if (-not $nn) { continue }
        $restoreDir = Join-MigrationPath $P.App 'restore'
        & $addMkdir $restoreDir $false
        $to = Join-MigrationPath $restoreDir $nn
        & $addMove $d.FullName $to $false $d.FullName
        if ($keep -and -not [IO.File]::Exists((Join-MigrationPath $d.FullName 'KEEP.txt'))) { & $addMove (Join-MigrationPath $to 'KORUNUYOR.txt') (Join-MigrationPath $to 'KEEP.txt') $false $null }
      }
    }
    & $addMove $O $P.V2App $false $O
    Add-MigrationSummary $plan ('Eski uygulama dosyaları (2.x; silinmedi, isterseniz sonra silebilirsiniz): ' + $O + '  ->  ' + $P.V2App) `
                               ('Old app files (2.x; not deleted, you may delete them later): ' + $O + '  ->  ' + $P.V2App)
    if (& $exists $P.V2Data) {
      Add-MigrationSummary $plan ('Dönüştürülen dosyaların özgün (2.x) halleri: ' + $P.V2Data) ('Originals (2.x) of the converted files: ' + $P.V2Data)
    }
  }

  # 5. %LOCALAPPDATA%\MCSunucuPaneli -> %LOCALAPPDATA%\MinecraftServerPanel (online play: playit.toml moves with the folder)
  if ([IO.Directory]::Exists($P.LadOld)) {
    if (Test-MigrationItem $P.LadNew) {
      $plan.Notes.Add((Get-SetupText ('İnternet paylaşımı verileri taşınmadı: ' + $P.LadNew + ' zaten var. Eski klasör yerinde bırakıldı: ' + $P.LadOld) `
                                     ('Online play data was not moved: ' + $P.LadNew + ' already exists. The old folder was left in place: ' + $P.LadOld)))
    } else {
      & $addMove $P.LadOld $P.LadNew $true $P.LadOld
      $oldPlayit = Join-MigrationPath $P.LadOld 'playit'
      $newPlayit = Join-MigrationPath $P.LadNew 'playit'
      if ([IO.Directory]::Exists($oldPlayit)) {
        $hasHold = $false
        foreach ($c in @(@('internet.json', 'internet.json', 'internet'), @('kurulum.json', 'setup.json', 'setup'))) {
          $src = Join-MigrationPath $oldPlayit $c[0]
          if (-not [IO.File]::Exists($src)) { continue }
          if (-not $hasHold) { & $addMkdir $P.LadHold $false; $hasHold = $true }
          $ladWriteBytes += [long](& $addConvert (Join-MigrationPath $newPlayit $c[0]) (Join-MigrationPath $newPlayit $c[1]) $c[2] $P.LadHold $src)
        }
        if ([IO.File]::Exists((Join-MigrationPath $oldPlayit 'iptal')) -and -not (Test-MigrationItem (Join-MigrationPath $oldPlayit 'cancel'))) {
          & $addMove (Join-MigrationPath $newPlayit 'iptal') (Join-MigrationPath $newPlayit 'cancel') $false $null
        }
        if ([IO.Directory]::Exists((Join-MigrationPath $oldPlayit 'loglar')) -and -not (Test-MigrationItem (Join-MigrationPath $oldPlayit 'logs'))) {
          & $addMove (Join-MigrationPath $newPlayit 'loglar') (Join-MigrationPath $newPlayit 'logs') $false $null
        }
      }
      Add-MigrationSummary $plan ('İnternet paylaşımı verileri (playit anahtarı dahil, değiştirilmeden): ' + $P.LadOld + '  ->  ' + $P.LadNew) `
                                 ('Online play data (including the playit key, unchanged): ' + $P.LadOld + '  ->  ' + $P.LadNew)
    }
  }
  if ($plan.Left.Count -gt 0) {
    Add-MigrationSummary $plan ('Yerinde bırakılanlar (sunucu dosyası olarak tanınmadı): ' + ($plan.Left -join ', ')) ('Left in place (not recognized as server files): ' + ($plan.Left -join ', '))
  }

  # 6. File checks on everything that moves: read-only, cloud-only (OneDrive placeholders), locked, path too long.
  $readOnly = New-Object System.Collections.Generic.List[string]
  $cloud = New-Object System.Collections.Generic.List[string]
  $locked = New-Object System.Collections.Generic.List[string]
  $long = New-Object System.Collections.Generic.List[string]
  $cloudMask = [int]([IO.FileAttributes]::Offline) -bor 0x40000 -bor 0x400000   # Offline, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS
  foreach ($c in $checks) {
    $src = [string]$c[0]; $dst = [string]$c[1]
    $files = @()
    try {
      if ([IO.File]::Exists($src)) { $files = @($src) } elseif ([IO.Directory]::Exists($src)) { $files = @([IO.Directory]::GetFiles($src, '*', [IO.SearchOption]::AllDirectories)) }
    } catch {
      $plan.Problems.Add((Get-SetupText ('Klasör okunamadı: ' + $src + ' (' + $_.Exception.Message + ')') ('Could not read the folder: ' + $src + ' (' + $_.Exception.Message + ')')))
      continue
    }
    foreach ($f in $files) {
      $newPath = $dst + $f.Substring($src.Length)
      if ($newPath.Length -gt $MigrationPathLimit) { $long.Add($newPath) }
      $attr = [int][IO.File]::GetAttributes($f)
      if ($attr -band [int][IO.FileAttributes]::ReadOnly) { $readOnly.Add($f) }
      if ($attr -band $cloudMask) { $cloud.Add($f); continue }
      if ($IgnoreLocked -and ($IgnoreLocked | Where-Object { [string]::Equals($_, $f, [StringComparison]::OrdinalIgnoreCase) })) { continue }
      try { $fs = [IO.File]::Open($f, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::None); $fs.Dispose() }
      catch { $locked.Add($f) }
    }
  }
  $list = { param($l) ((@($l) | Select-Object -First 5) -join '; ') + $(if (@($l).Count -gt 5) { ' (+' + (@($l).Count - 5) + ')' } else { '' }) }
  if ($readOnly.Count -gt 0) {
    $plan.Problems.Add((Get-SetupText ('Salt okunur dosyalar var (taşıma güvenle yapılamaz): ' + (& $list $readOnly) + '. Dosyanın Özellikler penceresinde "Salt okunur" işaretini kaldırıp kurulumu yeniden çalıştırın.') `
                                     ('There are read-only files (the move cannot be done safely): ' + (& $list $readOnly) + '. Clear "Read-only" in the file''s Properties window and run setup again.')))
  }
  if ($cloud.Count -gt 0) {
    $plan.Problems.Add((Get-SetupText ('Bazı dosyalar yalnızca bulutta (OneDrive), bu bilgisayarda değil: ' + (& $list $cloud) + '. Klasöre sağ tıklayıp "Her zaman bu cihazda tut"u seçin, indirme bitince kurulumu yeniden çalıştırın.') `
                                     ('Some files are only in the cloud (OneDrive), not on this computer: ' + (& $list $cloud) + '. Right-click the folder, choose "Always keep on this device", and run setup again when the download has finished.')))
  }
  if ($locked.Count -gt 0) {
    $plan.Problems.Add((Get-SetupText ('Başka bir program tarafından kullanılan dosyalar var: ' + (& $list $locked) + '. O programı (ör. bir dosya gezgini önizlemesi, metin düzenleyici) kapatıp kurulumu yeniden çalıştırın.') `
                                     ('Some files are in use by another program: ' + (& $list $locked) + '. Close that program (e.g. an Explorer preview or a text editor) and run setup again.')))
  }
  if ($long.Count -gt 0) {
    $plan.Problems.Add((Get-SetupText ('Taşındıktan sonra bazı dosya yolları çok uzun olur (' + $MigrationPathLimit + ' karakterden fazla): ' + (& $list $long) + '. Kurulumu daha kısa bir yola (ör. C:\mcserver) taşıyıp yeniden deneyin.') `
                                     ('Some file paths would be too long after the move (more than ' + $MigrationPathLimit + ' characters): ' + (& $list $long) + '. Move the installation to a shorter path (e.g. C:\mcserver) and try again.')))
  }
  # Free space for the files the migration writes (new JSON files and the journal that also holds them).
  try {
    if ((Get-MigrationFreeSpace $P.Root) -lt (3 * $writeBytes + 1MB)) { $plan.Problems.Add((Get-SetupText ('Sürücüde yeterli boş alan yok (' + $P.Root + ').') ('There is not enough free space on the drive (' + $P.Root + ').'))) }
    if ($ladWriteBytes -gt 0 -and (Get-MigrationFreeSpace $P.LocalAppData) -lt (2 * $ladWriteBytes + 1MB)) { $plan.Problems.Add((Get-SetupText ('Sürücüde yeterli boş alan yok (' + $P.LocalAppData + ').') ('There is not enough free space on the drive (' + $P.LocalAppData + ').'))) }
  } catch { $plan.Problems.Add((Get-SetupText ('Boş alan öğrenilemedi: ' + $_.Exception.Message) ('Could not read the free space: ' + $_.Exception.Message))) }
  foreach ($oneDrive in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) {
    if ($oneDrive -and (Test-MigrationPathUnder $P.Root $oneDrive)) {
      $plan.Notes.Add((Get-SetupText 'Kurulum OneDrive içinde: taşıma sırasında OneDrive eşitlemesini duraklatmanız önerilir.' 'The installation is inside OneDrive: pausing OneDrive sync during the move is recommended.'))
      break
    }
  }
  return $plan
}

# ---------------------------------------------------------------- Running the steps

function New-MigrationJournal($plan) {
  $j = New-MigrationDictionary
  $j['Version'] = 1; $j['From'] = '2.x'; $j['To'] = '3.0'; $j['State'] = 'running'
  $j['Root'] = $plan.Paths.Root; $j['LocalAppData'] = $plan.Paths.LocalAppData
  $j['Started'] = (Get-Date).ToString('s'); $j['Updated'] = $null; $j['Finished'] = $null
  $j['PhoneAccess'] = [bool]$plan.PhoneAccess
  $j['SummaryTr'] = $plan.SummaryTr.ToArray(); $j['SummaryEn'] = $plan.SummaryEn.ToArray()
  $j['Notes'] = $plan.Notes.ToArray()
  $j['Ops'] = $plan.Ops.ToArray()
  return $j
}

function Get-MigrationOpText($op) {
  switch ([string]$op['Op']) {
    'mkdir' { return ('mkdir ' + $op['Path']) }
    'move'  { return ('move ' + $op['From'] + ' -> ' + $op['To']) }
    'write' { return ('write ' + $op['Path']) }
  }
  return [string]$op['Op']
}

function Get-SecretFile([string]$dir) { Join-MigrationPath $dir 'playit\playit.toml' }

# Performs one step (or recognizes that it was already performed before an interruption) and verifies it.
function Invoke-MigrationOp($op, $journal, [string]$journalPath) {
  switch ([string]$op['Op']) {
    'mkdir' {
      $p = [string]$op['Path']
      if (-not [IO.Directory]::Exists($p)) { [void][IO.Directory]::CreateDirectory($p) }
      if (-not [IO.Directory]::Exists($p)) { throw ('folder was not created: ' + $p) }
    }
    'move' {
      $from = [string]$op['From']; $to = [string]$op['To']; $secret = [bool]$op['Secret']
      $fromThere = Test-MigrationItem $from; $toThere = Test-MigrationItem $to
      if ($fromThere -and -not $toThere) {
        $op['Pre'] = (Get-MigrationStats $from $secret).psobject.BaseObject   # plain dictionary (not a PSObject wrapper)
        if ($journalPath) { Save-MigrationJournal $journal $journalPath }
        $secretBefore = $null
        if ($secret -and [IO.File]::Exists((Get-SecretFile $from))) { $secretBefore = Get-MigrationHash (Get-SecretFile $from) }   # in memory only
        Move-MigrationItem $from $to
        if ($null -ne $secretBefore) {
          if (-not [IO.File]::Exists((Get-SecretFile $to)) -or (Get-MigrationHash (Get-SecretFile $to)) -cne $secretBefore) { throw ('the playit key changed while moving ' + $from) }
        }
      } elseif ($toThere -and -not $fromThere) {
        # already moved before an interruption
      } else {
        if ($fromThere) { throw ('both the source and the target exist: ' + $from + ' / ' + $to) }
        throw ('neither the source nor the target exists: ' + $from + ' / ' + $to)
      }
      if (Test-MigrationItem $from) { throw ('the source is still there after the move: ' + $from) }
      if (-not (Test-MigrationItem $to)) { throw ('the target is missing after the move: ' + $to) }
      if ($op['Pre']) {
        $post = Get-MigrationStats $to $secret
        if (-not (Test-MigrationStatsEqual $op['Pre'] $post)) {
          throw ('verification failed after moving ' + $from + ' (files ' + $op['Pre']['Count'] + '/' + $post['Count'] + ', bytes ' + $op['Pre']['Bytes'] + '/' + $post['Bytes'] + ')')
        }
      }
    }
    'write' {
      $p = [string]$op['Path']
      $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes([string]$op['Content'])
      if ([IO.File]::Exists($p + '.migtmp')) { [IO.File]::Delete($p + '.migtmp') }
      if ([IO.File]::Exists($p)) {
        $have = [IO.File]::ReadAllBytes($p)
        if ([Convert]::ToBase64String($have) -cne [Convert]::ToBase64String($bytes)) { throw ('a different file is already there: ' + $p) }
      } else {
        Write-MigrationFile $p $bytes
      }
      if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($p)) -cne [Convert]::ToBase64String($bytes)) { throw ('verification failed after writing ' + $p) }
    }
    default { throw ('unknown step: ' + $op['Op']) }
  }
}

# Runs every step that is not done yet, in order. Throws on the first failure (the caller rolls back).
function Invoke-MigrationSteps($journal, [string]$journalPath) {
  $ops = @($journal['Ops'])
  $dir = [IO.Path]::GetDirectoryName($journalPath)
  # The journal is written as soon as its folder exists (before the first step, or right after the bootstrap steps).
  if ([IO.Directory]::Exists($dir)) { Save-MigrationJournal $journal $journalPath }
  for ($i = 0; $i -lt $ops.Count; $i++) {
    $op = $ops[$i]
    if ($op['Done']) { continue }
    if ($script:MigrationStepHook) { & $script:MigrationStepHook $op 'before' }
    $jp = $null
    if ([IO.Directory]::Exists($dir)) { $jp = $journalPath }
    try { Invoke-MigrationOp $op $journal $jp }
    catch { throw (New-Object System.InvalidOperationException(((Get-MigrationOpText $op) + ': ' + $_.Exception.Message), $_.Exception)) }
    if ($script:MigrationStepHook) { & $script:MigrationStepHook $op 'after' }
    $op['Done'] = $true
    if ([IO.Directory]::Exists($dir)) { Save-MigrationJournal $journal $journalPath }
  }
}

# Undoes one step if it was performed. Returns $true if something was undone.
function Undo-MigrationOp($op) {
  switch ([string]$op['Op']) {
    'mkdir' {
      $p = [string]$op['Path']
      if (-not [IO.Directory]::Exists($p)) { return $false }
      if (@([IO.Directory]::GetFileSystemEntries($p)).Count -gt 0) { throw ('the folder is not empty, it was not removed: ' + $p) }
      [IO.Directory]::Delete($p)
      return $true
    }
    'move' {
      $from = [string]$op['From']; $to = [string]$op['To']; $secret = [bool]$op['Secret']
      $fromThere = Test-MigrationItem $from; $toThere = Test-MigrationItem $to
      if ($fromThere -and -not $toThere) { return $false }
      if (-not $toThere) {
        # A step that did not run whose source sits inside a folder that was not moved either (e.g. the logs renamed
        # inside app\logs before _yonetim\loglar was moved there): nothing to undo.
        if (-not $op['Done']) { return $false }
        throw ('neither the source nor the target exists: ' + $from + ' / ' + $to)
      }
      if ($fromThere) { throw ('both the source and the target exist: ' + $from + ' / ' + $to) }
      $before = Get-MigrationStats $to $secret
      $secretBefore = $null
      if ($secret -and [IO.File]::Exists((Get-SecretFile $to))) { $secretBefore = Get-MigrationHash (Get-SecretFile $to) }
      Move-MigrationItem $to $from
      $after = Get-MigrationStats $from $secret
      if (-not (Test-MigrationStatsEqual $before $after)) { throw ('verification failed after moving back ' + $to) }
      if ($null -ne $secretBefore -and (Get-MigrationHash (Get-SecretFile $from)) -cne $secretBefore) { throw ('the playit key changed while moving back ' + $to) }
      return $true
    }
    'write' {
      # Only the file this step wrote is deleted: a step that did not run may share its path with the 2.x original
      # (internet.json is converted in place), which must stay.
      $p = [string]$op['Path']
      if ([IO.File]::Exists($p + '.migtmp')) { [IO.File]::Delete($p + '.migtmp') }
      if (-not [IO.File]::Exists($p)) { return $false }
      $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes([string]$op['Content'])
      if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($p)) -cne [Convert]::ToBase64String($bytes)) {
        if ($op['Done']) { throw ('the file was changed after the migration wrote it, it was not removed: ' + $p) }
        return $false
      }
      [IO.File]::Delete($p)
      return $true
    }
  }
  throw ('unknown step: ' + $op['Op'])
}

# Rolls back every performed step in reverse order, then removes the journal and the bootstrap folders.
# Returns the list of steps that could not be undone (empty = the exact 2.x state is back).
function Undo-MigrationSteps($journal, [string]$journalPath) {
  $failed = New-Object System.Collections.Generic.List[string]
  $ops = @($journal['Ops'])
  $journal['State'] = 'rollingBack'
  if ([IO.Directory]::Exists([IO.Path]::GetDirectoryName($journalPath))) { try { Save-MigrationJournal $journal $journalPath } catch { } }
  for ($i = $ops.Count - 1; $i -ge 0; $i--) {
    $op = $ops[$i]
    if ($op['Bootstrap']) { continue }
    try {
      [void](Undo-MigrationOp $op)
      if ($op['Done']) {
        $op['Done'] = $false
        try { Save-MigrationJournal $journal $journalPath } catch { }
      }
    } catch { $failed.Add((Get-MigrationOpText $op) + ': ' + $_.Exception.Message) }
  }
  if ($failed.Count -gt 0) {
    $journal['State'] = 'rollbackFailed'
    try { Save-MigrationJournal $journal $journalPath } catch { }
    return $failed.ToArray()
  }
  foreach ($f in @($journalPath, ($journalPath + '.migtmp'))) { if ([IO.File]::Exists($f)) { [IO.File]::Delete($f) } }
  for ($i = $ops.Count - 1; $i -ge 0; $i--) {
    $op = $ops[$i]
    if (-not $op['Bootstrap']) { continue }
    try { [void](Undo-MigrationOp $op) } catch { $failed.Add((Get-MigrationOpText $op) + ': ' + $_.Exception.Message) }
  }
  return $failed.ToArray()
}

# Result of a finished migration, for setup: summary lines in the setup language, notes, the 2.x phone access setting.
function Get-MigrationResult($journal) {
  $lines = $journal['SummaryTr']
  if ((Get-SetupText 'tr' 'en') -ceq 'en') { $lines = $journal['SummaryEn'] }
  [pscustomobject]@{ Summary = @($lines | ForEach-Object { [string]$_ }); Notes = @($journal['Notes'] | ForEach-Object { [string]$_ }); PhoneAccess = [bool]$journal['PhoneAccess'] }
}

# Runs (or, with a journal, resumes) the migration. On failure every step is rolled back and an ApplicationException
# with the reason is thrown. Returns Get-MigrationResult.
function Invoke-MigrationJournal($journal, [string]$journalPath) {
  $journal['State'] = 'running'
  try {
    Invoke-MigrationSteps $journal $journalPath
  } catch {
    $reason = $_.Exception.Message
    $failed = @(Undo-MigrationSteps $journal $journalPath)
    if ($failed.Count -eq 0) {
      throw (New-Object System.ApplicationException((Get-SetupText ('Klasör düzeni taşınamadı (' + $reason + '). Yapılan her şey geri alındı; kurulum 2.x haliyle duruyor ve hiçbir şey silinmedi.') `
                                                                   ('Could not move to the new folder layout (' + $reason + '). Everything was undone; the installation is as it was (2.x) and nothing was deleted.'))))
    }
    throw (New-Object System.ApplicationException((Get-SetupText ('Klasör düzeni taşınamadı (' + $reason + ') ve geri alma tamamlanamadı: ' + ($failed -join '; ') + '. Hiçbir şey silinmedi. Sorunu giderip kurulumu yeniden çalıştırın; kurulum kaldığı yerden devam etmeyi ya da geri almayı önerir (kayıt: ' + $journalPath + ').') `
                                                                 ('Could not move to the new folder layout (' + $reason + '), and undoing could not be completed: ' + ($failed -join '; ') + '. Nothing was deleted. Fix the problem and run setup again; it offers to continue or to undo (record: ' + $journalPath + ').'))))
  }
  $journal['State'] = 'done'
  $journal['Finished'] = (Get-Date).ToString('s')
  # The converted contents (PIN hash, online play ids) are only needed to resume or undo: not kept in the finished record.
  foreach ($op in @($journal['Ops'])) { if ($op.ContainsKey('Content')) { $op['Content'] = $null } }
  Save-MigrationJournal $journal $journalPath
  return (Get-MigrationResult $journal)
}

function Invoke-Migration($plan) {
  if ($plan.Problems.Count -gt 0) { throw (New-Object System.ApplicationException(($plan.Problems -join ' '))) }
  $journal = New-MigrationJournal $plan
  return (Invoke-MigrationJournal $journal $plan.Paths.Journal)
}

# Continues an interrupted migration from its journal.
function Resume-Migration([string]$root) {
  $path = Join-MigrationPath $root 'app\migration\journal.json'
  $journal = Read-MigrationJournal $path
  return (Invoke-MigrationJournal $journal $path)
}

# Rolls an interrupted migration back to the exact 2.x state. Throws an ApplicationException if that fails.
function Undo-Migration([string]$root) {
  $path = Join-MigrationPath $root 'app\migration\journal.json'
  $journal = Read-MigrationJournal $path
  $failed = @(Undo-MigrationSteps $journal $path)
  if ($failed.Count -gt 0) {
    throw (New-Object System.ApplicationException((Get-SetupText ('Geri alma tamamlanamadı: ' + ($failed -join '; ') + '. Hiçbir şey silinmedi; sorunu giderip kurulumu yeniden çalıştırın.') `
                                                                 ('Undoing could not be completed: ' + ($failed -join '; ') + '. Nothing was deleted; fix the problem and run setup again.'))))
  }
}

# Steps of a journal that are done / not done, for the "interrupted" question.
function Get-MigrationProgress([string]$root) {
  $journal = Read-MigrationJournal (Join-MigrationPath $root 'app\migration\journal.json')
  $ops = @($journal['Ops'])
  [pscustomobject]@{ Done = @($ops | Where-Object { $_['Done'] }).Count; Total = $ops.Count; State = [string]$journal['State']; Started = [string]$journal['Started'] }
}

# ---------------------------------------------------------------- Firewall (2.x rules of this installation)

# The two 2.x program paths of an installation. Rules for exactly these paths are 2.x rules in any group: early 2.x
# installers created the server rules without a group.
function Get-LegacyExactPrograms([string]$root) {
  return @((Join-MigrationPath $root 'bedrock_server.exe'), (Join-MigrationPath $root '_yonetim\SunucuPaneli.exe'))
}

# Programs of this installation that have 2.x rules (read-only; needs no administrator rights):
#  - programs under $root with rules in the 2.x group;
#  - <root>\bedrock_server.exe and <root>\_yonetim\SunucuPaneli.exe with rules in any group or none.
# Rules of other programs or paths are never reported.
function Get-LegacyFirewallPrograms([string]$root) {
  $result = New-Object System.Collections.Generic.List[string]
  foreach ($k in @(Get-NetFirewallRule -Group $MigrationLegacyFirewallGroup -ErrorAction SilentlyContinue)) {
    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)
    if (-not $p -or -not (Test-MigrationPathUnder $p $root)) { continue }
    if (-not ($result | Where-Object { [string]::Equals($_, $p, [StringComparison]::OrdinalIgnoreCase) })) { $result.Add($p) }
  }
  foreach ($exact in @(Get-LegacyExactPrograms $root)) {
    if ($result | Where-Object { [string]::Equals($_, $exact, [StringComparison]::OrdinalIgnoreCase) }) { continue }
    foreach ($f in @(Get-NetFirewallApplicationFilter -Program ([Management.Automation.WildcardPattern]::Escape($exact)) -ErrorAction SilentlyContinue)) {
      if ([string]::Equals([Environment]::ExpandEnvironmentVariables([string]$f.Program), $exact, [StringComparison]::OrdinalIgnoreCase)) { $result.Add($exact); break }
    }
  }
  return $result.ToArray()
}

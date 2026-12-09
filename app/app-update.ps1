# Panel update ("Update now" in the panel; server computer only). ServerPanel.exe downloads the newest release of this app from
# its GitHub releases page, checks the ZIP's SHA-256 and file layout, unpacks it into app\app-update\x_<id> and starts this script:
#   1. it holds the AppUpdate lock: the server, an update or a restore cannot start meanwhile (start.ps1, server-host.ps1,
#      update.ps1, java-update.ps1, auto-update.ps1, restore.ps1, uninstall.ps1 and the panel check it);
#   2. it refuses if the server, an update, a restore or an online-play setup runs;
#   3. it closes the panel (every ServerPanel.exe of this install) and copies the current app files to app\app-update\rollback_<id>;
#   4. it runs the release's setup.ps1 silently over this install: app files only (-SkipServerDownload -SkipFirewall
#      -SkipShortcuts), worlds, backups and settings are kept by setup;
#   5. success = setup's exit code 0, app\VERSION and ServerPanel.exe both at the new version; otherwise the copied files are put
#      back and files the release added are removed;
#   6. it writes app\app-update-result.json (shown once in the panel), cleans up and starts the panel again in the background.
# The Minecraft server is never started or stopped. Log: app\logs\app-update_<time>.log (the newest 10 are kept).
param(
  [Parameter(Mandatory = $true)][string]$SourceFolder,   # the unpacked release: setup.ps1, app\...
  [Parameter(Mandatory = $true)][string]$ToVersion,      # the release's version (X.Y.Z)
  [string]$FromVersion = '',                             # the version before the update (for the result)
  [int]$PanelProcessId = 0,                              # the panel that started this script (it finishes its reply first)
  [switch]$NoPanelStart                                  # tests: the panel is not started at the end
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'common.ps1')

$utf8 = New-Object System.Text.UTF8Encoding($false)
$UpdaterWorkDir  = Join-Path $AppDir 'app-update'
$UpdaterResult   = Join-Path $AppDir 'app-update-result.json'
$UpdaterLogCount = 10
$UpdaterPsExe    = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$script:logWriter = $null
$script:logName = $null

function Write-UpdaterLog([string]$text) {
  if (-not $script:logWriter) { return }
  try { $script:logWriter.WriteLine((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $text) } catch { }
}

function Open-UpdaterLog {
  if (-not [IO.Directory]::Exists($LogsDir)) { [void][IO.Directory]::CreateDirectory($LogsDir) }
  $script:logName = 'app-update_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log'
  $script:logWriter = New-Object IO.StreamWriter((Join-Path $LogsDir $script:logName), $true, $utf8)
  $script:logWriter.AutoFlush = $true
  try {
    @(Get-ChildItem -LiteralPath $LogsDir -Filter 'app-update_*.log' -File | Sort-Object Name -Descending | Select-Object -Skip $UpdaterLogCount) |
      ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
  } catch { }
}

# This install's ServerPanel.exe processes (the panel and its map / cloud workers).
function Get-PanelProcesses {
  @(Get-Process -Name 'ServerPanel' -ErrorAction SilentlyContinue | Where-Object {
      $p = $null
      try { $p = $_.Path } catch { }
      $p -and [string]::Equals($p, $PanelExe, [StringComparison]::OrdinalIgnoreCase)
    })
}

function Stop-PanelProcesses {
  $on = @(Get-PanelProcesses)
  foreach ($p in $on) { try { $p.Kill() } catch { } }
  foreach ($p in $on) { try { [void]$p.WaitForExit(10000) } catch { } }
  return (@(Get-PanelProcesses).Count -eq 0)
}

function Test-InternetOperationRunning {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($InternetMutexName, [ref]$m)) { $m.Dispose(); return $true }
  } catch [System.UnauthorizedAccessException] { return $true }
  return $false
}

# The app files setup replaces (relative to app\; the same set as setup.ps1 Get-AppFileList) plus ServerPanel.exe.
function Get-UpdatedAppFiles {
  $list = New-Object System.Collections.Generic.List[string]
  foreach ($f in @(Get-ChildItem -LiteralPath $AppDir -File -Filter '*.ps1')) { if ($f.Extension -ieq '.ps1') { $list.Add($f.Name) } }
  foreach ($n in @('VERSION', 'ServerPanel.exe', 'src\build.ps1')) { if ([IO.File]::Exists((Join-Path $AppDir $n))) { $list.Add($n) } }
  $panel = Join-Path $AppDir 'panel'
  if ([IO.Directory]::Exists($panel)) {
    foreach ($f in @(Get-ChildItem -LiteralPath $panel -File -Recurse)) {
      if ($f.Extension -ieq '.tmp') { continue }
      $list.Add('panel\' + $f.FullName.Substring($panel.Length + 1))
    }
  }
  $src = Join-Path $AppDir 'src'
  if ([IO.Directory]::Exists($src)) {
    foreach ($f in @(Get-ChildItem -LiteralPath $src -File -Filter '*.cs')) { if ($f.Extension -ieq '.cs') { $list.Add('src\' + $f.Name) } }
  }
  , $list.ToArray()
}

function Copy-FileOver([string]$from, [string]$to) {
  $dir = [IO.Path]::GetDirectoryName($to)
  if (-not [IO.Directory]::Exists($dir)) { [void][IO.Directory]::CreateDirectory($dir) }
  if ([IO.File]::Exists($to)) {
    $a = [IO.File]::GetAttributes($to)
    if ($a -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($to, ($a -bxor [IO.FileAttributes]::ReadOnly)) }
  }
  [IO.File]::Copy($from, $to, $true)
}

function Get-Sha([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# Copies the current app files (and Uninstall.cmd at the root) into $folder; returns the list of app files copied.
function Save-Snapshot([string]$folder) {
  $files = Get-UpdatedAppFiles
  foreach ($n in $files) { Copy-FileOver (Join-Path $AppDir $n) ([IO.Path]::Combine($folder, 'app', $n)) }
  $uninstall = Join-Path $RootDir 'Uninstall.cmd'
  if ([IO.File]::Exists($uninstall)) { Copy-FileOver $uninstall (Join-Path $folder 'Uninstall.cmd') }
  , $files
}

# Puts the copied files back and removes app files the release added. Returns a list of problems (empty: all restored).
function Restore-Snapshot([string]$folder, [string[]]$files) {
  $problems = New-Object System.Collections.Generic.List[string]
  if (-not (Stop-PanelProcesses)) { $problems.Add('ServerPanel.exe could not be closed') }
  $old = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($n in $files) { [void]$old.Add($n) }
  $current = Get-UpdatedAppFiles
  foreach ($n in $current) {
    if ($old.Contains($n)) { continue }
    try { Remove-Item -LiteralPath (Join-Path $AppDir $n) -Force; Write-UpdaterLog ('Removed (added by the release): app\' + $n) }
    catch { $problems.Add('app\' + $n + ': ' + $_.Exception.Message) }
  }
  foreach ($n in $files) {
    $from = [IO.Path]::Combine($folder, 'app', $n)
    $to = Join-Path $AppDir $n
    try {
      Copy-FileOver $from $to
      if ((Get-Sha $from) -ne (Get-Sha $to)) { throw 'the copy differs' }
    } catch { $problems.Add('app\' + $n + ': ' + $_.Exception.Message) }
  }
  $uninstall = Join-Path $folder 'Uninstall.cmd'
  if ([IO.File]::Exists($uninstall)) {
    try { Copy-FileOver $uninstall (Join-Path $RootDir 'Uninstall.cmd') } catch { $problems.Add('Uninstall.cmd: ' + $_.Exception.Message) }
  }
  , $problems.ToArray()
}

function Write-UpdaterResult([bool]$ok, [string]$reason) {
  $d = [ordered]@{ ok = $ok; from = $FromVersion; to = $ToVersion; time = (Get-Date).ToString('s'); reason = $reason; log = $script:logName }
  $temp = $UpdaterResult + '.tmp'
  [IO.File]::WriteAllText($temp, ($d | ConvertTo-Json -Compress), $utf8)
  Move-FileReplace $temp $UpdaterResult
}

# Why the update cannot run now (in the panel's language), or $null.
function Get-BusyReason {
  if ((Test-HostRunning) -or @(Get-ServerProcesses).Count -gt 0 -or @(Get-OtherEditionProcesses).Count -gt 0) {
    return (Get-LocalizedText 'Minecraft sunucusu çalışıyor; önce sunucuyu kapatın.' 'The Minecraft server is running; stop it first.')
  }
  if ((Test-UpdateRunning) -or (Test-AutoUpdateRunning)) { return (Get-LocalizedText 'Minecraft sunucusu güncelleniyor; bitince yeniden deneyin.' 'The Minecraft server is being updated; try again when it finishes.') }
  if (Test-MaintenanceRunning) { return (Get-LocalizedText 'Bir yedek geri yükleniyor; bitince yeniden deneyin.' 'A backup is being restored; try again when it finishes.') }
  if (Test-InternetOperationRunning) { return (Get-LocalizedText 'İnternetten katılım ayarlanıyor; bitince yeniden deneyin.' 'Online play is being set up; try again when it finishes.') }
  return $null
}

# Runs the update; returns $null on success or the reason it failed (the previous version is then back in place).
function Invoke-AppUpdate {
  if ($ToVersion -cnotmatch '^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}$') { return ('invalid version: ' + $ToVersion) }
  $source = [IO.Path]::GetFullPath($SourceFolder).TrimEnd('\')
  if (-not $source.StartsWith($UpdaterWorkDir + '\', [StringComparison]::OrdinalIgnoreCase)) { return ('the release folder is not inside ' + $UpdaterWorkDir) }
  $setupScript = Join-Path $source 'setup.ps1'
  $sourceVersion = $null
  try { $sourceVersion = ([IO.File]::ReadAllText((Join-Path $source 'app\VERSION'))).Trim() } catch { }
  if (-not [IO.File]::Exists($setupScript) -or $sourceVersion -cne $ToVersion) { return (Get-LocalizedText 'İndirilen sürümün dosyaları eksik.' 'The downloaded release is incomplete.') }

  # The panel sends its reply first (it started this script while answering the request).
  if ($PanelProcessId -gt 0) { Start-Sleep -Seconds 2 }
  $busy = Get-BusyReason
  if ($busy) { Write-UpdaterLog ('Refused: ' + $busy); return $busy }
  if (-not (Stop-PanelProcesses)) { return (Get-LocalizedText 'Panel kapatılamadı.' 'The panel could not be closed.') }
  Write-UpdaterLog 'Panel closed.'

  $script:snapshotFolder = Join-Path $UpdaterWorkDir ('rollback_' + [Guid]::NewGuid().ToString('N'))
  $script:snapshotFiles = Save-Snapshot $script:snapshotFolder
  Write-UpdaterLog ('Previous app files copied (' + $script:snapshotFiles.Count + ') to ' + $script:snapshotFolder)

  # Setup refuses to run while the AppUpdate lock is held, except when it was started by the process named here.
  $env:MSP_APP_UPDATER_PID = [string]$PID
  $language = Get-CurrentLanguage
  if ($language -cne 'en') { $language = 'tr' }
  $setupArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $setupScript, '-Folder', $RootDir, '-Language', $language,
                 '-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts')
  Write-UpdaterLog ('Running ' + $setupScript + ' -Folder ' + $RootDir + ' -Language ' + $language + ' -Silent -SkipServerDownload -SkipFirewall -SkipShortcuts')
  $code = -1
  $script:setupStarted = $true
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $UpdaterPsExe @setupArgs 2>&1 | ForEach-Object { Write-UpdaterLog ('setup: ' + [string]$_) }
    $code = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $old
    Remove-Item -LiteralPath 'Env:\MSP_APP_UPDATER_PID' -ErrorAction SilentlyContinue
  }
  Write-UpdaterLog ('setup.ps1 exit code: ' + $code)

  $reason = $null
  $exeVersion = $null
  try { $exeVersion = [Diagnostics.FileVersionInfo]::GetVersionInfo($PanelExe).ProductVersion } catch { }
  if ($code -ne 0) { $reason = (Get-LocalizedText 'Kurulum başarısız oldu (çıkış kodu ' 'Setup failed (exit code ') + $code + ')' }
  elseif ((Get-AppVersion) -cne $ToVersion) { $reason = (Get-LocalizedText 'app\VERSION yeni sürümü göstermiyor' 'app\VERSION does not show the new version') }
  elseif ($exeVersion -cne $ToVersion) { $reason = (Get-LocalizedText 'ServerPanel.exe yeni sürümle derlenmedi' 'ServerPanel.exe was not built with the new version') }
  if (-not $reason) { Write-UpdaterLog ('Updated to ' + $ToVersion + '.'); return $null }

  Write-UpdaterLog ('Failed: ' + $reason + '. Restoring the previous version.')
  $problems = @(Restore-Snapshot $script:snapshotFolder $script:snapshotFiles | ForEach-Object { $_ })
  if ($problems.Count -gt 0) {
    foreach ($p in $problems) { Write-UpdaterLog ('Restore problem: ' + $p) }
    $script:keepSnapshot = $true
    return ($reason + (Get-LocalizedText ('; önceki sürüm tam olarak geri yüklenemedi, Setup.cmd''yi yeniden çalıştırın (önceki dosyalar: ' + $script:snapshotFolder + ')') `
                                         ('; the previous version could not be fully restored, run Setup.cmd again (previous files: ' + $script:snapshotFolder + ')')))
  }
  Write-UpdaterLog 'Previous version restored.'
  return $reason
}

$created = $false
$lock = New-Object System.Threading.Mutex($true, $AppUpdateMutexName, [ref]$created)
if (-not $created) { $lock.Dispose(); exit 3 }   # another panel update is running
$script:snapshotFolder = $null
$script:snapshotFiles = @()
$script:keepSnapshot = $false
$script:setupStarted = $false
$failure = $null
try {
  Open-UpdaterLog
  Write-UpdaterLog ('Panel update ' + $FromVersion + ' -> ' + $ToVersion + ' (' + $SourceFolder + '), started by process ' + $PanelProcessId)
  try { $failure = Invoke-AppUpdate }
  catch {
    $failure = $_.Exception.Message
    Write-UpdaterLog ('Error: ' + $failure)
    if ($script:setupStarted -and $script:snapshotFiles.Count -gt 0) {
      $problems = @(Restore-Snapshot $script:snapshotFolder $script:snapshotFiles | ForEach-Object { $_ })
      foreach ($p in $problems) { Write-UpdaterLog ('Restore problem: ' + $p) }
      if ($problems.Count -gt 0) { $script:keepSnapshot = $true }
    }
  }
  try { Write-UpdaterResult (-not $failure) ([string]$failure) } catch { Write-UpdaterLog ('Could not write the result: ' + $_.Exception.Message) }
} finally {
  foreach ($d in @($SourceFolder, $(if (-not $script:keepSnapshot) { $script:snapshotFolder }))) {
    if (-not $d) { continue }
    try {
      $full = [IO.Path]::GetFullPath($d)
      if ($full.StartsWith($UpdaterWorkDir + '\', [StringComparison]::OrdinalIgnoreCase) -and [IO.Directory]::Exists($full)) { [IO.Directory]::Delete($full, $true) }
    } catch { Write-UpdaterLog ('Could not delete ' + $d + ': ' + $_.Exception.Message) }
  }
  $lock.ReleaseMutex()
  $lock.Dispose()
  if (-not $NoPanelStart -and [IO.File]::Exists($PanelExe) -and @(Get-PanelProcesses).Count -eq 0) {
    try {
      $psi = New-Object System.Diagnostics.ProcessStartInfo($PanelExe)
      $psi.Arguments = '--no-browser'
      $psi.WorkingDirectory = $AppDir
      $psi.UseShellExecute = $true
      $p = [System.Diagnostics.Process]::Start($psi)
      if ($p) { $p.Dispose() }
      Write-UpdaterLog 'Panel started.'
    } catch { Write-UpdaterLog ('Could not start the panel: ' + $_.Exception.Message) }
  }
  if ($script:logWriter) { $script:logWriter.Dispose() }
}
if ($failure) { exit 1 }
exit 0

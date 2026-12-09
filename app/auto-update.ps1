# Automatic server update before a start ("Keep the server up to date automatically" in the panel: AutoUpdateEnabled).
# While the setting is on, the panel's Start (from phones too) and the Start Server shortcut run this script instead of
# server-host.ps1:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<install folder>\app\auto-update.ps1" -Start
#  1. It takes its own lock (Local\MinecraftServerPanel.AutoUpdate); a second copy exits at once (the first one does the start).
#  2. It asks for the newest STABLE version of the current edition's server. Bedrock: Mojang's download links API (never a preview).
#     Java: java-update.ps1 -Check (only a newer Paper build of the installed Minecraft version; a Minecraft version change stays
#     the user's choice), plus Geyser and Floodgate while Geyser is on. When something is newer it runs the normal update script
#     (update.ps1 -Auto, java-update.ps1 -Auto, java-update.ps1 -Geyser -Auto), which makes a backup first and undoes every
#     change if anything fails.
#  3. It starts the server (server-host.ps1), also when the check or the update failed: the installed version then starts as before.
# A target that failed twice within 24 hours is skipped (no fail-start-fail loop). A stop request in the meantime
# (app\auto-update.cancel, written by the panel's Stop and the Stop Server shortcut) cancels the start, or stops the server right
# after it started. The computer is kept awake while it runs. Result: app\auto-update.json; log: app\logs\auto-update.log.
param(
  [switch]$Start,            # start the server afterwards
  [string]$Reason = 'start'  # why it runs (written to auto-update.json)
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'common.ps1')

$VersionsUrl = 'https://net-secondary.web.minecraft-services.net/api/v1.0/download/links'
$UserAgent = 'MinecraftServerPanel/3.0'
$UpdateScript = Join-Path $AppDir 'update.ps1'
$JavaUpdateScript = Join-Path $AppDir 'java-update.ps1'
$UpdateFile = Join-Path $AppDir 'update.json'
$VersionsJavaFile = Join-Path $AppDir 'versions-java.json'
$AutoLogFile = Join-Path $LogsDir 'auto-update.log'
$MaxFailures = 2            # failures of the same target within $FailureWindowHours before it is skipped
$FailureWindowHours = 24
$ChildLimitMinutes = 30     # an update still running after this is left alone (it may be moving files); no start then
$CheckLimitSeconds = 90     # java-update.ps1 -Check
$HostWaitSeconds = 30
$PowerShellExe = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

function Write-AutoLog([string]$m) {
  $line = '[' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
  try { [IO.File]::AppendAllText($AutoLogFile, $line + "`r`n", (New-Object Text.UTF8Encoding($false))) } catch { }
}

# Keeps the log small: above 256 KB only the last 300 lines stay.
function Limit-AutoLog {
  try {
    if ([IO.File]::Exists($AutoLogFile) -and (New-Object IO.FileInfo($AutoLogFile)).Length -gt 256KB) {
      $lines = [IO.File]::ReadAllLines($AutoLogFile, [Text.Encoding]::UTF8)
      [IO.File]::WriteAllLines($AutoLogFile, [string[]]($lines | Select-Object -Last 300), (New-Object Text.UTF8Encoding($false)))
    }
  } catch { }
}

# auto-update.json as a hashtable { Last; Failures = @{ <target key> = @{ Count; Last } } }; empty parts if missing or invalid.
function Read-AutoUpdateRecord {
  $r = @{ Last = $null; Failures = @{} }
  try {
    if (-not [IO.File]::Exists($AutoUpdateFile)) { return $r }
    $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($AutoUpdateFile, [Text.Encoding]::UTF8))
    if ($j -isnot [Management.Automation.PSCustomObject]) { return $r }
    $r.Last = $j.Last
    if ($j.Failures -is [Management.Automation.PSCustomObject]) {
      foreach ($p in $j.Failures.PSObject.Properties) {
        $count = 0; $time = $null
        try { $count = [int]$p.Value.Count; $time = [datetime]::Parse([string]$p.Value.Last, [Globalization.CultureInfo]::InvariantCulture) } catch { continue }
        $r.Failures[$p.Name] = @{ Count = $count; Last = $time }
      }
    }
  } catch { }
  return $r
}

function Save-AutoUpdateRecord($r) {
  $failures = [ordered]@{}
  foreach ($k in @($r.Failures.Keys | Sort-Object)) { $failures[$k] = [ordered]@{ Count = $r.Failures[$k].Count; Last = $r.Failures[$k].Last.ToString('s') } }
  $o = [ordered]@{ Last = $r.Last; Failures = $failures }
  $temp = $AutoUpdateFile + '.tmp'
  try { Write-FileDurable $temp (ConvertTo-Json -InputObject $o -Depth 6); Move-FileReplace $temp $AutoUpdateFile }
  catch { Write-AutoLog ('ERROR: auto-update.json: ' + $_.Exception.Message) }
}

# Has this target failed $MaxFailures times, the last time within $FailureWindowHours? (Older failures no longer count.)
function Test-TargetBlocked($failures, [string]$key, [datetime]$now) {
  if (-not $failures.ContainsKey($key)) { return $false }
  $f = $failures[$key]
  return ($f.Count -ge $MaxFailures -and $f.Last -gt $now.AddHours(-$FailureWindowHours))
}

function Add-TargetFailure($failures, [string]$key, [datetime]$now) {
  if ($failures.ContainsKey($key) -and $failures[$key].Last -gt $now.AddHours(-$FailureWindowHours)) { $failures[$key] = @{ Count = $failures[$key].Count + 1; Last = $now } }
  else { $failures[$key] = @{ Count = 1; Last = $now } }
}

# Runs a script hidden and waits for it (at most $limitSeconds). Returns the process, or $null if it could not be started.
function Invoke-HiddenScript([string]$script, [string]$arguments, [int]$limitSeconds) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PowerShellExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $script + '" ' + $arguments
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  $p = [System.Diagnostics.Process]::Start($psi)
  [void]$p.WaitForExit($limitSeconds * 1000)
  return $p
}

# What to update for the current edition: @{ Targets = @(@{ Key; Text; Script; Arguments }); Error; Old }.
# Bedrock: newer stable server than bedrock_server.exe. Java: newer Paper build of the installed Minecraft version (never a newer
# Minecraft version), then Geyser/Floodgate while Geyser is on.
function Get-AutoUpdatePlan([string]$edition) {
  $plan = @{ Targets = @(); Error = $null; Old = $null }
  try {
    if ($edition -ceq 'java') {
      $started = Get-Date
      $p = Invoke-HiddenScript $JavaUpdateScript '-Check' $CheckLimitSeconds
      if (-not $p.HasExited) { throw (Get-LocalizedText 'Sürüm denetimi zamanında bitmedi.' 'The version check did not finish in time.') }
      $v = $null
      try { $v = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($VersionsJavaFile, [Text.Encoding]::UTF8)) } catch { }
      $time = [datetime]::MinValue
      if (-not $v -or -not [datetime]::TryParse([string]$v.Time, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$time) -or $time -lt $started.AddSeconds(-2)) {
        throw (Get-LocalizedText 'Sürüm denetiminin sonucu okunamadı.' 'The result of the version check could not be read.')
      }
      if ($v.Error) { throw [string]$v.Error }
      if ($v.Installed -and $null -ne $v.InstalledBuild) { $plan.Old = 'Paper ' + [string]$v.Installed + ' #' + [string]$v.InstalledBuild }
      if ($v.Installed -and $null -ne $v.InstalledBuild -and $null -ne $v.LatestBuild -and [int]$v.LatestBuild -gt [int]$v.InstalledBuild) {
        $plan.Targets += @{ Key = 'java:' + [string]$v.Installed + '#' + [int]$v.LatestBuild; Text = 'Paper ' + [string]$v.Installed + ' #' + [int]$v.LatestBuild; Script = $JavaUpdateScript; Arguments = '-Panel -Auto' }
      }
      if ($v.GeyserUpdate -eq $true) {
        $plan.Targets += @{ Key = 'java:geyser'; Text = 'Geyser / Floodgate'; Script = $JavaUpdateScript; Arguments = '-Panel -Geyser -Auto' }
      }
    } else {
      if (-not (Test-Path -LiteralPath $ServerExe)) { throw (Get-LocalizedText 'Bedrock sunucusu kurulu değil.' 'The Bedrock server is not installed.') }
      $installed = (Get-Item -LiteralPath $ServerExe).VersionInfo.FileVersion
      $plan.Old = $installed
      $latest = Get-LatestBedrockServer $VersionsUrl $UserAgent 15
      if ([Version]$latest.Version -gt [Version]$installed) {
        $plan.Targets += @{ Key = 'bedrock:' + $latest.Version; Text = $latest.Version; Script = $UpdateScript; Arguments = '-Panel -Auto' }
      }
    }
  } catch { $plan.Error = $_.Exception.Message }
  return $plan
}

# Starts server-host.ps1 hidden (as start.ps1 does) and waits until it has written its status (it clears app\commands first, so a
# stop command written after that is not lost). Returns $true if the host runs.
function Start-ServerHost {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PowerShellExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $HostScript + '"'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $AppDir
  $hp = [System.Diagnostics.Process]::Start($psi)
  $end = (Get-Date).AddSeconds($HostWaitSeconds)
  do {
    Start-Sleep -Milliseconds 300
    $d = Read-Status
    if ($d -and $d.HostPid -eq $hp.Id -and $d.Log) { return $true }
  } while (-not $hp.HasExited -and (Get-Date) -lt $end)
  return (Test-HostRunning)
}

if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced by the tests: functions only

$created = $false
$mutex = New-Object System.Threading.Mutex($true, $AutoUpdateMutexName, [ref]$created)
if (-not $created) { $mutex.Dispose(); exit 0 }   # another copy runs and does the start

$exitCode = 0
$awake = $false
try {
  Initialize-Folders
  Limit-AutoLog
  Remove-Item -LiteralPath $AutoUpdateCancelFile -Force -ErrorAction SilentlyContinue   # left over from an earlier run
  try { Initialize-PowerApi; $awake = [MinecraftServerPanel.PowerApi]::PreventSleep() } catch { }
  $edition = Get-ServerEdition
  Use-Edition $edition
  $settings = Get-ManagementSettings
  $now = Get-Date
  $record = Read-AutoUpdateRecord
  $last = [ordered]@{ Time = $now.ToString('s'); Reason = $Reason; Edition = $edition; Result = 'off'; Message = $null; Old = $null; New = $null }
  Write-AutoLog ('--- ' + $Reason + ' (' + $edition + ')')

  try {
    if (-not $settings.AutoUpdateEnabled) {
      Write-AutoLog 'Automatic updates are off.'
    } elseif ((Test-HostRunning) -or (Get-ServerProcesses).Count -gt 0 -or (Test-UpdateRunning) -or (Test-MaintenanceRunning)) {
      $last.Result = 'busy'
      Write-AutoLog 'The server, an update or a restore is running; nothing to do.'
    } else {
      $plan = Get-AutoUpdatePlan $edition
      $last.Old = $plan.Old
      if ($plan.Error) {
        $last.Result = 'skipped'
        $last.Message = (Get-LocalizedText 'Güncellemeler denetlenemedi: {0}' 'Could not check for updates: {0}') -f $plan.Error
        Write-AutoLog ('Check failed: ' + $plan.Error)
      } elseif ($plan.Targets.Count -eq 0) {
        $last.Result = 'upToDate'
        Write-AutoLog ('Up to date (' + $plan.Old + ').')
      } else {
        $last.Result = 'upToDate'
        foreach ($t in $plan.Targets) {
          if ([IO.File]::Exists($AutoUpdateCancelFile)) { $last.Result = 'cancelled'; Write-AutoLog 'Stop requested; no more updates.'; break }
          if (Test-TargetBlocked $record.Failures $t.Key $now) {
            $last.Result = 'gaveUp'
            $last.New = $t.Text
            $last.Message = (Get-LocalizedText '{0} için otomatik güncelleme iki kez başarısız oldu; Sürüm kartından elle deneyin.' 'The automatic update to {0} failed twice; try it by hand in the Version card.') -f $t.Text
            Write-AutoLog ('Skipped (failed twice within 24 hours): ' + $t.Key)
            continue
          }
          Write-AutoLog ('Updating: ' + $t.Key)
          $p = Invoke-HiddenScript $t.Script $t.Arguments ($ChildLimitMinutes * 60)
          $u = $null
          try { $u = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($UpdateFile, [Text.Encoding]::UTF8)) } catch { }
          if (-not $p.HasExited) {
            $last.Result = 'failed'
            $last.Message = Get-LocalizedText 'Güncelleme 30 dakikada bitmedi; sunucu başlatılmadı.' 'The update did not finish within 30 minutes; the server was not started.'
            Write-AutoLog ('Still running after ' + $ChildLimitMinutes + ' minutes: ' + $t.Key)
            break
          }
          if ($u -and [int]$u.Pid -eq $p.Id -and [string]$u.Status -ceq 'done') {
            $last.Result = 'updated'
            $last.New = [string]$u.New
            $last.Message = [string]$u.Message
            $record.Failures.Remove($t.Key)
            Write-AutoLog ('Updated: ' + [string]$u.Message)
          } elseif ($u -and [int]$u.Pid -eq $p.Id -and [string]$u.Status -ceq 'upToDate') {
            Write-AutoLog ('Already up to date: ' + $t.Key)
          } else {
            $why = Get-LocalizedText 'güncelleme betiği çalışmadı' 'the update script did not run'
            if ($u -and [int]$u.Pid -eq $p.Id -and $u.Message) { $why = [string]$u.Message }
            if ($last.Result -cne 'updated') { $last.Result = 'failed' }
            $last.New = $t.Text
            $last.Message = $why
            Add-TargetFailure $record.Failures $t.Key $now
            Write-AutoLog ('Failed: ' + $t.Key + ': ' + $why)
          }
        }
      }
    }
  } catch {
    $last.Result = 'failed'
    $last.Message = $_.Exception.Message
    Write-AutoLog ('ERROR: ' + $_.Exception.Message)
  }

  if ($Start) {
    if ([IO.File]::Exists($AutoUpdateCancelFile)) {
      $last.Result = 'cancelled'
      Write-AutoLog 'Stop requested; the server was not started.'
    } elseif (Test-HostRunning) {
      Write-AutoLog 'The server was started in the meantime.'
    } elseif ((Test-UpdateRunning) -or (Test-MaintenanceRunning)) {
      Write-AutoLog 'An update or a restore is still running; the server was not started.'
    } elseif (Start-ServerHost) {
      Write-AutoLog 'Server started.'
      if ([IO.File]::Exists($AutoUpdateCancelFile)) { Write-CommandFile '__STOP__'; Write-AutoLog 'Stop requested while starting; stop sent.' }
    } else {
      $exitCode = 1
      Write-AutoLog 'The server could not be started.'
    }
  }
  $record.Last = $last
  Save-AutoUpdateRecord $record
} catch {
  $exitCode = 1
  Write-AutoLog ('ERROR: ' + $_.Exception.Message)
} finally {
  if ($awake) { try { [MinecraftServerPanel.PowerApi]::AllowSleep() } catch { } }
  Remove-Item -LiteralPath $AutoUpdateCancelFile -Force -ErrorAction SilentlyContinue
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $exitCode

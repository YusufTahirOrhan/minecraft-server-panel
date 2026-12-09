# auto-update.ps1 (automatic server update before a start) in a scratch install. Stub update.ps1, java-update.ps1 and
# server-host.ps1 record their calls; a LOOPBACK fake of Mojang's download links API (tests\ps\helpers.ps1 Start-HttpServer);
# a fake bedrock_server.exe with a file version. Cases: setting off, up to date (a newer preview is ignored), newer stable
# (update, then start), failed update (start anyway; counted; skipped after two), offline (start anyway), stop during the
# update (no start), stop while the server starts (stop sent), lock already held, an update or restore running, no -Start;
# Java: a newer Paper build of the same Minecraft version and Geyser, never a Minecraft version change. Idle restart: -CheckOnly
# (no lock, recent failures not offered) and -Reason idle -WaitHostPid (waits for the stopping host, honours a stop pressed meanwhile,
# carries the idle time to the new host). No network.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'auto-update'
. (Join-Path $PSScriptRoot 'helpers.ps1')
trap { Write-Host ('FAIL  unexpected error: ' + $_ + ' ' + $_.InvocationInfo.PositionMessage) -ForegroundColor Red; [Environment]::Exit(1) }   # the loopback fake would keep the process alive
$commonText = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$tag = [Guid]::NewGuid().ToString('N').Substring(0, 10)
$commonText = [regex]::Replace($commonText, "'Local\\MinecraftServerPanel\.(Host|Update|Restore|Panel|AutoUpdate)'", { param($m) "'Local\MSP-Test-" + $tag + '.' + $m.Groups[1].Value + "'" })
[IO.File]::WriteAllText($commonPath, $commonText, (New-Object Text.UTF8Encoding($true)))
. $commonPath
Check ($AutoUpdateMutexName -like 'Local\MSP-Test-*' -and $HostMutexName -like 'Local\MSP-Test-*' -and $UpdateMutexName -like 'Local\MSP-Test-*' -and $MaintenanceMutexName -like 'Local\MSP-Test-*') 'scratch common.ps1 uses unique test mutex names (AutoUpdate included)'
$utf8n = New-Object Text.UTF8Encoding($false)
$utf8b = New-Object Text.UTF8Encoding($true)
$PsExe = Join-Path $PSHOME 'powershell.exe'
$calls = Join-Path $work 'calls.txt'
$control = Join-Path $work 'control.json'
$autoScript = Join-Path $fakeApp 'auto-update.ps1'
$autoOriginal = [IO.File]::ReadAllText((Join-Path $Live 'auto-update.ps1'), [Text.Encoding]::UTF8)
$urlAnchor = "`$VersionsUrl = 'https://net-secondary.web.minecraft-services.net/api/v1.0/download/links'"
Check ($autoOriginal.Contains($urlAnchor)) 'auto-update.ps1 keeps the links API address in $VersionsUrl (patched here)'

function Set-LinksAddress([string]$url) { [IO.File]::WriteAllText($autoScript, $autoOriginal.Replace($urlAnchor, "`$VersionsUrl = '" + $url + "'"), $utf8b) }
function Set-Control($h) { [IO.File]::WriteAllText($control, (ConvertTo-Json -InputObject $h -Depth 5), $utf8n) }
function Set-Settings([string]$json) { [IO.File]::WriteAllText($ManagementSettingsFile, $json, $utf8n) }
function Get-Calls { if ([IO.File]::Exists($calls)) { return @([IO.File]::ReadAllLines($calls) | Where-Object { $_ }) } else { return @() } }
function Read-Record { try { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($AutoUpdateFile, [Text.Encoding]::UTF8))) } catch { return $null } }
function Get-LinksJson([string]$v) {
  # A newer PREVIEW build first: it must never be used.
  return '{"result":{"links":[{"downloadType":"serverBedrockPreviewWindows","downloadUrl":"https://www.minecraft.net/bedrockdedicatedserver/bin-win-preview/bedrock-server-1.26.90.20.zip"},' +
         '{"downloadType":"serverBedrockWindows","downloadUrl":"https://www.minecraft.net/bedrockdedicatedserver/bin-win/bedrock-server-' + $v + '.zip"}]}}'
}
# Runs auto-update.ps1 (default -Start), waits for it and for the stub host to end; returns the exit code (-99 on timeout).
function Invoke-AutoUpdate([string]$extra = '-Start') {
  Remove-Item -LiteralPath $calls -Force -ErrorAction SilentlyContinue
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PsExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $autoScript + '" ' + $extra
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $fakeApp
  $p = [System.Diagnostics.Process]::Start($psi)
  try {
    if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { }; return -99 }
    $p.WaitForExit()
    $end = (Get-Date).AddSeconds(15)
    while ((Test-HostRunning) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
    return $p.ExitCode
  } finally { $p.Dispose() }
}
# One Bedrock run against a loopback links API answering with version $v (or a closed port when $v is $null).
function Invoke-BedrockRun([string]$v, [string]$extra = '-Start') {
  $server = $null
  if ($v) { $server = Start-HttpServer @(@{ Status = 'HTTP/1.1 200 OK'; Body = (Get-LinksJson $v) }); Set-LinksAddress ($server.Address + '/links') }
  else { Set-LinksAddress ('http://127.0.0.1:' + $closedPort + '/links') }
  $code = Invoke-AutoUpdate $extra
  $records = @()
  if ($server) { $records = @(Stop-HttpServer $server) }
  return @{ Code = $code; Calls = @(Get-Calls); Record = (Read-Record); Requests = $records }
}

# ---- the real scripts refuse -Auto with an install or a Minecraft version change (before the stubs replace them) ----
Copy-Item -LiteralPath (Join-Path $Live 'java-update.ps1') -Destination (Join-Path $fakeApp 'java-update.ps1')
Remove-Item -LiteralPath (Join-Path $fakeApp 'update.json') -Force -ErrorAction SilentlyContinue
& $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $fakeApp 'update.ps1') -Panel -Auto -FirstInstall | Out-Null
$c1 = $LASTEXITCODE
& $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $fakeApp 'java-update.ps1') -Panel -Auto -Upgrade | Out-Null
$c2 = $LASTEXITCODE
& $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $fakeApp 'java-update.ps1') -Panel -Auto -FirstInstall | Out-Null
$c3 = $LASTEXITCODE
Check ($c1 -eq 1 -and $c2 -eq 1 -and $c3 -eq 1 -and -not (Test-Path -LiteralPath (Join-Path $fakeApp 'update.json'))) 'update.ps1 -Auto -FirstInstall and java-update.ps1 -Auto -Upgrade / -FirstInstall are refused before doing anything'

# ---- stubs and fixtures ----
$stubHead = ". (Join-Path `$PSScriptRoot 'common.ps1')`r`n`$c = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText('" + $control + "', [Text.Encoding]::UTF8))`r`n" +
            "function Add-Call([string]`$s) { [IO.File]::AppendAllText('" + $calls + "', `$s + [Environment]::NewLine) }`r`n"
$stubUpdateBody = @'
$m = New-Object System.Threading.Mutex($true, $UpdateMutexName)
try {
  if ($c.CancelDuringUpdate) { [IO.File]::WriteAllText($AutoUpdateCancelFile, 'x') }
  Start-Sleep -Milliseconds ([int]$c.UpdateDelayMs)
  $o = [ordered]@{ Status = [string]$c.UpdateStatus; Pid = $PID; Auto = $true; Old = 'old'; New = [string]$c.UpdateNew; Message = 'stub ' + [string]$c.UpdateStatus; End = (Get-Date).ToString('s') }
  [IO.File]::WriteAllText((Join-Path $AppDir 'update.json'), (ConvertTo-Json -InputObject $o))
} finally { $m.ReleaseMutex(); $m.Dispose() }
if ([string]$c.UpdateStatus -eq 'error') { exit 1 }
exit 0
'@
$stubUpdate = "param([switch]`$Panel, [switch]`$Auto, [switch]`$FirstInstall, [switch]`$SameVersion)`r`n" + $stubHead +
              "Add-Call ('update' + `$(if (`$Panel) { ' -Panel' }) + `$(if (`$Auto) { ' -Auto' }) + `$(if (`$FirstInstall) { ' -FirstInstall' }))`r`n" + $stubUpdateBody
$stubJava = "param([switch]`$Panel, [switch]`$Auto, [switch]`$Check, [switch]`$Geyser, [switch]`$Upgrade, [switch]`$FirstInstall)`r`n" + $stubHead +
            "Add-Call ('java-update' + `$(if (`$Panel) { ' -Panel' }) + `$(if (`$Check) { ' -Check' }) + `$(if (`$Geyser) { ' -Geyser' }) + `$(if (`$Upgrade) { ' -Upgrade' }) + `$(if (`$FirstInstall) { ' -FirstInstall' }) + `$(if (`$Auto) { ' -Auto' }))`r`n" +
            "if (`$Check) { `$v = `$c.JavaCheck; `$v | Add-Member -NotePropertyName Time -NotePropertyValue (Get-Date).ToString('s') -Force; [IO.File]::WriteAllText((Join-Path `$AppDir 'versions-java.json'), (ConvertTo-Json -InputObject `$v)); exit 0 }`r`n" + $stubUpdateBody
$stubHost = "param([string]`$IdleFrom = '')`r`n" + $stubHead + @'
$m = New-Object System.Threading.Mutex($true, $HostMutexName)
try {
  Add-Call ('host' + $(if ($IdleFrom) { ' -IdleFrom ' + $IdleFrom }))
  Initialize-Folders
  if ($c.CancelAtHostStart) { [IO.File]::WriteAllText($AutoUpdateCancelFile, 'x') }
  Get-ChildItem -LiteralPath $CommandsDir -Filter '*.cmd.txt' -ErrorAction SilentlyContinue | Remove-Item -Force   # as the real host does
  $log = Join-Path $LogsDir 'server_stub.log'
  [IO.File]::WriteAllText($log, 'stub')
  Write-Status @{ Status = 'running'; HostPid = $PID; Log = $log }
  $end = (Get-Date).AddSeconds(4)
  while ((Get-Date) -lt $end) {
    foreach ($f in @(Get-ChildItem -LiteralPath $CommandsDir -Filter '*.cmd.txt' -ErrorAction SilentlyContinue)) {
      if ([IO.File]::ReadAllText($f.FullName) -ceq '__STOP__') { Add-Call 'host-stop'; Remove-Item -LiteralPath $f.FullName -Force; $end = Get-Date }
    }
    Start-Sleep -Milliseconds 100
  }
  Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
} finally { $m.ReleaseMutex(); $m.Dispose() }
'@
[IO.File]::WriteAllText((Join-Path $fakeApp 'update.ps1'), $stubUpdate, $utf8b)
[IO.File]::WriteAllText((Join-Path $fakeApp 'java-update.ps1'), $stubJava, $utf8b)
[IO.File]::WriteAllText((Join-Path $fakeApp 'server-host.ps1'), $stubHost, $utf8b)

# bedrock_server.exe with file version 1.26.66.1 (only its version is read; it never runs)
Add-Type -TypeDefinition "using System.Reflection;`r`n[assembly: AssemblyFileVersion(`"1.26.66.1`")]`r`npublic static class FakeBds { public static void Main() { } }" -OutputAssembly $ServerExe -OutputType ConsoleApplication
Check ((Get-Item -LiteralPath $ServerExe).VersionInfo.FileVersion -ceq '1.26.66.1') 'fixture: fake bedrock_server.exe reports file version 1.26.66.1'
$defaultControl = @{ UpdateStatus = 'done'; UpdateNew = '1.26.70.3'; UpdateDelayMs = 200; CancelDuringUpdate = $false; CancelAtHostStart = $false; JavaCheck = $null }
Set-Control $defaultControl

# ---- pure helpers (dot-sourced: functions only) ----
. $autoScript
$now = Get-Date
$f = @{}
Check (-not (Test-TargetBlocked $f 'bedrock:1' $now)) 'Test-TargetBlocked: no failure -> not blocked'
Add-TargetFailure $f 'bedrock:1' $now
Check ($f['bedrock:1'].Count -eq 1 -and -not (Test-TargetBlocked $f 'bedrock:1' $now)) 'Add-TargetFailure: one failure counted; not blocked yet'
Add-TargetFailure $f 'bedrock:1' $now
Check ($f['bedrock:1'].Count -eq 2 -and (Test-TargetBlocked $f 'bedrock:1' $now) -and -not (Test-TargetBlocked $f 'bedrock:2' $now)) 'two failures within 24 hours -> that target is blocked, another target is not'
Check (-not (Test-TargetBlocked $f 'bedrock:1' $now.AddHours(25))) 'failures older than 24 hours no longer block'
$f2 = @{ 'bedrock:1' = @{ Count = 5; Last = $now.AddHours(-30) } }
Add-TargetFailure $f2 'bedrock:1' $now
Check ($f2['bedrock:1'].Count -eq 1) 'a new failure after the 24-hour window starts counting again at 1'
Check ((Test-TargetRecentFailure $f2 'bedrock:1' $now) -and -not (Test-TargetRecentFailure $f2 'bedrock:1' $now.AddHours(25)) -and -not (Test-TargetRecentFailure $f2 'bedrock:9' $now)) 'Test-TargetRecentFailure: one failure within 24 hours counts (an idle restart is not done for it)'
$isoNow = Get-Date -Year 2027 -Month 3 -Day 1 -Hour 12 -Minute 0 -Second 0 -Millisecond 0
Check ((Get-IdleSinceArgument '2027-03-01T11:45:00' $isoNow) -ceq '2027-03-01T11:45:00' -and $null -eq (Get-IdleSinceArgument '2027-03-01T12:30:00' $isoNow) -and $null -eq (Get-IdleSinceArgument '2027-02-27T11:00:00' $isoNow) -and $null -eq (Get-IdleSinceArgument 'x; calc' $isoNow) -and $null -eq (Get-IdleSinceArgument '' $isoNow)) 'Get-IdleSinceArgument: a time within the last day passes (s format); future, too old, junk and empty give nothing'

# ---- Bedrock ----
Set-Settings '{"Language":"en"}'
$r = Invoke-BedrockRun $null
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'host' -and $r.Record.Last.Result -ceq 'off') 'setting off: no check, no update; the server starts' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
Check (-not (Test-AutoUpdateRunning) -and -not [IO.File]::Exists($AutoUpdateCancelFile)) 'after a run: the lock is released and no cancel file is left'

Set-Settings '{"Language":"en","AutoUpdateEnabled":true}'
$r = Invoke-BedrockRun '1.26.66.1'
$ua = @($r.Requests | Where-Object { $_.Headers -match '(?im)^User-Agent:\s*MinecraftServerPanel/3\.0' }).Count
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'host' -and $r.Record.Last.Result -ceq 'upToDate' -and $r.Requests.Count -eq 1 -and $ua -eq 1) 'up to date (a newer PREVIEW is ignored): one API request, no update; the server starts' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result + ' requests=' + $r.Requests.Count)

Remove-Item -LiteralPath (Join-Path $LogsDir 'auto-update.log') -Force -ErrorAction SilentlyContinue
$r = Invoke-BedrockRun '1.26.70.3'
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'update -Panel -Auto,host' -and $r.Record.Last.Result -ceq 'updated' -and $r.Record.Last.New -ceq '1.26.70.3' -and $r.Record.Last.Old -ceq '1.26.66.1') 'newer stable: update.ps1 -Panel -Auto first, then the server starts; result updated (old/new recorded)' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
$logText = ''; try { $logText = [IO.File]::ReadAllText((Join-Path $LogsDir 'auto-update.log'), [Text.Encoding]::UTF8) } catch { }
Check ($logText -like '*Updating: bedrock:1.26.70.3*' -and $logText -like '*Server started.*') 'logs\auto-update.log records the update and the start'

$ctl = $defaultControl.Clone(); $ctl.UpdateStatus = 'error'; Set-Control $ctl
$r = Invoke-BedrockRun '1.26.70.3'
$fail = $r.Record.Failures.'bedrock:1.26.70.3'
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'update -Panel -Auto,host' -and $r.Record.Last.Result -ceq 'failed' -and $r.Record.Last.Message -ceq 'stub error' -and $fail.Count -eq 1) 'failed update: the server still starts with the installed version; failure 1 recorded' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
$r = Invoke-BedrockRun '1.26.70.3'
Check (($r.Calls -join ',') -ceq 'update -Panel -Auto,host' -and $r.Record.Failures.'bedrock:1.26.70.3'.Count -eq 2) 'second failure: counted (2)'
$r = Invoke-BedrockRun '1.26.70.3'
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'host' -and $r.Record.Last.Result -ceq 'gaveUp' -and $r.Record.Last.Message -like '*1.26.70.3*failed twice*') 'after two failures within 24 hours that version is skipped (no fail-start loop); the server starts' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result + ' ' + $r.Record.Last.Message)
$r = Invoke-BedrockRun '1.26.70.4'
Check (($r.Calls -join ',') -ceq 'update -Panel -Auto,host') 'a newer version than the blocked one is tried again'
$ctl.UpdateStatus = 'done'; Set-Control $ctl
$r = Invoke-BedrockRun '1.26.70.4'
Check ($r.Record.Last.Result -ceq 'updated' -and $null -eq $r.Record.Failures.'bedrock:1.26.70.4' -and $r.Record.Failures.'bedrock:1.26.70.3'.Count -eq 2) 'a successful update clears that target''s failures (others stay until they expire)'

$r = Invoke-BedrockRun $null
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'host' -and $r.Record.Last.Result -ceq 'skipped' -and $r.Record.Last.Message -like 'Could not check for updates*') 'offline: the check fails, the server starts anyway (result skipped)' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result + ' ' + $r.Record.Last.Message)

$ctl = $defaultControl.Clone(); $ctl.CancelDuringUpdate = $true; Set-Control $ctl
$r = Invoke-BedrockRun '1.26.70.5'
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq 'update -Panel -Auto' -and $r.Record.Last.Result -ceq 'cancelled' -and -not [IO.File]::Exists($AutoUpdateCancelFile)) 'stop during the update: the update finishes, the server is NOT started; the cancel file is removed' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)

$ctl = $defaultControl.Clone(); $ctl.CancelAtHostStart = $true; Set-Control $ctl
$r = Invoke-BedrockRun '1.26.66.1'
Check (($r.Calls -join ',') -ceq 'host,host-stop') 'stop while the server starts up: a stop command is sent after the host is ready (not cleared by its start)' ($r.Calls -join ',')
Set-Control $defaultControl

$recordBefore = [IO.File]::ReadAllText($AutoUpdateFile)
$held = New-Object System.Threading.Mutex($true, $AutoUpdateMutexName)
try { $r = Invoke-BedrockRun $null } finally { $held.ReleaseMutex(); $held.Dispose() }
Check ($r.Code -eq 0 -and $r.Calls.Count -eq 0 -and [IO.File]::ReadAllText($AutoUpdateFile) -ceq $recordBefore) 'lock already held: exits at once (the other copy does the start); nothing recorded'

$held = New-Object System.Threading.Mutex($true, $UpdateMutexName)
try { $r = Invoke-BedrockRun $null } finally { $held.ReleaseMutex(); $held.Dispose() }
Check ($r.Calls.Count -eq 0 -and $r.Record.Last.Result -ceq 'busy') 'a manual update running: no check, no update, no start (result busy)' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
$held = New-Object System.Threading.Mutex($true, $MaintenanceMutexName)
try { $r = Invoke-BedrockRun $null } finally { $held.ReleaseMutex(); $held.Dispose() }
Check ($r.Calls.Count -eq 0 -and $r.Record.Last.Result -ceq 'busy') 'a restore running: no update and no start'

$r = Invoke-BedrockRun '1.26.66.1' ''
Check ($r.Code -eq 0 -and $r.Calls.Count -eq 0 -and $r.Record.Last.Result -ceq 'upToDate') 'without -Start: only checks (no start)'

# ---- idle restart to update: -CheckOnly (asked by the running host) and -Reason idle -WaitHostPid ----
Set-Settings '{"Language":"en","AutoUpdateEnabled":true,"AutoUpdateRestartEnabled":true}'
Set-Control $defaultControl
function Read-Check { try { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($AutoUpdateCheckFile, [Text.Encoding]::UTF8))) } catch { return $null } }
Remove-Item -LiteralPath $AutoUpdateCheckFile -Force -ErrorAction SilentlyContinue
$recordBefore = [IO.File]::ReadAllText($AutoUpdateFile)
$held = New-Object System.Threading.Mutex($true, $AutoUpdateMutexName)
try { $r = Invoke-BedrockRun '1.26.70.9' '-CheckOnly' } finally { $held.ReleaseMutex(); $held.Dispose() }
$chk = Read-Check
Check ($r.Code -eq 0 -and $r.Calls.Count -eq 0 -and $chk.Available -eq $true -and $chk.Target -ceq '1.26.70.9' -and $chk.Key -ceq 'bedrock:1.26.70.9' -and $chk.Edition -ceq 'bedrock' -and -not $chk.Error -and $null -eq $chk.LastIdle) '-CheckOnly: newer version -> auto-update-check.json Available, Target, Key; nothing installed or started' (($r.Calls -join ',') + ' ' + ($chk | ConvertTo-Json -Compress))
Check ([IO.File]::ReadAllText($AutoUpdateFile) -ceq $recordBefore) '-CheckOnly takes no lock (runs while the AutoUpdate lock is held) and leaves auto-update.json alone'
$r = Invoke-BedrockRun '1.26.70.3' '-CheckOnly'
$chk = Read-Check
Check ($chk.Available -eq $false -and $null -eq $chk.Target -and -not $chk.Error) '-CheckOnly: a version that failed within 24 hours is not offered for an idle restart' ($chk | ConvertTo-Json -Compress)
$r = Invoke-BedrockRun '1.26.66.1' '-CheckOnly'
Check ((Read-Check).Available -eq $false) '-CheckOnly: up to date -> not available'
$r = Invoke-BedrockRun $null '-CheckOnly'
$chk = Read-Check
Check ($r.Code -eq 0 -and $chk.Available -eq $false -and $chk.Error) '-CheckOnly offline: not available, the error is recorded' ($chk | ConvertTo-Json -Compress)

# Runs -Start -Reason idle -WaitHostPid while this test holds the Host lock (the stopping server manager); $during runs while it
# waits; then the lock is released and the run is awaited.
$idleTime = (Get-Date).AddMinutes(-15).ToString('s')
function Invoke-IdleRun([string]$v, [scriptblock]$during, [string]$idleSince = $idleTime) {
  Remove-Item -LiteralPath $calls -Force -ErrorAction SilentlyContinue
  $server = Start-HttpServer @(@{ Status = 'HTTP/1.1 200 OK'; Body = (Get-LinksJson $v) }); Set-LinksAddress ($server.Address + '/links')
  $hostLock = New-Object System.Threading.Mutex($true, $HostMutexName)
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PsExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $autoScript + '" -Start -Reason idle -WaitHostPid 4242' + $(if ($idleSince) { ' -IdleFrom ' + $idleSince } else { '' })
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.WorkingDirectory = $fakeApp
  $p = [System.Diagnostics.Process]::Start($psi)
  $o = @{ Locked = $false; Waiting = -1 }
  try {
    $end = (Get-Date).AddSeconds(30)
    while (-not (Test-AutoUpdateRunning) -and -not $p.HasExited -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
    Start-Sleep -Milliseconds 800
    $o.Locked = (Test-AutoUpdateRunning); $o.Waiting = @(Get-Calls).Count
    if ($during) { & $during }
  } finally { $hostLock.ReleaseMutex(); $hostLock.Dispose() }
  if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { } }
  $end = (Get-Date).AddSeconds(15)
  while ((Test-HostRunning) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
  [void](Stop-HttpServer $server)
  $o.Code = $p.ExitCode; $p.Dispose()
  $o.Calls = @(Get-Calls); $o.Record = (Read-Record)
  return $o
}
$r = Invoke-IdleRun '1.26.70.9' $null
Check ($r.Locked -and $r.Waiting -eq 0) 'idle: while the old server manager still runs (backup), it holds the AutoUpdate lock and waits; nothing runs yet' ('locked=' + $r.Locked + ' calls=' + $r.Waiting)
Check ($r.Code -eq 0 -and ($r.Calls -join ',') -ceq ('update -Panel -Auto,host -IdleFrom ' + $idleTime) -and $r.Record.Last.Reason -ceq 'idle' -and $r.Record.Last.Result -ceq 'updated') 'idle: after it finished: update, then the server starts again with the idle time carried over' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
$lastIdle = [datetime]::MinValue
Check ([datetime]::TryParse([string]$r.Record.LastIdle, [ref]$lastIdle) -and $lastIdle -gt (Get-Date).AddMinutes(-5)) 'idle: LastIdle recorded in auto-update.json (at most one idle restart in 6 hours)' ([string]$r.Record.LastIdle)
$r = Invoke-BedrockRun '1.26.70.9' '-CheckOnly'
Check ((Read-Check).LastIdle -ceq [string]$r.Record.LastIdle -and (Read-Check).LastIdle) '-CheckOnly passes LastIdle on to the host'

$r = Invoke-IdleRun '1.26.70.10' { Write-CommandFile '__STOP__' }
Check ($r.Calls.Count -eq 0 -and $r.Record.Last.Result -ceq 'cancelled' -and $r.Record.Last.Reason -ceq 'idle' -and -not [IO.File]::Exists($AutoUpdateCancelFile)) 'idle: Stop pressed while the old server manager was backing up (a stop command nobody read): no update, no restart' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
Get-ChildItem -LiteralPath $CommandsDir -Filter '*.cmd.txt' -ErrorAction SilentlyContinue | Remove-Item -Force
$r = Invoke-IdleRun '1.26.70.10' { [IO.File]::WriteAllText($AutoUpdateCancelFile, (Get-Date).ToString('s')) }
Check ($r.Calls.Count -eq 0 -and $r.Record.Last.Result -ceq 'cancelled' -and -not [IO.File]::Exists($AutoUpdateCancelFile)) 'idle: Stop pressed while it waits (cancel file written after it began, so not cleared as a leftover): no update, no restart' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
$r = Invoke-IdleRun '1.26.66.1' $null '2099-01-01T00:00:00'
Check (($r.Calls -join ',') -ceq 'host' -and $r.Record.Last.Result -ceq 'upToDate') 'idle: nothing newer any more -> just started again; an invalid idle time is not passed on' (($r.Calls -join ',') + ' ' + $r.Record.Last.Result)
Set-Settings '{"Language":"en","AutoUpdateEnabled":true}'

# ---- Java ----
Set-Settings '{"Language":"en","AutoUpdateEnabled":true,"ServerEdition":"java"}'
$java = @{ Installed = '26.3'; InstalledBuild = 273; LatestBuild = 280; LatestMinecraft = '26.4'; LatestMinecraftBuild = 5; Error = $null; GeyserUpdate = $true }
$ctl = $defaultControl.Clone(); $ctl.JavaCheck = $java; $ctl.UpdateNew = 'Paper 26.3 #280'; Set-Control $ctl
$code = Invoke-AutoUpdate
$calls1 = @(Get-Calls) -join ','
$rec = Read-Record
Check ($code -eq 0 -and $calls1 -ceq 'java-update -Check,java-update -Panel -Auto,java-update -Panel -Geyser -Auto,host' -and $rec.Last.Result -ceq 'updated' -and $rec.Last.Old -ceq 'Paper 26.3 #273') 'Java: -Check, then the newer Paper build of the SAME Minecraft version, then Geyser, then the start' $calls1
Check ($calls1 -notlike '*-Upgrade*') 'Java: a newer Minecraft version is never installed automatically (no -Upgrade)'
$java.LatestBuild = 273; $java.GeyserUpdate = $false; $ctl.JavaCheck = $java; Set-Control $ctl
$code = Invoke-AutoUpdate
Check ((@(Get-Calls) -join ',') -ceq 'java-update -Check,host' -and (Read-Record).Last.Result -ceq 'upToDate') 'Java: only a newer Minecraft version available -> nothing installed, result upToDate' (@(Get-Calls) -join ',')
$java.GeyserUpdate = $null; $java.Error = 'offline'; $ctl.JavaCheck = $java; Set-Control $ctl
$code = Invoke-AutoUpdate
Check ((@(Get-Calls) -join ',') -ceq 'java-update -Check,host' -and (Read-Record).Last.Result -ceq 'skipped') 'Java: check error -> skipped, the server starts anyway'

Write-Outcome

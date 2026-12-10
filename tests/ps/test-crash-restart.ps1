# Crash auto-restart (CrashRestartEnabled): the pure verdict and stop-line checks of server-host.ps1, then the host run for real
# in Java mode with the FAKE java.exe (tests\ps\fake-java.cs): a crash with the setting off, a crash that is restarted (players,
# statistics, status 'restarting'), the server's own stop, a stop request during the wait, the limit, a first start that never
# became ready, and a typed 'stop'; the backup made after a crash of a ready server (Kind crash; no second one when the restart
# is cancelled). The scratch common.ps1 copy uses unique mutex names and a short restart delay.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'crash-restart'
$commonText = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$tag = [Guid]::NewGuid().ToString('N').Substring(0, 10)
$commonText = [regex]::Replace($commonText, "'Local\\MinecraftServerPanel\.(Host|Update|Restore|Panel)'", { param($m) "'Local\MSP-Test-" + $tag + '.' + $m.Groups[1].Value + "'" })
Check ($commonText.Contains('$CrashRestartDelaySeconds = 10') -and $commonText.Contains('$CrashRestartLimit = 3') -and $commonText.Contains('$CrashRestartWindowMinutes = 30')) 'common.ps1: limit 3 in 30 minutes, 10 s delay'
$commonText = $commonText.Replace('$CrashRestartDelaySeconds = 10', '$CrashRestartDelaySeconds = 3')
[IO.File]::WriteAllText($commonPath, $commonText, (New-Object Text.UTF8Encoding($true)))
. (Join-Path $fakeApp 'java.ps1')
Use-Edition 'java'
$utf8n = New-Object Text.UTF8Encoding($false)
$PsExe = Join-Path $PSHOME 'powershell.exe'

# ================= pure functions (cut out of server-host.ps1) =================
$hostAst = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$null, [ref]$null)
foreach ($n in 'Get-CrashRestartVerdict', 'Test-ServerStopLine') {
  $fd = $hostAst.Find({ param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -eq $n }, $true)
  Check ($null -ne $fd) ('server-host.ps1 defines ' + $n)
  if ($fd) { . ([scriptblock]::Create($fd.Extent.Text)) }
}
$now = Get-Date '2026-12-09T12:00:00'
Check ((Get-CrashRestartVerdict $true $false $false $false $true $false @() $now) -ceq 'restart') 'verdict: on, ready, first crash -> restart'
Check ((Get-CrashRestartVerdict $false $false $false $false $true $false @() $now) -ceq 'off') 'verdict: setting off -> off'
Check ((Get-CrashRestartVerdict $true $true $false $false $true $false @() $now) -ceq 'expected') 'verdict: a stop request -> expected'
Check ((Get-CrashRestartVerdict $true $false $true $false $true $false @() $now) -ceq 'expected') 'verdict: Windows shutting down -> expected'
Check ((Get-CrashRestartVerdict $true $false $false $true $true $false @() $now) -ceq 'expected') 'verdict: the server printed its stop lines -> expected'
Check ((Get-CrashRestartVerdict $true $false $false $false $false $false @() $now) -ceq 'notready') 'verdict: never ready on the first start -> notready'
Check ((Get-CrashRestartVerdict $true $false $false $false $false $true @($now.AddMinutes(-1)) $now) -ceq 'restart') 'verdict: a restart attempt that crashed before ready -> restart'
$three = @($now.AddMinutes(-29), $now.AddMinutes(-10), $now.AddMinutes(-1))
Check ((Get-CrashRestartVerdict $true $false $false $false $true $true $three $now) -ceq 'limit') 'verdict: 3 crashes in the last 30 minutes -> limit'
$old = @($now.AddMinutes(-31), $now.AddMinutes(-10), $now.AddMinutes(-1))
Check ((Get-CrashRestartVerdict $true $false $false $false $true $true $old $now) -ceq 'restart') 'verdict: a crash older than 30 minutes does not count'
Check ((Get-CrashRestartVerdict $true $false $false $false $true $true @($now.AddMinutes(5), $now.AddMinutes(6), $now.AddMinutes(7)) $now) -ceq 'restart') 'verdict: times in the future (clock changed) do not count'
Check ((Get-CrashRestartVerdict $false $true $false $false $true $false @() $now) -ceq 'expected') 'verdict: a stop request is expected even with the setting off'
$script:javaMode = $false
Check ((Test-ServerStopLine '[2026-12-09 10:00:00:123 INFO] Stopping server...') -and (Test-ServerStopLine 'Quit correctly') -and (Test-ServerStopLine '[2026-12-09 10:00:01:000 INFO] Quit correctly')) 'stop lines: Bedrock "Stopping server..." and "Quit correctly"'
Check (-not (Test-ServerStopLine '[2026-12-09 10:00:00:123 INFO] Player disconnected: Stopping server..., xuid: 1') -and -not (Test-ServerStopLine '[2026-12-09 10:00:00:123 INFO] Server started.')) 'stop lines: other Bedrock lines do not match'
$script:javaMode = $true
Check ((Test-ServerStopLine '[10:00:00 INFO]: Stopping the server') -and (Test-ServerStopLine '[10:00:00 INFO]: Stopping server')) 'stop lines: Paper "Stopping the server" / "Stopping server"'
Check (-not (Test-ServerStopLine '[10:00:00 INFO]: <Alex> Stopping the server') -and -not (Test-ServerStopLine '[10:00:00 INFO]: [Not Secure] <Alex> Stopping the server')) 'stop lines: chat cannot fake the Paper stop line'

# ================= scratch Java install =================
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $JavaExe))
$src = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fake-java.cs'))
Add-Type -TypeDefinition $src -OutputAssembly $JavaExe -OutputType ConsoleApplication -ReferencedAssemblies System.Core
Check (Test-Path -LiteralPath $JavaExe) 'fake java.exe compiled into the scratch install'
[IO.File]::WriteAllBytes($PaperJar, [byte[]](0x50, 0x4B, 3, 4))
[IO.File]::WriteAllText($PaperInfoFile, '{"MinecraftVersion":"26.3","Build":273,"Sha256":"00","JavaMajor":25,"Flags":[],"Runtime":"jdk-25.0.1+8"}', $utf8n)
Write-JavaEula (Join-Path $JavaDir 'eula.txt')
[void](Write-JavaDefaultProperties $PropertiesFile)
[void][IO.Directory]::CreateDirectory((Join-Path $JavaWorldsDir 'world'))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\level.dat'), [byte[]](1, 2, 3, 4))
$record = Join-Path $work 'fake-java-record.txt'
$crashFile = Join-Path $work 'crash-on-start.txt'
$env:FAKE_JAVA_LOG = $record
$env:FAKE_JAVA_MODE = 'normal'
$env:FAKE_JAVA_CRASH_FILE = $crashFile

function Set-TestSettings([bool]$on) {
  $j = '{"ServerEdition":"java","JavaMemoryMB":2048,"InternetEnabled":false,"AutoShutdownMinutes":0,"WelcomeEnabled":false,"Language":"en","CrashRestartEnabled":' + $(if ($on) { 'true' } else { 'false' }) + '}'
  [IO.File]::WriteAllText($ManagementSettingsFile, $j, $utf8n)
}
function Start-TestHost {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PsExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $fakeApp 'server-host.ps1') + '"'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $fakeApp
  return [System.Diagnostics.Process]::Start($psi)
}
function Read-StatusNow { try { return ([IO.File]::ReadAllText($StatusFile, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null } }
function Wait-Until([scriptblock]$cond, [int]$seconds = 30) {
  $end = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $end) { if (& $cond) { return $true }; Start-Sleep -Milliseconds 100 }
  return $false
}
function Read-RecordShared { $fs = New-Object IO.FileStream($record, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete'); try { return (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() } }
# The fake server appends to the record while the test reads it: share the file and retry while it is busy.
function Get-RecordText { for ($i = 0; $i -lt 50; $i++) { if (-not [IO.File]::Exists($record)) { return '' }; try { return (Read-RecordShared) } catch { Start-Sleep -Milliseconds 20 } }; if ([IO.File]::Exists($record)) { return (Read-RecordShared) } else { return '' } }
function Get-Count([string]$text, [string]$part) { return ([regex]::Matches($text, [regex]::Escape($part))).Count }
function Get-HostLog { $l = Get-ChildItem -LiteralPath $LogsDir -Filter 'server_*.log' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1; if (-not $l) { return '' }; $fs = New-Object IO.FileStream($l.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete'); try { return (New-Object IO.StreamReader($fs, $utf8n)).ReadToEnd() } finally { $fs.Dispose() } }
function Stop-FakeJava { Get-Process -Name 'java' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $JavaExe } | Stop-Process -Force -ErrorAction SilentlyContinue }
function Read-LastShutdown { return ([IO.File]::ReadAllText($LastShutdownFile) | ConvertFrom-Json) }
# Starts a host session and waits until the server is ready; the record, logs and last summary of the previous run are cleared.
function Start-Run([bool]$on, [string]$label) {
  Set-TestSettings $on
  Remove-Item -LiteralPath $record, $LastShutdownFile -Force -ErrorAction SilentlyContinue
  Get-ChildItem -LiteralPath $LogsDir -Filter 'server_*.log' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
  $h = Start-TestHost
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' }) ($label + ': host reaches running')
  return $h
}
function Stop-Run($h, [string]$label) {
  $ok = $h.WaitForExit(60000)
  if (-not $h.HasExited) { try { $h.Kill() } catch { } }
  Stop-FakeJava
  Check $ok ($label + ': host exits')
}
$backups = { @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip' -ErrorAction SilentlyContinue).Count }
$crashBackups = { @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter 'backup_*.zip' -ErrorAction SilentlyContinue | Where-Object { (Get-BackupKind $_.FullName) -ceq 'crash' }).Count }

# ================= A: setting off -> not restarted (today's behaviour) =================
$before = & $backups
$h = Start-Run $false 'A'
try {
  Write-CommandFile 'test-crash'
  Stop-Run $h 'A (crash, setting off)'
} finally { if (-not $h.HasExited) { $h.Kill() }; Stop-FakeJava }
$r = Get-RecordText
$ls = Read-LastShutdown
Check ((Get-Count $r 'START=ok') -eq 1) 'A: the server was started once'
Check ($ls.ExitCode -eq 7 -and @($ls.Crashes).Count -eq 0 -and -not $ls.RestartGaveUp -and $ls.Backup) ('A: last-shutdown: exit code 7, no crashes recorded, backup made: ' + ($ls | ConvertTo-Json -Compress -Depth 4))
Check ((& $backups) -eq $before + 1) 'A: one backup'
Check ((Get-HostLog).Contains('WARNING: the server stopped without a shutdown request.')) 'A: log warns about the stop without a request'

# ================= B: crash restarted; then the server's own stop =================
$before = & $backups
$crashBefore = & $crashBackups
$h = Start-Run $true 'B'
try {
  $pid1 = (Read-StatusNow).ServerPid
  Write-CommandFile 'test-join Alex'
  Check (Wait-Until { $s = Read-StatusNow; $s -and @($s.Players) -contains 'Alex' }) 'B: Alex online'
  Write-CommandFile 'test-crash'
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'restarting' } 15) 'B: status restarting after the crash'
  $s = Read-StatusNow
  Check ($s.Restarts -eq 1 -and $s.LastCrash.ExitCode -eq 7 -and $s.LastCrash.Time -and $null -eq $s.Ready -and $null -eq $s.ServerPid -and @($s.Players).Count -eq 0) ('B: status.json while waiting: ' + ($s | Select-Object Status, Restarts, LastCrash, Ready, ServerPid, Players | ConvertTo-Json -Compress -Depth 3))
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'running' } 30) 'B: running again after the wait'
  $s = Read-StatusNow
  Check ($s.ServerPid -gt 0 -and $s.ServerPid -ne $pid1 -and $s.Restarts -eq 1 -and $s.Ready) ('B: new server process ' + $s.ServerPid + ' (was ' + $pid1 + ')')
  $sess = [IO.File]::ReadAllText((Join-Path $StatsDir 'sessions.jsonl'))
  Check ($sess -match '"N":"Alex"' -and $sess -match '"How":"crash"') ('B: statistics: Alex''s session closed with How crash: ' + $sess.Trim())
  Write-CommandFile 'test-selfstop'
  Stop-Run $h 'B (own stop after the restart)'
} finally { if (-not $h.HasExited) { $h.Kill() }; Stop-FakeJava }
$r = Get-RecordText
$ls = Read-LastShutdown
Check ((Get-Count $r 'START=ok') -eq 2) 'B: the server was started twice (the own stop was not restarted)'
Check (@($ls.Crashes).Count -eq 1 -and @($ls.Crashes)[0].ExitCode -eq 7 -and -not $ls.RestartGaveUp -and $ls.Backup -and @($ls.Errors).Count -eq 0) ('B: last-shutdown: one crash, backup made: ' + ($ls | ConvertTo-Json -Compress -Depth 4))
Check ((& $backups) -eq $before + 2 -and (& $crashBackups) -eq $crashBefore + 1) 'B: two backups: one after the crash (Kind crash), one at the stop'
Check ((Get-BackupKind ([string]$ls.Backup)) -ceq 'stop') 'B: the stop backup (the server was ready again) is a normal one'
$log = Get-HostLog
Check ($log -match 'Backup made after the crash: .*backup_[0-9_-]+\.zip' -and $log.IndexOf('Backup made after the crash') -lt $log.IndexOf('The server was started again')) 'B: log: the crash backup is made before the restart'
Check ($log.Contains('The server stopped unexpectedly (exit code 7); restarting in 3 seconds (1/3).') -and $log -match 'The server was started again \(PID \d+\)\.') 'B: log: crash and restart lines'
Check (-not $log.Contains('without a shutdown request') -and $log.Contains('The server stopped by its own stop command (/stop in the game or on the console).')) 'B: the own stop (op /stop) is not called a crash'
Check (-not [IO.File]::Exists($StatusFile) -and -not [IO.File]::Exists($PositionsFile)) 'B: status.json and positions.json removed'

# ================= C: a stop request during the wait cancels the restart =================
$before = & $backups
$crashBefore = & $crashBackups
$h = Start-Run $true 'C'
try {
  Write-CommandFile 'test-crash'
  Check (Wait-Until { $s = Read-StatusNow; $s -and $s.Status -eq 'restarting' } 15) 'C: status restarting'
  Write-CommandFile "say hello`n__STOP__"
  Stop-Run $h 'C (stop during the wait)'
} finally { if (-not $h.HasExited) { $h.Kill() }; Stop-FakeJava }
$r = Get-RecordText
$ls = Read-LastShutdown
$log = Get-HostLog
Check ((Get-Count $r 'START=ok') -eq 1 -and -not $r.Contains('IN=say hello')) 'C: not started again; the command was not sent'
Check ($log.Contains('A stop was requested; the server was not restarted.') -and $log.Contains('The server is waiting to restart; command not sent: say hello')) 'C: log: cancelled, command not sent'
Check (@($ls.Crashes).Count -eq 1 -and $ls.Backup -and ((& $backups) -eq $before + 1) -and (& $crashBackups) -eq $crashBefore + 1) ('C: the crashed world (it had been ready) is backed up once, after the crash: ' + ($ls | ConvertTo-Json -Compress -Depth 4))
Check ((Get-BackupKind ([string]$ls.Backup)) -ceq 'crash' -and $log.Contains('The backup made after the crash is the backup of this stop; no second backup was made.')) 'C: the stop request made no second backup; last-shutdown names the crash backup'

# ================= D: the limit (3 restarts in 30 minutes) =================
$before = & $backups
$crashBefore = & $crashBackups
$h = Start-Run $true 'D'
try {
  [IO.File]::WriteAllText($crashFile, 'x')   # every restart now crashes before it is ready
  Write-CommandFile 'test-crash'
  Stop-Run $h 'D (limit)'
} finally { if (-not $h.HasExited) { $h.Kill() }; Stop-FakeJava; Remove-Item -LiteralPath $crashFile -Force -ErrorAction SilentlyContinue }
$r = Get-RecordText
$ls = Read-LastShutdown
Check ((Get-Count $r 'START=ok') -eq 1 -and (Get-Count $r 'START=crash') -eq 3) ('D: 1 good start, 3 restarts that crashed: ' + (($r -split "`n" | Where-Object { $_ -like 'START=*' }) -join ','))
Check ($ls.RestartGaveUp -eq $true -and @($ls.Crashes).Count -eq 4 -and $ls.Backup -and (Get-BackupKind ([string]$ls.Backup)) -ceq 'crash') ('D: last-shutdown: gave up after 4 crashes; the only backup is the one made after the first crash (the world was ready then), none of a world that does not open: ' + ($ls | ConvertTo-Json -Compress -Depth 4))
Check ((@($ls.Errors) -join ' ') -like '*restarted 3 times in 30 minutes and stopped again*') 'D: error explains the limit'
Check ((& $backups) -eq $before + 1 -and (& $crashBackups) -eq $crashBefore + 1) 'D: existing backups kept; one crash backup added'

# ================= E: the first start never became ready -> not restarted =================
[IO.File]::WriteAllText($crashFile, 'x')
Set-TestSettings $true
Remove-Item -LiteralPath $record, $LastShutdownFile -Force -ErrorAction SilentlyContinue
$h = Start-TestHost
try { Stop-Run $h 'E (crash before the first ready)' } finally { if (-not $h.HasExited) { $h.Kill() }; Stop-FakeJava; Remove-Item -LiteralPath $crashFile -Force -ErrorAction SilentlyContinue }
$ls = Read-LastShutdown
Check ((Get-Count (Get-RecordText) 'START=crash') -eq 1 -and @($ls.Crashes).Count -eq 0 -and -not $ls.RestartGaveUp) 'E: started once, not restarted, no crash recorded'

# ================= F: a typed 'stop' is a stop request =================
$h = Start-Run $true 'F'
try {
  Write-CommandFile '/stop'
  Stop-Run $h 'F (typed /stop)'
} finally { if (-not $h.HasExited) { $h.Kill() }; Stop-FakeJava }
$r = Get-RecordText
$ls = Read-LastShutdown
$log = Get-HostLog
Check ((Get-Count $r 'START=ok') -eq 1 -and $r.Contains("IN=stop`n") -and -not $r.Contains('IN=/stop')) 'F: the host sent its own stop (not the typed text), no restart'
Check (@($ls.Crashes).Count -eq 0 -and $ls.Backup -and -not $log.Contains('without a shutdown request')) 'F: a normal stop: backup, no crash'

Check (@(Get-Process -Name 'java' -ErrorAction SilentlyContinue | Where-Object { $_.Path -ieq $JavaExe }).Count -eq 0) 'no fake java process left'
Write-Outcome

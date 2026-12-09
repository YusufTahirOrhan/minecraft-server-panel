# Backups while the server runs, the host side (server-host.ps1, scratch copy): when one is due, the save pause protocol (Bedrock
# save hold -> save query -> list; Java save-off -> save-all flush), the worker hand-off and the "always resume exactly once" rule,
# with canned server output, a fake Send-ServerInputRaw, a fake worker process and an injected clock. The host itself never runs;
# no server is started. The worker (app\live-backup.ps1) is tested in test-live-backup-worker.ps1.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'live-backup-host'
. (Join-Path $fakeApp 'common.ps1')
. (Join-Path $fakeApp 'java.ps1')
if (-not $BackupStagingDir.StartsWith($fakeRoot)) { throw 'scratch install not in use' }
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"en"}', (New-Object Text.UTF8Encoding($false)))   # English log lines

$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$t, [ref]$e)
Check (@($e).Count -eq 0) 'host copy parses'
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst]) {
    if ($s.Left.Extent.Text -in '$created', '$mutex', '$ErrorActionPreference') { continue }
    . ([scriptblock]::Create($s.Extent.Text))
  }
}
Check ($null -eq $script:liveBackup -and $LiveBackupHoldCapSeconds -eq 300 -and $LiveBackupQuietMinutes -eq 15 -and $LiveBackupJava.Off -ceq 'save-off' -and $LiveBackupJava.Flush -ceq 'save-all flush' -and $LiveBackupJava.On -ceq 'save-on') 'host live backup state initialized from its own assignments'

# ---- stubs ----
$script:rawItems = New-Object System.Collections.Generic.List[string]
function Send-ServerInputRaw([string]$command) { $script:rawItems.Add($command); if ($script:sendError) { throw 'pipe closed' } }
function Write-Status($d) { }
function Stop-Internet { }
function Get-Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
function New-FakeWorker {
  $w = [pscustomobject]@{ HasExited = $false; ExitCode = $null; Killed = $false; Manifest = $null }
  $w | Add-Member ScriptMethod Kill { $this.Killed = $true; $this.HasExited = $true; $this.ExitCode = -1 }
  $w | Add-Member ScriptMethod WaitForExit { param($ms) return $true }
  $w | Add-Member ScriptMethod Dispose { }
  return $w
}
function Start-LiveBackupProcess([string]$manifest) { $w = New-FakeWorker; $w.Manifest = $manifest; $script:workers.Add($w); return $w }
$utf8 = New-Object Text.UTF8Encoding($false)
function Count-Of([string]$command) { @($script:rawItems | Where-Object { $_ -ceq $command }).Count }
function Write-WorkerJson([string]$name, [string]$json) { [IO.File]::WriteAllText((Join-Path $script:liveBackup.Dir $name), $json, $utf8) }

$world = 'Dünya [1] test'
$db = Join-Path $WorldsDir ($world + '\db')
[void][IO.Directory]::CreateDirectory($db)
[IO.File]::WriteAllText((Join-Path $db 'CURRENT'), "MANIFEST-000002`n", $utf8)
[IO.File]::WriteAllBytes((Join-Path $db '000213.log'), (New-Object byte[] 200))
[IO.File]::WriteAllText((Join-Path $WorldsDir ($world + '\level.dat')), 'level', $utf8)

function Reset-LiveState([bool]$java = $false) {
  $script:writer = New-Object System.IO.StringWriter
  $script:rawItems.Clear()
  $script:workers = New-Object System.Collections.Generic.List[object]
  $script:sendError = $false
  $script:javaMode = $java
  $script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $false; InternetEnabled = $false; PhoneAccess = $false; MinimapEnabled = $false; MinimapIntervalMinutes = 15; RunningBackupHours = 0 }
  $script:shutdown = $null
  $script:status = [ordered]@{ Status = 'running'; Ready = (Get-Date).ToString('s'); World = $world; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 60; IdleSince = $null; ScheduledStop = $null; LiveBackup = (New-LiveBackupStatus) }
  $script:playerDetails = [ordered]@{}
  $script:minimap = $null
  $script:minimapSwallowUntil = [datetime]::MinValue
  $script:liveBackup = $null
  $script:liveBackupLast = (Get-Date).AddMinutes(-1)
  $script:liveBackupRequested = $false
  $script:liveBackupSwallowUntil = [datetime]::MinValue
  $script:liveBackupLockedAt = $null
  $script:playedSinceBackup = $false
  $script:scheduledStopAt = $null
  $script:userSaveHold = $false
  Remove-Item -LiteralPath $BackupStagingDir -Recurse -Force -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $LiveBackupLockFile -Force -ErrorAction SilentlyContinue
}

# ================= when a scheduled backup is due (pure) =================
$now = Get-Date '2026-12-09T12:00:00'
$h2 = $now.AddHours(-2)
foreach ($c in @(
    @(1, $h2, $true, 'running', $false, $false, $null, $true, 'due: 1 h interval, last 2 h ago, someone played'),
    @(0, $h2, $true, 'running', $false, $false, $null, $false, 'off (0)'),
    @(4, $h2, $true, 'running', $false, $false, $null, $false, 'not yet: 4 h interval'),
    @(2, $h2, $true, 'running', $false, $false, $null, $true, 'exactly the interval'),
    @(1, $h2, $false, 'running', $false, $false, $null, $false, 'nobody played since the last backup'),
    @(1, $h2, $true, 'starting', $false, $false, $null, $false, 'server not ready'),
    @(1, $h2, $true, 'stopping', $false, $false, $null, $false, 'server stopping'),
    @(1, $h2, $true, 'running', $true, $false, $null, $false, 'during a shutdown'),
    @(1, $h2, $true, 'running', $false, $true, $null, $false, 'busy (map snapshot, user save hold, Windows shutting down)'),
    @(1, $null, $true, 'running', $false, $false, $null, $false, 'no start time yet'),
    @(1, $h2, $true, 'running', $false, $false, $now.AddMinutes(10), $false, 'scheduled stop in 10 minutes: its backup comes anyway'),
    @(1, $h2, $true, 'running', $false, $false, $now.AddMinutes(20), $true, 'scheduled stop in 20 minutes: due'),
    @(1, $h2, $true, 'running', $false, $false, $now.AddMinutes(-5), $true, 'scheduled stop time in the past: due'),
    @(1, $now.AddHours(3), $true, 'running', $false, $false, $null, $true, 'clock moved backwards: due'))) {
  $r = Test-LiveBackupDue $c[0] $c[1] $c[2] $c[3] $c[4] $c[5] $c[6] $now
  Check ($r -is [bool] -and $r -eq $c[7]) ('Test-LiveBackupDue: ' + $c[8] + ' -> ' + $c[7])
}

# ================= Bedrock: "Back up now", the whole exchange =================
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0
Check ($script:liveBackupRequested -and $script:rawItems.Count -eq 0) '__BACKUP_NOW__ only marks the request'
Invoke-LiveBackupCheck $t0
$b = $script:liveBackup
Check ($null -ne $b -and ($script:rawItems -join '|') -ceq 'save hold' -and $b.Manual -and $status.LiveBackup.State -ceq 'holding' -and [IO.Directory]::Exists($b.Dir) -and $b.Dir.StartsWith($BackupStagingDir + '\')) 'started: save hold sent, state holding, staging folder created'
Check ((Get-Messages) -contains 'Starting a backup while the server runs.') 'start logged'
Check ((Receive-LiveBackupLine 'Saving...') -and (Receive-LiveBackupLine '[2026-12-09 12:00:00:000 INFO] Saving...')) 'hold answer swallowed'
Invoke-LiveBackupCheck $t0.AddMilliseconds(100)
Check ($script:rawItems.Count -eq 1) 'no query before 250 ms'
Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
Check (($script:rawItems -join '|') -ceq 'save hold|save query') 'first query at 250 ms'
Check (Receive-LiveBackupLine 'A previous save has not been completed.') 'not-ready answer swallowed'
Invoke-LiveBackupCheck $t0.AddMilliseconds(900)
Check ($script:rawItems.Count -eq 2) 'next query waits a second'
Invoke-LiveBackupCheck $t0.AddMilliseconds(1310)
Check (($script:rawItems -join '|') -ceq 'save hold|save query|save query') 'second query'
Check (Receive-LiveBackupLine '[2026-12-09 12:00:01:400 INFO] Data saved. Files are now ready to be copied.') 'ready line swallowed'
$list = $world + '/db/000213.log:150, ' + $world + '/db/CURRENT:16, ' + $world + '/level.dat:5, ' + $world + '/levelname.txt:10, Other/db/CURRENT:16, ' + $world + '/db/../x.ldb:1, ' + $world + '//level.dat:5'
Check (Receive-LiveBackupLine $list) 'file list swallowed'
Check (-not (Receive-LiveBackupLine 'Player connected: Ali, xuid: 123')) 'unrelated lines during the pause are logged as usual'
Check ((($b.List.Files | ForEach-Object { $_.Name + ':' + $_.Length }) -join ',') -ceq 'db/000213.log:150,db/CURRENT:16,level.dat:5,levelname.txt:10' -and $b.List.Rejected -eq 2) ('-AllFiles list: every file of this world (paths inside it), other worlds left out, unsafe paths refused: ' + (($b.List.Files | ForEach-Object { $_.Name }) -join ','))
Invoke-LiveBackupCheck $t0.AddMilliseconds(1400)
Check ($b.Stage -ceq 'copying' -and $script:workers.Count -eq 1 -and ($script:rawItems -join '|') -ceq 'save hold|save query|save query') 'worker started; saving still paused'
$m = [IO.File]::ReadAllText($script:workers[0].Manifest, $utf8) | ConvertFrom-Json
Check ($m.Mode -ceq 'bedrock' -and $m.World -ceq $world -and $m.Edition -ceq 'bedrock' -and $m.SpareBytes -eq 512MB -and ((@($m.Files) | ForEach-Object { $_.Name + ':' + $_.Length }) -join ',') -ceq 'db/000213.log:150,db/CURRENT:16,level.dat:5,levelname.txt:10' -and $m.Id -ceq $b.Id) ('manifest.json for the worker: ' + ($m | ConvertTo-Json -Compress -Depth 4))
Invoke-LiveBackupCheck $t0.AddSeconds(3)
Check ((Count-Of 'save resume') -eq 0 -and $b.Stage -ceq 'copying') 'waits for copied.json'
Write-WorkerJson 'copied.json' '{"Ok":true,"Message":null,"Locked":false}'
Invoke-LiveBackupCheck $t0.AddSeconds(4)
Check ((Count-Of 'save resume') -eq 1 -and $b.Stage -ceq 'zipping' -and $status.LiveBackup.State -ceq 'zipping' -and $null -ne $script:liveBackup) 'copied.json -> save resume at once, then zipping'
Check ((Receive-LiveBackupLine 'Changes to the world are resumed.') -and (Receive-LiveBackupLine 'Data saved. Files are now ready to be copied.') -and (Receive-LiveBackupLine ($world + '/db/CURRENT:16'))) 'resume answer and a late query answer swallowed'
Invoke-LiveBackupCheck $t0.AddSeconds(30)
Check ((Count-Of 'save resume') -eq 1 -and $null -ne $script:liveBackup) 'zipping: no second resume'
$zip = Join-Path $BackupsDir 'backup_2026-12-09_12-00-00.zip'
Write-WorkerJson 'result.json' ('{"Ok":true,"Path":' + (ConvertTo-Json $zip) + ',"MB":1.5,"Deleted":["old.zip"],"Message":null,"CopyMs":800}')
$script:workers[0].HasExited = $true; $script:workers[0].ExitCode = 0
$script:playerDetails['Ali'] = @{ Name = 'Ali' }
Invoke-LiveBackupCheck $t0.AddSeconds(31)
$msgs = Get-Messages
Check ($null -eq $script:liveBackup -and -not [IO.Directory]::Exists($b.Dir) -and $status.LiveBackup.LastOk -eq $true -and $null -eq $status.LiveBackup.State -and $null -eq $status.LiveBackup.LastMessage) 'done: state cleared, staging folder removed, LastOk'
Check (@($msgs | Where-Object { $_ -like ('Backup made while running: ' + $zip + ' (1.5 MB); saving was paused for 4 s.') }).Count -eq 1 -and $msgs -contains 'Old backup deleted: old.zip') ('done: logged with the pause length: ' + ($msgs -join ' / '))
Check ($script:playedSinceBackup -eq $true) 'someone still online: counts as played for the next one'
Check ((Count-Of 'save resume') -eq 1 -and $script:rawItems.Count -eq 4) 'exactly one resume in the whole exchange'
$script:liveBackupSwallowUntil = (Get-Date).AddSeconds(-1)
Check (-not (Receive-LiveBackupLine 'Changes to the world are resumed.')) 'after the short window a resume line is logged again'
$script:liveBackupSwallowUntil = (Get-Date).AddSeconds(5)
$script:minimap = @{ Id = 'map' }
Check (-not (Receive-LiveBackupLine 'Data saved. Files are now ready to be copied.') -and -not (Receive-LiveBackupLine ($world + '/db/CURRENT:16'))) 'a map snapshot started right after: its answers go to the map, not swallowed here'
$script:minimap = $null

# ================= Bedrock: list on the ready line =================
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0; Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
Check (Receive-LiveBackupLine ('Data saved. Files are now ready to be copied. ' + $world + '/db/CURRENT:16, ' + $world + '/level.dat:5')) 'ready message with the list on the same line'
Invoke-LiveBackupCheck $t0.AddMilliseconds(400)
Check ($script:liveBackup.Stage -ceq 'copying' -and $script:liveBackup.List.Files.Count -eq 2) 'one-line list: worker started'
Stop-LiveBackup 'test' $t0.AddMilliseconds(500)
Check ($script:workers[0].Killed -and (Count-Of 'save resume') -eq 1 -and $null -eq $script:liveBackup -and $status.LiveBackup.LastOk -eq $false -and $status.LiveBackup.LastMessage -ceq 'test') 'Stop-LiveBackup: resume, worker stopped, failure recorded'
Stop-LiveBackup 'again' $t0.AddMilliseconds(600)
Check ((Count-Of 'save resume') -eq 1) 'Stop-LiveBackup a second time: nothing (no second resume)'

# ================= hold cap =================
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0
foreach ($s in 0.3, 1.3, 2.3, 100, 299.9) { Invoke-LiveBackupCheck $t0.AddSeconds($s); [void](Receive-LiveBackupLine 'A previous save has not been completed.') }
Check ($null -ne $script:liveBackup -and (Count-Of 'save resume') -eq 0) 'still waiting at 299.9 s'
Invoke-LiveBackupCheck $t0.AddSeconds(300)
Check ($null -eq $script:liveBackup -and (Count-Of 'save resume') -eq 1 -and $script:rawItems[$script:rawItems.Count - 1] -ceq 'save resume') 'save resume at the 5-minute cap'
Check (@(Get-Messages | Where-Object { $_ -like 'WARNING: the backup while running failed (saving was resumed): *300 seconds*' }).Count -eq 1 -and $status.LiveBackup.LastOk -eq $false) 'cap logged once as a warning'
Invoke-LiveBackupCheck $t0.AddSeconds(310)
Check ((Count-Of 'save resume') -eq 1 -and $null -eq $script:liveBackup) 'no second resume, no new backup (not due)'
# the cap also covers a slow copy (the worker is stopped)
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0; Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
[void](Receive-LiveBackupLine ('Data saved. Files are now ready to be copied. ' + $world + '/db/CURRENT:16'))
Invoke-LiveBackupCheck $t0.AddSeconds(1)
Invoke-LiveBackupCheck $t0.AddSeconds(301)
Check ($script:workers[0].Killed -and (Count-Of 'save resume') -eq 1 -and $null -eq $script:liveBackup) 'copy slower than the cap: worker stopped, resumed'

# ================= worker ends without copied.json; copy error; locked =================
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0; Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
[void](Receive-LiveBackupLine ('Data saved. Files are now ready to be copied. ' + $world + '/db/CURRENT:16'))
Invoke-LiveBackupCheck $t0.AddSeconds(1)
$script:workers[0].HasExited = $true; $script:workers[0].ExitCode = 255
Invoke-LiveBackupCheck $t0.AddSeconds(2)
Check ($null -eq $script:liveBackup -and (Count-Of 'save resume') -eq 1 -and $status.LiveBackup.LastMessage -like '*exit code 255*') ('worker died while copying: resumed, failure: ' + $status.LiveBackup.LastMessage)
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0; Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
[void](Receive-LiveBackupLine ('Data saved. Files are now ready to be copied. ' + $world + '/db/CURRENT:16'))
Invoke-LiveBackupCheck $t0.AddSeconds(1)
Write-WorkerJson 'copied.json' '{"Ok":false,"Message":"could not copy the files: x is shorter than listed","Locked":false}'
Invoke-LiveBackupCheck $t0.AddSeconds(2)
Check ($null -eq $script:liveBackup -and (Count-Of 'save resume') -eq 1 -and $status.LiveBackup.LastMessage -like '*shorter than listed*' -and $null -eq $script:liveBackupLockedAt) 'copy error: resumed, its message recorded, not locked'
Reset-LiveState
$script:settings.RunningBackupHours = 1
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0; Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
[void](Receive-LiveBackupLine ('Data saved. Files are now ready to be copied. ' + $world + '/db/CURRENT:16'))
Invoke-LiveBackupCheck $t0.AddSeconds(1)
Write-WorkerJson 'copied.json' '{"Ok":false,"Message":"could not copy the files: in use","Locked":true}'
Invoke-LiveBackupCheck $t0.AddSeconds(2)
Check ($null -eq $script:liveBackup -and (Count-Of 'save resume') -eq 1 -and $null -ne $script:liveBackupLockedAt -and $status.LiveBackup.Locked -eq $true -and $status.LiveBackup.LastMessage -ceq 'This server version keeps the world files locked; backups while running are not possible, the backup is made at shutdown.') 'files locked: resumed, the locked message, Locked in the status'
Check ([IO.File]::Exists($LiveBackupLockFile)) 'locked: remembered in a file (also for the next session)'
$script:liveBackupLast = $t0.AddHours(-2); $script:playedSinceBackup = $true; $script:rawItems.Clear()
Invoke-LiveBackupCheck $t0.AddMinutes(5)
Check ($null -eq $script:liveBackup -and $script:rawItems.Count -eq 0) 'locked: no scheduled backup within 24 hours'
Read-LiveBackupLock $t0.AddHours(1)
Check ($null -ne $script:liveBackupLockedAt) 'locked state read back from the file within 24 hours'
Read-LiveBackupLock $t0.AddHours(25)
Check ($null -eq $script:liveBackupLockedAt) 'locked state expires after 24 hours'
Read-LiveBackupLock $t0.AddHours(1)
Invoke-LiveBackupCheck $t0.AddHours(25)
Check ($null -ne $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save hold') 'after 24 hours a scheduled backup is tried again'
Stop-LiveBackup 'test' (Get-Date)

# ================= sending fails =================
Reset-LiveState
$script:sendError = $true
Request-LiveBackup (Get-Date); Invoke-LiveBackupCheck (Get-Date)
Check ($null -eq $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save hold' -and $status.LiveBackup.LastOk -eq $false) 'save hold cannot be sent: ended, and no resume (the pause was never sent)'
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0
$script:sendError = $true
Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
Check ($null -eq $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save hold|save query|save resume' -and @(Get-Messages | Where-Object { $_ -like 'WARNING: could not resume saving*' }).Count -eq 1) 'query cannot be sent: ended, resume still attempted once (its failure logged)'

# ================= refusals, waiting, scheduled =================
Reset-LiveState
$status.Status = 'starting'
Request-LiveBackup (Get-Date)
Check (-not $script:liveBackupRequested -and (Get-Messages) -contains 'Could not back up now: the server is not ready yet') '__BACKUP_NOW__ refused before the server is ready'
Reset-LiveState
Register-ConsoleCommand 'save hold' (Get-Date)
Request-LiveBackup (Get-Date)
Check (-not $script:liveBackupRequested -and @(Get-Messages | Where-Object { $_ -like 'Could not back up now: saving was paused on the console*' }).Count -eq 1) '__BACKUP_NOW__ refused while the user holds saving'
Reset-LiveState
$script:minimap = @{ Id = 'map' }
Request-LiveBackup (Get-Date); Invoke-LiveBackupCheck (Get-Date)
Check ($script:liveBackupRequested -and $null -eq $script:liveBackup -and $script:rawItems.Count -eq 0) 'a map snapshot in progress: the backup waits'
$script:minimap = $null
Invoke-LiveBackupCheck (Get-Date)
Check ($null -ne $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save hold') 'map snapshot done: the backup starts'
Request-LiveBackup (Get-Date)
Check (@(Get-Messages | Where-Object { $_ -like 'Could not back up now: a backup is already being made' }).Count -eq 1) '__BACKUP_NOW__ refused while one runs'
Stop-LiveBackup 'test' (Get-Date)
Reset-LiveState
$script:settings.RunningBackupHours = 2
$now = Get-Date
$script:liveBackupLast = $now.AddHours(-3)
Invoke-LiveBackupCheck $now
Check ($null -eq $script:liveBackup -and $null -eq $status.LiveBackup.Next) 'scheduled: nobody played -> not made; no next time shown'
$script:playedSinceBackup = $true
$script:scheduledStopAt = $now.AddMinutes(10)
Invoke-LiveBackupCheck $now
Check ($null -eq $script:liveBackup) 'scheduled: not within 15 minutes of the scheduled stop'
$script:scheduledStopAt = $null
$script:liveBackupLast = $now.AddMinutes(-30)
Invoke-LiveBackupCheck $now
Check ($null -eq $script:liveBackup -and $status.LiveBackup.Next -ceq $now.AddMinutes(-30).AddHours(2).ToString('s')) ('scheduled: not due yet; Next shown: ' + $status.LiveBackup.Next)
$script:liveBackupLast = $now.AddHours(-2)
Invoke-LiveBackupCheck $now
Check ($null -ne $script:liveBackup -and -not $script:liveBackup.Manual -and $script:liveBackupLast -eq $now) 'scheduled: due -> started; the interval counts from now'
Stop-LiveBackup 'test' $now
# free space
Reset-LiveState
$spareBefore = $LiveBackupSpareBytes
$LiveBackupSpareBytes = [long]::MaxValue / 4
try { Request-LiveBackup (Get-Date); Invoke-LiveBackupCheck (Get-Date) } finally { $LiveBackupSpareBytes = $spareBefore }
Check ($null -eq $script:liveBackup -and $script:rawItems.Count -eq 0 -and $status.LiveBackup.LastMessage -like 'Not enough free disk space*' -and @(Get-ChildItem -LiteralPath $BackupStagingDir -ErrorAction SilentlyContinue).Count -eq 0) ('not enough free space: refused before the pause: ' + $status.LiveBackup.LastMessage)

# ================= shutdown, console save commands =================
Reset-LiveState
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0; Invoke-LiveBackupCheck $t0.AddMilliseconds(300)
$k = Start-ServerShutdown $false
$script:shutdown = $k
Check (($script:rawItems -join '|') -ceq 'save hold|save query|save resume|list' -and $null -eq $script:liveBackup -and $status.Status -ceq 'stopping') ('shutdown: save resume before the shutdown goes on: ' + ($script:rawItems -join '|'))
Request-LiveBackup (Get-Date)
Check (-not $script:liveBackupRequested) 'refused while shutting down'
Reset-LiveState
Request-LiveBackup (Get-Date); Invoke-LiveBackupCheck (Get-Date)
Register-ConsoleCommand '/save resume' (Get-Date)
Check ($null -eq $script:liveBackup -and (Count-Of 'save resume') -eq 1 -and -not $script:userSaveHold) 'a save command typed during the backup ends it first (our resume once; the typed one follows)'
Reset-LiveState
Request-LiveBackup (Get-Date); Invoke-LiveBackupCheck (Get-Date)
Register-ConsoleCommand 'say save hold' (Get-Date)
Check ($null -ne $script:liveBackup) 'other commands do not end it'
Stop-LiveBackup 'test' (Get-Date)

# ================= Java =================
Reset-LiveState $true
$status.World = 'world'
[void][IO.Directory]::CreateDirectory((Join-Path $WorldsDir 'world'))
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0
$b = $script:liveBackup
Check ($null -ne $b -and ($script:rawItems -join '|') -ceq 'save-off' -and $b.Mode -ceq 'java') 'Java: save-off first'
Invoke-LiveBackupCheck $t0.AddSeconds(1)
Check ($script:rawItems.Count -eq 1) 'Java: waits for the save-off answer'
Check (-not (Receive-LiveBackupLine '[12:00:01 INFO]: <Ali> System chat: Automatic saving is now disabled') -and -not (Receive-LiveBackupLine '[12:00:01 INFO]: Ali joined the game')) 'Java: chat and other lines are not taken'
Check ((Receive-LiveBackupLine '[12:00:01 INFO]: System chat: Automatic saving is now disabled')) 'Java: save-off answer (Paper 26.x "System chat: " prefix) swallowed'
Invoke-LiveBackupCheck $t0.AddSeconds(2)
Check (($script:rawItems -join '|') -ceq 'save-off|save-all flush') 'Java: then save-all flush'
Check ((Receive-LiveBackupLine '[12:00:02 INFO]: System chat: Saving the game (this may take a moment!)') -and $b.Stage -ceq 'flush') 'Java: "Saving the game" swallowed, still waiting'
Invoke-LiveBackupCheck $t0.AddSeconds(3)
Check ($script:workers.Count -eq 0) 'Java: no copy before "Saved the game"'
Check (Receive-LiveBackupLine '[12:00:03] [Server thread/INFO]: Saved the game') 'Java: "Saved the game" (older log format) swallowed'
Invoke-LiveBackupCheck $t0.AddSeconds(4)
$m = [IO.File]::ReadAllText($script:workers[0].Manifest, $utf8) | ConvertFrom-Json
Check ($b.Stage -ceq 'copying' -and $m.Mode -ceq 'java' -and @($m.Files).Count -eq 0) 'Java: worker started with mode java (the whole worlds folder)'
Write-WorkerJson 'copied.json' '{"Ok":true}'
Invoke-LiveBackupCheck $t0.AddSeconds(5)
Check (($script:rawItems -join '|') -ceq 'save-off|save-all flush|save-on' -and $b.Stage -ceq 'zipping') 'Java: save-on right after the copy'
Check (Receive-LiveBackupLine '[12:00:05 INFO]: System chat: Automatic saving is now enabled') 'Java: save-on answer swallowed'
Stop-LiveBackup 'test' (Get-Date)
Check ((Count-Of 'save-on') -eq 1) 'Java: stopping while zipping sends no second save-on'
Reset-LiveState $true
$status.World = 'world'
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0
[void](Receive-LiveBackupLine '[12:00:01 INFO]: System chat: Saving is already turned off')
Invoke-LiveBackupCheck $t0.AddSeconds(1)
[void](Receive-LiveBackupLine '[12:00:02 INFO]: System chat: Unable to save the game (is there enough disk space?)')
Invoke-LiveBackupCheck $t0.AddSeconds(2)
Check ($null -eq $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save-off|save-all flush|save-on' -and $status.LiveBackup.LastOk -eq $false -and $script:workers.Count -eq 0) 'Java: save-all failed -> save-on, no copy'
Reset-LiveState $true
$status.World = 'world'
$t0 = Get-Date
Request-LiveBackup $t0; Invoke-LiveBackupCheck $t0
Invoke-LiveBackupCheck $t0.AddSeconds(300)
Check ($null -eq $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save-off|save-on') 'Java: no answer to save-off -> save-on at the cap'
Reset-LiveState $true
$status.World = 'world'
Request-LiveBackup (Get-Date); Invoke-LiveBackupCheck (Get-Date)
Register-ConsoleCommand 'save-all' (Get-Date)
Check ($null -eq $script:liveBackup -and ($script:rawItems -join '|') -ceq 'save-off|save-on') 'Java: a typed save-all ends the backup first (save-on)'
Register-ConsoleCommand 'save-off' (Get-Date)
Check ($script:userSaveHold) 'Java: a typed save-off counts as the user holding saving'
Register-ConsoleCommand '/save-on' (Get-Date)
Check (-not $script:userSaveHold) 'Java: a typed save-on ends it'

# ================= wiring in the host source =================
$src = [IO.File]::ReadAllText((Join-Path $fakeApp 'server-host.ps1'), [Text.Encoding]::UTF8)
$catchAt = $src.LastIndexOf("`r`n} catch {`r`n")
$finallyAt = $src.LastIndexOf("`r`n} finally {`r`n")
$catchText = $src.Substring($catchAt, $finallyAt - $catchAt)
Check ($catchText.IndexOf('Stop-LiveBackup') -ge 0 -and $catchText.IndexOf('Stop-LiveBackup') -lt $catchText.IndexOf("Send-ServerInput 'stop'")) 'outer catch: resume before stop'
$finallyText = $src.Substring($finallyAt)
Check ($finallyText.IndexOf('Stop-LiveBackup') -ge 0 -and $finallyText.IndexOf('Stop-LiveBackup') -lt $finallyText.IndexOf('New-Backup')) 'finally: backup while running ended before the shutdown backup'
Check ($src.Contains("} elseif (`$line -eq '__BACKUP_NOW__') {") -and $src.Contains('Invoke-LiveBackupCheck (Get-Date)') -and $src.Contains('if (-not (Receive-LiveBackupLine $s) -and -not (Receive-MinimapLine $s)')) 'main loop: command, check and output lines wired'
$crash = $src.Substring($src.IndexOf('function Invoke-CrashRestart'))
Check ($crash.IndexOf('Stop-LiveBackup') -gt 0 -and $crash.IndexOf('Stop-LiveBackup') -lt $crash.IndexOf('Invoke-CrashBackup') -and $crash.IndexOf('Stop-MinimapSnapshot') -lt $crash.IndexOf('Invoke-CrashBackup') -and $crash.IndexOf('Invoke-CrashBackup') -lt $crash.IndexOf('$until = $now.AddSeconds($CrashRestartDelaySeconds)')) 'crash: backup while running and map ended, then the crash backup, then the wait'
$joined = $src.Substring($src.IndexOf('function Set-PlayerJoined'), 600)
Check ($joined.Contains('$script:playedSinceBackup = $true')) 'a join marks that someone played'
$main = $src.Substring($src.IndexOf('Initialize-Folders'), 400)
Check ($main.Contains('Remove-Item -LiteralPath $BackupStagingDir -Recurse -Force')) 'startup: leftover staging copies removed'
Remove-Item -LiteralPath $BackupStagingDir -Recurse -Force -ErrorAction SilentlyContinue
Write-Outcome

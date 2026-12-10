# Map snapshot protocol of the host (server-host.ps1, scratch copy): save hold -> save query -> copy -> save resume, with
# canned BDS output, a fake Send-ServerInputRaw and an injected clock. The host itself never runs; no server is started.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'minimap-host'
. (Join-Path $fakeApp 'common.ps1')
if (-not $MinimapDir.StartsWith($fakeRoot)) { throw 'scratch install not in use' }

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
Check ($MinimapBds.Hold -ceq 'save hold' -and $MinimapBds.Query -ceq 'save query' -and $MinimapBds.Resume -ceq 'save resume' -and $null -eq $script:minimap -and $MinimapHoldCapSeconds -eq 30 -and $MinimapHoldGapSeconds -eq 60) 'host map state initialized from its own assignments'

# ---- stubs ----
$script:rawItems = New-Object System.Collections.Generic.List[string]
function Send-ServerInputRaw([string]$command) { if ($script:sendError) { throw 'pipe closed' }; $script:rawItems.Add($command) }
function Write-Status($d) { }
function Stop-Internet { }
function Get-Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
$utf8 = New-Object Text.UTF8Encoding($false)

$world = 'Dünya [1] test'
$db = Join-Path $WorldsDir ($world + '\db')
[void][IO.Directory]::CreateDirectory($db)
function New-Bytes([int]$n, [int]$seed) { $b = New-Object byte[] $n; for ($i = 0; $i -lt $n; $i++) { $b[$i] = [byte](($i * 7 + $seed) % 251) }; return , $b }
[IO.File]::WriteAllText((Join-Path $db 'CURRENT'), "MANIFEST-000002`n", $utf8)
[IO.File]::WriteAllBytes((Join-Path $db 'MANIFEST-000002'), (New-Bytes 100 1))
$logBytes = New-Bytes 200 2
[IO.File]::WriteAllBytes((Join-Path $db '000213.log'), $logBytes)
[IO.File]::WriteAllBytes((Join-Path $db '000215.ldb'), (New-Bytes 64 3))
[IO.File]::WriteAllBytes((Join-Path $db '000216.ldb'), (New-Bytes 32 4))
[IO.File]::WriteAllText((Join-Path $WorldsDir ($world + '\level.dat')), 'level', $utf8)
$snap = Get-MinimapSnapshotDir $world

function Reset-MapState([bool]$enabled = $true) {
  $script:writer = New-Object System.IO.StringWriter
  $script:rawItems.Clear()
  $script:sendError = $false
  $script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $false; InternetEnabled = $false; PhoneAccess = $false; MinimapEnabled = $enabled; MinimapIntervalMinutes = 15 }
  $script:shutdown = $null
  $script:status = [ordered]@{ Status = 'running'; World = $world; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 60; IdleSince = $null; ScheduledStop = $null }
  $script:playerDetails = [ordered]@{}
  $script:minimap = $null
  $script:minimapLastHold = [datetime]::MinValue
  $script:minimapSwallowUntil = [datetime]::MinValue
  $script:userSaveHold = $false
  if (Test-Path -LiteralPath $snap) { Remove-Item -LiteralPath $snap -Recurse -Force }
}
function Read-Result([string]$id) {
  $p = Join-Path $snap ('ready-' + $id + '.json')
  if (-not (Test-Path -LiteralPath $p)) { return $null }
  return ([IO.File]::ReadAllText($p, $utf8) | ConvertFrom-Json)
}
$listLine = ($world + '/db/000215.ldb:64, ' + $world + '/db/CURRENT:16, ' + $world + '/db/MANIFEST-000002:100, ' + $world + '/db/000213.log:150, ' +
  $world + '/level.dat:5, ' + $world + '/db/000216.ldb:32, Other/db/000001.ldb:5, ../db/000009.ldb:1, ' + $world + '/db/../x.ldb:1, C:/x/db/CURRENT:1, /abs/db/CURRENT:1, ' + $world + '\db\CURRENT:16')

# ================= world key, settings =================
Check ((Get-MinimapWorldKey 'Test') -ceq '640ab2bae07b') 'world key: SHA-1("Test") first 12 hex'
$sha = New-Object Security.Cryptography.SHA1Managed
$expected = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($world)), 0, 6).Replace('-', '').ToLowerInvariant()
Check ((Get-MinimapWorldKey $world) -ceq $expected -and $snap -ceq (Join-Path $MinimapDir ($expected + '\snapshot'))) ('world key with spaces/non-ASCII: ' + $expected)
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
$a = Get-ManagementSettings
Check ($a.MinimapEnabled -eq $false -and $a.MinimapIntervalMinutes -eq 15 -and (Test-SettingKeys $a)) 'settings: map off, 15 minutes by default; the expected keys'
foreach ($c in @(@('{"MinimapEnabled":true,"MinimapIntervalMinutes":5}', $true, 5), @('{"MinimapEnabled":"true","MinimapIntervalMinutes":7}', $false, 15),
                 @('{"MinimapEnabled":1,"MinimapIntervalMinutes":"15"}', $false, 15), @('{"MinimapIntervalMinutes":60.0}', $false, 60), @('{"MinimapIntervalMinutes":1}', $false, 1),
                 @('{"MinimapIntervalMinutes":0}', $false, 15), @('{"MinimapIntervalMinutes":1e30}', $false, 15), @('{"MinimapIntervalMinutes":15.5}', $false, 15))) {
  [IO.File]::WriteAllText($ManagementSettingsFile, $c[0], $utf8)
  $a = Get-ManagementSettings
  Check ($a.MinimapEnabled -eq $c[1] -and $a.MinimapIntervalMinutes -eq $c[2] -and $a.AutoShutdownMinutes -eq 60) ('settings: ' + $c[0] + ' -> ' + $c[1] + ', ' + $c[2])
}
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= list parser =================
$r = ConvertFrom-SaveQueryList $listLine $world
Check ($null -ne $r -and (($r.Files | ForEach-Object { $_.Name + ':' + $_.Length }) -join ',') -ceq '000215.ldb:64,CURRENT:16,MANIFEST-000002:100,000213.log:150,000216.ldb:32') ('parser: only <world>/db files kept, in order: ' + (($r.Files | ForEach-Object { $_.Name }) -join ','))
Check ($r.Rejected -eq 5) ('parser: "..", rooted and backslash entries refused: ' + $r.Rejected)
$r = ConvertFrom-SaveQueryList ('[2026-12-07 10:00:00:000 INFO] worlds/' + $world + '/db/CURRENT:16 ,  ' + $world + '/db/000001.log:0   ') $world
Check ($null -ne $r -and (($r.Files | ForEach-Object { $_.Name + ':' + $_.Length }) -join ',') -ceq 'CURRENT:16,000001.log:0') 'parser: log prefix, "worlds/" and loose spacing accepted'
Check ($null -eq (ConvertFrom-SaveQueryList 'Player connected: Ali, xuid: 123' $world) -and $null -eq (ConvertFrom-SaveQueryList '"dimension" : 0,' $world) -and $null -eq (ConvertFrom-SaveQueryList 'Data saved. Files are now ready to be copied.' $world) -and $null -eq (ConvertFrom-SaveQueryList '' $world)) 'parser: other lines are not lists'
$r = ConvertFrom-SaveQueryList ($world.ToUpperInvariant() + '/db/CURRENT:16, ' + $world + '/DB/CURRENT:16, ' + $world + '/db/current:16, ' + $world + '/db/LOCK:0, ' + $world + '/db/000001.txt:3') $world
Check ($null -ne $r -and (($r.Files | ForEach-Object { $_.Name }) -join ',') -ceq 'CURRENT') 'parser: world name case-insensitive (Windows), "db" and file names exact; LOCK and others skipped'

# ================= happy path: not ready x2, then ready + list =================
Reset-MapState
[IO.Directory]::CreateDirectory($snap) | Out-Null
[IO.File]::WriteAllBytes((Join-Path $snap '000216.ldb'), (New-Bytes 32 4))
$old = (Get-Date).AddMinutes(-5)
[IO.File]::SetLastWriteTime((Join-Path $snap '000216.ldb'), $old)
[IO.File]::WriteAllText((Join-Path $snap 'ready-old.json'), '{}')
$t0 = Get-Date
Start-MinimapSnapshot 'abc123' $t0
Check (($script:rawItems -join '|') -ceq 'save hold' -and $null -ne $script:minimap -and -not (Test-Path -LiteralPath (Join-Path $snap 'ready-old.json'))) 'hold sent; an old result file removed'
Check ((Receive-MinimapLine 'Saving...') -and (Receive-MinimapLine '[2026-12-07 10:00:00:000 INFO] Saving...')) 'hold answer swallowed'
Step-MinimapSnapshot $t0.AddMilliseconds(100)
Check ($script:rawItems.Count -eq 1) 'no query before 250 ms'
Step-MinimapSnapshot $t0.AddMilliseconds(300)
Check (($script:rawItems -join '|') -ceq 'save hold|save query') 'first query at 250 ms'
Check (Receive-MinimapLine 'A previous save has not been completed.') 'not-ready answer swallowed'
Step-MinimapSnapshot $t0.AddMilliseconds(900)
Check ($script:rawItems.Count -eq 2) 'next query waits a second'
Step-MinimapSnapshot $t0.AddMilliseconds(1310)
Check (Receive-MinimapLine 'A previous save has not been completed.') 'second not-ready answer swallowed'
Step-MinimapSnapshot $t0.AddMilliseconds(2320)
Check (($script:rawItems -join '|') -ceq 'save hold|save query|save query|save query') 'three queries'
Check ((Receive-MinimapLine 'Data saved. Files are now ready to be copied.') -and (Receive-MinimapLine $listLine)) 'ready line and file list swallowed'
Check (-not (Receive-MinimapLine 'Player connected: Ali, xuid: 123') -and -not (Receive-MinimapLine '[2026-12-07 10:00:01:000 INFO] Running AutoCompaction...')) 'unrelated lines during the hold are logged as usual'
Step-MinimapSnapshot $t0.AddMilliseconds(2400)
Check (($script:rawItems -join '|') -ceq 'save hold|save query|save query|save query|save resume' -and $null -eq $script:minimap) 'copy done, then save resume (once)'
$res = Read-Result 'abc123'
Check ($res.Ok -eq $true -and $res.Mode -ceq 'hold' -and $null -eq $res.Reason -and $res.Queries -eq 3 -and $res.World -ceq $world -and (($res.Files | ForEach-Object { $_.Name + ':' + $_.Length }) -join ',') -ceq '000215.ldb:64,CURRENT:16,MANIFEST-000002:100,000213.log:150,000216.ldb:32') 'ready-<id>.json: Ok, mode hold, listed files with lengths'
$copied = [IO.File]::ReadAllBytes((Join-Path $snap '000213.log'))
Check ($copied.Length -eq 150 -and [BitConverter]::ToString($copied) -ceq [BitConverter]::ToString($logBytes, 0, 150)) 'log copied cut to the listed length (150 of 200 bytes)'
Check ([IO.File]::ReadAllText((Join-Path $snap 'CURRENT')) -ceq "MANIFEST-000002`n" -and (Get-Item -LiteralPath (Join-Path $snap 'MANIFEST-000002')).Length -eq 100 -and (Get-Item -LiteralPath (Join-Path $snap '000215.ldb')).Length -eq 64) 'CURRENT, MANIFEST and the new table copied'
Check ([IO.File]::GetLastWriteTime((Join-Path $snap '000216.ldb')) -eq $old) 'a table the worker already copied (same length) is not copied again'
Check (@(Get-ChildItem -LiteralPath $snap -Filter '*.tmp').Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $snap 'level.dat'))) 'no temp files; level.dat not copied'
Check ((Receive-MinimapLine 'Changes to the level are resumed.') -and (Receive-MinimapLine 'Data saved. Files are now ready to be copied.') -and (Receive-MinimapLine $listLine)) 'resume answer and a late query answer swallowed shortly after'
Check (Receive-MinimapLine '[2026-12-07 21:14:03:512 INFO] Changes to the world are resumed.') 'resume answer as the live BDS 1.26.66.1 prints it ("world", not "level") swallowed too'
Check (-not (Receive-MinimapLine 'Player disconnected: Ali, xuid: 123')) 'other lines after the resume are logged'
Check (@(Get-Messages).Count -eq 0) ('nothing written to the log: ' + (Get-Messages -join ' / '))
$script:minimapSwallowUntil = (Get-Date).AddSeconds(-1)
Check (-not (Receive-MinimapLine 'Changes to the level are resumed.')) 'after the short window a resume line (e.g. typed by the user) is logged again'
Check (-not (Receive-MinimapLine 'Changes to the world are resumed.')) 'after the short window the live resume text is logged again'

# ================= ready + list on one line, 60-second gap =================
$t1 = $t0.AddSeconds(30)
Start-MinimapSnapshot 'soon1' $t1
$res = Read-Result 'soon1'
Check ($res.Ok -eq $false -and $res.Mode -ceq 'refused' -and $res.Reason -ceq 'too soon' -and $script:rawItems.Count -eq 5) 'second snapshot within 60 s refused, nothing sent'
$t2 = $t0.AddSeconds(61)
$script:rawItems.Clear()
Start-MinimapSnapshot 'one2' $t2
Step-MinimapSnapshot $t2.AddMilliseconds(300)
Check (Receive-MinimapLine ('Data saved. Files are now ready to be copied. ' + $world + '/db/CURRENT:16, ' + $world + '/db/000213.log:200')) 'ready message with the list on the same line'
Step-MinimapSnapshot $t2.AddMilliseconds(400)
$res = Read-Result 'one2'
Check ($res.Ok -eq $true -and @($res.Files).Count -eq 2 -and (Get-Item -LiteralPath (Join-Path $snap '000213.log')).Length -eq 200 -and ($script:rawItems -join '|') -ceq 'save hold|save query|save resume') 'one-line list: copied, resumed'

# ================= timeout (injected clock) =================
Reset-MapState
$t0 = Get-Date
Start-MinimapSnapshot 'late1' $t0
foreach ($ms in 300, 1300, 2300, 15000, 29900) { Step-MinimapSnapshot $t0.AddMilliseconds($ms); [void](Receive-MinimapLine 'A previous save has not been completed.') }
Check ($null -ne $script:minimap -and -not ($script:rawItems -contains 'save resume')) 'still waiting at 29.9 s'
Step-MinimapSnapshot $t0.AddSeconds(30)
$res = Read-Result 'late1'
Check ($null -eq $script:minimap -and $script:rawItems[$script:rawItems.Count - 1] -ceq 'save resume' -and @($script:rawItems | Where-Object { $_ -ceq 'save resume' }).Count -eq 1) 'save resume at the 30-second cap'
Check ($res.Ok -eq $false -and $res.Mode -ceq 'error' -and $res.Reason -like '*30*') ('result: error with the reason: ' + $res.Reason)
Check (@(Get-Messages | Where-Object { $_ -like 'WARNING: *30*' }).Count -eq 1) 'timeout logged once'
Step-MinimapSnapshot $t0.AddSeconds(40)
Check (@($script:rawItems | Where-Object { $_ -ceq 'save resume' }).Count -eq 1) 'no second resume'

# ================= shutdown during the hold =================
Reset-MapState
$t0 = Get-Date
Start-MinimapSnapshot 'stop1' $t0
Step-MinimapSnapshot $t0.AddMilliseconds(300)
$k = Start-ServerShutdown $false
$script:shutdown = $k
Check (($script:rawItems -join '|') -ceq 'save hold|save query|save resume|list' -and $status.Status -ceq 'stopping' -and $null -eq $script:minimap) ('shutdown: save resume before the shutdown goes on: ' + ($script:rawItems -join '|'))
$res = Read-Result 'stop1'
Check ($res.Ok -eq $false -and $res.Mode -ceq 'error') 'shutdown: result error'
Start-MinimapSnapshot 'stop2' $t0.AddSeconds(120)
$res = Read-Result 'stop2'
Check ($res.Mode -ceq 'refused' -and $res.Reason -ceq 'stopping' -and -not (($script:rawItems | Select-Object -Last 1) -ceq 'save hold')) 'refused while shutting down'

# ================= copy failures =================
Reset-MapState
$t0 = Get-Date
Start-MinimapSnapshot 'lock1' $t0
Step-MinimapSnapshot $t0.AddMilliseconds(300)
[void](Receive-MinimapLine 'Data saved. Files are now ready to be copied.')
[void](Receive-MinimapLine $listLine)
$held = New-Object IO.FileStream((Join-Path $db '000213.log'), [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try { Step-MinimapSnapshot $t0.AddMilliseconds(400) } finally { $held.Dispose() }
$res = Read-Result 'lock1'
Check ($res.Ok -eq $false -and $res.Mode -ceq 'locked' -and ($script:rawItems -join '|') -ceq 'save hold|save query|save resume' -and $null -eq $script:minimap) ('file held open without sharing -> mode locked, resumed: ' + $res.Reason)
Check (@(Get-ChildItem -LiteralPath $snap -Filter '*.tmp').Count -eq 0) 'locked: no temp file left'
Reset-MapState
$t0 = Get-Date
Start-MinimapSnapshot 'short1' $t0
Step-MinimapSnapshot $t0.AddMilliseconds(300)
[void](Receive-MinimapLine 'Data saved. Files are now ready to be copied.')
[void](Receive-MinimapLine ($world + '/db/CURRENT:16, ' + $world + '/db/000213.log:999'))
Step-MinimapSnapshot $t0.AddMilliseconds(400)
$res = Read-Result 'short1'
Check ($res.Ok -eq $false -and $res.Mode -ceq 'error' -and $res.Reason -like '*000213.log*' -and $script:rawItems[$script:rawItems.Count - 1] -ceq 'save resume') ('file shorter than listed -> error, resumed: ' + $res.Reason)
Reset-MapState
$t0 = Get-Date
Start-MinimapSnapshot 'none1' $t0
Step-MinimapSnapshot $t0.AddMilliseconds(300)
[void](Receive-MinimapLine 'Data saved. Files are now ready to be copied.')
Check (Receive-MinimapLine ($world + '/level.dat:5, Other/db/CURRENT:16')) 'list without this world''s db files swallowed'
Step-MinimapSnapshot $t0.AddMilliseconds(400)
$res = Read-Result 'none1'
Check ($res.Ok -eq $false -and $res.Mode -ceq 'error' -and $script:rawItems[$script:rawItems.Count - 1] -ceq 'save resume') 'empty list -> error, resumed'
Reset-MapState
$t0 = Get-Date
Start-MinimapSnapshot 'send1' $t0
$script:sendError = $true
Step-MinimapSnapshot $t0.AddMilliseconds(300)
$script:sendError = $false
Check ($null -eq $script:minimap -and (Read-Result 'send1').Mode -ceq 'error') 'query cannot be sent -> snapshot ends (resume attempted)'

# ================= refusals =================
Reset-MapState $false
Start-MinimapSnapshot 'off1' (Get-Date)
Check ((Read-Result 'off1').Reason -ceq 'disabled' -and $script:rawItems.Count -eq 0) 'refused: map turned off'
Reset-MapState
$status.Status = 'starting'
Start-MinimapSnapshot 'start1' (Get-Date)
Check ((Read-Result 'start1').Reason -ceq 'not running' -and $script:rawItems.Count -eq 0) 'refused: server not ready'
Reset-MapState
Register-ConsoleCommand 'save hold' (Get-Date)
Start-MinimapSnapshot 'user1' (Get-Date)
Check ($script:userSaveHold -and (Read-Result 'user1').Reason -ceq 'user save hold' -and $script:rawItems.Count -eq 0) 'refused: the user typed save hold'
Register-ConsoleCommand '/save resume' (Get-Date)
Start-MinimapSnapshot 'user2' (Get-Date)
Check (-not $script:userSaveHold -and $null -ne $script:minimap -and ($script:rawItems -join '|') -ceq 'save hold') 'allowed again after the user typed save resume'
Start-MinimapSnapshot 'busy1' (Get-Date)
Check ((Read-Result 'busy1').Reason -ceq 'busy' -and $script:minimap.Id -ceq 'user2') 'refused: another snapshot in progress (it goes on)'
Register-ConsoleCommand 'save query' (Get-Date)
Check ($null -eq $script:minimap -and ($script:rawItems -join '|') -ceq 'save hold|save resume' -and (Read-Result 'user2').Mode -ceq 'error' -and -not $script:userSaveHold) 'a save command typed during a snapshot ends it first (resume)'
$script:liveBackup = @{ Id = 'x' }
Start-MinimapSnapshot 'live1' (Get-Date)
Check ((Read-Result 'live1').Reason -ceq 'busy') 'refused: a backup while running is in progress (one save pause at a time)'
$script:liveBackup = $null
Register-ConsoleCommand 'say save hold' (Get-Date)
Check (-not $script:userSaveHold) 'only a save command counts'
Reset-MapState
Start-MinimapSnapshot '..\x' (Get-Date)
Start-MinimapSnapshot '' (Get-Date)
Check ($script:rawItems.Count -eq 0 -and $null -eq $script:minimap -and -not (Test-Path -LiteralPath $snap)) 'invalid id ignored'

# ================= Java: save-off -> save-all flush -> region files copied -> save-on =================
. (Join-Path $fakeApp 'java.ps1')
$script:javaMode = $true
$jworld = 'Java Dünya'
$jsnap = Get-MinimapSnapshotDir $jworld
Check ($jsnap -ceq (Join-Path (Join-Path $MinimapDir (Get-MinimapDirKey $jworld $true)) 'snapshot') -and $jsnap -ne (Join-Path (Join-Path $MinimapDir (Get-MinimapWorldKey $jworld)) 'snapshot')) 'Java: snapshot folder of the "java:" key'
$jregion = [IO.Path]::Combine($WorldsDir, $jworld, 'dimensions', 'minecraft', 'overworld', 'region')
[void][IO.Directory]::CreateDirectory($jregion)
[IO.File]::WriteAllBytes((Join-Path $jregion 'r.0.0.mca'), (New-Bytes 9000 5))
[IO.File]::WriteAllBytes((Join-Path $jregion 'r.-3.7.mca'), (New-Bytes 100 6))
[IO.File]::WriteAllBytes((Join-Path $jregion 'r.0.0.mca.tmp'), (New-Bytes 10 7))
Check ((Get-JavaRegionDir (Join-Path $WorldsDir $jworld)) -ceq $jregion -and $null -eq (Get-JavaRegionDir (Join-Path $WorldsDir 'none'))) 'Java: region folder found (26.x layout); none -> $null'
function Reset-JavaMapState {
  Reset-MapState
  $script:status.World = $jworld
  if (Test-Path -LiteralPath $jsnap) { Remove-Item -LiteralPath $jsnap -Recurse -Force }
}
function Read-JavaResult([string]$id) {
  $p = Join-Path $jsnap ('ready-' + $id + '.json')
  if (-not (Test-Path -LiteralPath $p)) { return $null }
  return ([IO.File]::ReadAllText($p, $utf8) | ConvertFrom-Json)
}
Reset-JavaMapState
$t0 = Get-Date
Start-MinimapSnapshot 'j1' $t0
Check (($script:rawItems -join '|') -ceq 'save-off' -and $script:minimap.Stage -ceq 'off') 'Java: save-off sent first'
Check (-not (Receive-MinimapLine '[12:00:01 INFO]: <Ali> System chat: Automatic saving is now disabled') -and -not $script:minimap.OffAck) 'Java: a chat line is not an answer'
Check ((Receive-MinimapLine '[12:00:01 INFO]: System chat: Automatic saving is now disabled') -and $script:minimap.OffAck) 'Java: save-off answer taken (kept out of the log)'
Step-MinimapSnapshot $t0.AddMilliseconds(100)
Check (($script:rawItems -join '|') -ceq 'save-off|save-all flush' -and $script:minimap.Stage -ceq 'flush') 'Java: then save-all flush'
Check ((Receive-MinimapLine '[12:00:02 INFO]: System chat: Saving the game (this may take a moment!)') -and -not $script:minimap.Flushed) 'Java: "Saving the game" taken, still waiting'
Step-MinimapSnapshot $t0.AddMilliseconds(200)
Check ($null -ne $script:minimap -and ($script:rawItems -join '|') -ceq 'save-off|save-all flush') 'Java: nothing copied before "Saved the game"'
Check ((Receive-MinimapLine '[12:00:03 INFO]: System chat: Saved the game') -and $script:minimap.Flushed) 'Java: "Saved the game" taken'
Step-MinimapSnapshot $t0.AddMilliseconds(300)
$jr = Read-JavaResult 'j1'
Check ($null -eq $script:minimap -and ($script:rawItems -join '|') -ceq 'save-off|save-all flush|save-on') 'Java: copied, then save-on'
Check ($jr.Ok -eq $true -and $jr.Mode -ceq 'hold' -and $jr.World -ceq $jworld -and @($jr.Files).Count -eq 2 -and @($jr.Files | Where-Object { $_.Name -ceq 'r.0.0.mca' -and $_.Length -eq 9000 }).Count -eq 1) ('Java: result lists the region files: ' + ($jr | ConvertTo-Json -Compress -Depth 3))
Check ((Test-SameRegionFile (Join-Path $jregion 'r.0.0.mca') (Join-Path $jsnap 'r.0.0.mca')) -and [IO.File]::Exists((Join-Path $jsnap 'r.-3.7.mca')) -and -not [IO.File]::Exists((Join-Path $jsnap 'r.0.0.mca.tmp'))) 'Java: region files copied, other files not'
Check ((Receive-MinimapLine '[12:00:04 INFO]: System chat: Automatic saving is now enabled') -and -not (Receive-MinimapLine '[12:00:04 INFO]: Ali joined the game')) 'Java: the late save-on answer is swallowed, other lines are not'
# A copy that is already the same is not written again (same length and header).
$copyTime = [IO.File]::GetLastWriteTimeUtc((Join-Path $jsnap 'r.0.0.mca'))
$script:minimapLastHold = [datetime]::MinValue
$script:rawItems.Clear()
Start-MinimapSnapshot 'j2' $t0.AddMinutes(5)
[void](Receive-MinimapLine '[12:05:01 INFO]: System chat: Saving is already turned off')
Step-MinimapSnapshot $t0.AddMinutes(5).AddMilliseconds(100)
[void](Receive-MinimapLine '[12:05:02 INFO]: System chat: Saved the game')
Step-MinimapSnapshot $t0.AddMinutes(5).AddMilliseconds(200)
Check ((Read-JavaResult 'j2').Ok -eq $true -and [IO.File]::GetLastWriteTimeUtc((Join-Path $jsnap 'r.0.0.mca')) -eq $copyTime -and ($script:rawItems -join '|') -ceq 'save-off|save-all flush|save-on') 'Java: an unchanged region file is not copied again ("already turned off" accepted)'
# The Nether (26.x layout) and the End (Bukkit's <world>_the_end): copied into snapshot\DIM-1 and snapshot\DIM1, listed with the folder.
$jnether = [IO.Path]::Combine($WorldsDir, $jworld, 'dimensions', 'minecraft', 'the_nether', 'region')
$jend = [IO.Path]::Combine($WorldsDir, ($jworld + '_the_end'), 'DIM1', 'region')
[void][IO.Directory]::CreateDirectory($jnether)
[void][IO.Directory]::CreateDirectory($jend)
[IO.File]::WriteAllBytes((Join-Path $jnether 'r.0.0.mca'), (New-Bytes 300 8))
[IO.File]::WriteAllBytes((Join-Path $jend 'r.-1.2.mca'), (New-Bytes 200 9))
$jw = Join-Path $WorldsDir $jworld
Check ((Get-JavaRegionDir $jw 1) -ceq $jnether -and (Get-JavaRegionDir $jw 2) -ceq $jend -and (Get-JavaRegionDir $jw 0) -ceq $jregion -and $null -eq (Get-JavaRegionDir $jw 3) -and $null -eq (Get-JavaRegionDir (Join-Path $WorldsDir 'none') 1)) 'Java: Nether (26.x) and End (Bukkit) region folders found'
$script:minimapLastHold = [datetime]::MinValue
$script:rawItems.Clear()
Start-MinimapSnapshot 'j2b' $t0.AddMinutes(10)
[void](Receive-MinimapLine '[12:10:01 INFO]: System chat: Automatic saving is now disabled')
Step-MinimapSnapshot $t0.AddMinutes(10).AddMilliseconds(100)
[void](Receive-MinimapLine '[12:10:02 INFO]: System chat: Saved the game')
Step-MinimapSnapshot $t0.AddMinutes(10).AddMilliseconds(200)
$jr = Read-JavaResult 'j2b'
Check ($jr.Ok -eq $true -and @($jr.Files).Count -eq 4 -and @($jr.Files | Where-Object { $_.Name -ceq 'DIM-1/r.0.0.mca' -and $_.Length -eq 300 }).Count -eq 1 -and @($jr.Files | Where-Object { $_.Name -ceq 'DIM1/r.-1.2.mca' -and $_.Length -eq 200 }).Count -eq 1) ('Java: the Nether''s and the End''s files listed with their folder: ' + ($jr | ConvertTo-Json -Compress -Depth 3))
Check ((Test-SameRegionFile (Join-Path $jnether 'r.0.0.mca') ([IO.Path]::Combine($jsnap, 'DIM-1', 'r.0.0.mca'))) -and (Test-SameRegionFile (Join-Path $jend 'r.-1.2.mca') ([IO.Path]::Combine($jsnap, 'DIM1', 'r.-1.2.mca')))) 'Java: Nether and End copied into DIM-1 and DIM1'
Remove-Item -LiteralPath ([IO.Path]::Combine($WorldsDir, $jworld, 'dimensions', 'minecraft', 'the_nether')) -Recurse -Force
Remove-Item -LiteralPath (Join-Path $WorldsDir ($jworld + '_the_end')) -Recurse -Force
# save-all fails: save-on, error.
Reset-JavaMapState
Start-MinimapSnapshot 'j3' $t0
[void](Receive-MinimapLine '[12:00:01 INFO]: System chat: Automatic saving is now disabled')
Step-MinimapSnapshot $t0.AddMilliseconds(100)
[void](Receive-MinimapLine '[12:00:02 INFO]: System chat: Unable to save the game (is there enough disk space?)')
Step-MinimapSnapshot $t0.AddMilliseconds(200)
Check ($null -eq $script:minimap -and ($script:rawItems -join '|') -ceq 'save-off|save-all flush|save-on' -and (Read-JavaResult 'j3').Mode -ceq 'error' -and (Read-JavaResult 'j3').Reason -ceq (Get-LocalizedText 'sunucu dünyayı kaydedemedi' 'the server could not save the world')) 'Java: save-all failed -> save-on, error'
# No answer: save-on after the cap.
Reset-JavaMapState
Start-MinimapSnapshot 'j4' $t0
Step-MinimapSnapshot $t0.AddSeconds(29)
Check ($null -ne $script:minimap) 'Java: still waiting at 29 s'
Step-MinimapSnapshot $t0.AddSeconds(30)
Check ($null -eq $script:minimap -and ($script:rawItems -join '|') -ceq 'save-off|save-on' -and (Read-JavaResult 'j4').Reason -ceq ((Get-LocalizedText 'sunucu dünyayı {0} saniyede kaydetmedi' 'the server did not save the world within {0} seconds') -f 30) -and @(Get-Messages | Where-Object { $_ -like ((Get-LocalizedText 'WARNING: harita anlık görüntüsü alınamadı' 'WARNING: the map snapshot failed') + '*') }).Count -eq 1) 'Java: no answer -> save-on at the cap, warning'
# A save command typed on the console during a snapshot ends it (save-on first); the typed save-off is tracked.
Reset-JavaMapState
Start-MinimapSnapshot 'j5' $t0
Register-ConsoleCommand 'save-all' $t0
Check ($null -eq $script:minimap -and ($script:rawItems -join '|') -ceq 'save-off|save-on' -and (Read-JavaResult 'j5').Mode -ceq 'error') 'Java: a typed save command ends the snapshot (save-on)'
Register-ConsoleCommand '/save-off' $t0
Start-MinimapSnapshot 'j6' $t0.AddMinutes(5)
Check ((Read-JavaResult 'j6').Reason -ceq 'user save hold') 'Java: refused while the user turned saving off'
Register-ConsoleCommand 'save-on' $t0
# A world without region files: save-on, error.
Reset-JavaMapState
$script:status.World = 'No Regions'
Start-MinimapSnapshot 'j7' $t0
[void](Receive-MinimapLine '[12:00:01 INFO]: System chat: Automatic saving is now disabled')
Step-MinimapSnapshot $t0.AddMilliseconds(100)
[void](Receive-MinimapLine '[12:00:02 INFO]: System chat: Saved the game')
Step-MinimapSnapshot $t0.AddMilliseconds(200)
$j7 = [IO.File]::ReadAllText((Join-Path (Get-MinimapSnapshotDir 'No Regions') 'ready-j7.json'), $utf8) | ConvertFrom-Json
Check ($j7.Mode -ceq 'error' -and $j7.Reason -like ('*' + (Get-LocalizedText 'dünyada bölge dosyası yok' 'the world has no region files')) -and ($script:rawItems -join '|') -ceq 'save-off|save-all flush|save-on') 'Java: no region folder -> error, save-on'
$script:javaMode = $false

# ================= wiring in the host source =================
$src = [IO.File]::ReadAllText((Join-Path $fakeApp 'server-host.ps1'), [Text.Encoding]::UTF8)
$catchAt = $src.LastIndexOf("`r`n} catch {`r`n")
$finallyAt = $src.LastIndexOf("`r`n} finally {`r`n")
Check ($catchAt -gt 0 -and $finallyAt -gt $catchAt) 'outer catch and finally found'
$catchText = $src.Substring($catchAt, $finallyAt - $catchAt)
Check ($catchText.IndexOf('Stop-MinimapSnapshot') -ge 0 -and $catchText.IndexOf('Stop-MinimapSnapshot') -lt $catchText.IndexOf("Send-ServerInput 'stop'")) 'outer catch: save resume before stop'
$finallyText = $src.Substring($finallyAt)
Check ($finallyText.IndexOf('Stop-MinimapSnapshot') -ge 0 -and $finallyText.IndexOf('Stop-MinimapSnapshot') -lt $finallyText.IndexOf('New-Backup')) 'finally: snapshot ended before the backup'
Check ($src.Contains('if (-not (Receive-LiveBackupLine $s) -and -not (Receive-MinimapLine $s) -and -not (Receive-PositionLine $s)) {') -and $src.Contains("} elseif (`$line -like '__MINIMAP_SNAPSHOT__:*') {") -and $src.Contains('Register-ConsoleCommand $line (Get-Date)') -and $src.Contains('if ($script:minimap) { Step-MinimapSnapshot (Get-Date) }')) 'main loop: lines, command, console tracking and step wired'
Write-Outcome

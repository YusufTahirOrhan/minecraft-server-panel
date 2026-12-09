# Player statistics, host side: the PlayerStatsEnabled setting (common.ps1), the sessions log written at join / leave / stop,
# the heartbeat of open sessions and their recovery after a power cut (server-host.ps1 scratch copy, functions only, status I/O
# stubbed). The host itself never runs; all files are below the test's fake app folder.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'stats'
. $commonPath
$e = $null; $t = $null
$hostPath = Join-Path $fakeApp 'server-host.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($hostPath, [ref]$t, [ref]$e)
Check (@($e).Count -eq 0) 'host copy parses'
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left.Extent.Text -notin '$created', '$mutex', '$ErrorActionPreference') { . ([scriptblock]::Create($s.Extent.Text)) }
}

# ---- stubs ----
function Write-Status($d) { }
function Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ }) }
function D([string]$s) { [datetime]::ParseExact($s, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) }
function Read-Lines { $p = Join-Path $StatsDir 'sessions.jsonl'; if (Test-Path -LiteralPath $p) { @([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) -split "`n" | Where-Object { $_ } | ForEach-Object { ConvertFrom-Json $_ }) } else { @() } }
function Read-Open { $p = Join-Path $StatsDir 'open-sessions.json'; if (Test-Path -LiteralPath $p) { ConvertFrom-Json ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)) | ForEach-Object { $_ } } else { $null } }
function Reset-Stats { if (Test-Path -LiteralPath $StatsDir) { Remove-Item -LiteralPath $StatsDir -Recurse -Force }; $script:statsOpen = [ordered]@{}; $script:statsWarned = $false; $script:writer = New-Object System.IO.StringWriter }
$script:writer = New-Object System.IO.StringWriter
$script:playerIdKey = 'Xuid'
$script:history = @{}
$playerDetails = [ordered]@{}
$script:matched = New-Object 'System.Collections.Generic.HashSet[string]'
$status = [ordered]@{ Status = 'running'; World = 'Alpha'; Players = @(); PlayerDetails = @() }
$script:settings = @{ PlayerStatsEnabled = $true; AutoShutdownMinutes = 0; Language = 'en' }

# ================= settings and paths (common.ps1) =================
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
Check ((Get-ManagementSettings).PlayerStatsEnabled -eq $true) 'settings: statistics on by default'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"PlayerStatsEnabled":false}')
Check ((Get-ManagementSettings).PlayerStatsEnabled -eq $false) 'settings: false read'
foreach ($bad in '"false"', '0', 'null') {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"PlayerStatsEnabled":' + $bad + '}')
  Check ((Get-ManagementSettings).PlayerStatsEnabled -eq $true) ('settings: invalid value ' + $bad + ' -> on')
}
Remove-Item -LiteralPath $ManagementSettingsFile -Force
Check ($StatsDir -eq (Join-Path $AppDir 'stats')) 'Bedrock statistics in app\stats'
Use-Edition 'java'
Check ($StatsDir -eq (Join-Path $JavaStateDir 'stats')) 'Java statistics in app\java\stats'
Use-Edition 'bedrock'
Check ($StatsDir -eq (Join-Path $AppDir 'stats')) 'back to Bedrock: app\stats'

# ================= join / leave / stop =================
Reset-Stats
Set-PlayerJoined 'Steve' '2535400000000001'
Set-PlayerJoined 'Çağrı' ''
$o = Read-Open
$o = @(Read-Open)
Check ($o.Count -eq 2 -and ($o | Where-Object { $_.N -ceq 'Steve' -and $_.Id -ceq '2535400000000001' -and $_.W -ceq 'Alpha' }) -and ($o | Where-Object { $_.N -ceq 'Çağrı' -and $_.Id -ceq '' })) 'join: both in open-sessions.json (the one without an xuid by name), with the world'
Check (@(Read-Lines).Count -eq 0) 'join: nothing in the log yet'
Set-PlayerJoined 'Steve' '2535400000000001'
Check (@(Read-Open).Count -eq 2) 'a second join of an online player keeps its session'
Set-PlayerLeft 'Steve'
$l = @(Read-Lines)
Check ($l.Count -eq 1 -and $l[0].N -ceq 'Steve' -and $l[0].Id -ceq '2535400000000001' -and $l[0].W -ceq 'Alpha' -and $l[0].How -ceq 'leave' -and (ConvertFrom-StatsTime $l[0].S) -and (ConvertFrom-StatsTime $l[0].E) -ge (ConvertFrom-StatsTime $l[0].S)) 'leave: one line with world, id, name, start, end, How=leave'
Check (@(Read-Open).Count -eq 1 -and (Read-Open)[0].N -ceq 'Çağrı') 'leave: removed from the open sessions'
Set-PlayerLeft 'Çağrı' 'stop'
$l = @(Read-Lines)
Check ($l.Count -eq 2 -and $l[1].N -ceq 'Çağrı' -and $l[1].Id -ceq '' -and $l[1].How -ceq 'stop') 'stop: line with How=stop; the non-ASCII name kept'
Check ($null -eq (Read-Open)) 'nobody online: open-sessions.json removed'
$bytes = [IO.File]::ReadAllBytes((Join-Path $StatsDir 'sessions.jsonl'))
Check ($bytes[0] -eq [byte][char]'{' -and $bytes[$bytes.Length - 1] -eq 10) 'sessions.jsonl: UTF-8 without BOM, one line per session'
Set-PlayerLeft 'Nobody'
Check (@(Read-Lines).Count -eq 2) 'leave of a player without a session: no line'

$script:settings.PlayerStatsEnabled = $false
Set-PlayerJoined 'Bob' '2535400000000009'
Check ($null -eq (Read-Open)) 'statistics off: no open session at join'
Set-PlayerLeft 'Bob'
Check (@(Read-Lines).Count -eq 2) 'statistics off: no line at leave'
Check ($script:history['2535400000000009'] -and $script:history['2535400000000009'].SessionCount -eq 1) 'statistics off: players.json still kept'
$script:settings.PlayerStatsEnabled = $true

# ================= session times and the heartbeat (fake clock) =================
Reset-Stats
$T0 = D '2026-11-30 23:50:00'
Open-StatsSession 'Alex' 'a1' $T0
$script:statsHeartbeat = $T0
Update-StatsHeartbeat $T0.AddSeconds(30)
Check ((Read-Open)[0].LastSeen -ceq '2026-11-30T23:50:00') 'heartbeat: not written again within a minute'
Update-StatsHeartbeat $T0.AddSeconds(61)
Check ((Read-Open)[0].LastSeen -ceq '2026-11-30T23:51:01') 'heartbeat: LastSeen written after a minute'
Update-StatsHeartbeat $T0.AddHours(-3)
Check ((Read-Open)[0].LastSeen -ceq '2026-11-30T20:50:00') 'heartbeat: a clock moved back hours does not stop it'
Close-StatsSession 'Alex' 'leave' $T0.AddMinutes(25)
$l = @(Read-Lines)
Check ($l.Count -eq 1 -and $l[0].S -ceq '2026-11-30T23:50:00' -and $l[0].E -ceq '2026-12-01T00:15:00') 'a session over midnight is one line (the panel splits it per day)'
Open-StatsSession 'Alex' 'a1' $T0
Close-StatsSession 'Alex' 'leave' $T0.AddMinutes(-5)
Check ((@(Read-Lines))[1].E -ceq '2026-11-30T23:50:00') 'end before the start (clock moved back): zero minutes'

# ================= recovery after a power cut =================
Reset-Stats
$now = Get-Date
$s1 = $now.AddHours(-3); $seen1 = $now.AddHours(-2)
$script:history = @{}
$h = [ordered]@{ Name = 'Steve'; Xuid = 'x1'; FirstJoin = $s1.AddDays(-9).ToString('s'); LastJoin = $s1.ToString('s'); LastLeave = $s1.AddDays(-1).ToString('s'); TotalMinutes = 10.0; SessionCount = 4 }
$script:history['x1'] = $h
[void](New-Item -ItemType Directory -Path $StatsDir -Force)
$open = @(
  [ordered]@{ W = 'Alpha'; Id = 'x1'; N = 'Steve'; S = $s1.ToString('s'); LastSeen = $seen1.ToString('s') },
  [ordered]@{ W = 'Alpha'; Id = ''; N = 'Kid'; S = $s1.ToString('s'); LastSeen = $s1.AddMinutes(-5).ToString('s') },
  [ordered]@{ W = 'Alpha'; Id = 'x3'; N = 'Future'; S = $now.AddHours(2).ToString('s'); LastSeen = $now.AddHours(3).ToString('s') },
  [ordered]@{ W = 'Alpha'; Id = 'x4'; S = $s1.ToString('s') },
  [ordered]@{ W = 'Alpha'; Id = 'x5'; N = 'Junk'; S = 'yesterday' })
[IO.File]::WriteAllText((Join-Path $StatsDir 'open-sessions.json'), (ConvertTo-Json -InputObject $open -Depth 3))
Restore-OpenStatsSessions $now
$l = @(Read-Lines)
Check ($l.Count -eq 2) 'recovery: two valid sessions closed; a future start, a missing name and a bad time skipped'
$steve = $l | Where-Object { $_.N -ceq 'Steve' }
Check ($steve -and $steve.How -ceq 'recovered' -and $steve.S -ceq $s1.ToString('s') -and $steve.E -ceq $seen1.ToString('s')) 'recovery: closed at LastSeen with How=recovered'
$kid = $l | Where-Object { $_.N -ceq 'Kid' }
Check ($kid -and $kid.E -ceq $kid.S) 'recovery: LastSeen before the start -> zero minutes'
Check ([math]::Abs($script:history['x1'].TotalMinutes - 70) -lt 0.2 -and $script:history['x1'].LastLeave -ceq $seen1.ToString('s')) 'recovery: the minutes and the last leave added to players.json (10 + 60)'
$saved = ConvertFrom-Json ([IO.File]::ReadAllText($PlayersFile, [Text.Encoding]::UTF8))
Check ([math]::Abs((@($saved) | Where-Object { $_.Xuid -ceq 'x1' }).TotalMinutes - 70) -lt 0.2) 'recovery: players.json written'
Check ($null -eq (Read-Open)) 'recovery: open-sessions.json removed'
Restore-OpenStatsSessions $now
Check (@(Read-Lines).Count -eq 2) 'recovery runs once: nothing left to close'
[IO.File]::WriteAllText((Join-Path $StatsDir 'open-sessions.json'), 'not json {')
Restore-OpenStatsSessions $now
Check (@(Read-Lines).Count -eq 2 -and @(Messages | Where-Object { $_ -match 'could not write the player statistics|oyuncu istatistikleri yazılamadı' }).Count -eq 1) 'a corrupt open-sessions.json: nothing added, one warning'

# ================= a statistics folder that cannot be written =================
Reset-Stats
$blocked = Join-Path $fakeApp 'stats-blocked'
[IO.File]::WriteAllText($blocked, 'a file where the folder should be')
$StatsDir = $blocked
$err = $null
try {
  Open-StatsSession 'Steve' 'x1' (Get-Date)
  Close-StatsSession 'Steve' 'leave' (Get-Date)
  Open-StatsSession 'Alex' 'x2' (Get-Date)
} catch { $err = $_ }
Check ($null -eq $err) 'unwritable statistics folder: no error reaches the server loop'
Check (@(Messages | Where-Object { $_ -match 'could not write the player statistics|oyuncu istatistikleri yazılamadı' }).Count -eq 1) 'unwritable statistics folder: the warning is logged once'
Remove-Item -LiteralPath $blocked -Force
$StatsDir = Join-Path $AppDir 'stats'

# ================= position sampling interval (common.ps1) =================
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
Check ((Get-ManagementSettings).PositionSampleMs -eq 1000) 'settings: positions sampled every second by default'
foreach ($ok in 100, 250, 60000) {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"PositionSampleMs":' + $ok + '}')
  Check ((Get-ManagementSettings).PositionSampleMs -eq $ok) ('settings: interval ' + $ok + ' read')
}
foreach ($bad in '"250"', '300', '0', '-100', '100.5', '1e9', 'null', 'true') {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"PositionSampleMs":' + $bad + '}')
  Check ((Get-ManagementSettings).PositionSampleMs -eq 1000) ('settings: invalid interval ' + $bad + ' -> 1000')
}
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= how far they got (progress aggregates) =================
function Reset-Progress { Reset-Stats; $script:statsProgress = @{}; $script:statsSampleAt = @{}; $script:statsProgressSaved = [datetime]::MinValue }
function P([string]$name, [int]$dim, [double]$x, [double]$y, [double]$z, $xp = $null) { [ordered]@{ Name = $name; Dimension = $dim; X = $x; Y = $y; Z = $z; Yaw = 0; XpLevel = $xp } }
function Read-Progress { $p = Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey 'Alpha') + '.json'); if (Test-Path -LiteralPath $p) { ConvertFrom-Json ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)) } else { $null } }
Reset-Progress
$script:settings = @{ PlayerStatsEnabled = $true; PositionSampleMs = 1000; Language = 'en' }
$status.World = 'Alpha'
$t0 = D '2026-12-01 10:00:00'
Open-StatsSession 'Steve' 'x1' $t0
Open-StatsSession 'Alex' '' $t0
Update-StatsProgress @((P 'Steve' 0 20.4 64 -3), (P 'Alex' 1 0 30 0 12), (P 'Ghost' 0 1 1 1)) $t0
Update-StatsProgress @((P 'Steve' 0 40 10 -40)) $t0.AddSeconds(1)
Update-StatsProgress @((P 'Steve' 0 40 10 -40)) $t0.AddSeconds(11)
$e = $script:statsProgress['Alpha']
$s = $e.Root['Players']['x1']
$d = $s['Dim']['0']
Check ($s['N'] -ceq 'Steve' -and $d['First'] -ceq '2026-12-01T10:00:00' -and $d['Far'] -eq 56.6 -and $d['MinY'] -eq 10 -and $d['MaxY'] -eq 64) 'progress: first visit, farthest from 0,0 (56.6), lowest and highest Y'
Check ($d['Sec'] -eq 4 -and $s['Heat']['0']['1,-1'] -eq 1 -and $s['Heat']['0']['2,-3'] -eq 3) 'progress: weights 1 s (first), 1 s, then capped at two intervals after a 10 s gap; heat cells by floor(x/16), floor(z/16)'
$a = $e.Root['Players']['name:Alex']
Check ($a -and $a['Dim']['1']['MinY'] -eq 30 -and $a['Xp'] -eq 12 -and -not $a['Dim'].ContainsKey('0') -and -not $e.Root['Players'].ContainsKey('name:Ghost')) 'progress: a player without an id by name, Nether only, XP level; a player without a session is ignored'
Check ($null -eq (Read-Progress)) 'progress: not written on every sample'
Save-StatsProgress $t0.AddSeconds(11)
$p = Read-Progress
Check ($p -and $p.W -ceq 'Alpha' -and $p.Players.x1.Dim.'0'.Far -eq 56.6 -and $p.Players.'name:Alex'.Xp -eq 12) 'progress: written to stats\progress-<world key>.json'
$raw = [IO.File]::ReadAllText((Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey 'Alpha') + '.json')))
Check (-not $raw.Contains('"X"') -and -not $raw.Contains('20.4') -and -not $raw.Contains('"Z"')) 'progress: no raw positions stored (aggregates only)'
Update-StatsProgress @((P 'Steve' 0 500 -50 0)) $t0.AddSeconds(12)
Save-StatsProgress $t0.AddSeconds(40)
Check ((Read-Progress).Players.x1.Dim.'0'.Far -eq 56.6 -and $e.Dirty) 'progress: at most one write a minute'
Save-StatsProgress $t0.AddSeconds(72)
Check ((Read-Progress).Players.x1.Dim.'0'.Far -eq 500 -and (Read-Progress).Players.x1.Dim.'0'.MinY -eq -50) 'progress: written a minute later'
Close-StatsSession 'Alex' 'leave' $t0.AddSeconds(73)
Check (-not $script:statsSampleAt.ContainsKey('Alex')) 'progress: leaving forgets the time of the previous sample'
# the panel's reset deletes the file: what the host still holds is dropped, not written back
Remove-Item -LiteralPath (Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey 'Alpha') + '.json')) -Force
Update-StatsProgress @((P 'Steve' 0 1 70 1)) $t0.AddSeconds(80)
Save-StatsProgress $t0.AddSeconds(200) $true
Check ($null -eq (Read-Progress) -and -not $script:statsProgress.ContainsKey('Alpha')) 'progress: a file deleted by the reset is not written back'
Update-StatsProgress @((P 'Steve' 0 3 71 4)) $t0.AddSeconds(81)
Save-StatsProgress $t0.AddSeconds(300) $true
$p = Read-Progress
Check ($p -and $p.Players.x1.Dim.'0'.Far -eq 5 -and $null -eq $p.Players.'name:Alex') 'progress: after a reset it starts over'
[IO.File]::WriteAllText((Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey 'Alpha') + '.json')), 'not json {')
$script:statsProgress = @{}
Update-StatsProgress @((P 'Steve' 2 8 50 6)) $t0.AddSeconds(400)
Save-StatsProgress $t0.AddSeconds(500) $true
Check ((Read-Progress).Players.x1.Dim.'2'.MaxY -eq 50) 'progress: a corrupt file starts over'
$script:settings.PlayerStatsEnabled = $false
$before = [IO.File]::ReadAllText((Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey 'Alpha') + '.json')))
Update-StatsProgress @((P 'Steve' 0 900 1 900)) $t0.AddSeconds(501)
Save-StatsProgress $t0.AddSeconds(600) $true
Check ([IO.File]::ReadAllText((Join-Path $StatsDir ('progress-' + (Get-MinimapWorldKey 'Alpha') + '.json'))) -ceq $before) 'progress: nothing gathered with the statistics off'
$script:settings.PlayerStatsEnabled = $true

# ================= sampling timer and the main loop pause =================
$script:requests = 0
function Request-Positions { $script:requests++ }
$script:positionQueue = New-Object System.Collections.Queue
$playerDetails = [ordered]@{ Steve = @{ Name = 'Steve' } }
$status.Status = 'running'
$now = D '2026-12-01 12:00:00'
$script:positionNextAt = [datetime]::MinValue
$script:positionWatchUntil = [datetime]::MinValue
Check (Test-PositionSamplingActive $now) 'sampling: on while players are online and the statistics are on'
$script:settings.PlayerStatsEnabled = $false
Check (-not (Test-PositionSamplingActive $now)) 'sampling: off with the statistics off and no panel watching'
$script:positionWatchUntil = $now.AddSeconds(15)
Check (Test-PositionSamplingActive $now) 'sampling: on for a while after a panel asked (__POSITION__)'
$script:settings.PlayerStatsEnabled = $true
$playerDetails = [ordered]@{}
Check (-not (Test-PositionSamplingActive $now)) 'sampling: off with nobody online'
$playerDetails = [ordered]@{ Steve = @{ Name = 'Steve' } }
$script:settings.PositionSampleMs = 250
Invoke-PositionSampling $now
Invoke-PositionSampling $now.AddMilliseconds(100)
Check ($script:requests -eq 1 -and $script:positionNextAt -eq $now.AddMilliseconds(250)) 'sampling: one sample, the next one an interval later'
Invoke-PositionSampling $now.AddMilliseconds(250)
Check ($script:requests -eq 2) 'sampling: due after the interval'
$script:positionQueue.Enqueue(@{ Name = 'Steve'; Time = $now.AddMilliseconds(250) })
Invoke-PositionSampling $now.AddMilliseconds(600)
Check ($script:requests -eq 2) 'sampling: waits for the answers of the previous sample'
Invoke-PositionSampling $now.AddSeconds(10)
Check ($script:requests -eq 3) 'sampling: answers missing for over 5 s do not block it'
$script:positionQueue.Clear()
Invoke-PositionSampling $now.AddSeconds(-30)
Check ($script:requests -eq 4) 'sampling: a clock moved backwards does not stop it'
$script:positionNextAt = $now.AddMilliseconds(80)
Check ((Get-LoopSleepMs $now) -eq 80 -and (Get-LoopSleepMs $now.AddSeconds(1)) -eq 10) 'loop pause: until the next sample under a second (at least 10 ms)'
$script:positionQueue.Enqueue(@{ Name = 'Steve'; Time = $now })
Check ((Get-LoopSleepMs $now.AddSeconds(1)) -eq 200) 'loop pause: 200 ms while answers are awaited (an output line ends it)'
$script:positionQueue.Clear()
$script:settings.PositionSampleMs = 1000
Check ((Get-LoopSleepMs $now) -eq 200) 'loop pause: 200 ms with samples a second or more apart'
$playerDetails = [ordered]@{}
$script:settings.PositionSampleMs = 100
Check ((Get-LoopSleepMs $now) -eq 200) 'loop pause: 200 ms while not sampling'
$script:settings.PositionSampleMs = 9999
Check ((Get-PositionSampleMs) -eq 1000) 'sampling: an interval not among the choices -> 1000 ms'

# ================= Bedrock answers kept out of the log =================
$script:javaMode = $false
$script:positionQueue.Clear()
$script:positionBuffer = $null
$script:positionResults = New-Object 'System.Collections.Generic.List[object]'
$script:positionBlankUntil = (Get-Date).AddSeconds(5)
Check ((Receive-PositionLine '') -and -not (Receive-PositionLine 'Some other line')) 'the empty line after an answer is not logged; other lines are'
$script:positionBlankUntil = (Get-Date).AddSeconds(-1)
Check (-not (Receive-PositionLine '')) 'an empty line long after the last request is logged as usual'
$script:positionQueue.Enqueue(@{ Name = 'Steve'; Time = (Get-Date) })
Check (Receive-PositionLine '[2026-12-01 12:00:00:000 INFO] Target data: [{"dimension":1,"position":{"x":1.54,"y":64.0,"z":-2.06},"uniqueId":"-4294967295","yRot":90.4}]') 'a querytarget answer is caught'
$r = $script:positionResults.ToArray()
Check ($r.Count -eq 1 -and $r[0].Name -ceq 'Steve' -and $r[0].Dimension -eq 1 -and $r[0].X -eq 1.5 -and $r[0].Z -eq -2.1 -and $r[0].Yaw -eq 90) ('answer parsed: ' + ($r | ConvertTo-Json -Compress))
$pj = ConvertFrom-Json ([IO.File]::ReadAllText($PositionsFile))
Check (@($pj.Players).Count -eq 1 -and $pj.Players[0].Name -ceq 'Steve' -and $pj.Players[0].Y -eq 64 -and $pj.Time) 'positions.json written in place'
$sd = $script:statsProgress['Alpha'].Root['Players']['x1']['Dim']
Check ($sd.ContainsKey('1') -and $sd['1']['MaxY'] -eq 64 -and @(Messages | Where-Object { $_ -match 'could not write the player statistics' }).Count -eq 0) 'a finished sample (a List of records) updates the progress, without warnings'
# ================= wiring in the host =================
$hostText = [IO.File]::ReadAllText($hostPath, [Text.Encoding]::UTF8)
Check ($hostText.Contains("  Read-PlayerHistory`r`n  Restore-OpenStatsSessions (Get-Date)`r`n")) 'start: open sessions recovered right after reading players.json'
Check ($hostText.Contains("      Update-StatsHeartbeat (Get-Date)`r`n")) 'main loop: heartbeat'
Check ($hostText.Contains('if (-not $shutdown) { Invoke-PositionSampling (Get-Date) }') -and $hostText.Contains('Wait-ServerOutput $outputTask (Get-LoopSleepMs (Get-Date))')) 'main loop: position sampling and a pause that ends with the next output line'
Check ($hostText.Contains("try { Set-PlayerLeft `$name 'stop' } catch { }")) 'stop: the players still online are logged with How=stop'
Check ($hostText.Contains('Open-StatsSession $name $xuid ([datetime]$now)') -and $hostText.Contains('Close-StatsSession $name $how (Get-Date)')) 'join and leave open and close the session'

Reset-Stats
Write-Outcome

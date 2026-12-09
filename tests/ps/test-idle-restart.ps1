# Idle restart to update (AutoUpdateRestartEnabled): settings parsing (common.ps1), the host's decision with a fake clock and the
# hand-over after the stop (server-host.ps1 scratch copy, functions only, stubbed process / status I/O). The host itself never runs;
# no time passes for real; auto-update.ps1 is never started (Start-UpdateCheck / Start-UpdateRestart are stubbed).
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'idle-restart'
. $commonPath
$e = $null; $t = $null
$hostPath = Join-Path $fakeApp 'server-host.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($hostPath, [ref]$t, [ref]$e)
Check (@($e).Count -eq 0) 'host copy parses'
Check ($ast.ParamBlock -and @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) -contains 'IdleFrom') 'host takes -IdleFrom (given by auto-update.ps1 after an idle restart)'
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left.Extent.Text -notin '$created', '$mutex', '$ErrorActionPreference') { . ([scriptblock]::Create($s.Extent.Text)) }
}
Check ($UpdateCheckFirstMinutes -eq 10 -and $UpdateCheckEveryMinutes -eq 120 -and $UpdateCheckMaxAgeHours -eq 6 -and $UpdateRestartGapHours -eq 6 -and $UpdateRestartQuietMinutes -eq 30) 'host constants: first check after 10 min, then every 2 h; checks older than 6 h ignored; one restart in 6 h; 30-minute quiet window'

# ---- stubs ----
$script:raw = New-Object System.Collections.Generic.List[string]
$script:statusWrites = 0
$script:checkStarts = 0
function Send-ServerInputRaw([string]$command) { $script:raw.Add($command) }
function Write-Status($d) { $script:statusWrites++ }
function Stop-Internet { }
function Start-UpdateCheck { $script:checkStarts++; return $script:fakeCheck }
function Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
function D([string]$s) { [datetime]::ParseExact($s, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) }
$Edition = 'bedrock'
$T0 = D '2027-03-01 12:00:00'
function New-Settings { @{ AutoUpdateEnabled = $true; AutoUpdateRestartEnabled = $true; AutoUpdateRestartMinutes = 10; AutoShutdownMinutes = 0; Language = 'en' } }
function New-CheckResult { [pscustomobject]@{ Time = $T0.AddHours(-1).ToString('s'); Edition = 'bedrock'; Available = $true; Target = '1.26.70.3'; Key = 'bedrock:1.26.70.3'; Error = $null; LastIdle = $null } }
function State($settings, $check, $idle, [int]$players = 0, [string]$statusName = 'running', $scheduled = $null, $now = $T0) { Get-UpdateRestartState $settings $check 'bedrock' $idle $players $statusName $scheduled $now }

# ================= settings (common.ps1) =================
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
$a = Get-ManagementSettings
Check ($a.AutoUpdateRestartEnabled -eq $false -and $a.AutoUpdateRestartMinutes -eq 10) 'settings: idle restart off by default, 10 minutes'
foreach ($m in 5, 10, 30) {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoUpdateRestartEnabled":true,"AutoUpdateRestartMinutes":' + $m + '}')
  $a = Get-ManagementSettings
  Check ($a.AutoUpdateRestartEnabled -eq $true -and $a.AutoUpdateRestartMinutes -eq $m) ('settings: ' + $m + ' minutes read')
}
foreach ($bad in '7', '"10"', '0', '-5', '10.5', 'null', 'true') {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoUpdateRestartEnabled":"yes","AutoUpdateRestartMinutes":' + $bad + '}')
  $a = Get-ManagementSettings
  Check ($a.AutoUpdateRestartEnabled -eq $false -and $a.AutoUpdateRestartMinutes -eq 10) ('settings: invalid minutes ' + $bad + ' -> 10; a string for the switch -> off')
}
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= Test-StopCommandPending (common.ps1) =================
Get-ChildItem -LiteralPath $CommandsDir -File -ErrorAction SilentlyContinue | Remove-Item -Force
Check (-not (Test-StopCommandPending)) 'no command files: no stop pending'
Write-CommandFile 'say hello'
Check (-not (Test-StopCommandPending)) 'another command: no stop pending'
Write-CommandFile '__STOP__:countdown'
Check (Test-StopCommandPending) '__STOP__:countdown waiting: stop pending'
Get-ChildItem -LiteralPath $CommandsDir -File | Remove-Item -Force
Write-CommandFile '__STOP__'
Check (Test-StopCommandPending) '__STOP__ waiting: stop pending'
Get-ChildItem -LiteralPath $CommandsDir -File | Remove-Item -Force

# ================= Get-UpdateRestartState (fake clock) =================
$s = New-Settings; $c = New-CheckResult
$r = State $s $c $T0.AddMinutes(-11)
Check ($r -and $r.Due -and $r.At -eq $T0.AddMinutes(-1) -and $r.Target -ceq '1.26.70.3') 'due: newer version, nobody online for 11 of 10 minutes'
$r = State $s $c $T0.AddMinutes(-10)
Check ($r -and $r.Due) 'due exactly at 10 minutes'
$r = State $s $c $T0.AddMinutes(-4)
Check ($r -and -not $r.Due -and $r.At -eq $T0.AddMinutes(6)) 'waiting: idle 4 of 10 minutes -> pending, restart time shown'
$r = State $s $c $null 2
Check ($r -and -not $r.Due -and $null -eq $r.At) 'players online: pending without a time'
$s2 = New-Settings; $s2.AutoUpdateRestartMinutes = 30
Check (-not (State $s2 $c $T0.AddMinutes(-11)).Due -and (State $s2 $c $T0.AddMinutes(-30)).Due) '30-minute setting: not due at 11, due at 30'
$s2 = New-Settings; $s2.AutoUpdateEnabled = $false
Check ($null -eq (State $s2 $c $T0.AddMinutes(-60))) 'automatic updates off: never'
$s2 = New-Settings; $s2.AutoUpdateRestartEnabled = $false
Check ($null -eq (State $s2 $c $T0.AddMinutes(-60))) 'idle restart off: never'
Check ($null -eq (State $s $null $T0.AddMinutes(-60))) 'no check yet: never'
$c2 = New-CheckResult; $c2.Available = $false
Check ($null -eq (State $s $c2 $T0.AddMinutes(-60))) 'nothing newer: never'
$c2 = New-CheckResult; $c2.Edition = 'java'
Check ($null -eq (State $s $c2 $T0.AddMinutes(-60))) 'a check of the other edition: never'
$c2 = New-CheckResult; $c2.Time = $T0.AddHours(-7).ToString('s')
Check ($null -eq (State $s $c2 $T0.AddMinutes(-60))) 'check older than 6 hours: never'
$c2 = New-CheckResult; $c2.Time = $T0.AddMinutes(20).ToString('s')
Check ($null -eq (State $s $c2 $T0.AddMinutes(-60))) 'check time in the future (clock moved): never'
$c2 = New-CheckResult; $c2.Time = 'junk'
Check ($null -eq (State $s $c2 $T0.AddMinutes(-60))) 'invalid check time: never'
$c2 = New-CheckResult; $c2.LastIdle = $T0.AddHours(-2).ToString('s')
Check ($null -eq (State $s $c2 $T0.AddMinutes(-60))) 'an idle restart 2 hours ago: not again (at most one in 6 hours)'
$c2.LastIdle = $T0.AddHours(-7).ToString('s')
Check ((State $s $c2 $T0.AddMinutes(-60)).Due) 'the last idle restart 7 hours ago: due again'
foreach ($st in 'starting', 'stopping', 'backingUp') { Check ($null -eq (State $s $c $T0.AddMinutes(-60) 0 $st)) ('status ' + $st + ': never') }
Check ($null -eq (State $s $c $T0.AddMinutes(-11) 0 'running' $T0.AddMinutes(20))) 'scheduled stop in 20 minutes: not done (the next start updates)'
Check ((State $s $c $T0.AddMinutes(-11) 0 'running' $T0.AddMinutes(40)).Due) 'scheduled stop in 40 minutes: due'
Check ($null -eq (State $s $c $T0.AddMinutes(-4) 0 'running' $T0.AddMinutes(30))) 'waiting, the scheduled stop 24 minutes after the restart time: not pending'
$s2 = New-Settings; $s2.AutoShutdownMinutes = 30
Check ($null -eq (State $s2 $c $T0.AddMinutes(-11))) 'automatic shutdown due in 19 minutes: not done (it stops anyway; the next start updates)'
$s2.AutoShutdownMinutes = 120
Check ((State $s2 $c $T0.AddMinutes(-11)).Due) 'automatic shutdown 109 minutes away: due'
$s2.AutoShutdownMinutes = 30
$r = State $s2 $c $null 1
Check ($r -and -not $r.Due) 'automatic shutdown on but a player online: still pending (nothing is due yet)'

# ================= Test-UpdateRestartLaunch =================
$k = @{ UpdateRestart = $true; ManualRequest = $false }
Check (Test-UpdateRestartLaunch $k $false $true $false) 'launch: idle restart, ready, no stop, Windows running'
Check (-not (Test-UpdateRestartLaunch @{ UpdateRestart = $true; ManualRequest = $true } $false $true $false)) 'no launch: a manual stop during the idle-restart shutdown'
Check (-not (Test-UpdateRestartLaunch $k $true $true $false)) 'no launch: Windows is shutting down'
Check (-not (Test-UpdateRestartLaunch $k $false $false $false)) 'no launch: the server never became ready'
Check (-not (Test-UpdateRestartLaunch $k $false $true $true)) 'no launch: Stop pressed while it backed up'
Check (-not (Test-UpdateRestartLaunch @{ UpdateRestart = $false } $false $true $false) -and -not (Test-UpdateRestartLaunch $null $false $true $false)) 'no launch: any other stop'

# ================= Invoke-UpdateRestartCheck (main loop) =================
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"en"}')   # log texts in English
$script:LanguageCache = $null
function Reset-Host {
  $script:writer = New-Object System.IO.StringWriter
  $script:raw.Clear(); $script:statusWrites = 0; $script:checkStarts = 0
  $script:settings = New-Settings
  $script:status = [ordered]@{ Status = 'running'; Ready = 'x'; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 0; IdleSince = $null; ScheduledStop = $null; UpdatePending = $null; UpdateRestartAt = $null }
  $script:playerDetails = [ordered]@{}
  $script:idleSince = $null
  $script:scheduledStopAt = $null
  $script:listResult = $null
  $script:minimap = $null
  $script:updateCheckAt = $null; $script:updateCheckProcess = $null; $script:updateCheckStart = $null; $script:updateCheck = $null
  $script:updateRestartTime = [datetime]::MinValue
  $script:fakeCheck = [pscustomobject]@{ HasExited = $false }
  $script:fakeCheck | Add-Member -MemberType ScriptMethod -Name Dispose -Value { }
  Remove-Item -LiteralPath $AutoUpdateCheckFile -Force -ErrorAction SilentlyContinue
}
function Write-CheckFile($o) { [IO.File]::WriteAllText($AutoUpdateCheckFile, (ConvertTo-Json -InputObject $o)) }

Reset-Host
$script:idleSince = $T0
Check ($null -eq (Invoke-UpdateRestartCheck $T0) -and $script:checkStarts -eq 0) 'before the server is ready (no check time): no check'
$script:updateCheckAt = $T0.AddMinutes(10)
Check ($null -eq (Invoke-UpdateRestartCheck $T0.AddMinutes(5)) -and $script:checkStarts -eq 0) 'first check not before 10 minutes'
$script:settings.AutoUpdateRestartEnabled = $false
[void](Invoke-UpdateRestartCheck $T0.AddMinutes(11))
Check ($script:checkStarts -eq 0) 'setting off: no check is started'
$script:settings.AutoUpdateRestartEnabled = $true
[void](Invoke-UpdateRestartCheck $T0.AddMinutes(11).AddSeconds(2))
Check ($script:checkStarts -eq 0) 'evaluated at most every 5 seconds'
[void](Invoke-UpdateRestartCheck $T0.AddMinutes(11).AddSeconds(10))
Check ($script:checkStarts -eq 1 -and $script:updateCheckAt -eq $T0.AddMinutes(131).AddSeconds(10)) 'check started at 10+ minutes; the next one 2 hours later'
[void](Invoke-UpdateRestartCheck $T0.AddMinutes(12))
Check ($script:checkStarts -eq 1 -and $null -eq $script:updateCheck) 'while the check runs: no second one, no result yet'
$o = New-CheckResult; $o.Time = $T0.AddMinutes(12).ToString('s')
Write-CheckFile $o
$script:fakeCheck.HasExited = $true
$r = Invoke-UpdateRestartCheck $T0.AddMinutes(13)
Check ($script:updateCheck.Target -ceq '1.26.70.3' -and $null -eq $script:updateCheckProcess) 'finished check read from auto-update-check.json'
Check ((Messages) -contains 'A new version is available: 1.26.70.3. Once nobody has been online for 10 minutes, the server is updated and restarted.') 'the new version is logged' ((Messages) -join ' | ')
Check ($r -and $r.UpdateRestart -and $r.Automatic -and $r.IdleSince -eq $T0 -and $script:status.Status -ceq 'stopping') 'idle 13 of 10 minutes: shutdown started (automatic: cancelled if someone joins; marked UpdateRestart; idle time kept)'
Check ((Messages) -contains 'Version 1.26.70.3 is available and nobody has been online for 10 minutes; restarting the server to update it.') 'the restart is logged'

Reset-Host
$script:updateCheck = New-CheckResult
$script:idleSince = $T0.AddMinutes(-3)
$r = Invoke-UpdateRestartCheck $T0
Check ($null -eq $r -and $script:status.UpdatePending -ceq '1.26.70.3' -and $script:status.UpdateRestartAt -ceq '2027-03-01T12:07:00' -and $script:statusWrites -eq 1) 'waiting: status.json gets UpdatePending and UpdateRestartAt'
[void](Invoke-UpdateRestartCheck $T0.AddSeconds(10))
Check ($script:statusWrites -eq 1) 'unchanged: status.json not written again'
$script:idleSince = $null; $script:playerDetails['Steve'] = @{ Name = 'Steve' }
[void](Invoke-UpdateRestartCheck $T0.AddSeconds(20))
Check ($script:status.UpdatePending -ceq '1.26.70.3' -and $null -eq $script:status.UpdateRestartAt -and $script:statusWrites -eq 2) 'someone joined: still pending, no restart time'
$script:settings.AutoUpdateRestartEnabled = $false
[void](Invoke-UpdateRestartCheck $T0.AddSeconds(30))
Check ($null -eq $script:status.UpdatePending -and $null -eq $script:status.UpdateRestartAt) 'setting turned off: the fields are cleared'

Reset-Host
$script:updateCheckAt = $T0
[void](Invoke-UpdateRestartCheck $T0)
$o = New-CheckResult; $o.Time = $T0.AddSeconds(1).ToString('s'); $o.Available = $false; $o.Error = 'offline'
Write-CheckFile $o
$script:fakeCheck.HasExited = $true
[void](Invoke-UpdateRestartCheck $T0.AddMinutes(1))
Check ($script:updateCheckAt -eq $T0.AddMinutes(31)) 'failed check (offline): retried after 30 minutes'
Reset-Host
$script:updateCheckAt = $T0
[void](Invoke-UpdateRestartCheck $T0)
$o = New-CheckResult; $o.Time = $T0.AddMinutes(-30).ToString('s')
Write-CheckFile $o
$script:fakeCheck.HasExited = $true
[void](Invoke-UpdateRestartCheck $T0.AddMinutes(1))
Check ($null -eq $script:updateCheck -and $script:updateCheckAt -eq $T0.AddMinutes(31)) 'a check file older than the check (it wrote nothing): ignored, retried after 30 minutes'

# ================= Set-ServerReady with -IdleFrom =================
Reset-Host
$script:carryIdleSince = (Get-Date).AddMinutes(-40)
$carried = $script:carryIdleSince
Set-ServerReady
Check ($script:idleSince -eq $carried -and $null -eq $script:carryIdleSince -and $script:updateCheckAt -gt (Get-Date).AddMinutes(9)) 'ready after an idle restart: the idle time is carried over (once); first check in 10 minutes'
Check (@(Messages | Where-Object { $_ -like 'Restarted for an update; idle time counts from *' }).Count -eq 1) 'carried idle time logged'
Reset-Host
$before = Get-Date
Set-ServerReady
Check ($script:idleSince -ge $before) 'a normal start: idle time counts from ready'

# ================= wiring (static) =================
$hostText = [IO.File]::ReadAllText($hostPath, [Text.Encoding]::UTF8)
$autoAt = $hostText.IndexOf('$shutdown = Start-ServerShutdown $false $true' + "`r`n      }`r`n      if (-not `$shutdown) { `$shutdown = Invoke-UpdateRestartCheck (Get-Date) }")
Check ($autoAt -gt 0) 'loop: the idle-restart check runs right after the automatic shutdown check (that one wins on the same tick)'
$launchAt = $hostText.IndexOf('Test-UpdateRestartLaunch $shutdown $windowsStopping $readyBecame (Test-StopCommandPending)')
$backupAt = $hostText.IndexOf('$y = New-Backup')
$sleepAt = $hostText.IndexOf('[MinecraftServerPanel.PowerApi]::AllowSleep(); Write-Log')
$releaseAt = $hostText.IndexOf('try { $mutex.ReleaseMutex() } catch { }')
Check ($backupAt -gt 0 -and $launchAt -gt $backupAt -and $sleepAt -gt $launchAt -and $releaseAt -gt $sleepAt) 'finally: the hand-over comes after the backup, before sleep is allowed again and before the Host lock is released'
Check ($hostText.Contains('$summary.Automatic = [bool]$shutdown.Automatic -and -not $shutdown.UpdateRestart') -and $hostText.Contains('$summary.UpdateRestart = $true')) 'last-shutdown.json: UpdateRestart instead of Automatic'
$stopText = [IO.File]::ReadAllText((Join-Path $Live 'stop.ps1'), [Text.Encoding]::UTF8)
Check (-not $stopText.Contains("if (`$d.Status -eq 'stopping') { Write-CommandFile '__STOP__' }") -and $stopText.Contains("    Write-CommandFile '__STOP__'`r`n    Write-Host (Get-LocalizedText 'Sunucu zaten kapanıyor")) 'stop.ps1: a stop while backing up is written too (it keeps the server from restarting to update)'

Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
Write-Outcome

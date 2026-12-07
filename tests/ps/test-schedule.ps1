# Scheduled nightly stop (feature 2): settings parsing (common.ps1) and the host's decision with a fake clock (server-host.ps1
# scratch copy, functions only, stubbed process / status I/O). The host itself never runs; no time passes for real.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'schedule'
. $ortakYol
$e = $null; $t = $null
$hostPath = Join-Path $sahteYon 'server-host.ps1'
$ast = [Management.Automation.Language.Parser]::ParseFile($hostPath, [ref]$t, [ref]$e)
Kontrol (@($e).Count -eq 0) 'host copy parses'
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst] -and $s.Left.Extent.Text -notin '$created', '$mutex', '$ErrorActionPreference') { . ([scriptblock]::Create($s.Extent.Text)) }
}
Kontrol ($null -eq $script:scheduledStopAt -and $ScheduledStopGraceMinutes -eq 15) 'host state: no scheduled stop until the settings are applied; grace 15 minutes'

# ---- stubs ----
$script:raw = New-Object System.Collections.Generic.List[string]
$script:statusWrites = 0
function Send-ServerInputRaw([string]$command) { $script:raw.Add($command) }
function Write-Status($d) { $script:statusWrites++ }
function Stop-Internet { }
function Sync-InternetSetting { }
function Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
function Count-Message([string]$m) { @(Messages | Where-Object { $_ -ceq $m }).Count }
function Reset-Host([bool]$on, [string]$time = '23:00') {
  $script:writer = New-Object System.IO.StringWriter
  $script:raw.Clear(); $script:statusWrites = 0
  $script:settings = @{ AutoShutdownMinutes = 0; WelcomeEnabled = $true; WelcomeText = $DefaultWelcome; InternetEnabled = $false; PhoneAccess = $false; Language = 'tr'; ChangePowerPlan = $false; ScheduledStopEnabled = $on; ScheduledStopTime = $time }
  $script:status = [ordered]@{ Status = 'running'; Ready = 'x'; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 0; IdleSince = $null; ScheduledStop = $null; Internet = (New-InternetStatus) }
  $script:playerDetails = [ordered]@{}
  $script:idleSince = $null
  $script:scheduledStopAt = $null
  $script:listResult = $null
  $script:p = [pscustomobject]@{ HasExited = $false }
}
function D([string]$s) { [datetime]::ParseExact($s, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture) }

# ================= settings (common.ps1) =================
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
$a = Get-ManagementSettings
Kontrol ($a.ScheduledStopEnabled -eq $false -and $a.ScheduledStopTime -ceq '23:00') 'settings: off by default, default time 23:00'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"ScheduledStopEnabled":true,"ScheduledStopTime":"06:30"}')
$a = Get-ManagementSettings
Kontrol ($a.ScheduledStopEnabled -eq $true -and $a.ScheduledStopTime -ceq '06:30') 'settings: on, 06:30 read'
foreach ($bad in @('"24:00"', '"6:30"', '"23:60"', '"23:00 "', '"ab:cd"', '2300', 'null', '"23.00"')) {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"ScheduledStopEnabled":"true","ScheduledStopTime":' + $bad + '}')
  $a = Get-ManagementSettings
  Kontrol ($a.ScheduledStopEnabled -eq $false -and $a.ScheduledStopTime -ceq '23:00') ('settings: invalid time ' + $bad + ' and string "true" -> defaults')
}
Kontrol ((Test-ScheduledStopTime '00:00') -and (Test-ScheduledStopTime '23:59') -and (Test-ScheduledStopTime '09:05') -and -not (Test-ScheduledStopTime '') -and -not (Test-ScheduledStopTime '1:00') -and -not (Test-ScheduledStopTime '12:5')) 'Test-ScheduledStopTime: 00:00..23:59, two digits each'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= next occurrence and decision (pure, fake clock) =================
Kontrol ((Get-NextScheduledStop '23:00' (D '2026-12-07 22:00:00')) -eq (D '2026-12-07 23:00:00')) 'next: before the time -> today'
Kontrol ((Get-NextScheduledStop '23:00' (D '2026-12-07 23:00:00')) -eq (D '2026-12-08 23:00:00')) 'next: exactly at the time -> tomorrow (a server started at that moment is not stopped)'
Kontrol ((Get-NextScheduledStop '23:00' (D '2026-12-07 23:30:00')) -eq (D '2026-12-08 23:00:00')) 'next: started after the time -> the next day''s time'
Kontrol ((Get-NextScheduledStop '00:00' (D '2026-12-31 23:59:59')) -eq (D '2027-01-01 00:00:00') -and (Get-NextScheduledStop '06:30' (D '2026-12-31 10:00:00')) -eq (D '2027-01-01 06:30:00')) 'next: midnight and year end'
Kontrol ($null -eq (Get-NextScheduledStop '25:00' (D '2026-12-07 10:00:00')) -and $null -eq (Get-NextScheduledStop '' (D '2026-12-07 10:00:00'))) 'next: invalid time -> none'
$at = D '2026-12-07 23:00:00'
Kontrol ($null -eq (Test-ScheduledStopDue $null 'running' $at) -and $null -eq (Test-ScheduledStopDue $at 'running' (D '2026-12-07 22:59:59'))) 'due: off / not yet -> nothing'
Kontrol ((Test-ScheduledStopDue $at 'running' $at) -eq 'stop' -and (Test-ScheduledStopDue $at 'running' (D '2026-12-07 23:14:59')) -eq 'stop') 'due: running, at the time up to 15 minutes later -> stop'
Kontrol ((Test-ScheduledStopDue $at 'running' (D '2026-12-07 23:15:00')) -eq 'skip' -and (Test-ScheduledStopDue $at 'running' (D '2026-12-08 08:00:00')) -eq 'skip') 'due: missed by 15 minutes or more (e.g. asleep) -> skip, no surprise stop in the morning'
Kontrol ((Test-ScheduledStopDue $at 'starting' $at) -eq 'skip' -and (Test-ScheduledStopDue $at 'stopping' $at) -eq 'skip') 'due: server not running (still loading / stopping) -> skip'

# ================= host flow with a fake clock =================
# H1: on, started 22:00 -> stops at 23:00 with the normal graceful shutdown; not cancelled when players are online
Reset-Host $true
Update-ScheduledStop (D '2026-12-07 22:00:00')
Kontrol ((Update-AutoShutdownFields) -and $status.ScheduledStop -ceq '2026-12-07T23:00:00') 'H1 start 22:00: next scheduled stop today 23:00 written to status.json (ScheduledStop)'
Kontrol ($null -eq (Invoke-ScheduledStopCheck (D '2026-12-07 22:59:59')) -and $script:raw.Count -eq 0) 'H1 22:59:59: nothing happens'
$script:playerDetails['Ayşe'] = [ordered]@{ Name = 'Ayşe'; Xuid = '1'; Joined = 'x' }
$k = Invoke-ScheduledStopCheck (D '2026-12-07 23:00:02')
Kontrol ($k -and $k.Scheduled -and -not $k.Automatic -and $status.Status -eq 'stopping' -and $script:raw[0] -eq 'list') 'H1 23:00:02: graceful shutdown started (Scheduled, not Automatic), list sent'
Kontrol ((Count-Message 'Planlı kapanış saati (23:00); sunucu kapatılıyor.') -eq 1 -and (Count-Message 'Kapatma isteği alındı.') -eq 0) 'H1 log: scheduled stop line, no "shutdown requested"'
Kontrol ($script:scheduledStopAt -eq (D '2026-12-08 23:00:00') -and $status.ScheduledStop -ceq '2026-12-08T23:00:00') 'H1 the next scheduled stop moved to tomorrow 23:00'
$script:listResult = 1
Step-ServerShutdown $k
Kontrol ($k.Stage -eq 'countdown' -and $status.Status -eq 'stopping') 'H1 a player online: 30-second countdown (not cancelled like the idle shutdown)'
Step-ServerShutdown $k
Kontrol (@($script:raw | Where-Object { $_ -like 'tellraw @a*30*' }).Count -eq 1) 'H1 players get the in-game warning (30 seconds)'
$k.End = (Get-Date).AddSeconds(-1)
Step-ServerShutdown $k
Step-ServerShutdown $k; Step-ServerShutdown $k
Kontrol ($k.Stage -eq 'wait' -and $script:raw[$script:raw.Count - 1] -eq 'stop') 'H1 countdown ends -> stop sent (backup and power restore follow in the normal shutdown path)'
# H2: nobody online -> straight to stop, a player joining after the list answer does not cancel it
Reset-Host $true '06:30'
Update-ScheduledStop (D '2026-12-07 06:00:00')
$k = Invoke-ScheduledStopCheck (D '2026-12-07 06:30:00')
$script:listResult = 0
Step-ServerShutdown $k
$script:playerDetails['Can'] = [ordered]@{ Name = 'Can'; Xuid = '2'; Joined = 'x' }
Step-ServerShutdown $k; Step-ServerShutdown $k
Kontrol ($k.Stage -eq 'wait' -and $script:raw[$script:raw.Count - 1] -eq 'stop' -and (Count-Message 'Otomatik kapanış iptal edildi: oyuncu bağlandı.') -eq 0) 'H2 nobody online: no countdown; a late join does not cancel the scheduled stop'
# H3: started after the time -> nothing until the next day's time
Reset-Host $true
Update-ScheduledStop (D '2026-12-07 23:30:00')
Kontrol ($null -eq (Invoke-ScheduledStopCheck (D '2026-12-07 23:31:00')) -and $null -eq (Invoke-ScheduledStopCheck (D '2026-12-08 22:59:00')) -and $script:raw.Count -eq 0) 'H3 started 23:30: no stop that night nor the next day before 23:00'
Kontrol ((Invoke-ScheduledStopCheck (D '2026-12-08 23:00:00')).Scheduled) 'H3 stops at 23:00 the next day'
# H4: still loading at the time -> skipped, logged, next day
Reset-Host $true
Update-ScheduledStop (D '2026-12-07 22:59:00')
$status.Status = 'starting'
$script:statusWrites = 0
Kontrol ($null -eq (Invoke-ScheduledStopCheck (D '2026-12-07 23:00:00')) -and $script:raw.Count -eq 0 -and $script:scheduledStopAt -eq (D '2026-12-08 23:00:00') -and $script:statusWrites -eq 1) 'H4 still starting at 23:00: skipped (nothing sent), next stop tomorrow, status.json updated once'
$status.Status = 'running'
Kontrol ($null -eq (Invoke-ScheduledStopCheck (D '2026-12-07 23:01:00'))) 'H4 ready a minute later: not stopped that night'
Kontrol ((Count-Message 'Planlı kapanış saati (23:00) geçti ama sunucu o sırada hazır değildi ya da saat kaçırıldı; sonraki planlı kapanış: 2026-12-08 23:00.') -eq 1) 'H4 skip is logged with the next time'
# H5: missed while asleep (loop resumes 8 hours later) -> skipped
Reset-Host $true
Update-ScheduledStop (D '2026-12-07 22:00:00')
Kontrol ($null -eq (Invoke-ScheduledStopCheck (D '2026-12-08 07:00:00')) -and $script:raw.Count -eq 0 -and $script:scheduledStopAt -eq (D '2026-12-08 23:00:00')) 'H5 computer slept through 23:00, loop resumes at 07:00: no stop, next is 23:00 that day'
# H6: off -> never; status field stays empty
Reset-Host $false
Update-ScheduledStop (D '2026-12-07 22:00:00')
Kontrol ($null -eq $script:scheduledStopAt -and $null -eq (Invoke-ScheduledStopCheck (D '2026-12-07 23:00:00')) -and -not (Update-AutoShutdownFields) -and $null -eq $status.ScheduledStop) 'H6 off: no scheduled stop, status.json ScheduledStop stays null'
# H7: turned on / changed / off from the panel while the server runs (Update-ManagementSettings, real clock)
Reset-Host $false
Update-ScheduledStop (Get-Date)
[IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoShutdownMinutes":0,"ScheduledStopEnabled":true,"ScheduledStopTime":"23:00"}')
$script:statusWrites = 0
Update-ManagementSettings
$exp = Get-NextScheduledStop '23:00' (Get-Date)
Kontrol ($script:scheduledStopAt -and [math]::Abs(($script:scheduledStopAt - $exp).TotalMinutes) -lt 1 -and $status.ScheduledStop -ceq $script:scheduledStopAt.ToString('s') -and $script:statusWrites -eq 1) 'H7 turned on in the panel: next stop computed from now, one status.json write'
Kontrol ((Count-Message 'Planlı kapanış ayarı değişti. Planlı gece kapanışı açık: sunucu açıksa her gün saat 23:00 olunca kapatılır.') -eq 1) 'H7 change logged (Turkish)'
$script:statusWrites = 0
Update-ManagementSettings
Kontrol ($script:statusWrites -eq 0 -and (Count-Message 'Planlı kapanış ayarı değişti. Planlı gece kapanışı açık: sunucu açıksa her gün saat 23:00 olunca kapatılır.') -eq 1) 'H7 reload unchanged: no write, no log'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoShutdownMinutes":0,"ScheduledStopEnabled":true,"ScheduledStopTime":"05:15","Language":"en"}')
$script:LanguageCache = $null   # the language is cached for 1 s; the test changes it faster
Update-ManagementSettings
Kontrol ($script:scheduledStopAt.ToString('HH:mm') -eq '05:15' -and (Count-Message 'Scheduled stop setting changed. Scheduled nightly stop is on: if the server is running it is stopped every day at 05:15.') -eq 1) 'H7 time changed: recomputed; English log'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoShutdownMinutes":0,"ScheduledStopEnabled":false,"ScheduledStopTime":"05:15","Language":"en"}')
$script:LanguageCache = $null   # the language is cached for 1 s; the test changes it faster
Update-ManagementSettings
Kontrol ($null -eq $script:scheduledStopAt -and $null -eq $status.ScheduledStop -and (Count-Message 'Scheduled stop setting changed. Scheduled nightly stop is off.') -eq 1) 'H7 turned off: no scheduled stop, status field cleared'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= main loop wiring (static) =================
$hostText = [IO.File]::ReadAllText($hostPath, [Text.Encoding]::UTF8)
Kontrol ($hostText.Contains("      if (-not `$shutdown) { `$shutdown = Invoke-ScheduledStopCheck (Get-Date) }`r`n      if (`$shutdown) {`r`n        Step-ServerShutdown `$shutdown")) 'loop: the scheduled check runs only while no shutdown is in progress, before the shutdown step'
Kontrol ($hostText.Contains('$summary.Scheduled = [bool]$shutdown.Scheduled') -and $hostText.Contains('Update-ScheduledStop (Get-Date)')) 'last-shutdown.json records Scheduled; the first stop is computed at host start'
Kontrol (-not [regex]::IsMatch($hostText, '(?i)Register-ScheduledTask|schtasks|New-ScheduledTask')) 'no Windows scheduled task is used'

Sonuc-Yaz

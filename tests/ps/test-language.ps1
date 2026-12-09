# Language (Dil: tr / en) for every script (scratch copies): common.ps1 helpers (Gecerli-Dil cache, Dil-Metni,
# Yonetim-Ayari-Yaz, Yonetim-Ayarlari Dil / GucPlaniDegistir / welcome default), host log lines and in-game texts,
# internet.ps1 texts, restore.ps1 / update.ps1 results run as real children in English, stop.ps1 console text,
# and a static check that no Turkish literal in the scripts bypasses Dil-Metni. No network, no live files.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'language'
# unique mutex names and a closed-port update URL in this copy (update.ps1 runs as a child below)
$commonPath = Join-Path $fakeApp 'common.ps1'
$m = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$suffix = [Guid]::NewGuid().ToString('N').Substring(0, 10)
foreach ($name in 'MinecraftServerPanel.Host', 'MinecraftServerPanel.Update', 'MinecraftServerPanel.Restore', 'MinecraftServerPanel.Panel') {
  if (-not $m.Contains("'Local\" + $name + "'")) { throw ('mutex name not found: ' + $name) }
  $m = $m.Replace("'Local\" + $name + "'", "'Local\MSP-Test-" + $name + '-' + $suffix + "'")
}
[IO.File]::WriteAllText($commonPath, $m, (New-Object Text.UTF8Encoding($true)))
$gPath = Join-Path $fakeApp 'update.ps1'
$gm = [IO.File]::ReadAllText($gPath, [Text.Encoding]::UTF8)
$gAnchor = "`$VersionsUrl = 'https://net-secondary.web.minecraft-services.net/api/v1.0/download/links'"
if (-not $gm.Contains($gAnchor)) { throw 'update URL anchor not found' }
[IO.File]::WriteAllText($gPath, $gm.Replace($gAnchor, "`$VersionsUrl = 'http://127.0.0.1:$closedPort/yok'"), (New-Object Text.UTF8Encoding($true)))

. (Join-Path $fakeApp 'internet.ps1')
Check ($RootDir -eq $fakeRoot -and $HostMutexName -like 'Local\MSP-Test-*') 'scratch copy with test mutex names'
$utf8 = New-Object Text.UTF8Encoding($false)
function Set-SettingsJson([string]$json) { [IO.File]::WriteAllText($ManagementSettingsFile, $json, $utf8); $script:LanguageCache = $null }
function Remove-SettingsFile { Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue; $script:LanguageCache = $null }

# ---- Gecerli-Dil / Dil-Metni ----
Remove-SettingsFile
Check ((Get-CurrentLanguage) -ceq 'tr' -and (Get-LocalizedText 'a' 'b') -ceq 'a') 'no settings file -> tr'
foreach ($v in '{"Language":"EN"}', '{"Language":"fr"}', '{"Language":5}', '{"Language":null}', '{"Language":["en"]}', '[1,2]', 'bozuk {', '') {
  Set-SettingsJson $v
  Check ((Get-CurrentLanguage) -ceq 'tr') ('anything but "en" -> tr: ' + $v)
}
Set-SettingsJson '{"Language":"tr"}'
Check ((Get-CurrentLanguage) -ceq 'tr') '"tr" -> tr'
Set-SettingsJson '{"Language":"en","AutoShutdownMinutes":30}'
Check ((Get-CurrentLanguage) -ceq 'en' -and (Get-LocalizedText 'a' 'b') -ceq 'b') '"en" -> en'
# cache: a change is seen at most ~1 s later (the file is not re-read within a second)
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"tr","AutoShutdownMinutes":30,"x":1}', $utf8)
$force = Get-CurrentLanguage
Start-Sleep -Milliseconds 1100
$afterward = Get-CurrentLanguage
Check ($force -ceq 'en' -and $afterward -ceq 'tr') ('cache: old value within 1 s, new value after: ' + $force + ' -> ' + $afterward)
# unreadable file (locked while written) -> the last known language stays
Set-SettingsJson '{"Language":"en"}'
[void](Get-CurrentLanguage)
Start-Sleep -Milliseconds 1100
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"en","y":2}', $utf8)
$lockObj = New-Object IO.FileStream($ManagementSettingsFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
$k = Get-CurrentLanguage
$lockObj.Dispose()
Check ($k -ceq 'en') 'locked file -> last known language kept (no throw)'
$sw = [Diagnostics.Stopwatch]::StartNew()
for ($i = 0; $i -lt 2000; $i++) { [void](Get-LocalizedText 'a' 'b') }
$sw.Stop()
Check ($sw.ElapsedMilliseconds -lt 3000) ('cheap: 2000 calls in ' + $sw.ElapsedMilliseconds + ' ms')

# ---- Yonetim-Ayari-Yaz ----
Set-SettingsJson ('{"PinHash":"abc$1","WelcomeText":"Ho\u015f geldin {ad}","AutoShutdownMinutes":90,"Liste":[1,2]}')
$r = Write-ManagementSetting @{ Language = 'en'; ChangePowerPlan = $false }
$rawBytes = [IO.File]::ReadAllBytes($ManagementSettingsFile)
$j = [IO.File]::ReadAllText($ManagementSettingsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
Check ($r -eq $true -and $j.Language -ceq 'en' -and $j.ChangePowerPlan -eq $false -and $j.PinHash -ceq 'abc$1' -and $j.WelcomeText -ceq ('Ho' + [char]0x15F + ' geldin {ad}') -and $j.AutoShutdownMinutes -eq 90 -and @($j.Liste).Count -eq 2) 'Write-ManagementSetting: keys written, other keys (PinHash, welcome text, list) kept'
Check (@($rawBytes | Where-Object { $_ -gt 126 }).Count -eq 0 -and -not ($rawBytes[0] -eq 0xEF)) 'Yonetim-Ayari-Yaz: ASCII only (\u escapes), no BOM'
Check ((Get-CurrentLanguage) -ceq 'en') 'Yonetim-Ayari-Yaz: new language effective at once in this process'
$r = Write-ManagementSetting @{ Language = 'tr'; ChangePowerPlan = $true } -OnlyIfMissing
Check ($r -eq $false -and (Get-CurrentLanguage) -ceq 'en' -and ([IO.File]::ReadAllText($ManagementSettingsFile) | ConvertFrom-Json).ChangePowerPlan -eq $false) '-YalnizcaYoksa: existing keys untouched, nothing written'
Set-SettingsJson '{"Language":"en"}'
$r = Write-ManagementSetting @{ ChangePowerPlan = $true } -OnlyIfMissing
Check ($r -eq $true -and (Get-ManagementSettings).ChangePowerPlan -eq $true -and (Get-ManagementSettings).Language -ceq 'en') '-YalnizcaYoksa: missing GucPlaniDegistir added (update keeps old behaviour)'
Remove-SettingsFile
$r = Write-ManagementSetting @{ Language = 'tr'; ChangePowerPlan = $false }
$a = Get-ManagementSettings
Check ($r -and $a.Language -ceq 'tr' -and $a.ChangePowerPlan -eq $false -and $a.AutoShutdownMinutes -eq 60) 'Yonetim-Ayari-Yaz: new file (fresh install values)'
Set-SettingsJson '[1,2]'
$wasThrown = $false; try { [void](Write-ManagementSetting @{ Language = 'en' }) } catch { $wasThrown = $true }
Check ($wasThrown -and [IO.File]::ReadAllText($ManagementSettingsFile) -ceq '[1,2]' -and @(Get-ChildItem -LiteralPath $AppDir -Filter 'management-settings.json.*.tmp').Count -eq 0) 'Yonetim-Ayari-Yaz: not a JSON object -> throws, file unchanged, no temp file'

# ---- Yonetim-Ayarlari: Dil and the welcome default ----
Remove-SettingsFile
$a = Get-ManagementSettings
Check ($a.Language -ceq 'tr' -and $a.ChangePowerPlan -eq $false -and $a.WelcomeText -ceq $DefaultWelcome -and $a.ScheduledStopEnabled -eq $false -and $a.ScheduledStopTime -ceq '23:00' -and $a.SecondBackupFolder -ceq '' -and $a.UpdateCheckEnabled -eq $true -and $a.MinimapEnabled -eq $false -and $a.MinimapIntervalMinutes -eq 15 -and (Test-SettingKeys $a)) 'defaults: tr, power switch off, Turkish welcome default, scheduled stop off at 23:00, no second backup folder, update check on, map off (15 min), the expected keys'
Set-SettingsJson '{"Language":"en"}'
Check ((Get-ManagementSettings).WelcomeText -ceq $DefaultWelcomeEn) 'en + no welcome text -> English default'
Set-SettingsJson ('{"Language":"en","WelcomeText":' + (ConvertTo-Json $DefaultWelcome) + '}')
Check ((Get-ManagementSettings).WelcomeText -ceq $DefaultWelcomeEn) 'en + stored Turkish default -> English default'
Set-SettingsJson ('{"Language":"tr","WelcomeText":' + (ConvertTo-Json $DefaultWelcomeEn) + '}')
Check ((Get-ManagementSettings).WelcomeText -ceq $DefaultWelcome) 'tr + stored English default -> Turkish default'
Set-SettingsJson '{"Language":"en","WelcomeText":"Selam {ad}, {sayi} kisi"}'
Check ((Get-ManagementSettings).WelcomeText -ceq 'Selam {ad}, {sayi} kisi') 'own welcome text kept as written'
Check ((Get-ManagementSettings).Language -ceq 'en' -and (Get-ManagementSettings -Strict).Language -ceq 'en') 'Dil read (also -Kesin)'

# ---- names (contract G) ----
Check ($PlayitProgramName -ceq 'Minecraft Server Panel 3.0' -and $PlayitProgramName.Length -le 30 -and $PlayitProgramName -cmatch '^[ -~]+$') 'playit program name: ASCII, <= 30'
Set-SettingsJson '{"Language":"en"}'
Check ((Get-PowerPlanName '381b4222-f694-41f0-9685-ff5bb260df2e') -ceq 'Balanced' -and (Get-PowerPlanName '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') -ceq 'High performance' -and (Get-PowerPlanName 'x') -ceq 'x') 'Plan-Adi in English'
Remove-SettingsFile
Check ((Get-PowerPlanName '381b4222-f694-41f0-9685-ff5bb260df2e') -ceq 'Dengeli') 'Plan-Adi in Turkish'

# ---- internet.ps1 texts ----
Set-SettingsJson '{"Language":"en"}'
Check ((Get-InternetText 'network') -ceq 'Could not reach playit.gg; check your internet connection.' -and (Get-InternetText 'setup') -ceq 'The playit setup is not finished; finish it in the panel.') 'Internet-Metni in English'
$rm = Get-RejectionMessage 'AccountTunnelLimitReached'
Check ($rm.Message -like 'Your playit.gg account has reached its tunnel limit.*' -and -not $rm.WebsiteRequired) 'Red-Mesaji in English'
# English messages must name the buttons the English UI really shows (panel.js en: common.retry, internet.unlink, internet.link)
$pjs = [IO.File]::ReadAllText((Join-Path $Live 'panel\panel.js'))
$enPart = $pjs.Substring($pjs.IndexOf("en: {"))
Check ($enPart.Contains("'common.retry': 'Try again'") -and $enPart.Contains("'internet.unlink': 'Unlink'") -and $enPart.Contains("'internet.link': 'Link'")) 'panel.js English button labels: Try again / Unlink / Link'
$repeatRun = @('RequiresVerifiedAccount', 'AccountTunnelLimitReached', 'AgentVersionTooOld') | ForEach-Object { (Get-RejectionMessage $_).Message }
Check (@($repeatRun | Where-Object { $_.Contains("press 'Try again'") -and -not $_.Contains('Retry') }).Count -eq 3) ('Red-Mesaji en names the Try again button: ' + ($repeatRun -join ' / '))
Check ((Get-InternetText 'invalid').EndsWith("In the panel, press 'Unlink', then 'Link' to link it again.") -and -not (Get-InternetText 'invalid').Contains('Remove link')) ('gecersiz en names Unlink / Link: ' + (Get-InternetText 'invalid'))
$hostSource = [IO.File]::ReadAllText((Join-Path $fakeApp 'server-host.ps1'))
Check ($hostSource.Contains("Delete or fix that tunnel at playit.gg/account/tunnels, then press 'Try again'.") -and -not $hostSource.Contains("'Retry'")) 'sunucu-host panel-tunnel message names the Try again button'
Remove-SettingsFile
Check ((Get-InternetText 'network') -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin.") 'Internet-Metni in Turkish unchanged'

# ---- host functions (scratch host copy) ----
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$t, [ref]$e)
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
$script:internetLoaded = $true
$script:writer = New-Object System.IO.StringWriter
function Send-ServerInputRaw([string]$command) { $script:rawItems.Add($command) }
$script:rawItems = New-Object System.Collections.Generic.List[string]
Set-SettingsJson '{"Language":"en"}'
Write-Log 'x'
Check ($script:writer.ToString() -match '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] x\r?\n$') ('host log prefix in English: ' + $script:writer.ToString().Trim())
Remove-SettingsFile
$script:writer = New-Object System.IO.StringWriter
Write-Log 'x'
Check ($script:writer.ToString() -match '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] x\r?\n$') 'host log prefix in Turkish mode is also [Manager (decision 1)'
Set-SettingsJson '{"Language":"en"}'
Check ((Get-AutoShutdownDescription 0) -ceq 'Automatic shutdown when nobody is online is off.' -and (Get-AutoShutdownDescription 30) -ceq 'The server shuts down automatically after 30 minutes with nobody online.') 'Oto-Aciklama in English'
$ay = Get-ManagementSettings
$welcomeCmd = Get-WelcomeCommand 'Ali' 2 $ay
Check ($welcomeCmd -ceq ('tellraw "Ali" {"rawtext":[{"text":"' + (ConvertTo-JsonEscaped ([string][char]0xA7 + 'eWelcome, Ali! Players online: 2.')) + '"}]}')) ('welcome default in English: ' + $welcomeCmd)
$welcomeCmd = Get-WelcomeCommand 'Ali' 2 @{ WelcomeEnabled = $true; WelcomeText = $DefaultWelcome }
Check ($welcomeCmd -like '*Welcome, Ali! Players online: 2.*') 'stored Turkish default is sent in the current language (en)'
$welcomeCmd = Get-WelcomeCommand 'Ali' 2 @{ WelcomeEnabled = $true; WelcomeText = 'Selam {ad} ({sayi})' }
Check ($welcomeCmd -like '*Selam Ali (2)*') 'own welcome text sent as written'
Remove-SettingsFile
$welcomeCmd = Get-WelcomeCommand 'Ali' 2 (Get-ManagementSettings)
Check ($welcomeCmd -ceq ('tellraw "Ali" {"rawtext":[{"text":"' + (ConvertTo-JsonEscaped ([string][char]0xA7 + 'eHoş geldin Ali! Şu an sunucuda 2 kişi var.')) + '"}]}')) 'welcome default in Turkish unchanged'
Set-SettingsJson '{"Language":"en"}'
[IO.File]::WriteAllText($PropertiesFile, "allow-list=false`r`ntransport=nethernet`r`n", $utf8)
New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1)); New-Item -ItemType Directory -Path $InternetDataDir -Force | Out-Null; [IO.File]::WriteAllText($PlayitToml, 'secret_key = "00"')
Check ((Get-InternetBlocker) -ceq 'To use online play, first turn on the allowlist and add at least one player.') 'Internet-Engel in English'
# settings change lines (power switch change is logged, takes effect next start)
$script:writer = New-Object System.IO.StringWriter
$status = $null
$script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $true; WelcomeText = $DefaultWelcomeEn; InternetEnabled = $false; PhoneAccess = $false; Language = 'en'; ChangePowerPlan = $false }
Set-SettingsJson '{"Language":"en","ChangePowerPlan":true,"AutoShutdownMinutes":30,"WelcomeEnabled":false}'
Update-ManagementSettings
$lines = @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager [^\]]+\] ', '' })
Check ($lines -ccontains 'Power plan setting changed; it takes effect the next time the server starts.' -and $lines -ccontains 'Automatic shutdown setting changed. The server shuts down automatically after 30 minutes with nobody online.' -and $lines -ccontains 'Welcome message turned off.') ('Ayarlari-Yenile in English: ' + ($lines -join ' / '))
Check ($script:settings.ChangePowerPlan -eq $true) 'Ayarlari-Yenile keeps the new switch value'
# in-game countdown in English (Kapanis-Ilerlet 'gerisayim')
$script:rawItems.Clear()
$playerDetails = [ordered]@{}
$kk = @{ Stage = 'countdown'; Time = Get-Date; ForceCountdown = $true; Automatic = $false; ManualRequest = $false; Announced = New-Object 'System.Collections.Generic.HashSet[int]'; Forced = $false; End = (Get-Date).AddSeconds(30); StopTime = $null; InternetStopped = $false }
Step-ServerShutdown $kk
Check (@($script:rawItems | Where-Object { $_.Contains('Shutting down in 30 seconds. The world will be saved.') -and $_.Contains('[Server]') }).Count -eq 1) ('in-game countdown in English: ' + ($script:rawItems -join ' | '))
$kk.End = (Get-Date).AddSeconds(-1)
Step-ServerShutdown $kk
Check (@($script:rawItems | Where-Object { $_ -like '*Shutting down and saving the world. See you soon!*' }).Count -eq 1 -and $kk.Stage -eq 'stop') 'in-game final message in English'
Remove-SettingsFile
$script:rawItems.Clear()
$kk.Stage = 'countdown'; $kk.Announced.Clear(); $kk.End = (Get-Date).AddSeconds(30)
Step-ServerShutdown $kk
Check (@($script:rawItems | Where-Object { $_.Contains((ConvertTo-JsonEscaped '30 saniye sonra kapanacak. Dünya kaydedilecek.')) -and $_.Contains('[Sunucu]') }).Count -eq 1) 'in-game countdown in Turkish unchanged'

# ---- restore.ps1 run as a child in English ----
function Invoke-Restore([string[]]$argList) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $fakeApp 'restore.ps1') + '" ' + ($argList -join ' ') + ' -Panel'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $o = $p.StandardOutput.ReadToEndAsync(); $h = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(120000)) { $p.Kill(); throw 'geri-yukle timed out' }
  $lines = @($o.Result -split "`r?`n" | Where-Object { $_ })
  $j = $null; if ($lines.Count -gt 0) { try { $j = $lines[$lines.Count - 1] | ConvertFrom-Json } catch { } }
  $r = @{ Code = $p.ExitCode; Outcome = $j; ErrorText = $h.Result }
  $p.Dispose()
  return $r
}
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
[IO.File]::WriteAllText($PropertiesFile, "level-name=Test`r`nallow-list=true`r`n", $utf8)
$dd = Join-Path $WorldsDir 'Test'; [void][IO.Directory]::CreateDirectory($dd); [IO.File]::WriteAllText((Join-Path $dd 'level.dat'), 'eski')
[void][IO.Directory]::CreateDirectory($BackupsDir)
$zipPath = Join-Path $BackupsDir 'backup_2026-12-06_01-23-45.zip'
$z = [IO.Compression.ZipFile]::Open($zipPath, [IO.Compression.ZipArchiveMode]::Create)
try { $g = $z.CreateEntry('worlds/Test/level.dat'); $w = New-Object IO.StreamWriter($g.Open()); $w.Write('yeni'); $w.Dispose() } finally { $z.Dispose() }
Set-SettingsJson '{"Language":"en"}'
$r = Invoke-Restore @('-Backup', ('"' + $zipPath + '"'), '-World', 'Test', '-GameMode', 'god')
Check ($r.Code -eq 1 -and $r.Outcome.Message -ceq 'Invalid game mode or difficulty.') ('geri-yukle en: invalid mode message: ' + $r.Outcome.Message)
$r = Invoke-Restore @('-Backup', ('"' + $zipPath + '"'), '-World', 'Test')
Check ($r.Code -eq 0 -and $r.Outcome.Ok -and $r.Outcome.Message -clike 'The world "Test" was restored from the backup of 2026-12-06 01:23; it opens when the server starts. The previous state of the world is in the safety backup: backup_*.zip.') ('geri-yukle en: result message: ' + $r.Outcome.Message)
$gl = Get-ChildItem -LiteralPath $LogsDir -Filter 'restore_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
$glm = [IO.File]::ReadAllText($gl.FullName, [Text.Encoding]::UTF8)
Check ($glm -match '(?m)^\[Restore \d{4}-' -and $glm -notmatch 'Geri yükleme' -and $glm.Contains('Files extracted from the backup: 1.')) 'geri-yukle en: log in English'
Remove-SettingsFile
$r = Invoke-Restore @('-Backup', ('"' + $zipPath + '"'), '-World', 'Test', '-GameMode', 'god')
Check ($r.Code -eq 1 -and $r.Outcome.Message -ceq 'Geçersiz oyun modu ya da zorluk.') 'geri-yukle tr: unchanged'
$e2 = $null; $t2 = $null
$gast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'restore.ps1'), [ref]$t2, [ref]$e2)
. ([scriptblock]::Create(($gast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Format-BackupDate' }, $false) | Select-Object -First 1).Extent.Text))
Check ((Format-BackupDate 'backup_2026-12-06_01-23-45.zip') -ceq '06.12.2026 01:23') 'Yedek-Tarihi tr unchanged'
Set-SettingsJson '{"Language":"en"}'
Check ((Format-BackupDate 'backup_2026-12-06_01-23-45.zip') -ceq '2026-12-06 01:23') 'Yedek-Tarihi en'

# ---- update.ps1 as a child in English (stops before any network step: no bedrock_server.exe here) ----
Remove-Item -LiteralPath $ServerExe -Force -ErrorAction SilentlyContinue
function Invoke-UpdateScript {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $gPath + '" -Panel'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $o = $p.StandardOutput.ReadToEndAsync(); $h = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'guncelle timed out' }
  $code = $p.ExitCode; $p.Dispose()
  return @{ Code = $code; Bilgi = ([IO.File]::ReadAllText((Join-Path $AppDir 'update.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json) }
}
$r = Invoke-UpdateScript
Check ($r.Code -eq 1 -and $r.Bilgi.Status -ceq 'error' -and $r.Bilgi.Message -ceq ('Server program not found: ' + $ServerExe + '. The server is not installed; install it with Setup.cmd.') -and $r.Bilgi.Stage -ceq 'Preparing') ('guncelle en: ' + $r.Bilgi.Stage + ' / ' + $r.Bilgi.Message)
$gl = Get-ChildItem -LiteralPath $LogsDir -Filter 'update_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
Check (([IO.File]::ReadAllText($gl.FullName, [Text.Encoding]::UTF8)) -match '(?m)^\[Update \d{4}-.*\] ERROR: Server program not found') 'guncelle en: log line in English'
Remove-SettingsFile
Start-Sleep -Milliseconds 1100   # new log file name (seconds in the name)
$r = Invoke-UpdateScript
Check ($r.Code -eq 1 -and $r.Bilgi.Message -ceq ('Sunucu programı bulunamadı: ' + $ServerExe + '. Sunucu kurulu değil; Setup.cmd ile kurun.') -and $r.Bilgi.Stage -ceq 'Hazırlanıyor') 'guncelle tr: unchanged'

# ---- stop.ps1 console texts in English ('N' answer path, stubs as in test-bakim) ----
$kText = [IO.File]::ReadAllText((Join-Path $fakeApp 'stop.ps1'), [Text.Encoding]::UTF8).Replace("`r`n", "`n")
$kText = $kText.Replace('$PSScriptRoot', "'" + $fakeApp + "'").Replace("      Wait-WindowClose 30`n      exit 0", "      Wait-WindowClose 30`n      return")
$kText = $kText.Replace('try { $Host.UI.RawUI.WindowTitle', @'
function Test-HostRunning { $false }
function Get-ServerProcesses { , @([pscustomobject]@{ Id = 999999 }) }
function Read-Status { $null }
function Read-Host { param($p) $script:question = $p; 'N' }
function Wait-WindowClose { }
function Stop-Process { throw 'must not stop' }
function Stop-PlayitLeftovers([int]$waitMs) { 1 }
try { $Host.UI.RawUI.WindowTitle
'@)
Set-SettingsJson '{"Language":"en"}'
$outputText = @(& ([scriptblock]::Create($kText)) 6>&1 | ForEach-Object { [string]$_ })
Check ($outputText -ccontains '=== Minecraft Bedrock Server: Stop ===' -and $outputText -ccontains 'The server was not stopped; it keeps running.' -and $outputText -ccontains 'The playit agent (online play) left running in the background was stopped.' -and $script:question -ceq 'Force it to close? (Y/N)') ('stop.ps1 en: ' + ($outputText -join ' / '))
Remove-SettingsFile

# ---- static check: every Turkish literal in the scripts goes through Dil-Metni ----
$allowedOne = @(
  "'Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.'",  # $DefaultWelcome (constant; chosen by language)
  "'``[Yönetim*'"                                          # Write-ColoredLine: colours the old Turkish host-log prefix (pattern, not text)
)
foreach ($f in 'common.ps1', 'internet.ps1', 'server-host.ps1', 'stop.ps1', 'start.ps1', 'update.ps1', 'restore.ps1') {
  $e = $null; $t = $null
  $a = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp $f), [ref]$t, [ref]$e)
  $leaked = @($a.FindAll({ param($n)
        ($n -is [Management.Automation.Language.StringConstantExpressionAst] -or $n -is [Management.Automation.Language.ExpandableStringExpressionAst]) -and
        $n.Extent.Text -cmatch '[çğıöşüÇĞİÖŞÜ]' -and $n.Extent.Text -notlike '@*'   # here-strings: C# source
      }, $true) | Where-Object {
        $upper = $_.Parent
        -not ($upper -is [Management.Automation.Language.CommandAst] -and $upper.GetCommandName() -ceq 'Get-LocalizedText') -and $allowedOne -notcontains $_.Extent.Text
      } | ForEach-Object { [string]$_.Extent.StartLineNumber + ': ' + $_.Extent.Text })
  Check ($leaked.Count -eq 0) ($f + ': no Turkish literal outside Dil-Metni ' + ($leaked -join ' | '))
}
Write-Outcome

# Language (Dil: tr / en) for every script (scratch copies): common.ps1 helpers (Gecerli-Dil cache, Dil-Metni,
# Yonetim-Ayari-Yaz, Yonetim-Ayarlari Dil / GucPlaniDegistir / welcome default), host log lines and in-game texts,
# internet.ps1 texts, restore.ps1 / update.ps1 results run as real children in English, stop.ps1 console text,
# and a static check that no Turkish literal in the scripts bypasses Dil-Metni. No network, no live files.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'language'
# unique mutex names and a closed-port update URL in this copy (update.ps1 runs as a child below)
$ortakYol = Join-Path $sahteYon 'common.ps1'
$m = [IO.File]::ReadAllText($ortakYol, [Text.Encoding]::UTF8)
$suffix = [Guid]::NewGuid().ToString('N').Substring(0, 10)
foreach ($name in 'MinecraftServerPanel.Host', 'MinecraftServerPanel.Update', 'MinecraftServerPanel.Restore', 'MinecraftServerPanel.Panel') {
  if (-not $m.Contains("'Local\" + $name + "'")) { throw ('mutex name not found: ' + $name) }
  $m = $m.Replace("'Local\" + $name + "'", "'Local\MSP-Test-" + $name + '-' + $suffix + "'")
}
[IO.File]::WriteAllText($ortakYol, $m, (New-Object Text.UTF8Encoding($true)))
$gYol = Join-Path $sahteYon 'update.ps1'
$gm = [IO.File]::ReadAllText($gYol, [Text.Encoding]::UTF8)
$gAnkor = "`$VersionsUrl = 'https://net-secondary.web.minecraft-services.net/api/v1.0/download/links'"
if (-not $gm.Contains($gAnkor)) { throw 'update URL anchor not found' }
[IO.File]::WriteAllText($gYol, $gm.Replace($gAnkor, "`$VersionsUrl = 'http://127.0.0.1:$kapaliPort/yok'"), (New-Object Text.UTF8Encoding($true)))

. (Join-Path $sahteYon 'internet.ps1')
Kontrol ($RootDir -eq $sahteKok -and $HostMutexName -like 'Local\MSP-Test-*') 'scratch copy with test mutex names'
$utf8 = New-Object Text.UTF8Encoding($false)
function Ayar-Dosyasi([string]$json) { [IO.File]::WriteAllText($ManagementSettingsFile, $json, $utf8); $script:LanguageCache = $null }
function Ayar-Sil { Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue; $script:LanguageCache = $null }

# ---- Gecerli-Dil / Dil-Metni ----
Ayar-Sil
Kontrol ((Get-CurrentLanguage) -ceq 'tr' -and (Get-LocalizedText 'a' 'b') -ceq 'a') 'no settings file -> tr'
foreach ($v in '{"Language":"EN"}', '{"Language":"fr"}', '{"Language":5}', '{"Language":null}', '{"Language":["en"]}', '[1,2]', 'bozuk {', '') {
  Ayar-Dosyasi $v
  Kontrol ((Get-CurrentLanguage) -ceq 'tr') ('anything but "en" -> tr: ' + $v)
}
Ayar-Dosyasi '{"Language":"tr"}'
Kontrol ((Get-CurrentLanguage) -ceq 'tr') '"tr" -> tr'
Ayar-Dosyasi '{"Language":"en","AutoShutdownMinutes":30}'
Kontrol ((Get-CurrentLanguage) -ceq 'en' -and (Get-LocalizedText 'a' 'b') -ceq 'b') '"en" -> en'
# cache: a change is seen at most ~1 s later (the file is not re-read within a second)
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"tr","AutoShutdownMinutes":30,"x":1}', $utf8)
$force = Get-CurrentLanguage
Start-Sleep -Milliseconds 1100
$sonra = Get-CurrentLanguage
Kontrol ($force -ceq 'en' -and $sonra -ceq 'tr') ('cache: old value within 1 s, new value after: ' + $force + ' -> ' + $sonra)
# unreadable file (locked while written) -> the last known language stays
Ayar-Dosyasi '{"Language":"en"}'
[void](Get-CurrentLanguage)
Start-Sleep -Milliseconds 1100
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"en","y":2}', $utf8)
$kilit = New-Object IO.FileStream($ManagementSettingsFile, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
$k = Get-CurrentLanguage
$kilit.Dispose()
Kontrol ($k -ceq 'en') 'locked file -> last known language kept (no throw)'
$sw = [Diagnostics.Stopwatch]::StartNew()
for ($i = 0; $i -lt 2000; $i++) { [void](Get-LocalizedText 'a' 'b') }
$sw.Stop()
Kontrol ($sw.ElapsedMilliseconds -lt 3000) ('cheap: 2000 calls in ' + $sw.ElapsedMilliseconds + ' ms')

# ---- Yonetim-Ayari-Yaz ----
Ayar-Dosyasi ('{"PinHash":"abc$1","WelcomeText":"Ho\u015f geldin {ad}","AutoShutdownMinutes":90,"Liste":[1,2]}')
$r = Write-ManagementSetting @{ Language = 'en'; ChangePowerPlan = $false }
$ham = [IO.File]::ReadAllBytes($ManagementSettingsFile)
$j = [IO.File]::ReadAllText($ManagementSettingsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
Kontrol ($r -eq $true -and $j.Language -ceq 'en' -and $j.ChangePowerPlan -eq $false -and $j.PinHash -ceq 'abc$1' -and $j.WelcomeText -ceq ('Ho' + [char]0x15F + ' geldin {ad}') -and $j.AutoShutdownMinutes -eq 90 -and @($j.Liste).Count -eq 2) 'Write-ManagementSetting: keys written, other keys (PinHash, welcome text, list) kept'
Kontrol (@($ham | Where-Object { $_ -gt 126 }).Count -eq 0 -and -not ($ham[0] -eq 0xEF)) 'Yonetim-Ayari-Yaz: ASCII only (\u escapes), no BOM'
Kontrol ((Get-CurrentLanguage) -ceq 'en') 'Yonetim-Ayari-Yaz: new language effective at once in this process'
$r = Write-ManagementSetting @{ Language = 'tr'; ChangePowerPlan = $true } -OnlyIfMissing
Kontrol ($r -eq $false -and (Get-CurrentLanguage) -ceq 'en' -and ([IO.File]::ReadAllText($ManagementSettingsFile) | ConvertFrom-Json).ChangePowerPlan -eq $false) '-YalnizcaYoksa: existing keys untouched, nothing written'
Ayar-Dosyasi '{"Language":"en"}'
$r = Write-ManagementSetting @{ ChangePowerPlan = $true } -OnlyIfMissing
Kontrol ($r -eq $true -and (Get-ManagementSettings).ChangePowerPlan -eq $true -and (Get-ManagementSettings).Language -ceq 'en') '-YalnizcaYoksa: missing GucPlaniDegistir added (update keeps old behaviour)'
Ayar-Sil
$r = Write-ManagementSetting @{ Language = 'tr'; ChangePowerPlan = $false }
$a = Get-ManagementSettings
Kontrol ($r -and $a.Language -ceq 'tr' -and $a.ChangePowerPlan -eq $false -and $a.AutoShutdownMinutes -eq 60) 'Yonetim-Ayari-Yaz: new file (fresh install values)'
Ayar-Dosyasi '[1,2]'
$atti = $false; try { [void](Write-ManagementSetting @{ Language = 'en' }) } catch { $atti = $true }
Kontrol ($atti -and [IO.File]::ReadAllText($ManagementSettingsFile) -ceq '[1,2]' -and @(Get-ChildItem -LiteralPath $AppDir -Filter 'management-settings.json.*.tmp').Count -eq 0) 'Yonetim-Ayari-Yaz: not a JSON object -> throws, file unchanged, no temp file'

# ---- Yonetim-Ayarlari: Dil and the welcome default ----
Ayar-Sil
$a = Get-ManagementSettings
Kontrol ($a.Language -ceq 'tr' -and $a.ChangePowerPlan -eq $false -and $a.WelcomeText -ceq $DefaultWelcome -and $a.ScheduledStopEnabled -eq $false -and $a.ScheduledStopTime -ceq '23:00' -and $a.SecondBackupFolder -ceq '' -and $a.UpdateCheckEnabled -eq $true -and $a.Keys.Count -eq 11) 'defaults: tr, power switch off, Turkish welcome default, scheduled stop off at 23:00, no second backup folder, update check on, 11 keys'
Ayar-Dosyasi '{"Language":"en"}'
Kontrol ((Get-ManagementSettings).WelcomeText -ceq $DefaultWelcomeEn) 'en + no welcome text -> English default'
Ayar-Dosyasi ('{"Language":"en","WelcomeText":' + (ConvertTo-Json $DefaultWelcome) + '}')
Kontrol ((Get-ManagementSettings).WelcomeText -ceq $DefaultWelcomeEn) 'en + stored Turkish default -> English default'
Ayar-Dosyasi ('{"Language":"tr","WelcomeText":' + (ConvertTo-Json $DefaultWelcomeEn) + '}')
Kontrol ((Get-ManagementSettings).WelcomeText -ceq $DefaultWelcome) 'tr + stored English default -> Turkish default'
Ayar-Dosyasi '{"Language":"en","WelcomeText":"Selam {ad}, {sayi} kisi"}'
Kontrol ((Get-ManagementSettings).WelcomeText -ceq 'Selam {ad}, {sayi} kisi') 'own welcome text kept as written'
Kontrol ((Get-ManagementSettings).Language -ceq 'en' -and (Get-ManagementSettings -Strict).Language -ceq 'en') 'Dil read (also -Kesin)'

# ---- names (contract G) ----
Kontrol ($PlayitProgramName -ceq 'Minecraft Server Panel 3.0' -and $PlayitProgramName.Length -le 30 -and $PlayitProgramName -cmatch '^[ -~]+$') 'playit program name: ASCII, <= 30'
Ayar-Dosyasi '{"Language":"en"}'
Kontrol ((Get-PowerPlanName '381b4222-f694-41f0-9685-ff5bb260df2e') -ceq 'Balanced' -and (Get-PowerPlanName '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') -ceq 'High performance' -and (Get-PowerPlanName 'x') -ceq 'x') 'Plan-Adi in English'
Ayar-Sil
Kontrol ((Get-PowerPlanName '381b4222-f694-41f0-9685-ff5bb260df2e') -ceq 'Dengeli') 'Plan-Adi in Turkish'

# ---- internet.ps1 texts ----
Ayar-Dosyasi '{"Language":"en"}'
Kontrol ((Get-InternetText 'network') -ceq 'Could not reach playit.gg; check your internet connection.' -and (Get-InternetText 'setup') -ceq 'The playit setup is not finished; finish it in the panel.') 'Internet-Metni in English'
$rm = Get-RejectionMessage 'AccountTunnelLimitReached'
Kontrol ($rm.Message -like 'Your playit.gg account has reached its tunnel limit.*' -and -not $rm.WebsiteRequired) 'Red-Mesaji in English'
# English messages must name the buttons the English UI really shows (panel.js en: common.retry, internet.unlink, internet.link)
$pjs = [IO.File]::ReadAllText((Join-Path $Canli 'panel\panel.js'))
$enKisim = $pjs.Substring($pjs.IndexOf("en: {"))
Kontrol ($enKisim.Contains("'common.retry': 'Try again'") -and $enKisim.Contains("'internet.unlink': 'Unlink'") -and $enKisim.Contains("'internet.link': 'Link'")) 'panel.js English button labels: Try again / Unlink / Link'
$tekrar = @('RequiresVerifiedAccount', 'AccountTunnelLimitReached', 'AgentVersionTooOld') | ForEach-Object { (Get-RejectionMessage $_).Message }
Kontrol (@($tekrar | Where-Object { $_.Contains("press 'Try again'") -and -not $_.Contains('Retry') }).Count -eq 3) ('Red-Mesaji en names the Try again button: ' + ($tekrar -join ' / '))
Kontrol ((Get-InternetText 'invalid').EndsWith("In the panel, press 'Unlink', then 'Link' to link it again.") -and -not (Get-InternetText 'invalid').Contains('Remove link')) ('gecersiz en names Unlink / Link: ' + (Get-InternetText 'invalid'))
$hostKaynak = [IO.File]::ReadAllText((Join-Path $sahteYon 'server-host.ps1'))
Kontrol ($hostKaynak.Contains("Delete or fix that tunnel at playit.gg/account/tunnels, then press 'Try again'.") -and -not $hostKaynak.Contains("'Retry'")) 'sunucu-host panel-tunnel message names the Try again button'
Ayar-Sil
Kontrol ((Get-InternetText 'network') -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin.") 'Internet-Metni in Turkish unchanged'

# ---- host functions (scratch host copy) ----
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $sahteYon 'server-host.ps1'), [ref]$t, [ref]$e)
foreach ($f in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) { . ([scriptblock]::Create($f.Extent.Text)) }
$script:internetLoaded = $true
$script:writer = New-Object System.IO.StringWriter
function Send-ServerInputRaw([string]$command) { $script:hamlar.Add($command) }
$script:hamlar = New-Object System.Collections.Generic.List[string]
Ayar-Dosyasi '{"Language":"en"}'
Write-Log 'x'
Kontrol ($script:writer.ToString() -match '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] x\r?\n$') ('host log prefix in English: ' + $script:writer.ToString().Trim())
Ayar-Sil
$script:writer = New-Object System.IO.StringWriter
Write-Log 'x'
Kontrol ($script:writer.ToString() -match '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] x\r?\n$') 'host log prefix in Turkish mode is also [Manager (decision 1)'
Ayar-Dosyasi '{"Language":"en"}'
Kontrol ((Get-AutoShutdownDescription 0) -ceq 'Automatic shutdown when nobody is online is off.' -and (Get-AutoShutdownDescription 30) -ceq 'The server shuts down automatically after 30 minutes with nobody online.') 'Oto-Aciklama in English'
$ay = Get-ManagementSettings
$kmt = Get-WelcomeCommand 'Ali' 2 $ay
Kontrol ($kmt -ceq ('tellraw "Ali" {"rawtext":[{"text":"' + (ConvertTo-JsonEscaped ([string][char]0xA7 + 'eWelcome, Ali! Players online: 2.')) + '"}]}')) ('welcome default in English: ' + $kmt)
$kmt = Get-WelcomeCommand 'Ali' 2 @{ WelcomeEnabled = $true; WelcomeText = $DefaultWelcome }
Kontrol ($kmt -like '*Welcome, Ali! Players online: 2.*') 'stored Turkish default is sent in the current language (en)'
$kmt = Get-WelcomeCommand 'Ali' 2 @{ WelcomeEnabled = $true; WelcomeText = 'Selam {ad} ({sayi})' }
Kontrol ($kmt -like '*Selam Ali (2)*') 'own welcome text sent as written'
Ayar-Sil
$kmt = Get-WelcomeCommand 'Ali' 2 (Get-ManagementSettings)
Kontrol ($kmt -ceq ('tellraw "Ali" {"rawtext":[{"text":"' + (ConvertTo-JsonEscaped ([string][char]0xA7 + 'eHoş geldin Ali! Şu an sunucuda 2 kişi var.')) + '"}]}')) 'welcome default in Turkish unchanged'
Ayar-Dosyasi '{"Language":"en"}'
[IO.File]::WriteAllText($PropertiesFile, "allow-list=false`r`ntransport=nethernet`r`n", $utf8)
New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1)); New-Item -ItemType Directory -Path $InternetDataDir -Force | Out-Null; [IO.File]::WriteAllText($PlayitToml, 'secret_key = "00"')
Kontrol ((Get-InternetBlocker) -ceq 'To use online play, first turn on the allowlist and add at least one player.') 'Internet-Engel in English'
# settings change lines (power switch change is logged, takes effect next start)
$script:writer = New-Object System.IO.StringWriter
$status = $null
$script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $true; WelcomeText = $DefaultWelcomeEn; InternetEnabled = $false; PhoneAccess = $false; Language = 'en'; ChangePowerPlan = $false }
Ayar-Dosyasi '{"Language":"en","ChangePowerPlan":true,"AutoShutdownMinutes":30,"WelcomeEnabled":false}'
Update-ManagementSettings
$lines = @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager [^\]]+\] ', '' })
Kontrol ($lines -ccontains 'Power plan setting changed; it takes effect the next time the server starts.' -and $lines -ccontains 'Automatic shutdown setting changed. The server shuts down automatically after 30 minutes with nobody online.' -and $lines -ccontains 'Welcome message turned off.') ('Ayarlari-Yenile in English: ' + ($lines -join ' / '))
Kontrol ($script:settings.ChangePowerPlan -eq $true) 'Ayarlari-Yenile keeps the new switch value'
# in-game countdown in English (Kapanis-Ilerlet 'gerisayim')
$script:hamlar.Clear()
$playerDetails = [ordered]@{}
$kk = @{ Stage = 'countdown'; Time = Get-Date; ForceCountdown = $true; Automatic = $false; ManualRequest = $false; Announced = New-Object 'System.Collections.Generic.HashSet[int]'; Forced = $false; End = (Get-Date).AddSeconds(30); StopTime = $null; InternetStopped = $false }
Step-ServerShutdown $kk
Kontrol (@($script:hamlar | Where-Object { $_.Contains('Shutting down in 30 seconds. The world will be saved.') -and $_.Contains('[Server]') }).Count -eq 1) ('in-game countdown in English: ' + ($script:hamlar -join ' | '))
$kk.End = (Get-Date).AddSeconds(-1)
Step-ServerShutdown $kk
Kontrol (@($script:hamlar | Where-Object { $_ -like '*Shutting down and saving the world. See you soon!*' }).Count -eq 1 -and $kk.Stage -eq 'stop') 'in-game final message in English'
Ayar-Sil
$script:hamlar.Clear()
$kk.Stage = 'countdown'; $kk.Announced.Clear(); $kk.End = (Get-Date).AddSeconds(30)
Step-ServerShutdown $kk
Kontrol (@($script:hamlar | Where-Object { $_.Contains((ConvertTo-JsonEscaped '30 saniye sonra kapanacak. Dünya kaydedilecek.')) -and $_.Contains('[Sunucu]') }).Count -eq 1) 'in-game countdown in Turkish unchanged'

# ---- restore.ps1 run as a child in English ----
function Geri-Yukle([string[]]$argumanlar) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $sahteYon 'restore.ps1') + '" ' + ($argumanlar -join ' ') + ' -Panel'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $o = $p.StandardOutput.ReadToEndAsync(); $h = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(120000)) { $p.Kill(); throw 'geri-yukle timed out' }
  $lines = @($o.Result -split "`r?`n" | Where-Object { $_ })
  $j = $null; if ($lines.Count -gt 0) { try { $j = $lines[$lines.Count - 1] | ConvertFrom-Json } catch { } }
  $r = @{ Code = $p.ExitCode; Sonuc = $j; Hata = $h.Result }
  $p.Dispose()
  return $r
}
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
[IO.File]::WriteAllText($PropertiesFile, "level-name=Test`r`nallow-list=true`r`n", $utf8)
$dd = Join-Path $WorldsDir 'Test'; [void][IO.Directory]::CreateDirectory($dd); [IO.File]::WriteAllText((Join-Path $dd 'level.dat'), 'eski')
[void][IO.Directory]::CreateDirectory($BackupsDir)
$zipYol = Join-Path $BackupsDir 'backup_2026-12-06_01-23-45.zip'
$z = [IO.Compression.ZipFile]::Open($zipYol, [IO.Compression.ZipArchiveMode]::Create)
try { $g = $z.CreateEntry('worlds/Test/level.dat'); $w = New-Object IO.StreamWriter($g.Open()); $w.Write('yeni'); $w.Dispose() } finally { $z.Dispose() }
Ayar-Dosyasi '{"Language":"en"}'
$r = Geri-Yukle @('-Backup', ('"' + $zipYol + '"'), '-World', 'Test', '-GameMode', 'god')
Kontrol ($r.Code -eq 1 -and $r.Sonuc.Message -ceq 'Invalid game mode or difficulty.') ('geri-yukle en: invalid mode message: ' + $r.Sonuc.Message)
$r = Geri-Yukle @('-Backup', ('"' + $zipYol + '"'), '-World', 'Test')
Kontrol ($r.Code -eq 0 -and $r.Sonuc.Ok -and $r.Sonuc.Message -clike 'The world "Test" was restored from the backup of 2026-12-06 01:23; it opens when the server starts. The previous state of the world is in the safety backup: backup_*.zip.') ('geri-yukle en: result message: ' + $r.Sonuc.Message)
$gl = Get-ChildItem -LiteralPath $LogsDir -Filter 'restore_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
$glm = [IO.File]::ReadAllText($gl.FullName, [Text.Encoding]::UTF8)
Kontrol ($glm -match '(?m)^\[Restore \d{4}-' -and $glm -notmatch 'Geri yükleme' -and $glm.Contains('Files extracted from the backup: 1.')) 'geri-yukle en: log in English'
Ayar-Sil
$r = Geri-Yukle @('-Backup', ('"' + $zipYol + '"'), '-World', 'Test', '-GameMode', 'god')
Kontrol ($r.Code -eq 1 -and $r.Sonuc.Message -ceq 'Geçersiz oyun modu ya da zorluk.') 'geri-yukle tr: unchanged'
$e2 = $null; $t2 = $null
$gast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $sahteYon 'restore.ps1'), [ref]$t2, [ref]$e2)
. ([scriptblock]::Create(($gast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Format-BackupDate' }, $false) | Select-Object -First 1).Extent.Text))
Kontrol ((Format-BackupDate 'backup_2026-12-06_01-23-45.zip') -ceq '06.12.2026 01:23') 'Yedek-Tarihi tr unchanged'
Ayar-Dosyasi '{"Language":"en"}'
Kontrol ((Format-BackupDate 'backup_2026-12-06_01-23-45.zip') -ceq '2026-12-06 01:23') 'Yedek-Tarihi en'

# ---- update.ps1 as a child in English (stops before any network step: no bedrock_server.exe here) ----
Remove-Item -LiteralPath $ServerExe -Force -ErrorAction SilentlyContinue
function Guncelle-Calistir {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $gYol + '" -Panel'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $o = $p.StandardOutput.ReadToEndAsync(); $h = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(60000)) { $p.Kill(); throw 'guncelle timed out' }
  $code = $p.ExitCode; $p.Dispose()
  return @{ Code = $code; Bilgi = ([IO.File]::ReadAllText((Join-Path $AppDir 'update.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json) }
}
$r = Guncelle-Calistir
Kontrol ($r.Code -eq 1 -and $r.Bilgi.Status -ceq 'error' -and $r.Bilgi.Message -ceq ('Server program not found: ' + $ServerExe + '. The server is not installed; install it with Setup.cmd.') -and $r.Bilgi.Stage -ceq 'Preparing') ('guncelle en: ' + $r.Bilgi.Stage + ' / ' + $r.Bilgi.Message)
$gl = Get-ChildItem -LiteralPath $LogsDir -Filter 'update_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1
Kontrol (([IO.File]::ReadAllText($gl.FullName, [Text.Encoding]::UTF8)) -match '(?m)^\[Update \d{4}-.*\] ERROR: Server program not found') 'guncelle en: log line in English'
Ayar-Sil
Start-Sleep -Milliseconds 1100   # new log file name (seconds in the name)
$r = Guncelle-Calistir
Kontrol ($r.Code -eq 1 -and $r.Bilgi.Message -ceq ('Sunucu programı bulunamadı: ' + $ServerExe + '. Sunucu kurulu değil; Setup.cmd ile kurun.') -and $r.Bilgi.Stage -ceq 'Hazırlanıyor') 'guncelle tr: unchanged'

# ---- stop.ps1 console texts in English ('N' answer path, stubs as in test-bakim) ----
$kMetin = [IO.File]::ReadAllText((Join-Path $sahteYon 'stop.ps1'), [Text.Encoding]::UTF8).Replace("`r`n", "`n")
$kMetin = $kMetin.Replace('$PSScriptRoot', "'" + $sahteYon + "'").Replace("      Wait-WindowClose 30`n      exit 0", "      Wait-WindowClose 30`n      return")
$kMetin = $kMetin.Replace('try { $Host.UI.RawUI.WindowTitle', @'
function Test-HostRunning { $false }
function Get-ServerProcesses { , @([pscustomobject]@{ Id = 999999 }) }
function Read-Status { $null }
function Read-Host { param($p) $script:soru = $p; 'N' }
function Wait-WindowClose { }
function Stop-Process { throw 'must not stop' }
function Stop-PlayitLeftovers([int]$waitMs) { 1 }
try { $Host.UI.RawUI.WindowTitle
'@)
Ayar-Dosyasi '{"Language":"en"}'
$cikti = @(& ([scriptblock]::Create($kMetin)) 6>&1 | ForEach-Object { [string]$_ })
Kontrol ($cikti -ccontains '=== Minecraft Bedrock Server: Stop ===' -and $cikti -ccontains 'The server was not stopped; it keeps running.' -and $cikti -ccontains 'The playit agent (online play) left running in the background was stopped.' -and $script:soru -ceq 'Force it to close? (Y/N)') ('stop.ps1 en: ' + ($cikti -join ' / '))
Ayar-Sil

# ---- static check: every Turkish literal in the scripts goes through Dil-Metni ----
$izinli = @(
  "'Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.'",  # $DefaultWelcome (constant; chosen by language)
  "'``[Yönetim*'"                                          # Write-ColoredLine: colours the old Turkish host-log prefix (pattern, not text)
)
foreach ($f in 'common.ps1', 'internet.ps1', 'server-host.ps1', 'stop.ps1', 'start.ps1', 'update.ps1', 'restore.ps1') {
  $e = $null; $t = $null
  $a = [Management.Automation.Language.Parser]::ParseFile((Join-Path $sahteYon $f), [ref]$t, [ref]$e)
  $kacak = @($a.FindAll({ param($n)
        ($n -is [Management.Automation.Language.StringConstantExpressionAst] -or $n -is [Management.Automation.Language.ExpandableStringExpressionAst]) -and
        $n.Extent.Text -cmatch '[çğıöşüÇĞİÖŞÜ]' -and $n.Extent.Text -notlike '@*'   # here-strings: C# source
      }, $true) | Where-Object {
        $ust = $_.Parent
        -not ($ust -is [Management.Automation.Language.CommandAst] -and $ust.GetCommandName() -ceq 'Get-LocalizedText') -and $izinli -notcontains $_.Extent.Text
      } | ForEach-Object { [string]$_.Extent.StartLineNumber + ': ' + $_.Extent.Text })
  Kontrol ($kacak.Count -eq 0) ($f + ': no Turkish literal outside Dil-Metni ' + ($kacak -join ' | '))
}
Sonuc-Yaz

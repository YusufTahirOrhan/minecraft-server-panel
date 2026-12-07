# restore.ps1 (ps-10, ps-17) run as a real child on a scratch install whose folder name contains [ ] (req-a), the
# host's start guard for a half-finished restore (ps-16), update.ps1's carry-back of custom packs (ps-18) and stop.ps1's
# order on 'H' (ps-25). The scratch common.ps1 copy uses unique test mutex names, so the live server/panel never see a
# "restore in progress" lock from these tests.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'bakim'
$ortakYol = Join-Path $sahteYon 'common.ps1'
$m = [IO.File]::ReadAllText($ortakYol, [Text.Encoding]::UTF8)
$suffix = [Guid]::NewGuid().ToString('N').Substring(0, 10)
foreach ($name in 'MinecraftServerPanel.Host', 'MinecraftServerPanel.Update', 'MinecraftServerPanel.Restore', 'MinecraftServerPanel.Panel') {
  if (-not $m.Contains("'Local\" + $name + "'")) { throw ('mutex name not found: ' + $name) }
  $m = $m.Replace("'Local\" + $name + "'", "'Local\MSP-Test-" + $name + '-' + $suffix + "'")
}
[IO.File]::WriteAllText($ortakYol, $m, (New-Object Text.UTF8Encoding($true)))

# the scratch install, moved into a folder whose name contains [ ] and non-ASCII letters
$RootDir = Join-Path $calisma 'MC [Sunucu] ü'
[void][IO.Directory]::CreateDirectory($RootDir)
[IO.Directory]::Move($sahteYon, (Join-Path $RootDir 'app'))
$yon = Join-Path $RootDir 'app'
. (Join-Path $yon 'common.ps1')
[void][IO.Directory]::CreateDirectory($BedrockDir)   # v3.0 layout: server files in <root>\bedrock
Kontrol ($RootDir -ceq $RootDir -and $MaintenanceMutexName -like 'Local\MSP-Test-*') ('scratch install in a bracket folder: ' + $RootDir)
$utf8 = New-Object Text.UTF8Encoding($false)
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

function Dunya-Yaz([string]$name, [string]$content) { $d = Join-Path $BedrockDir ('worlds\' + $name); [void][IO.Directory]::CreateDirectory($d); [IO.File]::WriteAllText((Join-Path $d 'level.dat'), $content) }
function Zip-Yap([string]$name, [hashtable]$dunyalar) {
  [void][IO.Directory]::CreateDirectory($BackupsDir)
  $path = Join-Path $BackupsDir $name
  if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
  $z = [IO.Compression.ZipFile]::Open($path, [IO.Compression.ZipArchiveMode]::Create)
  try { foreach ($k in $dunyalar.Keys) { $g = $z.CreateEntry('worlds/' + $k + '/level.dat'); $w = New-Object IO.StreamWriter($g.Open()); $w.Write($dunyalar[$k]); $w.Dispose() } } finally { $z.Dispose() }
  return $path
}
function Geri-Yukle([string[]]$argumanlar) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + (Join-Path $yon 'restore.ps1') + '" ' + ($argumanlar -join ' ') + ' -Panel'
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  $o = $p.StandardOutput.ReadToEndAsync(); $h = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit(120000)) { $p.Kill(); throw 'geri-yukle timed out' }
  $lines = @($o.Result -split "`r?`n" | Where-Object { $_ })
  $j = $null; if ($lines.Count -gt 0) { try { $j = $lines[$lines.Count - 1] | ConvertFrom-Json } catch { } }
  $r = @{ Code = $p.ExitCode; Sonuc = $j; Hata = $h.Result; Satir = $lines.Count }
  $p.Dispose()
  return $r
}
function Son-Log { $l = Get-ChildItem -LiteralPath $LogsDir -Filter 'restore_*.log' | Sort-Object LastWriteTime | Select-Object -Last 1; [IO.File]::ReadAllText($l.FullName, [Text.Encoding]::UTF8) }
function Q([string]$s) { '"' + $s + '"' }

[IO.File]::WriteAllText($PropertiesFile, "level-name=Test`r`ngamemode=survival`r`ndifficulty=easy`r`nallow-list=true`r`n", $utf8)
Dunya-Yaz 'Test' 'eski'
$zip1 = Zip-Yap 'backup_2020-01-01_10-00-00.zip' @{ 'Test' = 'yeni'; 'Diger [2]' = 'diger' }

# ps-17: target gamemode/difficulty written together with level-name while the lock is held
$r = Geri-Yukle @('-Backup', (Q $zip1), '-World', 'Test', '-GameMode', 'creative', '-Difficulty', 'hard')
Kontrol ($r.Code -eq 0 -and $r.Sonuc.Ok -and $r.Satir -eq 1 -and [string]::IsNullOrEmpty($r.Hata)) ('ps-17: restore with -Mod/-Zorluk -> exit ' + $r.Code + ' ' + $r.Sonuc.Message + ' ' + $r.Hata)
Kontrol ((Read-ServerProperty 'gamemode') -ceq 'creative' -and (Read-ServerProperty 'difficulty') -ceq 'hard' -and (Read-ServerProperty 'level-name') -ceq 'Test' -and (Read-ServerProperty 'allow-list') -ceq 'true') 'ps-17: server.properties gamemode/difficulty/level-name set, other lines kept'
Kontrol ([IO.File]::ReadAllText((Join-Path $BedrockDir 'worlds\Test\level.dat')) -ceq 'yeni') 'restored world in place (bracket install path)'
Kontrol ((Son-Log) -match 'server\.properties: gamemode=creative, difficulty=hard') 'ps-17: one write logged (level-name already selected)'
$r = Geri-Yukle @('-Backup', (Q $zip1), '-World', 'Test', '-GameMode', 'god')
Kontrol ($r.Code -eq 1 -and $r.Sonuc.Message -ceq 'Geçersiz oyun modu ya da zorluk.' -and (Read-ServerProperty 'gamemode') -ceq 'creative') 'ps-17: invalid mode -> refused, nothing changed'
$r = Geri-Yukle @('-Backup', (Q $zip1), '-World', 'Test', '-Difficulty', 'Hard')
Kontrol ($r.Code -eq 1 -and $r.Sonuc.Message -ceq 'Geçersiz oyun modu ya da zorluk.') 'ps-17: difficulty is case-sensitive like the panel list'
$r = Geri-Yukle @('-Backup', (Q $zip1), '-World', (Q 'Diger [2]'))
Kontrol ($r.Code -eq 0 -and (Read-ServerProperty 'level-name') -ceq 'Diger [2]' -and (Read-ServerProperty 'gamemode') -ceq 'creative' -and (Read-ServerProperty 'difficulty') -ceq 'hard') 'ps-17: without -Mod/-Zorluk only level-name changes (manual runs as before); world name with [ ]'

# ps-10: restoring the oldest of 10 backups never rotates it out
Get-ChildItem -LiteralPath $BackupsDir -File | Remove-Item -Force
$en = Zip-Yap 'backup_2020-01-01_00-00-00.zip' @{ 'Test' = 'en eski' }
foreach ($i in 2..10) { [void](Zip-Yap ('backup_2020-01-' + $i.ToString('00') + '_00-00-00.zip') @{ 'Test' = 'x' + $i }) }
$r = Geri-Yukle @('-Backup', (Q $en), '-World', 'Test')
$log = Son-Log
Kontrol ($r.Code -eq 0 -and (Test-Path -LiteralPath $en) -and @(Get-ChildItem -LiteralPath $BackupsDir -Filter 'backup_*.zip').Count -eq 11 -and $log -match 'Geri yüklenen yedek, yedek sayısı sınırına rağmen silinmedi: backup_2020-01-01_00-00-00\.zip') 'ps-10: safety backup keeps the zip being restored (11 for now)'
Kontrol ($r.Sonuc.Message -notmatch 'listeden silindi' -and [IO.File]::ReadAllText((Join-Path $BedrockDir 'worlds\Test\level.dat')) -ceq 'en eski') 'ps-10: restored; no "deleted" note'
# ps-10: a kept temp folder (marker) is not deleted by the next restore; an unmarked half-extracted one is
$gy = Join-Path $AppDir 'restore'
$KeptFiles = Join-Path $gy ('a' * 32); [void][IO.Directory]::CreateDirectory((Join-Path $KeptFiles 'Test')); [IO.File]::WriteAllText((Join-Path $KeptFiles 'KEEP.txt'), 'yedek_x.zip')
$yarim = Join-Path $gy ('b' * 32); [void][IO.Directory]::CreateDirectory((Join-Path $yarim 'Test'))
$r = Geri-Yukle @('-Backup', (Q $en), '-World', 'Test')
$log = Son-Log
Kontrol ($r.Code -eq 0 -and (Test-Path -LiteralPath $KeptFiles) -and -not (Test-Path -LiteralPath $yarim) -and $log.Contains('WARNING: önceki bir geri yüklemeden kalan klasör var (silinmedi): ' + $KeptFiles) -and $log.Contains('Yarım kalmış bir geri yüklemeden kalan geçici klasör silindi: ' + $yarim)) 'ps-10: marked folder kept and reported; unmarked one deleted and logged'
Remove-Item -LiteralPath $KeptFiles -Recurse -Force
$geriKod = [IO.File]::ReadAllText((Join-Path $yon 'restore.ps1'), [Text.Encoding]::UTF8)
Kontrol ($geriKod.Contains("[IO.File]::WriteAllText((Join-Path `$tempRoot 'KEEP.txt'), `$backupName, `$utf8)") -and $geriKod.Contains('New-Backup -Keep $backupName')) 'ps-10: marker written when the extracted world must be kept; Yedek-Al -Koru used'

# ps-16: host start guard (block taken from the scratch host copy)
$hostMetni = [IO.File]::ReadAllText((Join-Path $yon 'server-host.ps1'), [Text.Encoding]::UTF8)
$bas = $hostMetni.IndexOf('  # An unfinished restore may have left')
$last = $hostMetni.IndexOf('  if (-not $script:internetLoaded) { Write-Log', $bas)
Kontrol ($bas -gt 0 -and $last -gt $bas) 'ps-16: guard found in the host copy'
$koruma = [scriptblock]::Create($hostMetni.Substring($bas, $last - $bas))
function Koruma-Dene { try { & $koruma; return $null } catch { return $_.Exception.Message } }
[IO.File]::WriteAllText($PropertiesFile, "level-name=Dünya [1]`r`n", $utf8)
Kontrol ($null -eq (Koruma-Dene)) 'ps-16: world missing, no leftover -> start allowed (BDS creates a new world as before)'
$onceki = Join-Path $gy 'previous-Dünya [1]-2026-12-06_10-00-00'
[void][IO.Directory]::CreateDirectory($onceki)
[void][IO.Directory]::CreateDirectory((Join-Path $gy 'previous-Dünya [1]-2026-12-05_10-00-00'))
[void][IO.Directory]::CreateDirectory((Join-Path $gy 'previous-Dünya [1] kopya-2026-12-07_10-00-00'))
$h = Koruma-Dene
Kontrol ($h -ceq ("Seçili dünya ('Dünya [1]') worlds klasöründe yok; yarım kalan bir geri yüklemeden kalan eski hali şurada: " + $onceki + ". Yeni boş bir dünya oluşmasın diye sunucu başlatılmadı. Klasörü worlds\Dünya [1] olarak geri taşıyın ya da Yedekler kartından güvenlik yedeğini geri yükleyin.")) ('ps-16: missing world + onceki folder -> start refused, newest folder named: ' + $h)
Dunya-Yaz 'Dünya [1]' 'var'
Kontrol ($null -eq (Koruma-Dene)) 'ps-16: world present -> start allowed'
Remove-Item -LiteralPath (Join-Path $BedrockDir 'worlds\Dünya [1]') -Recurse -Force
[IO.File]::WriteAllText($PropertiesFile, "level-name=Dünya`r`n", $utf8)
Kontrol ($null -eq (Koruma-Dene)) 'ps-16: another world''s leftover (prefix only) -> not matched'
Get-ChildItem -LiteralPath $gy -Directory | Remove-Item -Recurse -Force

# ps-18: update.ps1 carry-back block (taken from the scratch copy)
$gMetin = [IO.File]::ReadAllText((Join-Path $yon 'update.ps1'), [Text.Encoding]::UTF8)
$bas = $gMetin.IndexOf('  # Packs added to the server folder later')
$last = $gMetin.IndexOf("  if (-not `$FirstInstall) { Write-Log ((Get-LocalizedText 'Eski sürümün dosyaları saklandı: '", [Math]::Max($bas, 0))
Kontrol ($bas -gt 0 -and $last -gt $bas) 'ps-18: carry-back block found in the update.ps1 copy'
$tasima = [scriptblock]::Create($gMetin.Substring($bas, $last - $bas))
$oldFolder = Join-Path $AppDir 'update\old-1.0'
foreach ($k in 'behavior_packs\vanilla_1.21', 'behavior_packs\ortak', 'behavior_packs\ozel paket', 'behavior_packs\[ÖZEL] eklenti', 'resource_packs\chemistry', 'resource_packs\doku', 'config\default', 'config\ozel_modul') { [void][IO.Directory]::CreateDirectory((Join-Path $oldFolder $k)) }
[IO.File]::WriteAllText((Join-Path $oldFolder 'behavior_packs\ozel paket\manifest.json'), 'm')
[IO.File]::WriteAllText((Join-Path $oldFolder 'config\default\permissions.json'), '{"eski":1}')
[IO.File]::WriteAllText((Join-Path $oldFolder 'config\ozel_modul\ayar.json'), 'a')
foreach ($k in 'behavior_packs\vanilla_1.22', 'behavior_packs\ortak', 'resource_packs\vanilla', 'config\default') { [void][IO.Directory]::CreateDirectory((Join-Path $BedrockDir $k)) }
[IO.File]::WriteAllText((Join-Path $BedrockDir 'config\default\permissions.json'), '{"yeni":1}')
$script:kayitlar = New-Object System.Collections.Generic.List[string]
function Write-Log([string]$s) { $script:kayitlar.Add($s) }
$FirstInstall = $false
. $tasima
$moved = @($privateMoved)
Kontrol (($moved -join '|') -ceq 'behavior_packs\ozel paket|behavior_packs\[ÖZEL] eklenti|resource_packs\doku|config\ozel_modul' -or (@($moved | Sort-Object) -join '|') -ceq (@('behavior_packs\ozel paket', 'behavior_packs\[ÖZEL] eklenti', 'resource_packs\doku', 'config\ozel_modul') | Sort-Object) -join '|') ('ps-18: custom items carried over: ' + ($moved -join ', '))
Kontrol ((Test-Path -LiteralPath (Join-Path $BedrockDir 'behavior_packs\ozel paket\manifest.json')) -and (Test-Path -LiteralPath (Join-Path $BedrockDir 'behavior_packs\[ÖZEL] eklenti')) -and (Test-Path -LiteralPath (Join-Path $BedrockDir 'config\ozel_modul\ayar.json')) -and -not (Test-Path -LiteralPath (Join-Path $BedrockDir 'behavior_packs\vanilla_1.21')) -and -not (Test-Path -LiteralPath (Join-Path $BedrockDir 'resource_packs\chemistry')) -and (Test-Path -LiteralPath (Join-Path $oldFolder 'behavior_packs\ortak'))) 'ps-18: Mojang packs and items shipped by the new version are not carried'
Kontrol ([IO.File]::ReadAllText((Join-Path $BedrockDir 'config\default\permissions.json')) -ceq '{"yeni":1}' -and @($script:kayitlar | Where-Object { $_ -like 'WARNING: config\default\permissions.json yeni sürümünkiyle değişti*' }).Count -eq 1) 'ps-18: new permissions.json kept, user warned'
Kontrol (@($script:kayitlar | Where-Object { $_ -like 'Sunucu klasörüne eklenmiş öğeler yeni sürüme taşındı: *' }).Count -eq 1 -and $gMetin.Contains("' Sunucu klasörüne eklenmiş paketler korundu: '")) 'ps-18: carried items logged and added to the result message'
Kontrol (@($script:kayitlar | Where-Object { $_ -like 'Bilgi: *(Mojang paketi) yeni sürümde yok; taşınmadı, eski sürüm klasöründe: *' }).Count -eq 2 -and @($script:kayitlar | Where-Object { $_ -like 'Bilgi: behavior_packs\vanilla_1.21 (Mojang paketi)*' -or $_ -like 'Bilgi: resource_packs\chemistry (Mojang paketi)*' }).Count -eq 2) 'repair ps-1: each skipped Mojang pack is logged'

# repair ps-1: only Mojang's own exact folder names are skipped (case-sensitive); user packs with similar names are carried
$oldFolder = Join-Path $AppDir 'update\old-2.0'
$user = 'behavior_packs\Vanilla Plus', 'behavior_packs\vanilla_deluxe', 'behavior_packs\Chemistry Addon', 'behavior_packs\server_tools', 'behavior_packs\editor_extra', 'resource_packs\Chemistry_1.21.0', 'behavior_packs\Experimental_Pack', 'behavior_packs\vanilla_1.21 kopya', 'resource_packs\vanilla_base_hd', 'resource_packs\chemistry_x', 'resource_packs\server_library2'
$mojang = 'behavior_packs\vanilla', 'behavior_packs\vanilla_1.26.66', 'behavior_packs\chemistry_1.21.0', 'behavior_packs\editor', 'behavior_packs\experimental_poi', 'behavior_packs\experimental_y_2026_drop_4', 'behavior_packs\server_editor_library', 'behavior_packs\server_library', 'behavior_packs\server_ui_library', 'resource_packs\vanilla_base', 'resource_packs\chemistry', 'resource_packs\vanilla_1.14'
foreach ($k in @($user) + @($mojang)) { [void][IO.Directory]::CreateDirectory((Join-Path $oldFolder $k)) }
foreach ($k in $mojang) { $y = Join-Path $BedrockDir $k; if (Test-Path -LiteralPath $y) { Remove-Item -LiteralPath $y -Recurse -Force } }
$script:kayitlar = New-Object System.Collections.Generic.List[string]
. $tasima
$moved = @($privateMoved)
Kontrol ((@($moved | Sort-Object) -join '|') -ceq (@($user | Sort-Object) -join '|')) ('repair ps-1: user packs with Mojang-like names carried over: ' + ($moved -join ', '))
Kontrol (@($user | Where-Object { -not (Test-Path -LiteralPath (Join-Path $BedrockDir $_)) -or (Test-Path -LiteralPath (Join-Path $oldFolder $_)) }).Count -eq 0) 'repair ps-1: user packs now in the server folder, not left in eski-<ver>'
Kontrol (@($mojang | Where-Object { (Test-Path -LiteralPath (Join-Path $BedrockDir $_)) -or -not (Test-Path -LiteralPath (Join-Path $oldFolder $_)) }).Count -eq 0) 'repair ps-1: Mojang packs (incl. vanilla_base, experimental_*, server_*_library) stay in eski-<ver>'
$bilgiler = @($script:kayitlar | Where-Object { $_ -like 'Bilgi: *' })
Kontrol ($bilgiler.Count -eq $mojang.Count -and @($mojang | Where-Object { $script:kayitlar -notcontains ('Bilgi: ' + $_ + ' (Mojang paketi) yeni sürümde yok; taşınmadı, eski sürüm klasöründe: ' + $oldFolder) }).Count -eq 0) ('repair ps-1: one log line per skipped Mojang pack: ' + $bilgiler.Count)
Kontrol (@($script:kayitlar | Where-Object { $_ -like 'Sunucu klasörüne eklenmiş öğeler yeni sürüme taşındı: *Vanilla Plus*' }).Count -eq 1) 'repair ps-1: carried user packs named in the log'

# ps-25: stop.ps1 'H' answer still closes the tunnel first (top-level code run with stubs)
$kMetin = [IO.File]::ReadAllText((Join-Path $yon 'stop.ps1'), [Text.Encoding]::UTF8).Replace("`r`n", "`n")   # the working copy may be CRLF
$kMetin = $kMetin.Replace('$PSScriptRoot', "'" + $yon + "'").Replace("      Wait-WindowClose 30`n      exit 0", "      Wait-WindowClose 30`n      return")
$kMetin = $kMetin.Replace('try { $Host.UI.RawUI.WindowTitle', @'
function Test-HostRunning { $false }
function Get-ServerProcesses { , @([pscustomobject]@{ Id = 999999 }) }
function Read-Status { $null }
function Read-Host { $script:sira.Add('soru'); 'H' }
function Wait-WindowClose { }
function Stop-Process { $script:sira.Add('stop-process') }
function Stop-PlayitLeftovers([int]$waitMs) { $script:sira.Add('playit'); 1 }
try { $Host.UI.RawUI.WindowTitle
'@)
$script:sira = New-Object System.Collections.Generic.List[string]
$cikti = @(& ([scriptblock]::Create($kMetin)) 6>&1 | ForEach-Object { [string]$_ })
Kontrol (($script:sira -join ',') -ceq 'playit,soru' -and $cikti -ccontains 'Sunucu kapatılmadı; çalışmaya devam ediyor.' -and $cikti -ccontains 'Arka planda kalan playit aracı (internetten katılım) kapatıldı.') ('ps-25: H -> leftover playitd stopped before the question, BDS left running: ' + ($script:sira -join ','))
Sonuc-Yaz

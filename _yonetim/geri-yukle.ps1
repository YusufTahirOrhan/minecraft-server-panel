# Yedekteki bir dünyayı geri yükler. Panelin Yedekler kartındaki "Geri yükle" bunu çalıştırır; elle de çalıştırılabilir:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<kurulum klasörü>\_yonetim\geri-yukle.ps1" -Yedek "<kurulum klasörü>\yedekler\yedek_....zip" -Dunya "<dünya klasörü>" [-Mod <oyun modu>] [-Zorluk <zorluk>]
# Yalnızca sunucu kapalıyken çalışır; sürerken sunucu başlatılamaz ve güncelleme yapılamaz.
#  1. Yedekten yalnızca worlds/<Dunya>/ geçici bir klasöre açılır (klasörün dışına çıkan dosya yolları reddedilir).
#  2. Bütün dünyaların şimdiki hali için normal bir yedek (güvenlik yedeği) alınır; geri yüklenen yedek, yedek
#     sayısı sınırı yüzünden silinmez.
#  3. worlds\<Dunya> yedektekiyle değiştirilir; server.properties'te level-name=<Dunya> (ve verildiyse gamemode /
#     difficulty) bakım kilidi tutulurken tek seferde yazılır.
#     server.properties, allowlist.json ve permissions.json yedekten geri yüklenmez.
# Kayıt: _yonetim\loglar\geri-yukleme_<zaman>.log. Stdout'un son satırı tek satırlık JSON sonuçtur:
#   {"Tamam":true|false,"Mesaj":"...","GuvenlikYedegi":"<zip adı>"|null}
# -Panel ile stdout'a bundan başka bir şey yazılmaz. Çıkış kodu: başarıda 0, hatada 1.
param(
  [string]$Yedek,   # yedek dosyasının tam yolu (yalnızca <kurulum klasörü>\yedekler\yedek_*.zip)
  [string]$Dunya,   # geri yüklenecek dünyanın klasör adı (yedekte worlds/<ad>/)
  [string]$Mod,     # isteğe bağlı: bu dünyanın oyun modu (survival, creative, adventure) -> gamemode
  [string]$Zorluk,  # isteğe bağlı: bu dünyanın zorluğu (peaceful, easy, normal, hard) -> difficulty
  [switch]$Panel    # panelden başlatıldı: stdout'a yalnızca sonuç satırı yazılır
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'ortak.ps1')

$GeriYuklemeKlasor = Join-Path $Yonetim 'geri-yukleme'
$Zaman = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$GeriYuklemeLogSayisi = 20
$utf8 = New-Object Text.UTF8Encoding($false)
$script:kayit = $null
$script:guvenlikYedegi = $null

function Kayit([string]$m) {
  $satir = (Dil-Metni '[Geri yükleme ' '[Restore ') + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
  if ($script:kayit) { try { $script:kayit.WriteLine($satir) } catch { } }
  if (-not $Panel) { Write-Host $satir }
}

# Beklenen (kullanıcıya gösterilecek) hata: mesaj sonuca olduğu gibi yazılır.
function Dur([string]$mesaj) { throw (New-Object System.ApplicationException $mesaj) }

# Hatanın en içteki özgün mesajı (PowerShell'in "Exception calling ..." sarmalayıcısı olmadan).
function Hata-Metni($hata) {
  $e = $hata.Exception
  while ($e.InnerException) { $e = $e.InnerException }
  return $e.Message
}

# Düz bir klasör adı mı? (yol ayırıcı, "..", geçersiz karakter, Windows'un kırptığı son nokta/boşluk, aygıt adı yok)
function Gecerli-Dunya-Adi([string]$ad) {
  if ([string]::IsNullOrWhiteSpace($ad) -or $ad.Length -gt 200) { return $false }
  if ($ad -eq '.' -or $ad.Contains('..')) { return $false }
  if ($ad.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { return $false }
  if ($ad.EndsWith('.', [StringComparison]::Ordinal) -or $ad.EndsWith(' ', [StringComparison]::Ordinal)) { return $false }
  if ($ad -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?$') { return $false }
  return $true
}

# yedek_2026-12-06_01-23-45.zip -> "06.12.2026 01:23" (Türkçe) ya da "2026-12-06 01:23" (İngilizce)
function Yedek-Tarihi([string]$ad) {
  if ($ad -match '^yedek_(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})-(\d{2})\.zip$') {
    if ((Gecerli-Dil) -ceq 'en') { return ($Matches[1] + '-' + $Matches[2] + '-' + $Matches[3] + ' ' + $Matches[4] + ':' + $Matches[5]) }
    return ($Matches[3] + '.' + $Matches[2] + '.' + $Matches[1] + ' ' + $Matches[4] + ':' + $Matches[5])
  }
  return $ad
}

# Tek satırlık sonuç JSON'u; yalnızca ASCII (Json-Metin), böylece konsol kod sayfası bozamaz.
function Sonuc-Satiri([bool]$tamam, [string]$mesaj) {
  $t = 'false'
  if ($tamam) { $t = 'true' }
  $gy = 'null'
  if ($script:guvenlikYedegi) { $gy = '"' + (Json-Metin $script:guvenlikYedegi) + '"' }
  return ('{"Tamam":' + $t + ',"Mesaj":"' + (Json-Metin $mesaj) + '","GuvenlikYedegi":' + $gy + '}')
}

$olusturuldu = $false
$mutex = $null
try { $mutex = New-Object System.Threading.Mutex($true, $BakimMutexAdi, [ref]$olusturuldu) } catch { $olusturuldu = $false }
if (-not $olusturuldu) {
  if ($mutex) { $mutex.Dispose() }
  [Console]::Out.WriteLine((Sonuc-Satiri $false (Dil-Metni 'Başka bir geri yükleme sürüyor; bitmesini bekleyin.' 'Another restore is running; wait for it to finish.')))
  exit 1
}

$tamam = $false
$mesaj = $null
$yedekYol = $null
$geciciKok = $null      # <Kok>\_yonetim\geri-yukleme\<guid>
$geciciDunya = $null    # yedekten açılan dünya
$geciciKorunsun = $false
$oncekiKlasor = $null   # dünyanın şimdiki hali, değiştirme sırasında burada durur
try {
  Klasorleri-Hazirla
  $script:kayit = New-Object IO.StreamWriter((Join-Path $Loglar ('geri-yukleme_' + $Zaman + '.log')), $true, $utf8)
  $script:kayit.AutoFlush = $true
  Kayit ((Dil-Metni 'İstek: yedek "{0}", dünya "{1}".' 'Request: backup "{0}", world "{1}".') -f $Yedek, $Dunya)

  # 1. Sunucu ve güncelleme kapalı olmalı (bakım kilidi alındıktan sonra bakılır).
  if (Host-Calisiyor) { Dur (Dil-Metni 'Sunucu çalışıyor. Geri yüklemek için önce sunucuyu kapatın.' 'The server is running. Stop the server before restoring.') }
  if (Guncelleme-Suruyor) { Dur (Dil-Metni 'Sunucu güncelleniyor. Güncelleme bitince yeniden deneyin.' 'The server is being updated. Try again when the update finishes.') }
  if ((Sunucu-Surecleri).Count -gt 0) { Dur (Dil-Metni 'Sunucu (bedrock_server.exe) çalışıyor. Geri yüklemek için önce sunucuyu kapatın.' 'The server (bedrock_server.exe) is running. Stop the server before restoring.') }

  # 2. Girdiler.
  if ([string]::IsNullOrWhiteSpace($Yedek)) { Dur (Dil-Metni 'Yedek dosyası belirtilmedi.' 'No backup file was given.') }
  try {
    $yedekYol = $Yedek.Trim()
    if (-not [IO.Path]::IsPathRooted($yedekYol)) { $yedekYol = [IO.Path]::Combine($Yedekler, $yedekYol) }
    $yedekYol = [IO.Path]::GetFullPath($yedekYol)
  } catch { Dur (Dil-Metni 'Geçersiz yedek dosyası yolu.' 'Invalid backup file path.') }
  $yedekAd = [IO.Path]::GetFileName($yedekYol)
  $yedekKlasor = [IO.Path]::GetDirectoryName($yedekYol)
  $yedeklerTam = [IO.Path]::GetFullPath($Yedekler).TrimEnd('\')
  if (-not $yedekKlasor -or -not [string]::Equals($yedekKlasor.TrimEnd('\'), $yedeklerTam, [StringComparison]::OrdinalIgnoreCase) -or $yedekAd -notmatch '^yedek_[0-9_-]+\.zip$') {
    Dur (Dil-Metni 'Geçersiz yedek dosyası: yalnızca yedekler klasöründeki yedek_....zip dosyaları geri yüklenebilir.' 'Invalid backup file: only yedek_....zip files in the backups folder can be restored.')
  }
  if (-not (Test-Path -LiteralPath $yedekYol -PathType Leaf)) { Dur ((Dil-Metni 'Yedek dosyası bulunamadı: ' 'Backup file not found: ') + $yedekAd) }
  if (-not (Gecerli-Dunya-Adi $Dunya)) { Dur (Dil-Metni 'Geçersiz dünya adı.' 'Invalid world name.') }
  if (($Mod -and @('survival', 'creative', 'adventure') -cnotcontains $Mod) -or ($Zorluk -and @('peaceful', 'easy', 'normal', 'hard') -cnotcontains $Zorluk)) {
    Dur (Dil-Metni 'Geçersiz oyun modu ya da zorluk.' 'Invalid game mode or difficulty.')
  }
  if (-not (Test-Path -LiteralPath $Ayarlar -PathType Leaf)) { Dur (Dil-Metni 'server.properties bulunamadı; kurulum eksik görünüyor. Geri yükleme yapılmadı.' 'server.properties not found; the installation looks incomplete. Nothing was restored.') }

  # 3. Yalnızca bu dünyayı geçici klasöre aç. Güvenlik yedeğinden ÖNCE yapılır: yedek sayısı sınırı yüzünden
  #    güvenlik yedeği, geri yüklenen (en eski) yedeği silebilir.
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  if (Test-Path -LiteralPath $GeriYuklemeKlasor) {
    foreach ($k in @(Get-ChildItem -LiteralPath $GeriYuklemeKlasor -Directory -Force)) {
      # Yarım kalmış açma silinir; içindeki dünya tek kopya olduğu için korunan (KORUNUYOR.txt) klasör silinmez.
      if ($k.Name -match '^[0-9a-f]{32}$' -and -not (Test-Path -LiteralPath (Join-Path $k.FullName 'KORUNUYOR.txt'))) {
        Remove-Item -LiteralPath $k.FullName -Recurse -Force -ErrorAction SilentlyContinue
        Kayit ((Dil-Metni 'Yarım kalmış bir geri yüklemeden kalan geçici klasör silindi: ' 'Deleted a temporary folder left by an unfinished restore: ') + $k.FullName)
      }
      else { Kayit ((Dil-Metni 'UYARI: önceki bir geri yüklemeden kalan klasör var (silinmedi): ' 'WARNING: a folder from an earlier restore is still there (not deleted): ') + $k.FullName) }
    }
  }
  $geciciKok = Join-Path $GeriYuklemeKlasor ([Guid]::NewGuid().ToString('N'))
  $geciciDunya = Join-Path $geciciKok $Dunya
  [void][IO.Directory]::CreateDirectory($geciciDunya)
  $geciciTam = [IO.Path]::GetFullPath($geciciDunya).TrimEnd('\') + '\'
  $onEk = 'worlds/' + $Dunya + '/'
  $dosyaSayisi = 0
  Kayit ((Dil-Metni 'Yedek açılıyor: ' 'Opening the backup: ') + $yedekAd)
  $zip = $null
  try { $zip = [IO.Compression.ZipFile]::OpenRead($yedekYol) } catch { Dur ((Dil-Metni 'Yedek dosyası açılamadı (bozuk olabilir): ' 'Could not open the backup file (it may be damaged): ') + (Hata-Metni $_)) }
  try {
    foreach ($g in $zip.Entries) {
      $ad = $g.FullName.Replace('\', '/')
      if (-not $ad.StartsWith($onEk, [StringComparison]::OrdinalIgnoreCase)) { continue }
      $goreli = $ad.Substring($onEk.Length)
      if ($goreli.Length -eq 0) { continue }
      # Zip-slip koruması: hedef yol çözülür ve geçici klasörün içinde kalmalıdır.
      $hedef = $null
      try { $hedef = [IO.Path]::GetFullPath($geciciTam + $goreli.Replace('/', '\')) } catch { $hedef = $null }
      if (-not $hedef -or -not $hedef.StartsWith($geciciTam, [StringComparison]::OrdinalIgnoreCase)) {
        Dur ((Dil-Metni 'Yedekte güvenli olmayan bir dosya yolu var ("{0}"); geri yükleme yapılmadı.' 'The backup contains an unsafe file path ("{0}"); nothing was restored.') -f $g.FullName)
      }
      if ($ad.EndsWith('/', [StringComparison]::Ordinal)) { [void][IO.Directory]::CreateDirectory($hedef); continue }
      [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($hedef))
      [IO.Compression.ZipFileExtensions]::ExtractToFile($g, $hedef, $false)
      $dosyaSayisi++
    }
  } catch [System.ApplicationException] { throw }
  catch { Dur ((Dil-Metni 'Yedek açılamadı: ' 'Could not extract the backup: ') + (Hata-Metni $_)) }
  finally { $zip.Dispose() }
  if ($dosyaSayisi -eq 0) { Dur ((Dil-Metni 'Yedekte "{0}" adlı dünya yok.' 'The backup has no world named "{0}".') -f $Dunya) }
  if (-not (Test-Path -LiteralPath (Join-Path $geciciDunya 'level.dat') -PathType Leaf)) { Dur ((Dil-Metni 'Yedekteki "{0}" dünyasında level.dat yok; geri yükleme yapılmadı.' 'The world "{0}" in the backup has no level.dat; nothing was restored.') -f $Dunya) }
  Kayit ((Dil-Metni 'Yedekten {0} dosya açıldı.' 'Files extracted from the backup: {0}.') -f $dosyaSayisi)

  # 4. Şimdiki halin güvenlik yedeği (normal yedek; yedek sayısı sınırı uygulanır).
  Kayit (Dil-Metni 'Dünyaların şimdiki hali yedekleniyor (güvenlik yedeği)...' 'Backing up the current worlds (safety backup)...')
  $y = $null
  # Geri yüklenen yedek sınır yüzünden silinmez (geri yükleme yarıda kalırsa dünya yine o yedekte durur).
  try { $y = Yedek-Al -Koru $yedekAd } catch { Dur ((Dil-Metni 'Güvenlik yedeği alınamadı: {0} Hiçbir şey değiştirilmedi.' 'Could not make the safety backup: {0} Nothing was changed.') -f (Hata-Metni $_)) }
  $script:guvenlikYedegi = [IO.Path]::GetFileName($y.Yol)
  Kayit ((Dil-Metni 'Güvenlik yedeği alındı: {0} ({1} MB).' 'Safety backup saved: {0} ({1} MB).') -f $script:guvenlikYedegi, $y.MB)
  foreach ($s in @($y.Silinen)) { Kayit ((Dil-Metni 'Eski yedek silindi: ' 'Old backup deleted: ') + $s) }
  if ($y.Korunan) { Kayit ((Dil-Metni 'Geri yüklenen yedek, yedek sayısı sınırına rağmen silinmedi: ' 'The backup being restored was kept despite the backup limit: ') + $y.Korunan) }
  $kaynakSilindi = @($y.Silinen) -contains $yedekAd

  # 5. Dünya klasörünü değiştir (aynı diskte taşıma: hızlı ve bölünmez). Olmazsa eski klasör yerine konur.
  if ((Sunucu-Surecleri).Count -gt 0) { Dur (Dil-Metni 'Sunucu (bedrock_server.exe) bu sırada başlatılmış; geri yükleme yapılmadı.' 'The server (bedrock_server.exe) was started in the meantime; nothing was restored.') }
  $dunyalarKlasor = Join-Path $Kok 'worlds'
  [void][IO.Directory]::CreateDirectory($dunyalarKlasor)
  $hedefDunya = Join-Path $dunyalarKlasor $Dunya
  if (Test-Path -LiteralPath $hedefDunya) {
    $yol = Join-Path $GeriYuklemeKlasor ('onceki-' + $Dunya + '-' + $Zaman)
    try { [IO.Directory]::Move($hedefDunya, $yol) }
    catch { Dur ((Dil-Metni 'Dünya klasörü taşınamadı (içindeki bir dosya kullanılıyor olabilir): {0} Dünya eski haliyle bırakıldı.' 'Could not move the world folder (a file in it may be in use): {0} The world was left as it was.') -f (Hata-Metni $_)) }
    $oncekiKlasor = $yol
    Kayit ((Dil-Metni 'Dünyanın şimdiki hali geçici olarak taşındı: ' 'The current world was moved aside temporarily: ') + $oncekiKlasor)
  }
  try { [IO.Directory]::Move($geciciDunya, $hedefDunya) }
  catch {
    $neden = Hata-Metni $_
    if ($oncekiKlasor) {
      try { [IO.Directory]::Move($oncekiKlasor, $hedefDunya); $oncekiKlasor = $null }
      catch { Dur ((Dil-Metni 'Dünya yerine konamadı ({0}) ve eski klasör geri taşınamadı. Dünyanın eski hali şurada: {1} (güvenlik yedeğinde de var).' 'Could not put the world in place ({0}), and the old folder could not be moved back. The previous world is here: {1} (it is also in the safety backup).') -f $neden, $oncekiKlasor) }
    }
    Dur ((Dil-Metni 'Dünya yerine konamadı: {0} Dünya eski haliyle bırakıldı.' 'Could not put the world in place: {0} The world was left as it was.') -f $neden)
  }
  Kayit ((Dil-Metni 'Yedekteki dünya yerine kondu: ' 'The world from the backup is in place: ') + $hedefDunya)

  # 6. Bu dünyayı seç: server.properties'te level-name (ve verildiyse gamemode / difficulty) tek seferde değişir.
  try {
    $degis = [ordered]@{ 'level-name' = $Dunya }
    if ($Mod) { $degis['gamemode'] = $Mod }
    if ($Zorluk) { $degis['difficulty'] = $Zorluk }
    $farkli = @($degis.Keys | Where-Object { (Ayar-Oku $_) -cne $degis[$_] })
    if ($farkli.Count -eq 0) { Kayit (Dil-Metni 'Bu dünya ve ayarları zaten seçili; server.properties değişmedi.' 'This world and its settings are already selected; server.properties was not changed.') }
    else { Ayar-Yaz $degis; Kayit ('server.properties: ' + (($farkli | ForEach-Object { $_ + '=' + $degis[$_] }) -join ', ')) }
  } catch {
    $neden = Hata-Metni $_
    $geriAlindi = $false
    try {
      [IO.Directory]::Move($hedefDunya, $geciciDunya)
      if ($oncekiKlasor) { [IO.Directory]::Move($oncekiKlasor, $hedefDunya); $oncekiKlasor = $null }
      $geriAlindi = $true
    } catch { }
    if ($geriAlindi) { Dur ((Dil-Metni 'server.properties güncellenemedi: {0} Dünya eski haliyle bırakıldı.' 'Could not update server.properties: {0} The world was left as it was.') -f $neden) }
    $ek = ''
    if ($oncekiKlasor) { $ek = (Dil-Metni ' Dünyanın eski hali şurada: {0}.' ' The previous world is here: {0}.') -f $oncekiKlasor }
    Dur (((Dil-Metni 'server.properties güncellenemedi ({0}) ve değişiklik geri alınamadı.' 'Could not update server.properties ({0}), and the change could not be undone.') -f $neden) + $ek + ((Dil-Metni ' Güvenlik yedeği: {0}.' ' Safety backup: {0}.') -f $script:guvenlikYedegi))
  }

  # 7. Geçici klasörler (eski hal güvenlik yedeğinde duruyor).
  $tamam = $true
  if ($oncekiKlasor) {
    try { Remove-Item -LiteralPath $oncekiKlasor -Recurse -Force; Kayit (Dil-Metni 'Dünyanın eski hali silindi (güvenlik yedeğinde duruyor).' 'Deleted the previous world (it is kept in the safety backup).') }
    catch { Kayit ((Dil-Metni 'UYARI: dünyanın eski hali silinemedi: ' 'WARNING: could not delete the previous world: ') + $oncekiKlasor + ' (' + (Hata-Metni $_) + ')') }
    $oncekiKlasor = $null
  }
  $mesaj = (Dil-Metni '"{0}" dünyası {1} tarihli yedekten geri yüklendi; sunucu başlatıldığında bu dünya açılır. Dünyanın önceki hali güvenlik yedeğinde: {2}.' 'The world "{0}" was restored from the backup of {1}; it opens when the server starts. The previous state of the world is in the safety backup: {2}.') -f $Dunya, (Yedek-Tarihi $yedekAd), $script:guvenlikYedegi
  if ($kaynakSilindi) { $mesaj += (Dil-Metni ' Not: geri yüklenen yedek en eskisiydi; yedek sayısı sınırı ({0}) yüzünden listeden silindi.' ' Note: the restored backup was the oldest one; it was removed from the list because of the backup limit ({0}).') -f $YedekSayisi }
  Kayit $mesaj
} catch {
  $tamam = $false
  if ($_.Exception -is [System.ApplicationException]) { $mesaj = $_.Exception.Message }
  else { $mesaj = (Dil-Metni 'Geri yükleme beklenmedik bir hatayla durdu: ' 'The restore stopped with an unexpected error: ') + (Hata-Metni $_) }
  # Güvenlik yedeği geri yüklenen (en eski) yedeği silmişse açılan dünya artık tek kopyadır: silinmez, geçici
  # klasörlerin temizliğine takılmayacak bir ada taşınır.
  if ($geciciDunya -and $yedekYol -and (Test-Path -LiteralPath $geciciDunya) -and -not (Test-Path -LiteralPath $yedekYol) -and
      @(Get-ChildItem -LiteralPath $geciciDunya -Force -ErrorAction SilentlyContinue).Count -gt 0) {
    $saklanan = Join-Path $GeriYuklemeKlasor ('kurtarilan-' + $Dunya + '-' + $Zaman)
    try { [IO.Directory]::Move($geciciDunya, $saklanan) }
    catch {
      $saklanan = $geciciDunya; $geciciKorunsun = $true
      # Sonraki geri yükleme yarım kalmış açmaları siler; bu işaret dosyası varken bu klasör silinmez.
      try { [IO.File]::WriteAllText((Join-Path $geciciKok 'KORUNUYOR.txt'), $yedekAd, $utf8) } catch { }
    }
    $mesaj += (Dil-Metni ' Geri yüklenmek istenen yedek artık yok; içindeki dünya şurada saklandı: ' ' The backup you wanted to restore no longer exists; the world from it was saved here: ') + $saklanan
  }
  Kayit ((Dil-Metni 'HATA: ' 'ERROR: ') + $mesaj)
} finally {
  if ($geciciKok -and -not $geciciKorunsun -and (Test-Path -LiteralPath $geciciKok)) { Remove-Item -LiteralPath $geciciKok -Recurse -Force -ErrorAction SilentlyContinue }
  try {
    if ((Test-Path -LiteralPath $GeriYuklemeKlasor) -and @(Get-ChildItem -LiteralPath $GeriYuklemeKlasor -Force).Count -eq 0) { Remove-Item -LiteralPath $GeriYuklemeKlasor -Force }
  } catch { }
  try {
    $hepsi = @(Get-ChildItem -LiteralPath $Loglar -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'geri-yukleme_*.log' } | Sort-Object Name -Descending)
    if ($hepsi.Count -gt $GeriYuklemeLogSayisi) { $hepsi[$GeriYuklemeLogSayisi..($hepsi.Count - 1)] | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } }
  } catch { }
  if ($script:kayit) { try { $script:kayit.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}

if (-not $Panel) {
  Write-Host ''
  if ($tamam) { Write-Host $mesaj -ForegroundColor Green } else { Write-Host $mesaj -ForegroundColor Red }
}
[Console]::Out.WriteLine((Sonuc-Satiri $tamam $mesaj))
[Console]::Out.Flush()
if ($tamam) { exit 0 }
exit 1

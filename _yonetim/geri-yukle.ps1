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
  $satir = '[Geri yükleme ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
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

# yedek_2026-12-06_01-23-45.zip -> "06.12.2026 01:23"
function Yedek-Tarihi([string]$ad) {
  if ($ad -match '^yedek_(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})-(\d{2})\.zip$') {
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
  [Console]::Out.WriteLine((Sonuc-Satiri $false 'Başka bir geri yükleme sürüyor; bitmesini bekleyin.'))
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
  Kayit ('İstek: yedek "' + $Yedek + '", dünya "' + $Dunya + '".')

  # 1. Sunucu ve güncelleme kapalı olmalı (bakım kilidi alındıktan sonra bakılır).
  if (Host-Calisiyor) { Dur 'Sunucu çalışıyor. Geri yüklemek için önce sunucuyu kapatın.' }
  if (Guncelleme-Suruyor) { Dur 'Sunucu güncelleniyor. Güncelleme bitince yeniden deneyin.' }
  if ((Sunucu-Surecleri).Count -gt 0) { Dur 'Sunucu (bedrock_server.exe) çalışıyor. Geri yüklemek için önce sunucuyu kapatın.' }

  # 2. Girdiler.
  if ([string]::IsNullOrWhiteSpace($Yedek)) { Dur 'Yedek dosyası belirtilmedi.' }
  try {
    $yedekYol = $Yedek.Trim()
    if (-not [IO.Path]::IsPathRooted($yedekYol)) { $yedekYol = [IO.Path]::Combine($Yedekler, $yedekYol) }
    $yedekYol = [IO.Path]::GetFullPath($yedekYol)
  } catch { Dur 'Geçersiz yedek dosyası yolu.' }
  $yedekAd = [IO.Path]::GetFileName($yedekYol)
  $yedekKlasor = [IO.Path]::GetDirectoryName($yedekYol)
  $yedeklerTam = [IO.Path]::GetFullPath($Yedekler).TrimEnd('\')
  if (-not $yedekKlasor -or -not [string]::Equals($yedekKlasor.TrimEnd('\'), $yedeklerTam, [StringComparison]::OrdinalIgnoreCase) -or $yedekAd -notmatch '^yedek_[0-9_-]+\.zip$') {
    Dur 'Geçersiz yedek dosyası: yalnızca yedekler klasöründeki yedek_....zip dosyaları geri yüklenebilir.'
  }
  if (-not (Test-Path -LiteralPath $yedekYol -PathType Leaf)) { Dur ('Yedek dosyası bulunamadı: ' + $yedekAd) }
  if (-not (Gecerli-Dunya-Adi $Dunya)) { Dur 'Geçersiz dünya adı.' }
  if (($Mod -and @('survival', 'creative', 'adventure') -cnotcontains $Mod) -or ($Zorluk -and @('peaceful', 'easy', 'normal', 'hard') -cnotcontains $Zorluk)) {
    Dur 'Geçersiz oyun modu ya da zorluk.'
  }
  if (-not (Test-Path -LiteralPath $Ayarlar -PathType Leaf)) { Dur 'server.properties bulunamadı; kurulum eksik görünüyor. Geri yükleme yapılmadı.' }

  # 3. Yalnızca bu dünyayı geçici klasöre aç. Güvenlik yedeğinden ÖNCE yapılır: yedek sayısı sınırı yüzünden
  #    güvenlik yedeği, geri yüklenen (en eski) yedeği silebilir.
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  if (Test-Path -LiteralPath $GeriYuklemeKlasor) {
    foreach ($k in @(Get-ChildItem -LiteralPath $GeriYuklemeKlasor -Directory -Force)) {
      # Yarım kalmış açma silinir; içindeki dünya tek kopya olduğu için korunan (KORUNUYOR.txt) klasör silinmez.
      if ($k.Name -match '^[0-9a-f]{32}$' -and -not (Test-Path -LiteralPath (Join-Path $k.FullName 'KORUNUYOR.txt'))) {
        Remove-Item -LiteralPath $k.FullName -Recurse -Force -ErrorAction SilentlyContinue
        Kayit ('Yarım kalmış bir geri yüklemeden kalan geçici klasör silindi: ' + $k.FullName)
      }
      else { Kayit ('UYARI: önceki bir geri yüklemeden kalan klasör var (silinmedi): ' + $k.FullName) }
    }
  }
  $geciciKok = Join-Path $GeriYuklemeKlasor ([Guid]::NewGuid().ToString('N'))
  $geciciDunya = Join-Path $geciciKok $Dunya
  [void][IO.Directory]::CreateDirectory($geciciDunya)
  $geciciTam = [IO.Path]::GetFullPath($geciciDunya).TrimEnd('\') + '\'
  $onEk = 'worlds/' + $Dunya + '/'
  $dosyaSayisi = 0
  Kayit ('Yedek açılıyor: ' + $yedekAd)
  $zip = $null
  try { $zip = [IO.Compression.ZipFile]::OpenRead($yedekYol) } catch { Dur ('Yedek dosyası açılamadı (bozuk olabilir): ' + (Hata-Metni $_)) }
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
        Dur ('Yedekte güvenli olmayan bir dosya yolu var ("' + $g.FullName + '"); geri yükleme yapılmadı.')
      }
      if ($ad.EndsWith('/', [StringComparison]::Ordinal)) { [void][IO.Directory]::CreateDirectory($hedef); continue }
      [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($hedef))
      [IO.Compression.ZipFileExtensions]::ExtractToFile($g, $hedef, $false)
      $dosyaSayisi++
    }
  } catch [System.ApplicationException] { throw }
  catch { Dur ('Yedek açılamadı: ' + (Hata-Metni $_)) }
  finally { $zip.Dispose() }
  if ($dosyaSayisi -eq 0) { Dur ('Yedekte "' + $Dunya + '" adlı dünya yok.') }
  if (-not (Test-Path -LiteralPath (Join-Path $geciciDunya 'level.dat') -PathType Leaf)) { Dur ('Yedekteki "' + $Dunya + '" dünyasında level.dat yok; geri yükleme yapılmadı.') }
  Kayit ('Yedekten ' + $dosyaSayisi + ' dosya açıldı.')

  # 4. Şimdiki halin güvenlik yedeği (normal yedek; yedek sayısı sınırı uygulanır).
  Kayit 'Dünyaların şimdiki hali yedekleniyor (güvenlik yedeği)...'
  $y = $null
  # Geri yüklenen yedek sınır yüzünden silinmez (geri yükleme yarıda kalırsa dünya yine o yedekte durur).
  try { $y = Yedek-Al -Koru $yedekAd } catch { Dur ('Güvenlik yedeği alınamadı: ' + (Hata-Metni $_) + ' Hiçbir şey değiştirilmedi.') }
  $script:guvenlikYedegi = [IO.Path]::GetFileName($y.Yol)
  Kayit ('Güvenlik yedeği alındı: ' + $script:guvenlikYedegi + ' (' + $y.MB + ' MB).')
  foreach ($s in @($y.Silinen)) { Kayit ('Eski yedek silindi: ' + $s) }
  if ($y.Korunan) { Kayit ('Geri yüklenen yedek, yedek sayısı sınırına rağmen silinmedi: ' + $y.Korunan) }
  $kaynakSilindi = @($y.Silinen) -contains $yedekAd

  # 5. Dünya klasörünü değiştir (aynı diskte taşıma: hızlı ve bölünmez). Olmazsa eski klasör yerine konur.
  if ((Sunucu-Surecleri).Count -gt 0) { Dur 'Sunucu (bedrock_server.exe) bu sırada başlatılmış; geri yükleme yapılmadı.' }
  $dunyalarKlasor = Join-Path $Kok 'worlds'
  [void][IO.Directory]::CreateDirectory($dunyalarKlasor)
  $hedefDunya = Join-Path $dunyalarKlasor $Dunya
  if (Test-Path -LiteralPath $hedefDunya) {
    $yol = Join-Path $GeriYuklemeKlasor ('onceki-' + $Dunya + '-' + $Zaman)
    try { [IO.Directory]::Move($hedefDunya, $yol) }
    catch { Dur ('Dünya klasörü taşınamadı (içindeki bir dosya kullanılıyor olabilir): ' + (Hata-Metni $_) + ' Dünya eski haliyle bırakıldı.') }
    $oncekiKlasor = $yol
    Kayit ('Dünyanın şimdiki hali geçici olarak taşındı: ' + $oncekiKlasor)
  }
  try { [IO.Directory]::Move($geciciDunya, $hedefDunya) }
  catch {
    $neden = Hata-Metni $_
    if ($oncekiKlasor) {
      try { [IO.Directory]::Move($oncekiKlasor, $hedefDunya); $oncekiKlasor = $null }
      catch { Dur ('Dünya yerine konamadı (' + $neden + ') ve eski klasör geri taşınamadı. Dünyanın eski hali şurada: ' + $oncekiKlasor + ' (güvenlik yedeğinde de var).') }
    }
    Dur ('Dünya yerine konamadı: ' + $neden + ' Dünya eski haliyle bırakıldı.')
  }
  Kayit ('Yedekteki dünya yerine kondu: ' + $hedefDunya)

  # 6. Bu dünyayı seç: server.properties'te level-name (ve verildiyse gamemode / difficulty) tek seferde değişir.
  try {
    $degis = [ordered]@{ 'level-name' = $Dunya }
    if ($Mod) { $degis['gamemode'] = $Mod }
    if ($Zorluk) { $degis['difficulty'] = $Zorluk }
    $farkli = @($degis.Keys | Where-Object { (Ayar-Oku $_) -cne $degis[$_] })
    if ($farkli.Count -eq 0) { Kayit 'Bu dünya ve ayarları zaten seçili; server.properties değişmedi.' }
    else { Ayar-Yaz $degis; Kayit ('server.properties: ' + (($farkli | ForEach-Object { $_ + '=' + $degis[$_] }) -join ', ')) }
  } catch {
    $neden = Hata-Metni $_
    $geriAlindi = $false
    try {
      [IO.Directory]::Move($hedefDunya, $geciciDunya)
      if ($oncekiKlasor) { [IO.Directory]::Move($oncekiKlasor, $hedefDunya); $oncekiKlasor = $null }
      $geriAlindi = $true
    } catch { }
    if ($geriAlindi) { Dur ('server.properties güncellenemedi: ' + $neden + ' Dünya eski haliyle bırakıldı.') }
    $ek = ''
    if ($oncekiKlasor) { $ek = ' Dünyanın eski hali şurada: ' + $oncekiKlasor + '.' }
    Dur ('server.properties güncellenemedi (' + $neden + ') ve değişiklik geri alınamadı.' + $ek + ' Güvenlik yedeği: ' + $script:guvenlikYedegi + '.')
  }

  # 7. Geçici klasörler (eski hal güvenlik yedeğinde duruyor).
  $tamam = $true
  if ($oncekiKlasor) {
    try { Remove-Item -LiteralPath $oncekiKlasor -Recurse -Force; Kayit 'Dünyanın eski hali silindi (güvenlik yedeğinde duruyor).' }
    catch { Kayit ('UYARI: dünyanın eski hali silinemedi: ' + $oncekiKlasor + ' (' + (Hata-Metni $_) + ')') }
    $oncekiKlasor = $null
  }
  $mesaj = '"' + $Dunya + '" dünyası ' + (Yedek-Tarihi $yedekAd) + ' tarihli yedekten geri yüklendi; sunucu başlatıldığında bu dünya açılır. Dünyanın önceki hali güvenlik yedeğinde: ' + $script:guvenlikYedegi + '.'
  if ($kaynakSilindi) { $mesaj += ' Not: geri yüklenen yedek en eskisiydi; yedek sayısı sınırı (' + $YedekSayisi + ') yüzünden listeden silindi.' }
  Kayit $mesaj
} catch {
  $tamam = $false
  if ($_.Exception -is [System.ApplicationException]) { $mesaj = $_.Exception.Message }
  else { $mesaj = 'Geri yükleme beklenmedik bir hatayla durdu: ' + (Hata-Metni $_) }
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
    $mesaj += ' Geri yüklenmek istenen yedek artık yok; içindeki dünya şurada saklandı: ' + $saklanan
  }
  Kayit ('HATA: ' + $mesaj)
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

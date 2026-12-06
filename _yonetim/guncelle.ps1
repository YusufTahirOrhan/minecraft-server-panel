# Bedrock sunucusunu Microsoft'un yayımladığı en son kararlı sürüme günceller.
# Panelin Sürüm kartından başlatılır; elle de çalıştırılabilir:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<kurulum klasörü>\_yonetim\guncelle.ps1"
# Korunanlar: worlds\ (dünyalar), server.properties, allowlist.json, permissions.json.
# Güncellemeden önce yedek alınır. Eski sürümün dosyaları _yonetim\guncelleme\eski-<sürüm>\
# klasörüne taşınır (yalnızca bir önceki sürüm saklanır). Bir adım başarısız olursa değişiklik geri alınır.
# -IlkKurulum: bedrock_server.exe henüz yokken sunucuyu indirip kurar (kurulum programı çağırır). Sürüm
# karşılaştırması, yedek ve eski-<sürüm> klasörü yoktur; ilerleme konsola yazılır. Klasörde pakettekilerle aynı
# adlı öğeler varsa silinmez, _yonetim\guncelleme\kurulum-oncesi_<zaman>\ klasörüne taşınır.
# Yedekten geri yükleme (geri-yukle.ps1) sürerken çalışmaz.
param(
  [switch]$Panel,       # panelden başlatıldı (pencere yok)
  [switch]$AyniSurum,   # sürüm aynı olsa bile yeniden kur (deneme amaçlı)
  [switch]$IlkKurulum   # ilk kurulum: bedrock_server.exe yokken sunucuyu indirip kurar
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'ortak.ps1')

$GuncellemeDosya = Join-Path $Yonetim 'guncelleme.json'
$Calisma     = Join-Path $Yonetim 'guncelleme'
$Korunan     = @('server.properties', 'allowlist.json', 'permissions.json')   # varsa dokunulmaz
$Atlanan     = @('worlds')
$SurumAdresi = 'https://net-secondary.web.minecraft-services.net/api/v1.0/download/links'
$Kimlik      = 'SunucuPaneli/1.0'
$utf8        = New-Object Text.UTF8Encoding($false)
$Islem       = Dil-Metni 'güncelleme' 'the update'
if ($IlkKurulum) { $Islem = Dil-Metni 'kurulum' 'the installation' }

$bilgi = [ordered]@{
  Durum     = 'calisiyor'   # calisiyor | bitti | guncel | hata
  Pid       = $PID
  Asama     = (Dil-Metni 'Hazırlanıyor' 'Preparing')
  Yuzde     = 0
  Mesaj     = $null
  Eski      = $null
  Yeni      = $null
  Baslangic = (Get-Date).ToString('s')
  Bitis     = $null
}
$script:sonYazma = [datetime]::MinValue
$script:kayit = $null

function Kayit([string]$m) {
  $etiket = Dil-Metni 'Güncelleme' 'Update'
  if ($IlkKurulum) { $etiket = Dil-Metni 'Kurulum' 'Install' }
  $satir = '[' + $etiket + ' ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
  if ($script:kayit) { try { $script:kayit.WriteLine($satir) } catch { } }
  if (-not $Panel) { Write-Host $satir }
}

# İlerleme bilgisi panel için guncelleme.json'a yazılır (en sık 400 ms'de bir).
function Bilgi-Yaz([switch]$Hemen) {
  if (-not $Hemen -and ((Get-Date) - $script:sonYazma).TotalMilliseconds -lt 400) { return }
  $script:sonYazma = Get-Date
  $gecici = $GuncellemeDosya + '.tmp'
  try {
    [IO.File]::WriteAllText($gecici, ($bilgi | ConvertTo-Json), $utf8)
    for ($i = 0; $i -lt 10; $i++) {
      try { Move-Item -LiteralPath $gecici -Destination $GuncellemeDosya -Force -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 50 }
    }
  } catch { }
}

function Asama([string]$ad, [double]$yuzde) {
  $bilgi.Asama = $ad
  $bilgi.Yuzde = $yuzde
  Bilgi-Yaz -Hemen
  Kayit $ad
}

function Indir([string]$url, [string]$hedef) {
  $kimlikler = @($Kimlik, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)')
  for ($k = 0; $k -lt $kimlikler.Count; $k++) {
    $istek = [Net.HttpWebRequest]::Create($url)
    $istek.UserAgent = $kimlikler[$k]
    $istek.Timeout = 30000
    $istek.ReadWriteTimeout = 60000
    try { $yanit = $istek.GetResponse() }
    catch [Net.WebException] {
      $kod = 0
      if ($_.Exception.Response) { $kod = [int]$_.Exception.Response.StatusCode }
      if ($kod -eq 403 -and $k -eq 0) { Kayit (Dil-Metni 'İndirme sunucusu isteği reddetti (403); farklı istemci kimliğiyle yeniden deneniyor.' 'The download server refused the request (403); retrying with a different client identity.'); continue }
      throw
    }
    try {
      $toplam = $yanit.ContentLength
      $giris = $yanit.GetResponseStream()
      $cikis = New-Object IO.FileStream($hedef, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try {
        $tampon = New-Object byte[] 262144
        $alinan = 0L
        $sonOnluk = 0
        while (($n = $giris.Read($tampon, 0, $tampon.Length)) -gt 0) {
          $cikis.Write($tampon, 0, $n)
          $alinan += $n
          if ($toplam -gt 0) {
            $bilgi.Yuzde = [math]::Round(3 + 77 * $alinan / $toplam, 1)
            $bilgi.Asama = (Dil-Metni 'İndiriliyor ({0:N0} / {1:N0} MB)' 'Downloading ({0:N0} / {1:N0} MB)') -f ($alinan / 1MB), ($toplam / 1MB)
            $onluk = [math]::Floor(10 * $alinan / $toplam)
            if (-not $Panel -and $onluk -gt $sonOnluk) { $sonOnluk = $onluk; Write-Host ('  %' + (10 * $onluk)) }
          } else {
            $bilgi.Asama = (Dil-Metni 'İndiriliyor ({0:N0} MB)' 'Downloading ({0:N0} MB)') -f ($alinan / 1MB)
          }
          Bilgi-Yaz
        }
      } finally { $cikis.Dispose(); $giris.Dispose() }
      if ($toplam -gt 0 -and $alinan -ne $toplam) { throw ((Dil-Metni 'İndirme yarıda kesildi ({0:N0} / {1:N0} bayt).' 'The download was cut off ({0:N0} / {1:N0} bytes).') -f $alinan, $toplam) }
      Kayit ((Dil-Metni 'İndirildi: {0:N1} MB' 'Downloaded: {0:N1} MB') -f ($alinan / 1MB))
      return
    } finally { $yanit.Dispose() }
  }
}

# Taşınan öğeleri ters sırayla eski yerlerine koyar. Hepsi geri alındıysa $true döner.
function Geri-Al($tasinan, [string]$eskiKlasor, [string]$yeniKlasor) {
  $tamam = $true
  for ($i = $tasinan.Count - 1; $i -ge 0; $i--) {
    $t = $tasinan[$i]
    $hedef = Join-Path $Kok $t.Ad
    try {
      if (Test-Path -LiteralPath $hedef) { Move-Item -LiteralPath $hedef -Destination (Join-Path $yeniKlasor $t.Ad) }
      if ($t.Eski) { Move-Item -LiteralPath (Join-Path $eskiKlasor $t.Ad) -Destination $hedef }
    } catch {
      $tamam = $false
      Kayit ((Dil-Metni 'HATA: geri alınamadı: ' 'ERROR: could not undo: ') + $t.Ad + ' (' + $_.Exception.Message + ')')
    }
  }
  return $tamam
}

$olusturuldu = $false
$mutex = New-Object System.Threading.Mutex($true, $GuncellemeMutexAdi, [ref]$olusturuldu)
if (-not $olusturuldu) {
  $mutex.Dispose()
  if (-not $Panel) { Write-Host (Dil-Metni 'Güncelleme zaten sürüyor.' 'An update is already running.') }
  exit 1
}

$cikisKodu = 0
$parca = $null
$yeniKlasor = $null
try {
  Klasorleri-Hazirla
  New-Item -ItemType Directory -Path $Calisma -Force | Out-Null
  $logYol = Join-Path $Loglar ('guncelleme_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log')
  $script:kayit = New-Object IO.StreamWriter($logYol, $true, $utf8)
  $script:kayit.AutoFlush = $true
  Bilgi-Yaz -Hemen

  if (Bakim-Suruyor) { throw (Dil-Metni 'Yedekten geri yükleme sürüyor. Geri yükleme bitince yeniden deneyin.' 'A backup is being restored. Try again when the restore finishes.') }
  if ($IlkKurulum) {
    if (Test-Path -LiteralPath $SunucuExe) { throw ((Dil-Metni 'Sunucu zaten kurulu ({0}). Güncellemek için guncelle.ps1''yi -IlkKurulum olmadan çalıştırın.' 'The server is already installed ({0}). To update it, run guncelle.ps1 without -IlkKurulum.') -f $SunucuExe) }
    $kurulu = $null
    Kayit ((Dil-Metni 'Minecraft sunucusu şu klasöre kurulacak: ' 'The Minecraft server will be installed in: ') + $Kok)
  } else {
    if ((Host-Calisiyor) -or (Sunucu-Surecleri).Count -gt 0) { throw (Dil-Metni 'Sunucu çalışıyor. Güncellemek için önce sunucuyu kapatın.' 'The server is running. Stop the server before updating.') }
    if (-not (Test-Path -LiteralPath $SunucuExe)) { throw ((Dil-Metni 'Sunucu programı bulunamadı: {0}. Sunucu kurulu değil; Kurulum.cmd ile kurun.' 'Server program not found: {0}. The server is not installed; install it with Kurulum.cmd.') -f $SunucuExe) }
    $kurulu = (Get-Item -LiteralPath $SunucuExe).VersionInfo.FileVersion
  }
  $bilgi.Eski = $kurulu

  Asama (Dil-Metni 'En son sürüm öğreniliyor' 'Checking for the latest version') 1
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
  $liste = Invoke-RestMethod -Uri $SurumAdresi -UserAgent $Kimlik -TimeoutSec 30
  $adres = @($liste.result.links | Where-Object { $_.downloadType -eq 'serverBedrockWindows' } | ForEach-Object { [string]$_.downloadUrl })[0]
  if (-not $adres) { throw (Dil-Metni 'Windows sunucusunun indirme adresi bulunamadı.' 'Could not find the download address of the Windows server.') }
  $u = [Uri]$adres
  if ($u.Scheme -ne 'https' -or $u.Host -ne 'www.minecraft.net') { throw ((Dil-Metni 'Beklenmeyen indirme adresi: ' 'Unexpected download address: ') + $adres) }
  $m = [regex]::Match($u.AbsolutePath, '/bedrock-server-(\d+(?:\.\d+){1,3})\.zip$')
  if (-not $m.Success) { throw ((Dil-Metni 'İndirme adresinden sürüm okunamadı: ' 'Could not read the version from the download address: ') + $adres) }
  $hedefSurum = $m.Groups[1].Value
  $bilgi.Yeni = $hedefSurum
  if ($IlkKurulum) { Kayit ((Dil-Metni 'En son sürüm: ' 'Latest version: ') + $hedefSurum) }
  else { Kayit ((Dil-Metni 'Kurulu sürüm: {0}, en son sürüm: {1}' 'Installed version: {0}, latest version: {1}') -f $kurulu, $hedefSurum) }

  if (-not $IlkKurulum -and -not $AyniSurum -and [Version]$hedefSurum -le [Version]$kurulu) {
    $bilgi.Durum = 'guncel'
    $bilgi.Asama = Dil-Metni 'Güncel' 'Up to date'
    $bilgi.Yuzde = 100
    $bilgi.Mesaj = (Dil-Metni 'Sunucu zaten en son sürümde ({0}).' 'The server is already on the latest version ({0}).') -f $kurulu
    Kayit $bilgi.Mesaj
    return
  }

  $zip = Join-Path $Calisma ('bedrock-server-' + $hedefSurum + '.zip')
  $parca = $zip + '.part'
  Remove-Item -LiteralPath $zip, $parca -Force -ErrorAction SilentlyContinue
  Asama (Dil-Metni 'İndiriliyor' 'Downloading') 3
  Indir $adres $parca
  Move-Item -LiteralPath $parca -Destination $zip
  $parca = $zip

  Asama (Dil-Metni 'Dosyalar açılıyor' 'Extracting files') 81
  $yeniKlasor = Join-Path $Calisma ('yeni-' + $hedefSurum)
  if (Test-Path -LiteralPath $yeniKlasor) { Remove-Item -LiteralPath $yeniKlasor -Recurse -Force }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::ExtractToDirectory($zip, $yeniKlasor)
  Remove-Item -LiteralPath $zip -Force
  $parca = $null

  Asama (Dil-Metni 'Microsoft imzası doğrulanıyor' 'Verifying the Microsoft signature') 88
  $yeniExe = Join-Path $yeniKlasor 'bedrock_server.exe'
  if (-not (Test-Path -LiteralPath $yeniExe)) { throw (Dil-Metni 'İndirilen pakette bedrock_server.exe bulunamadı.' 'bedrock_server.exe was not found in the downloaded package.') }
  $imza = Get-AuthenticodeSignature -LiteralPath $yeniExe
  if ($imza.Status -ne 'Valid' -or -not $imza.SignerCertificate -or $imza.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') {
    throw ((Dil-Metni 'bedrock_server.exe imzası doğrulanamadı ({0}); {1} yapılmadı.' 'Could not verify the bedrock_server.exe signature ({0}); {1} was not done.') -f $imza.Status, $Islem)
  }
  $paketSurum = (Get-Item -LiteralPath $yeniExe).VersionInfo.FileVersion
  if ([Version]$paketSurum -ne [Version]$hedefSurum) { throw ((Dil-Metni 'Paketteki sürüm ({0}) beklenenle ({1}) uyuşmuyor; {2} yapılmadı.' 'The version in the package ({0}) does not match the expected one ({1}); {2} was not done.') -f $paketSurum, $hedefSurum, $Islem) }
  Kayit ((Dil-Metni 'İmza geçerli: {0}. Paket sürümü {1}.' 'Signature valid: {0}. Package version {1}.') -f $imza.SignerCertificate.Subject, $paketSurum)

  if ($IlkKurulum) {
    if ((Sunucu-Surecleri).Count -gt 0 -or (Test-Path -LiteralPath $SunucuExe)) { throw (Dil-Metni 'Bu sırada klasöre başka bir sunucu kurulmuş; kurulum yapılmadı.' 'Another server was installed in the folder in the meantime; nothing was installed.') }
    Asama (Dil-Metni 'Sunucu dosyaları yerleştiriliyor' 'Placing the server files') 96
    # Yalnızca klasörde aynı adlı bir öğe varsa oluşturulur (silmek yerine taşınır).
    $eskiKlasor = Join-Path $Calisma ('kurulum-oncesi_' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  } else {
    if ((Host-Calisiyor) -or (Sunucu-Surecleri).Count -gt 0) { throw (Dil-Metni 'Sunucu bu sırada başlatılmış; güncelleme yapılmadı.' 'The server was started in the meantime; the update was not done.') }
    Asama (Dil-Metni 'Yedek alınıyor' 'Making a backup') 90
    $y = Yedek-Al
    Kayit ((Dil-Metni 'Yedek alındı: {0} ({1} MB).' 'Backup saved: {0} ({1} MB).') -f $y.Yol, $y.MB)

    Asama (Dil-Metni 'Sunucu dosyaları değiştiriliyor' 'Replacing the server files') 96
    $eskiKlasor = Join-Path $Calisma ('eski-' + $kurulu)
    if (Test-Path -LiteralPath $eskiKlasor) { $eskiKlasor += '_' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
    New-Item -ItemType Directory -Path $eskiKlasor | Out-Null
  }
  $tasinan = New-Object System.Collections.Generic.List[object]
  try {
    foreach ($o in @(Get-ChildItem -LiteralPath $yeniKlasor -Force)) {
      if ($Atlanan -contains $o.Name) { continue }
      $hedef = Join-Path $Kok $o.Name
      $varMi = Test-Path -LiteralPath $hedef
      if ($varMi -and $Korunan -contains $o.Name) { continue }
      if ($varMi) {
        if (-not (Test-Path -LiteralPath $eskiKlasor)) { New-Item -ItemType Directory -Path $eskiKlasor | Out-Null }
        Move-Item -LiteralPath $hedef -Destination (Join-Path $eskiKlasor $o.Name)
      }
      $tasinan.Add([pscustomobject]@{ Ad = $o.Name; Eski = $varMi })
      Move-Item -LiteralPath $o.FullName -Destination $hedef
    }
    $yeniKurulu = (Get-Item -LiteralPath $SunucuExe).VersionInfo.FileVersion
    if ([Version]$yeniKurulu -ne [Version]$paketSurum) { throw ((Dil-Metni 'kurulumdan sonra sürüm {0} görünüyor (beklenen {1})' 'after installing, the version shows as {0} (expected {1})') -f $yeniKurulu, $paketSurum) }
  } catch {
    $neden = $_.Exception.Message
    Kayit ((Dil-Metni 'HATA: dosyalar değiştirilemedi: {0} Değişiklikler geri alınıyor.' 'ERROR: could not replace the files: {0} Undoing the changes.') -f $neden)
    if (Geri-Al $tasinan $eskiKlasor $yeniKlasor) {
      if ((Test-Path -LiteralPath $eskiKlasor) -and @(Get-ChildItem -LiteralPath $eskiKlasor -Force).Count -eq 0) { Remove-Item -LiteralPath $eskiKlasor -Force }
      if ($IlkKurulum) { throw ((Dil-Metni 'Sunucu dosyaları yerleştirilemedi ({0}). Klasör kurulum öncesindeki haline döndürüldü.' 'Could not place the server files ({0}). The folder was returned to how it was before the installation.') -f $neden) }
      throw ((Dil-Metni 'Dosyalar değiştirilemedi ({0}). Eski sürüm yerinde bırakıldı; sunucu eskisi gibi çalışır.' 'Could not replace the files ({0}). The old version was left in place; the server works as before.') -f $neden)
    }
    if ($IlkKurulum) {
      $ek = ''
      if (Test-Path -LiteralPath $eskiKlasor) { $ek = (Dil-Metni ' Klasörde önceden bulunan öğeler şurada: ' ' The items that were already in the folder are here: ') + $eskiKlasor }
      throw (((Dil-Metni 'Sunucu dosyaları yerleştirilemedi ({0}) ve geri alma tamamlanamadı.' 'Could not place the server files ({0}), and undoing could not be completed.') -f $neden) + $ek)
    }
    throw ((Dil-Metni 'Dosyalar değiştirilemedi ({0}) ve geri alma tamamlanamadı. Eski dosyalar şurada: {1}' 'Could not replace the files ({0}), and undoing could not be completed. The old files are here: {1}') -f $neden, $eskiKlasor)
  }
  # Sunucu klasörüne sonradan eklenen paketler (behavior_packs / resource_packs alt klasörleri) ve config içindekiler
  # yeni sürüme geri taşınır: eski-<sürüm> bir sonraki güncellemede silinir. Yalnızca yeni pakette olmayanlar; Mojang'ın
  # artık göndermediği kendi paketleri taşınmaz. Dünyalara eklenen paketlere (worlds\<dünya>\...) hiç dokunulmaz.
  $ozelTasinan = New-Object System.Collections.Generic.List[string]
  if (-not $IlkKurulum) {
    foreach ($k in 'behavior_packs', 'resource_packs', 'config') {
      $eskiAlt = Join-Path $eskiKlasor $k
      $yeniAlt = Join-Path $Kok $k
      if (-not (Test-Path -LiteralPath $eskiAlt -PathType Container) -or -not (Test-Path -LiteralPath $yeniAlt -PathType Container)) { continue }
      foreach ($c in @(Get-ChildItem -LiteralPath $eskiAlt -Force)) {
        if (Test-Path -LiteralPath (Join-Path $yeniAlt $c.Name)) { continue }   # yeni paketle geldi
        # Yalnızca Mojang'ın kendi klasör adları (büyük/küçük harf duyarlı, tam ad); kullanıcının 'Vanilla Plus' gibi paketleri taşınır.
        if ($k -ne 'config' -and $c.Name -cmatch '^((vanilla|chemistry)(_\d+(\.\d+)*)?|vanilla_base|editor|server_(editor_library|library|ui_library)|experimental_[a-z0-9_]+)$') {
          Kayit ((Dil-Metni 'Bilgi: {0} (Mojang paketi) yeni sürümde yok; taşınmadı, eski sürüm klasöründe: {1}' 'Info: {0} (Mojang pack) is not in the new version; it was not moved and is in the old version folder: {1}') -f ($k + '\' + $c.Name), $eskiKlasor)
          continue
        }
        try { Move-Item -LiteralPath $c.FullName -Destination (Join-Path $yeniAlt $c.Name); $ozelTasinan.Add($k + '\' + $c.Name) }
        catch { Kayit (((Dil-Metni 'UYARI: {0} yeni sürüme taşınamadı; eski sürüm klasöründe duruyor: ' 'WARNING: {0} could not be moved to the new version; it stays in the old version folder: ') -f ($k + '\' + $c.Name)) + $_.Exception.Message) }
      }
    }
    if ($ozelTasinan.Count -gt 0) { Kayit ((Dil-Metni 'Sunucu klasörüne eklenmiş öğeler yeni sürüme taşındı: ' 'Items added to the server folder were moved to the new version: ') + ($ozelTasinan -join ', ')) }
    $eskiIzin = Join-Path $eskiKlasor 'config\default\permissions.json'
    $yeniIzin = Join-Path $Kok 'config\default\permissions.json'
    try {
      if ((Test-Path -LiteralPath $eskiIzin -PathType Leaf) -and (Test-Path -LiteralPath $yeniIzin -PathType Leaf) -and
          [IO.File]::ReadAllText($eskiIzin) -cne [IO.File]::ReadAllText($yeniIzin)) {
        Kayit ((Dil-Metni 'UYARI: config\default\permissions.json yeni sürümünkiyle değişti; modül izinlerini elle değiştirdiyseniz yeniden uygulayın (eskisi: {0}).' 'WARNING: config\default\permissions.json was replaced by the new version''s; if you changed module permissions by hand, apply them again (old file: {0}).') -f $eskiIzin)
      }
    } catch { }
  }
  if (-not $IlkKurulum) { Kayit ((Dil-Metni 'Eski sürümün dosyaları saklandı: ' 'The old version''s files were kept in: ') + $eskiKlasor) }
  elseif (Test-Path -LiteralPath $eskiKlasor) { Kayit ((Dil-Metni 'Klasörde paketle aynı adlı öğeler vardı; silinmedi, şuraya taşındı: ' 'The folder had items with the same names as the package; they were not deleted but moved to: ') + $eskiKlasor) }

  Remove-Item -LiteralPath $yeniKlasor -Recurse -Force -ErrorAction SilentlyContinue
  $yeniKlasor = $null
  if (-not $IlkKurulum) {
    foreach ($d in @(Get-ChildItem -LiteralPath $Calisma -Directory | Where-Object { $_.Name -like 'eski-*' -and $_.FullName -ne $eskiKlasor })) {
      Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
      Kayit ((Dil-Metni 'Daha eski sürümün dosyaları silindi: ' 'Deleted the files of an older version: ') + $d.Name)
    }
  }

  $bilgi.Durum = 'bitti'
  $bilgi.Asama = Dil-Metni 'Tamamlandı' 'Done'
  $bilgi.Yuzde = 100
  $bilgi.Yeni = $yeniKurulu
  if ($IlkKurulum) { $bilgi.Mesaj = (Dil-Metni 'Minecraft sunucusu ({0}) kuruldu.' 'The Minecraft server ({0}) was installed.') -f $yeniKurulu }
  else {
    $bilgi.Mesaj = (Dil-Metni 'Sunucu {0} sürümünden {1} sürümüne güncellendi.' 'The server was updated from version {0} to {1}.') -f $kurulu, $yeniKurulu
    if ($ozelTasinan.Count -gt 0) { $bilgi.Mesaj += (Dil-Metni ' Sunucu klasörüne eklenmiş paketler korundu: ' ' Packs added to the server folder were kept: ') + ($ozelTasinan -join ', ') + '.' }
  }
  Kayit $bilgi.Mesaj
} catch {
  $cikisKodu = 1
  $bilgi.Durum = 'hata'
  $bilgi.Mesaj = $_.Exception.Message
  Kayit ((Dil-Metni 'HATA: ' 'ERROR: ') + $_.Exception.Message)
} finally {
  if ($parca) { Remove-Item -LiteralPath $parca -Force -ErrorAction SilentlyContinue }
  if ($yeniKlasor -and (Test-Path -LiteralPath $yeniKlasor)) { Remove-Item -LiteralPath $yeniKlasor -Recurse -Force -ErrorAction SilentlyContinue }
  if ($bilgi.Durum -eq 'calisiyor') {
    $bilgi.Durum = 'hata'
    if ($IlkKurulum) { $bilgi.Mesaj = Dil-Metni 'Kurulum beklenmedik şekilde durdu.' 'The installation stopped unexpectedly.' } else { $bilgi.Mesaj = Dil-Metni 'Güncelleme beklenmedik şekilde durdu.' 'The update stopped unexpectedly.' }
  }
  $bilgi.Bitis = (Get-Date).ToString('s')
  Bilgi-Yaz -Hemen   # panel, kilit bırakılmadan önce son durumu görür
  if ($script:kayit) { try { $script:kayit.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $cikisKodu

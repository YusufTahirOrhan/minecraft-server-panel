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
$Islem       = 'güncelleme'
if ($IlkKurulum) { $Islem = 'kurulum' }

$bilgi = [ordered]@{
  Durum     = 'calisiyor'   # calisiyor | bitti | guncel | hata
  Pid       = $PID
  Asama     = 'Hazırlanıyor'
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
  $etiket = 'Güncelleme'
  if ($IlkKurulum) { $etiket = 'Kurulum' }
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
      if ($kod -eq 403 -and $k -eq 0) { Kayit 'İndirme sunucusu isteği reddetti (403); farklı istemci kimliğiyle yeniden deneniyor.'; continue }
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
            $bilgi.Asama = 'İndiriliyor ({0:N0} / {1:N0} MB)' -f ($alinan / 1MB), ($toplam / 1MB)
            $onluk = [math]::Floor(10 * $alinan / $toplam)
            if (-not $Panel -and $onluk -gt $sonOnluk) { $sonOnluk = $onluk; Write-Host ('  %' + (10 * $onluk)) }
          } else {
            $bilgi.Asama = 'İndiriliyor ({0:N0} MB)' -f ($alinan / 1MB)
          }
          Bilgi-Yaz
        }
      } finally { $cikis.Dispose(); $giris.Dispose() }
      if ($toplam -gt 0 -and $alinan -ne $toplam) { throw ('İndirme yarıda kesildi ({0:N0} / {1:N0} bayt).' -f $alinan, $toplam) }
      Kayit ('İndirildi: {0:N1} MB' -f ($alinan / 1MB))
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
      Kayit ('HATA: geri alınamadı: ' + $t.Ad + ' (' + $_.Exception.Message + ')')
    }
  }
  return $tamam
}

$olusturuldu = $false
$mutex = New-Object System.Threading.Mutex($true, $GuncellemeMutexAdi, [ref]$olusturuldu)
if (-not $olusturuldu) {
  $mutex.Dispose()
  if (-not $Panel) { Write-Host 'Güncelleme zaten sürüyor.' }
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

  if (Bakim-Suruyor) { throw 'Yedekten geri yükleme sürüyor. Geri yükleme bitince yeniden deneyin.' }
  if ($IlkKurulum) {
    if (Test-Path -LiteralPath $SunucuExe) { throw ('Sunucu zaten kurulu (' + $SunucuExe + '). Güncellemek için guncelle.ps1''yi -IlkKurulum olmadan çalıştırın.') }
    $kurulu = $null
    Kayit ('Minecraft sunucusu şu klasöre kurulacak: ' + $Kok)
  } else {
    if ((Host-Calisiyor) -or (Sunucu-Surecleri).Count -gt 0) { throw 'Sunucu çalışıyor. Güncellemek için önce sunucuyu kapatın.' }
    if (-not (Test-Path -LiteralPath $SunucuExe)) { throw ('Sunucu programı bulunamadı: ' + $SunucuExe + '. Sunucu kurulu değil; Kurulum.cmd ile kurun.') }
    $kurulu = (Get-Item -LiteralPath $SunucuExe).VersionInfo.FileVersion
  }
  $bilgi.Eski = $kurulu

  Asama 'En son sürüm öğreniliyor' 1
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
  $liste = Invoke-RestMethod -Uri $SurumAdresi -UserAgent $Kimlik -TimeoutSec 30
  $adres = @($liste.result.links | Where-Object { $_.downloadType -eq 'serverBedrockWindows' } | ForEach-Object { [string]$_.downloadUrl })[0]
  if (-not $adres) { throw 'Windows sunucusunun indirme adresi bulunamadı.' }
  $u = [Uri]$adres
  if ($u.Scheme -ne 'https' -or $u.Host -ne 'www.minecraft.net') { throw "Beklenmeyen indirme adresi: $adres" }
  $m = [regex]::Match($u.AbsolutePath, '/bedrock-server-(\d+(?:\.\d+){1,3})\.zip$')
  if (-not $m.Success) { throw "İndirme adresinden sürüm okunamadı: $adres" }
  $hedefSurum = $m.Groups[1].Value
  $bilgi.Yeni = $hedefSurum
  if ($IlkKurulum) { Kayit "En son sürüm: $hedefSurum" }
  else { Kayit "Kurulu sürüm: $kurulu, en son sürüm: $hedefSurum" }

  if (-not $IlkKurulum -and -not $AyniSurum -and [Version]$hedefSurum -le [Version]$kurulu) {
    $bilgi.Durum = 'guncel'
    $bilgi.Asama = 'Güncel'
    $bilgi.Yuzde = 100
    $bilgi.Mesaj = "Sunucu zaten en son sürümde ($kurulu)."
    Kayit $bilgi.Mesaj
    return
  }

  $zip = Join-Path $Calisma ('bedrock-server-' + $hedefSurum + '.zip')
  $parca = $zip + '.part'
  Remove-Item -LiteralPath $zip, $parca -Force -ErrorAction SilentlyContinue
  Asama 'İndiriliyor' 3
  Indir $adres $parca
  Move-Item -LiteralPath $parca -Destination $zip
  $parca = $zip

  Asama 'Dosyalar açılıyor' 81
  $yeniKlasor = Join-Path $Calisma ('yeni-' + $hedefSurum)
  if (Test-Path -LiteralPath $yeniKlasor) { Remove-Item -LiteralPath $yeniKlasor -Recurse -Force }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::ExtractToDirectory($zip, $yeniKlasor)
  Remove-Item -LiteralPath $zip -Force
  $parca = $null

  Asama 'Microsoft imzası doğrulanıyor' 88
  $yeniExe = Join-Path $yeniKlasor 'bedrock_server.exe'
  if (-not (Test-Path -LiteralPath $yeniExe)) { throw 'İndirilen pakette bedrock_server.exe bulunamadı.' }
  $imza = Get-AuthenticodeSignature -LiteralPath $yeniExe
  if ($imza.Status -ne 'Valid' -or -not $imza.SignerCertificate -or $imza.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') {
    throw ('bedrock_server.exe imzası doğrulanamadı (' + $imza.Status + '); ' + $Islem + ' yapılmadı.')
  }
  $paketSurum = (Get-Item -LiteralPath $yeniExe).VersionInfo.FileVersion
  if ([Version]$paketSurum -ne [Version]$hedefSurum) { throw "Paketteki sürüm ($paketSurum) beklenenle ($hedefSurum) uyuşmuyor; $Islem yapılmadı." }
  Kayit ('İmza geçerli: ' + $imza.SignerCertificate.Subject + '. Paket sürümü ' + $paketSurum + '.')

  if ($IlkKurulum) {
    if ((Sunucu-Surecleri).Count -gt 0 -or (Test-Path -LiteralPath $SunucuExe)) { throw 'Bu sırada klasöre başka bir sunucu kurulmuş; kurulum yapılmadı.' }
    Asama 'Sunucu dosyaları yerleştiriliyor' 96
    # Yalnızca klasörde aynı adlı bir öğe varsa oluşturulur (silmek yerine taşınır).
    $eskiKlasor = Join-Path $Calisma ('kurulum-oncesi_' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  } else {
    if ((Host-Calisiyor) -or (Sunucu-Surecleri).Count -gt 0) { throw 'Sunucu bu sırada başlatılmış; güncelleme yapılmadı.' }
    Asama 'Yedek alınıyor' 90
    $y = Yedek-Al
    Kayit ('Yedek alındı: ' + $y.Yol + ' (' + $y.MB + ' MB).')

    Asama 'Sunucu dosyaları değiştiriliyor' 96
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
    if ([Version]$yeniKurulu -ne [Version]$paketSurum) { throw "kurulumdan sonra sürüm $yeniKurulu görünüyor (beklenen $paketSurum)" }
  } catch {
    $neden = $_.Exception.Message
    Kayit ('HATA: dosyalar değiştirilemedi: ' + $neden + ' Değişiklikler geri alınıyor.')
    if (Geri-Al $tasinan $eskiKlasor $yeniKlasor) {
      if ((Test-Path -LiteralPath $eskiKlasor) -and @(Get-ChildItem -LiteralPath $eskiKlasor -Force).Count -eq 0) { Remove-Item -LiteralPath $eskiKlasor -Force }
      if ($IlkKurulum) { throw "Sunucu dosyaları yerleştirilemedi ($neden). Klasör kurulum öncesindeki haline döndürüldü." }
      throw "Dosyalar değiştirilemedi ($neden). Eski sürüm yerinde bırakıldı; sunucu eskisi gibi çalışır."
    }
    if ($IlkKurulum) {
      $ek = ''
      if (Test-Path -LiteralPath $eskiKlasor) { $ek = " Klasörde önceden bulunan öğeler şurada: $eskiKlasor" }
      throw "Sunucu dosyaları yerleştirilemedi ($neden) ve geri alma tamamlanamadı.$ek"
    }
    throw "Dosyalar değiştirilemedi ($neden) ve geri alma tamamlanamadı. Eski dosyalar şurada: $eskiKlasor"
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
          Kayit ('Bilgi: ' + $k + '\' + $c.Name + ' (Mojang paketi) yeni sürümde yok; taşınmadı, eski sürüm klasöründe: ' + $eskiKlasor)
          continue
        }
        try { Move-Item -LiteralPath $c.FullName -Destination (Join-Path $yeniAlt $c.Name); $ozelTasinan.Add($k + '\' + $c.Name) }
        catch { Kayit ('UYARI: ' + $k + '\' + $c.Name + ' yeni sürüme taşınamadı; eski sürüm klasöründe duruyor: ' + $_.Exception.Message) }
      }
    }
    if ($ozelTasinan.Count -gt 0) { Kayit ('Sunucu klasörüne eklenmiş öğeler yeni sürüme taşındı: ' + ($ozelTasinan -join ', ')) }
    $eskiIzin = Join-Path $eskiKlasor 'config\default\permissions.json'
    $yeniIzin = Join-Path $Kok 'config\default\permissions.json'
    try {
      if ((Test-Path -LiteralPath $eskiIzin -PathType Leaf) -and (Test-Path -LiteralPath $yeniIzin -PathType Leaf) -and
          [IO.File]::ReadAllText($eskiIzin) -cne [IO.File]::ReadAllText($yeniIzin)) {
        Kayit ('UYARI: config\default\permissions.json yeni sürümünkiyle değişti; modül izinlerini elle değiştirdiyseniz yeniden uygulayın (eskisi: ' + $eskiIzin + ').')
      }
    } catch { }
  }
  if (-not $IlkKurulum) { Kayit ('Eski sürümün dosyaları saklandı: ' + $eskiKlasor) }
  elseif (Test-Path -LiteralPath $eskiKlasor) { Kayit ('Klasörde paketle aynı adlı öğeler vardı; silinmedi, şuraya taşındı: ' + $eskiKlasor) }

  Remove-Item -LiteralPath $yeniKlasor -Recurse -Force -ErrorAction SilentlyContinue
  $yeniKlasor = $null
  if (-not $IlkKurulum) {
    foreach ($d in @(Get-ChildItem -LiteralPath $Calisma -Directory | Where-Object { $_.Name -like 'eski-*' -and $_.FullName -ne $eskiKlasor })) {
      Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
      Kayit ('Daha eski sürümün dosyaları silindi: ' + $d.Name)
    }
  }

  $bilgi.Durum = 'bitti'
  $bilgi.Asama = 'Tamamlandı'
  $bilgi.Yuzde = 100
  $bilgi.Yeni = $yeniKurulu
  if ($IlkKurulum) { $bilgi.Mesaj = "Minecraft sunucusu ($yeniKurulu) kuruldu." }
  else {
    $bilgi.Mesaj = "Sunucu $kurulu sürümünden $yeniKurulu sürümüne güncellendi."
    if ($ozelTasinan.Count -gt 0) { $bilgi.Mesaj += ' Sunucu klasörüne eklenmiş paketler korundu: ' + ($ozelTasinan -join ', ') + '.' }
  }
  Kayit $bilgi.Mesaj
} catch {
  $cikisKodu = 1
  $bilgi.Durum = 'hata'
  $bilgi.Mesaj = $_.Exception.Message
  Kayit ('HATA: ' + $_.Exception.Message)
} finally {
  if ($parca) { Remove-Item -LiteralPath $parca -Force -ErrorAction SilentlyContinue }
  if ($yeniKlasor -and (Test-Path -LiteralPath $yeniKlasor)) { Remove-Item -LiteralPath $yeniKlasor -Recurse -Force -ErrorAction SilentlyContinue }
  if ($bilgi.Durum -eq 'calisiyor') {
    $bilgi.Durum = 'hata'
    if ($IlkKurulum) { $bilgi.Mesaj = 'Kurulum beklenmedik şekilde durdu.' } else { $bilgi.Mesaj = 'Güncelleme beklenmedik şekilde durdu.' }
  }
  $bilgi.Bitis = (Get-Date).ToString('s')
  Bilgi-Yaz -Hemen   # panel, kilit bırakılmadan önce son durumu görür
  if ($script:kayit) { try { $script:kayit.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $cikisKodu

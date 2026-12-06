# Minecraft Sunucu Paneli - kurulum ve güncelleme.
#
# Kurulum.cmd'ye çift tıklayarak çalıştırın; yönetici olarak çalıştırmanız gerekmez.
#   1. Kurulum klasörünü seçtirir (önerilen: C:\mcserver).
#   2. Klasörde zaten bir kurulum varsa "güncelleme" yapar: yalnızca uygulama dosyaları yenilenir;
#      dünyalar, yedekler, ayarlar, kayıtlar ve durum dosyalarına dokunulmaz.
#   3. Uygulama dosyalarını (_yonetim) kurulum klasörüne kopyalar (baytı baytına, kodlama değişmez).
#   4. Minecraft sunucusu (Bedrock Dedicated Server) yoksa lisans onayından sonra minecraft.net'ten indirir.
#   5. Paneli (SunucuPaneli.exe) Windows'ta hazır bulunan .NET Framework derleyicisiyle derler.
#   6. Güvenlik duvarı kurallarını denetler; gerekirse tek bir yönetici izniyle ekler.
#   7. Masaüstüne kısayolları oluşturur.
#   8. Özet gösterir ve isterseniz paneli açar (kurulum yönetici olarak çalışıyorsa açmaz).
#
# Seçenekler (hepsi isteğe bağlı):
#   -Klasor <yol>         Klasör seçme penceresini atlar.
#   -Sessiz               Soru sormaz, varsayılanları kullanır (sunucu indirilecekse -EulaKabul de gerekir).
#   -EulaKabul            Minecraft lisansını (EULA) ve Microsoft Gizlilik Bildirimi'ni kabul ettiğinizi belirtir.
#   -SunucuIndirme        Minecraft sunucusunu indirmez (deneme ya da çevrimdışı kurulum için).
#   -GuvenlikDuvariAtla   Güvenlik duvarı adımını atlar.
#   -KisayolAtla          Masaüstü kısayollarını oluşturmaz.
# Örnek:  Kurulum.cmd -Klasor D:\Oyunlar\mcserver
[CmdletBinding()]
param(
  [string]$Klasor,
  [switch]$Sessiz,
  [switch]$EulaKabul,
  [switch]$SunucuIndirme,
  [switch]$GuvenlikDuvariAtla,
  [switch]$KisayolAtla
)

# Bu dosya UTF-8 (BOM'lu) okunmadıysa Türkçe metinler bozulur; ASCII bir mesajla hemen durulur.
if ('ğ'.Length -ne 1) {
  Write-Host 'HATA: kurulum.ps1 bozuk okundu (UTF-8 BOM eksik). Dosyayi yeniden indirin.' -ForegroundColor Red
  exit 1
}

# ---------------------------------------------------------------- Sabitler

$VarsayilanKlasor    = 'C:\mcserver'
$VarsayilanSunucuAdi = 'Minecraft Sunucusu'
$GrupAdi             = 'Minecraft Sunucu Paneli'            # güvenlik duvarı kural grubu
$HostMutexAdi        = 'Local\MCBedrockSunucuHost'          # sunucu-host.ps1 çalışırken
$GuncellemeMutexAdi  = 'Local\MCBedrockSunucuGuncelleme'    # guncelle.ps1 çalışırken
$BakimMutexAdi       = 'Local\MCBedrockSunucuBakim'         # geri-yukle.ps1 çalışırken
$PanelAdresi         = 'http://127.0.0.1:19150'
$EulaAdresi          = 'https://www.minecraft.net/eula'
$GizlilikAdresi      = 'https://go.microsoft.com/fwlink/?LinkId=521839'
$EnAzBosAlan         = 2GB
$UzunYolSiniri       = 80     # sunucu dosyalarının yolu 260 karakter sınırına yaklaşmasın
$Depo                = $PSScriptRoot
$Kaynak              = [IO.Path]::Combine($Depo, '_yonetim')
$PsExe               = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$Csc                 = [IO.Path]::Combine($env:WINDIR, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
$GerekliDosyalar     = @('ortak.ps1', 'sunucu-host.ps1', 'baslat.ps1', 'kapat.ps1', 'guncelle.ps1', 'geri-yukle.ps1', 'internet.ps1',
                         'panel\index.html', 'panel\panel.js', 'panel\panel.css', 'panel\manifest.webmanifest',
                         'kaynak\SunucuPaneli.cs', 'kaynak\derle.ps1')

# bedrock_server.exe için istenen gelen kuralları (hepsi $GrupAdi grubunda).
# ProfilNo, Get-NetFirewallRule'un Profile değeridir: Domain = 1, Private = 2, Public = 4.
$IstenenKurallar = @(
  @{ Ad = 'Minecraft Sunucusu - yerel ağ (UDP 19132, 19133, 7551)'; Eylem = 'Allow'; Protokol = 'UDP'
     Portlar = @('19132', '19133', '7551'); Profil = 'Private'; ProfilNo = 2; Uzak = 'LocalSubnet' },
  @{ Ad = 'Minecraft Sunucusu - yerel ağ (TCP 19132)'; Eylem = 'Allow'; Protokol = 'TCP'
     Portlar = @('19132'); Profil = 'Private'; ProfilNo = 2; Uzak = 'LocalSubnet' },
  @{ Ad = 'Minecraft Sunucusu - ortak ve etki alanı ağlarında engelli'; Eylem = 'Block'; Protokol = 'Any'
     Portlar = @('Any'); Profil = 'Domain,Public'; ProfilNo = 5; Uzak = 'Any' }
)

# SunucuPaneli.exe için (panelin "Telefondan erişim" özelliği). Özellik kapalıyken panel yalnızca 127.0.0.1'i dinler;
# kurallar o zaman etkisizdir. Adlar ve biçim panelin kendi oluşturduğu kurallarla aynıdır (SunucuPaneli.cs).
$PanelKurallari = @(
  @{ Ad = 'Sunucu Paneli (telefondan erişim, TCP 19150)'; Eylem = 'Allow'; Protokol = 'TCP'
     Portlar = @('19150'); Profil = 'Private'; ProfilNo = 2; Uzak = 'LocalSubnet' },
  @{ Ad = 'Sunucu Paneli (genel ağlarda engelli)'; Eylem = 'Block'; Protokol = 'Any'
     Portlar = @('Any'); Profil = 'Domain,Public'; ProfilNo = 5; Uzak = 'Any' }
)

$script:uyarilar = New-Object System.Collections.Generic.List[string]
$script:sunucuKurallariVar = $false   # Guvenlik-Duvari-Adimi doldurur

# ---------------------------------------------------------------- Ekran çıktısı ve sorular

function Adim([int]$no, [string]$baslik) {
  Write-Host ''
  Write-Host ('[' + $no + '/8] ' + $baslik) -ForegroundColor Cyan
}
function Bilgi([string]$m) { Write-Host ('  ' + $m) }
function Soluk([string]$m) { Write-Host ('  ' + $m) -ForegroundColor DarkGray }
function Tamam([string]$m) { Write-Host ('  ' + $m) -ForegroundColor Green }
function Uyari([string]$m) {
  Write-Host ('  UYARI: ' + $m) -ForegroundColor Yellow
  $script:uyarilar.Add($m)
}
# Beklenen hatalar ApplicationException, kullanıcının vazgeçmesi OperationCanceledException olarak fırlatılır.
function Hata([string]$m) { throw (New-Object System.ApplicationException($m)) }
function Vazgec([string]$m) { throw (New-Object System.OperationCanceledException($m)) }

# E/H sorusu. Boş yanıt = varsayılan. -Sessiz ile hiç sormadan varsayılanı döner.
function Sor-EH([string]$soru, [bool]$varsayilan) {
  if ($Sessiz) { return $varsayilan }
  $ek = '(e/H)'
  if ($varsayilan) { $ek = '(E/h)' }
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  ' + $soru + ' ' + $ek)
    if ($null -eq $c) { return $varsayilan }
    $c = $c.Trim().ToLowerInvariant()
    if ($c -eq '') { return $varsayilan }
    if (@('e', 'evet', 'y', 'yes') -contains $c) { return $true }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { return $false }
    Write-Host '  Lütfen E (evet) ya da H (hayır) yazın.' -ForegroundColor Yellow
  }
  return $varsayilan
}

function Enter-Bekle([string]$m) {
  if ($Sessiz) { return }
  [void](Read-Host ('  ' + $m))
}

# ---------------------------------------------------------------- Yol yardımcıları

function Yol([string]$a, [string]$b) { [IO.Path]::Combine($a, $b) }

function Ayni-Yol([string]$a, [string]$b) {
  [string]::Equals($a.TrimEnd('\'), $b.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}

# $yol, $ust klasörünün kendisi ya da içindeyse $true.
function Altinda([string]$yol, [string]$ust) {
  if (-not $yol -or -not $ust) { return $false }
  $u = $ust.TrimEnd('\')
  if ([string]::Equals($yol.TrimEnd('\'), $u, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  return $yol.StartsWith($u + '\', [StringComparison]::OrdinalIgnoreCase)
}

# Kullanıcının yazdığı yolu tam yola çevirir (göreli yollar PowerShell'in geçerli klasörüne göre). Geçersizse $null.
function Yol-Coz([string]$yol) {
  $y = $yol.Trim().Trim('"').Trim()
  if (-not $y) { return $null }
  try {
    $y = [Environment]::ExpandEnvironmentVariables($y)
    if ($y -match '^[A-Za-z]:$') { $y += '\' }
    if ($y -notmatch '^([A-Za-z]:[\\/]|[\\/][\\/])') { $y = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($y) }
    $y = [IO.Path]::GetFullPath($y)
  } catch { return $null }
  $kok = [IO.Path]::GetPathRoot($y)
  if ($y.Length -gt $kok.Length) { $y = $y.TrimEnd('\') }
  return $y
}

function Kok-Mu([string]$yol) { $yol.TrimEnd('\').Length -le 2 }

function Kurulum-Mu([string]$k) {
  if (-not $k) { return $false }
  return ([IO.File]::Exists((Yol $k '_yonetim\ortak.ps1')) -or [IO.File]::Exists((Yol $k 'bedrock_server.exe')))
}

function Klasor-Bos([string]$k) {
  if (-not [IO.Directory]::Exists($k)) { return $true }
  try {
    $e = [IO.Directory]::EnumerateFileSystemEntries($k).GetEnumerator()
    try { return (-not $e.MoveNext()) } finally { $e.Dispose() }
  } catch { return $false }
}

# Kurulum klasörü olarak kullanılamayacak yollar için Türkçe bir neden döner; uygunsa $null.
function Klasor-Denetle([string]$tam) {
  if (-not $tam) { return 'Klasör yolu geçersiz.' }
  if ($tam.StartsWith('\\')) { return 'Ağ klasörüne (\\...) kurulum yapılamaz; bu bilgisayardaki bir klasörü seçin.' }
  # [ ] içeren yollar: Windows PowerShell 5.1 bunları joker karakter sayar. Eşi olmayan [ varsa "powershell -File" (derleme,
  # kısayollar, sunucu) hiç çalışmaz; [..] başka bir klasörün adına uyuyorsa -File ve nokta ile yükleme o klasördeki betiği çalıştırır.
  if ($tam.IndexOfAny('[]'.ToCharArray()) -ge 0) {
    $m = 'Klasör yolunda köşeli parantez ([ ya da ]) olamaz: ' + $tam + '. Windows PowerShell bu karakterleri joker karakter sayar; ' +
         'böyle bir klasörde sunucu ve panel başlatılamayabilir ya da başka bir klasördeki dosyalar çalıştırılabilir.'
    if (Kurulum-Mu $tam) {
      return ($m + ' Bu kurulumu güncellemek için: sunucuyu kapatın; panelde Telefondan erişim açıksa kapatın; panel penceresini ' +
              'kapatıp panelin kendiliğinden kapanması için yaklaşık 10 dakika bekleyin (ya da Görev Yöneticisi > Ayrıntılar ' +
              'sekmesinde SunucuPaneli.exe''yi sonlandırın); sonra klasörü köşeli parantez içermeyen bir adla yeniden adlandırın ' +
              've kurulumu o klasörle yeniden çalıştırın.')
    }
    return ($m + ' Köşeli parantez içermeyen bir klasör seçin (örn. ' + $VarsayilanKlasor + ').')
  }
  $kok = [IO.Path]::GetPathRoot($tam)
  if (-not $kok -or $kok.Length -lt 3 -or $kok[1] -ne ':') { return ('Klasör yolu geçersiz: ' + $tam) }
  $surucu = New-Object IO.DriveInfo($kok)
  if ($surucu.DriveType -eq [IO.DriveType]::NoRootDirectory -or -not $surucu.IsReady) { return ('Sürücü bulunamadı ya da hazır değil: ' + $kok) }
  if ($surucu.DriveType -eq [IO.DriveType]::Network) { return 'Ağ sürücüsüne kurulum yapılamaz; bu bilgisayardaki bir sürücüyü seçin.' }
  if ($surucu.DriveType -eq [IO.DriveType]::CDRom) { return 'CD/DVD sürücüsüne kurulum yapılamaz.' }
  if (Kok-Mu $tam) { return ('Sürücünün köküne (' + $kok + ') doğrudan kurulum yapılamaz; içinde bir klasör seçin (örn. ' + (Yol $kok 'mcserver') + ').') }
  foreach ($korunan in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:windir)) {
    if ($korunan -and (Altinda $tam ([IO.Path]::GetFullPath($korunan)))) {
      return ('Program Files ve Windows klasörlerine (' + $korunan + ') kurulum yapılamaz. Örneğin ' + $VarsayilanKlasor + ' seçin.')
    }
  }
  if (Altinda $tam $Depo) {
    return ('Kurulum, indirdiğiniz uygulama klasörünün (' + $Depo + ') kendisine ya da içine yapılamaz. Başka bir klasör seçin (örn. ' + $VarsayilanKlasor + ').')
  }
  if ([IO.File]::Exists($tam)) { return ('Bu yol bir dosya; bir klasör seçin: ' + $tam) }
  $ust = [IO.Path]::GetDirectoryName($tam)
  while ($ust) {
    if (Kurulum-Mu $ust) { return ('Bu klasör başka bir sunucu kurulumunun (' + $ust + ') içinde. O kurulumun kendi klasörünü ya da başka bir klasör seçin.') }
    $ust = [IO.Path]::GetDirectoryName($ust)
  }
  return $null
}

# ---------------------------------------------------------------- Klasör seçimi

function Klasor-Penceresi([string]$baslangic) {
  Add-Type -AssemblyName System.Windows.Forms
  $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
  $sahip = New-Object System.Windows.Forms.Form
  try {
    $dlg.Description = 'Sunucunun kurulacağı klasörü seçin (önerilen: ' + $VarsayilanKlasor + '). Yeni bir klasör için "Yeni Klasör Oluştur"u kullanın.'
    $dlg.ShowNewFolderButton = $true
    $dlg.RootFolder = [Environment+SpecialFolder]::MyComputer
    if ($baslangic -and [IO.Directory]::Exists($baslangic)) { $dlg.SelectedPath = $baslangic }
    $sahip.TopMost = $true          # pencere konsolun arkasında kalmasın
    $sahip.ShowInTaskbar = $false
    if ($dlg.ShowDialog($sahip) -eq [System.Windows.Forms.DialogResult]::OK) { return $dlg.SelectedPath }
    return $null
  } finally {
    $dlg.Dispose()
    $sahip.Dispose()
  }
}

function Klasor-Belirle {
  if ($Klasor) {
    $tam = Yol-Coz $Klasor
    $neden = Klasor-Denetle $tam
    if ($neden) { Hata $neden }
    if (-not (Kurulum-Mu $tam) -and -not (Klasor-Bos $tam)) {
      Hata ('Klasör boş değil ve içinde bir sunucu kurulumu da yok: ' + $tam + '. Boş bir klasör ya da yeni bir klasör adı verin (örn. ' + (Yol $tam 'mcserver') + ').')
    }
    return $tam
  }
  if ($Sessiz) {
    $neden = Klasor-Denetle $VarsayilanKlasor
    if ($neden) { Hata $neden }
    if (-not (Kurulum-Mu $VarsayilanKlasor) -and -not (Klasor-Bos $VarsayilanKlasor)) {
      Hata ($VarsayilanKlasor + ' boş değil ve içinde bir sunucu kurulumu yok. -Klasor ile başka bir klasör verin.')
    }
    return $VarsayilanKlasor
  }
  Bilgi 'Kurulum klasörünü seçmeniz için bir pencere açılıyor (görmüyorsanız görev çubuğuna bakın).'
  Soluk ('Önerilen: ' + $VarsayilanKlasor + '. Var olan bir kurulumu güncellemek için o kurulumun klasörünü seçin.')
  $baslangic = $VarsayilanKlasor
  if (-not [IO.Directory]::Exists($baslangic)) { $baslangic = $env:SystemDrive + '\' }
  for ($deneme = 0; $deneme -lt 10; $deneme++) {
    $secim = $null
    try {
      $secim = Klasor-Penceresi $baslangic
      if (-not $secim) { Vazgec 'Klasör seçilmedi; kurulum yapılmadı.' }
    } catch [System.OperationCanceledException] {
      throw
    } catch {
      Soluk ('Klasör seçme penceresi açılamadı (' + $_.Exception.Message + ').')
      $secim = Read-Host ('  Kurulum klasörü [' + $VarsayilanKlasor + ']')
      if (-not $secim) { $secim = $VarsayilanKlasor }
    }
    $tam = Yol-Coz $secim
    $neden = $null
    if ($tam -and -not (Kok-Mu $tam)) { $neden = Klasor-Denetle $tam }   # yasak klasörler doğrudan reddedilir
    if (-not $neden -and $tam -and -not (Kurulum-Mu $tam) -and ((Kok-Mu $tam) -or -not (Klasor-Bos $tam))) {
      # Sürücü kökü ya da dolu bir klasör (Belgeler gibi) seçildiyse dosyalar oraya saçılmasın: içinde ayrı bir klasör açılır.
      $neden0 = 'Seçilen klasör boş değil'
      if (Kok-Mu $tam) { $neden0 = 'Sürücünün köküne doğrudan kurulmaz' }
      $tam = Yol $tam 'mcserver'
      Bilgi ($neden0 + '; kurulum şu klasöre yapılacak: ' + $tam)
    }
    if (-not $neden) { $neden = Klasor-Denetle $tam }
    if (-not $neden -and -not (Kurulum-Mu $tam) -and -not (Klasor-Bos $tam)) {
      $neden = 'Klasör boş değil ve içinde bir sunucu kurulumu yok: ' + $tam
    }
    if (-not $neden) { return $tam }
    Write-Host ('  ' + $neden) -ForegroundColor Red
    Bilgi 'Lütfen başka bir klasör seçin.'
    if ($tam -and [IO.Directory]::Exists($tam)) { $baslangic = $tam }
  }
  Hata 'Geçerli bir kurulum klasörü seçilmedi.'
}

# ---------------------------------------------------------------- Ortam ve çalışan süreçler

function Mutex-Var([string]$ad) {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($ad, [ref]$m)) { $m.Dispose(); return $true }
    return $false
  } catch [System.UnauthorizedAccessException] { return $true }
}

# Adı $ad olan ve dosyası tam olarak $yol olan süreçler.
function Surecler([string]$ad, [string]$yol) {
  @(Get-Process -Name $ad -ErrorAction SilentlyContinue | Where-Object {
      $p = $null
      try { $p = $_.Path } catch { }
      $p -and (Ayni-Yol $p $yol)
    })
}

function Yonetici-Mi {
  $kimlik = [Security.Principal.WindowsIdentity]::GetCurrent()
  try { return (New-Object Security.Principal.WindowsPrincipal($kimlik)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
  finally { $kimlik.Dispose() }
}

function Bom-Var([string]$yol) {
  $fs = [IO.File]::OpenRead($yol)
  try {
    $b = New-Object byte[] 3
    $n = $fs.Read($b, 0, 3)
    return ($n -eq 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
  } finally { $fs.Dispose() }
}

function Ortam-Denetle {
  if ([Environment]::OSVersion.Version.Major -lt 10) { Hata 'Bu uygulama Windows 10 ya da Windows 11 gerektirir.' }
  if (-not [IO.Directory]::Exists($Kaynak)) {
    Hata ('Uygulama dosyaları bulunamadı: ' + $Kaynak + '. ZIP dosyasını önce "Tümünü ayıkla" ile bir klasöre çıkarın ve Kurulum.cmd''yi o klasörden çalıştırın.')
  }
  foreach ($g in $GerekliDosyalar) {
    if (-not [IO.File]::Exists((Yol $Kaynak $g))) { Hata ('Uygulama dosyası eksik: _yonetim\' + $g + '. Depoyu yeniden indirin.') }
  }
  if (-not [IO.File]::Exists($Csc)) {
    Hata ('.NET Framework 4 derleyicisi bulunamadı (' + $Csc + '). Windows Update ile .NET Framework 4.8''i kurup yeniden deneyin.')
  }
  foreach ($f in @(Get-ChildItem -LiteralPath $Kaynak -File -Recurse | Where-Object { $_.Extension -ieq '.ps1' })) {
    if (-not (Bom-Var $f.FullName)) { Uyari ($f.Name + ' UTF-8 BOM olmadan kaydedilmiş; içindeki Türkçe metinler bozuk görünebilir.') }
  }
  if (Yonetici-Mi) {
    Uyari 'Kurulum yönetici olarak çalışıyor; buna gerek yok (Kurulum.cmd''ye normal çift tıklamak yeterli). Kısayollar bu yönetici hesabının masaüstüne oluşturulur ve panel kurulumun sonunda açılmaz.'
  }
}

# Güncelleme modunda: o kurulumun sunucusu, güncellemesi ya da geri yüklemesi sürüyorsa durur.
function Calisma-Denetle([string]$hedef) {
  $exe = Yol $hedef 'bedrock_server.exe'
  if ((Mutex-Var $HostMutexAdi) -or @(Surecler 'bedrock_server' $exe).Count -gt 0) {
    Hata 'Minecraft sunucusu şu anda çalışıyor. Önce "Sunucuyu Kapat" ile ya da panelden kapatın, sonra kurulumu yeniden çalıştırın.'
  }
  if (Mutex-Var $GuncellemeMutexAdi) { Hata 'Minecraft sunucusu şu anda güncelleniyor. Güncelleme bitince kurulumu yeniden çalıştırın.' }
  if (Mutex-Var $BakimMutexAdi) { Hata 'Şu anda bir yedek geri yükleniyor. Bitince kurulumu yeniden çalıştırın.' }
}

# Bu kuruluma ait açık paneli kapatır (sunucuyu etkilemez). Kapatılan varsa $true.
function Panel-Durdur([string]$panelExe) {
  $acik = @(Surecler 'SunucuPaneli' $panelExe)
  if ($acik.Count -eq 0) { return $false }
  foreach ($p in $acik) { try { $p.Kill() } catch { } }
  foreach ($p in $acik) { try { [void]$p.WaitForExit(10000) } catch { } }
  if (@(Surecler 'SunucuPaneli' $panelExe).Count -gt 0) {
    Hata 'Açık olan Sunucu Paneli kapatılamadı. Paneli kapatıp (gerekirse Görev Yöneticisi''nden "SunucuPaneli") kurulumu yeniden çalıştırın.'
  }
  return $true
}

# ---------------------------------------------------------------- Uygulama dosyaları

# Kopyalanacak dosyalar, _yonetim'e göre yollarıyla: *.ps1, panel\*, kaynak\*.cs, kaynak\derle.ps1.
# Çalışma verileri (*.json, loglar, komutlar, SunucuPaneli.exe...) depoda bulunsa bile kopyalanmaz.
function Uygulama-Listesi {
  $liste = New-Object System.Collections.Generic.List[string]
  foreach ($f in @(Get-ChildItem -LiteralPath $Kaynak -File)) {
    if ($f.Extension -ieq '.ps1') { $liste.Add($f.Name) }
  }
  $panel = (Get-Item -LiteralPath (Yol $Kaynak 'panel')).FullName
  foreach ($f in @(Get-ChildItem -LiteralPath $panel -File -Recurse)) {
    if ($f.Extension -ieq '.tmp') { continue }
    $liste.Add('panel\' + $f.FullName.Substring($panel.Length + 1))
  }
  foreach ($f in @(Get-ChildItem -LiteralPath (Yol $Kaynak 'kaynak') -File)) {
    if ($f.Extension -ieq '.cs') { $liste.Add('kaynak\' + $f.Name) }
  }
  $liste.Add('kaynak\derle.ps1')
  , $liste.ToArray()
}

function Ozet-Al([string]$yol) { (Get-FileHash -LiteralPath $yol -Algorithm SHA256).Hash }

# Dosyalar olduğu gibi (bayt bayt) kopyalanır; UTF-8 BOM ve satır sonları korunur, sonra içerik doğrulanır.
function Dosyalari-Kopyala([string]$hedefYonetim, [string[]]$liste) {
  foreach ($g in $liste) {
    $k = Yol $Kaynak $g
    $h = Yol $hedefYonetim $g
    $kl = [IO.Path]::GetDirectoryName($h)
    if (-not [IO.Directory]::Exists($kl)) { [void][IO.Directory]::CreateDirectory($kl) }
    if ([IO.File]::Exists($h)) {
      $oz = [IO.File]::GetAttributes($h)
      if ($oz -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($h, ($oz -bxor [IO.FileAttributes]::ReadOnly)) }
    }
    [IO.File]::Copy($k, $h, $true)
    if ((Ozet-Al $k) -ne (Ozet-Al $h)) { Hata ('Dosya doğru kopyalanamadı: _yonetim\' + $g) }
  }
}

# ---------------------------------------------------------------- Minecraft sunucusu

function Eula-Onayla {
  Bilgi 'Minecraft sunucu yazılımı (Bedrock Dedicated Server) bu pakette yoktur; kurulum onu doğrudan'
  Bilgi 'Microsoft''un sitesinden (minecraft.net) indirecek. İndirip kullanmak için şunları kabul etmelisiniz:'
  Bilgi ('  Minecraft Son Kullanıcı Lisans Sözleşmesi (EULA): ' + $EulaAdresi)
  Bilgi ('  Microsoft Gizlilik Bildirimi:                     ' + $GizlilikAdresi)
  if ($EulaKabul) { Tamam 'Sözleşmeler -EulaKabul ile kabul edildi.'; return }
  if ($Sessiz) {
    Hata 'Sessiz kurulumda Minecraft sunucusunu indirmek için sözleşmeleri -EulaKabul ile kabul etmelisiniz (ya da -SunucuIndirme ile indirmeyi atlayın).'
  }
  for ($i = 0; $i -lt 20; $i++) {
    $c = Read-Host '  Kabul ediyor musunuz? (E = evet, H = hayır, A = sözleşmeleri tarayıcıda aç)'
    if ($null -eq $c) { break }
    $c = $c.Trim().ToLowerInvariant()
    if (@('e', 'evet', 'y', 'yes') -contains $c) { Tamam 'Sözleşmeler kabul edildi.'; return }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { break }
    if ($c -eq 'a') {
      # Çalışma klasörü açıkça verilir: verilmezse Start-Process geçerli konumu joker karakterli yol sayar ve konumda [ ] varsa açamaz.
      try { Start-Process $EulaAdresi -WorkingDirectory $env:SystemRoot; Start-Process $GizlilikAdresi -WorkingDirectory $env:SystemRoot }
      catch { Soluk ('Tarayıcı açılamadı: ' + $_.Exception.Message) }
      continue
    }
    Write-Host '  Lütfen E, H ya da A yazın.' -ForegroundColor Yellow
  }
  Vazgec 'Minecraft lisansı kabul edilmedi; hiçbir değişiklik yapılmadı.'
}

# Panelin kuralıyla aynı: 1-50 karakter, ; ve kontrol karakteri yok.
function Sunucu-Adi-Hatasi([string]$ad) {
  if ($ad.Length -lt 1 -or $ad.Length -gt 50) { return 'Sunucu adı 1 ile 50 karakter arasında olmalı.' }
  if ($ad.IndexOf(';') -ge 0) { return 'Sunucu adında ; kullanılamaz.' }
  foreach ($ch in $ad.ToCharArray()) { if ([char]::IsControl($ch)) { return 'Sunucu adında kontrol karakteri olamaz.' } }
  return $null
}

function Sunucu-Adi-Sor {
  if ($Sessiz) { return $VarsayilanSunucuAdi }
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  Sunucu adı (telefonlarda listede görünür) [' + $VarsayilanSunucuAdi + ']')
    if ($null -eq $c) { break }
    $c = ([regex]::Replace($c, '\s+', ' ')).Trim()
    if ($c -eq '') { break }
    $neden = Sunucu-Adi-Hatasi $c
    if (-not $neden) { return $c }
    Write-Host ('  ' + $neden) -ForegroundColor Yellow
  }
  return $VarsayilanSunucuAdi
}

# server.properties'te bir anahtarın değeri (yoksa $null).
function Ayar-Degeri([string]$dosya, [string]$anahtar) {
  if (-not [IO.File]::Exists($dosya)) { return $null }
  foreach ($s in [IO.File]::ReadAllLines($dosya, [Text.Encoding]::UTF8)) {
    if ($s -match ('^\s*' + [regex]::Escape($anahtar) + '\s*=(.*)$')) { return $Matches[1].Trim() }
  }
  return $null
}

# Kurulan ortak.ps1'deki Ayar-Yaz ile yazılır (yalnızca o satır değişir); ayrı bir kapsamda yüklenir.
function Sunucu-Adini-Yaz([string]$hedefYonetim, [string]$ad) {
  & {
    param($ortakBetik, $deger)
    . $ortakBetik
    if (-not (Get-Command Ayar-Yaz -CommandType Function -ErrorAction SilentlyContinue)) { throw 'ortak.ps1 içinde Ayar-Yaz bulunamadı.' }
    Ayar-Yaz 'server-name' $deger | Out-Null
  } (Yol $hedefYonetim 'ortak.ps1') $ad
}

# ---------------------------------------------------------------- Güvenlik duvarı ve ağ profili

function Liste-Metni($d) { ((@($d) | ForEach-Object { [string]$_ } | Sort-Object) -join ',') }

function GD-Kural-Ozeti($kural) {
  $pf = $kural | Get-NetFirewallPortFilter
  $af = $kural | Get-NetFirewallAddressFilter
  (@([string]$kural.Direction, [string]$kural.Action, [string]$kural.Enabled, [string][int]$kural.Profile,
      [string]$pf.Protocol, (Liste-Metni $pf.LocalPort), (Liste-Metni $pf.RemotePort),
      (Liste-Metni $af.LocalAddress), (Liste-Metni $af.RemoteAddress), [string]$kural.EdgeTraversalPolicy) -join '|')
}

function GD-Istenen($kurallar) {
  foreach ($k in $kurallar) {
    (@('Inbound', $k.Eylem, 'True', [string]$k.ProfilNo, $k.Protokol, (Liste-Metni $k.Portlar), 'Any',
        'Any', (Liste-Metni $k.Uzak), 'Block') -join '|')
  }
}

# 'tamam'  : grupta bu program için tam olarak istenen kurallar ($kurallar) var.
# 'esdeger': grupta kural yok ama aynı işi gören kurallar (ör. elle eklenmiş) zaten var; dokunulmaz.
# 'eksik'  : kural eklenmesi ya da grubun kurallarının düzeltilmesi gerekiyor.
# Yalnızca okur; yönetici izni gerekmez.
function GD-Durum([string]$program, $kurallar) {
  $istenen = @(GD-Istenen $kurallar)
  $grupta = New-Object System.Collections.Generic.List[string]
  foreach ($k in @(Get-NetFirewallRule -Group $GrupAdi -ErrorAction SilentlyContinue)) {
    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)
    if (Ayni-Yol $p $program) { $grupta.Add((GD-Kural-Ozeti $k)) }
  }
  if ($grupta.Count -gt 0) {
    if ($grupta.Count -ne $istenen.Count) { return 'eksik' }
    foreach ($i in $istenen) { if (-not $grupta.Contains($i)) { return 'eksik' } }
    return 'tamam'
  }
  $diger = New-Object System.Collections.Generic.List[string]
  foreach ($f in @(Get-NetFirewallApplicationFilter -Program ([Management.Automation.WildcardPattern]::Escape($program)) -ErrorAction SilentlyContinue)) {
    if (-not (Ayni-Yol ([Environment]::ExpandEnvironmentVariables([string]$f.Program)) $program)) { continue }
    foreach ($k in @($f | Get-NetFirewallRule)) { $diger.Add((GD-Kural-Ozeti $k)) }
  }
  foreach ($i in $istenen) { if (-not $diger.Contains($i)) { return 'eksik' } }
  return 'esdeger'
}

function Gecitli-Arayuzler {
  $h = @{}
  try {
    foreach ($ni in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($ni.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up) { continue }
      if ($ni.NetworkInterfaceType -eq [Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }
      $oz = $ni.GetIPProperties()
      $gecit = @($oz.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
      if ($gecit.Count -eq 0) { continue }
      try { $h[[int]$oz.GetIPv4Properties().Index] = $true } catch { }
    }
  } catch { }
  return $h
}

# İnternete çıkılan (varsayılan ağ geçidi olan) ve profili Ortak (Public) olan bağlantılar.
function Ortak-Aglar {
  $g = Gecitli-Arayuzler
  @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { [string]$_.NetworkCategory -eq 'Public' -and $g.ContainsKey([int]$_.InterfaceIndex) })
}

# Yönetici olarak çalışacak betik. Metin değerleri Base64 olarak gömülür (tırnak/özel karakter sorunu olmasın).
function Metin-Ifadesi([string]$s) {
  '([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) + ''')))'
}

# $hedefler: kuralları (yeniden) oluşturulacak programlar; her biri @{ Program; Kurallar; Aciklama }.
function GD-Betigi($hedefler, [int[]]$arayuzler, [string]$sonucDosya) {
  $s = New-Object System.Collections.Generic.List[string]
  $s.Add('$ErrorActionPreference = ''Stop''')
  $s.Add('$grup = ' + (Metin-Ifadesi $GrupAdi))
  $s.Add('$sonucDosya = ' + (Metin-Ifadesi $sonucDosya))
  $s.Add('$mesajlar = New-Object System.Collections.Generic.List[string]')
  $s.Add('$kod = 0')
  $s.Add('try {')
  foreach ($h in @($hedefler)) {
    # Bu grubun bu programa ait kuralları silinip yeniden oluşturulur; başka kurallara dokunulmaz.
    $s.Add('  $program = ' + (Metin-Ifadesi $h.Program))
    $s.Add('  $aciklama = ' + (Metin-Ifadesi ($h.Aciklama + ': ' + $h.Program + ' (Kurulum.cmd ekledi)')))
    $s.Add('  foreach ($k in @(Get-NetFirewallRule -Group $grup -ErrorAction SilentlyContinue)) {')
    $s.Add('    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)')
    $s.Add('    if ([string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { $k | Remove-NetFirewallRule }')
    $s.Add('  }')
    foreach ($k in $h.Kurallar) {
      $satir = '  New-NetFirewallRule -DisplayName ' + (Metin-Ifadesi $k.Ad) + ' -Group $grup -Description $aciklama' +
               ' -Direction Inbound -Action ' + $k.Eylem + ' -Profile ' + $k.Profil + ' -Program $program'
      if ($k.Protokol -ne 'Any') { $satir += ' -Protocol ' + $k.Protokol + ' -LocalPort ' + ($k.Portlar -join ',') }
      if ($k.Uzak -ne 'Any') { $satir += ' -RemoteAddress ' + $k.Uzak }
      $s.Add($satir + ' | Out-Null')
    }
    $s.Add('  $mesajlar.Add(''kurallar ' + [IO.Path]::GetFileName($h.Program) + ''')')
  }
  foreach ($i in $arayuzler) {
    $s.Add('  Set-NetConnectionProfile -InterfaceIndex ' + [int]$i + ' -NetworkCategory Private')
    $s.Add('  $mesajlar.Add(''profil ' + [int]$i + ''')')
  }
  $s.Add('} catch { $kod = 1; $mesajlar.Add(''HATA: '' + $_.Exception.Message) }')
  $s.Add('try { [IO.File]::WriteAllLines($sonucDosya, $mesajlar.ToArray(), (New-Object Text.UTF8Encoding($false))) } catch { }')
  $s.Add('exit $kod')
  return ($s -join "`r`n")
}

# Tek bir yönetici (UAC) izniyle kuralları ve/veya ağ profilini ayarlar.
function GD-Uygula($hedefler, [int[]]$arayuzler) {
  $sonucDosya = Yol ([IO.Path]::GetTempPath()) ('mc-kurulum-' + [Guid]::NewGuid().ToString('N') + '.txt')
  $kodlu = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((GD-Betigi $hedefler $arayuzler $sonucDosya)))
  $sonuc = [pscustomobject]@{ Basladi = $false; Kod = $null; Mesajlar = @(); Hata = $null }
  try {
    # -WorkingDirectory: verilmezse Start-Process geçerli konumu joker karakterli yol sayar; konumda [ ] varsa izin penceresi
    # hiç açılmadan hata verir ve bu, "izin verilmedi" gibi görünür.
    $p = Start-Process -FilePath $PsExe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $kodlu) -Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -PassThru
  } catch {
    $sonuc.Hata = $_.Exception.Message
    return $sonuc
  }
  $sonuc.Basladi = $true
  try { [void]$p.Handle } catch { }
  if ($p.WaitForExit(180000)) { try { $sonuc.Kod = $p.ExitCode } catch { } }
  else { $sonuc.Hata = 'yönetici işlemi 3 dakikada bitmedi' }
  if ([IO.File]::Exists($sonucDosya)) {
    try { $sonuc.Mesajlar = @([IO.File]::ReadAllLines($sonucDosya, [Text.Encoding]::UTF8)) } catch { }
    Remove-Item -LiteralPath $sonucDosya -Force -ErrorAction SilentlyContinue
  }
  return $sonuc
}

# Döner: 'hazır' | 'kısmen' | 'yapılmadı' | 'atlandı' | 'denetlenemedi'
# Ayrıca $script:sunucuKurallariVar: bedrock_server.exe için uygun kurallar (bizimkiler ya da eşdeğerleri) yerinde mi.
function Guvenlik-Duvari-Adimi([string]$hedef) {
  $script:sunucuKurallariVar = $false
  if ($GuvenlikDuvariAtla) { Soluk 'Atlandı (-GuvenlikDuvariAtla).'; return 'atlandı' }
  # Panel kuralları yalnızca "Telefondan erişim" içindir. Özellik kapalıyken yalnızca onlar için izin istenmez; başka bir
  # nedenle zaten izin isteniyorsa birlikte eklenir (özellik açılırken ikinci bir izin gerekmesin). Panel, özelliği
  # açarken eksik kuralları kendisi de ekler.
  $telefonAcik = Telefon-Erisimi-Acik (Yol $hedef '_yonetim')
  $hedefler = @(
    @{ Program = (Yol $hedef 'bedrock_server.exe'); Kurallar = $IstenenKurallar; Aciklama = 'Minecraft Bedrock sunucusu'
       Ad = 'Minecraft sunucusu'; Gerek = 'Telefonların sunucuya bağlanabilmesi için' },
    @{ Program = (Yol $hedef '_yonetim\SunucuPaneli.exe'); Kurallar = $PanelKurallari; Aciklama = 'Sunucu Paneli (telefondan erişim)'
       Ad = 'Panel'; Gerek = 'Panelin telefondan açılabilmesi için (özellik açılana kadar etkisizdir)' }
  )
  $eksikler = New-Object System.Collections.Generic.List[object]
  $panelSonra = $null
  foreach ($h in $hedefler) {
    $durum = $null
    try { $durum = GD-Durum $h.Program $h.Kurallar }
    catch {
      Uyari ('Güvenlik duvarı kuralları okunamadı: ' + $_.Exception.Message)
      return 'denetlenemedi'
    }
    switch ($durum) {
      'tamam'   { Tamam ($h.Ad + ': kurallar hazır ("' + $GrupAdi + '" grubu).') }
      'esdeger' { Tamam ($h.Ad + ': uygun güvenlik duvarı kuralları zaten var; değişiklik gerekmiyor.') }
      default   {
        if ($h.Ad -eq 'Panel' -and -not $telefonAcik) { $panelSonra = $h }
        else { Bilgi ($h.Gerek + ' güvenlik duvarına kural eklenmesi gerekiyor.'); $eksikler.Add($h) }
      }
    }
    if ($h.Ad -ne 'Panel' -and ($durum -eq 'tamam' -or $durum -eq 'esdeger')) { $script:sunucuKurallariVar = $true }
  }

  $arayuzler = @()
  $ortak = @()
  try { $ortak = @(Ortak-Aglar) } catch { }
  if ($ortak.Count -gt 0) {
    foreach ($a in $ortak) { Bilgi ('Bağlı olduğunuz ağ "' + $a.Name + '" (' + $a.InterfaceAlias + ') şu an "Ortak (Public)" profilinde.') }
    Bilgi 'Ortak profilde telefonlar sunucuya bağlanamaz. Bu ağ kendi ev ağınızsa "Özel (Private)" yapılması önerilir.'
    Write-Host '  Kafe, okul, otel gibi herkese açık ağlarda bunu yapmayın.' -ForegroundColor Yellow
    if ($Sessiz) {
      Uyari 'Sessiz kurulumda ağ profili değiştirilmez. Gerekirse: Ayarlar > Ağ ve İnternet > bağlı ağınız > Ağ profili türü: Özel.'
    } elseif (Sor-EH 'Bu ağ "Özel" yapılsın mı?' $false) {
      $arayuzler = @($ortak | ForEach-Object { [int]$_.InterfaceIndex })
    } else {
      Uyari 'Ağ profili Ortak bırakıldı; telefonlar bağlanamayabilir.'
    }
  }
  if ($panelSonra) {
    if ($eksikler.Count -gt 0 -or $arayuzler.Count -gt 0) {
      Bilgi ($panelSonra.Gerek + ' güvenlik duvarına kural eklenmesi gerekiyor.')
      $eksikler.Add($panelSonra)
    } else {
      Soluk 'Panel: kurallar şimdi gerekmiyor; "Telefondan erişim" panelden açılırken eklenir (Windows o zaman bir kez izin ister).'
    }
  }
  $kuralGerekli = ($eksikler.Count -gt 0)
  if (-not $kuralGerekli -and $arayuzler.Count -eq 0) {
    if ($ortak.Count -gt 0) { return 'kısmen' }
    return 'hazır'
  }

  Write-Host ''
  Bilgi 'Şimdi Windows bir izin penceresi (Kullanıcı Hesabı Denetimi) gösterecek. Bu izin yalnızca şunlar için kullanılır:'
  foreach ($h in $eksikler) {
    Bilgi ('  - "' + $GrupAdi + '" grubunda ' + $h.Ad.ToLower([Globalization.CultureInfo]'tr-TR') + ' için ' + @($h.Kurallar).Count + ' gelen kuralı: yerel ağdan izin, ortak ağlardan engel')
  }
  if ($arayuzler.Count -gt 0) { Bilgi '  - ağ profilini "Özel" yapmak' }
  Bilgi 'Pencerede "Evet"e tıklayın. Görünmüyorsa görev çubuğunda yanıp sönen kalkan simgesine tıklayın.'
  Enter-Bekle 'Hazır olduğunuzda Enter''a basın'
  $r = GD-Uygula $eksikler.ToArray() $arayuzler
  if (-not $r.Basladi) {
    Uyari ('Yönetici izni verilmedi; güvenlik duvarı ayarlanmadı (' + $r.Hata + '). Bu adımı tekrarlamak için kurulumu aynı klasörle yeniden çalıştırın.')
    return 'yapılmadı'
  }
  foreach ($m in $r.Mesajlar) { if ($m -like 'HATA:*') { Uyari ('Yönetici işlemi: ' + $m) } }
  if ($r.Hata) { Uyari ('Yönetici işlemi: ' + $r.Hata) }
  $hepsi = $true
  foreach ($h in $eksikler) {
    $yeni = $null
    try { $yeni = GD-Durum $h.Program $h.Kurallar } catch { }
    if ($yeni -eq 'tamam') {
      Tamam ($h.Ad + ': güvenlik duvarı kuralları eklendi.')
      if ($h.Ad -ne 'Panel') { $script:sunucuKurallariVar = $true }
    }
    elseif ($h.Ad -eq 'Panel') { $hepsi = $false; Uyari 'Panel için güvenlik duvarı kuralları eklenemedi; "Telefondan erişim" açılırken panel yeniden izin ister.' }
    else { $hepsi = $false; Uyari 'Güvenlik duvarı kuralları eklenemedi; telefonlar bağlanamayabilir.' }
  }
  if ($arayuzler.Count -gt 0) {
    $kalan = @()
    try { $kalan = @(Ortak-Aglar) } catch { }
    if ($kalan.Count -eq 0) { Tamam 'Ağ profili "Özel" yapıldı.' }
    else { $hepsi = $false; Uyari 'Ağ profili değiştirilemedi.' }
  } elseif ($ortak.Count -gt 0) { $hepsi = $false }
  if ($hepsi) { return 'hazır' }
  return 'kısmen'
}

# ---------------------------------------------------------------- Kısayollar ve özet

function Kisayollari-Olustur([string]$klasor, [string]$hedef) {
  $yonetim = Yol $hedef '_yonetim'
  $shell32 = Yol $env:SystemRoot 'System32\shell32.dll'
  $panelExe = Yol $yonetim 'SunucuPaneli.exe'
  $tanimlar = @(
    @{ Ad = 'Sunucu Paneli'; Hedef = $panelExe; Arg = ''; Simge = $panelExe + ',0'
       Aciklama = 'Minecraft sunucusunun yönetim paneli: durum, oyuncular, ayarlar, dünyalar, sürüm ve yedekler.' },
    @{ Ad = 'Sunucuyu Başlat'; Hedef = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Yol $yonetim 'baslat.ps1') + '"'); Simge = $shell32 + ',137'
       Aciklama = 'Minecraft sunucusunu başlatır ve konsolunu gösterir.' },
    @{ Ad = 'Sunucuyu Kapat'; Hedef = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Yol $yonetim 'kapat.ps1') + '"'); Simge = $shell32 + ',27'
       Aciklama = 'Minecraft sunucusunu dünyayı kaydedip kapatır ve yedek alır.' }
  )
  $sh = New-Object -ComObject WScript.Shell
  try {
    foreach ($t in $tanimlar) {
      $l = $sh.CreateShortcut((Yol $klasor ($t.Ad + '.lnk')))
      $l.TargetPath = $t.Hedef
      $l.Arguments = $t.Arg
      $l.WorkingDirectory = $yonetim
      $l.IconLocation = $t.Simge
      $l.Description = $t.Aciklama
      $l.WindowStyle = 1
      $l.Save()
    }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
}

function Yerel-IPler {
  $sonuc = New-Object System.Collections.Generic.List[string]
  try {
    foreach ($ni in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($ni.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up) { continue }
      if ($ni.NetworkInterfaceType -eq [Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }
      $oz = $ni.GetIPProperties()
      $gecit = @($oz.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
      if ($gecit.Count -eq 0) { continue }
      foreach ($u in $oz.UnicastAddresses) { if ($u.Address.AddressFamily -eq 'InterNetwork') { $sonuc.Add($u.Address.ToString()) } }
    }
  } catch { }
  , $sonuc.ToArray()
}

# Panelin "Telefondan erişim" ayarı açık mı? (yonetim-ayarlari.json; dosya yoksa ya da okunamazsa $false)
function Telefon-Erisimi-Acik([string]$hedefYonetim) {
  $yol = Yol $hedefYonetim 'yonetim-ayarlari.json'
  try {
    if (-not [IO.File]::Exists($yol)) { return $false }
    $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($yol, [Text.Encoding]::UTF8))
    $p = $j.PSObject.Properties['TelefonErisimi']
    return ($p -and $p.Value -is [bool] -and $p.Value)
  } catch { return $false }
}

# Paneli bu pencerenin yetkisiyle başlatır (çalışma klasörü _yonetim). Start-Process kullanılmaz: Windows PowerShell 5.1
# çalışma klasörünü joker karakterli yol sayar ve klasör adında [ ] varsa paneli başlatamaz.
function Paneli-Baslat([string]$panelExe, [string]$yonetim, [string]$argumanlar) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($panelExe)
  $psi.Arguments = $argumanlar
  $psi.WorkingDirectory = $yonetim
  $psi.UseShellExecute = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  if ($p) { $p.Dispose() }
}

# Telefondan erişim açıkken panel hep çalışmalı; güncelleme sırasında kapatılan panel arka planda yeniden açılır.
function Panel-Arka-Planda([string]$panelExe, [string]$yonetim) {
  try {
    if (@(Surecler 'SunucuPaneli' $panelExe).Count -gt 0) { return }
    Paneli-Baslat $panelExe $yonetim '--tarayici-yok'
    Bilgi 'Telefondan erişim açık olduğu için panel arka planda yeniden başlatıldı.'
  } catch { Uyari ('Panel arka planda başlatılamadı: ' + $_.Exception.Message + '. Telefonlar için paneli bir kez açın.') }
}

function Ozet-Satiri([string]$etiket, [string]$deger, [string]$renk) {
  Write-Host ('  ' + $etiket.PadRight(19) + ': ') -NoNewline
  if ($renk) { Write-Host $deger -ForegroundColor $renk } else { Write-Host $deger }
}

# ---------------------------------------------------------------- Ana akış

function Kurulum-Yap {
  Write-Host '=== Minecraft Sunucu Paneli: kurulum ===' -ForegroundColor Green
  Ortam-Denetle

  Adim 1 'Kurulum klasörü'
  $hedef = Klasor-Belirle
  $yonetim = Yol $hedef '_yonetim'
  $sunucuExe = Yol $hedef 'bedrock_server.exe'
  $panelExe = Yol $yonetim 'SunucuPaneli.exe'
  Tamam ('Klasör: ' + $hedef)

  Adim 2 'Hazırlık'
  $guncelleme = Kurulum-Mu $hedef
  if ($guncelleme) {
    Bilgi 'Bu klasörde bir kurulum var: GÜNCELLEME yapılacak.'
    Soluk 'Yalnızca uygulama dosyaları yenilenir; dünyalar, yedekler, ayarlar, kayıtlar ve durum dosyaları korunur.'
    Calisma-Denetle $hedef
  } else {
    Bilgi 'Yeni kurulum yapılacak.'
  }
  $bos = (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($hedef))).AvailableFreeSpace
  if ($bos -lt $EnAzBosAlan) { Uyari ('Sürücüde yalnızca {0:N1} GB boş alan var; sunucu, dünyalar ve yedekler için en az 2 GB önerilir.' -f ($bos / 1GB)) }
  if ($hedef.Length -gt $UzunYolSiniri) { Uyari ('Klasör yolu uzun (' + $hedef.Length + ' karakter). Sunucu dosyalarında "yol çok uzun" hatası alınabilir; ' + $VarsayilanKlasor + ' gibi kısa bir yol önerilir.') }
  foreach ($od in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) {
    if ($od -and (Altinda $hedef $od)) { Uyari 'Klasör OneDrive içinde. Eşitleme, dünya dosyalarını kilitleyip sunucuyu bozabilir; OneDrive dışında bir klasör önerilir.'; break }
  }
  $sunucuVar = [IO.File]::Exists($sunucuExe)
  $indirilecek = (-not $sunucuVar -and -not $SunucuIndirme)
  if ($indirilecek) { Eula-Onayla }
  if (-not $Sessiz) {
    Write-Host ''
    $islem = 'yeni kurulum'
    if ($guncelleme) { $islem = 'güncelleme (dünyalar, yedekler ve ayarlar korunur)' }
    $sunucuMetni = 'zaten kurulu'
    if ($indirilecek) { $sunucuMetni = 'minecraft.net''ten indirilecek' }
    elseif (-not $sunucuVar) { $sunucuMetni = 'indirilmeyecek (-SunucuIndirme)' }
    $gdMetni = 'denetlenecek (gerekirse yönetici izni istenir)'
    if ($GuvenlikDuvariAtla) { $gdMetni = 'atlanacak' }
    $kisayolMetni = 'masaüstüne oluşturulacak'
    if ($KisayolAtla) { $kisayolMetni = 'atlanacak' }
    Ozet-Satiri 'Klasör' $hedef
    Ozet-Satiri 'İşlem' $islem
    Ozet-Satiri 'Minecraft sunucusu' $sunucuMetni
    Ozet-Satiri 'Güvenlik duvarı' $gdMetni
    Ozet-Satiri 'Kısayollar' $kisayolMetni
    if (-not (Sor-EH 'Devam edilsin mi?' $true)) { Vazgec 'Kurulum yapılmadı; hiçbir değişiklik yapılmadı.' }
  }

  Adim 3 'Uygulama dosyaları'
  if ($guncelleme) { Calisma-Denetle $hedef }
  if (-not [IO.Directory]::Exists($yonetim)) { [void][IO.Directory]::CreateDirectory($yonetim) }
  if (Panel-Durdur $panelExe) { Bilgi 'Açık olan panel kapatıldı (sunucuyu etkilemez).' }
  $liste = Uygulama-Listesi
  Dosyalari-Kopyala $yonetim $liste
  Tamam ($liste.Count.ToString() + ' dosya kopyalandı ve doğrulandı: ' + $yonetim)

  Adim 4 'Minecraft sunucusu'
  $indirildi = $false
  if ([IO.File]::Exists($sunucuExe)) {
    Tamam ('Zaten kurulu (sürüm ' + (Get-Item -LiteralPath $sunucuExe).VersionInfo.FileVersion + '). Güncellemek için panelde Sürüm kartını kullanın.')
  } elseif ($SunucuIndirme -or -not $indirilecek) {
    # İndirme yalnızca 2. adımda lisans kabul edildiyse yapılır.
    Uyari 'Minecraft sunucusu indirilmedi (-SunucuIndirme). Kurmak için kurulumu bu seçenek olmadan aynı klasörle yeniden çalıştırın.'
  } else {
    Bilgi 'minecraft.net''ten indiriliyor; internet hızına göre birkaç dakika sürebilir.'
    & $PsExe -NoProfile -ExecutionPolicy Bypass -File (Yol $yonetim 'guncelle.ps1') -IlkKurulum
    $kod = $LASTEXITCODE
    if ($kod -ne 0 -or -not [IO.File]::Exists($sunucuExe)) {
      Hata ('Minecraft sunucusu indirilemedi ya da kurulamadı (çıkış kodu ' + $kod + '). Ayrıntılar yukarıda ve ' + (Yol $yonetim 'loglar') + ' klasöründe. İnternet bağlantınızı denetleyip kurulumu aynı klasörle yeniden çalıştırın.')
    }
    $indirildi = $true
    Tamam ('Minecraft sunucusu kuruldu (sürüm ' + (Get-Item -LiteralPath $sunucuExe).VersionInfo.FileVersion + ').')
  }
  if ($indirildi) {
    $ad = Sunucu-Adi-Sor
    try {
      Sunucu-Adini-Yaz $yonetim $ad
      if ((Ayar-Degeri (Yol $hedef 'server.properties') 'server-name') -ne $ad) { throw 'server.properties''te değer görünmüyor.' }
      Tamam ('Sunucu adı: ' + $ad)
    } catch {
      Uyari ('Sunucu adı yazılamadı (' + $_.Exception.Message + '). Panelin "Sunucu ayarları" kartından değiştirebilirsiniz.')
    }
  }

  Adim 5 'Panel'
  $derle = Yol $yonetim 'kaynak\derle.ps1'
  $once = (Get-Date).AddSeconds(-2)
  Bilgi 'SunucuPaneli.exe derleniyor...'
  & $PsExe -NoProfile -ExecutionPolicy Bypass -File $derle
  $kod = $LASTEXITCODE
  if ($kod -ne 0) {
    Hata ('Panel derlenemedi (derle.ps1 çıkış kodu ' + $kod + '). Derleyicinin hata satırları yukarıda. Uygulama dosyaları kopyalandı ama panel güncel değil; depoyu yeniden indirip kurulumu tekrarlayın.')
  }
  if (-not [IO.File]::Exists($panelExe) -or [IO.File]::GetLastWriteTime($panelExe) -lt $once) {
    Hata ('Derleme bitti ama ' + $panelExe + ' oluşmadı ya da yenilenmedi.')
  }
  Tamam ('Panel hazır: ' + $panelExe)

  Adim 6 'Güvenlik duvarı'
  $gd = Guvenlik-Duvari-Adimi $hedef

  Adim 7 'Masaüstü kısayolları'
  $kisayol = 'atlandı'
  $kisayolVar = $false
  if ($KisayolAtla) {
    Soluk 'Atlandı (-KisayolAtla).'
  } else {
    try {
      $masaustu = [Environment]::GetFolderPath('Desktop')
      Kisayollari-Olustur $masaustu $hedef
      $kisayol = 'masaüstünde: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat'
      $kisayolVar = $true
      Tamam ('Oluşturuldu: ' + $masaustu)
    } catch {
      $kisayol = 'oluşturulamadı'
      Uyari ('Kısayollar oluşturulamadı: ' + $_.Exception.Message)
    }
  }

  Adim 8 'Bitti'
  Write-Host ''
  Write-Host '  Kurulum tamamlandı.' -ForegroundColor Green
  $islem = 'yeni kurulum'
  if ($guncelleme) { $islem = 'güncelleme (dünyalar, yedekler ve ayarlar korundu)' }
  $sunucuMetni = 'indirilmedi'
  $sunucuRenk = 'Yellow'
  if ([IO.File]::Exists($sunucuExe)) { $sunucuMetni = 'sürüm ' + (Get-Item -LiteralPath $sunucuExe).VersionInfo.FileVersion; $sunucuRenk = '' }
  $gdRenk = ''
  if ($gd -ne 'hazır') { $gdRenk = 'Yellow' }
  Ozet-Satiri 'Klasör' $hedef
  Ozet-Satiri 'İşlem' $islem
  Ozet-Satiri 'Minecraft sunucusu' $sunucuMetni $sunucuRenk
  Ozet-Satiri 'Panel' ($PanelAdresi + ' (telefondan açmak için: panel > Telefondan erişim)')
  Ozet-Satiri 'Güvenlik duvarı' $gd $gdRenk
  Ozet-Satiri 'Kısayollar' $kisayol
  Write-Host ''
  Bilgi 'Sunucuyu masaüstündeki "Sunucuyu Başlat" kısayoluyla ya da panelden başlatın.'
  Bilgi 'Telefonlardan (aynı Wi-Fi ağında): Minecraft > Oyna > Arkadaşlar > LAN Oyunları,'
  $ipler = Yerel-IPler   # dizi olarak döner (boş olabilir); @() ile yeniden sarılmamalı
  $adres = 'panelde yazan IP adresi'
  if ($ipler.Count -gt 0) { $adres = $ipler -join ' ya da ' }
  Bilgi ('ya da Sunucular > Sunucu Ekle: adres ' + $adres + ', bağlantı noktası 19132.')
  if ($gd -ne 'atlandı' -and -not $script:sunucuKurallariVar) {
    Soluk 'İlk başlatmada Windows güvenlik duvarı sorarsa "Özel ağlar"ı işaretleyip "Erişime izin ver"i seçin.'
  }
  if ($script:uyarilar.Count -gt 0) {
    Write-Host ''
    Write-Host '  Dikkat edilmesi gerekenler:' -ForegroundColor Yellow
    foreach ($u in $script:uyarilar) { Write-Host ('   - ' + $u) -ForegroundColor Yellow }
  }
  $telefon = ($guncelleme -and (Telefon-Erisimi-Acik $yonetim))
  if ((-not $Sessiz -or $telefon) -and (Yonetici-Mi)) {
    # Buradan başlatılan panel bu pencerenin yönetici yetkisini devralırdı; panelin başlattığı sunucu, playit ve diğer
    # işlemler de yönetici olarak çalışırdı. Panel bu yüzden buradan açılmaz; kullanıcı onu normal yetkiyle açar.
    Write-Host ''
    $nasil = 'masaüstündeki "Sunucu Paneli" kısayoluyla'
    if (-not $kisayolVar) { $nasil = $panelExe + ' dosyasına çift tıklayarak' }
    Bilgi ('Kurulum yönetici olarak çalıştığı için panel buradan açılmadı. Paneli ' + $nasil + ' açın.')
    if ($telefon) { Uyari 'Telefondan erişim açık; telefonların panele bağlanabilmesi için paneli bu şekilde bir kez açın.' }
    Enter-Bekle 'Pencereyi kapatmak için Enter''a basın'
  } elseif (-not $Sessiz) {
    Write-Host ''
    if (Sor-EH 'Panel şimdi açılsın mı?' $true) {
      try { Paneli-Baslat $panelExe $yonetim '' }
      catch { Uyari ('Panel açılamadı: ' + $_.Exception.Message) ; Enter-Bekle 'Kapatmak için Enter''a basın' }
    } else {
      if ($telefon) { Panel-Arka-Planda $panelExe $yonetim }
      Enter-Bekle 'Pencereyi kapatmak için Enter''a basın'
    }
  } elseif ($telefon) {
    Panel-Arka-Planda $panelExe $yonetim
  }
}

# Testler için: dosya ". .\kurulum.ps1" ile yüklenirse yalnızca fonksiyonlar tanımlanır, kurulum çalışmaz.
if ($MyInvocation.InvocationName -eq '.') { return }

# Windows PowerShell 5.1 (64 bit) dışında başlatıldıysa (PowerShell 7 ya da 32 bit) orada yeniden başlatılır.
if ($PSVersionTable.PSEdition -eq 'Core' -or -not [Environment]::Is64BitProcess) {
  if (-not [Environment]::Is64BitOperatingSystem) {
    Write-Host 'HATA: Minecraft sunucusu 64 bit Windows gerektirir; bu bilgisayarda 32 bit Windows var.' -ForegroundColor Red
    exit 1
  }
  $ps = $PsExe
  if (-not [Environment]::Is64BitProcess) { $ps = [IO.Path]::Combine($env:SystemRoot, 'Sysnative\WindowsPowerShell\v1.0\powershell.exe') }
  $argumanlar = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
  foreach ($a in $PSBoundParameters.GetEnumerator()) {
    if ($a.Value -is [System.Management.Automation.SwitchParameter]) {
      if ($a.Value.IsPresent) { $argumanlar += ('-' + $a.Key) }
    } else {
      $v = [string]$a.Value
      if ($v -match '\s' -and $v.EndsWith('\')) { $v = $v.TrimEnd('\') }   # "...\" tırnak kaçışına dönüşmesin
      $argumanlar += ('-' + $a.Key)
      $argumanlar += $v
    }
  }
  & $ps @argumanlar
  exit $LASTEXITCODE
}
if ($PSVersionTable.PSVersion.Major -lt 5) {
  Write-Host 'HATA: Windows PowerShell 5.1 gerekir (Windows 10 ve 11 ile birlikte gelir).' -ForegroundColor Red
  exit 1
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { $Host.UI.RawUI.WindowTitle = 'Minecraft Sunucu Paneli - Kurulum' } catch { }

$cikisKodu = 0
try {
  Kurulum-Yap
} catch [System.OperationCanceledException] {
  Write-Host ''
  Write-Host ('İPTAL: ' + $_.Exception.Message) -ForegroundColor Yellow
  $cikisKodu = 1
} catch [System.ApplicationException] {
  Write-Host ''
  Write-Host ('HATA: ' + $_.Exception.Message) -ForegroundColor Red
  $cikisKodu = 1
} catch {
  Write-Host ''
  Write-Host ('HATA: ' + $_.Exception.Message + ' (kurulum.ps1 satır ' + $_.InvocationInfo.ScriptLineNumber + ')') -ForegroundColor Red
  $cikisKodu = 1
}
exit $cikisKodu

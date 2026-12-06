# Bedrock Server Panel (Sunucu Paneli) 2.1 - kurulum ve güncelleme.
#
# Kurulum.cmd'ye çift tıklayarak çalıştırın; yönetici olarak çalıştırmanız gerekmez.
#   0. Kurulumun dilini sorar (Türkçe / English); panel de bu dille kurulur.
#   1. Kurulum klasörünü seçtirir (önerilen: C:\mcserver).
#   2. Klasörde zaten bir kurulum varsa "güncelleme" yapar: yalnızca uygulama dosyaları yenilenir;
#      dünyalar, yedekler, ayarlar, kayıtlar ve durum dosyalarına dokunulmaz.
#   3. Uygulama dosyalarını (_yonetim) kurulum klasörüne kopyalar (baytı baytına, kodlama değişmez) ve panelin dil ve
#      güç planı ayarlarını yazar (yeni kurulumda; güncellemede yalnızca eksik olanları).
#   4. Minecraft sunucusu (Bedrock Dedicated Server) yoksa lisans onayından sonra minecraft.net'ten indirir.
#   5. Paneli (SunucuPaneli.exe) Windows'ta hazır bulunan .NET Framework derleyicisiyle derler.
#   6. Güvenlik duvarı kurallarını denetler; gerekirse tek bir yönetici izniyle ekler.
#   7. Masaüstüne kısayolları oluşturur (bu kurulumun iki dildeki eski kısayollarının yerine).
#   8. Özet gösterir ve isterseniz paneli açar (kurulum yönetici olarak çalışıyorsa açmaz).
#
# Seçenekler (hepsi isteğe bağlı):
#   -Dil tr|en            Kurulumun ve panelin dili; verilmezse en başta sorulur (-Sessiz ile Windows'un dili kullanılır).
#   -Klasor <yol>         Klasör seçme penceresini atlar.
#   -Sessiz               Soru sormaz, varsayılanları kullanır (sunucu indirilecekse -EulaKabul de gerekir).
#   -EulaKabul            Minecraft lisansını (EULA) ve Microsoft Gizlilik Bildirimi'ni kabul ettiğinizi belirtir.
#   -SunucuIndirme        Minecraft sunucusunu indirmez (deneme ya da çevrimdışı kurulum için).
#   -GuvenlikDuvariAtla   Güvenlik duvarı adımını atlar.
#   -KisayolAtla          Masaüstü kısayollarını oluşturmaz.
# Örnek:  Kurulum.cmd -Klasor D:\Oyunlar\mcserver -Dil en
[CmdletBinding()]
param(
  [ValidateSet('tr', 'en')]
  [string]$Dil,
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
  Write-Host 'ERROR: kurulum.ps1 was read incorrectly (UTF-8 BOM missing). Download the file again.' -ForegroundColor Red
  exit 1
}

# ---------------------------------------------------------------- Sabitler

$UrunAdi             = 'Bedrock Server Panel'
$Surum               = '2.1'
$VarsayilanKlasor    = 'C:\mcserver'
$VarsayilanSunucuAdi = 'Minecraft Sunucusu'
$VarsayilanSunucuAdiEn = 'Minecraft Server'
$GrupAdi             = 'Minecraft Sunucu Paneli'            # güvenlik duvarı kural grubu (değişmez; panel de bu adı kullanır)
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

# bedrock_server.exe için istenen gelen kuralları (hepsi $GrupAdi grubunda). Kural adları iki dilde de aynıdır (panel ve
# eski kurulumlar bu adlarla oluşturdu).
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
$script:panelDili = $null             # Ayarlar-Adimi doldurur: panelin dili ('tr' / 'en'); bilinmiyorsa $null

# ---------------------------------------------------------------- Dil

# Kurulumun dili: 'tr' ya da 'en' (Dil-Belirle seçer; dosya testler için nokta ile yüklenince 'tr' kalır).
$script:KurulumDili = 'tr'
$script:DilSecildi = $false   # dil -Dil ile verildi ya da soruya yanıt verildi (sessiz kurulumun varsayılanı değil)

# Kurulum diline göre metnin Türkçesi ya da İngilizcesi.
function Metin([string]$tr, [string]$en) {
  if ($script:KurulumDili -ceq 'en') { return $en }
  return $tr
}

# Windows'un görüntü dili Türkçe ise 'tr', değilse 'en'.
function Varsayilan-Dil {
  $k = ''
  try { $k = [string](Get-UICulture).TwoLetterISOLanguageName } catch { }
  if ($k -ieq 'tr') { return 'tr' }
  return 'en'
}

function Dil-Adi([string]$d) {
  if ($d -ceq 'en') { return 'English' }
  return 'Türkçe'
}

# -Dil verildiyse o kullanılır. Verilmediyse en başta (iki dilde) sorulur; önerilen, Windows'un dilidir.
# -Sessiz ile sormadan Windows'un dili kullanılır.
function Dil-Belirle {
  if ($Dil) { $script:KurulumDili = $Dil.ToLowerInvariant(); $script:DilSecildi = $true; return }
  $v = Varsayilan-Dil
  $script:KurulumDili = $v
  $script:DilSecildi = $false
  if ($Sessiz) { return }
  $vNo = '2'
  if ($v -eq 'tr') { $vNo = '1' }
  Write-Host ''
  Write-Host '  Kurulum dili / Setup language' -ForegroundColor Cyan
  Write-Host '    1 = Türkçe'
  Write-Host '    2 = English'
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  Seçiminiz / Your choice [' + $vNo + ']')
    if ($null -eq $c) { return }
    $c = $c.Trim().Replace([string][char]0x130, 'i').ToLowerInvariant()
    if ($c -eq '') { $script:DilSecildi = $true; return }
    if (@('1', 'tr', 't', 'türkçe', 'turkce', 'turkish') -contains $c) { $script:KurulumDili = 'tr'; $script:DilSecildi = $true; return }
    if (@('2', 'en', 'english', 'ingilizce') -contains $c) { $script:KurulumDili = 'en'; $script:DilSecildi = $true; return }
    Write-Host '  1 ya da 2 yazın. / Please type 1 or 2.' -ForegroundColor Yellow
  }
}

# ---------------------------------------------------------------- Ekran çıktısı ve sorular

function Adim([int]$no, [string]$baslik) {
  Write-Host ''
  Write-Host ('[' + $no + '/8] ' + $baslik) -ForegroundColor Cyan
}
function Bilgi([string]$m) { Write-Host ('  ' + $m) }
function Soluk([string]$m) { Write-Host ('  ' + $m) -ForegroundColor DarkGray }
function Tamam([string]$m) { Write-Host ('  ' + $m) -ForegroundColor Green }
function Uyari([string]$m) {
  Write-Host ('  ' + (Metin 'UYARI: ' 'WARNING: ') + $m) -ForegroundColor Yellow
  $script:uyarilar.Add($m)
}
# Beklenen hatalar ApplicationException, kullanıcının vazgeçmesi OperationCanceledException olarak fırlatılır.
function Hata([string]$m) { throw (New-Object System.ApplicationException($m)) }
function Vazgec([string]$m) { throw (New-Object System.OperationCanceledException($m)) }

# E/H sorusu. Boş yanıt = varsayılan. -Sessiz ile hiç sormadan varsayılanı döner. İki dildeki yanıtlar da kabul edilir.
function Sor-EH([string]$soru, [bool]$varsayilan) {
  if ($Sessiz) { return $varsayilan }
  $ek = Metin '(e/H)' '(y/N)'
  if ($varsayilan) { $ek = Metin '(E/h)' '(Y/n)' }
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  ' + $soru + ' ' + $ek)
    if ($null -eq $c) { return $varsayilan }
    $c = $c.Trim().ToLowerInvariant()
    if ($c -eq '') { return $varsayilan }
    if (@('e', 'evet', 'y', 'yes') -contains $c) { return $true }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { return $false }
    Write-Host ('  ' + (Metin 'Lütfen E (evet) ya da H (hayır) yazın.' 'Please type Y (yes) or N (no).')) -ForegroundColor Yellow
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

# Kurulum klasörü olarak kullanılamayacak yollar için (kurulum dilinde) bir neden döner; uygunsa $null.
function Klasor-Denetle([string]$tam) {
  if (-not $tam) { return (Metin 'Klasör yolu geçersiz.' 'The folder path is not valid.') }
  if ($tam.StartsWith('\\')) { return (Metin 'Ağ klasörüne (\\...) kurulum yapılamaz; bu bilgisayardaki bir klasörü seçin.' 'Cannot install to a network folder (\\...); choose a folder on this computer.') }
  # [ ] içeren yollar: Windows PowerShell 5.1 bunları joker karakter sayar. Eşi olmayan [ varsa "powershell -File" (derleme,
  # kısayollar, sunucu) hiç çalışmaz; [..] başka bir klasörün adına uyuyorsa -File ve nokta ile yükleme o klasördeki betiği çalıştırır.
  if ($tam.IndexOfAny('[]'.ToCharArray()) -ge 0) {
    $m = Metin ('Klasör yolunda köşeli parantez ([ ya da ]) olamaz: ' + $tam + '. Windows PowerShell bu karakterleri joker karakter sayar; ' +
                'böyle bir klasörde sunucu ve panel başlatılamayabilir ya da başka bir klasördeki dosyalar çalıştırılabilir.') `
               ('The folder path cannot contain square brackets ([ or ]): ' + $tam + '. Windows PowerShell treats these characters as wildcards; ' +
                'in such a folder the server and the panel may fail to start, or files in another folder may be run.')
    if (Kurulum-Mu $tam) {
      return ($m + (Metin (' Bu kurulumu güncellemek için: sunucuyu kapatın; panelde Telefondan erişim açıksa kapatın; panel penceresini ' +
                           'kapatıp panelin kendiliğinden kapanması için yaklaşık 10 dakika bekleyin (ya da Görev Yöneticisi > Ayrıntılar ' +
                           'sekmesinde SunucuPaneli.exe''yi sonlandırın); sonra klasörü köşeli parantez içermeyen bir adla yeniden adlandırın ' +
                           've kurulumu o klasörle yeniden çalıştırın.') `
                          (' To update this installation: stop the server; turn off Phone access in the panel if it is on; close the panel ' +
                           'window and wait about 10 minutes for the panel to exit on its own (or end SunucuPaneli.exe on the Details tab ' +
                           'of Task Manager); then rename the folder to a name without square brackets and run setup again with that folder.')))
    }
    return ($m + (Metin (' Köşeli parantez içermeyen bir klasör seçin (örn. ' + $VarsayilanKlasor + ').') (' Choose a folder without square brackets (e.g. ' + $VarsayilanKlasor + ').')))
  }
  $kok = [IO.Path]::GetPathRoot($tam)
  if (-not $kok -or $kok.Length -lt 3 -or $kok[1] -ne ':') { return ((Metin 'Klasör yolu geçersiz: ' 'The folder path is not valid: ') + $tam) }
  $surucu = New-Object IO.DriveInfo($kok)
  if ($surucu.DriveType -eq [IO.DriveType]::NoRootDirectory -or -not $surucu.IsReady) { return ((Metin 'Sürücü bulunamadı ya da hazır değil: ' 'Drive not found or not ready: ') + $kok) }
  if ($surucu.DriveType -eq [IO.DriveType]::Network) { return (Metin 'Ağ sürücüsüne kurulum yapılamaz; bu bilgisayardaki bir sürücüyü seçin.' 'Cannot install to a network drive; choose a drive on this computer.') }
  if ($surucu.DriveType -eq [IO.DriveType]::CDRom) { return (Metin 'CD/DVD sürücüsüne kurulum yapılamaz.' 'Cannot install to a CD/DVD drive.') }
  if (Kok-Mu $tam) {
    return (Metin ('Sürücünün köküne (' + $kok + ') doğrudan kurulum yapılamaz; içinde bir klasör seçin (örn. ' + (Yol $kok 'mcserver') + ').') `
                  ('Cannot install directly to the root of a drive (' + $kok + '); choose a folder inside it (e.g. ' + (Yol $kok 'mcserver') + ').'))
  }
  foreach ($korunan in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:windir)) {
    if ($korunan -and (Altinda $tam ([IO.Path]::GetFullPath($korunan)))) {
      return (Metin ('Program Files ve Windows klasörlerine (' + $korunan + ') kurulum yapılamaz. Örneğin ' + $VarsayilanKlasor + ' seçin.') `
                    ('Cannot install to the Program Files or Windows folders (' + $korunan + '). Choose ' + $VarsayilanKlasor + ', for example.'))
    }
  }
  if (Altinda $tam $Depo) {
    return (Metin ('Kurulum, indirdiğiniz uygulama klasörünün (' + $Depo + ') kendisine ya da içine yapılamaz. Başka bir klasör seçin (örn. ' + $VarsayilanKlasor + ').') `
                  ('Cannot install into the downloaded app folder (' + $Depo + ') or a folder inside it. Choose another folder (e.g. ' + $VarsayilanKlasor + ').'))
  }
  if ([IO.File]::Exists($tam)) { return ((Metin 'Bu yol bir dosya; bir klasör seçin: ' 'This path is a file; choose a folder: ') + $tam) }
  $ust = [IO.Path]::GetDirectoryName($tam)
  while ($ust) {
    if (Kurulum-Mu $ust) {
      return (Metin ('Bu klasör başka bir sunucu kurulumunun (' + $ust + ') içinde. O kurulumun kendi klasörünü ya da başka bir klasör seçin.') `
                    ('This folder is inside another server installation (' + $ust + '). Choose that installation''s own folder or another folder.'))
    }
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
    $dlg.Description = Metin ('Sunucunun kurulacağı klasörü seçin (önerilen: ' + $VarsayilanKlasor + '). Yeni bir klasör için "Yeni Klasör Oluştur"u kullanın.') `
                             ('Choose the folder to install the server in (recommended: ' + $VarsayilanKlasor + '). Use "Make New Folder" for a new folder.')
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
      Hata (Metin ('Klasör boş değil ve içinde bir sunucu kurulumu da yok: ' + $tam + '. Boş bir klasör ya da yeni bir klasör adı verin (örn. ' + (Yol $tam 'mcserver') + ').') `
                  ('The folder is not empty and contains no server installation: ' + $tam + '. Give an empty folder or a new folder name (e.g. ' + (Yol $tam 'mcserver') + ').'))
    }
    return $tam
  }
  if ($Sessiz) {
    $neden = Klasor-Denetle $VarsayilanKlasor
    if ($neden) { Hata $neden }
    if (-not (Kurulum-Mu $VarsayilanKlasor) -and -not (Klasor-Bos $VarsayilanKlasor)) {
      Hata (Metin ($VarsayilanKlasor + ' boş değil ve içinde bir sunucu kurulumu yok. -Klasor ile başka bir klasör verin.') `
                  ($VarsayilanKlasor + ' is not empty and contains no server installation. Give another folder with -Klasor.'))
    }
    return $VarsayilanKlasor
  }
  Bilgi (Metin 'Kurulum klasörünü seçmeniz için bir pencere açılıyor (görmüyorsanız görev çubuğuna bakın).' 'A window is opening for you to choose the install folder (if you do not see it, check the taskbar).')
  Soluk (Metin ('Önerilen: ' + $VarsayilanKlasor + '. Var olan bir kurulumu güncellemek için o kurulumun klasörünü seçin.') `
               ('Recommended: ' + $VarsayilanKlasor + '. To update an existing installation, choose that installation''s folder.'))
  $baslangic = $VarsayilanKlasor
  if (-not [IO.Directory]::Exists($baslangic)) { $baslangic = $env:SystemDrive + '\' }
  for ($deneme = 0; $deneme -lt 10; $deneme++) {
    $secim = $null
    try {
      $secim = Klasor-Penceresi $baslangic
      if (-not $secim) { Vazgec (Metin 'Klasör seçilmedi; kurulum yapılmadı.' 'No folder was chosen; nothing was installed.') }
    } catch [System.OperationCanceledException] {
      throw
    } catch {
      Soluk ((Metin 'Klasör seçme penceresi açılamadı (' 'Could not open the folder picker (') + $_.Exception.Message + ').')
      $secim = Read-Host ('  ' + (Metin 'Kurulum klasörü' 'Install folder') + ' [' + $VarsayilanKlasor + ']')
      if (-not $secim) { $secim = $VarsayilanKlasor }
    }
    $tam = Yol-Coz $secim
    $neden = $null
    if ($tam -and -not (Kok-Mu $tam)) { $neden = Klasor-Denetle $tam }   # yasak klasörler doğrudan reddedilir
    if (-not $neden -and $tam -and -not (Kurulum-Mu $tam) -and ((Kok-Mu $tam) -or -not (Klasor-Bos $tam))) {
      # Sürücü kökü ya da dolu bir klasör (Belgeler gibi) seçildiyse dosyalar oraya saçılmasın: içinde ayrı bir klasör açılır.
      $neden0 = Metin 'Seçilen klasör boş değil' 'The chosen folder is not empty'
      if (Kok-Mu $tam) { $neden0 = Metin 'Sürücünün köküne doğrudan kurulmaz' 'Setup does not install directly to the root of a drive' }
      $tam = Yol $tam 'mcserver'
      Bilgi ($neden0 + (Metin '; kurulum şu klasöre yapılacak: ' '; installing to this folder instead: ') + $tam)
    }
    if (-not $neden) { $neden = Klasor-Denetle $tam }
    if (-not $neden -and -not (Kurulum-Mu $tam) -and -not (Klasor-Bos $tam)) {
      $neden = (Metin 'Klasör boş değil ve içinde bir sunucu kurulumu yok: ' 'The folder is not empty and contains no server installation: ') + $tam
    }
    if (-not $neden) { return $tam }
    Write-Host ('  ' + $neden) -ForegroundColor Red
    Bilgi (Metin 'Lütfen başka bir klasör seçin.' 'Please choose another folder.')
    if ($tam -and [IO.Directory]::Exists($tam)) { $baslangic = $tam }
  }
  Hata (Metin 'Geçerli bir kurulum klasörü seçilmedi.' 'No valid install folder was chosen.')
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
  if ([Environment]::OSVersion.Version.Major -lt 10) { Hata (Metin 'Bu uygulama Windows 10 ya da Windows 11 gerektirir.' 'This app requires Windows 10 or Windows 11.') }
  if (-not [IO.Directory]::Exists($Kaynak)) {
    Hata (Metin ('Uygulama dosyaları bulunamadı: ' + $Kaynak + '. ZIP dosyasını önce "Tümünü ayıkla" ile bir klasöre çıkarın ve Kurulum.cmd''yi o klasörden çalıştırın.') `
                ('App files not found: ' + $Kaynak + '. First extract the ZIP file to a folder with "Extract All", then run Kurulum.cmd from that folder.'))
  }
  foreach ($g in $GerekliDosyalar) {
    if (-not [IO.File]::Exists((Yol $Kaynak $g))) { Hata (Metin ('Uygulama dosyası eksik: _yonetim\' + $g + '. Depoyu yeniden indirin.') ('App file missing: _yonetim\' + $g + '. Download the repository again.')) }
  }
  if (-not [IO.File]::Exists($Csc)) {
    Hata (Metin ('.NET Framework 4 derleyicisi bulunamadı (' + $Csc + '). Windows Update ile .NET Framework 4.8''i kurup yeniden deneyin.') `
                ('The .NET Framework 4 compiler was not found (' + $Csc + '). Install .NET Framework 4.8 with Windows Update and try again.'))
  }
  foreach ($f in @(Get-ChildItem -LiteralPath $Kaynak -File -Recurse | Where-Object { $_.Extension -ieq '.ps1' })) {
    if (-not (Bom-Var $f.FullName)) {
      Uyari ($f.Name + (Metin ' UTF-8 BOM olmadan kaydedilmiş; içindeki Türkçe metinler bozuk görünebilir.' ' was saved without a UTF-8 BOM; its non-English characters may display incorrectly.'))
    }
  }
  if (Yonetici-Mi) {
    Uyari (Metin 'Kurulum yönetici olarak çalışıyor; buna gerek yok (Kurulum.cmd''ye normal çift tıklamak yeterli). Kısayollar bu yönetici hesabının masaüstüne oluşturulur ve panel kurulumun sonunda açılmaz.' `
                 'Setup is running as administrator; this is not needed (a normal double-click on Kurulum.cmd is enough). The shortcuts are created on this administrator account''s desktop and the panel is not opened at the end of setup.')
  }
}

# Güncelleme modunda: o kurulumun sunucusu, güncellemesi ya da geri yüklemesi sürüyorsa durur.
function Calisma-Denetle([string]$hedef) {
  $exe = Yol $hedef 'bedrock_server.exe'
  if ((Mutex-Var $HostMutexAdi) -or @(Surecler 'bedrock_server' $exe).Count -gt 0) {
    Hata (Metin ('Minecraft sunucusu şu anda çalışıyor. Önce "' + (Kisayol-Adi 'kapat') + '" ile ya da panelden kapatın, sonra kurulumu yeniden çalıştırın.') `
                ('The Minecraft server is running right now. Stop it first with "' + (Kisayol-Adi 'kapat') + '" or from the panel, then run setup again.'))
  }
  if (Mutex-Var $GuncellemeMutexAdi) { Hata (Metin 'Minecraft sunucusu şu anda güncelleniyor. Güncelleme bitince kurulumu yeniden çalıştırın.' 'The Minecraft server is being updated right now. Run setup again when the update has finished.') }
  if (Mutex-Var $BakimMutexAdi) { Hata (Metin 'Şu anda bir yedek geri yükleniyor. Bitince kurulumu yeniden çalıştırın.' 'A backup is being restored right now. Run setup again when it has finished.') }
}

# Bu kuruluma ait açık paneli kapatır (sunucuyu etkilemez). Kapatılan varsa $true.
function Panel-Durdur([string]$panelExe) {
  $acik = @(Surecler 'SunucuPaneli' $panelExe)
  if ($acik.Count -eq 0) { return $false }
  foreach ($p in $acik) { try { $p.Kill() } catch { } }
  foreach ($p in $acik) { try { [void]$p.WaitForExit(10000) } catch { } }
  if (@(Surecler 'SunucuPaneli' $panelExe).Count -gt 0) {
    Hata (Metin 'Açık olan Sunucu Paneli kapatılamadı. Paneli kapatıp (gerekirse Görev Yöneticisi''nden "SunucuPaneli") kurulumu yeniden çalıştırın.' `
                'Could not close the open Server Panel. Close the panel (if needed, end "SunucuPaneli" in Task Manager) and run setup again.')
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
    if ((Ozet-Al $k) -ne (Ozet-Al $h)) { Hata ((Metin 'Dosya doğru kopyalanamadı: _yonetim\' 'Could not copy the file correctly: _yonetim\') + $g) }
  }
}

# ---------------------------------------------------------------- Panel ayarları (dil ve güç planı)

# yonetim-ayarlari.json'daki anahtarlar ve değerleri (hashtable; dosya yoksa ya da boşsa boş). Dosya var ama bir JSON
# nesnesi değilse fırlatır (içindeki ayarlar bozulmasın diye o zaman hiçbir şey yazılmaz).
function Ayar-Anahtarlari([string]$hedefYonetim) {
  $h = @{}
  $yol = Yol $hedefYonetim 'yonetim-ayarlari.json'
  if (-not [IO.File]::Exists($yol)) { return $h }
  $metin = [IO.File]::ReadAllText($yol, [Text.Encoding]::UTF8)
  if ([string]::IsNullOrWhiteSpace($metin)) { return $h }
  $j = ConvertFrom-Json -InputObject $metin
  if ($j -isnot [Management.Automation.PSCustomObject]) { throw (Metin 'yonetim-ayarlari.json beklenmeyen biçimde' 'yonetim-ayarlari.json has an unexpected format') }
  foreach ($p in $j.PSObject.Properties) { $h[$p.Name] = $p.Value }
  return $h
}

# Kurulumun yazacağı ayarlar ($mevcut: dosyadaki anahtarlar; $oncekiKurulum: kopyalamadan önce _yonetim\ortak.ps1 vardı).
#  Yeni kurulum: Dil = kurulum dili, GucPlaniDegistir = false (güç planına dokunulmaz; panelden açılabilir).
#  Güncelleme: var olan Dil korunur; Dil yoksa (2.1 öncesi, Türkçe) yalnızca dil açıkça seçildiyse kurulum dili yazılır.
#    GucPlaniDegistir yoksa true yazılır: eski sürümler güç planını hep değiştiriyordu, o kurulum eskisi gibi çalışır.
function Yazilacak-Ayarlar([hashtable]$mevcut, [bool]$oncekiKurulum) {
  $yaz = [ordered]@{}
  if (-not $oncekiKurulum) {
    $yaz['Dil'] = $script:KurulumDili
    $yaz['GucPlaniDegistir'] = $false
    return $yaz
  }
  if (-not $mevcut.ContainsKey('Dil') -and $script:DilSecildi) { $yaz['Dil'] = $script:KurulumDili }
  if (-not $mevcut.ContainsKey('GucPlaniDegistir')) { $yaz['GucPlaniDegistir'] = $true }
  return $yaz
}

# Kurulan ortak.ps1'deki Yonetim-Ayari-Yaz ile yazılır (oku-değiştir-yaz, dosya bir an bile yarım kalmaz; diğer
# anahtarlar korunur); Sunucu-Adini-Yaz gibi ayrı bir kapsamda yüklenir.
function Yonetim-Ayarlarini-Yaz([string]$hedefYonetim, [Collections.IDictionary]$degerler) {
  & {
    param($ortakBetik, $d)
    . $ortakBetik
    if (-not (Get-Command Yonetim-Ayari-Yaz -CommandType Function -ErrorAction SilentlyContinue)) { throw (Metin 'ortak.ps1 içinde Yonetim-Ayari-Yaz bulunamadı.' 'Yonetim-Ayari-Yaz was not found in ortak.ps1.') }
    Yonetim-Ayari-Yaz $d | Out-Null
  } (Yol $hedefYonetim 'ortak.ps1') $degerler
}

function Ayarlar-Adimi([string]$hedefYonetim, [bool]$oncekiKurulum) {
  $script:panelDili = $null
  $mevcut = $null
  try {
    $mevcut = Ayar-Anahtarlari $hedefYonetim
    $yaz = Yazilacak-Ayarlar $mevcut $oncekiKurulum
    if ($yaz.Count -gt 0) {
      Yonetim-Ayarlarini-Yaz $hedefYonetim $yaz
      $mevcut = Ayar-Anahtarlari $hedefYonetim
      foreach ($k in @($yaz.Keys)) {
        if (-not $mevcut.ContainsKey($k) -or $mevcut[$k] -isnot $yaz[$k].GetType() -or $mevcut[$k] -ne $yaz[$k]) {
          throw ((Metin 'yazılan değer dosyada görünmüyor: ' 'the written value does not appear in the file: ') + $k)
        }
      }
    }
  } catch {
    Uyari ((Metin 'Panel ayarları (dil, güç planı) yazılamadı: ' 'Could not write the panel settings (language, power plan): ') + $_.Exception.Message +
           (Metin '. Bunları panelin yönetim ayarlarından seçebilirsiniz.' '. You can choose them in the panel''s management settings.'))
    return
  }
  $d = 'tr'
  if ($mevcut['Dil'] -is [string] -and [string]$mevcut['Dil'] -ceq 'en') { $d = 'en' }
  $script:panelDili = $d
  if ($d -ceq $script:KurulumDili) {
    Tamam ((Metin 'Panel dili: ' 'Panel language: ') + (Dil-Adi $d))
  } else {
    Bilgi ((Metin 'Panel dili değiştirilmedi: ' 'Panel language left unchanged: ') + (Dil-Adi $d) +
           (Metin ' (panelin yönetim ayarlarından değiştirilebilir).' ' (you can change it in the panel''s management settings).'))
  }
  if ($mevcut['GucPlaniDegistir'] -is [bool] -and $mevcut['GucPlaniDegistir']) {
    Soluk (Metin 'Güç planı: sunucu açılınca Yüksek Performans''a geçilir, kapanınca eski haline döner (panelin yönetim ayarlarından kapatılabilir).' `
                 'Power plan: switches to High Performance while the server runs and is restored when it stops (you can turn this off in the panel''s management settings).')
  } else {
    Soluk (Metin 'Güç planı: değiştirilmez (panelin yönetim ayarlarından açılabilir). Sunucu açıkken bilgisayar yine de uykuya geçmez.' `
                 'Power plan: not changed (you can turn this on in the panel''s management settings). The computer still does not go to sleep while the server runs.')
  }
}

# ---------------------------------------------------------------- Minecraft sunucusu

function Eula-Onayla {
  Bilgi (Metin 'Minecraft sunucu yazılımı (Bedrock Dedicated Server) bu pakette yoktur; kurulum onu doğrudan' 'The Minecraft server software (Bedrock Dedicated Server) is not included in this package; setup downloads it')
  Bilgi (Metin 'Microsoft''un sitesinden (minecraft.net) indirecek. İndirip kullanmak için şunları kabul etmelisiniz:' 'directly from Microsoft''s website (minecraft.net). To download and use it, you must accept:')
  Bilgi ('  ' + (Metin 'Minecraft Son Kullanıcı Lisans Sözleşmesi (EULA): ' 'Minecraft End User License Agreement (EULA): ') + $EulaAdresi)
  Bilgi ('  ' + (Metin 'Microsoft Gizlilik Bildirimi:                     ' 'Microsoft Privacy Statement:                 ') + $GizlilikAdresi)
  if ($EulaKabul) { Tamam (Metin 'Sözleşmeler -EulaKabul ile kabul edildi.' 'Agreements accepted with -EulaKabul.'); return }
  if ($Sessiz) {
    Hata (Metin 'Sessiz kurulumda Minecraft sunucusunu indirmek için sözleşmeleri -EulaKabul ile kabul etmelisiniz (ya da -SunucuIndirme ile indirmeyi atlayın).' `
                'In silent setup you must accept the agreements with -EulaKabul to download the Minecraft server (or skip the download with -SunucuIndirme).')
  }
  # "Aç" Türkçede A, İngilizcede O (open) ile seçilir; İngilizcede A "accept" sanılıp tarayıcı açılmasın.
  $acHarfi = Metin 'a' 'o'
  for ($i = 0; $i -lt 20; $i++) {
    $c = Read-Host ('  ' + (Metin 'Kabul ediyor musunuz? (E = evet, H = hayır, A = sözleşmeleri tarayıcıda aç)' 'Do you accept? (Y = yes, N = no, O = open the agreements in your browser)'))
    if ($null -eq $c) { break }
    $c = $c.Trim().ToLowerInvariant()
    if (@('e', 'evet', 'y', 'yes') -contains $c) { Tamam (Metin 'Sözleşmeler kabul edildi.' 'Agreements accepted.'); return }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { break }
    if ($c -eq $acHarfi) {
      # Çalışma klasörü açıkça verilir: verilmezse Start-Process geçerli konumu joker karakterli yol sayar ve konumda [ ] varsa açamaz.
      try { Start-Process $EulaAdresi -WorkingDirectory $env:SystemRoot; Start-Process $GizlilikAdresi -WorkingDirectory $env:SystemRoot }
      catch { Soluk ((Metin 'Tarayıcı açılamadı: ' 'Could not open the browser: ') + $_.Exception.Message) }
      continue
    }
    Write-Host ('  ' + (Metin 'Lütfen E, H ya da A yazın.' 'Please type Y, N or O.')) -ForegroundColor Yellow
  }
  Vazgec (Metin 'Minecraft lisansı kabul edilmedi; hiçbir değişiklik yapılmadı.' 'The Minecraft license was not accepted; nothing was changed.')
}

function Varsayilan-Sunucu-Adi { Metin $VarsayilanSunucuAdi $VarsayilanSunucuAdiEn }

# Panelin kuralıyla aynı: 1-50 karakter, ; ve kontrol karakteri yok.
function Sunucu-Adi-Hatasi([string]$ad) {
  if ($ad.Length -lt 1 -or $ad.Length -gt 50) { return (Metin 'Sunucu adı 1 ile 50 karakter arasında olmalı.' 'The server name must be 1 to 50 characters long.') }
  if ($ad.IndexOf(';') -ge 0) { return (Metin 'Sunucu adında ; kullanılamaz.' 'The server name cannot contain ;') }
  foreach ($ch in $ad.ToCharArray()) { if ([char]::IsControl($ch)) { return (Metin 'Sunucu adında kontrol karakteri olamaz.' 'The server name cannot contain control characters.') } }
  return $null
}

function Sunucu-Adi-Sor {
  $varsayilan = Varsayilan-Sunucu-Adi
  if ($Sessiz) { return $varsayilan }
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  ' + (Metin 'Sunucu adı (telefonlarda listede görünür)' 'Server name (shown in the list on phones)') + ' [' + $varsayilan + ']')
    if ($null -eq $c) { break }
    $c = ([regex]::Replace($c, '\s+', ' ')).Trim()
    if ($c -eq '') { break }
    $neden = Sunucu-Adi-Hatasi $c
    if (-not $neden) { return $c }
    Write-Host ('  ' + $neden) -ForegroundColor Yellow
  }
  return $varsayilan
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
    if (-not (Get-Command Ayar-Yaz -CommandType Function -ErrorAction SilentlyContinue)) { throw (Metin 'ortak.ps1 içinde Ayar-Yaz bulunamadı.' 'Ayar-Yaz was not found in ortak.ps1.') }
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
# Sonuç dosyasındaki 'kurallar ...', 'profil ...' ve 'HATA: ...' satırları iç işaretlerdir (dile göre değişmez).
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
    $s.Add('  $aciklama = ' + (Metin-Ifadesi ($h.Aciklama + ': ' + $h.Program + (Metin ' (Kurulum.cmd ekledi)' ' (added by Kurulum.cmd)'))))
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
  else { $sonuc.Hata = Metin 'yönetici işlemi 3 dakikada bitmedi' 'the elevated step did not finish within 3 minutes' }
  if ([IO.File]::Exists($sonucDosya)) {
    try { $sonuc.Mesajlar = @([IO.File]::ReadAllLines($sonucDosya, [Text.Encoding]::UTF8)) } catch { }
    Remove-Item -LiteralPath $sonucDosya -Force -ErrorAction SilentlyContinue
  }
  return $sonuc
}

# Guvenlik-Duvari-Adimi'nin sonucunun ekranda görünen adı.
function GD-Sonuc-Metni([string]$gd) {
  switch ($gd) {
    'hazır'         { return (Metin 'hazır' 'ready') }
    'kısmen'        { return (Metin 'kısmen' 'partly done') }
    'yapılmadı'     { return (Metin 'yapılmadı' 'not done') }
    'atlandı'       { return (Metin 'atlandı' 'skipped') }
    'denetlenemedi' { return (Metin 'denetlenemedi' 'could not be checked') }
  }
  return $gd
}

# Döner: 'hazır' | 'kısmen' | 'yapılmadı' | 'atlandı' | 'denetlenemedi' (iç değerler; ekranda GD-Sonuc-Metni ile gösterilir)
# Ayrıca $script:sunucuKurallariVar: bedrock_server.exe için uygun kurallar (bizimkiler ya da eşdeğerleri) yerinde mi.
function Guvenlik-Duvari-Adimi([string]$hedef) {
  $script:sunucuKurallariVar = $false
  if ($GuvenlikDuvariAtla) { Soluk (Metin 'Atlandı (-GuvenlikDuvariAtla).' 'Skipped (-GuvenlikDuvariAtla).'); return 'atlandı' }
  # Panel kuralları yalnızca "Telefondan erişim" içindir. Özellik kapalıyken yalnızca onlar için izin istenmez; başka bir
  # nedenle zaten izin isteniyorsa birlikte eklenir (özellik açılırken ikinci bir izin gerekmesin). Panel, özelliği
  # açarken eksik kuralları kendisi de ekler.
  $telefonAcik = Telefon-Erisimi-Acik (Yol $hedef '_yonetim')
  $hedefler = @(
    @{ Tur = 'sunucu'; Program = (Yol $hedef 'bedrock_server.exe'); Kurallar = $IstenenKurallar
       Aciklama = (Metin 'Minecraft Bedrock sunucusu' 'Minecraft Bedrock server')
       Ad = (Metin 'Minecraft sunucusu' 'Minecraft server')
       Gerek = (Metin 'Telefonların sunucuya bağlanabilmesi için güvenlik duvarına kural eklenmesi gerekiyor.' 'Firewall rules are needed so that phones can connect to the server.')
       Liste = (Metin 'minecraft sunucusu için' 'for the Minecraft server') },
    @{ Tur = 'panel'; Program = (Yol $hedef '_yonetim\SunucuPaneli.exe'); Kurallar = $PanelKurallari
       Aciklama = (Metin 'Sunucu Paneli (telefondan erişim)' 'Server Panel (phone access)')
       Ad = 'Panel'
       Gerek = (Metin 'Panelin telefondan açılabilmesi için (özellik açılana kadar etkisizdir) güvenlik duvarına kural eklenmesi gerekiyor.' 'Firewall rules are needed so that the panel can be opened from phones (they have no effect until that feature is turned on).')
       Liste = (Metin 'panel için' 'for the panel') }
  )
  $eksikler = New-Object System.Collections.Generic.List[object]
  $panelSonra = $null
  foreach ($h in $hedefler) {
    $durum = $null
    try { $durum = GD-Durum $h.Program $h.Kurallar }
    catch {
      Uyari ((Metin 'Güvenlik duvarı kuralları okunamadı: ' 'Could not read the firewall rules: ') + $_.Exception.Message)
      return 'denetlenemedi'
    }
    switch ($durum) {
      'tamam'   { Tamam ($h.Ad + (Metin (': kurallar hazır ("' + $GrupAdi + '" grubu).') (': rules are in place ("' + $GrupAdi + '" group).'))) }
      'esdeger' { Tamam ($h.Ad + (Metin ': uygun güvenlik duvarı kuralları zaten var; değişiklik gerekmiyor.' ': suitable firewall rules already exist; no change needed.')) }
      default   {
        if ($h.Tur -eq 'panel' -and -not $telefonAcik) { $panelSonra = $h }
        else { Bilgi $h.Gerek; $eksikler.Add($h) }
      }
    }
    if ($h.Tur -ne 'panel' -and ($durum -eq 'tamam' -or $durum -eq 'esdeger')) { $script:sunucuKurallariVar = $true }
  }

  $arayuzler = @()
  $ortak = @()
  try { $ortak = @(Ortak-Aglar) } catch { }
  if ($ortak.Count -gt 0) {
    foreach ($a in $ortak) {
      Bilgi (Metin ('Bağlı olduğunuz ağ "' + $a.Name + '" (' + $a.InterfaceAlias + ') şu an "Ortak (Public)" profilinde.') `
                   ('The network you are connected to, "' + $a.Name + '" (' + $a.InterfaceAlias + '), currently uses the "Public" profile.'))
    }
    Bilgi (Metin 'Ortak profilde telefonlar sunucuya bağlanamaz. Bu ağ kendi ev ağınızsa "Özel (Private)" yapılması önerilir.' 'Phones cannot connect to the server on a Public network. If this is your own home network, switching it to "Private" is recommended.')
    Write-Host ('  ' + (Metin 'Kafe, okul, otel gibi herkese açık ağlarda bunu yapmayın.' 'Do not do this on public networks such as cafes, schools or hotels.')) -ForegroundColor Yellow
    if ($Sessiz) {
      Uyari (Metin 'Sessiz kurulumda ağ profili değiştirilmez. Gerekirse: Ayarlar > Ağ ve İnternet > bağlı ağınız > Ağ profili türü: Özel.' 'Silent setup does not change the network profile. If needed: Settings > Network & internet > your network > Network profile type: Private.')
    } elseif (Sor-EH (Metin 'Bu ağ "Özel" yapılsın mı?' 'Switch this network to "Private"?') $false) {
      $arayuzler = @($ortak | ForEach-Object { [int]$_.InterfaceIndex })
    } else {
      Uyari (Metin 'Ağ profili Ortak bırakıldı; telefonlar bağlanamayabilir.' 'The network profile was left as Public; phones may not be able to connect.')
    }
  }
  if ($panelSonra) {
    if ($eksikler.Count -gt 0 -or $arayuzler.Count -gt 0) {
      Bilgi $panelSonra.Gerek
      $eksikler.Add($panelSonra)
    } else {
      Soluk (Metin 'Panel: kurallar şimdi gerekmiyor; "Telefondan erişim" panelden açılırken eklenir (Windows o zaman bir kez izin ister).' `
                   'Panel: no rules needed now; they are added when "Phone access" is turned on in the panel (Windows asks for permission once then).')
    }
  }
  $kuralGerekli = ($eksikler.Count -gt 0)
  if (-not $kuralGerekli -and $arayuzler.Count -eq 0) {
    if ($ortak.Count -gt 0) { return 'kısmen' }
    return 'hazır'
  }

  Write-Host ''
  Bilgi (Metin 'Şimdi Windows bir izin penceresi (Kullanıcı Hesabı Denetimi) gösterecek. Bu izin yalnızca şunlar için kullanılır:' 'Windows will now show a permission prompt (User Account Control). It is used only for:')
  foreach ($h in $eksikler) {
    Bilgi (Metin ('  - "' + $GrupAdi + '" grubunda ' + $h.Liste + ' ' + @($h.Kurallar).Count + ' gelen kuralı: yerel ağdan izin, ortak ağlardan engel') `
                 ('  - ' + @($h.Kurallar).Count + ' inbound rules ' + $h.Liste + ' in the "' + $GrupAdi + '" group: allow from the local network, block from public networks'))
  }
  if ($arayuzler.Count -gt 0) { Bilgi (Metin '  - ağ profilini "Özel" yapmak' '  - setting the network profile to "Private"') }
  Bilgi (Metin 'Pencerede "Evet"e tıklayın. Görünmüyorsa görev çubuğunda yanıp sönen kalkan simgesine tıklayın.' 'Click "Yes" in that window. If you do not see it, click the flashing shield icon on the taskbar.')
  Enter-Bekle (Metin 'Hazır olduğunuzda Enter''a basın' 'Press Enter when you are ready')
  $r = GD-Uygula $eksikler.ToArray() $arayuzler
  if (-not $r.Basladi) {
    Uyari (Metin ('Yönetici izni verilmedi; güvenlik duvarı ayarlanmadı (' + $r.Hata + '). Bu adımı tekrarlamak için kurulumu aynı klasörle yeniden çalıştırın.') `
                 ('Administrator permission was not given; the firewall was not set up (' + $r.Hata + '). To repeat this step, run setup again with the same folder.'))
    return 'yapılmadı'
  }
  foreach ($m in $r.Mesajlar) {
    if ($m -like 'HATA:*') { Uyari (Metin ('Yönetici işlemi: ' + $m) ('Elevated step: ERROR: ' + $m.Substring(5).Trim())) }
  }
  if ($r.Hata) { Uyari ((Metin 'Yönetici işlemi: ' 'Elevated step: ') + $r.Hata) }
  $hepsi = $true
  foreach ($h in $eksikler) {
    $yeni = $null
    try { $yeni = GD-Durum $h.Program $h.Kurallar } catch { }
    if ($yeni -eq 'tamam') {
      Tamam ($h.Ad + (Metin ': güvenlik duvarı kuralları eklendi.' ': firewall rules added.'))
      if ($h.Tur -ne 'panel') { $script:sunucuKurallariVar = $true }
    }
    elseif ($h.Tur -eq 'panel') {
      $hepsi = $false
      Uyari (Metin 'Panel için güvenlik duvarı kuralları eklenemedi; "Telefondan erişim" açılırken panel yeniden izin ister.' 'Could not add the panel''s firewall rules; the panel asks for permission again when "Phone access" is turned on.')
    }
    else { $hepsi = $false; Uyari (Metin 'Güvenlik duvarı kuralları eklenemedi; telefonlar bağlanamayabilir.' 'Could not add the firewall rules; phones may not be able to connect.') }
  }
  if ($arayuzler.Count -gt 0) {
    $kalan = @()
    try { $kalan = @(Ortak-Aglar) } catch { }
    if ($kalan.Count -eq 0) { Tamam (Metin 'Ağ profili "Özel" yapıldı.' 'Network profile set to "Private".') }
    else { $hepsi = $false; Uyari (Metin 'Ağ profili değiştirilemedi.' 'Could not change the network profile.') }
  } elseif ($ortak.Count -gt 0) { $hepsi = $false }
  if ($hepsi) { return 'hazır' }
  return 'kısmen'
}

# ---------------------------------------------------------------- Kısayollar ve özet

# Masaüstü kısayollarının adları; $dil verilmezse panelin dili (Ayarlar-Adimi'nden sonra; panel ve betikler kısayolu bu
# adla anar), o da bilinmiyorsa kurulum dili. Tür: 'panel' | 'baslat' | 'kapat'.
function Kisayol-Adi([string]$tur, [string]$dil) {
  if (-not $dil) { if ($script:panelDili) { $dil = $script:panelDili } else { $dil = $script:KurulumDili } }
  $en = ($dil -ceq 'en')
  switch ($tur) {
    'panel'  { if ($en) { return 'Server Panel' } else { return 'Sunucu Paneli' } }
    'baslat' { if ($en) { return 'Start Server' } else { return 'Sunucuyu Başlat' } }
    'kapat'  { if ($en) { return 'Stop Server' } else { return 'Sunucuyu Kapat' } }
  }
  return $tur
}

function Kisayol-Tanimlari([string]$hedef) {
  $yonetim = Yol $hedef '_yonetim'
  $shell32 = Yol $env:SystemRoot 'System32\shell32.dll'
  $panelExe = Yol $yonetim 'SunucuPaneli.exe'
  @(
    @{ Tur = 'panel'; Ad = (Kisayol-Adi 'panel'); Hedef = $panelExe; Arg = ''; Simge = $panelExe + ',0'; Klasor = $yonetim
       Aciklama = (Metin 'Minecraft sunucusunun yönetim paneli: durum, oyuncular, ayarlar, dünyalar, sürüm ve yedekler.' 'Management panel for the Minecraft server: status, players, settings, worlds, version and backups.') },
    @{ Tur = 'baslat'; Ad = (Kisayol-Adi 'baslat'); Hedef = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Yol $yonetim 'baslat.ps1') + '"'); Simge = $shell32 + ',137'; Klasor = $yonetim
       Aciklama = (Metin 'Minecraft sunucusunu başlatır ve konsolunu gösterir.' 'Starts the Minecraft server and shows its console.') },
    @{ Tur = 'kapat'; Ad = (Kisayol-Adi 'kapat'); Hedef = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Yol $yonetim 'kapat.ps1') + '"'); Simge = $shell32 + ',27'; Klasor = $yonetim
       Aciklama = (Metin 'Minecraft sunucusunu dünyayı kaydedip kapatır ve yedek alır.' 'Saves the world, stops the Minecraft server and makes a backup.') }
  )
}

# Bir kısayolun hedefi ve argümanları (dosyaya yazmaz). Okunamazsa fırlatır.
function Kisayol-Oku($sh, [string]$yol) {
  $l = $sh.CreateShortcut($yol)
  return @{ Hedef = [string]$l.TargetPath; Arg = [string]$l.Arguments }
}

function Kisayol-Yaz($sh, [string]$yol, $t) {
  $l = $sh.CreateShortcut($yol)
  $l.TargetPath = $t.Hedef
  $l.Arguments = $t.Arg
  $l.WorkingDirectory = $t.Klasor
  $l.IconLocation = $t.Simge
  $l.Description = $t.Aciklama
  $l.WindowStyle = 1
  $l.Save()
}

function Arguman-Bicimi([string]$a) { ([regex]::Replace(([string]$a).Trim(), '\s+', ' ')).ToLowerInvariant() }

# Kısayol bu kurulumun bu tanımına mı ait (adına bakılmaz: hedef ve argümanlar aynı)?
function Kisayol-Uyuyor($okunan, $t) {
  if (-not $okunan -or -not $okunan.Hedef) { return $false }
  return ((Ayni-Yol $okunan.Hedef $t.Hedef) -and (Arguman-Bicimi $okunan.Arg) -ceq (Arguman-Bicimi $t.Arg))
}

# Kısayolları oluşturur. Aynı kurulumun eski kısayolları (öbür dildeki adlarla ya da elle yeniden adlandırılmış; hedefi ve
# argümanları aynı olanlar) yenileri oluşturulduktan sonra kaldırılır; masaüstünde aynı kısayoldan iki tane kalmaz.
# Döner: kaldırılan eski kısayolların adları (tek tek; çağıran @() ile toplar).
function Kisayollari-Olustur([string]$klasor, [string]$hedef) {
  $tanimlar = @(Kisayol-Tanimlari $hedef)
  $kaldirilan = New-Object System.Collections.Generic.List[string]
  $sh = New-Object -ComObject WScript.Shell
  try {
    $eskiler = @{}
    foreach ($t in $tanimlar) { $eskiler[$t.Tur] = New-Object System.Collections.Generic.List[string] }
    if ([IO.Directory]::Exists($klasor)) {
      foreach ($f in @([IO.Directory]::GetFiles($klasor, '*.lnk'))) {
        if ([IO.Path]::GetExtension($f) -ine '.lnk') { continue }
        $o = $null
        try { $o = Kisayol-Oku $sh $f } catch { continue }
        foreach ($t in $tanimlar) { if (Kisayol-Uyuyor $o $t) { $eskiler[$t.Tur].Add($f); break } }
      }
    }
    foreach ($t in $tanimlar) {
      $yeni = Yol $klasor ($t.Ad + '.lnk')
      Kisayol-Yaz $sh $yeni $t
      foreach ($e in $eskiler[$t.Tur]) {
        if (Ayni-Yol $e $yeni) { continue }
        try { [IO.File]::Delete($e); $kaldirilan.Add([IO.Path]::GetFileNameWithoutExtension($e)) }
        catch { Uyari ((Metin 'Eski kısayol kaldırılamadı: ' 'Could not remove an old shortcut: ') + $e + ' (' + $_.Exception.Message + ')') }
      }
    }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
  return $kaldirilan.ToArray()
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
    Bilgi (Metin 'Telefondan erişim açık olduğu için panel arka planda yeniden başlatıldı.' 'Phone access is on, so the panel was restarted in the background.')
  } catch {
    Uyari (Metin ('Panel arka planda başlatılamadı: ' + $_.Exception.Message + '. Telefonlar için paneli bir kez açın.') `
                 ('Could not start the panel in the background: ' + $_.Exception.Message + '. Open the panel once so that phones can use it.'))
  }
}

function Ozet-Satiri([string]$etiket, [string]$deger, [string]$renk) {
  Write-Host ('  ' + $etiket.PadRight(19) + ': ') -NoNewline
  if ($renk) { Write-Host $deger -ForegroundColor $renk } else { Write-Host $deger }
}

# ---------------------------------------------------------------- Ana akış

function Kurulum-Yap {
  Write-Host (Metin ('=== ' + $UrunAdi + ' ' + $Surum + ' (Sunucu Paneli): kurulum ===') ('=== ' + $UrunAdi + ' ' + $Surum + ': setup ===')) -ForegroundColor Green
  Ortam-Denetle

  Adim 1 (Metin 'Kurulum klasörü' 'Install folder')
  $hedef = Klasor-Belirle
  $yonetim = Yol $hedef '_yonetim'
  $sunucuExe = Yol $hedef 'bedrock_server.exe'
  $panelExe = Yol $yonetim 'SunucuPaneli.exe'
  Tamam ((Metin 'Klasör: ' 'Folder: ') + $hedef)

  Adim 2 (Metin 'Hazırlık' 'Preparation')
  $guncelleme = Kurulum-Mu $hedef
  if ($guncelleme) {
    Bilgi (Metin 'Bu klasörde bir kurulum var: GÜNCELLEME yapılacak.' 'This folder already has an installation: it will be UPDATED.')
    Soluk (Metin 'Yalnızca uygulama dosyaları yenilenir; dünyalar, yedekler, ayarlar, kayıtlar ve durum dosyaları korunur.' 'Only the app files are replaced; worlds, backups, settings, logs and status files are kept.')
    Calisma-Denetle $hedef
  } else {
    Bilgi (Metin 'Yeni kurulum yapılacak.' 'A new installation will be made.')
  }
  $bos = (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($hedef))).AvailableFreeSpace
  if ($bos -lt $EnAzBosAlan) {
    Uyari ((Metin 'Sürücüde yalnızca {0:N1} GB boş alan var; sunucu, dünyalar ve yedekler için en az 2 GB önerilir.' 'Only {0:N1} GB is free on the drive; at least 2 GB is recommended for the server, worlds and backups.') -f ($bos / 1GB))
  }
  if ($hedef.Length -gt $UzunYolSiniri) {
    Uyari (Metin ('Klasör yolu uzun (' + $hedef.Length + ' karakter). Sunucu dosyalarında "yol çok uzun" hatası alınabilir; ' + $VarsayilanKlasor + ' gibi kısa bir yol önerilir.') `
                 ('The folder path is long (' + $hedef.Length + ' characters). Server files may hit "path too long" errors; a short path such as ' + $VarsayilanKlasor + ' is recommended.'))
  }
  foreach ($od in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) {
    if ($od -and (Altinda $hedef $od)) {
      Uyari (Metin 'Klasör OneDrive içinde. Eşitleme, dünya dosyalarını kilitleyip sunucuyu bozabilir; OneDrive dışında bir klasör önerilir.' 'The folder is inside OneDrive. Syncing can lock world files and break the server; a folder outside OneDrive is recommended.')
      break
    }
  }
  $sunucuVar = [IO.File]::Exists($sunucuExe)
  $indirilecek = (-not $sunucuVar -and -not $SunucuIndirme)
  if ($indirilecek) { Eula-Onayla }
  if (-not $Sessiz) {
    Write-Host ''
    $islem = Metin 'yeni kurulum' 'new installation'
    if ($guncelleme) { $islem = Metin 'güncelleme (dünyalar, yedekler ve ayarlar korunur)' 'update (worlds, backups and settings are kept)' }
    $sunucuMetni = Metin 'zaten kurulu' 'already installed'
    if ($indirilecek) { $sunucuMetni = Metin 'minecraft.net''ten indirilecek' 'will be downloaded from minecraft.net' }
    elseif (-not $sunucuVar) { $sunucuMetni = Metin 'indirilmeyecek (-SunucuIndirme)' 'will not be downloaded (-SunucuIndirme)' }
    $gdMetni = Metin 'denetlenecek (gerekirse yönetici izni istenir)' 'will be checked (administrator permission is requested if needed)'
    if ($GuvenlikDuvariAtla) { $gdMetni = Metin 'atlanacak' 'will be skipped' }
    $kisayolMetni = Metin 'masaüstüne oluşturulacak' 'will be created on the desktop'
    if ($KisayolAtla) { $kisayolMetni = Metin 'atlanacak' 'will be skipped' }
    Ozet-Satiri (Metin 'Klasör' 'Folder') $hedef
    Ozet-Satiri (Metin 'İşlem' 'Action') $islem
    Ozet-Satiri (Metin 'Minecraft sunucusu' 'Minecraft server') $sunucuMetni
    Ozet-Satiri (Metin 'Güvenlik duvarı' 'Firewall') $gdMetni
    Ozet-Satiri (Metin 'Kısayollar' 'Shortcuts') $kisayolMetni
    if (-not (Sor-EH (Metin 'Devam edilsin mi?' 'Continue?') $true)) { Vazgec (Metin 'Kurulum yapılmadı; hiçbir değişiklik yapılmadı.' 'Setup was cancelled; nothing was changed.') }
  }

  Adim 3 (Metin 'Uygulama dosyaları' 'App files')
  if ($guncelleme) { Calisma-Denetle $hedef }
  if (-not [IO.Directory]::Exists($yonetim)) { [void][IO.Directory]::CreateDirectory($yonetim) }
  if (Panel-Durdur $panelExe) { Bilgi (Metin 'Açık olan panel kapatıldı (sunucuyu etkilemez).' 'The open panel was closed (this does not affect the server).') }
  # Uygulama daha önce kurulmuş muydu (yalnızca bedrock_server.exe bulunan klasör sayılmaz)? Ayarların varsayılanı buna göre.
  $oncekiUygulama = [IO.File]::Exists((Yol $yonetim 'ortak.ps1'))
  $liste = Uygulama-Listesi
  Dosyalari-Kopyala $yonetim $liste
  Tamam ((Metin ($liste.Count.ToString() + ' dosya kopyalandı ve doğrulandı: ') ($liste.Count.ToString() + ' files copied and verified: ')) + $yonetim)
  Ayarlar-Adimi $yonetim $oncekiUygulama

  Adim 4 (Metin 'Minecraft sunucusu' 'Minecraft server')
  $indirildi = $false
  if ([IO.File]::Exists($sunucuExe)) {
    $s = (Get-Item -LiteralPath $sunucuExe).VersionInfo.FileVersion
    Tamam (Metin ('Zaten kurulu (sürüm ' + $s + '). Güncellemek için panelde Sürüm kartını kullanın.') ('Already installed (version ' + $s + '). To update it, use the Version card in the panel.'))
  } elseif ($SunucuIndirme -or -not $indirilecek) {
    # İndirme yalnızca 2. adımda lisans kabul edildiyse yapılır.
    Uyari (Metin 'Minecraft sunucusu indirilmedi (-SunucuIndirme). Kurmak için kurulumu bu seçenek olmadan aynı klasörle yeniden çalıştırın.' 'The Minecraft server was not downloaded (-SunucuIndirme). To install it, run setup again with the same folder without this option.')
  } else {
    Bilgi (Metin 'minecraft.net''ten indiriliyor; internet hızına göre birkaç dakika sürebilir.' 'Downloading from minecraft.net; this can take a few minutes depending on your internet speed.')
    & $PsExe -NoProfile -ExecutionPolicy Bypass -File (Yol $yonetim 'guncelle.ps1') -IlkKurulum
    $kod = $LASTEXITCODE
    if ($kod -ne 0 -or -not [IO.File]::Exists($sunucuExe)) {
      Hata (Metin ('Minecraft sunucusu indirilemedi ya da kurulamadı (çıkış kodu ' + $kod + '). Ayrıntılar yukarıda ve ' + (Yol $yonetim 'loglar') + ' klasöründe. İnternet bağlantınızı denetleyip kurulumu aynı klasörle yeniden çalıştırın.') `
                  ('Could not download or install the Minecraft server (exit code ' + $kod + '). Details are above and in the ' + (Yol $yonetim 'loglar') + ' folder. Check your internet connection and run setup again with the same folder.'))
    }
    $indirildi = $true
    Tamam ((Metin 'Minecraft sunucusu kuruldu (sürüm ' 'Minecraft server installed (version ') + (Get-Item -LiteralPath $sunucuExe).VersionInfo.FileVersion + ').')
  }
  if ($indirildi) {
    $ad = Sunucu-Adi-Sor
    try {
      Sunucu-Adini-Yaz $yonetim $ad
      if ((Ayar-Degeri (Yol $hedef 'server.properties') 'server-name') -ne $ad) { throw (Metin 'server.properties''te değer görünmüyor.' 'the value does not appear in server.properties.') }
      Tamam ((Metin 'Sunucu adı: ' 'Server name: ') + $ad)
    } catch {
      Uyari (Metin ('Sunucu adı yazılamadı (' + $_.Exception.Message + '). Panelin "Sunucu ayarları" kartından değiştirebilirsiniz.') `
                   ('Could not write the server name (' + $_.Exception.Message + '). You can change it in the panel''s "Server settings" card.'))
    }
  }

  Adim 5 'Panel'
  $derle = Yol $yonetim 'kaynak\derle.ps1'
  $once = (Get-Date).AddSeconds(-2)
  Bilgi (Metin 'SunucuPaneli.exe derleniyor...' 'Building SunucuPaneli.exe...')
  & $PsExe -NoProfile -ExecutionPolicy Bypass -File $derle -Dil $script:KurulumDili
  $kod = $LASTEXITCODE
  if ($kod -ne 0) {
    Hata (Metin ('Panel derlenemedi (derle.ps1 çıkış kodu ' + $kod + '). Derleyicinin hata satırları yukarıda. Uygulama dosyaları kopyalandı ama panel güncel değil; depoyu yeniden indirip kurulumu tekrarlayın.') `
                ('Could not build the panel (derle.ps1 exit code ' + $kod + '). The compiler''s error lines are above. The app files were copied but the panel is not up to date; download the repository again and rerun setup.'))
  }
  if (-not [IO.File]::Exists($panelExe) -or [IO.File]::GetLastWriteTime($panelExe) -lt $once) {
    Hata (Metin ('Derleme bitti ama ' + $panelExe + ' oluşmadı ya da yenilenmedi.') ('The build finished but ' + $panelExe + ' was not created or not updated.'))
  }
  Tamam ((Metin 'Panel hazır: ' 'Panel ready: ') + $panelExe)

  Adim 6 (Metin 'Güvenlik duvarı' 'Firewall')
  $gd = Guvenlik-Duvari-Adimi $hedef

  Adim 7 (Metin 'Masaüstü kısayolları' 'Desktop shortcuts')
  $kisayol = Metin 'atlandı' 'skipped'
  $kisayolVar = $false
  if ($KisayolAtla) {
    Soluk (Metin 'Atlandı (-KisayolAtla).' 'Skipped (-KisayolAtla).')
  } else {
    try {
      $masaustu = [Environment]::GetFolderPath('Desktop')
      $kaldirilan = @(Kisayollari-Olustur $masaustu $hedef)
      $kisayol = (Metin 'masaüstünde: ' 'on the desktop: ') + ((@('panel', 'baslat', 'kapat') | ForEach-Object { Kisayol-Adi $_ }) -join ', ')
      $kisayolVar = $true
      Tamam ((Metin 'Oluşturuldu: ' 'Created: ') + $masaustu)
      if ($kaldirilan.Count -gt 0) { Soluk ((Metin 'Yerlerine konan eski kısayollar: ' 'Old shortcuts replaced: ') + ($kaldirilan -join ', ')) }
    } catch {
      $kisayol = Metin 'oluşturulamadı' 'could not be created'
      Uyari ((Metin 'Kısayollar oluşturulamadı: ' 'Could not create the shortcuts: ') + $_.Exception.Message)
    }
  }

  Adim 8 (Metin 'Bitti' 'Done')
  Write-Host ''
  Write-Host ('  ' + (Metin 'Kurulum tamamlandı.' 'Setup complete.')) -ForegroundColor Green
  $islem = Metin 'yeni kurulum' 'new installation'
  if ($guncelleme) { $islem = Metin 'güncelleme (dünyalar, yedekler ve ayarlar korundu)' 'update (worlds, backups and settings were kept)' }
  $sunucuMetni = Metin 'indirilmedi' 'not downloaded'
  $sunucuRenk = 'Yellow'
  if ([IO.File]::Exists($sunucuExe)) { $sunucuMetni = (Metin 'sürüm ' 'version ') + (Get-Item -LiteralPath $sunucuExe).VersionInfo.FileVersion; $sunucuRenk = '' }
  $gdRenk = ''
  if ($gd -ne 'hazır') { $gdRenk = 'Yellow' }
  Ozet-Satiri (Metin 'Klasör' 'Folder') $hedef
  Ozet-Satiri (Metin 'İşlem' 'Action') $islem
  Ozet-Satiri (Metin 'Minecraft sunucusu' 'Minecraft server') $sunucuMetni $sunucuRenk
  Ozet-Satiri 'Panel' ($PanelAdresi + (Metin ' (telefondan açmak için: panel > Telefondan erişim)' ' (to open it from phones: panel > Phone access)'))
  if ($script:panelDili) { Ozet-Satiri (Metin 'Panel dili' 'Panel language') (Dil-Adi $script:panelDili) }
  Ozet-Satiri (Metin 'Güvenlik duvarı' 'Firewall') (GD-Sonuc-Metni $gd) $gdRenk
  Ozet-Satiri (Metin 'Kısayollar' 'Shortcuts') $kisayol
  Write-Host ''
  Bilgi (Metin ('Sunucuyu masaüstündeki "' + (Kisayol-Adi 'baslat') + '" kısayoluyla ya da panelden başlatın.') ('Start the server with the "' + (Kisayol-Adi 'baslat') + '" shortcut on the desktop or from the panel.'))
  Bilgi (Metin 'Telefonlardan (aynı Wi-Fi ağında): Minecraft > Oyna > Arkadaşlar > LAN Oyunları,' 'From phones (on the same Wi-Fi network): Minecraft > Play > Friends > LAN Games,')
  $ipler = Yerel-IPler   # dizi olarak döner (boş olabilir); @() ile yeniden sarılmamalı
  $adres = Metin 'panelde yazan IP adresi' 'the IP address shown in the panel'
  if ($ipler.Count -gt 0) { $adres = $ipler -join (Metin ' ya da ' ' or ') }
  Bilgi (Metin ('ya da Sunucular > Sunucu Ekle: adres ' + $adres + ', bağlantı noktası 19132.') ('or Servers > Add Server: address ' + $adres + ', port 19132.'))
  if ($gd -ne 'atlandı' -and -not $script:sunucuKurallariVar) {
    Soluk (Metin 'İlk başlatmada Windows güvenlik duvarı sorarsa "Özel ağlar"ı işaretleyip "Erişime izin ver"i seçin.' 'If Windows Firewall asks on the first start, tick "Private networks" and choose "Allow access".')
  }
  if ($script:uyarilar.Count -gt 0) {
    Write-Host ''
    Write-Host ('  ' + (Metin 'Dikkat edilmesi gerekenler:' 'Things to check:')) -ForegroundColor Yellow
    foreach ($u in $script:uyarilar) { Write-Host ('   - ' + $u) -ForegroundColor Yellow }
  }
  $telefon = ($guncelleme -and (Telefon-Erisimi-Acik $yonetim))
  if ((-not $Sessiz -or $telefon) -and (Yonetici-Mi)) {
    # Buradan başlatılan panel bu pencerenin yönetici yetkisini devralırdı; panelin başlattığı sunucu, playit ve diğer
    # işlemler de yönetici olarak çalışırdı. Panel bu yüzden buradan açılmaz; kullanıcı onu normal yetkiyle açar.
    Write-Host ''
    $nasil = Metin ('masaüstündeki "' + (Kisayol-Adi 'panel') + '" kısayoluyla') ('with the "' + (Kisayol-Adi 'panel') + '" shortcut on the desktop')
    if (-not $kisayolVar) { $nasil = Metin ($panelExe + ' dosyasına çift tıklayarak') ('by double-clicking ' + $panelExe) }
    Bilgi (Metin ('Kurulum yönetici olarak çalıştığı için panel buradan açılmadı. Paneli ' + $nasil + ' açın.') ('Setup is running as administrator, so the panel was not opened from here. Open the panel ' + $nasil + '.'))
    if ($telefon) { Uyari (Metin 'Telefondan erişim açık; telefonların panele bağlanabilmesi için paneli bu şekilde bir kez açın.' 'Phone access is on; open the panel this way once so that phones can connect to it.') }
    Enter-Bekle (Metin 'Pencereyi kapatmak için Enter''a basın' 'Press Enter to close this window')
  } elseif (-not $Sessiz) {
    Write-Host ''
    if (Sor-EH (Metin 'Panel şimdi açılsın mı?' 'Open the panel now?') $true) {
      try { Paneli-Baslat $panelExe $yonetim '' }
      catch { Uyari ((Metin 'Panel açılamadı: ' 'Could not open the panel: ') + $_.Exception.Message) ; Enter-Bekle (Metin 'Kapatmak için Enter''a basın' 'Press Enter to close') }
    } else {
      if ($telefon) { Panel-Arka-Planda $panelExe $yonetim }
      Enter-Bekle (Metin 'Pencereyi kapatmak için Enter''a basın' 'Press Enter to close this window')
    }
  } elseif ($telefon) {
    Panel-Arka-Planda $panelExe $yonetim
  }
}

# Testler için: dosya ". .\kurulum.ps1" ile yüklenirse yalnızca fonksiyonlar tanımlanır, kurulum çalışmaz.
if ($MyInvocation.InvocationName -eq '.') { return }

# Soru sorulmadan önceki iletiler için: -Dil ya da Windows'un dili.
if ($Dil) { $script:KurulumDili = $Dil.ToLowerInvariant() } else { $script:KurulumDili = Varsayilan-Dil }

# Windows PowerShell 5.1 (64 bit) dışında başlatıldıysa (PowerShell 7 ya da 32 bit) orada yeniden başlatılır.
if ($PSVersionTable.PSEdition -eq 'Core' -or -not [Environment]::Is64BitProcess) {
  if (-not [Environment]::Is64BitOperatingSystem) {
    Write-Host (Metin 'HATA: Minecraft sunucusu 64 bit Windows gerektirir; bu bilgisayarda 32 bit Windows var.' 'ERROR: The Minecraft server requires 64-bit Windows; this computer has 32-bit Windows.') -ForegroundColor Red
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
  Write-Host (Metin 'HATA: Windows PowerShell 5.1 gerekir (Windows 10 ve 11 ile birlikte gelir).' 'ERROR: Windows PowerShell 5.1 is required (it comes with Windows 10 and 11).') -ForegroundColor Red
  exit 1
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$cikisKodu = 0
try {
  Dil-Belirle
  try { $Host.UI.RawUI.WindowTitle = $UrunAdi + ' - ' + (Metin 'Kurulum' 'Setup') } catch { }
  Kurulum-Yap
} catch [System.OperationCanceledException] {
  Write-Host ''
  Write-Host ((Metin 'İPTAL: ' 'CANCELLED: ') + $_.Exception.Message) -ForegroundColor Yellow
  $cikisKodu = 1
} catch [System.ApplicationException] {
  Write-Host ''
  Write-Host ((Metin 'HATA: ' 'ERROR: ') + $_.Exception.Message) -ForegroundColor Red
  $cikisKodu = 1
} catch {
  Write-Host ''
  Write-Host ((Metin 'HATA: ' 'ERROR: ') + $_.Exception.Message + (Metin ' (kurulum.ps1 satır ' ' (kurulum.ps1 line ') + $_.InvocationInfo.ScriptLineNumber + ')') -ForegroundColor Red
  $cikisKodu = 1
}
exit $cikisKodu

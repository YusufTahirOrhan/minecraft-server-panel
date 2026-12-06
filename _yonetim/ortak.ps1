# Minecraft Bedrock sunucusu – ortak ayarlar ve yardımcı fonksiyonlar.
# baslat.ps1, kapat.ps1, sunucu-host.ps1, guncelle.ps1, geri-yukle.ps1, internet.ps1 ve kurulum programı bu dosyayı yükler.
# Kurulum klasörü sabit değildir: bu dosya <kurulum klasörü>\_yonetim içinde durur, kök onun üst klasörüdür.

$Kok         = Split-Path -Parent $PSScriptRoot
$Yonetim     = Join-Path $Kok '_yonetim'
$Komutlar    = Join-Path $Yonetim 'komutlar'
$Loglar      = Join-Path $Yonetim 'loglar'
$Yedekler    = Join-Path $Kok 'yedekler'
$DurumDosya  = Join-Path $Yonetim 'durum.json'
$SonKapanis  = Join-Path $Yonetim 'son-kapanis.json'
$HostHata    = Join-Path $Yonetim 'host-hata.txt'
$HostBetik   = Join-Path $Yonetim 'sunucu-host.ps1'
$SunucuExe   = Join-Path $Kok 'bedrock_server.exe'
$Ayarlar     = Join-Path $Kok 'server.properties'
$OyuncuDosya = Join-Path $Yonetim 'oyuncular.json'   # daha önce bağlanan oyuncuların geçmişi
$KonumDosya  = Join-Path $Yonetim 'konumlar.json'    # bağlı oyuncuların son konumları (panel için)
$MutexAdi    = 'Local\MCBedrockSunucuHost'
$GuncellemeMutexAdi = 'Local\MCBedrockSunucuGuncelleme'   # guncelle.ps1 çalışırken tutulur
$BakimMutexAdi      = 'Local\MCBedrockSunucuBakim'        # geri-yukle.ps1 yedekten geri yüklerken tutulur
$PanelMutexAdi      = 'Local\MCBedrockSunucuPaneli'       # SunucuPaneli.exe açıkken tutulur
$PanelExe           = Join-Path $Yonetim 'SunucuPaneli.exe'
$PanelPort          = 19150                                       # panelin HTTP bağlantı noktası (SunucuPaneli.cs Port ile aynı)
$YonetimAyarDosya   = Join-Path $Yonetim 'yonetim-ayarlari.json'   # panelin yazdığı yönetim ayarları
$OtoKapanmaSecenekleri = @(0, 30, 60, 90, 120, 180, 240)          # dakika; 0 = otomatik kapanma kapalı
$VarsayilanHosgeldin   = 'Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.'
$YedekSayisi = 10
$LogSayisi   = 20

# --- İnternetten katılım (playit.gg) — panel (C#) aynı adları ve yolları kullanır ---
# playitd.exe uygulama klasöründe durur; gizli anahtar ve durum dosyaları kullanıcıya özel klasördedir (paylaşılan
# uygulama klasörüne ya da git'e girmez). Hiçbiri yüklenirken oluşturulmaz; gerektiğinde internet.ps1 oluşturur.
function Playit-Boru-Adi([string]$kullanici) {
  # Kanal adı: kullanıcı adındaki [A-Za-z0-9] dışındaki her karakter (UTF-16 birimi) '_' olur.
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in ([string]$kullanici).ToCharArray()) {
    $k = [int]$ch
    if (($k -ge 48 -and $k -le 57) -or ($k -ge 65 -and $k -le 90) -or ($k -ge 97 -and $k -le 122)) { [void]$sb.Append($ch) } else { [void]$sb.Append('_') }
  }
  'mcsunucupaneli-playitd-' + $sb.ToString()
}
$YerelVeriKlasoru  = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
if ([string]::IsNullOrEmpty($YerelVeriKlasoru)) { $YerelVeriKlasoru = $env:LOCALAPPDATA }
if ([string]::IsNullOrEmpty($YerelVeriKlasoru)) { $YerelVeriKlasoru = $Yonetim }
$PlayitKlasor      = Join-Path $Yonetim 'playit'                     # yalnızca playitd.exe (git'e girmez)
$PlayitExe         = Join-Path $PlayitKlasor 'playitd.exe'
$InternetBetik     = Join-Path $Yonetim 'internet.ps1'
$InternetVeri      = [IO.Path]::Combine($YerelVeriKlasoru, 'MCSunucuPaneli', 'playit')   # %LOCALAPPDATA%\MCSunucuPaneli\playit
$PlayitToml        = Join-Path $InternetVeri 'playit.toml'           # gizli ajan anahtarı: asla loglanmaz, komut satırına konmaz
$InternetDosya     = Join-Path $InternetVeri 'internet.json'         # gizli olmayan durum (AgentId, TunelId, SonAdres, ret bilgisi)
$KurulumDosya      = Join-Path $InternetVeri 'kurulum.json'          # son kurulum işleminin ilerlemesi (panel okur)
$InternetIptal     = Join-Path $InternetVeri 'iptal'                 # panelin bıraktığı iptal işareti
$InternetLoglar    = Join-Path $InternetVeri 'loglar'
$PlayitLog         = Join-Path $InternetLoglar 'playitd.log'         # playitd'nin kendi (dönen) logu
$InternetLog       = Join-Path $InternetLoglar 'internet.log'        # internet.ps1'in logu (gizli bilgi içermez)
$InternetMutexAdi  = 'Local\MCBedrockSunucuInternet'                 # internet.ps1 kurulum işlemi (Indir/Bagla/Sifirla) sürerken tutulur
$PlayitBoruAdi     = Playit-Boru-Adi ([Environment]::UserName)       # \\.\pipe\<ad>; NamedPipeClientStream yalnızca <ad> alır
$PlayitSurum       = '2.1.0'
$PlayitAdres       = 'https://github.com/playit-cloud/playit-agent/releases/download/v2.1.0/playitd-windows-x86_64-signed.exe'
$PlayitBoyut       = 7868512
$PlayitSha256      = '0D41B44091894FA9F4648264BF6A5DD3E11D17BA2EBCB9EBF7F5F5E0D7613FD6'
$PlayitImzaci      = 'O=Developed Methods LLC'
$PlayitProgramAdi  = 'MC Sunucu Paneli 2.0'                          # playit.gg'de "Program" olarak görünür (ASCII, en çok 30: API daha uzununu reddeder)
$PlayitTunelAdi    = 'Minecraft Bedrock'                              # yalnızca ASCII
$PlayitApi         = 'https://api.playit.gg'
$InternetPort      = 19132                                            # oyuncuların yazdığı bağlantı noktası (playit bu türde hep 19132)

$PlanYuksekPerformans = [Guid]'8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$AltGrupDugmeler      = [Guid]'4f971e89-eebd-4455-a8de-9e59040e7347'   # Güç düğmeleri ve kapak
$AyarKapakEylemi      = [Guid]'5ca83367-6e45-459f-a27b-476b1d01c936'   # Kapak kapatma eylemi (0 = hiçbir şey yapma)

function Guc-Hazirla {
  if ('McSunucu.Guc' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
namespace McSunucu {
  public static class Guc {
    [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr guid);
    [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr root, ref Guid scheme);
    [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, out uint value);
    [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr root, ref Guid scheme, ref Guid sub, ref Guid setting, uint value);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr h);
    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);

    public static Guid AktifPlan() {
      IntPtr p;
      uint r = PowerGetActiveScheme(IntPtr.Zero, out p);
      if (r != 0) throw new Win32Exception((int)r);
      try { return (Guid)Marshal.PtrToStructure(p, typeof(Guid)); } finally { LocalFree(p); }
    }
    public static void PlanSec(Guid plan) {
      uint r = PowerSetActiveScheme(IntPtr.Zero, ref plan);
      if (r != 0) throw new Win32Exception((int)r);
    }
    public static uint AcOku(Guid plan, Guid alt, Guid ayar) {
      uint v;
      uint r = PowerReadACValueIndex(IntPtr.Zero, ref plan, ref alt, ref ayar, out v);
      if (r != 0) throw new Win32Exception((int)r);
      return v;
    }
    public static void AcYaz(Guid plan, Guid alt, Guid ayar, uint deger) {
      uint r = PowerWriteACValueIndex(IntPtr.Zero, ref plan, ref alt, ref ayar, deger);
      if (r != 0) throw new Win32Exception((int)r);
    }
    // ES_CONTINUOUS | ES_SYSTEM_REQUIRED: while this thread lives the system does not idle-sleep.
    public static bool UykuEngelle() { return SetThreadExecutionState(0x80000001u) != 0; }
    public static void UykuSerbest() { SetThreadExecutionState(0x80000000u); }
  }
}
'@
}

function Plan-Adi([string]$guid) {
  switch ($guid) {
    '381b4222-f694-41f0-9685-ff5bb260df2e' { 'Dengeli' }
    '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' { 'Yüksek performans' }
    'a1841308-3541-4fab-bc81-f71556f20b4a' { 'Güç tasarrufu' }
    'e9a42b02-d5df-448d-aa00-03f14749eb61' { 'Nihai performans' }
    default { $guid }
  }
}

function Klasorleri-Hazirla {
  foreach ($k in $Komutlar, $Loglar, $Yedekler) {
    if (-not (Test-Path -LiteralPath $k)) { New-Item -ItemType Directory -Path $k -Force | Out-Null }
  }
}

function Durum-Oku {
  if (-not (Test-Path -LiteralPath $DurumDosya)) { return $null }
  for ($i = 0; $i -lt 10; $i++) {
    try { return ([IO.File]::ReadAllText($DurumDosya, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { Start-Sleep -Milliseconds 100 }
  }
  return $null
}

# Metni UTF-8 (BOM'suz) yazar ve diske işler: elektrik kesilse bile dosya boş ya da yarım kalmaz. Hata olursa fırlatır.
function Dosya-Kalici-Yaz([string]$yol, [string]$metin) {
  $bayt = (New-Object Text.UTF8Encoding($false)).GetBytes($metin)
  $fs = New-Object IO.FileStream($yol, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
  try { $fs.Write($bayt, 0, $bayt.Length); $fs.Flush($true) } finally { $fs.Dispose() }
}

# Geçici dosyayı (aynı klasörde) hedefin yerine koyar: MoveFileEx(REPLACE_EXISTING | WRITE_THROUGH). Hedef hiçbir an
# eksik kalmaz (Move-Item -Force ve File.Replace onu bir an siler; okuyan taraf "dosya yok" görür). Hedef o sırada
# okunuyorsa kısa aralıklarla yeniden dener; olmazsa son hatayı fırlatır.
function Dosya-Yerine-Koy([string]$gecici, [string]$hedef) {
  if (-not ('Microsoft.VisualBasic.FileIO.FileSystem' -as [type])) { Add-Type -AssemblyName Microsoft.VisualBasic }
  for ($i = 0; ; $i++) {
    try { [Microsoft.VisualBasic.FileIO.FileSystem]::MoveFile($gecici, $hedef, $true); return }
    catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 50 }
  }
}

function Durum-Yaz($durum) {
  $gecici = $DurumDosya + '.tmp'
  Dosya-Kalici-Yaz $gecici ($durum | ConvertTo-Json -Depth 5)
  # Yer değiştirme olmazsa (dosya uzun süre okunuyor) bu yazım atlanır; ana döngü durmasın diye hata fırlatılmaz.
  try { Dosya-Yerine-Koy $gecici $DurumDosya } catch { }
}

function Ayar-Oku([string]$anahtar) {
  if (-not (Test-Path -LiteralPath $Ayarlar)) { return $null }
  foreach ($s in [IO.File]::ReadAllLines($Ayarlar, [Text.Encoding]::UTF8)) {
    if ($s -match ('^\s*' + [regex]::Escape($anahtar) + '\s*=(.*)$')) { return $Matches[1].Trim() }
  }
  return $null
}

# server.properties'te yalnızca verilen anahtarların satırlarını değiştirir (panelin AyarYaz'ı gibi): diğer
# satırlar, yorumlar, satır sonları (CRLF/LF) ve varsa BOM bayt bayt korunur; dosyada olmayan anahtar sona eklenir.
# Dosya önce geçici bir dosyaya yazılır, sonra eskisinin yerine konur. Hata olursa fırlatır.
# Kullanım: Ayar-Yaz 'level-name' 'Dünyam'   ya da   Ayar-Yaz @{ 'server-name' = 'Sunucum'; 'max-players' = '10' }
function Ayar-Yaz {
  param($Anahtar, [string]$Deger)
  $degerler = New-Object 'System.Collections.Generic.Dictionary[string,string]'   # anahtarlar büyük/küçük harf duyarlı
  if ($Anahtar -is [Collections.IDictionary]) {
    foreach ($k in $Anahtar.Keys) { $degerler[[string]$k] = [string]$Anahtar[$k] }
  } else {
    if (-not $PSBoundParameters.ContainsKey('Deger')) { throw 'Ayar-Yaz: değer verilmedi.' }
    $degerler[[string]$Anahtar] = $Deger
  }
  foreach ($k in $degerler.Keys) {
    if ($k -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]*$') { throw ('Geçersiz ayar adı: ' + $k) }
    if ($degerler[$k].IndexOfAny([char[]]@([char]13, [char]10)) -ge 0) { throw ('Ayar değeri tek satır olmalı: ' + $k) }
  }
  if ($degerler.Count -eq 0) { return }

  # Latin-1 her baytı tek karaktere birebir çevirir: dokunulmayan satırlar (UTF-8 olmasa bile) aynen geri yazılır.
  $latin1 = [Text.Encoding]::GetEncoding(28591)
  $metin = ''
  if (Test-Path -LiteralPath $Ayarlar) {
    $bayt = $null
    for ($i = 0; $null -eq $bayt; $i++) {
      try { $bayt = [IO.File]::ReadAllBytes($Ayarlar) } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
    }
    $metin = $latin1.GetString($bayt)
  }
  $bom = ''
  $bomMetni = $latin1.GetString([byte[]]@(0xEF, 0xBB, 0xBF))
  if ($metin.StartsWith($bomMetni, [StringComparison]::Ordinal)) { $bom = $bomMetni; $metin = $metin.Substring(3) }

  # Satırlar ve her satırın kendi sonu ("`r`n", "`n" ya da son satırda boş).
  $satirlar = New-Object 'System.Collections.Generic.List[string]'
  $sonlar = New-Object 'System.Collections.Generic.List[string]'
  $i = 0
  while ($i -lt $metin.Length) {
    $j = $metin.IndexOf([char]10, $i)
    if ($j -lt 0) { $satirlar.Add($metin.Substring($i)); $sonlar.Add(''); break }
    if ($j -gt $i -and $metin[$j - 1] -eq [char]13) { $satirlar.Add($metin.Substring($i, $j - 1 - $i)); $sonlar.Add("`r`n") }
    else { $satirlar.Add($metin.Substring($i, $j - $i)); $sonlar.Add("`n") }
    $i = $j + 1
  }

  $bulunan = New-Object 'System.Collections.Generic.HashSet[string]'
  $degisti = $false
  for ($n = 0; $n -lt $satirlar.Count; $n++) {
    $s = $satirlar[$n]
    if ($s.TrimStart().StartsWith('#', [StringComparison]::Ordinal)) { continue }
    $e = $s.IndexOf([char]'=')
    if ($e -le 0) { continue }
    $k = $s.Substring(0, $e).Trim()
    if (-not $degerler.ContainsKey($k)) { continue }
    [void]$bulunan.Add($k)
    $yeni = $k + '=' + $latin1.GetString([Text.Encoding]::UTF8.GetBytes($degerler[$k]))
    if ($yeni -cne $s) { $satirlar[$n] = $yeni; $degisti = $true }
  }
  $eksik = @($degerler.Keys | Where-Object { -not $bulunan.Contains($_) })
  if ($eksik.Count -gt 0) {
    $nl = "`r`n"
    if (-not $sonlar.Contains("`r`n") -and $sonlar.Contains("`n")) { $nl = "`n" }
    if ($sonlar.Count -gt 0 -and $sonlar[$sonlar.Count - 1] -eq '') { $sonlar[$sonlar.Count - 1] = $nl }
    foreach ($k in $eksik) {
      $satirlar.Add($k + '=' + $latin1.GetString([Text.Encoding]::UTF8.GetBytes($degerler[$k])))
      $sonlar.Add($nl)
    }
    $degisti = $true
  }
  if (-not $degisti) { return }

  $sb = New-Object System.Text.StringBuilder
  [void]$sb.Append($bom)
  for ($n = 0; $n -lt $satirlar.Count; $n++) { [void]$sb.Append($satirlar[$n]).Append($sonlar[$n]) }
  $gecici = $Ayarlar + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  [IO.File]::WriteAllBytes($gecici, $latin1.GetBytes($sb.ToString()))
  try {
    for ($i = 0; ; $i++) {
      try {
        # [NullString]::Value: PowerShell $null'ı string parametresine "" olarak geçirir; Replace gerçek null ister.
        if ([IO.File]::Exists($Ayarlar)) { [IO.File]::Replace($gecici, $Ayarlar, [NullString]::Value) } else { [IO.File]::Move($gecici, $Ayarlar) }
        break
      } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
    }
  } finally {
    if ([IO.File]::Exists($gecici)) { Remove-Item -LiteralPath $gecici -Force -ErrorAction SilentlyContinue }
  }
}

# Panelin yazdığı yönetim ayarları (yonetim-ayarlari.json). Dosya ya da anahtar yoksa, değer geçersizse o anahtar
# için varsayılan kullanılır; hiçbir durumda hata fırlatmaz. Dönen değer 5 anahtarlı bir hashtable'dır
# (PinOzet gibi yalnızca panelin kullandığı anahtarlar burada okunmaz).
# -Kesin: dosya var ama okunamadıysa (panel o an yazıyor) varsayılanlar yerine $null döner; çağıran eski ayarları
# korur ve sonra yeniden dener (ör. internetten katılım bir anlık okuma hatası yüzünden kapanmasın).
function Yonetim-Ayarlari([switch]$Kesin) {
  $a = @{
    OtoKapanmaDakika = 60                     # 0 (kapalı), 30, 60, 90, 120, 180, 240
    HosgeldinAcik    = $true
    HosgeldinMetni   = $VarsayilanHosgeldin   # 1-200 karakter, tek satır; {ad} ve {sayi} yer tutucuları
    InternetAcik     = $false                 # yalnızca allow-list=true iken açılabilir (panel denetler)
    TelefonErisimi   = $false                 # panel telefondan (yerel ağdan) açılabilir; yalnızca PIN varken (panel denetler)
  }
  try {
    # Panel dosyayı yenisiyle değiştirirken ad bir an yok görünebilir: "yok" demeden önce birkaç kez bakılır.
    $var = Test-Path -LiteralPath $YonetimAyarDosya
    for ($i = 0; $i -lt 3 -and -not $var; $i++) { Start-Sleep -Milliseconds 50; $var = Test-Path -LiteralPath $YonetimAyarDosya }
    if (-not $var) { return $a }
    $metin = $null
    for ($i = 0; $i -lt 5 -and $null -eq $metin; $i++) {
      try { $metin = [IO.File]::ReadAllText($YonetimAyarDosya, [Text.Encoding]::UTF8) } catch { Start-Sleep -Milliseconds 50 }
    }
    if ($null -eq $metin -and $Kesin) { return $null }
    if ([string]::IsNullOrWhiteSpace($metin)) { return $a }
    $j = ConvertFrom-Json -InputObject $metin
    if ($j -isnot [Management.Automation.PSCustomObject]) { return $a }
    $o = $j.PSObject.Properties

    $p = $o['OtoKapanmaDakika']
    if ($p -and ($p.Value -is [int] -or $p.Value -is [long] -or $p.Value -is [decimal] -or $p.Value -is [double])) {
      $d = [double]$p.Value
      if ($d -ge 0 -and $d -le 100000 -and $d -eq [math]::Floor($d) -and $OtoKapanmaSecenekleri -contains [int]$d) { $a.OtoKapanmaDakika = [int]$d }
    }
    $p = $o['HosgeldinAcik']
    if ($p -and $p.Value -is [bool]) { $a.HosgeldinAcik = [bool]$p.Value }
    $p = $o['HosgeldinMetni']
    if ($p -and $p.Value -is [string]) {
      $m = [string]$p.Value
      if ($m.Length -ge 1 -and $m.Length -le 200 -and $m.IndexOfAny([char[]]@([char]13, [char]10)) -lt 0 -and $m.Trim().Length -gt 0) { $a.HosgeldinMetni = $m }
    }
    $p = $o['InternetAcik']
    if ($p -and $p.Value -is [bool]) { $a.InternetAcik = [bool]$p.Value }
    $p = $o['TelefonErisimi']
    if ($p -and $p.Value -is [bool]) { $a.TelefonErisimi = [bool]$p.Value }
  } catch { }
  return $a
}

function Panel-Calisiyor {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($PanelMutexAdi, [ref]$m)) { $m.Dispose(); return $true }
  } catch [System.UnauthorizedAccessException] { return $true }
  return $false
}

function Host-Calisiyor {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($MutexAdi, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

function Guncelleme-Suruyor {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($GuncellemeMutexAdi, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

# Yedekten geri yükleme (geri-yukle.ps1) sürüyor mu? Sürerken sunucu başlatılmaz ve güncelleme yapılmaz.
function Bakim-Suruyor {
  $m = $null
  if ([Threading.Mutex]::TryOpenExisting($BakimMutexAdi, [ref]$m)) { $m.Dispose(); return $true }
  return $false
}

function Sunucu-Surecleri {
  @(Get-Process -Name 'bedrock_server' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -ieq $SunucuExe })
}

# Bu kurulumun playitd süreçleri (tam yol $PlayitExe ile aynı olanlar; büyük/küçük harf duyarsız).
function Playit-Surecleri {
  @(Get-Process -Name 'playitd' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path -ieq $PlayitExe })
}

function Komut-Gonder([string]$komut) {
  Klasorleri-Hazirla
  $ad = (Get-Date -Format 'yyyyMMdd-HHmmss-fff') + '-' + [Guid]::NewGuid().ToString('N').Substring(0, 6)
  $gecici = Join-Path $Komutlar ($ad + '.tmp')
  [IO.File]::WriteAllText($gecici, $komut, (New-Object Text.UTF8Encoding($false)))
  Move-Item -LiteralPath $gecici -Destination (Join-Path $Komutlar ($ad + '.cmd.txt'))
}

# Bir metni JSON dizesinin içine konacak biçimde kaçırır (çevreleyen tırnaklar hariç). ASCII dışı karakterler
# \uXXXX olur; böylece oyuna gönderilen tellraw metinleri ve geri-yukle.ps1'in sonuç satırı, hangi kod
# sayfasıyla okunursa okunsun bozulmaz.
function Json-Metin([string]$s) {
  $sb = New-Object System.Text.StringBuilder
  foreach ($ch in $s.ToCharArray()) {
    $c = [int]$ch
    if ($c -eq 34) { [void]$sb.Append('\"') }
    elseif ($c -eq 92) { [void]$sb.Append('\\') }
    elseif ($c -lt 32 -or $c -gt 126) { [void]$sb.Append('\u' + $c.ToString('x4')) }
    else { [void]$sb.Append($ch) }
  }
  $sb.ToString()
}

# Kapak eyleminin değiştirildiği plan: durum.json KapakPlani (Yüksek performans planı bu bilgisayarda yoksa etkin plan
# kullanılır ve buraya yazılır); yoksa ya da okunamazsa Yüksek performans (eski durum.json dosyaları).
function Kapak-Plani($durum) {
  $g = [Guid]::Empty
  if ($durum -and [Guid]::TryParse([string]$durum.KapakPlani, [ref]$g)) { return $g }
  return $PlanYuksekPerformans
}

function Guc-GeriYukle($durum) {
  Guc-Hazirla
  $sonuc = New-Object System.Collections.Generic.List[string]
  $kapakPlani = Kapak-Plani $durum
  $planDegismedi = $false   # Yüksek performans yoktu: plan hiç değiştirilmedi, yalnızca o planın kapak ayarı
  if ($kapakPlani -ne $PlanYuksekPerformans -and $durum.OncekiPlan) {
    try { $planDegismedi = ([Guid][string]$durum.OncekiPlan) -eq $kapakPlani } catch { }
  }
  if ($null -ne $durum.OncekiKapakAC) {
    try {
      [McSunucu.Guc]::AcYaz($kapakPlani, $AltGrupDugmeler, $AyarKapakEylemi, [uint32]$durum.OncekiKapakAC)
      # Etkin planda yazılan değer ancak plan yeniden seçilince uygulanır.
      if ($kapakPlani -ne $PlanYuksekPerformans) {
        try { if ([McSunucu.Guc]::AktifPlan() -eq $kapakPlani) { [McSunucu.Guc]::PlanSec($kapakPlani) } } catch { }
      }
      $sonuc.Add('Kapak ayarı eski haline döndü (prizdeyken kapak kapatılınca yine uyuyacak).')
    } catch { $sonuc.Add('UYARI: kapak ayarı geri alınamadı: ' + $_.Exception.Message) }
  }
  if ($durum.OncekiPlan -and -not $planDegismedi) {
    try {
      [McSunucu.Guc]::PlanSec([Guid]$durum.OncekiPlan)
      $sonuc.Add('Güç planı eski haline döndü: ' + (Plan-Adi $durum.OncekiPlan) + '.')
    } catch { $sonuc.Add('UYARI: güç planı geri alınamadı: ' + $_.Exception.Message) }
  }
  return , $sonuc
}

# Dünyaların ve üç ayar dosyasının yedeğini alır; en yeni $YedekSayisi yedek kalır. -Koru <zip adı>: o yedek (ör. şu an
# geri yüklenen) sırası gelse de silinmez; bir sonraki yedeğe kadar sınırın bir fazlası kalabilir (Korunan dolar).
function Yedek-Al([string]$Koru) {
  Klasorleri-Hazirla
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  Get-ChildItem -LiteralPath $Yedekler -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'yedek_*.zip.tmp' } | Remove-Item -Force -ErrorAction SilentlyContinue
  $hedef = Join-Path $Yedekler ('yedek_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.zip')
  $gecici = $hedef + '.tmp'
  $sayi = 0
  $zip = [IO.Compression.ZipFile]::Open($gecici, [IO.Compression.ZipArchiveMode]::Create)
  try {
    $dunyalar = Join-Path $Kok 'worlds'
    if (Test-Path -LiteralPath $dunyalar) {
      foreach ($f in @(Get-ChildItem -LiteralPath $dunyalar -Recurse -File -Force)) {
        $ic = 'worlds/' + $f.FullName.Substring($dunyalar.Length + 1).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f.FullName, $ic, [IO.Compression.CompressionLevel]::Optimal)
        $sayi++
      }
    }
    foreach ($n in 'server.properties', 'allowlist.json', 'permissions.json') {
      $f = Join-Path $Kok $n
      if (Test-Path -LiteralPath $f) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $f, $n, [IO.Compression.CompressionLevel]::Optimal); $sayi++ }
    }
  } finally { $zip.Dispose() }
  Move-Item -LiteralPath $gecici -Destination $hedef
  $hepsi = @(Get-ChildItem -LiteralPath $Yedekler -File | Where-Object { $_.Name -like 'yedek_*.zip' } | Sort-Object Name -Descending)
  $silinen = @()
  $korunan = $null
  if ($hepsi.Count -gt $YedekSayisi) {
    foreach ($eski in $hepsi[$YedekSayisi..($hepsi.Count - 1)]) {
      if ($Koru -and $eski.Name -ieq $Koru) { $korunan = $eski.Name; continue }
      Remove-Item -LiteralPath $eski.FullName -Force; $silinen += $eski.Name
    }
  }
  [pscustomobject]@{
    Yol     = $hedef
    MB      = [math]::Round((Get-Item -LiteralPath $hedef).Length / 1MB, 1)
    Dosya   = $sayi
    Silinen = $silinen
    Korunan = $korunan
    Toplam  = $hepsi.Count - $silinen.Count
  }
}

function Loglari-Temizle {
  $hepsi = @(Get-ChildItem -LiteralPath $Loglar -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'sunucu_*.log' } | Sort-Object Name -Descending)
  if ($hepsi.Count -gt $LogSayisi) {
    $hepsi[$LogSayisi..($hepsi.Count - 1)] | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
  }
}

function Yerel-IP {
  # Varsayilan agi olan (IPv4 gecidi tanimli) acik bagdastiricilarin IPv4 adresleri.
  # .NET ile okunur; Get-NetIPConfiguration ilk cagrida ~8 sn surdugu icin kullanilmaz.
  try {
    @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
      Where-Object { $_.OperationalStatus -eq 'Up' -and $_.NetworkInterfaceType -ne 'Loopback' } |
      ForEach-Object {
        $ozellik = $_.GetIPProperties()
        $gecit = @($ozellik.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
        if ($gecit.Count -gt 0) {
          $ozellik.UnicastAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.Address.ToString() }
        }
      })
  } catch { @() }
}

function Satir-Yaz([string]$s) {
  $renk = 'Gray'
  if ($s -like '`[Yönetim*') { $renk = 'Cyan' }
  elseif ($s -match '\bERROR\b|\bHATA\b') { $renk = 'Red' }
  elseif ($s -match '\bWARN') { $renk = 'Yellow' }
  elseif ($s -match 'Player connected|Server started') { $renk = 'Green' }
  elseif ($s -match 'Player disconnected') { $renk = 'DarkYellow' }
  Write-Host $s -ForegroundColor $renk
}

function Log-Ac([string]$yol, [bool]$sondan) {
  $fs = New-Object IO.FileStream($yol, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete')
  if ($sondan) { [void]$fs.Seek(0, [IO.SeekOrigin]::End) }
  New-Object IO.StreamReader($fs, (New-Object Text.UTF8Encoding($false)))
}

function Log-Bosalt($okuyucu) {
  if (-not $okuyucu) { return }
  $s = $okuyucu.ReadLine()
  while ($null -ne $s) { Satir-Yaz $s; $s = $okuyucu.ReadLine() }
}

function Pencereyi-Kapat([int]$saniye = 30) {
  Write-Host ''
  Write-Host ('Bu pencere {0} saniye sonra kapanacak (hemen kapatmak için bir tuşa basın).' -f $saniye) -ForegroundColor DarkGray
  $bitis = (Get-Date).AddSeconds($saniye)
  while ((Get-Date) -lt $bitis) {
    try { if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); break } } catch { }
    Start-Sleep -Milliseconds 200
  }
}

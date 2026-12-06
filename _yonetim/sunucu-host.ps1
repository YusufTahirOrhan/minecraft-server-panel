# Minecraft Bedrock sunucusunu arka planda (pencere olmadan) çalıştıran yönetim süreci.
# "Sunucuyu Başlat" kısayolu başlatır; elle çalıştırmanız gerekmez.
#  - Sunucu açık kaldıkça bilgisayarın uykuya geçmesini engeller (her zaman).
#  - Yönetim ayarlarında GucPlaniDegistir açıksa güç planını Yüksek performansa alır ve prizdeyken kapak kapatılınca
#    uyumamasını sağlar; kapalıysa (varsayılan) güç planına ve kapak ayarına hiç dokunmaz. Önceki bir oturumun yarım
#    kalan değişikliği (durum.json OncekiPlan / OncekiKapakAC) ayar kapalı olsa da geri alınır.
#  - Kullanıcıya gösterilen / loga yazılan metinler yönetim ayarlarındaki dile (Dil: tr / en) göredir.
#  - Sunucu çıktısını loglar\ klasörüne yazar; komutlar\ klasörüne bırakılan komutları sunucuya iletir.
#  - Yönetim ayarlarına (yonetim-ayarlari.json) göre: kimse bağlı değilken süre dolunca sunucuyu kendisi kapatır,
#    oyuna girenlere hoş geldin mesajı gönderir.
#  - İnternetten katılım açıksa (InternetAcik) sunucu hazır olunca playit aracını (playitd) başlatır ve izler;
#    sunucu kapanmadan önce onu kapatır.
#  - Kapanışta dünyayı yedekler (son 10 yedek), güç (değiştirildiyse) ve uyku ayarlarını eski haline döndürür.
#  - Windows kapanırken ya da oturum kapanırken (gizli bir pencereyle haber alır) değiştirilen güç ayarlarını hemen geri yükler ve
#    sunucuya 'stop' gönderir (dünya kaydedilir).
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ortak.ps1')

$olusturuldu = $false
$mutex = New-Object System.Threading.Mutex($true, $MutexAdi, [ref]$olusturuldu)
if (-not $olusturuldu) { $mutex.Dispose(); exit 3 }

# İnternetten katılım (playit) yardımcıları. Yüklenemezse sunucu yine çalışır; yalnızca internetten katılım çalışmaz.
$script:internetYuklendi = $false
$script:internetYukHatasi = $null
try { . (Join-Path $PSScriptRoot 'internet.ps1'); $script:internetYuklendi = $true } catch { $script:internetYukHatasi = $_.Exception.Message }

$script:yazici = $null
function Log([string]$m) {
  # Önek: Türkçede "[Yönetim <zaman>]", İngilizcede "[Manager <zaman>]" (panel ve Satir-Yaz ikisini de tanır).
  if ($script:yazici) { try { $script:yazici.WriteLine((Dil-Metni '[Yönetim ' '[Manager ') + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m) } catch { } }
}

$p = $null
$durum = $null
$kapanis = $null
$sunucuBasladi = $false
$hatalar = New-Object System.Collections.Generic.List[string]
$oyuncuDetay = [ordered]@{}          # bağlı oyuncular: ad -> { Ad, Xuid, Giris }
$script:gecmis = [ordered]@{}         # daha önce bağlananlar: xuid -> kayıt (oyuncular.json)
$script:listeSonuc = $null
$script:konumSira = New-Object 'System.Collections.Generic.Queue[object]'
$script:konumSonuclar = New-Object 'System.Collections.Generic.List[object]'
$script:konumTampon = $null
$script:konumDerinlik = 0
$script:ayarlar = Yonetim-Ayarlari     # yönetim ayarları; döngüde en sık 5 saniyede bir yeniden okunur
$script:ayarZamani = Get-Date
$script:bosBaslangic = $null           # kimsenin bağlı olmadığı andan beri (otomatik kapanma için); biri bağlıysa $null
$script:karsilanan = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
$utf8 = New-Object System.Text.UTF8Encoding($false)
# İnternetten katılım (playit) durumu
$script:playit = $null                  # playitd süreci (yalnızca sunucu hazırken ve InternetAcik açıkken)
$script:playitStderr = $null            # playitd'nin hata çıkışı (StreamReader)
$script:playitHata = $null              # hata çıkışından bekleyen satır okuma görevi
$script:playitBaslangic = $null
$script:playitSonIpc = $null            # son başarılı IPC yanıtının zamanı
$script:playitYenidenSayisi = 0         # bu oturumda beklenmedik kapanıştan sonra yeniden başlatma sayısı (en çok 3)
$script:playitYenidenZamani = $null     # beklenmedik kapanıştan 30 sn sonra
$script:internetYoklama = [datetime]::MinValue
$script:internetAgentId = $null         # get_state'ten
$script:sonAdres = $null                # loga yazılan son adres (her adres bir kez loglanır)
$script:tunelSurec = $null              # internet.ps1 -Islem Tunel alt süreci (aynı anda en çok bir tane)
$script:tunelBaslangic = $null
$script:tunelSonDeneme = $null          # en sık dakikada bir deneme
$script:tunelZorla = $false             # __INTERNET_YENIDEN__: 30 dakikalık ret beklemesi bir kez atlanır
$script:dogrulanacakTunel = $null       # yalnızca hedefiyle bulunan, türü tünel alt süreciyle doğrulanan tünelin kimliği
$script:reddedilenTuneller = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)   # doğrulanamayanlar
$script:isNesnesi = $null               # playitd'nin bağlı olduğu Job Object (bu süreç ölünce Windows playitd'yi kapatır)
$script:oturumSonu = $false             # Windows kapanış bildirimi (McSunucu.OturumSonu) kuruldu mu

function Gonder-Ham([string]$komut) {
  $b = $utf8.GetBytes($komut + "`n")
  $p.StandardInput.BaseStream.Write($b, 0, $b.Length)
  $p.StandardInput.BaseStream.Flush()
}

function Gonder([string]$komut) {
  Gonder-Ham $komut
  Log ('> ' + $komut)
}

# Geçici dosyaya yazıp (diske işlenir) hedefin yerine koyar; hedef hiçbir an eksik kalmaz (ortak.ps1).
function Dosya-Yaz([string]$yol, [string]$metin) {
  $gecici = $yol + '.tmp'
  Dosya-Kalici-Yaz $gecici $metin
  try { Dosya-Yerine-Koy $gecici $yol } catch { }
}

# --- Oyuncu geçmişi (oyuncular.json) ---
function Gecmis-Yukle {
  if (-not (Test-Path -LiteralPath $OyuncuDosya)) { return }
  try {
    $veri = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($OyuncuDosya, [Text.Encoding]::UTF8))
    foreach ($o in $veri) {
      if ($o -and $o.Xuid) {
        $script:gecmis[[string]$o.Xuid] = [ordered]@{
          Ad = [string]$o.Ad; Xuid = [string]$o.Xuid; IlkGiris = $o.IlkGiris; SonGiris = $o.SonGiris
          SonCikis = $o.SonCikis; ToplamDakika = [double]$o.ToplamDakika; OturumSayisi = [int]$o.OturumSayisi
        }
      }
    }
  } catch { Log ((Dil-Metni 'UYARI: oyuncu geçmişi okunamadı: ' 'WARNING: could not read the player history: ') + $_.Exception.Message) }
}

# Not: PowerShell 5.1'de ConvertTo-Json, @(...) ile sarılmış listelerde "Argument types do not match"
# hatası verebiliyor; bu yüzden listeler List[object].ToArray() ile diziye çevriliyor.
function Liste-Yap($ogeler) {
  $l = New-Object 'System.Collections.Generic.List[object]'
  foreach ($o in $ogeler) { $l.Add($o) }
  , $l
}

function Gecmis-Yaz {
  try { Dosya-Yaz $OyuncuDosya (ConvertTo-Json -InputObject (Liste-Yap $script:gecmis.Values).ToArray() -Depth 3) } catch { }
}

# --- Kimse yokken otomatik kapanma ---
function Oto-Aciklama([int]$dakika) {
  if ($dakika -le 0) { return (Dil-Metni 'Kimse yokken otomatik kapanma kapalı.' 'Automatic shutdown when nobody is online is off.') }
  return ((Dil-Metni 'Kimse bağlı değilken {0} dakika sonra sunucu otomatik kapanır.' 'The server shuts down automatically after {0} minutes with nobody online.') -f $dakika)
}

# Otomatik kapanma zamanı geldi mi? (yan etkisi yok)
function Oto-Kapanmali([int]$dakika, $bosBaslangic, [int]$oyuncuSayisi, [string]$durumAdi, [datetime]$simdi) {
  if ($dakika -le 0 -or $null -eq $bosBaslangic -or $oyuncuSayisi -gt 0 -or $durumAdi -ne 'calisiyor') { return $false }
  return (($simdi - [datetime]$bosBaslangic).TotalMinutes -ge $dakika)
}

# durum.json'daki OtoKapanmaDakika / BosBaslangic alanlarını günceller; değer değiştiyse $true döner (dosyayı yazmaz).
function Oto-Alanlari {
  $dk = [int]$script:ayarlar.OtoKapanmaDakika
  $bos = $null
  if ($null -ne $script:bosBaslangic) { $bos = $script:bosBaslangic.ToString('s') }
  if ($durum.OtoKapanmaDakika -eq $dk -and [string]$durum.BosBaslangic -eq [string]$bos) { return $false }
  $durum.OtoKapanmaDakika = $dk
  $durum.BosBaslangic = $bos
  return $true
}

function Ayarlari-Yenile {
  $script:ayarZamani = Get-Date
  $yeni = Yonetim-Ayarlari -Kesin
  if ($null -eq $yeni) { return }   # dosya o an okunamadı (panel yazıyor): eski ayarlar kalır, 5 sn sonra yeniden denenir
  if ($yeni.OtoKapanmaDakika -ne $script:ayarlar.OtoKapanmaDakika) { Log ((Dil-Metni 'Otomatik kapanma ayarı değişti. ' 'Automatic shutdown setting changed. ') + (Oto-Aciklama $yeni.OtoKapanmaDakika)) }
  if ($yeni.HosgeldinAcik -ne $script:ayarlar.HosgeldinAcik) {
    if ($yeni.HosgeldinAcik) { Log (Dil-Metni 'Hoş geldin mesajı açıldı.' 'Welcome message turned on.') } else { Log (Dil-Metni 'Hoş geldin mesajı kapatıldı.' 'Welcome message turned off.') }
  }
  # Güç planı ayarı açılışta uygulanır; oturum sırasında değişirse bir sonraki açılışta geçerli olur (yapılan
  # değişiklik, varsa, kapanışta yine geri alınır).
  if ([bool]$yeni.GucPlaniDegistir -ne [bool]$script:ayarlar.GucPlaniDegistir) {
    Log (Dil-Metni 'Güç planı ayarı değişti; sunucu bir sonraki açılışında geçerli olacak.' 'Power plan setting changed; it takes effect the next time the server starts.')
  }
  $eskiInternet = [bool]$script:ayarlar.InternetAcik
  $script:ayarlar = $yeni
  # Periyodik yenileme sunucuyu durduramaz: durum.json yazılamazsa yalnızca uyarı (sonraki değişiklikte yine yazılır).
  if ($durum -and (Oto-Alanlari)) { try { Durum-Yaz $durum } catch { Log ((Dil-Metni 'UYARI: durum.json yazılamadı: ' 'WARNING: could not write durum.json: ') + $_.Exception.Message) } }
  if ([bool]$yeni.InternetAcik -ne $eskiInternet) { Internet-Ayar-Degisti }
}

function Durum-Oyunculari-Yaz {
  $durum.Oyuncular = (Liste-Yap $oyuncuDetay.Keys).ToArray()
  $durum.OyuncuDetay = (Liste-Yap $oyuncuDetay.Values).ToArray()
  [void](Oto-Alanlari)
  Durum-Yaz $durum
}

function Oyuncu-Girdi([string]$ad, [string]$xuid) {
  $simdi = (Get-Date).ToString('s')
  $script:bosBaslangic = $null
  $oyuncuDetay[$ad] = [ordered]@{ Ad = $ad; Xuid = $xuid; Giris = $simdi }
  if ($xuid) {
    $k = $script:gecmis[$xuid]
    if (-not $k) {
      $k = [ordered]@{ Ad = $ad; Xuid = $xuid; IlkGiris = $simdi; SonGiris = $simdi; SonCikis = $null; ToplamDakika = 0.0; OturumSayisi = 0 }
      $script:gecmis[$xuid] = $k
    }
    $k.Ad = $ad; $k.SonGiris = $simdi; $k.OturumSayisi = [int]$k.OturumSayisi + 1
    Gecmis-Yaz
  }
  Durum-Oyunculari-Yaz
}

function Oyuncu-Cikti([string]$ad) {
  $d = $oyuncuDetay[$ad]
  if ($d -and $d.Xuid -and $script:gecmis[$d.Xuid]) {
    $k = $script:gecmis[$d.Xuid]
    $simdi = Get-Date
    $k.ToplamDakika = [math]::Round([double]$k.ToplamDakika + ($simdi - [datetime]$d.Giris).TotalMinutes, 1)
    $k.SonCikis = $simdi.ToString('s')
    Gecmis-Yaz
  }
  $vardi = $oyuncuDetay.Contains($ad)
  $oyuncuDetay.Remove($ad)
  [void]$script:karsilanan.Remove($ad)
  # Bağlı oyuncu sayısı 0'a indi: otomatik kapanma süresi buradan sayılır.
  if ($oyuncuDetay.Count -eq 0 -and ($vardi -or $null -eq $script:bosBaslangic)) { $script:bosBaslangic = Get-Date }
  Durum-Oyunculari-Yaz
}

# --- Oyuncu konumları (konumlar.json; panel "__KONUM__" ile ister) ---
# Her bağlı oyuncu için sessizce "querytarget" gönderilir; yanıtlar loga yazılmadan yakalanır.
function Konum-Yaz($liste) {
  try { Dosya-Yaz $KonumDosya (ConvertTo-Json -InputObject ([ordered]@{ Zaman = (Get-Date).ToString('s'); Oyuncular = (Liste-Yap $liste).ToArray() }) -Depth 4) } catch { }
}

function Konum-Iste {
  $simdi = Get-Date
  if ($script:konumSira.Count -gt 0 -and ($simdi - $script:konumSira.Peek().Zaman).TotalSeconds -gt 5) {
    $script:konumSira.Clear(); $script:konumTampon = $null
  }
  if ($script:konumSira.Count -gt 0) { return }
  if ($oyuncuDetay.Count -eq 0) { Konum-Yaz @(); return }
  $script:konumSonuclar.Clear()
  foreach ($ad in @($oyuncuDetay.Keys)) {
    $script:konumSira.Enqueue(@{ Ad = $ad; Zaman = $simdi })
    Gonder-Ham ('querytarget @a[name="' + $ad + '"]')
  }
}

function Parantez-Farki([string]$s) { ($s.Split('[').Count - 1) - ($s.Split(']').Count - 1) }

function Konum-Tamamla {
  $metin = $script:konumTampon.ToString()
  $script:konumTampon = $null
  $istek = $null
  if ($script:konumSira.Count -gt 0) { $istek = $script:konumSira.Dequeue() }
  try {
    $veri = ConvertFrom-Json -InputObject $metin
    foreach ($v in $veri) {
      if ($istek -and $v.position) {
        $script:konumSonuclar.Add([ordered]@{
          Ad = $istek.Ad; Boyut = [int]$v.dimension
          X = [math]::Round([double]$v.position.x, 1); Y = [math]::Round([double]$v.position.y, 1); Z = [math]::Round([double]$v.position.z, 1)
          Yon = [math]::Round([double]$v.yRot)
        })
      }
      break
    }
  } catch { }
  if ($script:konumSira.Count -eq 0) { Konum-Yaz $script:konumSonuclar }
}

# Sunucu çıktısındaki bir satır konum yanıtıysa yakalar ve $true döner (bu satırlar loga yazılmaz).
function Konum-Satiri([string]$s) {
  if ($null -ne $script:konumTampon) {
    [void]$script:konumTampon.AppendLine($s)
    $script:konumDerinlik += Parantez-Farki $s
    if ($script:konumDerinlik -le 0) { Konum-Tamamla }
    return $true
  }
  if ($script:konumSira.Count -eq 0) { return $false }
  $i = $s.IndexOf('Target data:')
  if ($i -ge 0) {
    $govde = $s.Substring($i + 12)
    $script:konumTampon = New-Object System.Text.StringBuilder
    [void]$script:konumTampon.AppendLine($govde)
    $script:konumDerinlik = Parantez-Farki $govde
    if ($script:konumDerinlik -le 0) { Konum-Tamamla }
    return $true
  }
  if ($s -match 'No targets matched selector') {
    [void]$script:konumSira.Dequeue()
    if ($script:konumSira.Count -eq 0) { Konum-Yaz $script:konumSonuclar }
    return $true
  }
  return $false
}

# Oyuna gönderilen metinler JSON içinde: Json-Metin (ortak.ps1) ASCII dışı karakterleri \uXXXX olarak kaçırır.
function Duyur([string]$metin) { Gonder ('tellraw @a {"rawtext":[{"text":"' + (Json-Metin $metin) + '"}]}') }

# --- Hoş geldin mesajı ---
# "Player Spawned: <ad> xuid: ..." satırından oyuncu adını çıkarır (ad boşluk içerebilir); satır değilse $null.
function Dogan-Oyuncu([string]$s) {
  if ($s -match 'Player Spawned:\s*(.+?),?\s+xuid:') { return $Matches[1].Trim() }
  return $null
}

# Yalnızca o oyuncuya gidecek tellraw komutu; mesaj kapalıysa ya da ad komutta kullanılamıyorsa $null.
function Hosgeldin-Komutu([string]$ad, [int]$sayi, $ayarlar) {
  if (-not $ayarlar -or -not $ayarlar.HosgeldinAcik) { return $null }
  if ([string]::IsNullOrWhiteSpace($ad) -or $ad.IndexOfAny([char[]]@([char]34, [char]92, [char]13, [char]10)) -ge 0) { return $null }
  $sablon = [string]$ayarlar.HosgeldinMetni
  # Varsayılan metin (iki dilden biri) geçerli dilde gönderilir; kullanıcının kendi metni olduğu gibi.
  if (-not $sablon -or $sablon -ceq $VarsayilanHosgeldin -or $sablon -ceq $VarsayilanHosgeldinEn) { $sablon = Varsayilan-Hosgeldin }
  $metin = $sablon.Replace('{ad}', $ad).Replace('{sayi}', [string]$sayi)
  return ('tellraw "' + $ad + '" {"rawtext":[{"text":"' + (Json-Metin ('§e' + $metin)) + '"}]}')
}

function Hosgeldin-Gonder([string]$ad) {
  if (-not $ad -or $script:karsilanan.Contains($ad)) { return }   # aynı oturumda bir kez
  $sayi = $oyuncuDetay.Count
  if (-not $oyuncuDetay.Contains($ad)) { $sayi++ }
  $komut = Hosgeldin-Komutu $ad $sayi $script:ayarlar
  if (-not $komut) { return }
  try {
    Gonder-Ham $komut   # JSON loga yazılmaz
    [void]$script:karsilanan.Add($ad)
    Log ((Dil-Metni 'Hoş geldin mesajı gönderildi: ' 'Welcome message sent: ') + $ad)
  } catch { Log ((Dil-Metni 'UYARI: hoş geldin mesajı gönderilemedi: ' 'WARNING: could not send the welcome message: ') + $_.Exception.Message) }
}

# --- Telefondan erişim ---
# Açıkken panel sürekli çalışmalı (telefonlar ona bağlanır). Panel kapalıysa (ör. elle kapatıldı) arka planda başlatılır.
function Panel-Baslat {
  try {
    if (Panel-Calisiyor) { return }
    if (-not (Test-Path -LiteralPath $PanelExe)) { Log (Dil-Metni 'UYARI: telefondan erişim açık ama panel programı bulunamadı.' 'WARNING: phone access is on but the panel program was not found.'); return }
    # Start-Process -WorkingDirectory yolu joker sayar (klasör adında [ ] varsa açılmaz); ProcessStartInfo yolu olduğu
    # gibi alır. UseShellExecute: Start-Process gibi ayrı başlar, bu sürecin hiçbir tanıtıcısını miras almaz.
    $psi = New-Object System.Diagnostics.ProcessStartInfo($PanelExe)
    $psi.Arguments = '--tarayici-yok'
    $psi.WorkingDirectory = $Yonetim
    $psi.UseShellExecute = $true
    $panel = [System.Diagnostics.Process]::Start($psi)
    if ($panel) { $panel.Dispose() }
    Log (Dil-Metni 'Telefondan erişim açık: panel arka planda başlatıldı.' 'Phone access is on: the panel was started in the background.')
  } catch { Log ((Dil-Metni 'UYARI: panel başlatılamadı: ' 'WARNING: could not start the panel: ') + $_.Exception.Message) }
}

# --- İnternetten katılım (playit.gg) ---
# playitd yalnızca sunucu hazırken ("Server started.") ve InternetAcik açıkken çalışır; sunucuya 'stop' gönderilmeden
# önce kapatılır. Buradaki her şey hata yalıtımlıdır: internet tarafındaki bir sorun Internet.Durum 'hata' ve bir log
# satırı olur; sunucuyu, kapanışı, yedeği ya da güç ayarlarının geri yüklenmesini asla etkilemez.
# Gizli anahtarı sunucu hiç okumaz: playitd'ye yalnızca dosyanın yolu verilir. HTTPS işleri yalnızca
# internet.ps1 -Islem Tunel alt sürecinde yapılır; ana döngüde yalnızca süre sınırlı IPC (en çok ~4 sn) vardır.

function Internet-Bos { [ordered]@{ Durum = 'kapali'; Adres = $null; Port = $InternetPort; Mesaj = $null; WebSitesiBaglantisi = $null } }

# durum.json'daki Internet kaydını günceller; yalnızca bir değer değiştiyse dosyayı yazar.
function Internet-Ayarla([string]$durumAdi, $adres = $null, $mesaj = $null, $webSitesi = $null) {
  try {
    if (-not $durum) { return }
    $i = $durum.Internet
    if ($null -eq $i) { $i = Internet-Bos; $durum.Internet = $i }
    if ([string]$i.Durum -ceq $durumAdi -and [string]$i.Adres -ceq [string]$adres -and [string]$i.Mesaj -ceq [string]$mesaj -and [string]$i.WebSitesiBaglantisi -ceq [string]$webSitesi) { return }
    $i.Durum = $durumAdi
    $i.Adres = $adres
    $i.Mesaj = $mesaj
    $i.WebSitesiBaglantisi = $webSitesi
    Durum-Yaz $durum
  } catch { Log ((Dil-Metni 'UYARI: durum.json yazılamadı: ' 'WARNING: could not write durum.json: ') + $_.Exception.Message) }
}

# playitd başlatılabilir mi? Uygunsa $null, değilse kullanıcıya gösterilecek neden.
function Internet-Engel {
  if (-not $script:internetYuklendi) { return (Dil-Metni 'İnternetten katılım bileşeni (internet.ps1) yüklenemedi; uygulamayı yeniden kurun.' 'The online play component (internet.ps1) could not be loaded; reinstall the app.') }
  if (-not (Test-Path -LiteralPath $PlayitExe) -or -not (Test-Path -LiteralPath $PlayitToml)) { return (Internet-Metni 'kurulum') }
  # Panel de denetler; burada server.properties'e yeniden bakılır (sonradan değiştiyse): izin listesi kapalıyken
  # sunucu internete açılmaz.
  if ((Ayar-Oku 'allow-list') -cne 'true') { return (Dil-Metni "İnternetten katılım için önce 'İzinli oyuncular' listesini açın ve en az bir oyuncu ekleyin." "To use online play, first turn on the allowlist and add at least one player.") }
  return (Tasima-Denetle)
}

# Yalnızca bu süreçte gereken Windows yardımcıları (C# 5, bir kez derlenir):
#  - McSunucu.Is: playitd'yi bu sürecin ömrüne bağlayan Job Object (JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE).
#  - McSunucu.OturumSonu: Windows kapanırken / oturum kapanırken haber alan gizli pencere (kendi iş parçacığında).
#    Gizli konsollu ve user32 yüklü bir süreç SetConsoleCtrlHandler ile kapanış olaylarını almaz; pencere mesajlarını
#    (WM_QUERYENDSESSION / WM_ENDSESSION) alır. Gelince önce güç ayarları geri yüklenir (milisaniyeler), sonra sunucuya
#    'stop' gönderilip en çok 8 sn kapanması beklenir. PowerShell koduna dokunmaz (başka iş parçacığında çalışır).
function Yardimci-Turler {
  if ('McSunucu.OturumSonu' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
namespace McSunucu {
  public static class Is {
    [StructLayout(LayoutKind.Sequential)]
    struct Temel {
      public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags;
      public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit;
      public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct GirdiCikti { public ulong A, B, C, D, E, F; }
    [StructLayout(LayoutKind.Sequential)]
    struct Genis {
      public Temel Basic; public GirdiCikti Io; public UIntPtr ProcessMemoryLimit; public UIntPtr JobMemoryLimit;
      public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed;
    }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr nitelik, string ad);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr j, int sinif, ref Genis bilgi, uint boyut);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr j, IntPtr surec);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    // Nitelik NULL: tanıtıcı devredilemez; sunucu ve tünel alt süreçleri onu miras alıp işi açık tutamaz. Tanıtıcı
    // bilerek hiç kapatılmaz: bu süreç bitince Windows kapatır ve işteki süreçleri sonlandırır.
    public static IntPtr Olustur() {
      IntPtr j = CreateJobObject(IntPtr.Zero, null);
      if (j == IntPtr.Zero) throw new Win32Exception();
      Genis g = new Genis();
      g.Basic.LimitFlags = 0x2000;   // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
      if (!SetInformationJobObject(j, 9, ref g, (uint)Marshal.SizeOf(typeof(Genis)))) {
        int e = Marshal.GetLastWin32Error();
        CloseHandle(j);
        throw new Win32Exception(e);
      }
      return j;
    }
    public static void Ata(IntPtr j, IntPtr surec) {
      if (!AssignProcessToJobObject(j, surec)) throw new Win32Exception();
    }
  }

  public static class OturumSonu {
    delegate IntPtr PencereIslevi(IntPtr h, uint m, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASS {
      public uint style; public PencereIslevi lpfnWndProc; public int cbClsExtra; public int cbWndExtra;
      public IntPtr hInstance; public IntPtr hIcon; public IntPtr hCursor; public IntPtr hbrBackground;
      public string lpszMenuName; public string lpszClassName;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int x; public int y; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassW(ref WNDCLASS wc);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateWindowExW(uint ek, string sinif, string ad, uint stil, int x, int y, int en, int boy, IntPtr ust, IntPtr menu, IntPtr ornek, IntPtr param);
    [DllImport("user32.dll")] static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern int GetMessageW(out MSG m, IntPtr h, uint ilk, uint son);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool ShutdownBlockReasonCreate(IntPtr h, string neden);
    [DllImport("user32.dll")] static extern bool ShutdownBlockReasonDestroy(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandleW(IntPtr ad);
    [DllImport("kernel32.dll")] static extern bool SetProcessShutdownParameters(uint duzey, uint bayrak);
    [DllImport("powrprof.dll")] static extern uint PowerSetActiveScheme(IntPtr kok, ref Guid plan);
    [DllImport("powrprof.dll")] static extern uint PowerWriteACValueIndex(IntPtr kok, ref Guid plan, ref Guid alt, ref Guid ayar, uint deger);

    static PencereIslevi islev;   // yerel koddan çağrılır: temsilci toplanmasın
    static readonly object kilit = new object();
    static readonly List<string> olaylar = new List<string>();
    static bool kapakVar, planVar;
    static Guid kapakPlani, kapakAltGrubu, kapakAyari, oncekiPlan;
    static uint oncekiKapak;
    static Process sunucu;
    static Stream sunucuGirdisi;
    static volatile bool bitiyor;
    public static IntPtr Pencere;
    public static int BeklemeMs = 8000;
    public static string Neden = "Minecraft sunucusu kapatılıyor; dünya kaydediliyor.";

    public static bool Bitiyor { get { return bitiyor; } }
    public static string[] Olaylar { get { lock (kilit) { return olaylar.ToArray(); } } }
    static void Olay(string s) { lock (kilit) { olaylar.Add(s); } }

    // Pencereyi kendi iş parçacığında oluşturur ve mesajlarını işler. Kapanışta bu süreç, varsayılan düzeydeki
    // (sunucu dahil) süreçlerden önce haberdar edilir.
    public static bool Baslat(string sinif) {
      if (Pencere != IntPtr.Zero) return true;
      try { SetProcessShutdownParameters(0x3FF, 0); } catch { }
      ManualResetEvent hazir = new ManualResetEvent(false);
      Thread t = new Thread(delegate() {
        try {
          islev = new PencereIslevi(Isle);
          WNDCLASS wc = new WNDCLASS();
          wc.lpfnWndProc = islev;
          wc.hInstance = GetModuleHandleW(IntPtr.Zero);
          wc.lpszClassName = sinif;
          RegisterClassW(ref wc);
          Pencere = CreateWindowExW(0, sinif, "Bedrock Server Panel", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, wc.hInstance, IntPtr.Zero);
        } catch { Pencere = IntPtr.Zero; }
        hazir.Set();
        if (Pencere == IntPtr.Zero) return;
        MSG m;
        while (GetMessageW(out m, IntPtr.Zero, 0, 0) > 0) { TranslateMessage(ref m); DispatchMessageW(ref m); }
      });
      t.IsBackground = true;
      t.SetApartmentState(ApartmentState.STA);
      t.Start();
      hazir.WaitOne(5000);
      return Pencere != IntPtr.Zero;
    }

    // Kapanışta geri yüklenecek güç ayarları: kapak eylemi (kapak < 0 ise yok) ve önceki plan (boşsa yok).
    public static void GucKaydet(Guid plan, Guid alt, Guid ayar, long kapak, string onceki) {
      lock (kilit) {
        kapakPlani = plan; kapakAltGrubu = alt; kapakAyari = ayar;
        kapakVar = kapak >= 0 && kapak <= uint.MaxValue;
        oncekiKapak = kapakVar ? (uint)kapak : 0;
        Guid g;
        planVar = Guid.TryParse(onceki, out g);
        oncekiPlan = g;
      }
    }

    public static void SunucuKaydet(Process p) {
      lock (kilit) { sunucu = p; sunucuGirdisi = p.StandardInput.BaseStream; }
    }

    static IntPtr Isle(IntPtr h, uint m, IntPtr w, IntPtr l) {
      try {
        if (m == 0x0011) {   // WM_QUERYENDSESSION: kapanış engellenmez; sürerse gerekçe gösterilir
          Olay("sorgu");
          try { ShutdownBlockReasonCreate(h, Neden); } catch { }
          return new IntPtr(1);
        }
        if (m == 0x0016) {   // WM_ENDSESSION
          if (w != IntPtr.Zero) Kapat(); else Olay("iptal");
          try { ShutdownBlockReasonDestroy(h); } catch { }
          return IntPtr.Zero;
        }
      } catch { }
      return DefWindowProcW(h, m, w, l);
    }

    static void Kapat() {
      bitiyor = true;
      Olay("bitis");
      bool kv, pv; Guid p, a, s, o; uint k; Process sp; Stream g;
      lock (kilit) { kv = kapakVar; pv = planVar; p = kapakPlani; a = kapakAltGrubu; s = kapakAyari; o = oncekiPlan; k = oncekiKapak; sp = sunucu; g = sunucuGirdisi; }
      if (kv) { try { uint r = PowerWriteACValueIndex(IntPtr.Zero, ref p, ref a, ref s, k); Olay(r == 0 ? "kapak" : "kapak-hata " + r); } catch (Exception e) { Olay("kapak-hata " + e.Message); } }
      if (pv) { try { uint r = PowerSetActiveScheme(IntPtr.Zero, ref o); Olay(r == 0 ? "plan" : "plan-hata " + r); } catch (Exception e) { Olay("plan-hata " + e.Message); } }
      if (!kv && !pv) Olay("guc-yok");
      if (sp == null || g == null) { Olay("sunucu-yok"); return; }
      try {
        if (sp.HasExited) { Olay("sunucu-kapali"); return; }
        byte[] b = Encoding.UTF8.GetBytes("stop\n");
        g.Write(b, 0, b.Length);
        g.Flush();
        Olay("stop");
        Olay(sp.WaitForExit(BeklemeMs) ? "sunucu-kapandi" : "sunucu-kapanmadi");
      } catch (Exception e) { Olay("sunucu-hata " + e.Message); }
    }
  }
}
'@
}

# Windows kapanıyor / oturum kapanıyor mu (gizli pencere WM_ENDSESSION aldı mı)?
function Oturum-Bitiyor {
  if (-not $script:oturumSonu) { return $false }
  try { return [bool][McSunucu.OturumSonu]::Bitiyor } catch { return $false }
}

function Playit-Baslatma-Bilgisi {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PlayitExe)
  # Gizli anahtar komut satırında değil, dosyadadır. Yollar dosya yoludur (ters bölü ile bitmez).
  $psi.Arguments = '--secret-path "' + $PlayitToml + '" --socket-path \\.\pipe\' + $PlayitBoruAdi + ' --log-path "' + $PlayitLog + '"'
  $psi.WorkingDirectory = $InternetVeri
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardErrorEncoding = $utf8
  $psi.EnvironmentVariables['API_BASE'] = 'https://api.playit.gg'   # çalışma klasöründeki bir .env adresi değiştiremesin
  return $psi
}

function Playit-Surec-Baslat {
  $s = [System.Diagnostics.Process]::Start((Playit-Baslatma-Bilgisi))
  try { $s.StandardInput.Close() } catch { }
  # Bu sürece bağlanır: yönetim süreci beklenmedik şekilde sonlanırsa (Görev Yöneticisi, çökme) Windows playitd'yi de
  # kapatır, tünel sahipsiz açık kalmaz. En iyi çaba: olmazsa playitd yine çalışır (artığı sonraki başlatma temizler).
  try {
    Yardimci-Turler
    if ($null -eq $script:isNesnesi) { $script:isNesnesi = [McSunucu.Is]::Olustur() }
    [McSunucu.Is]::Ata($script:isNesnesi, $s.Handle)
  } catch { Log ((Dil-Metni 'UYARI: playit aracı yönetim sürecine bağlanamadı: ' 'WARNING: could not tie the playit agent to the management process: ') + $_.Exception.Message) }
  return $s
}

function Tunel-Surec-Baslat {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $InternetBetik + '" -Islem Tunel'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $Yonetim
  return [System.Diagnostics.Process]::Start($psi)
}

# playitd'nin hata çıkışındaki satırları sunucu loguna "[playit] " önekiyle yazar (beklemeden; istenirse kısa süre bekler).
function Playit-Stderr-Bosalt([int]$beklemeMs = 0) {
  try {
    $bitis = (Get-Date).AddMilliseconds($beklemeMs)
    while ($script:playitHata) {
      $g = $script:playitHata
      if (-not $g.IsCompleted) {
        $kalan = [int]($bitis - (Get-Date)).TotalMilliseconds
        if ($kalan -le 0 -or -not $g.Wait($kalan)) { return }
      }
      $s = $g.Result
      if ($null -eq $s) { $script:playitHata = $null; return }
      if ($script:yazici) { $script:yazici.WriteLine('[playit] ' + $s) }
      $script:playitHata = $script:playitStderr.ReadLineAsync()
    }
  } catch { $script:playitHata = $null }
}

function Tunel-Calisiyor { return [bool]($script:tunelSurec -and -not $script:tunelSurec.HasExited) }

function Tunel-Surec-Durdur {
  $t = $script:tunelSurec
  $script:tunelSurec = $null
  $script:dogrulanacakTunel = $null
  if (-not $t) { return }
  try { if (-not $t.HasExited) { $t.Kill(); [void]$t.WaitForExit(3000) } } catch { }
  try { $t.Dispose() } catch { }
}

# Bu kurulumdan kalmış playitd süreçlerini (ör. çöken bir oturumdan) durdurur; yola göre bulunur.
function Playit-Artik-Temizle {
  try {
    $n = 0
    if ($script:internetYuklendi) { $n = Playit-Artiklari-Durdur 5000 }
    else {
      $liste = @(Playit-Surecleri)
      foreach ($s in $liste) { try { $s.Kill(); [void]$s.WaitForExit(3000) } catch { } }
      $n = $liste.Count
    }
    if ($n -gt 0) { Log ((Dil-Metni 'Önceden kalan playit aracı kapatıldı ({0} süreç).' 'Closed a leftover playit agent ({0} process(es)).') -f $n) }
  } catch { Log ((Dil-Metni 'UYARI: kalan playit aracı kapatılamadı: ' 'WARNING: could not close the leftover playit agent: ') + $_.Exception.Message) }
}

function Iso-Zaman($s) {
  if ([string]::IsNullOrEmpty([string]$s)) { return $null }
  $z = [datetime]::MinValue
  if ([datetime]::TryParseExact([string]$s, 's', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$z)) { return $z }
  return $null
}

function Internet-Site-Baglantisi($ic, [bool]$her = $false) {
  if (-not $ic.WebSitesiGerekli -and -not $her) { return $null }
  $id = [string]$script:internetAgentId
  if (-not $id) { $id = [string]$ic.AgentId }
  $adres = 'https://playit.gg/account/setup/new-tunnel'
  if ($id -match '^[0-9A-Fa-f-]{1,64}$') { $adres += '?agent_id=' + $id }
  return $adres
}

function Internet-Baslat {
  try {
    if ($script:playit) { return }
    $engel = Internet-Engel
    if ($engel) {
      if ($durum -and $durum.Internet -and [string]$durum.Internet.Mesaj -cne $engel) { Log ((Dil-Metni 'İnternetten katılım başlatılamadı: ' 'Could not start online play: ') + $engel) }
      Internet-Ayarla 'hata' $null $engel
      return
    }
    Playit-Artik-Temizle
    if (Playit-Boru-Var) {
      # Kanal (kullanıcıya özel ad) hâlâ başka bir playitd'de: yenisi "Another instance is already running" ile kapanırdı.
      $engel = Dil-Metni "Başka bir kurulumdan kalan playit aracı çalışıyor; bilgisayarı yeniden başlatın ya da Görev Yöneticisi'nden playitd'yi kapatın." 'A playit agent left over from another installation is running; restart the computer or end playitd in Task Manager.'
      if ($durum -and $durum.Internet -and [string]$durum.Internet.Mesaj -cne $engel) { Log ((Dil-Metni 'İnternetten katılım başlatılamadı: ' 'Could not start online play: ') + $engel) }
      Internet-Ayarla 'hata' $null $engel
      return
    }
    if (-not (Test-Path -LiteralPath $InternetLoglar)) { New-Item -ItemType Directory -Path $InternetLoglar -Force | Out-Null }
    Log (Dil-Metni 'İnternetten katılım başlatılıyor (playit).' 'Starting online play (playit).')
    $s = Playit-Surec-Baslat
    $script:playit = $s
    $script:playitBaslangic = Get-Date
    $script:playitSonIpc = $null
    $script:playitYenidenZamani = $null
    $script:internetYoklama = Get-Date
    $script:playitStderr = $null
    $script:playitHata = $null
    try { $script:playitStderr = $s.StandardError; $script:playitHata = $script:playitStderr.ReadLineAsync() } catch { $script:playitStderr = $null; $script:playitHata = $null }
    Internet-Ayarla 'baslatiliyor' $null (Dil-Metni "playit.gg'ye bağlanılıyor…" 'Connecting to playit.gg…')
  } catch {
    Log ((Dil-Metni 'HATA: internetten katılım başlatılamadı: ' 'ERROR: could not start online play: ') + $_.Exception.Message)
    Internet-Ayarla 'hata' $null (Dil-Metni 'İnternetten katılım başlatılamadı. Ayrıntı sunucu logunda.' 'Could not start online play. See the server log for details.')
  }
}

# playitd'yi durdurur (IPC 'stop', en çok 10 sn bekleme, sonra sonlandırma) ve tünel alt sürecini kapatır.
# Birden çok kez çağrılabilir; hiç hata fırlatmaz; sonunda Internet.Durum 'kapali' olur.
function Internet-Durdur {
  try { Tunel-Surec-Durdur } catch { }
  $s = $script:playit
  $script:playit = $null
  $script:playitYenidenZamani = $null
  if ($s) {
    try {
      if (-not $s.HasExited) {
        if ($script:internetYuklendi) { [void](Playit-Ipc 'stop') }
        if (-not $s.WaitForExit(10000)) { try { $s.Kill() } catch { }; [void]$s.WaitForExit(5000) }
        Log (Dil-Metni 'playit aracı kapatıldı.' 'playit agent stopped.')
      }
      Playit-Stderr-Bosalt 500
    } catch { Log ((Dil-Metni 'UYARI: playit aracı kapatılırken sorun: ' 'WARNING: problem while stopping the playit agent: ') + $_.Exception.Message) }
    finally {
      $script:playitHata = $null
      $script:playitStderr = $null
      try { $s.Dispose() } catch { }
    }
  }
  Playit-Artik-Temizle   # kapanmamış ya da kalmış bir playitd varsa yola göre bulunup kapatılır
  $script:sonAdres = $null
  Internet-Ayarla 'kapali'
}

# InternetAcik değişti (5 saniyelik ayar yenilemesi): açıldıysa ve sunucu hazırsa başlat, kapandıysa durdur.
function Internet-Ayar-Degisti {
  try {
    if ($script:ayarlar.InternetAcik) {
      Log (Dil-Metni 'İnternetten katılım açıldı.' 'Online play turned on.')
      $script:playitYenidenSayisi = 0
      if ($durum -and $durum.Durum -eq 'calisiyor' -and -not $kapanis) { Internet-Baslat }
    } else {
      Internet-Durdur
      Log (Dil-Metni 'İnternetten katılım kapatıldı.' 'Online play turned off.')
    }
  } catch { Log ((Dil-Metni 'HATA (internetten katılım): ' 'ERROR (online play): ') + $_.Exception.Message) }
}

# Bitmiş ya da çok uzun süren tünel alt sürecini işler.
function Tunel-Surec-Denetle([datetime]$simdi) {
  $t = $script:tunelSurec
  if (-not $t) { return }
  if (-not $t.HasExited) {
    if ($script:tunelBaslangic -and ($simdi - $script:tunelBaslangic).TotalMinutes -ge 5) {
      Log (Dil-Metni 'UYARI: tünel denetimi 5 dakikada bitmedi; durduruldu.' 'WARNING: the tunnel check did not finish within 5 minutes; it was stopped.')
      Tunel-Surec-Durdur
      Internet-Ayarla 'hata' $null (Internet-Metni 'ag')
    }
    return
  }
  $kod = $null
  try { $kod = $t.ExitCode } catch { }
  $script:tunelSurec = $null
  try { $t.Dispose() } catch { }
  # Yalnızca hedefiyle bulunan bir tünel denetlendiyse: alt süreç (türü nethernet olan tüneli arar) aynı kimliği
  # kaydetmediyse o tünel bizim değildir (ör. sitede başka türde oluşturulmuş); bir daha kullanılmaz.
  $denetlenen = $script:dogrulanacakTunel
  $script:dogrulanacakTunel = $null
  if ($denetlenen) {
    $dogrulandi = $false
    if ($kod -eq 0) { try { $dogrulandi = [string](Internet-Durumu).TunelId -ieq $denetlenen } catch { } }
    if ($dogrulandi) { Log (Dil-Metni 'Tünel doğrulandı.' 'Tunnel verified.') }
    else { [void]$script:reddedilenTuneller.Add($denetlenen); Log (Dil-Metni 'UYARI: playit.gg hesabındaki tünel bu sunucuya uygun değil ya da doğrulanamadı; kullanılmayacak.' 'WARNING: the tunnel in the playit.gg account does not fit this server or could not be verified; it will not be used.') }
  }
  if ($kod -eq 0) { Log (Dil-Metni 'Tünel hazır; adres bekleniyor.' 'Tunnel ready; waiting for the address.'); return }
  # Alt süreç sonucunu internet.json'a yazar; eski bir kayıt bu denemenin sonucu sayılmaz.
  $ic = Internet-Durumu
  $sonDeneme = Iso-Zaman $ic.SonDeneme
  $mesaj = Dil-Metni 'Tünel hazırlanamadı; biraz sonra yeniden denenecek.' 'Could not set up the tunnel; will try again shortly.'
  if ($ic.RedMesaji -and $sonDeneme -and $script:tunelBaslangic -and $sonDeneme -ge $script:tunelBaslangic.AddSeconds(-2)) { $mesaj = [string]$ic.RedMesaji }
  if ($kod -eq 2) {
    Log ((Dil-Metni 'Tünel oluşturulamadı: ' 'Could not create the tunnel: ') + $mesaj)
    Internet-Ayarla 'hata' $null $mesaj (Internet-Site-Baglantisi $ic)
  } else {
    Log (((Dil-Metni 'UYARI: tünel hazırlanamadı (çıkış kodu {0}): ' 'WARNING: could not set up the tunnel (exit code {0}): ') -f $kod) + $mesaj)
    Internet-Ayarla 'hata' $null $mesaj
  }
}

# Tünel yok: internet.ps1 -Islem Tunel alt süreciyle bulunur ya da oluşturulur (aynı anda bir tane; en sık dakikada
# bir; playit.gg reddettiyse 30 dakika boyunca "Yeniden dene" gelmedikçe denenmez).
function Internet-Tunel-Gerekli($ic, [datetime]$simdi) {
  if (Tunel-Calisiyor) { Internet-Ayarla 'baslatiliyor' $null (Dil-Metni 'Tünel oluşturuluyor…' 'Creating the tunnel…'); return }
  $ret = Iso-Zaman $ic.Reddedildi
  if (-not $script:tunelZorla -and $ret -and $ret -le $simdi -and ($simdi - $ret).TotalMinutes -lt 30) {
    $mesaj = Dil-Metni 'Tünel hazırlanamadı; biraz sonra yeniden denenecek.' 'Could not set up the tunnel; will try again shortly.'
    if ($ic.RedMesaji) { $mesaj = [string]$ic.RedMesaji }
    Internet-Ayarla 'hata' $null $mesaj (Internet-Site-Baglantisi $ic)
    return
  }
  if ($script:tunelSonDeneme -and ($simdi - $script:tunelSonDeneme).TotalSeconds -lt 60) {
    if ([string]$durum.Internet.Durum -ne 'hata') { Internet-Ayarla 'baslatiliyor' $null (Dil-Metni 'Tünel hazırlanıyor…' 'Preparing the tunnel…') }
    return
  }
  $script:tunelSonDeneme = $simdi
  $script:tunelZorla = $false
  $script:tunelBaslangic = $simdi
  $script:tunelSurec = Tunel-Surec-Baslat
  Log (Dil-Metni 'Tünel denetleniyor (playit.gg).' 'Checking the tunnel (playit.gg).')
  Internet-Ayarla 'baslatiliyor' $null (Dil-Metni 'Tünel oluşturuluyor…' 'Creating the tunnel…')
}

# playitd 'running' iken tünel durumunu durum.json'a yansıtır.
function Internet-Tunel-Durumu($pd, [datetime]$simdi) {
  # Güvenlik: hesaptaki herhangi bir tünel yönetim paneline yönlendiriyorsa panel internete açılır; playit durdurulur.
  foreach ($x in @($pd.Tuneller | Where-Object { $_ -and $_ -isnot [string] })) {
    if ([string]$x.destination -match ('(^|[^0-9])' + $PanelPort + '([^0-9]|$)')) {
      Log (Dil-Metni 'UYARI: playit.gg hesabındaki bir tünel yönetim paneline yönlendiriyor; playit aracı durduruldu.' 'WARNING: a tunnel in the playit.gg account points to the management panel; the playit agent was stopped.')
      Internet-Durdur
      Internet-Ayarla 'hata' $null ((Dil-Metni "playit.gg hesabınızdaki bir tünel bu bilgisayarın yönetim paneline (bağlantı noktası {0}) yönlendiriyor; bu, paneli internete açar. Güvenlik için internetten katılım durduruldu. O tüneli playit.gg/account/tunnels sayfasından silin ya da düzeltin, sonra 'Yeniden dene'ye basın." "A tunnel in your playit.gg account points to this computer's management panel (port {0}), which would expose the panel to the internet. Online play was stopped for safety. Delete or fix that tunnel at playit.gg/account/tunnels, then press 'Try again'.") -f $PanelPort)
      return
    }
  }
  $port = Sunucu-Portu
  $ic = Internet-Durumu
  $t = Tunel-Sec $pd.Tuneller $ic.TunelId $port
  if ($t -and (-not $ic.TunelId -or [string]$t.id -ine [string]$ic.TunelId)) {
    # Yalnızca hedefiyle bulundu: türü (Bedrock Dedicated Server) henüz doğrulanmadı; tünel alt süreci denetler.
    $kimlik = [string]$t.id
    $b = Bekleyen-Sec $pd.Bekleyen $ic.TunelId
    if ($b) { Internet-Ayarla 'baslatiliyor' $null ((Dil-Metni 'Tünel hazırlanıyor: ' 'Preparing the tunnel: ') + [string]$b.status_msg); return }
    if (-not $kimlik -or $script:reddedilenTuneller.Contains($kimlik)) {
      Internet-Ayarla 'hata' $null ((Dil-Metni "playit.gg'deki tünel bu sunucuya uygun değil ya da doğrulanamadı. " 'The tunnel on playit.gg does not fit this server or could not be verified. ') + (Internet-Metni 'site')) (Internet-Site-Baglantisi $ic $true)
      return
    }
    if (-not (Tunel-Calisiyor) -and -not ($script:tunelSonDeneme -and ($simdi - $script:tunelSonDeneme).TotalSeconds -lt 60)) {
      # 30 dakikalık ret beklemesi burada uygulanmaz: sitede doğru oluşturulan tünel birkaç saniyede görünsün.
      $script:tunelSonDeneme = $simdi
      $script:tunelZorla = $false
      $script:tunelBaslangic = $simdi
      $script:tunelSurec = Tunel-Surec-Baslat
      $script:dogrulanacakTunel = $kimlik
      Log (Dil-Metni 'Tünel türü denetleniyor (playit.gg).' 'Checking the tunnel type (playit.gg).')
    }
    Internet-Ayarla 'baslatiliyor' $null (Dil-Metni 'Tünel denetleniyor…' 'Checking the tunnel…')
    return
  }
  if ($t) {
    if ($t.is_disabled -eq $true) {
      $neden = [string]$t.disabled_reason
      if (-not $neden) { $neden = Dil-Metni 'neden bildirilmedi' 'no reason given' }
      Internet-Ayarla 'hata' $null ((Dil-Metni 'playit.gg tüneli devre dışı: ' 'The playit.gg tunnel is disabled: ') + $neden)
      return
    }
    $adres = Adres-Ayikla $t.display_address
    if (-not $adres) { Internet-Ayarla 'baslatiliyor' $null (Dil-Metni 'Tünel hazırlanıyor…' 'Preparing the tunnel…'); return }
    $script:tunelZorla = $false
    $mesaj = Uyari-Sec $pd.Uyarilar
    $hedef = [string]$t.destination
    if ($hedef -match ':(\d+)$' -and [int]$Matches[1] -ne $port) {
      $mesaj = (Dil-Metni 'Tünelin yerel bağlantı noktası ({0}) sunucununkiyle ({1}) aynı değil; playit.gg''de tüneli düzenleyin.' 'The tunnel''s local port ({0}) does not match the server''s ({1}); edit the tunnel on playit.gg.') -f $Matches[1], $port
    }
    Internet-Ayarla 'acik' $adres $mesaj
    if ($script:sonAdres -cne $adres) {
      $script:sonAdres = $adres
      Log ((Dil-Metni 'İnternetten katılım açık: {0} (bağlantı noktası {1}).' 'Online play is on: {0} (port {1}).') -f $adres, $InternetPort)
    }
    # Son adres (panel sunucu kapalıyken gösterir); tünel alt süreci internet.json'a yazarken yazılmaz.
    if ([string]$ic.SonAdres -cne $adres -and -not (Tunel-Calisiyor)) {
      $ic.SonAdres = $adres
      $ic.SonAdresZamani = $simdi.ToString('s')
      try { Internet-Durumu-Yaz $ic } catch { Log ((Dil-Metni 'UYARI: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
    }
    return
  }
  $b = Bekleyen-Sec $pd.Bekleyen $ic.TunelId
  if ($b) { Internet-Ayarla 'baslatiliyor' $null ((Dil-Metni 'Tünel hazırlanıyor: ' 'Preparing the tunnel: ') + [string]$b.status_msg); return }
  Internet-Tunel-Gerekli $ic $simdi
}

# Ana döngüden her turda çağrılır; asıl işi en sık 5 saniyede bir yapar.
function Internet-Yokla([bool]$hemen = $false) {
  try {
    Playit-Stderr-Bosalt
    $simdi = Get-Date
    if (-not $hemen -and ($simdi - $script:internetYoklama).TotalSeconds -lt 5) { return }
    $script:internetYoklama = $simdi
    if (-not $script:ayarlar.InternetAcik -or -not $durum -or $durum.Durum -ne 'calisiyor' -or $kapanis) { return }
    if (-not $script:playit) {
      if ($script:playitYenidenZamani) {
        if ($simdi -ge $script:playitYenidenZamani) {
          $script:playitYenidenZamani = $null
          $script:playitYenidenSayisi++
          Log ((Dil-Metni 'playit aracı yeniden başlatılıyor ({0}/3).' 'Restarting the playit agent ({0}/3).') -f $script:playitYenidenSayisi)
          Internet-Baslat
        }
      } elseif ([string]$durum.Internet.Durum -eq 'kapali') {
        Internet-Baslat
      }
      return
    }
    $s = $script:playit
    if ($s.HasExited) {
      # 'Bağlantıyı kaldır' önce InternetAcik'i kapatır, sonra playitd'yi durdurur: o zaman bu beklenen bir kapanıştır.
      Ayarlari-Yenile
      if (-not $script:ayarlar.InternetAcik -or -not $script:playit) { return }
      Playit-Stderr-Bosalt 500
      $kod = $null
      try { $kod = $s.ExitCode } catch { }
      $script:playit = $null
      $script:playitHata = $null
      $script:playitStderr = $null
      try { $s.Dispose() } catch { }
      Tunel-Surec-Durdur
      $mesaj = (Dil-Metni 'playit aracı beklenmedik şekilde kapandı (çıkış kodu {0}).' 'The playit agent stopped unexpectedly (exit code {0}).') -f $kod
      Log ((Dil-Metni 'UYARI: ' 'WARNING: ') + $mesaj)
      if ($script:playitYenidenSayisi -lt 3) {
        $script:playitYenidenZamani = $simdi.AddSeconds(30)
        Log (Dil-Metni 'playit aracı 30 saniye sonra yeniden başlatılacak.' 'The playit agent will be restarted in 30 seconds.')
      }
      $script:sonAdres = $null
      Internet-Ayarla 'hata' $null $mesaj
      return
    }
    Tunel-Surec-Denetle $simdi
    $pd = Playit-Durum
    if ($null -eq $pd) {
      $ref = $script:playitSonIpc
      if (-not $ref) { $ref = $script:playitBaslangic }
      if ($ref -and ($simdi - $ref).TotalSeconds -ge 60) { Internet-Ayarla 'hata' $null (Dil-Metni 'playit aracına bağlanılamadı.' 'Could not connect to the playit agent.') }
      return
    }
    $script:playitSonIpc = $simdi
    if ($pd.AgentId) { $script:internetAgentId = [string]$pd.AgentId }
    switch ([string]$pd.Durum) {
      'running' { Internet-Tunel-Durumu $pd $simdi }
      'disabled_over_limit' { Internet-Ayarla 'hata' $null (Internet-Metni 'sinir') }
      'error' { Internet-Ayarla 'hata' $null (Dil-Metni "playit.gg'ye bağlanılamadı; playit aracı kendiliğinden yeniden deniyor. İnternet bağlantısını denetleyin." 'Could not connect to playit.gg; the playit agent keeps retrying on its own. Check your internet connection.') }
      'ipc_hata' { Internet-Ayarla 'hata' $null (Dil-Metni 'playit aracı beklenmedik bir yanıt verdi.' 'The playit agent gave an unexpected response.') }
      { $_ -eq 'has_invalid_secret' -or $_ -eq 'waiting_for_secret' } {
        # Anahtar dosyası varken anahtar bekleniyorsa: anahtar reddedildi ya da ajan playit.gg hesabından silindi.
        $m = Internet-Metni 'gecersiz'
        Log ((Dil-Metni 'UYARI: ' 'WARNING: ') + $m)
        Internet-Durdur
        Internet-Ayarla 'hata' $null $m
      }
      default { Internet-Ayarla 'baslatiliyor' $null (Dil-Metni "playit.gg'ye bağlanılıyor…" 'Connecting to playit.gg…') }
    }
  } catch {
    Log ((Dil-Metni 'HATA (internetten katılım): ' 'ERROR (online play): ') + $_.Exception.Message)
    Internet-Ayarla 'hata' $null (Dil-Metni 'İnternetten katılımda beklenmedik bir sorun oluştu. Ayrıntı sunucu logunda.' 'Something unexpected went wrong with online play. See the server log for details.')
  }
}

# Panelin "Yeniden dene" isteği (__INTERNET_YENIDEN__): beklemeleri temizler ve hemen yeniden değerlendirir.
function Internet-Yeniden {
  try {
    if (-not $script:ayarlar.InternetAcik -or -not $durum -or $durum.Durum -ne 'calisiyor' -or $kapanis) { return }
    Log (Dil-Metni 'İnternetten katılım yeniden deneniyor.' 'Retrying online play.')
    $script:tunelZorla = $true
    $script:tunelSonDeneme = $null
    $script:reddedilenTuneller.Clear()
    # 30 dakikalık ret beklemesi kaldırılır (geçici bir hatada yeniden başlamasın); alt süreç yazarken dokunulmaz.
    if ($script:internetYuklendi -and -not (Tunel-Calisiyor)) {
      $ic = Internet-Durumu
      if ($ic.Reddedildi) {
        $ic.Reddedildi = $null
        try { Internet-Durumu-Yaz $ic } catch { Log ((Dil-Metni 'UYARI: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
      }
    }
    if (-not $script:playit) {
      $script:playitYenidenSayisi = 0
      $script:playitYenidenZamani = $null
      Internet-Baslat
      return
    }
    Internet-Yokla $true
  } catch { Log ((Dil-Metni 'HATA (internetten katılım): ' 'ERROR (online play): ') + $_.Exception.Message) }
}

function Satir-Isle([string]$s) {
  if ($s -match 'Server started\.') {
    # Yüklenirken kapatma istendiyse: durum 'kapaniyor' kalır, internetten katılım başlatılmaz.
    if ($kapanis) { Log (Dil-Metni 'Sunucu hazır oldu ama kapanış sürüyor; internetten katılım başlatılmadı.' 'The server became ready, but it is shutting down; online play was not started.'); return }
    $durum.Durum = 'calisiyor'
    $durum.Hazir = (Get-Date).ToString('s')
    $script:bosBaslangic = Get-Date
    [void](Oto-Alanlari)
    Durum-Yaz $durum
    $ip = (Yerel-IP) -join ', '
    Log ((Dil-Metni 'Sunucu hazır. Telefonlardan: Oyna > Arkadaşlar > LAN Oyunları; ya da Sunucular > Sunucu Ekle: ' 'Server ready. On phones: Play > Friends > LAN Games; or Servers > Add Server: ') + $ip + (Dil-Metni ', bağlantı noktası 19132.' ', port 19132.'))
    if ($script:ayarlar.InternetAcik) { Internet-Baslat }
  } elseif ($s -match 'Player connected:\s*(.+?),\s*xuid:\s*(\d*)') {
    Oyuncu-Girdi $Matches[1] $Matches[2]
  } elseif ($s -match 'Player disconnected:\s*(.+?),\s*xuid') {
    Oyuncu-Cikti $Matches[1]
  } elseif ($s -match 'Player Spawned:') {
    Hosgeldin-Gonder (Dogan-Oyuncu $s)
  } elseif ($s -match 'There are (\d+)/(\d+) players online') {
    $script:listeSonuc = [int]$Matches[1]
  }
}

# Otomatik = kimse yokken süre dolduğu için başlatıldı. Otomatik kapanış, son anda biri bağlanırsa iptal edilir;
# bu sırada elle kapatma istenirse (ElleIstendi) artık iptal edilmez.
function Kapanis-Baslat([bool]$zorlaGeriSayim, [bool]$otomatik = $false) {
  $durum.Durum = 'kapaniyor'
  Durum-Yaz $durum
  if (-not $otomatik) { Log (Dil-Metni 'Kapatma isteği alındı.' 'Shutdown requested.') }
  $script:listeSonuc = $null
  Gonder 'list'
  @{ Asama = 'liste'; Zaman = Get-Date; ZorlaGeriSayim = $zorlaGeriSayim; Otomatik = $otomatik; ElleIstendi = $false; Duyurulan = New-Object 'System.Collections.Generic.HashSet[int]'; Zorla = $false; Bitis = $null; StopZamani = $null; InternetKapandi = $false }
}

function Otomatik-Kapanis-Iptal($k) {
  Log (Dil-Metni 'Otomatik kapanış iptal edildi: oyuncu bağlandı.' 'Automatic shutdown cancelled: a player joined.')
  $k.Asama = 'iptal'   # ana döngü kapanışı bırakır
  $durum.Durum = 'calisiyor'
  $script:bosBaslangic = $null
  [void](Oto-Alanlari)
  Durum-Yaz $durum
}

function Kapanis-Ilerlet($k) {
  $simdi = Get-Date
  $iptalEdilebilir = $k.Otomatik -and -not $k.ElleIstendi
  switch ($k.Asama) {
    'liste' {
      if ($null -ne $script:listeSonuc -or ($simdi - $k.Zaman).TotalSeconds -ge 5) {
        $n = $oyuncuDetay.Count
        if ($null -ne $script:listeSonuc) { $n = $script:listeSonuc }
        Log ((Dil-Metni 'Çevrimiçi oyuncu: ' 'Players online: ') + $n)
        if ($iptalEdilebilir -and ($n -gt 0 -or $oyuncuDetay.Count -gt 0)) {
          Otomatik-Kapanis-Iptal $k
        } elseif ($n -gt 0 -or $k.ZorlaGeriSayim) {
          $k.Asama = 'gerisayim'
          $k.Bitis = $simdi.AddSeconds(30)
          Log (Dil-Metni '30 saniyelik geri sayım başladı; oyuncular uyarılıyor.' '30-second countdown started; warning the players.')
        } else { $k.Asama = 'stop' }
      }
    }
    'gerisayim' {
      $kalan = [int][math]::Ceiling(($k.Bitis - $simdi).TotalSeconds)
      $yeni = @(30, 20, 10, 5, 4, 3, 2, 1 | Where-Object { $kalan -le $_ -and -not $k.Duyurulan.Contains($_) })
      if ($yeni.Count -gt 0) {
        foreach ($t in $yeni) { [void]$k.Duyurulan.Add($t) }
        $t = ($yeni | Measure-Object -Minimum).Minimum
        if ($t -ge 10) { Duyur ((Dil-Metni '§e[Sunucu]§f {0} saniye sonra kapanacak. Dünya kaydedilecek.' '§e[Server]§f Shutting down in {0} seconds. The world will be saved.') -f $t) }
        else { Duyur ((Dil-Metni '§c[Sunucu]§f ' '§c[Server]§f ') + $t + '...') }
      }
      if ($kalan -le 0) {
        Duyur (Dil-Metni '§c[Sunucu]§f Kapanıyor, dünya kaydediliyor. Görüşmek üzere!' '§c[Server]§f Shutting down and saving the world. See you soon!')
        $k.Asama = 'stop'
      }
    }
    'stop' {
      if ($iptalEdilebilir -and $oyuncuDetay.Count -gt 0) {
        Otomatik-Kapanis-Iptal $k   # 'list' yanıtından sonra biri bağlandı (iptalde Internet-Yokla playit'i yeniden başlatır)
      } elseif (-not $k.InternetKapandi) {
        # playit, sunucuya 'stop' gönderilmeden önce kapanır (birkaç saniye sürebilir); sunucu çıktısı bir tur daha
        # okunup bu arada bağlanan oyuncu yukarıda yeniden denetlenir.
        try { Internet-Durdur } catch { }
        $k.InternetKapandi = $true
      } else {
        Gonder 'stop'
        Log (Dil-Metni "'stop' gönderildi; dünya kaydediliyor." "'stop' sent; saving the world.")
        $k.Asama = 'bekle'
        $k.StopZamani = Get-Date   # playit'in kapanma süresi 120 saniyelik kaydetme süresinden düşülmez
      }
    }
    'bekle' {
      if (-not $p.HasExited -and ($simdi - $k.StopZamani).TotalSeconds -ge 120) {
        Log (Dil-Metni 'UYARI: Sunucu 120 saniyede kapanmadı; zorla sonlandırılıyor.' 'WARNING: the server did not stop within 120 seconds; forcing it to close.')
        try { $p.Kill() } catch { }
        $k.Zorla = $true
        $k.Asama = 'zorla'
      }
    }
  }
}

try {
  Klasorleri-Hazirla
  Remove-Item -LiteralPath $HostHata -Force -ErrorAction SilentlyContinue
  Get-ChildItem -LiteralPath $Komutlar -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

  $logYol = Join-Path $Loglar ('sunucu_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log')
  $fs = New-Object System.IO.FileStream($logYol, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]'ReadWrite, Delete')
  $script:yazici = New-Object System.IO.StreamWriter($fs, $utf8)
  $script:yazici.AutoFlush = $true
  if (-not (Test-Path -LiteralPath $SunucuExe)) { throw ((Dil-Metni 'Sunucu programı bulunamadı: {0}. Sunucu kurulu değil; Kurulum.cmd ile kurun.' 'Server program not found: {0}. The server is not installed; install it with Kurulum.cmd.') -f $SunucuExe) }
  Log ((Dil-Metni 'Sunucu başlatılıyor (bedrock_server {0}).' 'Starting the server (bedrock_server {0}).') -f (Get-Item -LiteralPath $SunucuExe).VersionInfo.FileVersion)

  if ((Sunucu-Surecleri).Count -gt 0) { throw (Dil-Metni 'Yönetim süreci olmadan çalışan bir bedrock_server.exe var. Önce "Sunucuyu Kapat"ı çalıştırın.' 'A bedrock_server.exe is running without the server manager. Run "Stop Server" first.') }
  if (Guncelleme-Suruyor) { throw (Dil-Metni 'Sunucu şu anda güncelleniyor. Güncelleme bitince yeniden başlatın.' 'The server is being updated right now. Start it again when the update finishes.') }
  if (Bakim-Suruyor) { throw (Dil-Metni 'Yedekten geri yükleme sürüyor; sunucu başlatılmadı. Geri yükleme bitince yeniden başlatın.' 'A backup is being restored; the server was not started. Start it again when the restore finishes.') }
  # Yarım kalan bir geri yükleme seçili dünyayı _yonetim\geri-yukleme\onceki-<ad>-<zaman> klasöründe bırakmış olabilir:
  # sunucu o adla yeni, boş bir dünya oluşturmasın.
  $seciliDunya = Ayar-Oku 'level-name'
  $dunyaYok = $false
  if ($seciliDunya) { try { $dunyaYok = -not (Test-Path -LiteralPath (Join-Path (Join-Path $Kok 'worlds') $seciliDunya)) } catch { } }
  if ($dunyaYok) {
    $desen = '^onceki-' + [regex]::Escape($seciliDunya) + '-\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d$'
    $kalan = @(Get-ChildItem -LiteralPath (Join-Path $Yonetim 'geri-yukleme') -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match $desen } | Sort-Object Name -Descending)
    if ($kalan.Count -gt 0) {
      throw ((Dil-Metni "Seçili dünya ('{0}') worlds klasöründe yok; yarım kalan bir geri yüklemeden kalan eski hali şurada: {1}. Yeni boş bir dünya oluşmasın diye sunucu başlatılmadı. Klasörü worlds\{0} olarak geri taşıyın ya da Yedekler kartından güvenlik yedeğini geri yükleyin." "The selected world ('{0}') is not in the worlds folder; its previous copy, left by an unfinished restore, is here: {1}. The server was not started so that it does not create a new, empty world. Move the folder back to worlds\{0} or restore the safety backup from the Backups card.") -f $seciliDunya, $kalan[0].FullName)
    }
  }
  if (-not $script:internetYuklendi) { Log ((Dil-Metni 'UYARI: internet.ps1 yüklenemedi; internetten katılım kullanılamaz: ' 'WARNING: internet.ps1 could not be loaded; online play is unavailable: ') + $script:internetYukHatasi) }
  Playit-Artik-Temizle   # çöken bir oturumdan kalmış playit aracı

  Guc-Hazirla
  Gecmis-Yukle
  Remove-Item -LiteralPath $KonumDosya -Force -ErrorAction SilentlyContinue
  $eski = Durum-Oku
  $durum = [ordered]@{
    HostPid          = $PID
    SunucuPid        = $null
    Durum            = 'basliyor'
    Log              = $logYol
    Baslangic        = (Get-Date).ToString('s')
    Hazir            = $null
    Surum            = (Get-Item -LiteralPath $SunucuExe).VersionInfo.FileVersion
    Dunya            = (Ayar-Oku 'level-name')
    Oyuncular        = @()
    OyuncuDetay      = @()
    OtoKapanmaDakika = [int]$script:ayarlar.OtoKapanmaDakika
    BosBaslangic     = $null
    Internet         = (Internet-Bos)
    OncekiPlan       = $null
    OncekiKapakAC    = $null
    KapakPlani       = $null   # kapak ayarı Yüksek performans dışında bir planda değiştirildiyse o planın kimliği
  }
  Log (Oto-Aciklama $script:ayarlar.OtoKapanmaDakika)
  # GucPlaniDegistir (yönetim ayarı; yoksa kapalı) açılışta bir kez okunur: kapalıyken güç planı ve kapak ayarı hiç
  # okunmaz ve değiştirilmez. Uykunun engellenmesi bu ayardan bağımsızdır (her zaman).
  $gucDegistir = [bool]$script:ayarlar.GucPlaniDegistir
  if ($eski -and $eski.OncekiPlan) {
    # Önceki oturum düzgün kapanmamış (ör. bilgisayar kapandı): asıl ayarlar o kayıtta.
    $durum.OncekiPlan = [string]$eski.OncekiPlan
    $durum.OncekiKapakAC = $eski.OncekiKapakAC
    if ($eski.KapakPlani) { $durum.KapakPlani = [string]$eski.KapakPlani }
    if ($gucDegistir) {
      Log (Dil-Metni 'Önceki oturum düzgün kapanmamış; ilk güç ayarları korunuyor.' 'The previous session did not shut down properly; keeping the original power settings.')
    } else {
      # Ayar artık kapalı: önceki oturumun yaptığı değişiklik hemen geri alınır. Bir kısmı geri alınamazsa kayıt
      # durum.json'da kalır; kapanışta (ve Windows kapanırken) yeniden denenir.
      Log (Dil-Metni 'Önceki oturum düzgün kapanmamış; o oturumun değiştirdiği güç ayarları geri yükleniyor.' 'The previous session did not shut down properly; restoring the power settings it changed.')
      $sayac = @{ Hata = 0 }
      try { foreach ($m in (Guc-GeriYukle $durum $sayac)) { Log $m } }
      catch { $sayac.Hata = 1; Log ((Dil-Metni 'UYARI: güç ayarları geri yüklenemedi: ' 'WARNING: could not restore the power settings: ') + $_.Exception.Message) }
      if ($sayac.Hata -eq 0) { $durum.OncekiPlan = $null; $durum.OncekiKapakAC = $null; $durum.KapakPlani = $null }
    }
  } elseif ($gucDegistir) {
    # En iyi çaba: güç ayarları okunamazsa sunucu yine başlar (yalnızca plan/kapak değiştirilmez).
    try {
      $durum.OncekiPlan = [McSunucu.Guc]::AktifPlan().ToString()
      try { $durum.OncekiKapakAC = [McSunucu.Guc]::AcOku($PlanYuksekPerformans, $AltGrupDugmeler, $AyarKapakEylemi) }
      catch {
        # Yüksek performans planı bu bilgisayarda yok ya da desteklenmiyor: kapak ayarı etkin planda değiştirilir.
        Log ((Dil-Metni 'UYARI: Yüksek performans güç planı bu bilgisayarda kullanılamıyor; güç planı değiştirilmeyecek (uyku yine de engelleniyor). Ayrıntı: ' 'WARNING: the High performance power plan is not available on this computer; the power plan will not be changed (sleep is still blocked). Details: ') + $_.Exception.GetBaseException().Message)
        $durum.OncekiKapakAC = [McSunucu.Guc]::AcOku([Guid]$durum.OncekiPlan, $AltGrupDugmeler, $AyarKapakEylemi)
        $durum.KapakPlani = $durum.OncekiPlan
      }
    } catch {
      Log ((Dil-Metni 'UYARI: güç ayarları okunamadı; güç planı ve kapak ayarı değiştirilmeyecek (uyku yine de engelleniyor). Ayrıntı: ' 'WARNING: could not read the power settings; the power plan and lid setting will not be changed (sleep is still blocked). Details: ') + $_.Exception.GetBaseException().Message)
      $durum.OncekiPlan = $null
      $durum.OncekiKapakAC = $null
      $durum.KapakPlani = $null
    }
  } else {
    Log (Dil-Metni 'Güç planı ve kapak ayarı değiştirilmiyor (yönetim ayarlarında kapalı).' 'The power plan and lid setting are left unchanged (turned off in the management settings).')
  }
  Durum-Yaz $durum   # ayarlar değiştirilmeden önce kaydedilir

  # Eski değer okunamadıysa hiçbir şey değiştirilmez (kapanışta geri yüklenemezdi). Ayar kapalıyken hiç değiştirilmez.
  if ($gucDegistir -and $durum.OncekiPlan -and $null -ne $durum.OncekiKapakAC) {
    $kapakPlani = Kapak-Plani $durum
    try {
      [McSunucu.Guc]::AcYaz($kapakPlani, $AltGrupDugmeler, $AyarKapakEylemi, 0)
      [McSunucu.Guc]::PlanSec($kapakPlani)   # etkin planda yazılan değer de ancak plan yeniden seçilince uygulanır
      if ($kapakPlani -eq $PlanYuksekPerformans) { Log ((Dil-Metni 'Güç planı: Yüksek performans (önceki: {0}). Prizdeyken kapak kapatılınca uyumayacak.' 'Power plan: High performance (previous: {0}). Closing the lid while plugged in will not put the computer to sleep.') -f (Plan-Adi $durum.OncekiPlan)) }
      else { Log ((Dil-Metni 'Güç planı değiştirilmedi ({0}). Prizdeyken kapak kapatılınca uyumayacak.' 'Power plan not changed ({0}). Closing the lid while plugged in will not put the computer to sleep.') -f (Plan-Adi ([string]$kapakPlani))) }
    } catch { Log ((Dil-Metni 'UYARI: güç ayarı değiştirilemedi: ' 'WARNING: could not change the power settings: ') + $_.Exception.Message) }
  }
  if ([McSunucu.Guc]::UykuEngelle()) { Log (Dil-Metni 'Sunucu açık kaldıkça bilgisayarın uykuya geçmesi engellendi.' 'The computer will not go to sleep while the server is running.') }
  else { Log (Dil-Metni 'UYARI: uyku engellenemedi.' 'WARNING: could not block sleep.') }
  # Windows kapanırken / oturum kapanırken haber al: güç ayarları hemen geri yüklenir, sunucuya 'stop' gönderilir.
  $script:oturumSonu = $false
  try {
    Yardimci-Turler
    $kapak = -1
    if ($null -ne $durum.OncekiKapakAC) { $kapak = [long]$durum.OncekiKapakAC }
    [McSunucu.OturumSonu]::GucKaydet((Kapak-Plani $durum), $AltGrupDugmeler, $AyarKapakEylemi, $kapak, [string]$durum.OncekiPlan)
    # Windows kapanırken gösterilen gerekçe (dile göre).
    try { [McSunucu.OturumSonu]::Neden = Dil-Metni 'Minecraft sunucusu kapatılıyor; dünya kaydediliyor.' 'Stopping the Minecraft server; saving the world.' } catch { }
    $script:oturumSonu = [McSunucu.OturumSonu]::Baslat('MCSunucuOturumSonu-' + $PID)
    if (-not $script:oturumSonu) { Log (Dil-Metni 'UYARI: Windows kapanış bildirimi kurulamadı; bilgisayar kapatılmadan önce sunucuyu kapatın.' 'WARNING: could not set up the Windows shutdown notification; stop the server before shutting down the computer.') }
  } catch { Log ((Dil-Metni 'UYARI: Windows kapanış bildirimi kurulamadı: ' 'WARNING: could not set up the Windows shutdown notification: ') + $_.Exception.Message) }

  $psi = New-Object System.Diagnostics.ProcessStartInfo($SunucuExe)
  $psi.WorkingDirectory = $Kok
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = $utf8
  $psi.StandardErrorEncoding = $utf8
  # .NET Framework, girdi akışını konsolun girdi kodlamasıyla açar ve hemen boşaltır. Konsol kod sayfası 65001 ise
  # (Windows'un "Beta: UTF-8" ayarı ya da chcp 65001) bu, sunucunun girdisine bir UTF-8 BOM yazar ve ilk komut
  # (ör. "stop") tanınmaz. Başlatma süresince BOM'suz UTF-8 kullanılır, sonra eski kodlama geri konur.
  $eskiGirdiKodlamasi = $null
  try { $eskiGirdiKodlamasi = [Console]::InputEncoding; [Console]::InputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { $eskiGirdiKodlamasi = $null }
  try {
    $p = [System.Diagnostics.Process]::Start($psi)
  } finally {
    if ($null -ne $eskiGirdiKodlamasi) { try { [Console]::InputEncoding = $eskiGirdiKodlamasi } catch { } }
  }
  $sunucuBasladi = $true
  if ($script:oturumSonu) { try { [McSunucu.OturumSonu]::SunucuKaydet($p) } catch { } }
  $durum.SunucuPid = $p.Id
  Durum-Yaz $durum
  Log ((Dil-Metni 'bedrock_server.exe başlatıldı (PID {0}).' 'bedrock_server.exe started (PID {0}).') -f $p.Id)
  if ($script:ayarlar.TelefonErisimi) { Panel-Baslat }

  $ciktiGorevi = $p.StandardOutput.ReadLineAsync()
  $hataGorevi = $p.StandardError.ReadLineAsync()
  $cikisZamani = $null

  while ($true) {
    $isVar = $false
    while ($ciktiGorevi -and $ciktiGorevi.IsCompleted) {
      $s = $ciktiGorevi.Result
      if ($null -eq $s) { $ciktiGorevi = $null; break }
      $isVar = $true
      if (-not (Konum-Satiri $s)) {
        $script:yazici.WriteLine($s)
        Satir-Isle $s
      }
      $ciktiGorevi = $p.StandardOutput.ReadLineAsync()
    }
    while ($hataGorevi -and $hataGorevi.IsCompleted) {
      $s = $hataGorevi.Result
      if ($null -eq $s) { $hataGorevi = $null; break }
      $script:yazici.WriteLine($s)
      $isVar = $true
      $hataGorevi = $p.StandardError.ReadLineAsync()
    }

    if (-not $p.HasExited) {
      if (((Get-Date) - $script:ayarZamani).TotalSeconds -ge 5) { Ayarlari-Yenile }
      foreach ($f in @(Get-ChildItem -LiteralPath $Komutlar -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*.cmd.txt' } | Sort-Object Name)) {
        $icerik = $null
        try { $icerik = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) } catch { continue }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        $isVar = $true
        foreach ($satir in ($icerik -split "`r?`n")) {
          $satir = $satir.Trim()
          if (-not $satir) { continue }
          if ($satir -like '__KAPAT__*') {
            if (-not $kapanis) { $kapanis = Kapanis-Baslat ($satir -eq '__KAPAT__:gerisayim') }
            elseif ($kapanis.Otomatik -and -not $kapanis.ElleIstendi) {
              # Otomatik kapanış sürerken elle de kapatma istendi: artık oyuncu bağlansa da iptal edilmez.
              $kapanis.ElleIstendi = $true
              if ($satir -eq '__KAPAT__:gerisayim') { $kapanis.ZorlaGeriSayim = $true }
              Log (Dil-Metni 'Kapatma isteği alındı (otomatik kapanış zaten sürüyordu).' 'Shutdown requested (an automatic shutdown was already in progress).')
            }
          } elseif ($satir -eq '__KONUM__') {
            if (-not $kapanis -and $durum.Durum -eq 'calisiyor') { Konum-Iste }
          } elseif ($satir -eq '__INTERNET_YENIDEN__') {
            Internet-Yeniden   # sunucuya iletilmez
          } elseif ($kapanis) {
            Log ((Dil-Metni 'Kapanış sürüyor; komut gönderilmedi: ' 'Shutting down; command not sent: ') + $satir)
          } else {
            Gonder $satir
          }
        }
      }
      if (-not $kapanis -and (Oto-Kapanmali ([int]$script:ayarlar.OtoKapanmaDakika) $script:bosBaslangic $oyuncuDetay.Count ([string]$durum.Durum) (Get-Date))) {
        Log ((Dil-Metni '{0} dakikadır kimse bağlı değil; sunucu otomatik kapatılıyor.' 'Nobody has been online for {0} minutes; shutting the server down automatically.') -f [int]$script:ayarlar.OtoKapanmaDakika)
        $kapanis = Kapanis-Baslat $false $true
      }
      if ($kapanis) {
        Kapanis-Ilerlet $kapanis
        if ($kapanis.Asama -eq 'iptal') { $kapanis = $null }
      }
      if (-not $kapanis -and -not (Oturum-Bitiyor)) { Internet-Yokla }
    } else {
      if (-not $cikisZamani) { $cikisZamani = Get-Date }
      if ((-not $ciktiGorevi -and -not $hataGorevi) -or ((Get-Date) - $cikisZamani).TotalSeconds -ge 10) { break }
    }
    if (-not $isVar) { Start-Sleep -Milliseconds 200 }
  }
  if (Oturum-Bitiyor) { Log (Dil-Metni 'Windows kapandığı için sunucu kapatıldı.' 'The server was stopped because Windows is shutting down.') }
  elseif (-not $kapanis) { Log (Dil-Metni 'UYARI: Sunucu kapatma isteği olmadan kapandı.' 'WARNING: the server stopped without a shutdown request.') }
} catch {
  $hatalar.Add($_.Exception.Message)
  if ($script:yazici) { Log ((Dil-Metni 'HATA: ' 'ERROR: ') + $_.Exception.Message) }
  else { try { [IO.File]::WriteAllText($HostHata, ($_ | Out-String), $utf8) } catch { } }
  if ($p -and -not $p.HasExited) {
    try { Internet-Durdur } catch { }   # playit önce kapanır
    try { Gonder 'stop'; [void]$p.WaitForExit(60000) } catch { }
    if (-not $p.HasExited) { try { $p.Kill() } catch { } }
  }
} finally {
  $windowsKapaniyor = Oturum-Bitiyor
  $ozet = [ordered]@{
    Zaman           = (Get-Date).ToString('s')
    CikisKodu       = $null
    Zorla           = $false
    Otomatik        = $false   # kimse bağlı olmadığı için otomatik kapandı
    Yedek           = $null
    YedekMB         = $null
    YedekSayisi     = $null
    SilinenYedekler = @()
    Guc             = @()
    Hatalar         = @()
  }
  # Güç ayarları önce geri yüklenir: yedek uzun sürebilir; bu arada bilgisayar kapanırsa ayarlar değişmiş kalmasın.
  if ($durum) {
    try {
      $g = Guc-GeriYukle $durum
      $ozet.Guc = @($g)
      foreach ($m in $g) { Log $m }
    } catch { Log ((Dil-Metni 'UYARI: güç ayarları geri yüklenemedi: ' 'WARNING: could not restore the power settings: ') + $_.Exception.Message) }
  }
  if ($script:oturumSonu) { try { $o = @([McSunucu.OturumSonu]::Olaylar); if ($o.Count -gt 0) { Log ((Dil-Metni 'Windows kapanış bildirimi: ' 'Windows shutdown notification: ') + ($o -join ', ') + '.') } } catch { } }
  # playit hâlâ çalışıyorsa kapatılır (birden çok kez çağrılabilir; sorun olsa da yedek sürer).
  if ($sunucuBasladi) { try { Internet-Durdur } catch { } }
  if ($p) {
    try { [void]$p.WaitForExit(5000); $ozet.CikisKodu = $p.ExitCode } catch { }
    if ($kapanis) { $ozet.Zorla = [bool]$kapanis.Zorla; $ozet.Otomatik = [bool]$kapanis.Otomatik }
    Log ((Dil-Metni 'Sunucu kapandı (çıkış kodu {0}).' 'Server stopped (exit code {0}).') -f $ozet.CikisKodu)
  }
  if ($durum) {
    # Kapanışta hâlâ bağlı görünen oyuncuların oturumları geçmişe işlenir.
    foreach ($ad in @($oyuncuDetay.Keys)) { try { Oyuncu-Cikti $ad } catch { } }
  }
  Remove-Item -LiteralPath $KonumDosya -Force -ErrorAction SilentlyContinue
  $hazirOldu = [bool]($durum -and $durum.Hazir)
  if ($sunucuBasladi -and $windowsKapaniyor) {
    # Windows kapanırken yedeğe zaman yok (süreç her an sonlandırılabilir); dünya 'stop' ile kaydedildi.
    Log (Dil-Metni 'Windows kapanıyor; yedek alınmadı.' 'Windows is shutting down; no backup was made.')
  } elseif ($sunucuBasladi -and -not $hazirOldu -and -not $kapanis) {
    # Dünya hiç açılmadı: boş/bozuk bir yedek iyi yedeklerden birinin silinmesine yol açmasın.
    $hatalar.Add(((Dil-Metni 'Sunucu hazır olmadan kapandı (çıkış kodu {0}); dünya açılmadığı için yedek alınmadı, eski yedekler korundu. Ayrıntılar sunucu logunda.' 'The server stopped before it was ready (exit code {0}); no backup was made because the world never opened, and the existing backups were kept. See the server log for details.') -f $ozet.CikisKodu))
    Log (Dil-Metni 'Sunucu hazır olmadan kapandı; eski yedekler silinmesin diye yedek alınmadı.' 'The server stopped before it was ready; no backup was made so that the existing backups are not deleted.')
  } elseif ($sunucuBasladi) {
    if ($durum) { $durum.Durum = 'yedekleniyor'; try { Durum-Yaz $durum } catch { } }
    try {
      $y = Yedek-Al
      $ozet.Yedek = $y.Yol; $ozet.YedekMB = $y.MB; $ozet.YedekSayisi = $y.Toplam; $ozet.SilinenYedekler = @($y.Silinen)
      Log ((Dil-Metni 'Yedek alındı: {0} ({1} MB, {2} dosya). Klasörde {3} yedek var (en fazla {4}).' 'Backup saved: {0} ({1} MB, {2} files). The folder holds {3} backups (at most {4}).') -f $y.Yol, $y.MB, $y.Dosya, $y.Toplam, $YedekSayisi)
      foreach ($s in $y.Silinen) { Log ((Dil-Metni 'Eski yedek silindi: ' 'Old backup deleted: ') + $s) }
    } catch { $hatalar.Add((Dil-Metni 'Yedek alınamadı: ' 'Could not make a backup: ') + $_.Exception.Message); Log ((Dil-Metni 'HATA: yedek alınamadı: ' 'ERROR: could not make a backup: ') + $_.Exception.Message) }
  }
  try { [McSunucu.Guc]::UykuSerbest(); Log (Dil-Metni 'Uyku engeli kaldırıldı.' 'Sleep is allowed again.') } catch { }
  try { Loglari-Temizle } catch { }
  $ozet.Hatalar = @($hatalar)
  # Geçici dosyaya yazılıp yerine konur: yazım yarıda kalırsa önceki özet bozulmaz.
  try { Dosya-Yaz $SonKapanis ($ozet | ConvertTo-Json -Depth 4) } catch { }
  if ($durum) { Remove-Item -LiteralPath $DurumDosya -Force -ErrorAction SilentlyContinue }
  Log (Dil-Metni 'Bitti.' 'Done.')
  if ($script:yazici) { try { $script:yazici.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}

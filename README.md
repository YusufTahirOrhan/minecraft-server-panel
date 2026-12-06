# Minecraft Sunucu Paneli

Evdeki bir Windows bilgisayarını, telefonlardan girilebilen bir **Minecraft Bedrock sunucusuna** çevirir.
Kurulum tek tıkla yapılır; sunucu masaüstündeki kısayollarla açılıp kapanır, her şey Türkçe bir panelden yönetilir.

> Bu depoda yalnızca yönetim uygulaması vardır. Minecraft sunucu yazılımı kurulum sırasında doğrudan
> minecraft.net'ten indirilir. Depoda dünya, yedek ya da kişisel bilgi bulunmaz.

## Neler yapabilir?

- **Tek tıkla başlatma ve kapatma.** Kapatırken içerideki oyuncular 30 saniye önceden uyarılır, dünya kaydedilir ve (Windows kapanmıyorsa) otomatik yedek alınır.
- **Kimse yokken otomatik kapanma.** Sunucuda bir süre kimse olmazsa kendiliğinden kapanır. Varsayılan 1 saattir; panelden 30 dakika ile 4 saat arasında seçilebilir ya da tamamen kapatılabilir.
- **Bilgisayarı uyanık tutar.** Sunucu açıkken bilgisayar uykuya geçmez, prize takılıyken kapak kapansa da çalışmaya devam eder. Sunucu kapanınca güç ayarları eski haline döner.
- **Panel** (bu bilgisayardan; istenirse aynı Wi-Fi'daki telefonlardan da, PIN ile):
  - durum, telefonlar için bağlanma adresi, işlemci ve bellek kullanımı
  - bağlı ve daha önce gelmiş oyuncular, oyuncuların konumları
  - hızlı komutlar (zaman, hava, zorluk, herkesi iyileştir) ve oyun kuralları
  - oyuncuya özel işlemler: ışınla, oyun modu, iyileştir, yönetici yap
  - **izinli oyuncular** listesi: istenirse yalnızca listedekiler girebilir
  - girenlere **hoş geldin mesajı**
  - sunucu ayarları: ad, oyun modu, zorluk, oyuncu sayısı, görüş mesafesi ve diğerleri
  - konsol ve tüm oyunculara mesaj
  - dünyalar: dünya seçme, yeni dünya oluşturma
  - yedekler ve **yedekten geri yükleme**
  - Minecraft sunucusunu tek tıkla güncelleme (Microsoft imzası doğrulanır)
- **Paneli telefondan açma (isteğe bağlı, varsayılan kapalı).** Panel, aynı Wi-Fi'daki telefonun tarayıcısından PIN ile açılabilir; ayrıntılar aşağıda.
- **İnternetten katılım (isteğe bağlı, varsayılan kapalı).** Evde olmayan arkadaşlar da katılabilir; ayrıntılar aşağıda.

## Gereksinimler

- Windows 10 ya da Windows 11, **64 bit**
- Yaklaşık **2 GB** boş disk alanı (dünyalar ve yedeklerle zamanla büyür)
- Telefonların bağlanacağı ev ağı (Wi-Fi). Bilgisayar aynı modeme kabloyla da bağlı olabilir.
- Telefonlarda ya da tabletlerde **Minecraft (Bedrock)**: Google Play / App Store sürümü
- Kurulum sırasında internet bağlantısı (sunucu yazılımı indirilir)

Başka bir program kurmanız gerekmez: panel, Windows'ta zaten bulunan .NET Framework ile sizin bilgisayarınızda derlenir.

## Kurulum

1. Bu sayfada **Code > Download ZIP** ile indirin, ZIP dosyasına sağ tıklayıp **Tümünü ayıkla** deyin.
   Git kullanıyorsanız: `git clone <bu deponun adresi>`
2. Çıkan klasördeki **`Kurulum.cmd`** dosyasına çift tıklayın.
   Windows bir güvenlik uyarısı gösterirse (*Windows bilgisayarınızı korudu* ya da *Yayımcı doğrulanamadı*),
   **Ek bilgi > Yine de çalıştır** ya da **Çalıştır** deyin.
3. Kurulum klasörünü seçin. Önerilen: `C:\mcserver`. Dolu bir klasör ya da bir sürücü (örneğin `D:\`)
   seçerseniz kurulum onun içinde `mcserver` adlı ayrı bir klasöre yapılır. Program Files ve Windows
   klasörleri kabul edilmez. Yolunda köşeli parantez (`[` ya da `]`) bulunan klasörler de kabul edilmez:
   Windows PowerShell bu karakterleri joker karakter sayar ve sunucu böyle bir klasörde düzgün çalışmaz.
4. Minecraft lisansını (EULA) okuyup **E** ile kabul edin. Sunucu yazılımı minecraft.net'ten indirilir.
5. Sunucu adını yazın; telefonlardaki listede bu ad görünür (sonra panelden de değiştirebilirsiniz).
6. Windows bir izin penceresi (Kullanıcı Hesabı Denetimi) gösterir: güvenlik duvarına sunucu ve panel için
   kural eklemek içindir, **Evet** deyin. Ev ağınız "Ortak" olarak ayarlıysa kurulum onu "Özel" yapmayı da önerir;
   bunu yalnızca kendi ev ağınızda **E** yazarak kabul edin.
7. Bitince masaüstünde üç kısayol olur: **Sunucu Paneli**, **Sunucuyu Başlat**, **Sunucuyu Kapat**.

Kurulumu yönetici olarak çalıştırmanız gerekmez; yalnızca güvenlik duvarı adımı tek seferlik izin ister.

<details>
<summary>Komut satırı seçenekleri</summary>

| Seçenek | Ne yapar |
|---|---|
| `-Klasor <yol>` | Klasör seçme penceresini atlar, bu klasöre kurar |
| `-Sessiz` | Soru sormaz, varsayılanları kullanır (sunucu indirilecekse `-EulaKabul` de gerekir) |
| `-EulaKabul` | Minecraft lisansını ve Microsoft Gizlilik Bildirimi'ni kabul ettiğinizi belirtir |
| `-SunucuIndirme` | Minecraft sunucusunu indirmez (deneme ya da çevrimdışı kurulum) |
| `-GuvenlikDuvariAtla` | Güvenlik duvarı adımını atlar |
| `-KisayolAtla` | Masaüstü kısayollarını oluşturmaz |

Örnek: `Kurulum.cmd -Klasor D:\Oyunlar\mcserver`

</details>

## Günlük kullanım

- **Sunucuyu Başlat**: sunucuyu açar ve konsolunu gösterir. Bu pencereyi kapatmak sunucuyu kapatmaz.
- **Sunucuyu Kapat**: oyuncuları uyarır, dünyayı kaydeder, yedek alır ve sunucuyu kapatır.
- **Sunucu Paneli**: her şeyi yönettiğiniz panel, adresi `http://127.0.0.1:19150`. Panel varsayılan olarak
  yalnızca bu bilgisayardan açılır; isterseniz telefondan da açılabilir (aşağıda). Panel penceresini kapatmak
  sunucuyu etkilemez.

Sunucu yalnızca bilgisayar açıkken ve sunucu başlatılmışken çalışır.

### Telefonlardan bağlanma

Telefon ile bilgisayar **aynı ev ağında** olmalı.

1. Minecraft'ı açın: **Oyna > Arkadaşlar** sekmesinde sunucu, **LAN Oyunları** altında sunucu adıyla görünür.
2. Görünmezse **Sunucular > Sunucu Ekle** ile elle ekleyin:
   - Sunucu adresi: panelde "Telefonlardan bağlanma adresi" olarak yazan IP (örneğin `192.168.1.x`)
   - Bağlantı noktası: `19132`

Modem yeniden başlayınca IP adresi değişebilir; panelde her zaman güncel adres yazar.

### Paneli telefondan açma (isteğe bağlı)

Paneli bilgisayara gitmeden, aynı ev ağındaki telefonun tarayıcısından da kullanabilirsiniz. Uygulama kurmak gerekmez.

1. Bilgisayarda panelin **Telefondan erişim** kartında 6–10 haneli bir PIN belirleyin ve erişimi açın.
   Güvenlik duvarı kuralı yoksa Windows bir kez izin ister; **Evet** deyin.
2. Telefonun tarayıcısında kartta yazan adresi açın (örneğin `http://192.168.1.x:19150`) ve PIN'i girin.
3. İsterseniz ana ekrana ekleyin: iPhone'da Safari **Paylaş > Ana Ekrana Ekle**, Android'de Chrome
   **⋮ > Ana ekrana ekle**.

- Yalnızca aynı ev ağındaki cihazlar açabilir; "Ortak" ağlarda engellidir.
- Açıkken panel arka planda çalışmaya devam eder ve Windows açılınca kendiliğinden başlar. Kapatınca bunlar da kapanır.
- Ev ağı içindeki bu bağlantı şifrelenmez: başka yerde kullandığınız önemli bir PIN'i kullanmayın.
- Güncelleme, klasör açma ve internetten katılım kurulumu gibi bazı işlemler yalnızca bilgisayardan yapılabilir.
- **Telefon oturumlarını kapat** ile tüm telefonlardan çıkış yapılır; PIN'i değiştirmek de aynı işi görür.

## İnternetten katılım (isteğe bağlı)

Varsayılan olarak sunucuya yalnızca ev ağınızdaki cihazlar girebilir. Başka yerdeki arkadaşlarınızın da
(mobil veri, kendi evleri) girebilmesi için panelden **İnternetten katılım** açılabilir. Bağlantı
[playit.gg](https://playit.gg) üzerinden kurulur; modemde ayar (port yönlendirme) gerekmez.

**Gerekenler:** ücretsiz bir playit.gg hesabı (e-posta ile) ve açık bir **İzinli oyuncular** listesi
(internetten yalnızca listedeki oyuncular girebilir).

**Bir kerelik kurulum** (sunucu bilgisayarında, panelin **İnternetten katılım (playit.gg)** kartından):

1. **playit aracını indir**: playit'in resmî, imzalı aracı (`playitd` 2.1.0, yaklaşık 7,5 MB) GitHub'dan
   indirilir; dosya özeti ve imzası doğrulanır.
2. **playit.gg hesabına bağla**: açılan sayfada playit.gg'ye giriş yapın (hesabınız yoksa ücretsiz oluşturun)
   ve bilgisayarı **Continue > Add Agent** ile onaylayın.
3. **İnternetten katılım** anahtarını açın.

Sunucu açıkken kartta birkaç saniye içinde **sunucu adresi** ve **bağlantı noktası (19132)** görünür.
Arkadaşlarınız **Oyna > Sunucular > Sunucu Ekle** ile bu ikisini girer. Adres bir kez oluşturulur ve
sonraki açılışlarda aynı kalır.

- Anahtar kapalıyken playit hiç çalışmaz; sunucu internetten görünmez.
- Bağlantıyı tamamen kaldırmak için kartta **Bağlantıyı kaldır**'a basın. Bilgisayarın kaydını hesabınızdan da
  silmek için: playit.gg > Account > Agents.
- Gizli bağlantı anahtarı yalnızca bu bilgisayarda, kullanıcı klasörünüzde (`%LOCALAPPDATA%\MCSunucuPaneli`)
  durur; depoya, kurulum klasörüne ya da yedeklere girmez. Her kullanıcı kendi playit.gg hesabını bağlar.
- Bu özellik playit'in yeni "Bedrock Dedicated Server" tünel türünü kullanır. İlk kez kullanırken bir
  arkadaşınızla mobil veriden deneyin.

## Uygulamayı güncelleme

1. Yeni sürümü alın: `git pull` ya da yeni ZIP'i indirip çıkarın.
2. Sunucuyu kapatın, sonra **`Kurulum.cmd`**'yi yeniden çalıştırıp **aynı klasörü** seçin.

Kurulum, klasördeki mevcut kurulumu tanır ve yalnızca uygulama dosyalarını yeniler. Dünyalar, yedekler,
ayarlar ve kayıtlar olduğu gibi kalır.

## Minecraft sunucusunu güncelleme

Telefonlardaki Minecraft güncellenince sunucunun da güncellenmesi gerekebilir (telefonda sürüm uyuşmazlığı
uyarısı çıkar). Sunucu kapalıyken panelde **Sürüm** kartından tek tıkla güncellenir: önce yedek alınır,
yeni sürüm yalnızca minecraft.net'ten indirilir ve Microsoft imzası doğrulanır; dünyalar ve ayarlar korunur.

## Yedekler ve geri yükleme

- Sunucu her kapanışta ve her güncellemeden önce kendiliğinden yedeklenir. İstisna: Windows sunucu açıkken
  kapatılırsa dünya kaydedilir ama yedek alınmaz; sunucu hiç hazır olmadan kapanırsa da yedek alınmaz (eski
  yedekler korunur). Yedekler kurulum klasöründeki `yedekler` klasöründedir; en yeni 10 yedek saklanır.
- Panelde **Yedekler** kartında bir yedeğin yanındaki **Geri yükle** ile bir dünyayı yedekteki haline
  döndürebilirsiniz (sunucu kapalıyken). Dünyanın o anki hali önce ayrıca yedeklenir; geri yüklenen dünya
  bir sonraki açılış için seçilir. Sunucu ayarları ve izinli oyuncular listesi yedekten geri yüklenmez.

## Kaldırma

1. Sunucuyu kapatın. Panelde **Telefondan erişim** ya da **İnternetten katılım** açıksa kapatın
   (internetten katılımda **Bağlantıyı kaldır**), sonra panel penceresini kapatın. Panel arka planda yaklaşık
   10 dakika daha çalışır, sonra kendiliğinden kapanır. Beklemek istemezseniz Görev Yöneticisi'ni
   (Ctrl+Shift+Esc) açın, **Ayrıntılar** sekmesinde `SunucuPaneli.exe`'yi seçip **Görevi sonlandır** deyin.
2. Kurulum klasörünü silin (örneğin `C:\mcserver`). **Dikkat:** dünyalar ve yedekler de bu klasördedir;
   saklamak istiyorsanız önce `yedekler` klasörünü başka bir yere kopyalayın. Windows klasörün ya da
   `SunucuPaneli.exe`'nin kullanımda olduğunu söylerse panel henüz kapanmamıştır: biraz bekleyin ya da
   Görev Yöneticisi'nden sonlandırın.
3. Masaüstündeki üç kısayolu silin.
4. İnternetten katılımı kullandıysanız `%LOCALAPPDATA%\MCSunucuPaneli` klasörünü de silin. Telefondan erişimi
   kapatmadan klasörü sildiyseniz Başlangıç klasöründeki **Sunucu Paneli (telefon)** kısayolunu da silin
   (Windows+R ile `shell:startup` yazıp açılan klasörde).
5. Güvenlik duvarı kurallarını kaldırın: Başlat düğmesine sağ tıklayın, **Terminal (Yönetici)** ya da
   **Windows PowerShell (Yönetici)** açın ve şunu yazın:
   ```powershell
   Remove-NetFirewallRule -Group 'Minecraft Sunucu Paneli'
   ```
   Ya da: *Windows Defender Güvenlik Duvarı > Gelişmiş ayarlar > Gelen Kuralları* içinde
   "Minecraft Sunucu Paneli" grubundaki kuralları silin.

## Sorun giderme

**Telefonda sunucu görünmüyor ya da bağlanamıyor**

- Bilgisayarın ağ profili **Ortak** olabilir. *Ayarlar > Ağ ve İnternet > Wi-Fi (ya da Ethernet) > bağlı ağ >
  Ağ profili türü* bölümünden **Özel** yapın. Kurulum bunu sizin yerinize yapmayı önerir; o adımı atladıysanız
  kurulumu aynı klasörle yeniden çalıştırabilirsiniz.
- Telefon ile bilgisayar farklı ağlarda olabilir: misafir ağı, telefonun mobil veride olması ya da modemde
  "istemci yalıtımı / AP isolation" açık olması. Telefonu bilgisayarın bağlı olduğu Wi-Fi ağına bağlayın.
- Bilgisayarda ya da telefonda açık bir **VPN** (Cloudflare WARP / 1.1.1.1 dahil) yerel ağ bağlantısını
  engelleyebilir; kapatıp yeniden deneyin.
- Ayrı bir güvenlik programı (antivirüsün kendi güvenlik duvarı) kullanıyorsanız `bedrock_server.exe`'ye
  yerel ağda izin verin.
- LAN listesinde görünmüyorsa **Sunucular > Sunucu Ekle** ile IP adresini ve `19132` bağlantı noktasını elle girin.

**Listede başka sunucular ya da "LAN dünyası" girdileri görüyorum**
Sunucular sekmesindeki büyük genel sunucular ya da başka cihazların açtığı LAN dünyaları bu sunucuyla
ilgili değildir. Kendi sunucunuz, kurulumda verdiğiniz adla görünür.

**Sürüm uyuşmazlığı ("sunucu güncel değil" / "istemci güncel değil")**
Telefondaki oyun ile sunucunun sürümleri farklı. Sunucuyu panelin Sürüm kartından güncelleyin ya da
telefonda oyunu güncelleyin. Preview (önizleme) sürümünü kullanan telefonlar bu sunucuya giremez.

**Panel açılmıyor**
`19150` bağlantı noktasını başka bir program kullanıyor olabilir. Bilgisayarı yeniden başlatıp yeniden deneyin.

**Panel telefondan açılmıyor**
Telefon ile bilgisayar aynı Wi-Fi ağında olmalı ve bilgisayarın ağ profili **Özel** olmalı. Telefonda VPN
açıksa kapatın. Adres, paneldeki **Telefondan erişim** kartında yazandır; modem yeniden başlayınca değişebilir.

**İnternetten katılımda arkadaşım giremiyor**
Kartta durumun **Açık** olduğunu ve arkadaşınızın **İzinli oyuncular** listesinde olduğunu denetleyin.
Bağlantı noktası her zaman `19132`'dir. Kart bir sorun gösteriyorsa yazan yönergeyi izleyin
(örneğin playit.gg e-posta doğrulaması); sonra **Yeniden dene**'ye basın.

**Kurulum hata verdi**
Ekrandaki mesaj nedenini söyler. Çoğu durumda sorunu giderip `Kurulum.cmd`'yi aynı klasörle yeniden
çalıştırmak yeterlidir. Sunucu kayıtları kurulum klasöründe `_yonetim\loglar` altındadır.

## Lisans notu

- Minecraft sunucu yazılımı (Bedrock Dedicated Server) **bu depoya dahil değildir**; kurulum onu doğrudan
  minecraft.net'ten indirir. Kullanmak, [Minecraft Son Kullanıcı Lisans Sözleşmesi](https://www.minecraft.net/eula)
  ile [Microsoft Gizlilik Bildirimi](https://go.microsoft.com/fwlink/?LinkId=521839)'ni kabul etmek demektir.
- Bu proje Mojang Studios ya da Microsoft ile bağlantılı değildir. Minecraft, Mojang Synergies AB'nin ticari markasıdır.

# Minecraft Server Panel (Sunucu Paneli)

[English](README.md) | **Türkçe**

Evdeki bir Windows bilgisayarını, telefonlardan girilebilen bir **Minecraft Bedrock sunucusuna** çevirir.
Kurulum tek tıkla yapılır; sunucu masaüstündeki kısayollarla açılıp kapanır, her şey Türkçe ya da İngilizce
bir panelden yönetilir.

> Bu depoda yalnızca yönetim uygulaması vardır. Minecraft sunucu yazılımı kurulum sırasında doğrudan
> minecraft.net'ten indirilir. Depoda dünya, yedek ya da kişisel bilgi bulunmaz.

## Neler yapabilir?

- **Tek tıkla başlatma ve kapatma.** Kapatırken içerideki oyuncular 30 saniye önceden uyarılır, dünya kaydedilir ve (Windows kapanmıyorsa) otomatik yedek alınır.
- **Kimse yokken otomatik kapanma.** Sunucuda bir süre kimse olmazsa kendiliğinden kapanır. Yeni kurulumlarda varsayılan 2 saattir; panelden 30 dakika ile 4 saat arasında seçilebilir ya da tamamen kapatılabilir.
- **Planlı gece kapanışı (isteğe bağlı, varsayılan kapalı).** Sunucu her gün seçtiğiniz bir saatte (örneğin 23:00) aynı uyarı, kayıt ve yedekle kendiliğinden kapanabilir. Sunucuyu hiçbir zaman açmaz. Ayrıntılar aşağıda.
- **Bilgisayarı uyanık tutar.** Sunucu açıkken bilgisayar uykuya geçmez. İsterseniz (isteğe bağlı, varsayılan kapalı) sunucu açılınca Yüksek Performans güç planına da geçilir ve prize takılı dizüstü bilgisayarın kapağı kapansa da sunucu çalışmaya devam eder; sunucu kapanınca güç ayarları eski haline döner. Ayrıntılar aşağıda.
- **İki dil.** Kurulum ve panel Türkçe ya da İngilizce kullanılabilir; dil kurulumda seçilir, sonra panelden değiştirilebilir.
- **Panel** (bu bilgisayardan; istenirse aynı Wi-Fi'daki telefonlardan da, PIN ile):
  - durum, telefonlar için bağlanma adresi, işlemci ve bellek kullanımı
  - **bağlantı kontrolü** ("Bağlanamıyor musun?"): oyuncuların girmesini neyin engelleyebileceğine salt okunur bir
    bakış ve disk dolmak üzereyken bir uyarı
  - bağlı ve daha önce gelmiş oyuncular, oyuncuların konumları
  - **oyuncu istatistikleri** (varsayılan açık): oyuncu ve dünya başına günlük ya da haftalık oynama süresi, günün saatlerine göre dağılım;
    oyuncuların ne kadar ilerlediği ve nerede vakit geçirdiklerini gösteren ısı haritası
  - **dünya haritası** (isteğe bağlı, varsayılan kapalı): dünyanın üstten görünümü ve bağlı oyuncular;
    yakınlaşınca **3B** olur (dokular yalnızca oyunun kaynak paketinin kendi kopyanızdan)
  - hızlı komutlar (zaman, hava, zorluk, herkesi iyileştir) ve oyun kuralları
  - oyuncuya özel işlemler: ışınla, oyun modu, iyileştir, yönetici yap
  - **izinli oyuncular** listesi: istenirse yalnızca listedekiler girebilir
  - girenlere **hoş geldin mesajı**
  - sunucu ayarları: ad, oyun modu, zorluk, oyuncu sayısı, görüş mesafesi ve diğerleri
  - konsol ve tüm oyunculara mesaj
  - dünyalar: dünya seçme, yeni dünya oluşturma, **dünya içe/dışa aktarma** (`.mcworld`)
  - **kaynak ve davranış paketleri** (`.mcpack` / `.mcaddon`): kurma, dünya başına açma/kapatma, kaldırma
  - yedekler ve **yedekten geri yükleme**; istenirse **yedek klasörlerine** kopya (USB bellek, OneDrive / Google Drive / Dropbox / iCloud klasörü)
    ve **Google Drive ya da OneDrive**'a yükleme (bulut hesapları; bu sürümde ayarlanmışsa)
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

1. Projenin GitHub sayfasında (`https://github.com/<kullanıcı-adı>/minecraft-server-panel` biçiminde bir adres)
   **Code > Download ZIP** ile indirin, ZIP dosyasına sağ tıklayıp **Tümünü ayıkla** deyin.
   Git kullanıyorsanız: `git clone https://github.com/<kullanıcı-adı>/minecraft-server-panel.git`
2. Çıkan klasördeki **`Setup.cmd`** dosyasına çift tıklayın.
   Windows bir güvenlik uyarısı gösterirse (*Windows bilgisayarınızı korudu* ya da *Yayımcı doğrulanamadı*),
   **Ek bilgi > Yine de çalıştır** ya da **Çalıştır** deyin.
3. Dili seçin: **1** Türkçe, **2** English. Önerilen, Windows'un dilidir (Enter ile kabul edilir). Kurulum bu dille
   devam eder ve panel de bu dille kurulur; dili sonra panelden değiştirebilirsiniz.
4. Kurulum klasörünü seçin. Önerilen: `C:\mcserver`. Dolu bir klasör ya da bir sürücü (örneğin `D:\`)
   seçerseniz kurulum onun içinde `mcserver` adlı ayrı bir klasöre yapılır. Program Files ve Windows
   klasörleri kabul edilmez. Yolunda köşeli parantez (`[` ya da `]`) bulunan klasörler de kabul edilmez:
   Windows PowerShell bu karakterleri joker karakter sayar ve sunucu böyle bir klasörde düzgün çalışmaz.
5. Minecraft lisansını (EULA) okuyup **E** ile kabul edin. Sunucu yazılımı minecraft.net'ten indirilir.
6. Sunucu adını yazın; telefonlardaki listede bu ad görünür (sonra panelden de değiştirebilirsiniz).
7. Windows bir izin penceresi (Kullanıcı Hesabı Denetimi) gösterir: güvenlik duvarına sunucu ve panel için
   kural eklemek içindir, **Evet** deyin. Ev ağınız "Ortak" olarak ayarlıysa kurulum onu "Özel" yapmayı da önerir;
   bunu yalnızca kendi ev ağınızda **E** yazarak kabul edin.
8. Bitince masaüstünde üç kısayol olur: **Sunucu Paneli**, **Sunucuyu Başlat**, **Sunucuyu Kapat**
   (İngilizce kurulumda: **Server Panel**, **Start Server**, **Stop Server**).

Kurulumu yönetici olarak çalıştırmanız gerekmez; yalnızca güvenlik duvarı adımı tek seferlik izin ister.

<details>
<summary>Komut satırı seçenekleri</summary>

Seçenek adları iki dilde de aynıdır. 2.x sürümlerinin Türkçe seçenek adları (`-Dil`, `-Klasor`, `-Sessiz`,
`-EulaKabul`, `-SunucuIndirme`, `-GuvenlikDuvariAtla`, `-KisayolAtla`) şimdilik kabul edilmeye devam eder.

| Seçenek | Ne yapar |
|---|---|
| `-Language tr` ya da `-Language en` | Kurulumun ve panelin dili; dil sorusunu atlar. Verilmezse sorulur (`-Silent` ile sorulmaz, Windows'un dili kullanılır) |
| `-Folder <yol>` | Klasör seçme penceresini atlar, bu klasöre kurar |
| `-Silent` | Soru sormaz, varsayılanları kullanır (sunucu indirilecekse `-AcceptEula` de gerekir) |
| `-AcceptEula` | Minecraft lisansını ve Microsoft Gizlilik Bildirimi'ni kabul ettiğinizi belirtir |
| `-SkipServerDownload` | Minecraft sunucusunu indirmez (deneme ya da çevrimdışı kurulum) |
| `-SkipFirewall` | Güvenlik duvarı adımını atlar |
| `-SkipShortcuts` | Masaüstü kısayollarını oluşturmaz |

Örnek: `Setup.cmd -Folder D:\Oyunlar\mcserver -Language tr`

</details>

## Günlük kullanım

- **Sunucuyu Başlat**: sunucuyu açar ve konsolunu gösterir. Bu pencereyi kapatmak sunucuyu kapatmaz.
- **Sunucuyu Kapat**: oyuncuları uyarır, dünyayı kaydeder, yedek alır ve sunucuyu kapatır.
- **Sunucu Paneli**: her şeyi yönettiğiniz panel, adresi `http://127.0.0.1:19150`. Panel varsayılan olarak
  yalnızca bu bilgisayardan açılır; isterseniz telefondan da açılabilir (aşağıda). Panel penceresini kapatmak
  sunucuyu etkilemez. Panel adres çubuğu olmayan kendi penceresinde açılır: varsayılan tarayıcınız Edge,
  Chrome, Brave ya da Vivaldi ise onunla, değilse Edge (ya da Chrome) ile. Bunların hiçbiri yüklü değilse
  varsayılan tarayıcıda sayfa olarak açılır.

Sunucu yalnızca bilgisayar açıkken ve sunucu başlatılmışken çalışır. Bir mola verip (örneğin yemek için) geri
döndüğünüzde sunucu hâlâ açık mı diye panele bakın: içeride kimse kalmayınca **otomatik kapanma** süresi dolarsa
sunucu kendiliğinden kapanır; o zaman **Sunucuyu Başlat** ile yeniden açın. Uzun molalarda kapanmasın
istiyorsanız panelde süreyi uzatın ya da otomatik kapanmayı kapatın.

### Planlı gece kapanışı

Panelin **Yönetim** bölümünde **Her gün belirli bir saatte kapat** seçeneğini açıp saati seçin (24 saat biçimi,
bilgisayarın saati; varsayılan kapalı). Sunucu o saatte açıksa içerideki oyuncular 30 saniye önceden uyarılır,
dünya kaydedilir, yedek alınır ve güç ayarları eski haline döner; **Sunucuyu Kapat** ile tamamen aynıdır. Son
anda biri girse de iptal edilmez. Yalnızca açık olan sunucuyu kapatır, sunucuyu hiçbir zaman açmaz. Sunucu bu
saatten sonra açılırsa (ya da o saatte hâlâ yükleniyorsa) ertesi gün aynı saatte kapanır; bilgisayar uykudayken
kaçırılan saat de ertesi güne kalır. Sunucu açıkken panelin durum satırında bir sonraki planlı kapanış görünür.

### Çökünce yeniden başlatma (isteğe bağlı)

**Sunucu beklenmedik şekilde kapanırsa yeniden başlat** açıkken (varsayılan kapalı; **Yönetim**, yalnızca bu
bilgisayardan) sunucu kendiliğinden kapanırsa (örneğin çökerse) sunucu yöneticisi 10 saniye sonra onu yeniden başlatır.
30 dakikada en fazla 3 kez dener; sonra sunucu kapalı kalır ve panelin son kapanış satırında bu yazar. Çökme anında
içerideki oyuncuların oturumu o an biter. Panelden ya da kısayoldan kapatma, gece kapanışı, otomatik kapanma, oyunda ya
da konsolda yazılan `/stop` ve Windows'un kapanması bunu tetiklemez; ilk açılışında hiç hazır olmayan bir sunucu (ayar
ya da dünya sorunu) yeniden başlatılmaz. Sunucuyu Görev Yöneticisi'nden sonlandırmak çökme sayılır: bunun yerine
**Sunucuyu Kapat** düğmesini kullanın. Bu düğme bekleyen bir yeniden başlatmayı da iptal eder. Sunucu çökmeden önce
hazır olduysa dünyası beklemeden önce hemen yedeklenir (Yedekler kartında *çökme sonrası* olarak görünür); yeniden
başlatma sonra iptal edilirse bu yedek o kapanışın yedeği olur ve ikinci bir yedek alınmaz.

### Telefonlardan bağlanma

Telefon ile bilgisayar **aynı ev ağında** olmalı.

1. Minecraft'ı açın: **Oyna > Arkadaşlar** sekmesinde sunucu, **LAN Oyunları** altında sunucu adıyla görünür.
2. Görünmezse **Sunucular > Sunucu Ekle** ile elle ekleyin:
   - Sunucu adresi: panelde "Telefonlardan bağlanma adresi" olarak yazan IP (örneğin `192.168.1.x`)
   - Bağlantı noktası: `19132`

Modem yeniden başlayınca IP adresi değişebilir; panelde her zaman güncel adres yazar.

**Minecraft'a ekle.** Durum kartı sunucuyu telefondaki Minecraft'a tek adımda ekleyebilir: bilgisayarda telefonun
kamerasıyla taranacak bir QR kodu, paneli açan telefonda ise **Minecraft'a ekle (bu telefonda)** düğmesi gösterir.
İkisi de Bedrock Edition'ın `minecraft://?addExternalServer=<ad>|<adres>:<bağlantı noktası>` bağlantısını kullanır:
Minecraft açılır ve sunucu, girilmeden Sunucular listesine eklenir. Bu bağlantı Mojang'ın değil topluluğun
belgelediği bir yoldur; bazı cihazlarda (iPhone'da görüldü) yalnızca oyunu açar, konsollarda çalışmaz. Adres her zaman yanında yazı
olarak da görünür, elle de girilebilir.

Bir telefon giremiyorsa paneldeki Durum kartında **Bağlanamıyor musun? Kontrol et** düğmesine basın. Kontrol
yalnızca okur, hiçbir şeyi değiştirmez; şunlara bakar:

- sunucu çalışıyor ve bağlantı noktasını dinliyor mu, o noktayı başka bir program (örneğin aynı bilgisayarda açık
  Minecraft) tutuyor mu;
- güvenlik duvarı: panelin izin kuralları, sunucu için oluşmuş engelleme kuralları (çoğunlukla Windows'un "erişime
  izin verilsin mi" sorusunda İptal seçilince oluşur) ve özel ağlarda "Tüm gelen bağlantıları engelle" ayarı;
- ağın Ortak olarak ayarlı olup olmadığı, bilgisayarın yerel adresleri, sunucu sürümünün en yeni sürümle
  karşılaştırması, LAN görünürlüğü, izin listesi, sunucunun dolu olması ve boş disk alanı.

Her madde ne yapılacağını söyler. Telefondaki ya da modemdeki durumlar (misafir ağı, istemci yalıtımı, iPhone ve
iPad'deki Yerel Ağ izni) bilgisayardan görülemez; kart bunları not olarak listeler.

Ağ Ortak olarak ayarlıysa ya da sunucunun güvenlik duvarı kuralları eksikse bilgisayardaki panel **Düzelt**
düğmesini gösterir: Windows bir kez izin istedikten sonra varsayılan ağ geçidi olan ve Ortak olarak ayarlı ağlar Özel
yapılır, sunucunun izin kuralları yeniden oluşturulur (kurulumun oluşturduğu kuralların aynısı). Bunu yalnızca ev
ağınızda yapın; kafe, okul, otel gibi herkese açık ağlarda yapmayın. Windows'un ya da başka güvenlik programlarının
oluşturduğu engelleme kurallarına hiç dokunulmaz; kontrol bunların nasıl kapatılacağını anlatır.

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

## Tema

Panelin en altındaki **Tema** seçimi renkleri yalnızca o cihazda değiştirir (bilgisayar ve her telefon kendi
seçimini tutar): **Sistem ayarı** (cihaza göre açık ya da koyu), **Açık**, **Koyu** ve Minecraft havasında üç
tema: **Çimen**, **Nether** ve **End**. Bunlar yalnızca renk düzenleridir; oyunun dokularını ya da başka
dosyalarını kullanmaz.

## Dil ve güç planı

İkisi de panelde **Sunucu ayarları** kartının **Yönetim** bölümündedir.

- **Dil:** Türkçe ya da English. Değişiklik panelde hemen, betiklerde (başlatma, kapatma, güncelleme) bir
  sonraki çalıştırmada geçerli olur. Daha önce yazılmış kayıt satırları yazıldıkları dilde kalır. Hoş geldin
  mesajını kendiniz değiştirmediyseniz o da seçilen dile geçer.
- **Güç planı:** "Sunucu açılınca Yüksek Performans güç planına geç, kapanınca geri al". Açıkken sunucu çalıştığı
  sürece Yüksek Performans planı kullanılır ve prize takılı dizüstü bilgisayarın kapağı kapansa da sunucu
  durmaz; sunucu kapanınca önceki plan ve kapak ayarı geri gelir. Kapalıyken (yeni kurulumlarda varsayılan)
  Windows güç ayarlarına hiç dokunulmaz. İki durumda da sunucu çalışırken bilgisayar uykuya geçmez.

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
- Gizli bağlantı anahtarı yalnızca bu bilgisayarda, kullanıcı klasörünüzde (`%LOCALAPPDATA%\MinecraftServerPanel`)
  durur; depoya, kurulum klasörüne ya da yedeklere girmez. Her kullanıcı kendi playit.gg hesabını bağlar.
- Bu özellik playit'in yeni "Bedrock Dedicated Server" tünel türünü kullanır. İlk kez kullanırken bir
  arkadaşınızla mobil veriden deneyin.

## Uygulamayı güncelleme

1. Yeni sürümü alın: `git pull` ya da yeni ZIP'i indirip çıkarın.
2. Sunucuyu kapatın, sonra **`Setup.cmd`**'yi yeniden çalıştırıp **aynı klasörü** seçin.

Kurulum, klasördeki mevcut kurulumu tanır ve yalnızca uygulama dosyalarını yeniler. Dünyalar, yedekler,
ayarlar ve kayıtlar olduğu gibi kalır.

- Panelin dili korunur. 2.1'den önceki bir kurulumun dil ayarı yoktur (Türkçe); kurulumda dili seçerseniz
  panel o dille devam eder.
- 2.1'den önceki sürümler güç planını hep değiştiriyordu. Böyle bir kurulumu güncellediğinizde güç planı
  ayarı **açık** kalır (önceki davranış); istemiyorsanız panelden kapatın.
- Otomatik kapanma süresi korunur. Süreyi hiç değiştirmemiş kurulumlar eski varsayılan olan 1 saatte kalır
  (yeni kurulumlar 2 saatle başlar); panelden değiştirebilirsiniz.
- Masaüstü kısayolları panelin dilindeki adlarla yeniden oluşturulur (panel ve betikler kısayolları bu adlarla
  anar). Bu kuruluma ait eski kısayollar (öbür dildeki adlarla ya da yeniden adlandırılmış olsalar da)
  kaldırılır; masaüstünde iki kopya kalmaz.
- **2.x sürümünden güncelleme:** 3.0 yeni bir klasör düzeni kullanır: `app` panelin ve verilerinin,
  `bedrock` Minecraft sunucusunun, dünyalarının, ayarlarının ve yedeklerinin klasörüdür (`java` klasörü ileride
  kullanılmak üzere ayrılmıştır). Kurulum neyin nereye taşınacağını gösterir ve önce sorar. Sonra her şeyi kurulum
  klasörünün içinde bir kez taşır (hiçbir şey kopyalanmaz ya da silinmez; yedeklerin adı `backup_<tarih>.zip` olur),
  panelin ayarlarını ve verilerini dönüştürür (telefon PIN'i, dil ve güç planı ayarı korunur), güvenlik duvarı
  kurallarını ve kısayolları yenileriyle değiştirir. Bir adım başarısız olursa her şey geri alınır. Taşıma yarıda
  kalırsa (örneğin elektrik kesilirse) kurulumu yeniden çalıştırdığınızda taşımayı tamamlamayı ya da geri almayı
  önerir. Eski uygulama dosyaları `app\migration\v2-app` klasöründe saklanır; panel düzgün çalıştıktan sonra bu
  klasörü silebilirsiniz. Telefonlar panele aynı PIN ile yeniden giriş yapar. Bu güncellemede yönetici iznini
  vermezseniz telefondan erişim, panelden yeniden açana kadar kapalı kalır.

### Yeni sürüm bildirimi

Panel, bu uygulamanın yeni sürümü çıkınca haber verir: günde en fazla bir kez (ve son denetim bir günden eskiyse
panel açılınca) GitHub'a bu deponun son sürümünü sorar. Kurulu sürümden yeniyse panelin üstünde sürüm sayfasına
bağlantı veren küçük bir bildirim görünür (telefonlarda da). Hiçbir şey kendiliğinden indirilmez ya da kurulmaz;
güncellemek için bildirimdeki **Şimdi güncelle** düğmesine tıklayın (sunucu bilgisayarında, sunucu kapalıyken) ya da
yukarıdaki adımları izleyin.

- İstekte panelin sürüm numarası dışında bilgi yoktur (`MinecraftServerPanel/<sürüm>` olarak); yalnızca sürümün
  numarası, adı ve sayfa adresi `app\app-update.json` dosyasında saklanır.
- **Kapat**, bildirimi o tarayıcıda o sürüm için gizler; daha yeni bir sürüm çıkınca yeniden görünür.
- İnternet bağlantısı yoksa ya da GitHub yanıt vermezse hiçbir şey gösterilmez (panelin hata kaydına bir satır
  yazılır) ve sonraki denetim bir gün sonra yapılır.
- Kapatmak için panelin **Yönetim** bölümünde **Panelin yeni sürümü çıkınca haber ver** kutusunun işaretini kaldırın
  (yalnızca sunucu bilgisayarında).

**Şimdi güncelle**, yalnızca tıkladığınızda sürümün ZIP dosyasını ve .sha256 dosyasını bu deponun GitHub sürümler
sayfasından indirir ve Setup.cmd'yi elle çalıştırmakla aynı şekilde kurar: yalnızca uygulama dosyaları yenilenir;
dünyalar, yedekler, ayarlar ve kısayollar korunur, Minecraft sunucusu indirilmez, güvenlik duvarına dokunulmaz. Panel
birkaç dakikalığına kapanıp kendiliğinden yeniden açılır; geri gelince sayfa yenilenir.

- Bir şey kurulmadan önce ZIP'in SHA-256 değeri .sha256 dosyasıyla (ve GitHub'ın dosya için verdiği sağlama
  değeriyle) tutmalıdır; ZIP'te yalnızca bir sürümün dosyaları olabilir (program olamaz). İki değer de aynı sürümden
  gelir: bozuk ya da değiştirilmiş bir indirmeyi yakalar, depoyu ele geçiren birinin yayımladığı bir sürümü yakalamaz.
  Uygulama kod imzalı değildir.
- Kurulum başarısız olursa ya da panel derlenemezse önceki sürüm kendiliğinden geri konur. Sonuç panelde bir kez
  gösterilir; ayrıntılar pp\logs\app-update_<zaman>.log dosyasındadır.
- Sunucu çalışırken, güncelleme, geri yükleme, bulut yüklemesi ya da internetten katılım kurulumu sürerken yapılmaz;
  sürerken sunucu başlatılamaz (kısayolla da).

## Minecraft sunucusunu güncelleme

Telefonlardaki Minecraft güncellenince sunucunun da güncellenmesi gerekebilir (telefonda sürüm uyuşmazlığı
uyarısı çıkar). Sunucu kapalıyken panelde **Sürüm** kartından tek tıkla güncellenir: önce yedek alınır,
yeni sürüm yalnızca minecraft.net'ten indirilir ve Microsoft imzası doğrulanır; dünyalar ve ayarlar korunur.

**Otomatik güncelleme** (varsayılan olarak kapalı; **Yönetim** → **Sunucuyu otomatik güncel tut**, yalnızca bu
bilgisayarda): sunucu her başlatılışında (panelden, telefondan ya da Sunucuyu Başlat kısayoluyla) önce yeni bir kararlı
sürüm olup olmadığına bakılır; varsa aynı yolla, önce yedek alınarak kurulur. Önizleme sürümleri hiçbir zaman kurulmaz;
Java sunucusunda da yeni Minecraft sürümüne hiçbir zaman otomatik geçilmez (yalnızca kurulu sürümün yeni Paper yapısı ve
Geyser açıksa Geyser/Floodgate güncellenir). Denetim ya da güncelleme başarısız olursa sunucu mevcut sürümle açılır; 24
saat içinde iki kez başarısız olan sürüm o süre dolana kadar yeniden denenmez. Denetim sürerken **Kapat** bekleyen
başlatmayı iptal eder (süren bir güncelleme güvenli biçimde tamamlanır). Bedrock güncellemesinden sonra dünya eski
sunucuyla açılamaz; geri dönmek için güncelleme öncesi alınan yedek kullanılır. Her çalışma
`app\logs\auto-update.log` dosyasına yazılır.

**Kimse bağlı değilken güncelleyip yeniden başlat** açıkken (varsayılan olarak kapalı; yalnızca otomatik güncelleme
açıkken) çalışan sunucu da açılıştan 10 dakika sonra, sonra iki saatte bir yeni kararlı sürüm olup olmadığına bakar. Varsa
ve seçilen süre (5, 10 ya da 30 dakika) boyunca kimse bağlı değilse sunucu her zamanki gibi kapanır (yedek alınır),
güncellenir ve kendiliğinden yeniden açılır; ne zaman olacağı Durum kartında görünür. Önce biri bağlanırsa iptal edilir;
**Kapat** da yeniden başlatmayı iptal eder. Planlı gece kapanışı ya da otomatik kapanma zaten 30 dakika içindeyse yapılmaz
(güncelleme bir sonraki açılışta olur); son 24 saatte başarısız olan sürüm için ve 6 saatte birden fazla yapılmaz. Yeniden
başlatmadan sonra otomatik kapanma, son oyuncunun çıktığı andan saymaya devam eder.

## Java Edition sunucusu (isteğe bağlı)

Panel, telefon ve tabletler için olan Bedrock sunucusunun yanında, bilgisayarda Minecraft: Java Edition oynayanlar
için bir **Java Edition** sunucusu ([Paper](https://papermc.io)) da çalıştırabilir. Aynı anda ikisinden yalnızca
biri çalışır; Bedrock sunucusu, dünyaları ve yedekleri olduğu gibi kalır.

1. Sunucu kapalıyken panelin üstündeki **Bedrock | Java** düğmesinden **Java**'yı seçin (bu bilgisayarda).
2. **Java sunucusunu kur (Paper)** kartı çıkar. Minecraft EULA'yı okuyup kabul edin, sunucunun kullanabileceği
   belleği seçin (10 oyuncuya kadar 4 GB yeterlidir; en fazla bilgisayar belleğinin yarısı) ve **Kur**'a basın.
   En yeni kararlı Paper yapısı `fill-data.papermc.io` adresinden, onu çalıştıran Java (Eclipse Temurin) da
   Adoptium'dan indirilir; toplam yaklaşık 100 MB. Her indirmenin SHA-256 özeti doğrulanır. Hepsi kurulum
   klasöründeki `java` klasöründe tutulur.
3. Sunucuyu her zamanki gibi **Sunucuyu Başlat** kısayoluyla ya da panelden açın. Oyuncular sunucuyu Minecraft'ta
   *Çok Oyunculu > Sunucu Ekle* bölümünden, panelde görünen adres ve **25565** bağlantı noktasıyla ekler. İlk
   açılışta dünya oluşturulduğu için açılış daha uzun sürer.
4. Windows güvenlik duvarı: Java sunucusu için kurallar yoksa panel bir uyarı gösterir. **Kuralları ekle**
   Windows'tan bir kez izin ister ve "Minecraft Server Panel" grubuna iki kural ekler: TCP 25565 yalnızca özel
   ağlarda ve yalnızca yerel ağdan izinli; ortak ve etki alanı ağlarında her şey engelli. Java sunucusu kuruluysa
   kurulumu yeniden çalıştırmak da bu kuralları ekler.

Java sunucusunda farklı olanlar:

- **Sunucu ayarları**: sunucu açıklaması (sunucu listesinde görünen), görüş ve simülasyon mesafesi, doğma noktası
  koruması, uçma ve PvP (yalnızca sunucunun ayar dosyasında varsa). Bellek miktarı **Yönetim** bölümündedir ve
  sunucu bir sonraki açılışında geçerli olur.
- **İzinli oyuncular**: adlar Java kullanıcı adlarıdır. Sunucu kapalıyken yalnızca daha önce bu sunucuya girmiş
  oyuncular eklenebilir; yeni bir oyuncuyu eklemek için sunucuyu açın. Sunucu adları Mojang hesap sunucularıyla
  doğrular (online-mode); panel bu ayarı değiştirmez, kapatılmışsa uyarı gösterir.
- **Dünyalar**: yeni dünya Normal, Düz, Büyük biyomlar ya da Yükseltilmiş olabilir. Bir dünyanın Nether ve End
  klasörleri onunla birlikte gösterilir, yedeklenir ve geri yüklenir.
- Java sunucusunda olmayanlar: dünya haritası ve 3B görünüm, internetten katılım (playit.gg), `.mcworld` içe ve
  dışa aktarma ve paketler.
- **Sürüm** kartı: aynı Minecraft sürümünün yeni Paper yapısı **Sunucuyu güncelle** ile kurulur (önce yedek
  alınır; yeni yapı açılmazsa eskisi geri konur). Yeni bir Minecraft sürümü ayrıca önerilir: geçiş dünyaları
  dönüştürür ve geri alınamaz; oyuncuların da başlatıcıda aynı sürümü seçmesi gerekir.
- Geri dönmek için sunucuyu kapatıp **Bedrock**'u seçin. Her sunucunun dünyaları, yedekleri ve ayarları ayrıdır.

### Java sunucusunda Bedrock oyuncuları (Geyser, isteğe bağlı)

Telefonlar ve tabletler (Minecraft: Bedrock Edition) da [Geyser](https://geysermc.org) ve
[Floodgate](https://geysermc.org/wiki/floodgate/) ile Java sunucusuna girebilir. Konsollar (Xbox, PlayStation,
Switch) giremez, çünkü Sunucular listesine kendi sunucularını ekleyemezler.

1. Sunucuyu kapatın. **Bedrock oyuncuları (Geyser)** kartında *Telefon ve tabletlerden girilebilsin* anahtarını
   açın (bu bilgisayarda). Panel `Geyser-Spigot.jar` ve `floodgate-spigot.jar` dosyalarını GeyserMC'nin
   resmî indirme hizmetinden (`download.geysermc.org`) indirir, SHA-256 özetlerini doğrular ve `java\plugins`
   klasörüne koyar. Geyser ayarları Bedrock bağlantı noktası **19132** ve `auth-type: floodgate` ile yazılır (var
   olan bir `config.yml` hiç değiştirilmez).
2. Sunucuyu başlatın. Telefonda: *Oyna > Sunucular > Sunucu Ekle*, adres: **bu bilgisayarın IP adresi** (panelde
   görünür), bağlantı noktası **19132**. Telefon aynı ağda olmalıdır. Bedrock oyuncuları Xbox hesaplarıyla girer;
   Java hesabı gerekmez. Java sunucusu, Bedrock sunucusu gibi **LAN Oyunları** listesinde görünmez: her oyuncu
   sunucuyu bir kez bu şekilde (ya da **Minecraft'a ekle** ile, bkz. *Telefonlardan bağlanma*) ekler, sonra
   Sunucular sekmesinden girer. İlk girişte oyun sunucuya güvenilip güvenilmeyeceğini bir kez sorar ("Trust");
   Evet deyin.
3. Windows güvenlik duvarı: **Kuralları ekle** (panel bildirimi) ve kurulum, Java sunucusunun `java.exe` dosyası
   için aynı tek izinde iki kural daha ekler: UDP ve TCP 19132 yalnızca özel ağlarda ve yalnızca yerel ağdan
   (Geyser bağlantı noktasını ikisiyle de kullanır). Java sunucusunun engelleme kuralı ortak ve etki alanı ağlarını
   kapalı tutar.

- Bedrock oyuncularının adları Floodgate önekiyle başlar (varsayılan `.`, ör. `.Ali`; boşluklar `_` olur). Oyuncu
  listelerinde **Bedrock** etiketiyle görünürler. **İzinli oyuncular** listesine eklemek için adı önekiyle yazın;
  sunucu açıkken panel Floodgate'in `fwhitelist` komutunu kullanır.
- **Geyser'i güncelle** GeyserMC'de yeni yapı olup olmadığına bakar (eski eklenti dosyaları
  `java\update\old-geyser` klasöründe kalır).
- Kapatınca iki eklenti `java\plugins-disabled` klasörüne taşınır; hiçbir şey silinmez, yeniden açınca oradan
  geri alınır (yeni yapı varsa güncellenir).
- Bedrock sunucusu da 19132 bağlantı noktasını kullanır, ama iki sunucudan aynı anda yalnızca biri çalışabilir;
  panel ve **Sunucuyu Başlat** biri açıkken ötekini başlatmaz.
- Panel Geyser'in ayar dosyasını (`java\plugins\Geyser-Spigot\config.yml`) okur ama hiç değiştirmez. Kart orada
  yazan Bedrock bağlantı noktasını gösterir ve yerel ağdaki telefonların girmesini engelleyebilecek ayarlar için
  uyarır: `127.0.0.1` olan `bedrock.address`, 19132 dışında bir `bedrock.port` (güvenlik duvarı kuralları yalnızca
  19132'ye izin verir), `nethernet` dışında bir `bedrock.transport` ve `nxs` signaling modu.

## Yedekler ve geri yükleme

- Sunucu her kapanışta ve her güncellemeden önce kendiliğinden yedeklenir. İstisna: Windows sunucu açıkken
  kapatılırsa dünya kaydedilir ama yedek alınmaz; sunucu hiç hazır olmadan kapanırsa da yedek alınmaz (eski
  yedekler korunur). Yedekler kurulum klasöründeki `bedrock\backups` klasöründedir; en yeni 10 yedek saklanır.
- Panelde **Yedekler** kartında bir yedeğin yanındaki **Geri yükle** ile bir dünyayı yedekteki haline
  döndürebilirsiniz (sunucu kapalıyken). Dünyanın o anki hali önce ayrıca yedeklenir; geri yüklenen dünya
  bir sonraki açılış için seçilir. Sunucu ayarları ve izinli oyuncular listesi yedekten geri yüklenmez.
- Yedekler kartı kurulum sürücüsündeki boş alanı gösterir. Boş alan en yeni yedeğin boyutuna göre azaldığında
  (yaklaşık üç yedek artı 1 GB'tan, en az 5 GB'tan az) panel bir uyarı gösterir; bir sonraki yedek sığmayabilecek
  kadar azaldığında (en az 1 GB) uyarı kırmızı olur. O sürücüde yer açın.
- **Yedekler** kartındaki **Dosyadan geri yükle…** (yalnızca sunucu bilgisayarında) başka bir yerde tuttuğunuz bir panel
  yedeğini geri yükler; örneğin Google Drive'dan ya da OneDrive'dan indirdiğiniz ya da USB bellekten aldığınız bir
  yedeği. `backup_<tarih>.zip` dosyasını seçin (en fazla 4 GB): panel bunun bu sunucu türünün (Bedrock ya da Java)
  olağan düzende bir yedeği olduğunu denetler, yedekler listesine asıl tarihiyle ekler ve **Geri yükle**'deki gibi hangi
  dünyanın geri yükleneceğini sorar. Hiçbir şeyin üzerine yazılmaz (aynı dosya yeniden seçilirse tanınır). Eklenen yedek
  buluta yeniden yüklenmez; her yedek gibi 10 yeni yedek alınınca silinir.

### Sunucu açıkken yedek (isteğe bağlı)

Varsayılan olarak kapalıdır. **Yönetim** bölümündeki (yalnızca sunucu bilgisayarında) **Sunucu açıkken düzenli yedek
al** ayarı sunucuyu kapatmadan 1, 2, 4 ya da 6 saatte bir yedek alır; Yedekler kartındaki **Şimdi yedek al** (yine
yalnızca sunucu bilgisayarında) hemen bir yedek alır.

- Sunucu açık kalır; dosyalar kopyalanırken dünyanın kaydı yalnızca birkaç saniye bekletilir (Bedrock: `save hold` /
  `save resume`, Java: `save-off` / `save-all flush` / `save-on`), sonra kopya arka planda düşük öncelikle sıkıştırılır.
  Oyuncular etkilenmez.
- Düzenli yedek yalnızca son yedekten beri biri oynadıysa alınır; kapanış sırasında, gece kapanışına 15 dakikadan az
  kala (o kapanış zaten yedek alır), dünya haritası çekilirken ya da kayıt konsoldan durdurulmuşken alınmaz. Kurulum
  sürücüsünde dünyanın yaklaşık iki katı artı 512 MB boş yer gerekir.
- Bu yedekler Yedekler kartında *çalışırken alındı* olarak görünür. Çökme sonrası yedeklerle birlikte bunların en yeni
  3'ü tutulur (toplam 10'un içinde); böylece kapanışta alınan yedekleri hiçbir zaman silmezler.
- Bu bilgisayarda kalırlar: yedek klasörlerine kopyalanmaz, buluta yüklenmez (sunucu kapanınca alınan yedek yine
  kopyalanır ve yüklenir). Geri yükleme bunlarla da diğer yedekler gibi çalışır.
- Bir sunucu sürümü açıkken dünya dosyalarını kilitli tutarsa panel bunu söyler ve yedek eskisi gibi kapanışta alınır.

### Yedek klasörleri (isteğe bağlı)

Varsayılan olarak yoktur. Panelin **Yönetim** bölümünde (yalnızca sunucu bilgisayarında) başka sürücülerde en fazla
beş klasör ekleyebilirsiniz; örneğin bir USB bellek (`E:\Minecraft yedekleri`) ya da OneDrive, Google Drive,
Dropbox veya iCloud klasörünüz. Sunucu her kapandığında alınan yedek bu klasörlerin her birine de kopyalanır,
doğrulanır (boyut ve SHA-256 aynı olmalı) ve her birinde en yeni 10 kopya tutulur; o klasörlerden yalnızca
`backup_<tarih>.zip` adlı dosyalar silinir.

- Klasör, kurulum klasörünün dışında, sürücü harfli tam bir yol olmalıdır; `E:\` gibi bir sürücü kökü olabilir,
  ağ yolları (`\sunucu\paylasim`) olamaz. Eklerken klasör var olmalıdır.
- **Bu bilgisayarda bulunan eşitleme klasörleri**: panel OneDrive (kişisel ve iş), Dropbox, masaüstü için Google
  Drive ve iCloud Drive klasörlerini arar ve onay kutusuyla listeler. Birini işaretlemek içindeki
  `Minecraft Server Panel` klasörünü ekler; klasör kaydedince oluşturulur. Kopyaları eşitleme uygulaması kendisi
  buluta yükler. Klasörler bilinen adlarından ve ayarlarından bulunur (Google Drive'ın sürücü adı ve "Drive'ım"
  klasörü bir tahmindir), bu yüzden işaretlemeden önce yolu kontrol edin; başka bir klasör yine elle yazılabilir.
  iCloud Drive için Windows için iCloud uygulamasını kurun; Apple, iCloud Drive için doğrudan oturum açma sunmaz.
- Her klasöre ayrı kopyalanır: sunucu kapanırken bir sürücü takılı değilse ya da klasör yoksa o kopya atlanır,
  ötekiler yine kopyalanır; sunucu normal kapanır, sunucu kaydına bir uyarı yazılır ve panel bunu **Son kapanış**
  satırında gösterir. Sürücü geri gelince sonraki yedek yine kopyalanır.
- **Yedekler** kartı her klasörü ve içindeki kopya sayısını gösterir (yalnızca bilgi). Geri yükleme her zaman
  bu bilgisayardaki yedeklerden yapılır; bir kopyadan geri yüklemek için **Dosyadan geri yükle…**'yi kullanın.
- Yalnızca sunucu kapanırken alınan yedek kopyalanır (güncelleme ya da geri yükleme öncesi alınan yedekler kopyalanmaz).
- Her sunucunun yedekleri oradaki kendi alt klasörüne, `Bedrock` ya da `Java` klasörüne kopyalanır (ilk kopyada
  oluşturulur); her birinde ayrıca en yeni 10 kopya tutulur. 3.4.2'den önce yapılmış kopyalar olduğu yerde kalır.
- 3.1'deki "ikinci yedek klasörü" listenin ilk klasörü olur.

### Bulut yedeği: Google Drive ve OneDrive (isteğe bağlı)

Varsayılan olarak kapalıdır. **Yedekler** kartında **Bulut hesapları** altında Google Drive ya da OneDrive'ın yanındaki
**Oturum aç** düğmesine basın (yalnızca sunucu bilgisayarında). Tarayıcıda Google'ın ya da Microsoft'un oturum açma
sayfası açılır; erişime izin verince sayfa oturum açıldığını söyler, kapatabilirsiniz. Bundan sonra sunucu her
kapandığında en yeni yedek arka planda o hesaba da yüklenir.

- Panelin erişebildiği yer: Google Drive'da yalnızca kendi oluşturduğu dosyalar (Drive'ım içinde
  `Minecraft Server Panel` klasörü, `drive.file` izni); OneDrive'da yalnızca kendi uygulama klasörü
  (`Uygulamalar\Minecraft Server Panel`). Öteki dosyalarınızı göremez.
- Her sunucunun yalnızca en yeni yedeği yüklenir, `Bedrock` ya da `Java` alt klasörüne; kaçırılan eski yedekler sonradan
  yüklenmez. Orada en yeni 10 yedek tutulur; yalnızca panelin yüklediği yedekler silinir.
- Yükleme ayrı, düşük öncelikli bir arka plan işleminde yapılır. Sunucu açıkken bekler, bilgisayarı uyanık tutmaz,
  sunucunun kapanmasını geciktirmez ve sonra kaldığı yerden sürer. İnternet yoksa panel daha sonra yeniden dener
  (1 dakika sonra, sonra giderek daha seyrek); **Şimdi yükle** hemen dener.
- Her hesap satırı hesabı, son yüklemeyi, ilerlemeyi ve varsa sorunu gösterir. Altındaki **Bulutta** satırı oradaki
  yedekleri sunucu başına listeler: kaç tane olduğu, her birinin zamanı, boyutu ve yüklenme zamanı (her yüklemeden sonra yeniden okunur). **Duraklat**, oturumu kapatmadan
  yüklemeyi durdurur. **Oturumu kapat** bu bilgisayardaki oturumu siler (Google'da erişimi de kaldırır); yüklenmiş
  yedekler hesabınızda kalır.
- Oturum bilgisi Windows kullanıcınıza özel olarak şifrelenmiş biçimde (Windows DPAPI)
  `%LOCALAPPDATA%\MinecraftServerPanel\cloud` klasöründe tutulur. Panelde hiçbir zaman gösterilmez, telefonlara
  gönderilmez; telefonlar yalnızca yükleme durumunu görür. Bkz. [PRIVACY.md](PRIVACY.md).
- Geri yükleme her zaman bu bilgisayardaki yedeklerden yapılır; buluttan geri yüklemek için yedeği indirip
  **Yedekler** kartındaki **Dosyadan geri yükle…**'yi kullanın.
- iCloud Drive için burada oturum açılmaz: Windows için iCloud uygulamasını kurun ve klasörünü **Yedek klasörleri**
  altında işaretleyin.
- Bir hizmet **bu sürümde ayarlanmamış** görünüyorsa o sürüm uygulama kaydı olmadan hazırlanmıştır (yayımlayanlar
  için: [docs/cloud-setup.tr.md](docs/cloud-setup.tr.md)). Yedek klasörleri her durumda çalışır.

## Oyuncu istatistikleri

**Oyuncu istatistikleri** kartı kimin ne zaman, ne kadar oynadığını gösterir: oyunculara göre bölünmüş günlük (90 günde
haftalık) oynama süresi, günün hangi saatlerinde oynandığı ve her oyuncu için seçilen süredeki süre ve oturum sayısı, en
uzun oturum, ilk ve son görülme ile tüm zamanların toplamı. Üstten dünyayı, süreyi (7, 30 ya da 90 gün) ve oyuncuyu
seçin; listede bir oyuncuya tıklamak da onu seçer.

- İstatistikler varsayılan olarak açıktır; **Yönetim** → *Oyuncu istatistiklerini topla* ile kapatılabilir (yalnızca
  sunucu bilgisayarından). Yönetim süreci her oturum için bir satır (dünya, ad, Xbox kullanıcı kimliği ya da Java UUID,
  başlangıç ve bitiş) pp\stats\sessions.jsonl dosyasına yazar (Java sunucusunda pp\java\stats). Kayıtlar siz
  **İstatistikleri sıfırla** ile silene kadar kalır (yalnızca sunucu bilgisayarından); Oyuncular kartındaki toplamlar ve
  dünyalar etkilenmez.
- Günlük kayıtlar bu sürüm kurulduğunda başlar; daha önceki oynama süreleri yalnızca tüm zamanların toplamında görünür.
  Oyuncular bağlıyken elektrik kesilirse oturumları, sunucu bir sonraki açılışta son dakikalarında kapatılır.
- **Ne kadar ilerlediler:** her oyuncu için gittiği boyutlar (ilk gidiş zamanıyla), merkeze (0, 0) en uzak mesafe, en
  derin ve en yüksek Y ile Java sunucusunda deneyim seviyesi.
- **Nerede vakit geçirdiler:** herkes ya da seçili oyuncu için, boyut başına 16 × 16 blokluk karelerde geçirilen süreyi
  gösteren ısı haritası. Bedrock sunucusunda **Dünya haritası** kartı bunu haritanın üstünde de gösterebilir (**Isı
  haritası**, oyuncu seçimiyle; gösterilen boyut için).
- İkisi de konum örneklerinden hesaplanır: oyuncular bağlıyken ve istatistikler açıkken yönetim süreci konumlarını
  varsayılan olarak saniyede bir alır (**Yönetim** → *Oyuncu konumlarını alma sıklığı*: 0,1 saniyeden 1 dakikaya kadar,
  yalnızca sunucu bilgisayarından). Aynı ayar haritadaki oyuncu noktalarının akıcı hareket etmesini de sağlar. Yalnızca
  toplu değerler (en uzak mesafe, en düşük ve en yüksek Y, kare başına saniye) saklanır, konumların izi hiçbir zaman
  tutulmaz; dosya: app\stats\progress-<dünya>.json. Değerler **yaklaşıktır**: iki örnek arasındaki hareketler görülmez.
- **Java sunucusu: başarımlar ve oyun istatistikleri.** Her oyuncu için tüm başarımlardan kaçının kazanıldığı (tek oyuncu
  seçiliyken bölümlere göre ve son kazanılanlarla) ve oyunun kendi istatistiklerinden birkaçı: oyun süresi, gidilen yol,
  ölüm, öldürülen yaratık ve kazılan blok. Bunlar dünyanın oyuncu dosyalarından okunur (oyun bunları birkaç dakikada bir
  ve oyuncu çıkınca yazar); toplam sayı kurulu sunucu dosyasından alınır ve sunucu ilk kez başlatıldıktan sonra görünür.
  Başarımlar okunur hâle getirilmiş kimlikleriyle gösterilir (*Mine stone*); tarif başarımları sayılmaz. Bedrock'ta
  başarımlar oyuncuların Xbox hesabında tutulur, sunucu bunları göremez.
- Panele giriş yapmış telefonlar da kartı görür. Oyuncu kimlikleri bilgisayardan çıkmaz.

## Dünya haritası (isteğe bağlı)

Varsayılan olarak kapalıdır. Panelin **Yönetim** bölümünde (yalnızca sunucu bilgisayarından) **Dünya haritası**
seçeneğini açın ve ne sıklıkla yenileneceğini seçin (1, 5, 15, 30 ya da 60 dakika; varsayılan 15). Ardından
**Dünya haritası** kartı seçili dünyayı üstten gösterir: sürükleyerek kaydırın, fare tekerleği, iki parmak ya da
+/− düğmeleriyle yakınlaştırın, bir oyuncuyu seçip takip edin. Noktalar bağlı oyunculardır (baktıkları yönle
birlikte). Üst Dünya, Nether ve End ayrı ayrı çizilir; Nether ya da End ziyaret edilip çizildiğinde kartta aralarında
geçiş yapılan bir liste çıkar (önce Üst Dünya gösterilir; noktalar ve ısı haritası gösterilen boyuta göredir).
Nether tavanının altı çizilir: ana kaya tavan ve altındaki ilk boşluğa kadar olan katı bloklar atlanır, böylece
harita tavanın altındaki ilk zemini gösterir. Yeterince yakınlaşınca Üst Dünya haritası 3B olur (aşağıdaki **3B
görünüm** bölümüne bakın); Nether ve End yalnızca 2B gösterilir.

- **Yalnızca panel çalışırken yenilenir** (panel penceresi açıkken ya da telefondan erişim paneli arka planda açık
  tutarken). Çizim bu bilgisayarda ayrı, düşük öncelikli bir arka plan işlemi olarak yapılır; **Şimdi yenile**
  düğmesi hemen başlatır (en fazla dakikada bir).
- **Sunucu çalışırken**, dünya dosyalarının tutarlı bir kopyası alınabilsin diye sunucunun kaydı çok kısa bir süre
  duraklatılır (save hold) ve hemen devam ettirilir (save resume; hata olsa bile her zaman). Oyun bundan
  etkilenmez. Bu duraklatma en fazla dakikada bir yapılır; sunucu açılırken, kapanırken ya da yedek alırken hiç
  yapılmaz. Sunucu sürümünüz bu sırada dünya dosyalarını kilitli tutuyorsa panel bunu yazar ve harita yalnızca
  sunucu kapalıyken yenilenir.
- **Disk alanı:** dünyanın kopyası ve harita resimleri app\minimap klasöründe tutulur ve aşağı yukarı dünyanın
  kendisi kadar yer kaplar. Bu klasör yedeklere girmez; silinirse yeniden oluşturulur, uygulama kaldırılınca
  silinir.
- Kimse oynamadıysa ve dünya dosyaları değişmediyse yenileme yapılmaz. Yalnızca son yenilemeden beri yazılan
  bölümler okunur; çizimi uzun süren bir dünyada aralık, son çizim süresinin beş katına uzatılır.
- **Renkler:** haritanın kendi renk tablosu vardır. 3B görünüm için bir doku paketi seçildiğinde (aşağıya bakın)
  harita blok renklerini bunun yerine o paketten alır ve böylece 3B görünümle uyuşur: her blok, üst yüzündeki
  dokunun ortalama rengini, 3B görünümdekiyle aynı çimen, yaprak ve su tonuyla alır. Pakette olmayan bloklar
  haritanın kendi renklerinde kalır. Renkler değişince (paket seçilince, değiştirilince ya da kaldırılınca) önceden
  çizilmiş harita arka planda, her yenilemede birkaç bölge olmak üzere yeniden çizilir; o zamana kadar eski resimler
  görünmeye devam eder. Renkler app\world3d klasöründe doku atlasının yanında tutulur; hiçbir sürüme, yedeğe ya da
  panelin başka bir yere gönderdiği hiçbir şeye girmez.
- Harita dünyayı yalnızca okur, hiçbir zaman değiştirmez.

### 3B görünüm (isteğe bağlı)

> **RESMÎ BİR MİNECRAFT ÜRÜNÜ DEĞİLDİR. MOJANG VEYA MICROSOFT TARAFINDAN ONAYLANMAMIŞTIR VE ONLARLA İLİŞKİLİ DEĞİLDİR.**
> (NOT AN OFFICIAL MINECRAFT PRODUCT. NOT APPROVED BY OR ASSOCIATED WITH MOJANG OR MICROSOFT.)

Harita ile 3B görünüm tek bir görünümdür. Uzaktan bakınca tam üstten görülen 2B haritadır. **Yeterince
yakınlaşınca (blok başına yaklaşık 3 ekran pikseli) görünen yer kendiliğinden 3B olur**: dünyanın görünen
kısımları 64 x 64 blokluk kareler hâlinde, en yakından başlayarak yüklenir ve yakınlaştıkça kamera biraz eğilir.
Yeniden uzaklaşınca yüklenmiş kareler 3B kalır, çevreleri 2B harita olarak görünür. Harita kartındaki **Burada
3B** düğmesi (ya da Üst Dünya'daki bir oyuncunun yanındaki **3B** düğmesi) haritayı oraya ortalar ve 3B olana
kadar yakınlaştırır. Sürükleyerek kaydırın, Shift ya da farenin sağ tuşuyla sürükleyerek döndürün (döndürme
düğmelerini ya da Q/E'yi basılı tutunca görünüm akıcı biçimde döner; kısa basış çeyrek tur döndürür), tekerlek, iki
parmak ya da +/− ile yakınlaştırın. **Kesit** kaydırıcısı dünyayı
bir yükseklikte keser; böylece altındaki mağaralar ve tüneller görünür. En sağ, yüzeydir. Örneğin Y = 50'de
kesince Y 50'nin üstündeki hiçbir şey hiçbir yerde gösterilmez: Y 50'deki katmanın tamamı (taş, madenler, toprak;
mağaralar boşluk olarak) tam parlaklıkta çizilir, altında kalanlar derinleştikçe koyulaşır ve görünüm kesitin en
az 32 blok altına kadar yüklenir; yüklenen kısmın bittiği yerde koyu bir taban çizilir. Kesit açıkken kareler her
yakınlık düzeyinde yüklenir ve (yüzeyi gösteren) 2B harita çizilmez: yüklenen karelerin dışı boş kalır.

- **Bellek:** bilgisayarda en fazla 32 kare (yaklaşık 600.000 blok yüzü), telefonda 12 kare (yaklaşık 160.000)
  yüklü kalır; fazlası olunca en uzun süredir kullanılmayan kareler bırakılır (geri gelince yeniden yüklenir).

- Haritayla aynı dünya kopyasını okur; yani **son harita yenilemesi kadar günceldir**. Açmak sunucunun kaydını
  hiçbir zaman duraklatmaz ve dünyayı hiçbir zaman değiştirmez.
- WebGL2 destekleyen bir tarayıcı gerekir (güncel Chrome, Edge, Firefox, Safari). Yoksa harita, 3B denetimleri
  olmadan düz 2B harita olarak kalır.
- **Dokular yalnızca oyunun kaynak paketinin sizin kendi kopyanızdan gelir.** Panel hiçbir Minecraft dokusu
  içermez ve hiçbirini indirmez. **Yönetim** bölümünde, sunucu bilgisayarından, **3B görünüm için doku paketi**
  ayarına resmî Bedrock vanilla kaynak paketinin bu bilgisayarda zaten bulunan bir klasörünü ya da .zip
  dosyasını yazabilirsiniz (örneğin kurulu oyundaki `resource_packs\vanilla` klasörü ya da Mojang'ın
  `bedrock-samples` indirmesi). Panel bundan bir kez, bu bilgisayarda app\world3d klasörüne bir doku atlası
  hazırlar ve onu yalnızca kendi panelinizde gösterir (bu bilgisayarda ve giriş yaptığınız telefonlarda). Paket
  seçilmezse bloklar haritanın düz renkleriyle çizilir. Atlas hiçbir sürüme, yedeğe ya da panelin başka bir yere
  gönderdiği hiçbir şeye girmez.
- Çizilenler: tam bloklar, basamaklar, merdivenler, bitkiler, su ve lav, kar katmanları, halılar, raylar, direk
  olarak çitler ve duvarlar, meşaleler, fenerler; kapılar, sandıklar ve yataklar basit kutular olarak. (Henüz)
  çizilmeyenler: yaratıklar ve oyuncular, tabela yazıları, birbirine bağlanan çitler, kızıltaş tozu, biyom renkleri,
  animasyon, Nether ve End.
- app\world3d klasörü uygulama kaldırılınca silinir.

## Dünya içe ve dışa aktarma (.mcworld)

- **Dışa aktarma:** panelin **Dünyalar** kartında bir dünyanın yanındaki **Dışa aktar**, dünyayı `.mcworld`
  dosyası olarak indirir (telefonda, tablette ya da bilgisayarda açınca Minecraft dünyayı içe aktarır). Dosyalar
  paketlenirken değişmesin diye yalnızca sunucu kapalıyken yapılabilir. Dosya `app\transfer` içinde hazırlanır ve
  indirildikten sonra silinir (kullanılmayan indirme bağlantısı 10 dakika sonra geçersiz olur).
- **İçe aktarma:** **Dünya içe aktar (.mcworld)** bölümünde bir `.mcworld` dosyası seçin (en fazla 1 GB). Panel önce
  dosyayı denetler: `level.dat` dosyanın en üstünde ya da tek bir klasörün içinde olan bir zip olmalıdır; güvenli
  olmayan yollar içeren dosyalar (`..`, tam yollar, sürücü harfleri, aygıt adları, aynı adlı öğeler) tümüyle
  reddedilir. Dünya her zaman `bedrock\worlds` içinde **yeni** bir klasöre açılır (dünyanın adıyla; ad doluysa `-2`,
  `-3` ...); var olan dünyaların üzerine asla yazılmaz. İçe aktarma sunucu açıkken de yapılabilir.
- **İçe aktarınca bu dünyayı seç** kutusu işaretlenirse dünya bir sonraki açılışın dünyası olur; bu yalnızca sunucu
  kapalıyken yapılabilir ve önce `bedrock\server.properties`, `server.properties.bak` olarak kopyalanır.
- İçe ve dışa aktarma, panelin diğer işlemleri gibi PIN ile giriş yapılmış bir telefondan da yapılabilir.

## Kaynak ve davranış paketleri (.mcpack / .mcaddon)

- Panelin **Kaynak ve davranış paketleri** kartında **Paket yükle**, bir `.mcpack` ya da `.mcaddon` dosyasını kurar
  (en fazla 256 MB; bir `.mcaddon` klasör ya da içinde `.mcpack` dosyası olarak birden çok paket içerebilir). Her paket
  önce denetlenir (dünyalardaki gibi güvenli yollar; `uuid`, sürüm ve kaynak ya da davranış modülleri olan okunabilir bir
  `manifest.json`); dosyadaki paketlerden biri geçersizse hiçbiri kurulmaz.
- Her paket `bedrock\resource_packs` ya da `bedrock\behavior_packs` içinde `msp_<ad>_<uuid>` adlı yeni bir klasöre
  kurulur ve `app\installed-packs.json` dosyasına kaydedilir. Seçili dünyada, dünyanın `world_resource_packs.json` /
  `world_behavior_packs.json` dosyasına eklenerek açılır (dosya yoksa oluşturulur, her değişiklikten önce `.bak` olarak
  kopyalanır, her paket bir kez yazılır). Aynı sürümle zaten kurulu bir paket yalnızca açılır; kurulu bir paketin başka
  bir sürümü ya da uuid'si sunucu klasöründe başka yoldan zaten bulunan bir paket reddedilir.
- Liste, seçilen dünya için panelden kurulan paketleri gösterir: dünya başına **Aç / Kapat** ve **Kaldır** (önce bütün
  dünyalarda kapatılır, sonra yalnızca panelin kurduğu klasör silinir). Elle eklenmiş paketler yalnızca bilgi olarak
  gösterilir ve hiç değiştirilmez.
- Paketler yalnızca sunucu kapalıyken değiştirilebilir. Oyuncular sunucuya girerken açık kaynak paketlerini otomatik
  indirir; `server.properties` içinde `texturepack-required=true` ise paketleri kabul etmeyen oyuncular giremez.

## Kaldırma

1. Sunucuyu kapatın. Panelde **Telefondan erişim** ya da **İnternetten katılım** açıksa kapatın
   (internetten katılımda **Bağlantıyı kaldır**), sonra panel penceresini kapatın. Panel arka planda yaklaşık
   10 dakika daha çalışır, sonra kendiliğinden kapanır. Beklemek istemezseniz Görev Yöneticisi'ni
   (Ctrl+Shift+Esc) açın, **Ayrıntılar** sekmesinde `ServerPanel.exe`'yi seçip **Görevi sonlandır** deyin.
2. Kurulum klasöründeki **`Uninstall.cmd`** dosyasına çift tıklayın (örneğin `C:\mcserver\Uninstall.cmd`).
   Hiçbir şeyi durdurmaz: sunucu, güncelleme, geri yükleme, internetten katılım ya da panel hâlâ çalışıyorsa
   bunu söyler ve hiçbir şeyi değiştirmez. Aksi halde neleri kaldıracağını listeler ve onay ister. Ardından
   Windows güvenlik duvarı kuralları için bir kez izin sorar; **Evet**'e tıklayın.
3. Bu kurulumun güvenlik duvarı kurallarını, masaüstü ve Başlangıç kısayollarını (adlarını değiştirmiş olsanız da
   gösterdikleri yere göre bulunur), `%LOCALAPPDATA%\MinecraftServerPanel` klasörünü (internetten katılım
   verileri ve bulut oturumları: önce Google Drive ve OneDrive oturumlarını kapatır; yüklenmiş yedekler orada
   kalır), `app` klasörünü ve `Uninstall.cmd`'nin kendisini kaldırır. Sonunda neyin kaldırıldığını ve neyin
   korunduğunu yazar.
   Windows klasörün ya da `ServerPanel.exe`'nin kullanımda olduğunu söylerse panel henüz kapanmamıştır: biraz
   bekleyin ya da Görev Yöneticisi'nden sonlandırın, sonra `app` klasöründen kalanları elle silin.

**Dünyalarınız ve yedekleriniz korunur.** `bedrock` klasörünün tamamı (Minecraft sunucusu, `bedrock\worlds`,
`bedrock\backups`) ve `java` yerinde kalır; gerekmiyorsa kurulum klasörünü sonra elle silin. Aynı klasöre
yeniden kurarsanız her şey kaldığı yerden devam eder. Dünyaları ve yedekleri de silmek için kurulum klasöründe
bir komut isteminden `Uninstall.cmd -RemoveWorlds` olarak çalıştırın: ikinci kez sorar, klasörlerin adını
verir ve yalnızca `sil` yazarsanız siler.

`Uninstall.cmd`'yi kullanamıyorsanız (örneğin `app` klasörünü zaten sildiyseniz) gerisini elle kaldırın:
kısayolları (masaüstünde ve Başlangıç klasöründe: Windows+R, `shell:startup`), `%LOCALAPPDATA%\MinecraftServerPanel`
klasörünü ve **Terminal (Yönetici)** ya da **Windows PowerShell (Yönetici)** içinden güvenlik duvarı kurallarını
silin:
```powershell
Remove-NetFirewallRule -Group 'Minecraft Server Panel'
```

## Sorun giderme

**Telefonda sunucu görünmüyor ya da bağlanamıyor**

Önce paneldeki Durum kartında **Bağlanamıyor musun? Kontrol et** düğmesine basın; aşağıdaki nedenlerin çoğunu bulur.

- Bilgisayarın ağ profili **Ortak** olabilir. *Ayarlar > Ağ ve İnternet > Wi-Fi (ya da Ethernet) > bağlı ağ >
  Ağ profili türü* bölümünden **Özel** yapın ya da paneldeki bağlantı kontrolünde **Düzelt** düğmesini kullanın.
  Kurulum da bunu sizin yerinize yapmayı önerir; o adımı atladıysanız kurulumu aynı klasörle yeniden
  çalıştırabilirsiniz.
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
Ekrandaki mesaj nedenini söyler. Çoğu durumda sorunu giderip `Setup.cmd`'yi aynı klasörle yeniden
çalıştırmak yeterlidir. Sunucu kayıtları kurulum klasöründe `app\logs` altındadır.

## Sürüm hazırlama

Geliştiriciler için. Yeni sürümü `app\VERSION` dosyasına yazın (`X.Y.Z`; panel, kurulum ve güncelleme bildirimi
hep buradan okur), değişikliği commit edin ve depo kökünde çalıştırın:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-release.ps1
```

Betik paneli bir kez geçici bir klasörde derler (kaynağın derlendiğini ve sürümün doğru olduğunu denetlemek için) ve
`dist\minecraft-server-panel-<sürüm>.zip` ile `dist\minecraft-server-panel-<sürüm>.zip.sha256` dosyalarını yazar. ZIP'te
git'te izlenen `Setup.cmd`, `setup.ps1`, `Uninstall.cmd`, README dosyaları, `LICENSE` (varsa) ve `app` klasörü
bulunur; derlenmiş panel (kurulum onu kullanıcının bilgisayarında derler), testler ve araçlar bulunmaz. Aynı commit
her zaman aynı ZIP'i verir. Commit edilmemiş değişiklik ya da izlenmeyen dosya varsa betik `-AllowDirty` verilmedikçe
çalışmaz. Commit'i `v<sürüm>` olarak etiketleyip iki dosyayı GitHub sürümüne ekleyin; paneldeki güncelleme bildirimi
bu etiketi `app\VERSION` ile karşılaştırır.

Bulut yedeği için bir Google ve bir Microsoft uygulama kaydı gerekir; bunların herkese açık istemci kimlikleri
`app\src\Cloud.cs` dosyasına yazılır. Kimlikler yoksa hizmetler "bu sürümde ayarlanmamış" görünür. Bir kerelik
adımlar [docs/cloud-setup.tr.md](docs/cloud-setup.tr.md) dosyasındadır.

## Lisans ve dış bileşenler

Bu proje [MIT Lisansı](LICENSE) ile yayımlanır (Copyright (c) 2026 Minecraft Server Panel contributors).

Aşağıdaki programların hiçbiri bu depoda ya da sürüm ZIP'inde yoktur. Her biri, yalnızca o özellik kullanıldığında,
uygulamanın sizin bilgisayarınızdaki kopyası tarafından resmî kaynağından indirilir ve kullanılmadan önce SHA-256
değeri (Bedrock sunucusu için Microsoft'un dijital imzası) kontrol edilir.

| Bileşen | Ne için | Nereden | Lisans |
|---|---|---|---|
| Minecraft Bedrock Dedicated Server | Bedrock sunucusu | minecraft.net | [Minecraft EULA](https://www.minecraft.net/eula) ve [Microsoft Gizlilik Bildirimi](https://go.microsoft.com/fwlink/?LinkId=521839): her kullanıcı kurulumda kendisi kabul eder |
| Paper | Java Edition sunucusu (isteğe bağlı) | fill-data.papermc.io | GPL-3.0; Minecraft sunucusunu çalıştırır, bunun için [Minecraft EULA](https://aka.ms/MinecraftEULA) gerekir: her kullanıcı panelde kendisi kabul eder |
| Eclipse Temurin (Java) | Paper'ı çalıştırmak | Adoptium (api.adoptium.net) | Classpath istisnalı GPLv2 |
| Geyser ve Floodgate | Java sunucusunda Bedrock oyuncuları (isteğe bağlı) | download.geysermc.org | MIT |

Ağ notları:
- Paper ilk açılışta Minecraft sunucu dosyalarını Mojang'dan indirir; Geyser de ilk açılışta aynısını yapar.
- Geyser açıkken, Bedrock oyuncularının bağlanabilmesi için bu ağın adresini herkese açık STUN sunucularına
  (Cloudflare, Google) sorar. Oraya oyun verisi gönderilmez.
- Bulut yedeği (isteğe bağlı) yalnızca Google Drive ve/veya OneDrive ile, yalnızca giriş yaptıktan sonra konuşur ve
  yalnızca kendi yüklediği dosyaları görebilir. Ayrıntılar: [PRIVACY.md](PRIVACY.md).

Bu proje Mojang Studios ya da Microsoft ile bağlantılı değildir. Minecraft, Mojang Synergies AB'nin ticari markasıdır.

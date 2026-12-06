// Sunucu Paneli arayüzü. Veriler bu bilgisayardaki SunucuPaneli.exe'den okunur.
'use strict';
(() => {
  const $ = (id) => document.getElementById(id);

  // ------------------------------------------------------------ Dil (Türkçe / English)
  // Arayüz metinleri. index.html'deki sabit metinler data-i18n (textContent), data-i18n-zengin (**kalın** işaretli metin),
  // data-i18n-placeholder / -title / -aria-label öznitelikleriyle buradan yazılır; panel.js'in kurduğu her metin t() ile
  // alınır. {ad} gibi yer tutucular t(anahtar, { ad }) ile doldurulur (değer verilmezse olduğu gibi kalır). Değer bir
  // fonksiyonsa (ör. İngilizce tekil/çoğul) parametrelerle çağrılır. Dil, panelin ayarından (/api/oturum, /api/yonetim) gelir.
  const METINLER = {
    tr: {
      'sayfa.ad': 'Sunucu Paneli',
      'ust.baslik': 'Minecraft Sunucusu',
      'ust.adres': 'Yerel ağ adresi {ipler} · bağlantı noktası {port}',
      'ust.agYok': 'Ağ bağlantısı bulunamadı',

      'genel.baglaniyor': 'Bağlanıyor…',
      'genel.baslatiliyor': 'Başlatılıyor…',
      'genel.kaydediliyor': 'Kaydediliyor…',
      'genel.gonderiliyor': 'Gönderiliyor…',
      'genel.okunuyor': 'Okunuyor…',
      'genel.kopyala': 'Kopyala',
      'genel.adresiKopyala': 'Adresi panoya kopyala',
      'genel.kaydet': 'Kaydet',
      'genel.geriAl': 'Geri al',
      'genel.kapali': 'Kapalı',
      'genel.acikKucuk': 'açık',
      'genel.kapaliKucuk': 'kapalı',
      'genel.ac': 'Aç',
      'genel.etkinlestir': 'Aç',
      'genel.kapatDugme': 'Kapat',
      'genel.iptal': 'İptal',
      'genel.iptalEdiliyor': 'İptal ediliyor…',
      'genel.vazgec': 'Vazgeç',
      'genel.evet': 'Evet',
      'genel.yenile': 'Yenile',
      'genel.yenidenDene': 'Yeniden dene',
      'genel.klasorAc': 'Klasörü aç',
      'genel.klasorAcilamadi': 'Klasör açılamadı.',
      'genel.baglantiNoktasi': 'Bağlantı noktası',
      'genel.baglantiBekleniyor': 'Bağlantı bekleniyor…',
      'genel.degisiklikYok': 'Değişiklik yok.',
      'genel.istekHatasi': 'İstek gönderilemedi; panel kapanmış olabilir.',
      'genel.kopyalandi': 'Kopyalandı: {metin}',
      'genel.kopyalanamadi': 'Kopyalanamadı. Elle yazın: {metin}',
      'genel.bilgiYok': 'Bilgi alınamadı.',

      'sure.azdan': '1 dakikadan az',
      'sure.gun': '{n} gün',
      'sure.sa': '{n} sa',
      'sure.dk': '{n} dk',
      'zaman.azOnce': 'az önce',
      'zaman.dkOnce': '{n} dk önce',
      'zaman.bugun': 'bugün {saat}',
      'zaman.dun': 'dün {saat}',

      'durum.ad.kapali': 'Kapalı',
      'durum.ad.basliyor': 'Başlıyor…',
      'durum.ad.calisiyor': 'Çalışıyor',
      'durum.ad.kapaniyor': 'Kapanıyor…',
      'durum.ad.sahipsiz': 'Yönetimsiz çalışıyor',
      'durum.ad.baglanti': 'Panel bağlantısı yok',
      'mod.survival': 'Hayatta kalma',
      'mod.creative': 'Yaratıcı',
      'mod.adventure': 'Macera',
      'zorluk.peaceful': 'Barışçıl',
      'zorluk.easy': 'Kolay',
      'zorluk.normal': 'Normal',
      'zorluk.hard': 'Zor',
      'boyut.0': 'Üst Dünya',
      'boyut.1': 'Nether',
      'boyut.2': 'End',
      'boyut.diger': 'Boyut {n}',
      'tur.kararli': 'Kararlı',
      'tur.onizleme': 'Önizleme',

      'dugme.baslat': 'Başlat',
      'dugme.kapat': 'Kapat',
      'dugme.kapatiliyor': 'Kapatılıyor…',

      'durum.baslik': 'Durum',
      'durum.adres': 'Telefonlardan bağlanma adresi',
      'durum.adresiKopyalaEtiket': 'Bağlanma adresini kopyala',
      'durum.dunya': 'Dünya',
      'durum.surum': 'Sunucu sürümü',
      'durum.kaynak': 'İşlemci · bellek',
      'durum.kaynakMetni': '%{cpu} işlemci · {ram} MB bellek',
      'durum.sonKapanis': 'Son kapanış',
      'durum.azOnceAcildi': 'az önce açıldı',
      'durum.acilali': 'açılalı {sure}',
      'durum.dunyaYukleniyor': 'dünya yükleniyor',
      'durum.kaydediliyor': 'dünya kaydediliyor, yedek alınıyor',
      'durum.uyariyaBak': 'yukarıdaki uyarıya bakın',
      'durum.guncelleniyor': 'güncelleme sürüyor',
      'durum.geriYukleniyor': 'yedek geri yükleniyor',
      'durum.baslatIcin': 'açmak için Başlat düğmesine basın',
      'durum.agYok': 'Ağ bağlantısı yok',
      'durum.port': 'bağlantı noktası {port}',
      'durum.lanAdi': ' · LAN listesinde "{ad}"',
      'durum.digerAdres': 'Bilgisayarın birden fazla ağ adresi var; telefonların bağlı olduğu Wi-Fi ağındaki adresi kullanın. Diğerleri: {ipler}',
      'durum.sonrakiAcilista': 'sonraki açılışta: {ad}',
      'durum.suAnAcik': 'şu an açık',
      'durum.yeniDunya': 'yeni; ilk açılışta oluşturulacak',
      'durum.acilincaBu': 'sunucu açılınca bu dünya açılır',
      'durum.enFazla': 'en fazla {n}',
      'durum.guncellemeVar': 'güncelleme var',
      'durum.otoKapanma': 'kimse yok · {ne} otomatik kapanır',
      'durum.birazdan': 'birazdan',
      'durum.sonra': '{sure} sonra',
      'sonKapanis.yok': 'Henüz kayıt yok',
      'sonKapanis.otomatik': 'kimse olmadığı için otomatik kapandı',
      'sonKapanis.yedek': 'yedek alındı ({mb} MB)',
      'sonKapanis.zorla': 'sunucu zorla kapatıldı',
      'sonKapanis.sorun': 'Sorun: {hatalar}',

      'serit.sahipsizYerel': 'Sunucu, yönetim süreci olmadan çalışıyor; panelden kapatılamaz. Masaüstündeki "Sunucuyu Kapat" kısayolunu çalıştırın.',
      'serit.sahipsizUzak': 'Sunucu, yönetim süreci olmadan çalışıyor; panelden kapatılamaz. Bilgisayarın masaüstündeki "Sunucuyu Kapat" kısayolunu çalıştırın.',
      'serit.guncelleme': 'Sunucu güncelleniyor. Güncelleme bitene kadar başlatılamaz.',
      'serit.bakim': 'Yedek geri yükleniyor. Bitene kadar sunucu başlatılamaz ve dünya değiştirilemez.',
      'serit.eskiOturum': 'Önceki oturum düzgün kapanmamış (örneğin bilgisayar kapandı). Güç ayarları hâlâ sunucu modunda olabilir.',
      'serit.gucDuzelt': 'Güç ayarlarını düzelt',

      'oyuncu.baslik': 'Oyuncular',
      'oyuncu.bagli': 'Şu an bağlı',
      'oyuncu.bagliOlmayan': 'Bağlı olmayanlar',
      'oyuncu.iyilestir': 'İyileştir ve doyur',
      'oyuncu.yoneticiRozet': 'yönetici',
      'oyuncu.yoneticiRozetBaslik': 'Bu oyuncu yönetici (operator)',
      'oyuncu.cikar': 'Çıkar',
      'oyuncu.cikarBaslik': '{ad} adlı oyuncuyu sunucudan çıkar',
      'oyuncu.hedefEtiket': '{ad} kimin yanına ışınlansın',
      'oyuncu.yaninaIsinla': 'Yanına ışınla',
      'oyuncu.yaninaIsinlaBaslik': '{ad} seçilen oyuncunun yanına gider',
      'oyuncu.yoneticiYap': 'Yönetici yap',
      'oyuncu.yoneticilikCikar': 'Yöneticilikten çıkar',
      'oyuncu.yoneticiOlmasin': '{ad} artık yönetici olmasın',
      'oyuncu.yoneticiOlsun': '{ad} yönetici olsun',
      'oyuncu.isinla': 'Işınla',
      'oyuncu.herkesiCagir': 'Herkesi yanına çağır',
      'oyuncu.herkesiCagirBaslik': 'Bağlı herkes {ad} adlı oyuncunun yanına ışınlanır',
      'oyuncu.oyunModu': 'Oyun modu',
      'oyuncu.saglik': 'Sağlık',
      'oyuncu.iyilestirBaslik': 'Canı ve açlığı dolar',
      'oyuncu.yetki': 'Yetki',
      'oyuncu.islemler': 'İşlemler',
      'oyuncu.yoneticiSoru': '{ad} yönetici olsun mu?',
      'oyuncu.yoneticiSoruMetin': 'Yönetici, oyunun içinden komut kullanabilir (hileler açıksa): ışınlanma, oyun modunu değiştirme, başkalarını sunucudan çıkarma gibi. Yalnızca güvendiğiniz kişileri yönetici yapın.',
      'oyuncu.baskaYok': 'başka oyuncu yok',
      'oyuncu.isinlandi': '{ad}, {hedef} adlı oyuncunun yanına ışınlandı.',
      'oyuncu.herkesSoru': 'Herkes {ad} adlı oyuncunun yanına ışınlansın mı?',
      'oyuncu.herkesSoruMetin': 'Bağlı bütün oyuncular bulundukları yerden alınıp {ad} adlı oyuncunun yanına gönderilir.',
      'oyuncu.herkesIsinlandi': 'Herkes {ad} adlı oyuncunun yanına ışınlandı.',
      'oyuncu.modunda': (p) => p.ad + ' artık ' + String(p.mod).toLocaleLowerCase('tr-TR') + ' modunda.',
      'oyuncu.iyilesti': '{ad} iyileştirildi ve doyuruldu.',
      'oyuncu.konumBekleniyor': 'konum bekleniyor…',
      'oyuncu.konumBaslik': 'Konum (X, Y, Z)',
      'oyuncu.baglanali': 'bağlanalı {sure}',
      'oyuncu.bagliKisa': 'bağlı',
      'oyuncu.bosKimse': 'Şu an kimse bağlı değil.',
      'oyuncu.bosAciliyor': 'Sunucu açılıyor…',
      'oyuncu.bosKapaniyor': 'Sunucu kapanıyor…',
      'oyuncu.bosKapali': 'Sunucu kapalı.',
      'oyuncu.sayac': '{n} / {max} bağlı',
      'oyuncu.sonGorulme': 'son görülme {zaman}',
      'oyuncu.toplam': 'toplam ',
      'oyuncu.kezBaglandi': '{n} kez bağlandı',
      'oyuncu.herkesBagli': 'Tanınan herkes şu an bağlı.',
      'oyuncu.henuzKimse': 'Henüz kimse bağlanmadı. Sunucuya bir kez giren herkes burada görünür.',
      'oyuncu.atSoru': '{ad} sunucudan çıkarılsın mı?',
      'oyuncu.atSoruMetin': 'Oyuncunun bağlantısı kesilir. İsterse hemen yeniden girebilir.',

      'komut.baslik': 'Hızlı komutlar',
      'komut.calisirken': 'Sunucu çalışırken kullanılabilir.',
      'komut.guncelleme': 'Güncelleme sürüyor.',
      'komut.zaman': 'Zaman',
      'komut.zamanSabah': 'Sabah',
      'komut.zamanOgle': 'Öğle',
      'komut.zamanAksam': 'Akşam',
      'komut.zamanGece': 'Gece',
      'komut.zamanSabahBildirim': 'Zaman: sabah',
      'komut.zamanOgleBildirim': 'Zaman: öğle',
      'komut.zamanAksamBildirim': 'Zaman: akşam',
      'komut.zamanGeceBildirim': 'Zaman: gece',
      'komut.hava': 'Hava',
      'komut.havaAcik': 'Açık',
      'komut.havaYagmur': 'Yağmur',
      'komut.havaFirtina': 'Fırtına',
      'komut.havaAcikBildirim': 'Hava açtı',
      'komut.havaYagmurBildirim': 'Yağmur başladı',
      'komut.havaFirtinaBildirim': 'Fırtına başladı',
      'komut.herkes': 'Herkes için',
      'komut.herkesHayatta': 'Hayatta kalma moduna al',
      'komut.herkesIyilestiBildirim': 'Herkes iyileştirildi ve doyuruldu',
      'komut.herkesHayattaBildirim': 'Herkes hayatta kalma modunda',
      'komut.oyuncuyaOzelNot': "Oyuncuya özel işlemler (ışınlama, oyun modu, iyileştirme) için Oyuncular bölümünde adın altındaki **İşlemler**'i açın.",

      'kural.baslik': 'Oyun kuralları',
      'kural.showCoordinates': 'Koordinatlar ekranda görünsün',
      'kural.keepInventory': 'Ölünce eşyalar kaybolmasın',
      'kural.playersSleepingPercentage': 'Geceyi geçmek için bir kişinin uyuması yetsin',
      'kural.doDayLightCycle': 'Zaman ilerlesin (kapalıysa gün hep aynı saatte kalır)',
      'kural.doWeatherCycle': 'Hava kendiliğinden değişsin',
      'kural.doMobSpawning': 'Yaratıklar doğsun',
      'kural.mobGriefing': 'Yaratıklar bloklara zarar verebilsin (Creeper patlaması vb.)',
      'kural.pvp': 'Oyuncular birbirine vurabilsin',
      'kural.doFireTick': 'Ateş yayılsın',
      'kural.tntExplodes': 'TNT patlasın',
      'kural.naturalRegeneration': 'Can kendiliğinden dolsun',
      'kural.doImmediateRespawn': 'Ölünce bekleme ekranı olmadan yeniden doğulsun',
      'kural.calisirken': 'Sunucu çalışırken görünür ve değiştirilebilir.',
      'kural.okunuyor': 'Sunucudan okunuyor…',
      'kural.okunamadi': 'Okunamadı. Yenile düğmesine basın.',
      'kural.bildirmedi': 'Sunucu oyun kurallarını bildirmedi.',
      'kural.okunamadiBildirim': 'Oyun kuralları okunamadı.',
      'kural.degisti': '{metin}: {durum}',

      'ayar.baslik': 'Sunucu ayarları',
      'ayar.sunucuAdi': 'Sunucu adı (oyundaki listede görünen)',
      'ayar.yeniMod': 'Yeni oyuncuların oyun modu',
      'ayar.zorluk': 'Zorluk',
      'ayar.enFazla': 'En fazla oyuncu',
      'ayar.hareketsiz': 'Hareketsiz kalanı çıkar (dk, 0 = hiç)',
      'ayar.gorus': 'Görüş mesafesi (5–32)',
      'ayar.simulasyon': 'Simülasyon mesafesi (4–12)',
      'ayar.yetki': 'Yeni oyuncuların yetkisi',
      'ayar.yetkiZiyaretci': 'Ziyaretçi (yalnızca gezer, blok kıramaz)',
      'ayar.yetkiUye': 'Üye (normal oyuncu)',
      'ayar.yetkiYonetici': 'Yönetici (herkes komut kullanabilir)',
      'ayar.modZorla': 'Oyun modu her girişte herkese yeniden uygulansın',
      'ayar.hileler': 'Oyun içinden komut kullanılabilsin (hileler)',
      'ayar.not': 'Zorluk ve yeni oyuncuların oyun modu hemen uygulanır. Diğerleri sunucu yeniden başlatılınca geçerli olur. Görüş mesafesini yükseltmek bilgisayarı yorar; 10 oyuncu için 10–12 iyidir.',
      'ayar.zorlukBildirim': 'Zorluk: {z}',
      'ayar.operatorSoru': 'Yeni oyuncular yönetici olsun mu?',
      'ayar.operatorMetin': 'Sunucuya ilk kez giren herkes yönetici olur. Hileler açıksa oyunun içinden komut kullanabilir, başkalarını ışınlayabilir ya da çıkarabilir.',

      'yonetim.baslik': 'Yönetim',
      'yonetim.dil': 'Dil (Language)',
      'yonetim.otoKapat': 'Kimse yokken otomatik kapat',
      'yonetim.dk30': '30 dk',
      'yonetim.dk60': '1 saat',
      'yonetim.dk90': '1,5 saat',
      'yonetim.dk120': '2 saat',
      'yonetim.dk180': '3 saat',
      'yonetim.dk240': '4 saat',
      'yonetim.otoKapatNot': 'Süre, son oyuncu çıkınca ya da sunucu açılınca başlar. Kapanırken dünya kaydedilir ve yedek alınır; tam o sırada biri girerse kapanma iptal edilir.',
      'yonetim.guc': 'Sunucu açılınca Yüksek Performans güç planına geç, kapanınca geri al',
      'yonetim.gucNot': 'Açıkken, prize takılı dizüstü bilgisayarın kapağını kapatmak da sunucuyu durdurmaz. Kapalıyken bilgisayarın güç ayarlarına hiç dokunulmaz. Sunucu çalışırken bilgisayar her iki durumda da uykuya geçmez. Değişiklik sunucunun bir sonraki açılışında geçerli olur.',
      'yonetim.hosgeldin': 'Girenlere hoş geldin mesajı',
      'yonetim.hosgeldinMetni': 'Mesaj metni (en fazla 200 karakter)',
      'yonetim.hosgeldinOrnek': 'örn. Hoş geldin {ad}!',
      'yonetim.hosgeldinNot': '**{ad}** yerine girenin adı, **{sayi}** yerine o an sunucudaki kişi sayısı yazılır. Mesajı yalnızca giren oyuncu görür.',
      'yonetim.hosgeldinBos': 'Hoş geldin mesajı boş olamaz.',
      'yonetim.ozetKapanir': 'kimse yokken {sure} sonra kapanır',
      'yonetim.ozetOtoKapali': 'otomatik kapanma kapalı',
      'yonetim.ozetHosgeldin': 'hoş geldin mesajı {durum}',
      'yonetim.kaydedilmedi': '· kaydedilmedi',

      'izin.baslik': 'İzinli oyuncular',
      'izin.anahtar': 'Yalnızca listedekiler girebilsin',
      'izin.not': 'Açıkken listede olmayan biri girmeye çalışırsa sunucu onu almaz. İnternetten katılım için bu ayarın açık olması gerekir. Ad, oyuncunun oyunda görünen Xbox adıyla (gamertag) aynı olmalı.',
      'izin.listedekiler': 'Listedekiler',
      'izin.girisYer': 'Xbox oyuncu adı (gamertag)',
      'izin.girisEtiket': 'Listeye eklenecek oyuncu adı',
      'izin.ekle': 'Ekle',
      'izin.taninan': 'Tanınan oyuncular',
      'izin.hepsiniEkle': 'Hepsini ekle',
      'izin.internetAcikken': 'İnternetten katılım açıkken kapatılamaz.',
      'izin.bakimda': 'Yedek geri yüklenirken değiştirilemez.',
      'izin.durumAcikAncak': 'Açık, ancak {hata}',
      'izin.durumKapaliHata': 'Kapalı: aynı ağdaki herkes girebilir. {hata}',
      'izin.durumKapali': 'Kapalı: aynı ağdaki herkes girebilir.',
      'izin.durumAcik': 'Açık: yalnızca listedeki {n} kişi girebilir.',
      'izin.durumBos': 'Açık ama liste boş; şu an kimse yeni giriş yapamaz.',
      'izin.sayac': '{n} kişi',
      'izin.cikar': 'Çıkar',
      'izin.cikarBaslik': '{ad} adlı oyuncuyu listeden çıkar',
      'izin.ekleBaslik': '{ad} adlı oyuncuyu listeye ekle',
      'izin.okunamadi': 'Liste okunamadı.',
      'izin.bos': 'Liste boş. Aşağıya oyuncunun adını yazıp ekleyin.',
      'izin.onayMetin': 'Listede olmayan biri girmeye çalışırsa sunucu onu almaz.',
      'izin.onayBagli': ' Şu an bağlı olanlar listeye kendiliğinden eklenir.',
      'izin.onayDisarida': (p) => ' Listede olmayan tanınan oyuncular: ' + p.adlar + (p.fazla ? ' ve ' + p.fazla + ' kişi daha' : '') +
        '. Girebilmeleri için önce onları da listeye ekleyin.',
      'izin.onaySoru': 'Yalnızca listedekiler girebilsin mi?',
      'izin.adKurali': 'Oyuncu adında yalnızca İngilizce harfler, rakamlar ve tek boşluk olabilir (en fazla 32 karakter).',
      'izin.istekGonderilemedi': '{ad}: istek gönderilemedi',
      'izin.eklenemedi': 'eklenemedi',
      'izin.eklendi': '{n} oyuncu listeye eklendi.',
      'izin.eklenemeyenler': 'Eklenemeyenler: {liste}',

      'internet.baslik': 'İnternetten katılım (playit.gg)',
      'internet.durum.kapali': 'Kapalı',
      'internet.durum.baslatiliyor': 'Başlatılıyor',
      'internet.durum.acik': 'Açık',
      'internet.durum.hata': 'Sorun var',
      'internet.not': 'Farklı ağdaki arkadaşlarınız (mobil veri, kendi evleri) da katılabilir. Ücretsiz playit.gg hizmetiyle çalışır; modeminizde ayar gerekmez. İsteğe bağlıdır; kapalıyken hiçbir şey çalışmaz.',
      'internet.kosulOkunuyor': 'İzin listesi okunuyor…',
      'internet.izinlereGit': 'İzin listesine git',
      'internet.kosulKapali': 'İzin listesi kapalı. İnternetten katılım için açık olmalı.',
      'internet.kosulOkunamadi': 'İzin listesi okunamadı (allowlist.json bozuk ya da başka bir programda açık olabilir).',
      'internet.kosulBos': 'İzin listesi açık ama boş. Önce listeye en az bir oyuncu ekleyin.',
      'internet.kosulKisi': 'İzin listesi açık: yalnızca listedeki {n} kişi girebilir.',
      'internet.kosulAcik': 'İzin listesi açık: yalnızca listedekiler girebilir.',
      'internet.aracIndirBaslik': 'playit aracını indir',
      'internet.aracHazir': 'playit aracı hazır (playitd {surum})',
      'internet.indir': 'İndir',
      'internet.aracAciklamaBas': "GitHub'dan playit'in resmî, imzalı aracı (playitd ",
      'internet.aracBoyut': '7,5 MB',
      'internet.aracAciklamaSon': ') indirilir; dosya özeti ve imzası doğrulanır.',
      'internet.indirmeIlerleme': 'playit aracının indirilme ilerlemesi',
      'internet.hesapBagla': 'playit.gg hesabına bağla',
      'internet.hesapBagli': 'playit.gg hesabına bağlı',
      'internet.bagla': 'Bağla',
      'internet.onceArac': 'Önce playit aracını indirin.',
      'internet.baglantiKaldir': 'Bağlantıyı kaldır',
      'internet.kaldiriliyor': 'Kaldırılıyor…',
      'internet.hesapAciklama': 'Ücretsiz bir playit.gg hesabı gerekir; onayı tarayıcıda siz verirsiniz.',
      'internet.talepNot': "Açılan sayfada playit.gg'ye giriş yapın (hesabınız yoksa ücretsiz oluşturun) ve bu bilgisayarı onaylayın. Bu bağlantıyı kimseyle paylaşmayın.",
      'internet.talepKopyalaEtiket': 'Hesap bağlama bağlantısını kopyala',
      'internet.talepKopyalandi': 'Bağlantı kopyalandı. Kimseyle paylaşmayın.',
      'internet.baglantiHazirlaniyor': 'Bağlantı hazırlanıyor…',
      'internet.anahtar': 'İnternetten katılım',
      'internet.aciliyor': 'Açılıyor…',
      'internet.kapatiliyor': 'Kapatılıyor…',
      'internet.yetim': 'Sunucu kapalı, ancak playit aracı hâlâ çalışıyor; internetten katılım açık kalmış olabilir.',
      'internet.kapaliSorun': 'Kapalı; playit aracıyla ilgili bir sorun bildirildi.',
      'internet.onceAdimlar': 'Önce yukarıdaki iki adımı tamamlayın.',
      'internet.yalnizcaBilgisayar': 'Kurulum yalnızca sunucu bilgisayarından yapılabilir.',
      'internet.kapaliAyniAg': 'Kapalı: yalnızca aynı ağdaki oyuncular katılabilir.',
      'internet.acikFarkliAg': 'Açık: farklı ağdaki arkadaşlarınız da katılabilir.',
      'internet.acikHazirlaniyor': 'Açık; bağlantı hazırlanıyor…',
      'internet.acikKurulamadi': 'Açık, ancak bağlantı kurulamadı.',
      'internet.acikBirazdan': 'Açık; birkaç saniye içinde başlar.',
      'internet.acikSunucuAciliyor': 'Açık; sunucu açılıyor.',
      'internet.acikSunucuKapaniyor': 'Açık; sunucu kapanıyor.',
      'internet.acikSunucuKapali': 'Açık; sunucu kapalı.',
      'internet.sunucuAdresi': 'Sunucu adresi',
      'internet.adresKopyalaEtiket': 'Sunucu adresini kopyala',
      'internet.portKopyalaEtiket': 'Bağlantı noktasını kopyala',
      'internet.adresKopyalandi': 'Sunucu adresi kopyalandı: {adres}',
      'internet.portKopyalandi': 'Bağlantı noktası kopyalandı: {port}',
      'internet.arkadasNot': 'Arkadaşlarınız: Minecraft > Oyna > Sunucular > Sunucu Ekle; bu iki bilgiyi yazsın. İzin listesinde olmayan kimse giremez.',
      'internet.sonAdres': 'Son bilinen adres: {adres} · bağlantı noktası {port}',
      'internet.tunelSite': "playit.gg'de tünel oluştur",
      'internet.yeniOzellik': 'Yeni bir özellik: ilk kez kullanırken bir arkadaşınızla mobil veriden deneyin.',
      'internet.kapatSoru': 'İnternetten katılım kapatılsın mı?',
      'internet.kapatMetin': 'İnternetten bağlanmış oyuncuların bağlantısı kesilir; aynı ağdaki (Wi-Fi) oyuncular etkilenmez.',
      'internet.kaldirSoru': 'playit.gg bağlantısı kaldırılsın mı?',
      'internet.kaldirMetin': 'Bu bilgisayarın playit.gg bağlantısı silinir ve internetten katılım kapanır. Hesabınızdaki kaydı playit.gg/account/agents sayfasından ayrıca silebilirsiniz.',

      'konsol.baslik': 'Konsol',
      'konsol.klasor': 'Kayıt klasörünü aç',
      'konsol.komutYer': 'Sunucu komutu (örn. list)',
      'konsol.komutCalisirken': 'Sunucu çalışırken komut gönderilebilir',
      'konsol.komutEtiket': 'Sunucu komutu',
      'konsol.gonder': 'Gönder',
      'konsol.mesajYer': 'Tüm oyunculara mesaj',
      'konsol.mesajBiriBaglaninca': 'Biri bağlanınca mesaj gönderilebilir',
      'konsol.mesajCalisirken': 'Sunucu çalışırken mesaj gönderilebilir',
      'konsol.mesajEtiket': 'Oyunculara mesaj',
      'konsol.mesajGonder': 'Mesaj gönder',
      'konsol.oyunculaMesaj': 'Oyunculara mesaj: ',
      'konsol.bos': 'Henüz kayıt yok. Sunucu başlatıldığında çıktısı burada görünür.',

      'dunya.baslik': 'Dünyalar',
      'dunya.yeni': 'Yeni dünya oluştur',
      'dunya.ad': 'Ad',
      'dunya.adOrnek': 'örn. Ada Macerasi',
      'dunya.tohum': 'Tohum (isteğe bağlı)',
      'dunya.tohumYer': 'Boşsa rastgele',
      'dunya.mod': 'Oyun modu',
      'dunya.olustur': 'Oluştur',
      'dunya.not': 'Dünya, sunucu bir sonraki başlatılışında oluşturulur. Eski dünyalar silinmez; listeden yeniden açabilirsiniz.',
      'dunya.guncellemeSurerken': 'Güncelleme sürerken dünya değiştirilemez.',
      'dunya.bakimda': 'Yedek geri yüklenirken dünya değiştirilemez.',
      'dunya.baglantiBekleniyor': 'Panel bağlantısı bekleniyor.',
      'dunya.onceKapat': 'Dünya değiştirmek ya da yeni dünya oluşturmak için önce sunucuyu kapatın.',
      'dunya.yeniEtiket': 'yeni',
      'dunya.ilkAcilista': 'ilk açılışta oluşturulacak',
      'dunya.tohumMetni': 'tohum {tohum}',
      'dunya.secili': 'Seçili',
      'dunya.acik': 'Açık',
      'dunya.secBaslik': 'Sunucu bir sonraki açılışta bu dünyayı açar',
      'dunya.onceSunucuyuKapat': 'Önce sunucuyu kapatın',
      'dunya.sec': 'Seç',
      'dunya.klasor': ' · klasör: {klasor}',
      'dunya.sonOynanma': ' · son oynanma ',
      'dunya.yok': 'Henüz dünya yok.',
      'dunya.secSoru': '"{ad}" seçilsin mi?',
      'dunya.secSoruMetin': 'Sunucu bir sonraki başlatılışında bu dünyayı açar. Şu anki dünya silinmez; istediğiniz zaman yeniden seçebilirsiniz.',

      'surum.baslik': 'Sürüm',
      'surum.kontrol': 'Şimdi kontrol et',
      'surum.kontrolEdiliyor': 'Kontrol ediliyor…',
      'surum.kurulu': 'Kurulu sürüm',
      'surum.enSon': 'En son sürüm',
      'surum.onizleme': 'Önizleme (Preview)',
      'surum.sonKontrol': 'Son kontrol',
      'surum.gorulen': 'Görülen sürümler',
      'surum.not': 'Telefondaki sürüm oyunun ana ekranında sağ altta yazar. Telefon sunucudan yeniyse sunucuyu güncelleyin. Preview sürümünü kullanan telefonlar bu sunucuya giremez.',
      'surum.bilinmiyor': 'bilinmiyor',
      'surum.yeniEtiket': 'yeni',
      'surum.kuruluEtiket': 'kurulu',
      'surum.henuzYapilmadi': 'henüz yapılmadı',
      'surum.guncelleniyor': 'Güncelleniyor…',
      'surum.ilerleme': 'Güncelleme ilerlemesi',
      'surum.yaridaKaldi': 'Son güncelleme yarıda kaldı. Sunucu dosyaları değişmediyse eski sürümle çalışmaya devam eder; yeniden deneyebilirsiniz.',
      'surum.yapilamadi': 'Son güncelleme yapılamadı: {mesaj}',
      'surum.bilinmeyenHata': 'bilinmeyen hata',
      'surum.guncellendi': '{eski} → {yeni} güncellendi',
      'surum.yenidenKuruldu': '{yeni} yeniden kuruldu',
      'surum.guncelleDugme': 'Sunucuyu güncelle',
      'surum.yeniCiktiBas': 'Yeni sürüm çıktı: ',
      'surum.yeniCiktiSon': '. Telefonlar güncellendiyse sunucuyu da güncelleyin.',
      'surum.yalnizcaBilgisayar': 'Güncelleme yalnızca sunucu bilgisayarındaki panelden başlatılabilir.',
      'surum.onceYedek': 'Önce otomatik yedek alınır; dünyalar ve ayarlar korunur.',
      'surum.bakimda': 'Yedek geri yüklenirken güncellenemez.',
      'surum.onceKapat': 'Güncellemek için önce sunucuyu kapatın.',
      'surum.enSonda': 'Sunucu en son sürümde.',
      'surum.enSondaSurum': 'Sunucu en son sürümde ({surum}).',
      'surum.yeniVar': 'Yeni sürüm var: {surum}',
      'surum.alinamadi': 'Sürüm bilgisi alınamadı.',
      'surum.ilkGorulme': 'ilk görülme {zaman}',
      'surum.kayitYok': 'Henüz kayıt yok.',
      'surum.soru': 'Sunucu güncellensin mi?',
      'surum.soruMetin': '{eski} sürümünden {yeni} sürümüne geçilecek. Önce yedek alınır; dünyalar ve ayarlar korunur. İndirme birkaç dakika sürebilir.',
      'surum.guncelle': 'Güncelle',

      'yedek.baslik': 'Yedekler',
      'yedek.not': 'Her kapanışta otomatik alınır; en yeni 10 yedek tutulur. **Geri yükle**, yedekteki bir dünyayı geri getirir; o dünyanın şu anki hali önce yedeklenir. Yalnızca sunucu kapalıyken yapılabilir.',
      'yedek.dunyaTek': 'dünya: {ad}',
      'yedek.dunyaSayi': '{n} dünya',
      'yedek.dunyaYok': 'dünya yok',
      'yedek.nedenDunyaYok': 'Bu yedekte dünya bulunamadı',
      'yedek.nedenSuruyor': 'Geri yükleme sürüyor',
      'yedek.nedenBaglanti': 'Panel bağlantısı bekleniyor',
      'yedek.nedenGuncelleme': 'Güncelleme sürerken geri yüklenemez',
      'yedek.oncesi': 'geri yükleme öncesi',
      'yedek.oncesiBaslik': 'Son geri yüklemeden hemen önce alınan yedek',
      'yedek.geriYukleBaslik': 'Bu yedekteki bir dünyayı geri yükle',
      'yedek.geriYukle': 'Geri yükle',
      'yedek.geriYukleniyor': 'Geri yükleniyor…',
      'yedek.yok': 'Henüz yedek yok. İlk yedek sunucu kapatılınca alınır.',
      'yedek.korunan': ' (+{n} korunan)',
      'yedek.korunanBaslik': 'Geri yüklenen yedek, sınır aşılsa da bir sonraki yedeğe kadar silinmez.',
      'yedek.soru': 'Yedekten geri yüklensin mi?',
      'yedek.soruMetin': '{tarih} tarihli yedekten seçtiğiniz dünya geri yüklenir. Önce o dünyanın şu anki hali yedeklenir; sonra dünya bu yedekteki kopyasıyla değiştirilir ve sunucu bir sonraki açılışta bu dünyayı açar. Sunucu ayarları değişmez.',
      'yedek.enEskiKorunur': ' En fazla {n} yedek tutulur; geri yüklediğiniz bu yedek en eskisi olsa da bir sonraki yedeğe kadar silinmez.',
      'yedek.enEskiSilinir': ' En fazla {n} yedek tutulduğu için yeni yedek alınırken en eski yedek silinir.',
      'yedek.secimEtiket': 'Geri yüklenecek dünya',
      'yedek.seciliOlan': '{ad} (yedek alınırken seçili olan)',
      'yedek.tamam': 'Geri yükleme tamamlandı.',
      'yedek.yapilamadi': 'Geri yükleme yapılamadı.',
      'yedek.yanitYok': 'Geri yükleme isteğine yanıt alınamadı. İşlem sürüyorsa bitince listeler yenilenir; ayrıntılar kayıt klasöründeki geri yükleme kaydında.',

      'telefon.baslik': 'Telefondan erişim',
      'telefon.anahtar': 'Bu panel telefonlardan da açılabilsin',
      'telefon.not': 'Yalnızca bu bilgisayarla aynı Wi-Fi ağındaki telefonlar girebilir; girişte PIN sorulur. İlk açışta bu bilgisayarda Windows izin penceresi çıkar, **Evet** deyin. Açıkken panel arka planda çalışmaya devam eder ve Windows açılınca kendiliğinden başlar.',
      'telefon.adresAc': 'Telefonun tarayıcısında şu adresi açın',
      'telefon.adresNot': 'Bilgisayarın birden fazla ağ adresi var (ör. VPN ya da kablolu bağlantı): telefonun bağlı olduğu Wi-Fi ağındaki adresi açın. **QR kodu** düğmesi o adresin kodunu gösterir.',
      'telefon.anaEkranNot': "Ana ekrana eklemek için iPhone'da Safari'de Paylaş → **Ana Ekrana Ekle**; Android'de Chrome menüsünde **Ana ekrana ekle**. Bağlantı şifresiz (http) olduğundan Android bunu uygulama olarak değil kısayol olarak ekler.",
      'telefon.yeniPin': 'Yeni PIN (6–10 rakam)',
      'telefon.yeniPinTekrar': 'Yeni PIN (tekrar)',
      'telefon.pinBelirle': 'PIN belirle',
      'telefon.pinDegistir': "PIN'i değiştir",
      'telefon.pinNot': 'PIN değişince telefonlardaki oturumlar kapanır. Ev ağındaki bağlantı şifrelenmez; banka kartı ya da telefon kilidi gibi önemli bir yerde kullandığınız bir şifreyi PIN yapmayın.',
      'telefon.pinVar': '· belirlendi',
      'telefon.pinYok': '· henüz belirlenmedi',
      'telefon.oturumlar': 'Telefon oturumları',
      'telefon.oturumKapat': 'Telefon oturumlarını kapat',
      'telefon.oturumKapatiliyor': 'Kapatılıyor…',
      'telefon.oturumSayisi': '{n} oturum açık',
      'telefon.oturumYok': 'Açık oturum yok',
      'telefon.aciliyor': 'Açılıyor… Bu bilgisayarda Windows izin penceresi çıkarsa Evet deyin.',
      'telefon.kapatiliyor': 'Kapatılıyor…',
      'telefon.agKapali': 'Açık, ancak panel şu an yalnızca bu bilgisayardan açılabiliyor; telefonlar bağlanamaz. Kapatıp yeniden açın.',
      'telefon.kuralYok': 'Açık, ancak Windows güvenlik duvarı izni bulunamadı; telefonlar bağlanamayabilir. Kapatıp yeniden açın.',
      'telefon.acik': 'Açık: aynı Wi-Fi ağındaki telefonlar PIN ile girebilir.',
      'telefon.kapaliPinYok': 'Kapalı. Açmak için önce bir PIN belirleyin.',
      'telefon.kapali': 'Kapalı: panel yalnızca bu bilgisayardan açılabilir.',
      'telefon.adresKopyalaEtiket': '{adres} adresini kopyala',
      'telefon.adresKopyalandi': 'Adres kopyalandı: {adres}',
      'telefon.qr': 'QR kodu',
      'telefon.qrBaslik': 'Bu adresin QR kodunu göster',
      'telefon.qrEtiket': 'QR kodu: {adres}',
      'telefon.adresYok': 'Bu bilgisayarın ağ adresi bulunamadı. Wi-Fi ağına bağlı mı?',
      'telefon.kameraOkut': 'Telefonun kamerasıyla okutun',
      'telefon.oncePin': 'Açmadan önce bir PIN belirleyin (6–10 rakam).',
      'telefon.acSoru': 'Telefondan erişim açılsın mı?',
      'telefon.acMetin': 'Aynı Wi-Fi ağındaki telefonlar bu paneli tarayıcıda açıp PIN ile girebilir.',
      'telefon.acMetinPin': ' Yazdığınız yeni PIN kaydedilir; eski PIN artık geçmez.',
      'telefon.acMetinKural': ' Bu bilgisayarda Windows izin penceresi çıkacak; "Evet" deyin (güvenlik duvarına yalnızca ev ağı için izin eklenir).',
      'telefon.acMetinSon': ' Panel bundan sonra arka planda çalışır ve Windows açılınca kendiliğinden başlar.',
      'telefon.kapatSoru': 'Telefondan erişim kapatılsın mı?',
      'telefon.kapatMetin': 'Telefonlardaki oturumlar kapanır ve panel yalnızca bu bilgisayardan açılabilir. Panel artık Windows ile birlikte başlamaz.',
      'telefon.oturumYokBildirim': 'Açık telefon oturumu yok.',
      'telefon.oturumSoru': 'Telefon oturumları kapatılsın mı?',
      'telefon.oturumMetin': 'Panele telefondan girilmiş {n} oturum kapanır. Telefonlardan yeniden girmek için PIN gerekir.',
      'telefon.oturumlariKapat': 'Oturumları kapat',
      'pin.kalip': 'PIN 6–10 rakamdan oluşmalı (yalnızca rakam).',
      'pin.ayniDegil': 'İki PIN aynı değil.',
      'pin.degistirSoru': 'PIN değiştirilsin mi?',
      'pin.degistirOturumlu': 'Telefonlardaki {n} oturum kapanır; telefonlardan yeni PIN ile yeniden girilir.',
      'pin.degistirMetin': 'Telefonlardan bundan sonra yeni PIN ile girilir.',
      'pin.degistir': 'Değiştir',

      'giris.kisa': "Bilgisayardaki panelde belirlenen PIN'i girin.",
      'giris.dugme': 'Giriş',
      'giris.unuttum': "PIN'i unuttuysanız bilgisayardaki panelde **Telefondan erişim** bölümünden yenisini belirleyin.",
      'giris.kapali': 'Telefondan erişim şu an kapalı. Bilgisayardaki panelde Telefondan erişim açılınca buradan girebilirsiniz.',
      'giris.oturum': "Oturum kapandı (süresi doldu, PIN değişti ya da bilgisayardan kapatıldı). Devam etmek için PIN'i girin.",
      'giris.baslangic': "Bu paneli telefondan kullanmak için bilgisayardaki panelde belirlenen PIN'i girin.",
      'giris.pinKalip': 'PIN 6–10 rakamdan oluşur.',
      'giris.cerezKapali': 'Tarayıcıda çerezler kapalı. Giriş için bu siteye çerez izni verin.',
      'giris.yapiliyor': 'Giriş yapılıyor…',
      'giris.cerezSaklanmadi': 'PIN doğru, ancak tarayıcı oturum çerezini saklamadı. Bu site için çerezlere izin verip yeniden deneyin.',
      'giris.cokDeneme': 'Çok fazla hatalı deneme. 10 dakika sonra yeniden deneyin.',
      'giris.erisimKapali': 'Telefondan erişim kapalı. Bilgisayardaki panelden açılabilir.',
      'giris.yapilamadi': 'Giriş yapılamadı (HTTP {kod}).',
      'giris.ulasilamadi': 'Panele ulaşılamadı. Bilgisayar açık mı, telefon aynı Wi-Fi ağında mı?',

      'kapat.soru': 'Sunucu kapatılsın mı?',
      'kapat.oyunculu': 'Bağlı {n} oyuncuya 30 saniye önceden haber verilir. Ardından dünya kaydedilir ve yedek alınır.',
      'kapat.bos': 'Dünya kaydedilir ve yedek alınır.',
      'kapat.guc': ' Bilgisayarın güç ayarları eski haline döner.',
      'kapat.komutMetin': 'Dünya kaydedilir ve yedek alınır. Bağlı oyunculara 30 saniye önceden haber verilir.',

      'alt.pencere': 'Bu pencereyi kapatmak sunucuyu kapatmaz.',
      'alt.sunucuKlasoru': 'Sunucu klasörünü aç',
      'perde.kapandi': 'Panel kapandı',
      'perde.ulasilamiyor': 'Panele ulaşılamıyor',
      'perde.yerelNot': 'Masaüstündeki **Sunucu Paneli** kısayoluyla yeniden açabilirsiniz. Minecraft sunucusu bundan etkilenmez.',
      'perde.uzakNot': 'Bilgisayar kapalı ya da uykuda olabilir, telefon aynı Wi-Fi ağında olmayabilir ya da telefondan erişim kapatılmış olabilir. Bağlantı gelince sayfa kendiliğinden düzelir.'
    },
    en: {
      'sayfa.ad': 'Server Panel',
      'ust.baslik': 'Minecraft Server',
      'ust.adres': 'Local network address {ipler} · port {port}',
      'ust.agYok': 'No network connection found',

      'genel.baglaniyor': 'Connecting…',
      'genel.baslatiliyor': 'Starting…',
      'genel.kaydediliyor': 'Saving…',
      'genel.gonderiliyor': 'Sending…',
      'genel.okunuyor': 'Loading…',
      'genel.kopyala': 'Copy',
      'genel.adresiKopyala': 'Copy the address to the clipboard',
      'genel.kaydet': 'Save',
      'genel.geriAl': 'Revert',
      'genel.kapali': 'Off',
      'genel.acikKucuk': 'on',
      'genel.kapaliKucuk': 'off',
      'genel.ac': 'Open',
      'genel.etkinlestir': 'Turn on',
      'genel.kapatDugme': 'Turn off',
      'genel.iptal': 'Cancel',
      'genel.iptalEdiliyor': 'Cancelling…',
      'genel.vazgec': 'Cancel',
      'genel.evet': 'Yes',
      'genel.yenile': 'Refresh',
      'genel.yenidenDene': 'Try again',
      'genel.klasorAc': 'Open folder',
      'genel.klasorAcilamadi': 'Could not open the folder.',
      'genel.baglantiNoktasi': 'Port',
      'genel.baglantiBekleniyor': 'Waiting for the connection…',
      'genel.degisiklikYok': 'Nothing has changed.',
      'genel.istekHatasi': 'Could not send the request; the panel may have closed.',
      'genel.kopyalandi': 'Copied: {metin}',
      'genel.kopyalanamadi': 'Could not copy. Type it in by hand: {metin}',
      'genel.bilgiYok': 'Could not get the information.',

      'sure.azdan': 'less than a minute',
      'sure.gun': (p) => (p.n === 1 ? '1 day' : p.n + ' days'),
      'sure.sa': '{n} h',
      'sure.dk': '{n} min',
      'zaman.azOnce': 'just now',
      'zaman.dkOnce': '{n} min ago',
      'zaman.bugun': 'today {saat}',
      'zaman.dun': 'yesterday {saat}',

      'durum.ad.kapali': 'Stopped',
      'durum.ad.basliyor': 'Starting…',
      'durum.ad.calisiyor': 'Running',
      'durum.ad.kapaniyor': 'Stopping…',
      'durum.ad.sahipsiz': 'Running unmanaged',
      'durum.ad.baglanti': 'No connection to the panel',
      'mod.survival': 'Survival',
      'mod.creative': 'Creative',
      'mod.adventure': 'Adventure',
      'zorluk.peaceful': 'Peaceful',
      'zorluk.easy': 'Easy',
      'zorluk.normal': 'Normal',
      'zorluk.hard': 'Hard',
      'boyut.0': 'Overworld',
      'boyut.1': 'Nether',
      'boyut.2': 'End',
      'boyut.diger': 'Dimension {n}',
      'tur.kararli': 'Stable',
      'tur.onizleme': 'Preview',

      'dugme.baslat': 'Start',
      'dugme.kapat': 'Stop',
      'dugme.kapatiliyor': 'Stopping…',

      'durum.baslik': 'Status',
      'durum.adres': 'Address for phones to join',
      'durum.adresiKopyalaEtiket': 'Copy the join address',
      'durum.dunya': 'World',
      'durum.surum': 'Server version',
      'durum.kaynak': 'CPU · memory',
      'durum.kaynakMetni': '{cpu}% CPU · {ram} MB memory',
      'durum.sonKapanis': 'Last shutdown',
      'durum.azOnceAcildi': 'just started',
      'durum.acilali': 'up for {sure}',
      'durum.dunyaYukleniyor': 'loading the world',
      'durum.kaydediliyor': 'saving the world and making a backup',
      'durum.uyariyaBak': 'see the warning above',
      'durum.guncelleniyor': 'update in progress',
      'durum.geriYukleniyor': 'restoring a backup',
      'durum.baslatIcin': 'press Start to launch it',
      'durum.agYok': 'No network connection',
      'durum.port': 'port {port}',
      'durum.lanAdi': ' · "{ad}" in the LAN list',
      'durum.digerAdres': 'This computer has more than one network address; use the one on the Wi-Fi network the phones are connected to. Others: {ipler}',
      'durum.sonrakiAcilista': 'next start: {ad}',
      'durum.suAnAcik': 'loaded now',
      'durum.yeniDunya': 'new; will be created on first start',
      'durum.acilincaBu': 'opens when the server starts',
      'durum.enFazla': 'up to {n}',
      'durum.guncellemeVar': 'update available',
      'durum.otoKapanma': 'nobody online · stops automatically {ne}',
      'durum.birazdan': 'any moment now',
      'durum.sonra': 'in {sure}',
      'sonKapanis.yok': 'Nothing recorded yet',
      'sonKapanis.otomatik': 'stopped automatically because nobody was online',
      'sonKapanis.yedek': 'backed up ({mb} MB)',
      'sonKapanis.zorla': 'the server was force-stopped',
      'sonKapanis.sorun': 'Problem: {hatalar}',

      'serit.sahipsizYerel': 'The server is running without its management process, so the panel cannot stop it. Use the desktop shortcut that stops the server.',
      'serit.sahipsizUzak': "The server is running without its management process, so the panel cannot stop it. Use the shortcut that stops the server on the computer's desktop.",
      'serit.guncelleme': 'The server is being updated. It cannot be started until the update finishes.',
      'serit.bakim': 'A backup is being restored. Until it finishes, the server cannot be started and worlds cannot be changed.',
      'serit.eskiOturum': 'The previous session did not shut down cleanly (for example, the computer turned off). The power settings may still be in server mode.',
      'serit.gucDuzelt': 'Fix power settings',

      'oyuncu.baslik': 'Players',
      'oyuncu.bagli': 'Online now',
      'oyuncu.bagliOlmayan': 'Offline',
      'oyuncu.iyilestir': 'Heal and feed',
      'oyuncu.yoneticiRozet': 'operator',
      'oyuncu.yoneticiRozetBaslik': 'This player is an operator',
      'oyuncu.cikar': 'Kick',
      'oyuncu.cikarBaslik': 'Kick {ad} from the server',
      'oyuncu.hedefEtiket': 'Player to teleport {ad} to',
      'oyuncu.yaninaIsinla': 'Teleport',
      'oyuncu.yaninaIsinlaBaslik': '{ad} goes to the selected player',
      'oyuncu.yoneticiYap': 'Make operator',
      'oyuncu.yoneticilikCikar': 'Remove operator',
      'oyuncu.yoneticiOlmasin': 'Take operator status away from {ad}',
      'oyuncu.yoneticiOlsun': 'Make {ad} an operator',
      'oyuncu.isinla': 'Teleport',
      'oyuncu.herkesiCagir': 'Bring everyone here',
      'oyuncu.herkesiCagirBaslik': 'Everyone online is teleported to {ad}',
      'oyuncu.oyunModu': 'Game mode',
      'oyuncu.saglik': 'Health',
      'oyuncu.iyilestirBaslik': 'Fills health and hunger',
      'oyuncu.yetki': 'Permissions',
      'oyuncu.islemler': 'Actions',
      'oyuncu.yoneticiSoru': 'Make {ad} an operator?',
      'oyuncu.yoneticiSoruMetin': 'Operators can use commands in the game (if cheats are on): teleporting, changing game modes, kicking other players and more. Only make people you trust operators.',
      'oyuncu.baskaYok': 'no other players',
      'oyuncu.isinlandi': '{ad} was teleported to {hedef}.',
      'oyuncu.herkesSoru': 'Teleport everyone to {ad}?',
      'oyuncu.herkesSoruMetin': 'All online players are taken from wherever they are and sent to {ad}.',
      'oyuncu.herkesIsinlandi': 'Everyone was teleported to {ad}.',
      'oyuncu.modunda': '{ad} is now in {mod} mode.',
      'oyuncu.iyilesti': '{ad} was healed and fed.',
      'oyuncu.konumBekleniyor': 'waiting for position…',
      'oyuncu.konumBaslik': 'Position (X, Y, Z)',
      'oyuncu.baglanali': 'online for {sure}',
      'oyuncu.bagliKisa': 'online',
      'oyuncu.bosKimse': 'Nobody is online right now.',
      'oyuncu.bosAciliyor': 'The server is starting…',
      'oyuncu.bosKapaniyor': 'The server is stopping…',
      'oyuncu.bosKapali': 'The server is stopped.',
      'oyuncu.sayac': '{n} / {max} online',
      'oyuncu.sonGorulme': 'last seen {zaman}',
      'oyuncu.toplam': 'total ',
      'oyuncu.kezBaglandi': (p) => (p.n === 1 ? 'joined once' : 'joined ' + p.n + ' times'),
      'oyuncu.herkesBagli': 'Everyone known is online right now.',
      'oyuncu.henuzKimse': 'Nobody has joined yet. Everyone who joins the server shows up here.',
      'oyuncu.atSoru': 'Kick {ad} from the server?',
      'oyuncu.atSoruMetin': 'The player is disconnected. They can rejoin right away if they want.',

      'komut.baslik': 'Quick commands',
      'komut.calisirken': 'Available while the server is running.',
      'komut.guncelleme': 'An update is in progress.',
      'komut.zaman': 'Time',
      'komut.zamanSabah': 'Morning',
      'komut.zamanOgle': 'Noon',
      'komut.zamanAksam': 'Evening',
      'komut.zamanGece': 'Night',
      'komut.zamanSabahBildirim': 'Time set to morning',
      'komut.zamanOgleBildirim': 'Time set to noon',
      'komut.zamanAksamBildirim': 'Time set to evening',
      'komut.zamanGeceBildirim': 'Time set to night',
      'komut.hava': 'Weather',
      'komut.havaAcik': 'Clear',
      'komut.havaYagmur': 'Rain',
      'komut.havaFirtina': 'Thunder',
      'komut.havaAcikBildirim': 'The weather cleared up',
      'komut.havaYagmurBildirim': 'It started raining',
      'komut.havaFirtinaBildirim': 'A thunderstorm started',
      'komut.herkes': 'Everyone',
      'komut.herkesHayatta': 'Switch to Survival',
      'komut.herkesIyilestiBildirim': 'Everyone was healed and fed',
      'komut.herkesHayattaBildirim': 'Everyone is now in Survival mode',
      'komut.oyuncuyaOzelNot': 'For actions on a single player (teleport, game mode, healing), open **Actions** under their name in the Players section.',

      'kural.baslik': 'Game rules',
      'kural.showCoordinates': 'Show coordinates on screen',
      'kural.keepInventory': 'Keep items after dying',
      'kural.playersSleepingPercentage': 'One sleeping player is enough to skip the night',
      'kural.doDayLightCycle': 'Time passes (when off, the time of day stays fixed)',
      'kural.doWeatherCycle': 'Weather changes on its own',
      'kural.doMobSpawning': 'Mobs spawn',
      'kural.mobGriefing': 'Mobs can damage blocks (Creeper explosions, etc.)',
      'kural.pvp': 'Players can hurt each other',
      'kural.doFireTick': 'Fire spreads',
      'kural.tntExplodes': 'TNT explodes',
      'kural.naturalRegeneration': 'Health regenerates naturally',
      'kural.doImmediateRespawn': 'Respawn right away, without the death screen',
      'kural.calisirken': 'Shown and editable while the server is running.',
      'kural.okunuyor': 'Reading from the server…',
      'kural.okunamadi': 'Could not read them. Press Refresh.',
      'kural.bildirmedi': 'The server did not report any game rules.',
      'kural.okunamadiBildirim': 'Could not read the game rules.',
      'kural.degisti': '{metin}: {durum}',

      'ayar.baslik': 'Server settings',
      'ayar.sunucuAdi': 'Server name (shown in the in-game list)',
      'ayar.yeniMod': 'Game mode for new players',
      'ayar.zorluk': 'Difficulty',
      'ayar.enFazla': 'Max players',
      'ayar.hareketsiz': 'Kick idle players after (min, 0 = never)',
      'ayar.gorus': 'View distance (5–32)',
      'ayar.simulasyon': 'Simulation distance (4–12)',
      'ayar.yetki': 'Permission level for new players',
      'ayar.yetkiZiyaretci': 'Visitor (can look around, cannot break blocks)',
      'ayar.yetkiUye': 'Member (regular player)',
      'ayar.yetkiYonetici': 'Operator (everyone can use commands)',
      'ayar.modZorla': 'Reapply the game mode to everyone each time they join',
      'ayar.hileler': 'Allow commands in the game (cheats)',
      'ayar.not': 'Difficulty and the game mode for new players apply right away. Everything else takes effect after the server restarts. A higher view distance puts more load on the computer; 10–12 works well for 10 players.',
      'ayar.zorlukBildirim': 'Difficulty: {z}',
      'ayar.operatorSoru': 'Make new players operators?',
      'ayar.operatorMetin': 'Everyone who joins the server for the first time becomes an operator. If cheats are on, they can use commands in the game and teleport or kick other players.',

      'yonetim.baslik': 'Management',
      'yonetim.dil': 'Language (Dil)',
      'yonetim.otoKapat': 'Stop automatically when nobody is online',
      'yonetim.dk30': '30 min',
      'yonetim.dk60': '1 hour',
      'yonetim.dk90': '1.5 hours',
      'yonetim.dk120': '2 hours',
      'yonetim.dk180': '3 hours',
      'yonetim.dk240': '4 hours',
      'yonetim.otoKapatNot': 'The timer starts when the last player leaves or when the server starts. On shutdown the world is saved and backed up; if someone joins at that very moment, the shutdown is cancelled.',
      'yonetim.guc': 'Switch to the High Performance power plan while the server runs, and switch back when it stops',
      'yonetim.gucNot': "When on, closing the lid of a plugged-in laptop won't stop the server either. When off, the computer's power settings are never touched. Either way, the computer won't go to sleep while the server is running. Changes apply the next time the server starts.",
      'yonetim.hosgeldin': 'Welcome message for players who join',
      'yonetim.hosgeldinMetni': 'Message text (up to 200 characters)',
      'yonetim.hosgeldinOrnek': 'e.g. Welcome, {ad}!',
      'yonetim.hosgeldinNot': "**{ad}** is replaced with the player's name and **{sayi}** with the number of players online. Only the player who joins sees the message.",
      'yonetim.hosgeldinBos': 'The welcome message cannot be empty.',
      'yonetim.ozetKapanir': 'stops after {sure} with nobody online',
      'yonetim.ozetOtoKapali': 'auto-stop off',
      'yonetim.ozetHosgeldin': 'welcome message {durum}',
      'yonetim.kaydedilmedi': '· not saved',

      'izin.baslik': 'Allowlist',
      'izin.anahtar': 'Only players on the list can join',
      'izin.not': "When on, the server turns away anyone who is not on the list. It must be on for online play. Each name must match the player's Xbox name (gamertag) as shown in the game.",
      'izin.listedekiler': 'On the list',
      'izin.girisYer': 'Xbox gamertag',
      'izin.girisEtiket': 'Name of the player to add to the list',
      'izin.ekle': 'Add',
      'izin.taninan': 'Known players',
      'izin.hepsiniEkle': 'Add all',
      'izin.internetAcikken': 'Cannot be turned off while online play is on.',
      'izin.bakimda': 'Cannot be changed while a backup is being restored.',
      'izin.durumAcikAncak': 'On, but {hata}',
      'izin.durumKapaliHata': 'Off: anyone on the same network can join. {hata}',
      'izin.durumKapali': 'Off: anyone on the same network can join.',
      'izin.durumAcik': (p) => (p.n === 1 ? 'On: only the 1 player on the list can join.' : 'On: only the ' + p.n + ' players on the list can join.'),
      'izin.durumBos': 'On, but the list is empty; nobody new can join right now.',
      'izin.sayac': (p) => (p.n === 1 ? '1 player' : p.n + ' players'),
      'izin.cikar': 'Remove',
      'izin.cikarBaslik': 'Remove {ad} from the list',
      'izin.ekleBaslik': 'Add {ad} to the list',
      'izin.okunamadi': 'Could not read the list.',
      'izin.bos': 'The list is empty. Type a player name below to add them.',
      'izin.onayMetin': 'Anyone not on the list who tries to join will be turned away.',
      'izin.onayBagli': ' Players who are online now are added to the list automatically.',
      'izin.onayDisarida': (p) => ' Known players not on the list: ' + p.adlar + (p.fazla ? ' and ' + p.fazla + ' more' : '') +
        '. Add them to the list first so they can still join.',
      'izin.onaySoru': 'Allow only players on the list?',
      'izin.adKurali': 'Player names can only contain English letters, digits and single spaces (up to 32 characters).',
      'izin.istekGonderilemedi': '{ad}: the request could not be sent',
      'izin.eklenemedi': 'could not be added',
      'izin.eklendi': (p) => (p.n === 1 ? '1 player was added to the list.' : p.n + ' players were added to the list.'),
      'izin.eklenemeyenler': 'Not added: {liste}',

      'internet.baslik': 'Online play (playit.gg)',
      'internet.durum.kapali': 'Off',
      'internet.durum.baslatiliyor': 'Starting',
      'internet.durum.acik': 'On',
      'internet.durum.hata': 'Problem',
      'internet.not': "Friends on other networks (mobile data, their own homes) can join too. It uses the free playit.gg service, so you don't need to change anything on your router. It is optional; when it is off, none of it runs.",
      'internet.kosulOkunuyor': 'Reading the allowlist…',
      'internet.izinlereGit': 'Go to the allowlist',
      'internet.kosulKapali': 'The allowlist is off. It must be on for online play.',
      'internet.kosulOkunamadi': 'Could not read the allowlist (allowlist.json may be damaged or open in another program).',
      'internet.kosulBos': 'The allowlist is on but empty. Add at least one player first.',
      'internet.kosulKisi': (p) => (p.n === 1 ? 'The allowlist is on: only the 1 player on it can join.' : 'The allowlist is on: only the ' + p.n + ' players on it can join.'),
      'internet.kosulAcik': 'The allowlist is on: only players on it can join.',
      'internet.aracIndirBaslik': 'Download the playit agent',
      'internet.aracHazir': 'playit agent ready (playitd {surum})',
      'internet.indir': 'Download',
      'internet.aracAciklamaBas': "Downloads playit's official, signed agent from GitHub (playitd ",
      'internet.aracBoyut': '7.5 MB',
      'internet.aracAciklamaSon': ') and verifies its checksum and signature.',
      'internet.indirmeIlerleme': 'playit agent download progress',
      'internet.hesapBagla': 'Link a playit.gg account',
      'internet.hesapBagli': 'Linked to a playit.gg account',
      'internet.bagla': 'Link',
      'internet.onceArac': 'Download the playit agent first.',
      'internet.baglantiKaldir': 'Unlink',
      'internet.kaldiriliyor': 'Unlinking…',
      'internet.hesapAciklama': 'Needs a free playit.gg account; you approve the link yourself in the browser.',
      'internet.talepNot': "On the page that opens, sign in to playit.gg (create a free account if you don't have one) and approve this computer. Don't share this link with anyone.",
      'internet.talepKopyalaEtiket': 'Copy the account link',
      'internet.talepKopyalandi': "Link copied. Don't share it with anyone.",
      'internet.baglantiHazirlaniyor': 'Preparing the link…',
      'internet.anahtar': 'Online play',
      'internet.aciliyor': 'Turning on…',
      'internet.kapatiliyor': 'Turning off…',
      'internet.yetim': 'The server is stopped, but the playit agent is still running; online play may have been left on.',
      'internet.kapaliSorun': 'Off; a problem with the playit agent was reported.',
      'internet.onceAdimlar': 'Complete the two steps above first.',
      'internet.yalnizcaBilgisayar': 'Setup can only be done on the server computer.',
      'internet.kapaliAyniAg': 'Off: only players on the same network can join.',
      'internet.acikFarkliAg': 'On: friends on other networks can join too.',
      'internet.acikHazirlaniyor': 'On; setting up the connection…',
      'internet.acikKurulamadi': 'On, but the connection could not be set up.',
      'internet.acikBirazdan': 'On; starts in a few seconds.',
      'internet.acikSunucuAciliyor': 'On; the server is starting.',
      'internet.acikSunucuKapaniyor': 'On; the server is stopping.',
      'internet.acikSunucuKapali': 'On; the server is stopped.',
      'internet.sunucuAdresi': 'Server address',
      'internet.adresKopyalaEtiket': 'Copy the server address',
      'internet.portKopyalaEtiket': 'Copy the port',
      'internet.adresKopyalandi': 'Server address copied: {adres}',
      'internet.portKopyalandi': 'Port copied: {port}',
      'internet.arkadasNot': 'Your friends go to Minecraft > Play > Servers > Add Server and enter these two values. Nobody who is not on the allowlist can join.',
      'internet.sonAdres': 'Last known address: {adres} · port {port}',
      'internet.tunelSite': 'Create a tunnel on playit.gg',
      'internet.yeniOzellik': 'This is a new feature: the first time, test it with a friend on mobile data.',
      'internet.kapatSoru': 'Turn off online play?',
      'internet.kapatMetin': 'Players connected over the internet are disconnected; players on the same network (Wi-Fi) are not affected.',
      'internet.kaldirSoru': 'Unlink playit.gg?',
      'internet.kaldirMetin': "This computer's playit.gg link is deleted and online play turns off. You can also remove its entry from your account at playit.gg/account/agents.",

      'konsol.baslik': 'Console',
      'konsol.klasor': 'Open log folder',
      'konsol.komutYer': 'Server command (e.g. list)',
      'konsol.komutCalisirken': 'Commands can be sent while the server is running',
      'konsol.komutEtiket': 'Server command',
      'konsol.gonder': 'Send',
      'konsol.mesajYer': 'Message to all players',
      'konsol.mesajBiriBaglaninca': 'Messages can be sent once someone joins',
      'konsol.mesajCalisirken': 'Messages can be sent while the server is running',
      'konsol.mesajEtiket': 'Message to players',
      'konsol.mesajGonder': 'Send message',
      'konsol.oyunculaMesaj': 'Message to players: ',
      'konsol.bos': 'No log yet. The server output appears here once it starts.',

      'dunya.baslik': 'Worlds',
      'dunya.yeni': 'Create a new world',
      'dunya.ad': 'Name',
      'dunya.adOrnek': 'e.g. Island Adventure',
      'dunya.tohum': 'Seed (optional)',
      'dunya.tohumYer': 'Random if empty',
      'dunya.mod': 'Game mode',
      'dunya.olustur': 'Create',
      'dunya.not': 'The world is created the next time the server starts. Old worlds are kept; you can pick them again from the list.',
      'dunya.guncellemeSurerken': 'Worlds cannot be changed during an update.',
      'dunya.bakimda': 'Worlds cannot be changed while a backup is being restored.',
      'dunya.baglantiBekleniyor': 'Waiting for the panel connection.',
      'dunya.onceKapat': 'Stop the server first to switch worlds or create a new one.',
      'dunya.yeniEtiket': 'new',
      'dunya.ilkAcilista': 'will be created on first start',
      'dunya.tohumMetni': 'seed {tohum}',
      'dunya.secili': 'Selected',
      'dunya.acik': 'Loaded',
      'dunya.secBaslik': 'The server opens this world the next time it starts',
      'dunya.onceSunucuyuKapat': 'Stop the server first',
      'dunya.sec': 'Select',
      'dunya.klasor': ' · folder: {klasor}',
      'dunya.sonOynanma': ' · last played ',
      'dunya.yok': 'No worlds yet.',
      'dunya.secSoru': 'Select "{ad}"?',
      'dunya.secSoruMetin': 'The server opens this world the next time it starts. The current world is not deleted; you can select it again at any time.',

      'surum.baslik': 'Version',
      'surum.kontrol': 'Check now',
      'surum.kontrolEdiliyor': 'Checking…',
      'surum.kurulu': 'Installed version',
      'surum.enSon': 'Latest version',
      'surum.onizleme': 'Preview',
      'surum.sonKontrol': 'Last checked',
      'surum.gorulen': 'Versions seen',
      'surum.not': "The phone's game version is shown at the bottom right of the Minecraft title screen. If the phones are newer than the server, update the server. Phones running a Preview build cannot join this server.",
      'surum.bilinmiyor': 'unknown',
      'surum.yeniEtiket': 'new',
      'surum.kuruluEtiket': 'installed',
      'surum.henuzYapilmadi': 'not yet',
      'surum.guncelleniyor': 'Updating…',
      'surum.ilerleme': 'Update progress',
      'surum.yaridaKaldi': 'The last update was interrupted. If the server files did not change, the server keeps running on the old version; you can try again.',
      'surum.yapilamadi': 'The last update failed: {mesaj}',
      'surum.bilinmeyenHata': 'unknown error',
      'surum.guncellendi': 'Updated {eski} → {yeni}',
      'surum.yenidenKuruldu': '{yeni} reinstalled',
      'surum.guncelleDugme': 'Update server',
      'surum.yeniCiktiBas': 'A new version is out: ',
      'surum.yeniCiktiSon': '. If the phones have updated, update the server too.',
      'surum.yalnizcaBilgisayar': 'Updates can only be started from the panel on the server computer.',
      'surum.onceYedek': 'A backup is made first; worlds and settings are kept.',
      'surum.bakimda': 'Cannot update while a backup is being restored.',
      'surum.onceKapat': 'Stop the server first to update.',
      'surum.enSonda': 'The server is up to date.',
      'surum.enSondaSurum': 'The server is up to date ({surum}).',
      'surum.yeniVar': 'New version available: {surum}',
      'surum.alinamadi': 'Could not get the version information.',
      'surum.ilkGorulme': 'first seen {zaman}',
      'surum.kayitYok': 'Nothing recorded yet.',
      'surum.soru': 'Update the server?',
      'surum.soruMetin': 'The server will move from version {eski} to {yeni}. A backup is made first; worlds and settings are kept. The download may take a few minutes.',
      'surum.guncelle': 'Update',

      'yedek.baslik': 'Backups',
      'yedek.not': "A backup is made automatically every time the server stops; the 10 newest are kept. **Restore** brings back a world from a backup; that world's current state is backed up first. Only possible while the server is stopped.",
      'yedek.dunyaTek': 'world: {ad}',
      'yedek.dunyaSayi': '{n} worlds',
      'yedek.dunyaYok': 'no worlds',
      'yedek.nedenDunyaYok': 'No world found in this backup',
      'yedek.nedenSuruyor': 'A restore is in progress',
      'yedek.nedenBaglanti': 'Waiting for the panel connection',
      'yedek.nedenGuncelleme': 'Cannot restore during an update',
      'yedek.oncesi': 'before restore',
      'yedek.oncesiBaslik': 'Backup made right before the last restore',
      'yedek.geriYukleBaslik': 'Restore a world from this backup',
      'yedek.geriYukle': 'Restore',
      'yedek.geriYukleniyor': 'Restoring…',
      'yedek.yok': 'No backups yet. The first one is made when the server stops.',
      'yedek.korunan': ' (+{n} kept)',
      'yedek.korunanBaslik': 'The restored backup is kept until the next backup, even past the limit.',
      'yedek.soru': 'Restore from backup?',
      'yedek.soruMetin': "The world you choose is restored from the backup of {tarih}. That world's current state is backed up first; then it is replaced with the copy from this backup, and the server opens it the next time it starts. Server settings do not change.",
      'yedek.enEskiKorunur': ' Up to {n} backups are kept; this backup is the oldest, but it will not be deleted before the next backup.',
      'yedek.enEskiSilinir': ' Since only {n} backups are kept, the oldest one is deleted when the new backup is made.',
      'yedek.secimEtiket': 'World to restore',
      'yedek.seciliOlan': '{ad} (selected when the backup was made)',
      'yedek.tamam': 'Restore complete.',
      'yedek.yapilamadi': 'The restore failed.',
      'yedek.yanitYok': 'No response to the restore request. If it is still running, the lists refresh when it finishes; details are in the restore log in the log folder.',

      'telefon.baslik': 'Phone access',
      'telefon.anahtar': 'Allow opening this panel from phones',
      'telefon.not': 'Only phones on the same Wi-Fi network as this computer can sign in, and they are asked for the PIN. The first time, Windows shows a permission prompt on this computer; choose **Yes**. While on, the panel keeps running in the background and starts automatically with Windows.',
      'telefon.adresAc': "Open this address in the phone's browser",
      'telefon.adresNot': 'This computer has more than one network address (e.g. a VPN or a wired connection): open the address on the Wi-Fi network the phone is connected to. The **QR code** button shows the code for that address.',
      'telefon.anaEkranNot': 'To add it to the home screen: on iPhone, in Safari tap Share → **Add to Home Screen**; on Android, open the Chrome menu and tap **Add to Home screen**. Because the connection is not encrypted (http), Android adds it as a shortcut rather than an app.',
      'telefon.yeniPin': 'New PIN (6–10 digits)',
      'telefon.yeniPinTekrar': 'New PIN (again)',
      'telefon.pinBelirle': 'Set PIN',
      'telefon.pinDegistir': 'Change PIN',
      'telefon.pinNot': 'Changing the PIN signs out the phones. Traffic on your home network is not encrypted; do not use a code you use for something important, like a bank card or phone lock, as the PIN.',
      'telefon.pinVar': '· set',
      'telefon.pinYok': '· not set yet',
      'telefon.oturumlar': 'Phone sessions',
      'telefon.oturumKapat': 'Sign out phones',
      'telefon.oturumKapatiliyor': 'Signing out…',
      'telefon.oturumSayisi': (p) => (p.n === 1 ? '1 session open' : p.n + ' sessions open'),
      'telefon.oturumYok': 'No open sessions',
      'telefon.aciliyor': 'Turning on… If Windows shows a permission prompt on this computer, choose Yes.',
      'telefon.kapatiliyor': 'Turning off…',
      'telefon.agKapali': 'On, but right now the panel can only be opened on this computer, so phones cannot connect. Turn it off and on again.',
      'telefon.kuralYok': 'On, but the Windows Firewall permission is missing; phones may not be able to connect. Turn it off and on again.',
      'telefon.acik': 'On: phones on the same Wi-Fi network can sign in with the PIN.',
      'telefon.kapaliPinYok': 'Off. Set a PIN first to turn it on.',
      'telefon.kapali': 'Off: the panel can only be opened on this computer.',
      'telefon.adresKopyalaEtiket': 'Copy {adres}',
      'telefon.adresKopyalandi': 'Address copied: {adres}',
      'telefon.qr': 'QR code',
      'telefon.qrBaslik': 'Show the QR code for this address',
      'telefon.qrEtiket': 'QR code: {adres}',
      'telefon.adresYok': "Could not find this computer's network address. Is it connected to Wi-Fi?",
      'telefon.kameraOkut': "Scan it with the phone's camera",
      'telefon.oncePin': 'Set a PIN (6–10 digits) before turning it on.',
      'telefon.acSoru': 'Turn on phone access?',
      'telefon.acMetin': 'Phones on the same Wi-Fi network can open this panel in a browser and sign in with the PIN.',
      'telefon.acMetinPin': ' The new PIN you typed is saved; the old PIN stops working.',
      'telefon.acMetinKural': ' Windows will show a permission prompt on this computer; choose "Yes" (the firewall permission covers your home network only).',
      'telefon.acMetinSon': ' From then on, the panel runs in the background and starts automatically with Windows.',
      'telefon.kapatSoru': 'Turn off phone access?',
      'telefon.kapatMetin': 'Phones are signed out and the panel can only be opened on this computer. The panel no longer starts with Windows.',
      'telefon.oturumYokBildirim': 'No phone sessions are open.',
      'telefon.oturumSoru': 'Sign out all phones?',
      'telefon.oturumMetin': (p) => (p.n === 1 ? 'The 1 phone session' : 'The ' + p.n + ' phone sessions') +
        ' signed in to the panel will be closed. Phones need the PIN to sign in again.',
      'telefon.oturumlariKapat': 'Sign out',
      'pin.kalip': 'The PIN must be 6–10 digits (numbers only).',
      'pin.ayniDegil': 'The two PINs do not match.',
      'pin.degistirSoru': 'Change the PIN?',
      'pin.degistirOturumlu': (p) => (p.n === 1 ? '1 phone session will be closed' : p.n + ' phone sessions will be closed') +
        '; phones sign in again with the new PIN.',
      'pin.degistirMetin': 'From now on, phones sign in with the new PIN.',
      'pin.degistir': 'Change',

      'giris.kisa': 'Enter the PIN set in the panel on the computer.',
      'giris.dugme': 'Sign in',
      'giris.unuttum': 'Forgot the PIN? Set a new one under **Phone access** in the panel on the computer.',
      'giris.kapali': 'Phone access is currently off. You can sign in here once Phone access is turned on in the panel on the computer.',
      'giris.oturum': 'Your session has ended (it expired, the PIN changed, or it was signed out from the computer). Enter the PIN to continue.',
      'giris.baslangic': 'To use this panel from your phone, enter the PIN set in the panel on the computer.',
      'giris.pinKalip': 'The PIN is 6–10 digits.',
      'giris.cerezKapali': 'Cookies are turned off in this browser. Allow cookies for this site to sign in.',
      'giris.yapiliyor': 'Signing in…',
      'giris.cerezSaklanmadi': "The PIN is correct, but the browser didn't keep the session cookie. Allow cookies for this site and try again.",
      'giris.cokDeneme': 'Too many wrong attempts. Try again in 10 minutes.',
      'giris.erisimKapali': 'Phone access is off. It can be turned on in the panel on the computer.',
      'giris.yapilamadi': 'Could not sign in (HTTP {kod}).',
      'giris.ulasilamadi': 'Could not reach the panel. Is the computer on, and is the phone on the same Wi-Fi network?',

      'kapat.soru': 'Stop the server?',
      'kapat.oyunculu': (p) => (p.n === 1 ? 'The player online gets' : 'The ' + p.n + ' players online get') +
        ' a 30-second warning. Then the world is saved and backed up.',
      'kapat.bos': 'The world is saved and backed up.',
      'kapat.guc': " The computer's power settings are switched back.",
      'kapat.komutMetin': 'The world is saved and backed up. Players online get a 30-second warning.',

      'alt.pencere': 'Closing this window does not stop the server.',
      'alt.sunucuKlasoru': 'Open server folder',
      'perde.kapandi': 'The panel has closed',
      'perde.ulasilamiyor': 'Cannot reach the panel',
      'perde.yerelNot': 'You can reopen it with the panel shortcut on the desktop. The Minecraft server is not affected.',
      'perde.uzakNot': 'The computer may be off or asleep, the phone may not be on the same Wi-Fi network, or phone access may have been turned off. The page recovers by itself once the connection is back.'
    }
  };

  let dil = 'tr';

  function t(anahtar, p) {
    let v = METINLER[dil][anahtar];
    if (v === undefined) v = METINLER.tr[anahtar];
    if (v === undefined) return anahtar;
    if (typeof v === 'function') return v(p || {});
    return p ? v.replace(/\{(\w+)\}/g, (m, k) => (p[k] === undefined ? m : String(p[k]))) : v;
  }

  // Tarih ve sayı biçimleri dile göre. İngilizcede tarayıcının İngilizce bölge ayarı (ör. en-GB) varsa o kullanılır.
  function yerelAd() {
    if (dil === 'tr') return 'tr-TR';
    const l = (navigator.languages || [navigator.language]).find((x) => /^en(-|$)/i.test(String(x || '')));
    return l || 'en-US';
  }

  const durumAdi = (d) => (METINLER.tr['durum.ad.' + d] === undefined ? d : t('durum.ad.' + d));
  const modAdi = (m) => (['survival', 'creative', 'adventure'].includes(m) ? t('mod.' + m) : m);
  const zorlukAdi = (z) => (['peaceful', 'easy', 'normal', 'hard'].includes(z) ? t('zorluk.' + z) : z);
  const turAdi = (x) => (x === 'kararli' || x === 'onizleme' ? t('tur.' + x) : x);

  const hal = {
    durum: null,      // /api/durum
    gecmis: [],       // /api/oyuncular
    dunyalar: null,   // /api/dunyalar
    surum: null,      // /api/surum
    yedekler: null,   // /api/yedekler
    kopuk: 0,         // art arda yanıtsız kalan durum isteği
    eskiOturum: 0,
    mesgul: new Set(),
    log: { dosya: '', konum: -1, bos: false },
    komutlar: [],
    komutSira: -1,
    ayarlar: null,         // /api/ayarlar
    ayarKirli: false,      // ayar formunda kaydedilmemiş değişiklik var
    kurallar: null,        // /api/kurallar (sunucudan okunan oyun kuralları)
    kuralYukleniyor: false,
    yonetim: null,         // /api/yonetim (panelin kendi ayarları: otomatik kapanma, hoş geldin mesajı)
    yonetimKirli: false,   // yönetim formunda kaydedilmemiş değişiklik var
    girisNeden: null,      // giriş ekranı açıksa nedeni (dil değişince açıklama yeniden yazılır)
    izinler: null,         // /api/izinler (izin listesi)
    izinHata: false,       // izin listesi okunamadı
    geriYuklenen: null,    // geri yüklenmekte olan yedeğin dosya adı
    guvenlikYedegi: null,  // son geri yüklemeden önce alınan güvenlik yedeğinin dosya adı
    yerel: null,           // sayfa sunucu bilgisayarında mı açık (/api/oturum); telefonda false
    girisGerekli: false,   // giriş (PIN) ekranı gösteriliyor; istekler durur
    telefon: null,         // /api/telefon (telefondan erişim ayarı; yalnızca yerel)
    telefonHata: false,    // telefondan erişim bilgisi okunamadı
    telefonDesteksiz: false, // panel bu özelliği bilmiyor (eski sürüm): kart gizlenir
    telefonIslem: null,    // sürmekte olan telefon işlemi: 'ac', 'kapat', 'pin', 'oturum'
    telefonQr: null,       // QR kodu gösterilen telefon adresi (birden fazla adres varsa kullanıcı seçer)
    internet: null,        // /api/internet (internetten katılım: araç, hesap, kurulum ilerlemesi)
    tunel: null,           // en son gelen tünel durumu (/api/durum'daki internet ya da /api/internet'teki tunel)
    internetHata: false,   // internetten katılım bilgisi okunamadı
    internetDesteksiz: false, // panel bu özelliği bilmiyor (eski sürüm): kart gizlenir
    internetYokla: false,  // desteksiz sayılan panel yeniden bağlandı (yeni sürüm olabilir): bir kez sorulur
    internetIslem: null,   // sürmekte olan istek: 'kur', 'bagla', 'iptal', 'sifirla', 'ac', 'kapat', 'yeniden'
    internetIzlenen: null, // sonucu bildirilecek kurulum işlemi: { islem, imza, bas, goruldu }
    internetIptal: false   // sürmekte olan kurulum işlemi için iptal istendi
  };

  // Gösterilen oyun kuralları. Sunucunun bildirmediği kural listede görünmez.
  // Metin: t('kural.' + ad).
  const KURALLAR = [
    { ad: 'showCoordinates' },
    { ad: 'keepInventory' },
    { ad: 'playersSleepingPercentage', acik: '1', kapali: '100', acikMi: (v) => Number(v) <= 1 },
    { ad: 'doDayLightCycle' },
    { ad: 'doWeatherCycle' },
    { ad: 'doMobSpawning' },
    { ad: 'mobGriefing' },
    { ad: 'pvp' },
    { ad: 'doFireTick' },
    { ad: 'tntExplodes' },
    { ad: 'naturalRegeneration' },
    { ad: 'doImmediateRespawn' }
  ];
  const kuralMetni = (r) => t('kural.' + r.ad);
  const AYAR_ALANLARI = ['server-name', 'gamemode', 'difficulty', 'max-players', 'player-idle-timeout',
    'view-distance', 'tick-distance', 'default-player-permission-level', 'force-gamemode', 'allow-cheats'];

  // ------------------------------------------------------------ Yardımcılar

  function el(etiket, oz, ...cocuklar) {
    const e = document.createElement(etiket);
    if (oz) {
      for (const [k, v] of Object.entries(oz)) {
        if (v == null || v === false) continue;
        if (k === 'class') e.className = v;
        else if (k === 'onclick') e.addEventListener('click', v);
        else e.setAttribute(k, v === true ? '' : String(v));
      }
    }
    for (const c of cocuklar.flat()) {
      if (c == null || c === false) continue;
      e.append(c instanceof Node ? c : String(c));
    }
    return e;
  }

  // Biçimler dil değişince (bicimleriKur) yeniden kurulur.
  let sayiBicim, saatBicim, gunBicim, yilBicim, tamBicim;
  function bicimleriKur() {
    const y = yerelAd();
    sayiBicim = new Intl.NumberFormat(y, { maximumFractionDigits: 1 });
    saatBicim = new Intl.DateTimeFormat(y, { hour: '2-digit', minute: '2-digit' });
    gunBicim = new Intl.DateTimeFormat(y, { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
    yilBicim = new Intl.DateTimeFormat(y, { day: 'numeric', month: 'short', year: 'numeric' });
    tamBicim = new Intl.DateTimeFormat(y, { dateStyle: 'long', timeStyle: 'short' });
  }
  bicimleriKur();

  const sayi = (n) => (n == null || isNaN(n) ? '—' : sayiBicim.format(n));

  function boyutMetni(bayt, mb) {
    if (bayt == null || isNaN(bayt)) return sayi(mb) + ' MB';
    if (bayt < 1048576) return Math.max(1, Math.round(bayt / 1024)) + ' KB';
    if (bayt < 1073741824) return sayi(bayt / 1048576) + ' MB';
    return sayi(bayt / 1073741824) + ' GB';
  }
  const dizi = (x) => (Array.isArray(x) ? x : x == null ? [] : [x]);

  function tarih(s) {
    if (!s) return null;
    const d = new Date(s);
    return isNaN(d.getTime()) ? null : d;
  }

  function sure(dakika) {
    dakika = Math.max(0, Math.round(Number(dakika) || 0));
    if (dakika < 1) return t('sure.azdan');
    const gun = Math.floor(dakika / 1440);
    const saat = Math.floor((dakika % 1440) / 60);
    const dk = dakika % 60;
    if (gun) return t('sure.gun', { n: gun }) + (saat ? ' ' + t('sure.sa', { n: saat }) : '');
    if (saat) return t('sure.sa', { n: saat }) + (dk ? ' ' + t('sure.dk', { n: dk }) : '');
    return t('sure.dk', { n: dk });
  }

  function goreli(s) {
    const d = tarih(s);
    if (!d) return '—';
    const dk = (Date.now() - d.getTime()) / 60000;
    if (dk < 1) return t('zaman.azOnce');
    if (dk < 60) return t('zaman.dkOnce', { n: Math.floor(dk) });
    const bugun = new Date();
    bugun.setHours(0, 0, 0, 0);
    if (d >= bugun) return t('zaman.bugun', { saat: saatBicim.format(d) });
    const dun = new Date(bugun);
    dun.setDate(dun.getDate() - 1);
    if (d >= dun) return t('zaman.dun', { saat: saatBicim.format(d) });
    if (dk < 300 * 1440) return gunBicim.format(d);
    return yilBicim.format(d);
  }

  function tamTarih(s) {
    const d = tarih(s);
    return d ? tamBicim.format(d) : null;
  }

  function yakin(s, saat) {
    const d = tarih(s);
    return !!d && Date.now() - d.getTime() < (saat || 24) * 3600000;
  }

  function ayarMetni(mod, zorluk) {
    return [modAdi(mod), zorlukAdi(zorluk)].filter(Boolean).join(' · ');
  }

  function renkSinifi(ad) {
    let h = 0;
    for (const c of String(ad)) h = (h * 31 + c.codePointAt(0)) >>> 0;
    return 'renk' + (h % 8);
  }

  function avatar(ad, cevrimdisi) {
    const ilk = Array.from(String(ad || '?').trim())[0] || '?';
    return el('div', { class: 'avatar ' + renkSinifi(ad) + (cevrimdisi ? ' cevrimdisi' : ''), 'aria-hidden': 'true' },
      ilk.toLocaleUpperCase(yerelAd()));
  }

  // ------------------------------------------------------------ Panel ile iletişim

  function httpHatasi(r) {
    const e = new Error('HTTP ' + r.status);
    e.kod = r.status;
    // Telefondaki oturum geçersiz (süresi doldu, PIN değişti, oturumlar kapatıldı): giriş ekranı açılır.
    if (r.status === 401) {
      e.girisGerekli = true;
      girisGoster(hal.durum ? 'oturum' : 'baslangic');
    }
    return e;
  }

  async function al(yol) {
    const r = await fetch(yol, { cache: 'no-store' });
    if (!r.ok) throw httpHatasi(r);
    return r.json();
  }

  async function gonder(yol, govde) {
    const r = await fetch(yol, {
      method: 'POST',
      cache: 'no-store',
      headers: { 'X-Panel': '1', 'Content-Type': 'application/json' },
      body: JSON.stringify(govde || {})
    });
    if (r.status === 401) throw httpHatasi(r);
    let veri = null;
    try { veri = await r.json(); } catch (e) { /* JSON olmayan yanıt */ }
    if (!veri) throw httpHatasi(r);
    return veri;
  }

  // İsteği gönderir, sonucu bildirim olarak gösterir. sessiz: başarılıysa bildirim gösterme.
  async function eylem(yol, govde, sessiz) {
    try {
      const s = await gonder(yol, govde);
      if (s.mesaj && !(sessiz && s.tamam)) bildir(s.mesaj, !s.tamam);
      return s;
    } catch (e) {
      bildir(t('genel.istekHatasi'), true);
      return { tamam: false };
    } finally {
      durumGorevi.simdi();
    }
  }

  // Giriş ekranı açıkken bildirim gösterilmez (yarıda kalan isteklerin hataları kullanıcıyı yanıltmasın).
  function bildir(metin, hata) {
    if (!metin || hal.girisGerekli) return;
    const b = el('div', { class: 'bildirim' + (hata ? ' hata' : '') }, metin);
    $('bildirimler').append(b);
    setTimeout(() => {
      b.classList.add('gidiyor');
      setTimeout(() => b.remove(), 350);
    }, hata ? 9000 : 5000);
  }

  // Sunucuya bir ya da birkaç komutu sırayla gönderir; hepsi giderse isteğe bağlı kısa bir bildirim gösterir.
  async function komutGonder(komutlar, basariMetni) {
    let tamam = true;
    for (const komut of dizi(komutlar)) {
      const s = await eylem('/api/komut', { komut }, true);
      if (!s.tamam) { tamam = false; break; }
    }
    if (tamam && basariMetni) bildir(basariMetni);
    setTimeout(() => logGorevi.simdi(), 400);
    return tamam;
  }

  // Oyuncu adları komutta tırnak içinde kullanılır; tırnak ve ters bölü içeren ad kabul edilmez.
  const adGuvenli = (ad) => typeof ad === 'string' && ad.length > 0 && !/["\\\r\n]/.test(ad);

  // Onay penceresi; true/false döner. secim ({ etiket, secenekler: [{ deger, metin }], secili }) verilirse
  // pencerede bir açılır liste de gösterilir: o zaman onaylanınca seçilen değer, vazgeçilince null döner.
  function sor(baslik, metin, evetMetni, tehlikeli, secim) {
    const d = $('soru');
    $('soruBaslik').textContent = baslik;
    $('soruMetin').textContent = metin;
    const evet = $('soruEvet');
    evet.textContent = evetMetni || t('genel.evet');
    evet.className = 'dugme ' + (tehlikeli ? 'tehlike' : 'birincil');
    const liste = $('soruSecim');
    liste.textContent = '';
    $('soruSecimKutu').classList.toggle('gizli', !secim);
    if (secim) {
      $('soruSecimEtiket').textContent = secim.etiket || '';
      for (const x of secim.secenekler) liste.append(el('option', { value: x.deger }, x.metin));
      if (secim.secili != null) liste.value = secim.secili;
    }
    d.returnValue = '';
    return new Promise((coz) => {
      d.addEventListener('close', () => {
        const evetMi = d.returnValue === 'evet';
        coz(secim ? (evetMi && liste.value ? liste.value : null) : evetMi);
      }, { once: true });
      d.showModal();
    });
  }

  // Periyodik görev: bir tur bitmeden yenisi başlamaz; simdi() beklemeden çalıştırır.
  // Giriş ekranı açıkken görevler durur (girişten sonra sayfa yeniden yüklenir).
  function gorev(fn, aralik) {
    let zaman = 0;
    let calisiyor = false;
    let tekrar = false;
    async function calis() {
      if (hal.girisGerekli) return;
      if (calisiyor) { tekrar = true; return; }
      calisiyor = true;
      clearTimeout(zaman);
      try { await fn(); } catch (e) { /* bir sonraki turda yeniden denenir */ }
      calisiyor = false;
      if (hal.girisGerekli) return;
      if (tekrar) { tekrar = false; calis(); return; }
      zaman = setTimeout(calis, aralik());
    }
    return { simdi: calis };
  }

  // Panoya kopyalar. Telefonda sayfa şifresiz (http) açıldığı için navigator.clipboard bulunmaz;
  // o zaman eski yöntem (gizli metin kutusu + copy komutu) denenir. Tıklama olayının içinden çağrılmalı.
  async function kopyala(metin, basariMetni) {
    let tamam = false;
    if (navigator.clipboard && window.isSecureContext) {
      try {
        await navigator.clipboard.writeText(metin);
        tamam = true;
      } catch (e) { /* aşağıdaki yöntem denenir */ }
    }
    if (!tamam) {
      // select() odağı geçici kutuya taşır; kutu kalkınca odak basılan düğmeye geri verilir (yoksa sayfanın başına
      // düşer, klavye ve ekran okuyucu kullananlar yerini kaybeder).
      const onceki = document.activeElement;
      const t = el('textarea', { class: 'pano-gecici', readonly: true, 'aria-hidden': 'true', tabindex: '-1' });
      t.value = metin;
      document.body.append(t);
      t.select();
      t.setSelectionRange(0, metin.length);
      try { tamam = document.execCommand('copy'); } catch (e) { tamam = false; }
      t.remove();
      if (onceki && onceki !== document.body && onceki.isConnected && typeof onceki.focus === 'function') {
        onceki.focus({ preventScroll: true });
      }
    }
    if (tamam) bildir(basariMetni || t('genel.kopyalandi', { metin }));
    else bildir(t('genel.kopyalanamadi', { metin }), true);
  }

  // Listelerdeki göreli zamanlar ("5 dk önce"; data-zaman özniteliğindeki tarihten) liste yeniden çizilmeden, yerinde
  // güncellenir: satırlardaki düğmeler (ve klavye odağı) dakikada bir yok olmasın.
  function zamanlariYenile(kap) {
    for (const z of kap.querySelectorAll('[data-zaman]')) metinYaz(z, goreli(z.dataset.zaman));
  }

  // Klavye odağını korumak için: odaktaki öğe kaydedilir (verilen listelerden birindeyse anahtarı (data-anahtar) ve
  // sırasıyla). Öğe yeniden çizimle yok olunca ya da kilitlenince (disabled) tarayıcı odağı sayfanın başına düşürür;
  // odakGeriVer o zaman aynı öğeye, o yoksa aynı anahtarlı ya da aynı sıradaki düğmeye, o da olmazsa yedeğe döner.
  // Odak bu arada başka bir yere geçtiyse dokunulmaz.
  function odakKaydet(kaplar) {
    const e = document.activeElement;
    if (!e || e === document.body) return null;
    const kap = (kaplar || []).find((k) => k !== e && k.contains(e)) || null;
    return {
      e,
      kap,
      anahtar: kap ? e.getAttribute('data-anahtar') : null,
      sira: kap ? Array.from(kap.querySelectorAll('button')).indexOf(e) : -1
    };
  }

  function odakGeriVer(k, yedek) {
    if (!k) return;
    const simdiki = document.activeElement;
    if (simdiki && simdiki !== document.body) return;
    const uygun = (e) => (e && e.isConnected && !e.disabled ? e : null);
    let hedef = uygun(k.e);
    if (!hedef && k.kap) {
      const yeni = Array.from(k.kap.querySelectorAll('button'));
      hedef = uygun(k.anahtar == null ? null : yeni.find((b) => b.getAttribute('data-anahtar') === k.anahtar)) ||
        uygun(k.sira < 0 ? null : yeni[Math.min(k.sira, yeni.length - 1)]);
    }
    hedef = hedef || uygun(yedek);
    if (hedef) hedef.focus({ preventScroll: true });
  }

  // Listeyi ciz() ile yeniden çizer; odak listedeki bir düğmedeyse çizimden sonra karşılığına geçer.
  function odakKoruyarakCiz(kaplar, ciz, yedek) {
    const k = odakKaydet(kaplar);
    ciz();
    if (k && k.kap) odakGeriVer(k, yedek);
  }

  const baglanti = () => hal.kopuk < 2 && !!hal.durum;
  // Yedekten geri yükleme ("bakım") sürüyor: bu panelden başlatıldıysa yanıt gelene kadar, ayrıca durum bildirdikçe.
  const bakimSuruyor = () => hal.mesgul.has('geriyukle') || (baglanti() && !!hal.durum.bakimSuruyor);
  const sunucuKapali = () => baglanti() && hal.durum.durum === 'kapali' && !hal.durum.guncellemeSuruyor && !bakimSuruyor();
  const sunucuHazir = () => baglanti() && hal.durum.durum === 'calisiyor';
  const guncellemeSuruyor = () =>
    !!((hal.durum && hal.durum.guncellemeSuruyor) || (hal.surum && hal.surum.guncelleme && hal.surum.guncelleme.suruyor));

  // ------------------------------------------------------------ Durum

  function durumCiz() {
    if (hal.girisGerekli) return;
    const d = hal.durum;
    const durum = hal.kopuk >= 2 || !d ? 'baglanti' : d.durum;
    $('rozet').dataset.durum = durum;
    $('rozetMetin').textContent = durumAdi(durum);
    $('perde').classList.toggle('gizli', hal.kopuk < 2);
    dugmeleriAyarla();
    seritCiz();
    bagliCiz();
    gecmisCiz();
    if (!d) return;

    const oyuncuSayisi = dizi(d.oyuncular).length;
    document.title = t('sayfa.ad') + ' · ' + durumAdi(durum) +
      (durum === 'calisiyor' ? ' (' + oyuncuSayisi + '/' + (d.maxOyuncu || '?') + ')' : '');

    const ipler = adresSirasi(dizi(d.ip));
    $('ustAdres').textContent = ipler.length
      ? t('ust.adres', { ipler: ipler.join(', '), port: d.port })
      : t('ust.agYok');

    // Durum
    const dd = $('dDurum');
    dd.textContent = '';
    if (d.durum === 'calisiyor') {
      const acilis = tarih(d.hazir || d.baslangic);
      const dk = acilis ? (Date.now() - acilis.getTime()) / 60000 : 0;
      dd.append(durumAdi('calisiyor'), el('span', { class: 'alt' }, dk < 1 ? t('durum.azOnceAcildi') : t('durum.acilali', { sure: sure(dk) })));
    } else if (d.durum === 'basliyor') {
      dd.append(durumAdi('basliyor'), el('span', { class: 'alt' }, t('durum.dunyaYukleniyor')));
    } else if (d.durum === 'kapaniyor') {
      dd.append(durumAdi('kapaniyor'), el('span', { class: 'alt' }, t('durum.kaydediliyor')));
    } else if (d.durum === 'sahipsiz') {
      dd.append(durumAdi('sahipsiz'), el('span', { class: 'alt' }, t('durum.uyariyaBak')));
    } else {
      dd.append(durumAdi('kapali'), el('span', { class: 'alt' },
        d.guncellemeSuruyor ? t('durum.guncelleniyor')
          : bakimSuruyor() ? t('durum.geriYukleniyor')
          : t('durum.baslatIcin')));
    }

    // Adres
    const ip = ipler[0];
    $('dAdres').textContent = ip || t('durum.agYok');
    $('btnKopyala').classList.toggle('gizli', !ip);
    $('dPort').textContent = t('durum.port', { port: d.port }) + (d.sunucuAdi ? t('durum.lanAdi', { ad: d.sunucuAdi }) : '');
    // Birden fazla ağ bağlantısı varsa (ör. VPN, kablolu ve kablosuz ağ) ilk adres telefonların ağında olmayabilir.
    sonucYaz($('dDigerAdres'), ipler.length > 1
      ? t('durum.digerAdres', { ipler: ipler.slice(1).join(', ') })
      : null);

    // Dünya
    const w = hal.dunyalar;
    const dunya = $('dDunya');
    dunya.textContent = '';
    dunya.append(d.dunya || '—');
    const acik = d.durum === 'calisiyor' || d.durum === 'basliyor' || d.durum === 'kapaniyor';
    let alt;
    if (acik && d.ayarDunya && d.ayarDunya !== d.dunya) alt = t('durum.sonrakiAcilista', { ad: d.ayarDunya });
    else {
      if (acik) alt = t('durum.suAnAcik');
      else if (w && w.bekleyenYeni && w.bekleyenYeni === d.dunya) alt = t('durum.yeniDunya');
      else alt = t('durum.acilincaBu');
      if (w && (w.mod || w.zorluk)) alt += ' · ' + ayarMetni(w.mod, w.zorluk);
    }
    dunya.append(el('span', { class: 'alt' }, alt));

    // Oyuncular
    const oy = $('dOyuncu');
    oy.textContent = '';
    if (d.durum === 'calisiyor') {
      oy.append(oyuncuSayisi + ' / ' + (d.maxOyuncu || '?'));
      const oto = otoKapanmaMetni(d, oyuncuSayisi);
      if (oto) oy.append(el('span', { class: 'alt' }, oto));
    } else {
      oy.append(t('durum.enFazla', { n: d.maxOyuncu || '?' }));
    }

    // Sürüm
    const sv = $('dSurum');
    sv.textContent = '';
    sv.append(d.surum || '—');
    if (hal.surum && hal.surum.guncellemeVar) sv.append(' ', el('span', { class: 'etiket uyari' }, t('durum.guncellemeVar')));

    // Kaynak kullanımı
    const k = d.kaynak;
    $('dKaynak').textContent = k ? t('durum.kaynakMetni', { cpu: sayi(k.cpu), ram: sayi(k.ramMB) }) : '—';

    // Son kapanış
    const sk = d.sonKapanis;
    const skEl = $('dSonKapanis');
    skEl.textContent = '';
    if (!sk || !sk.Zaman) skEl.append(t('sonKapanis.yok'));
    else {
      skEl.append(goreli(sk.Zaman));
      const hatalar = dizi(sk.Hatalar).filter(Boolean);
      const otomatik = t('sonKapanis.otomatik');
      const parca = [];
      if (sk.Otomatik) parca.push(otomatik);
      if (sk.Yedek) parca.push(t('sonKapanis.yedek', { mb: sayi(sk.YedekMB) }));
      if (sk.Zorla) parca.push(t('sonKapanis.zorla'));
      if (hatalar.length) {
        if (sk.Otomatik) skEl.append(el('span', { class: 'alt' }, otomatik));
        skEl.append(el('span', { class: 'alt hata-metin' }, t('sonKapanis.sorun', { hatalar: hatalar.join(' · ') })));
      } else if (parca.length) skEl.append(el('span', { class: 'alt' }, parca.join(' · ')));
    }
  }

  // Panelin bildirdiği yerel ağ adresleri. Telefonda sayfayı açan adres, bu bilgisayara telefonun ağından ulaşıldığı
  // bilinen adrestir: listede varsa öne alınır (bilgisayarda sıra panelin verdiği gibidir).
  function adresSirasi(ipler) {
    const h = location.hostname;
    return hal.yerel === false && ipler.includes(h) ? [h].concat(ipler.filter((x) => x !== h)) : ipler;
  }

  // Sunucu açıkken kimse bağlı değilse otomatik kapanmaya kalan süre (ayar kapalıysa ya da biri bağlıysa null).
  function otoKapanmaMetni(d, oyuncuSayisi) {
    const dakika = Number(d.otoKapanmaDakika) || 0;
    const bos = tarih(d.bosBaslangic);
    if (oyuncuSayisi > 0 || dakika <= 0 || !bos) return null;
    const kalan = dakika - (Date.now() - bos.getTime()) / 60000;
    return t('durum.otoKapanma', { ne: kalan < 1 ? t('durum.birazdan') : t('durum.sonra', { sure: sure(Math.ceil(kalan)) }) });
  }

  function dugmeleriAyarla() {
    const d = baglanti() ? hal.durum : null;
    const m = hal.mesgul;
    const islem = m.has('baslat') || m.has('kapat');
    const baslat = $('btnBaslat');
    const kapat = $('btnKapat');
    baslat.disabled = !d || islem || d.durum !== 'kapali' || !!d.guncellemeSuruyor || bakimSuruyor();
    kapat.disabled = !d || islem || !(d.durum === 'calisiyor' || d.durum === 'basliyor');
    baslat.textContent = m.has('baslat') ? t('genel.baslatiliyor') : t('dugme.baslat');
    kapat.textContent = m.has('kapat') ? t('dugme.kapatiliyor') : t('dugme.kapat');

    const hazir = !!d && d.durum === 'calisiyor';
    const oyuncuVar = hazir && dizi(d.oyuncular).length > 0;
    $('girKomut').disabled = !hazir;
    $('formKomut').querySelector('button').disabled = !hazir;
    $('girMesaj').disabled = !oyuncuVar;
    $('formMesaj').querySelector('button').disabled = !oyuncuVar;
    $('girKomut').placeholder = hazir ? t('konsol.komutYer') : t('konsol.komutCalisirken');
    $('girMesaj').placeholder = oyuncuVar ? t('konsol.mesajYer')
      : hazir ? t('konsol.mesajBiriBaglaninca') : t('konsol.mesajCalisirken');

    // Hızlı komutlar: sunucu çalışırken; "herkes için" olanlar ancak biri bağlıyken.
    for (const b of $('kartKomutlar').querySelectorAll('button[data-komut], button[data-zorluk]')) {
      b.disabled = !hazir || b.dataset.bekliyor === '1' || (b.hasAttribute('data-oyuncu') && !oyuncuVar);
    }
    $('komutBilgi').classList.toggle('gizli', hazir);
    $('komutBilgi').textContent = d && d.guncellemeSuruyor ? t('komut.guncelleme') : t('komut.calisirken');
    kuralCiz();
    ayarDugmeleri();
    yonetimDugmeleri();
    izinCiz();
    yedekCiz();
    telefonCiz();
    internetCiz();
  }

  function seritCiz() {
    const s = $('serit');
    const d = baglanti() ? hal.durum : null;
    let tur = null;
    let metin = null;
    let dugme = null;
    if (d) {
      if (d.durum === 'sahipsiz') {
        tur = 'hata';
        metin = t(hal.yerel === false ? 'serit.sahipsizUzak' : 'serit.sahipsizYerel');
      } else if (d.guncellemeSuruyor) {
        metin = t('serit.guncelleme');
      } else if (bakimSuruyor()) {
        metin = t('serit.bakim');
      } else if (hal.eskiOturum >= 2) {
        metin = t('serit.eskiOturum');
        dugme = el('button', { class: 'dugme ikincil kucuk', onclick: gucDuzelt }, t('serit.gucDuzelt'));
      }
    }
    if (!metin) {
      s.classList.add('gizli');
      s.textContent = '';
      s.dataset.imza = '';
      return;
    }
    const imza = (tur || '') + metin;
    if (s.dataset.imza === imza) return;
    s.dataset.imza = imza;
    s.className = 'serit' + (tur === 'hata' ? ' hata' : '');
    s.textContent = '';
    s.append(el('p', null, metin));
    if (dugme) s.append(dugme);
  }

  async function gucDuzelt(e) {
    e.currentTarget.disabled = true;
    await eylem('/api/kapat', {});
    hal.eskiOturum = 0;
  }

  // ------------------------------------------------------------ Oyuncular

  const bagliSatirlar = new Map();

  function bagliSatiriOlustur(ad) {
    const s = { yonetici: false, bekleyenYetki: null };
    s.sure = el('span');
    s.konum = el('div', { class: 'konum' });
    s.rozet = el('span', { class: 'etiket yonetici gizli', title: t('oyuncu.yoneticiRozetBaslik') }, t('oyuncu.yoneticiRozet'));
    s.at = el('button', {
      class: 'dugme ikincil kucuk',
      title: t('oyuncu.cikarBaslik', { ad }),
      'aria-label': t('oyuncu.cikarBaslik', { ad }),
      onclick: () => oyuncuAt(ad)
    }, t('oyuncu.cikar'));
    const k = (metin, fn, baslik) => el('button', { type: 'button', class: 'dugme ikincil kucuk', title: baslik, onclick: fn }, metin);
    s.hedef = el('select', { class: 'kucuk-secim', 'aria-label': t('oyuncu.hedefEtiket', { ad }) });
    s.git = k(t('oyuncu.yaninaIsinla'), () => isinla(ad, s.hedef.value), t('oyuncu.yaninaIsinlaBaslik', { ad }));
    s.yetki = k(t('oyuncu.yoneticiYap'), () => yetkiDegistir(ad, s));
    s.islem = el('fieldset', { class: 'islem-ic' },
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, t('oyuncu.isinla')), s.hedef, s.git,
        k(t('oyuncu.herkesiCagir'), () => herkesiCagir(ad), t('oyuncu.herkesiCagirBaslik', { ad }))),
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, t('oyuncu.oyunModu')),
        ['survival', 'creative', 'adventure'].map((m) => k(modAdi(m), () => modDegistir(ad, m)))),
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, t('oyuncu.saglik')),
        k(t('oyuncu.iyilestir'), () => iyilestir(ad), t('oyuncu.iyilestirBaslik'))),
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, t('oyuncu.yetki')), s.yetki));
    s.detay = el('details', { class: 'islem' }, el('summary', null, t('oyuncu.islemler')), s.islem);
    s.li = el('li', null,
      avatar(ad, false),
      el('div', { class: 'govde' }, el('div', { class: 'ad' }, ad, ' ', s.rozet), el('div', { class: 'alt' }, s.sure), s.konum,
        s.detay),
      s.at);
    return s;
  }

  // Yönetici rozeti ve Yetki düğmesi. Sunucu op/deop'u permissions.json'a birkaç saniye içinde yazar;
  // o arada (en fazla 10 sn) istenen durum gösterilir ki düğme geri sıçramasın.
  function yetkiGoster(s, o) {
    let yonetici = !!o.yonetici;
    const b = s.bekleyenYetki;
    if (b) {
      if (b.deger === yonetici || Date.now() > b.son) s.bekleyenYetki = null;
      else yonetici = b.deger;
    }
    s.yonetici = yonetici;
    s.rozet.classList.toggle('gizli', !yonetici);
    const mesgul = hal.mesgul.has('yetki:' + o.ad);
    s.yetki.disabled = mesgul;
    s.yetki.textContent = mesgul ? t('genel.gonderiliyor') : yonetici ? t('oyuncu.yoneticilikCikar') : t('oyuncu.yoneticiYap');
    s.yetki.title = yonetici ? t('oyuncu.yoneticiOlmasin', { ad: o.ad }) : t('oyuncu.yoneticiOlsun', { ad: o.ad });
  }

  async function yetkiDegistir(ad, s) {
    if (!adGuvenli(ad)) return;
    const yap = !s.yonetici;
    if (yap) {
      const tamam = await sor(t('oyuncu.yoneticiSoru', { ad }), t('oyuncu.yoneticiSoruMetin'), t('oyuncu.yoneticiYap'));
      if (!tamam) return;
    }
    const anahtar = 'yetki:' + ad;
    hal.mesgul.add(anahtar);
    bagliCiz();
    try {
      const r = await eylem('/api/yonetici', { ad, yonetici: yap });
      if (r.tamam) s.bekleyenYetki = { deger: yap, son: Date.now() + 10000 };
    } finally {
      hal.mesgul.delete(anahtar);
      bagliCiz();
    }
  }

  // Işınlama listesinde oyuncunun kendisi dışındaki bağlı oyuncular bulunur.
  function hedefleriGuncelle(s, ad, adlar) {
    const digerleri = adlar.filter((x) => x !== ad);
    const imza = digerleri.join('\n');
    if (s.hedef.dataset.imza === imza) return;
    s.hedef.dataset.imza = imza;
    const secili = s.hedef.value;
    s.hedef.textContent = '';
    for (const x of digerleri) s.hedef.append(el('option', { value: x }, x));
    if (!digerleri.length) s.hedef.append(el('option', { value: '' }, t('oyuncu.baskaYok')));
    else if (digerleri.includes(secili)) s.hedef.value = secili;
    s.hedef.disabled = !digerleri.length;
    s.git.disabled = !digerleri.length;
  }

  async function isinla(ad, hedef) {
    if (!adGuvenli(ad) || !adGuvenli(hedef)) return;
    await komutGonder('tp "' + ad + '" "' + hedef + '"', t('oyuncu.isinlandi', { ad, hedef }));
  }

  async function herkesiCagir(ad) {
    if (!adGuvenli(ad)) return;
    const tamam = await sor(t('oyuncu.herkesSoru', { ad }), t('oyuncu.herkesSoruMetin', { ad }), t('oyuncu.isinla'));
    if (tamam) await komutGonder('tp @a "' + ad + '"', t('oyuncu.herkesIsinlandi', { ad }));
  }

  async function modDegistir(ad, mod) {
    if (!adGuvenli(ad)) return;
    await komutGonder('gamemode ' + mod + ' "' + ad + '"', t('oyuncu.modunda', { ad, mod: modAdi(mod) }));
  }

  async function iyilestir(ad) {
    if (!adGuvenli(ad)) return;
    await komutGonder(['effect "' + ad + '" instant_health 1 4 true', 'effect "' + ad + '" saturation 1 10 true'],
      t('oyuncu.iyilesti', { ad }));
  }

  function konumYaz(kap, k) {
    const var_ = !!k && k.x != null && k.y != null && k.z != null;
    const imza = var_ ? [k.boyut, Math.floor(k.x), Math.floor(k.y), Math.floor(k.z)].join(',') : '-';
    if (kap.dataset.imza === imza) return;
    kap.dataset.imza = imza;
    kap.textContent = '';
    if (!var_) {
      kap.append(el('span', { class: 'alt' }, t('oyuncu.konumBekleniyor')));
      return;
    }
    const b = Number(k.boyut) || 0;
    kap.append(
      el('span', { class: 'etiket boyut' + (b >= 0 && b <= 2 ? b : 0) }, b >= 0 && b <= 2 ? t('boyut.' + b) : t('boyut.diger', { n: b })),
      el('span', { class: 'mono', title: t('oyuncu.konumBaslik') },
        'X ' + Math.floor(k.x) + ' · Y ' + Math.floor(k.y) + ' · Z ' + Math.floor(k.z)));
  }

  function bagliCiz() {
    const ul = $('bagliListe');
    const d = baglanti() ? hal.durum : null;
    const liste = d ? dizi(d.oyuncular).filter((o) => o && o.ad) : [];
    const adlar = new Set(liste.map((o) => o.ad));
    for (const [ad, s] of bagliSatirlar) {
      if (!adlar.has(ad)) {
        s.li.remove();
        bagliSatirlar.delete(ad);
      }
    }
    liste.forEach((o, i) => {
      let s = bagliSatirlar.get(o.ad);
      if (!s) {
        s = bagliSatiriOlustur(o.ad);
        bagliSatirlar.set(o.ad, s);
      }
      const g = tarih(o.giris);
      s.sure.textContent = g ? t('oyuncu.baglanali', { sure: sure((Date.now() - g.getTime()) / 60000) }) : t('oyuncu.bagliKisa');
      konumYaz(s.konum, o.konum);
      yetkiGoster(s, o);
      s.at.disabled = d.durum !== 'calisiyor';
      s.islem.disabled = d.durum !== 'calisiyor';
      hedefleriGuncelle(s, o.ad, liste.map((x) => x.ad));
      const yer = ul.children[i];
      if (yer !== s.li) ul.insertBefore(s.li, yer || null);
    });
    let bos = ul.querySelector('.bos');
    if (liste.length) {
      if (bos) bos.remove();
    } else {
      const metin = !d ? t('genel.baglantiBekleniyor')
        : d.durum === 'calisiyor' ? t('oyuncu.bosKimse')
        : d.durum === 'basliyor' ? t('oyuncu.bosAciliyor')
        : d.durum === 'kapaniyor' ? t('oyuncu.bosKapaniyor')
        : t('oyuncu.bosKapali');
      if (!bos) {
        bos = el('li', { class: 'bos' });
        ul.append(bos);
      }
      bos.textContent = metin;
    }
    $('oyuncuSayac').textContent = d && d.durum === 'calisiyor' ? t('oyuncu.sayac', { n: liste.length, max: d.maxOyuncu || '?' }) : '';
  }

  function gecmisCiz() {
    const ul = $('gecmisListe');
    const cevrimici = new Set(baglanti() ? dizi(hal.durum.oyuncular).map((o) => o.ad) : []);
    const satirlar = dizi(hal.gecmis)
      .filter((o) => o && o.ad && !o.bagli && !cevrimici.has(o.ad))
      .sort((a, b) => String(b.sonCikis || b.sonGiris || '').localeCompare(String(a.sonCikis || a.sonGiris || '')))
      .map((o) => ({ ad: o.ad, son: goreli(o.sonCikis || o.sonGiris), toplam: sure(o.toplamDakika), oturum: Number(o.oturum) || 0 }));
    const imza = JSON.stringify([satirlar, hal.gecmis.length]);
    if (ul.dataset.imza === imza) return;
    ul.dataset.imza = imza;
    ul.textContent = '';
    for (const o of satirlar) {
      ul.append(el('li', null,
        avatar(o.ad, true),
        el('div', { class: 'govde' }, el('div', { class: 'ad' }, o.ad), el('div', { class: 'alt' }, t('oyuncu.sonGorulme', { zaman: o.son }))),
        el('div', { class: 'istatistik' }, t('oyuncu.toplam'), el('b', null, o.toplam), el('br'), t('oyuncu.kezBaglandi', { n: o.oturum }))));
    }
    if (!satirlar.length) {
      ul.append(el('li', { class: 'bos' }, hal.gecmis.length ? t('oyuncu.herkesBagli') : t('oyuncu.henuzKimse')));
    }
  }

  async function oyuncuAt(ad) {
    const tamam = await sor(t('oyuncu.atSoru', { ad }), t('oyuncu.atSoruMetin'), t('oyuncu.cikar'), true);
    if (tamam) await eylem('/api/at', { ad });
  }

  // ------------------------------------------------------------ Oyun kuralları

  function kuralCiz() {
    const ul = $('kuralListe');
    const hazir = sunucuHazir();
    const k = hazir ? hal.kurallar : null;
    $('btnKuralYenile').disabled = !hazir || hal.kuralYukleniyor;
    const imza = JSON.stringify([hazir, k, hal.kuralYukleniyor]);
    if (ul.dataset.imza === imza) return;
    ul.dataset.imza = imza;
    ul.textContent = '';
    if (!hazir) {
      ul.append(el('li', { class: 'bos' }, t('kural.calisirken')));
      return;
    }
    if (!k) {
      ul.append(el('li', { class: 'bos' }, hal.kuralYukleniyor ? t('kural.okunuyor') : t('kural.okunamadi')));
      return;
    }
    for (const r of KURALLAR) {
      if (!(r.ad in k)) continue;
      const kutu = el('input', { type: 'checkbox' });
      kutu.checked = r.acikMi ? r.acikMi(k[r.ad]) : k[r.ad] === 'true';
      kutu.addEventListener('change', () => kuralDegistir(r, kutu));
      ul.append(el('li', null, el('label', { class: 'kural', title: 'gamerule ' + r.ad }, kutu, el('span', null, kuralMetni(r)))));
    }
    if (!ul.childElementCount) ul.append(el('li', { class: 'bos' }, t('kural.bildirmedi')));
  }

  async function kurallariYukle(elle) {
    if (!sunucuHazir() || hal.kuralYukleniyor) return;
    hal.kuralYukleniyor = true;
    kuralCiz();
    try {
      const s = await gonder('/api/kurallar', {});
      if (s.tamam && s.kurallar) hal.kurallar = s.kurallar;
      else if (elle) bildir(s.mesaj || t('kural.okunamadiBildirim'), true);
    } catch (e) {
      if (elle) bildir(t('kural.okunamadiBildirim'), true);
    } finally {
      hal.kuralYukleniyor = false;
      kuralCiz();
      setTimeout(() => logGorevi.simdi(), 400);
    }
  }

  async function kuralDegistir(r, kutu) {
    const acik = kutu.checked;
    const deger = acik ? (r.acik || 'true') : (r.kapali || 'false');
    kutu.disabled = true;
    const tamam = await komutGonder('gamerule ' + r.ad + ' ' + deger,
      t('kural.degisti', { metin: kuralMetni(r), durum: acik ? t('genel.acikKucuk') : t('genel.kapaliKucuk') }));
    kutu.disabled = false;
    if (tamam && hal.kurallar) {
      hal.kurallar[r.ad] = deger;
      kuralCiz();
    } else {
      kutu.checked = !acik;
    }
  }

  // ------------------------------------------------------------ Sunucu ayarları

  function ayarCiz(zorla) {
    const a = hal.ayarlar && hal.ayarlar.degerler;
    for (const b of $('hzZorluk').querySelectorAll('button')) {
      b.classList.toggle('secili', !!a && a.difficulty === b.dataset.zorluk);
    }
    if (!a || (hal.ayarKirli && !zorla)) return;
    const f = $('formAyar');
    for (const ad of AYAR_ALANLARI) {
      const g = f.elements.namedItem(ad);
      if (!g) continue;
      const v = a[ad] == null ? '' : String(a[ad]);
      if (g.type === 'checkbox') g.checked = v === 'true';
      else g.value = v;
    }
    hal.ayarKirli = false;
    ayarDugmeleri();
  }

  function ayarDugmeleri() {
    const mesgul = hal.mesgul.has('ayar');
    $('btnAyarKaydet').disabled = !hal.ayarKirli || mesgul || !baglanti() || guncellemeSuruyor() || bakimSuruyor();
    $('btnAyarGeriAl').disabled = !hal.ayarKirli || mesgul;
    $('btnAyarKaydet').textContent = mesgul ? t('genel.kaydediliyor') : t('genel.kaydet');
  }

  async function ayarKaydet(degerler, sessiz) {
    hal.mesgul.add('ayar');
    ayarDugmeleri();
    try {
      return await eylem('/api/ayarlar', { degerler }, sessiz);
    } finally {
      hal.mesgul.delete('ayar');
      ayarDugmeleri();
      ayarGorevi.simdi();
      dunyaGorevi.simdi();
      setTimeout(() => logGorevi.simdi(), 400);
    }
  }

  // ------------------------------------------------------------ Yönetim (otomatik kapanma, hoş geldin mesajı)

  // Panel bu ayarı biliyor mu (yeni sürüm)? Bilmeyen eski panelde dil ve güç planı satırları gizli kalır.
  const ayarVar = (a, ad) => !!a && Object.prototype.hasOwnProperty.call(a, ad);

  function yonetimCiz(zorla) {
    const a = hal.yonetim && hal.yonetim.degerler;
    const gucVar = ayarVar(a, 'GucPlaniDegistir');
    $('satirDil').classList.toggle('gizli', !ayarVar(a, 'Dil'));
    $('satirGuc').classList.toggle('gizli', !gucVar);
    $('notGuc').classList.toggle('gizli', !gucVar);
    // Dil seçimi formdan ayrı, seçilince hemen kaydedilir (secDil olayı); kayıt sürerken dokunulmaz.
    if (ayarVar(a, 'Dil') && !hal.mesgul.has('dil')) $('secDil').value = a.Dil === 'en' ? 'en' : 'tr';
    if (a && (!hal.yonetimKirli || zorla)) {
      const f = $('formYonetim').elements;
      if (a.otoKapanmaDakika != null) {
        const secim = f.namedItem('otoKapanmaDakika');
        const dk = String(a.otoKapanmaDakika);
        // Listede olmayan bir süre (elle yazılmış dosya) da doğru görünsün (data-sure: dil değişince metni yeniden yazılır).
        if (!Array.from(secim.options).some((o) => o.value === dk)) secim.append(el('option', { value: dk, 'data-sure': true }, sure(Number(dk))));
        secim.value = dk;
      }
      if (gucVar) f.namedItem('GucPlaniDegistir').checked = a.GucPlaniDegistir === true;
      f.namedItem('hosgeldinAcik').checked = !!a.hosgeldinAcik;
      f.namedItem('hosgeldinMetni').value = a.hosgeldinMetni == null ? '' : String(a.hosgeldinMetni);
      hal.yonetimKirli = false;
    }
    yonetimDugmeleri();
  }

  function yonetimDugmeleri() {
    const mesgul = hal.mesgul.has('yonetim');
    const kaydet = $('btnYonetimKaydet');
    kaydet.disabled = !hal.yonetimKirli || mesgul || !baglanti() || !(hal.yonetim && hal.yonetim.degerler);
    kaydet.textContent = mesgul ? t('genel.kaydediliyor') : t('genel.kaydet');
    $('btnYonetimGeriAl').disabled = !hal.yonetimKirli || mesgul;
    yonetimOzetiYaz();
  }

  // Bölüm kapalıyken de kayıtlı değerler başlıkta okunur.
  function yonetimOzetiYaz() {
    const a = hal.yonetim && hal.yonetim.degerler;
    const parca = [];
    if (a) {
      const dk = Number(a.otoKapanmaDakika) || 0;
      if (dk > 0) {
        const secenek = Array.from($('formYonetim').elements.namedItem('otoKapanmaDakika').options)
          .find((o) => o.value === String(dk));
        parca.push(t('yonetim.ozetKapanir', { sure: secenek ? secenek.textContent : sure(dk) }));
      } else {
        parca.push(t('yonetim.ozetOtoKapali'));
      }
      parca.push(t('yonetim.ozetHosgeldin', { durum: a.hosgeldinAcik ? t('genel.acikKucuk') : t('genel.kapaliKucuk') }));
    }
    const ozet = $('yonetimOzet');
    const imza = JSON.stringify([parca, hal.yonetimKirli]);
    if (ozet.dataset.imza === imza) return;
    ozet.dataset.imza = imza;
    ozet.textContent = parca.length ? '· ' + parca.join(' · ') : '';
    if (hal.yonetimKirli) ozet.append(' ', el('span', { class: 'uyari-metin' }, t('yonetim.kaydedilmedi')));
  }

  // ------------------------------------------------------------ İzinli oyuncular (allowlist)

  // Xbox oyuncu adı (gamertag): İngilizce harf, rakam ve tek boşluk; panel de aynı kuralı uygular.
  const OYUNCU_ADI = /^[A-Za-z0-9]+( [A-Za-z0-9]+)*$/;

  function izinCiz() {
    const iz = hal.izinler;
    const d = baglanti() ? hal.durum : null;
    const mesgul = hal.mesgul.has('izin');
    const bakim = bakimSuruyor();
    const internet = !!(d && d.internet && d.internet.acik);
    // Panel allowlist.json'u okuyamadıysa (bozuk ya da başka bir programda açık) liste boş değil, bilinmiyor sayılır;
    // o zaman gelen "tanınan oyuncular" da boş listeye göre hesaplandığı için anlamsızdır.
    const okunamadi = !!(iz && iz.hata);
    const liste = iz && !okunamadi ? dizi(iz.liste).filter((x) => x && x.ad) : [];
    const bilinen = iz && !okunamadi ? dizi(iz.bilinenler).filter((x) => x && x.ad) : [];
    const acik = iz ? !!iz.acik : !!(d && d.izinListesi);

    // İşlem sürerken anahtar kullanıcının bıraktığı konumda kalır; bitince gerçek durum yazılır.
    const anahtar = $('izinAcik');
    if (!mesgul) anahtar.checked = acik;
    anahtar.disabled = !d || !iz || mesgul || bakim || (acik && internet);
    anahtar.title = acik && internet ? t('izin.internetAcikken')
      : bakim ? t('izin.bakimda') : '';
    const durum = $('izinDurum');
    durum.textContent = !iz ? ''
      : okunamadi ? t(acik ? 'izin.durumAcikAncak' : 'izin.durumKapaliHata', { hata: String(iz.hata) })
      : !acik ? t('izin.durumKapali')
      : liste.length ? t('izin.durumAcik', { n: liste.length })
      : t('izin.durumBos');
    durum.classList.toggle('hata-metin', !!iz && (okunamadi || (acik && !liste.length)));
    $('izinSayac').textContent = iz && !okunamadi ? t('izin.sayac', { n: liste.length }) : '';
    kosulCiz();   // İnternetten katılım kartındaki izin listesi koşulu

    const kilitli = !d || !iz || mesgul || okunamadi;
    $('girIzin').disabled = !d || !iz || okunamadi;
    $('formIzin').querySelector('button').disabled = kilitli;
    $('btnHepsiniEkle').disabled = kilitli || !bilinen.length;
    $('izinBilinenKutu').classList.toggle('gizli', !bilinen.length);

    // Satırlar yalnızca liste değişince yeniden çizilir; bir işlem sürerken düğmeler yerinde kilitlenir (odak kaybolmasın).
    const ul = $('izinListe');
    const cipler = $('bilinenListe');
    const imza = JSON.stringify([liste, bilinen, !!iz, !!d, hal.izinHata, okunamadi]);
    if (ul.dataset.imza !== imza) {
      ul.dataset.imza = imza;
      odakKoruyarakCiz([ul, cipler], () => {
        ul.textContent = '';
        for (const x of liste) {
          ul.append(el('li', null,
            el('span', { class: 'ad' }, x.ad),
            el('button', {
              type: 'button',
              class: 'dugme ikincil kucuk',
              disabled: kilitli,
              title: t('izin.cikarBaslik', { ad: x.ad }),
              'aria-label': t('izin.cikarBaslik', { ad: x.ad }),
              'data-anahtar': x.ad,
              onclick: () => izinSil(x.ad)
            }, t('izin.cikar'))));
        }
        if (!liste.length) {
          ul.append(el('li', { class: 'bos' }, iz ? (okunamadi ? t('izin.okunamadi') : t('izin.bos'))
            : !d ? t('genel.baglantiBekleniyor')
            : hal.izinHata ? t('izin.okunamadi') : t('genel.okunuyor')));
        }
        cipler.textContent = '';
        for (const x of bilinen) {
          cipler.append(el('button', {
            type: 'button',
            class: 'cip',
            disabled: kilitli,
            title: t('izin.ekleBaslik', { ad: x.ad }),
            'data-anahtar': x.ad,
            onclick: () => izinEkle(x.ad)
          }, '+ ' + x.ad));
        }
      }, $('girIzin'));
    }
    for (const b of ul.querySelectorAll('button')) b.disabled = kilitli;
    for (const b of cipler.querySelectorAll('button')) b.disabled = kilitli;
  }

  // Liste işlemleri tek tek yapılır; bitince liste yeniden okunur, düğmeler ancak ondan sonra açılır. Kilitlenen düğmeden
  // düşen klavye odağı işlem bitince aynı düğmeye ya da (satır gittiyse) sıradakine döner.
  async function izinIslemi(fn) {
    const odak = odakKaydet([$('izinListe'), $('bilinenListe')]);
    hal.mesgul.add('izin');
    izinCiz();
    try {
      return await fn();
    } finally {
      try {
        hal.izinler = await al('/api/izinler');
        hal.izinHata = false;
      } catch (e) { /* bir sonraki turda yeniden denenir */ }
      hal.mesgul.delete('izin');
      izinCiz();
      odakGeriVer(odak, $('girIzin'));
    }
  }

  const izinEkle = (ad) => izinIslemi(() => eylem('/api/izinler/ekle', { ad }));
  const izinSil = (ad) => izinIslemi(() => eylem('/api/izinler/sil', { ad }));

  // Listeyi açmadan önce kimlerin dışarıda kalacağı söylenir. Liste boşsa ve kimse bağlı değilse
  // panel isteği zaten reddeder (nedenini yazar); o durumda soru sorulmaz.
  async function izinAcmaOnayi() {
    const iz = hal.izinler || {};
    if (iz.hata) return true;   // liste okunamıyor: panel açmayı nedenini yazarak reddeder; dışarıda kalanlar bilinemez
    const bagli = baglanti() ? dizi(hal.durum.oyuncular).filter((o) => o && o.ad) : [];
    if (!dizi(iz.liste).length && !bagli.length) return true;
    const bagliAdlar = new Set(bagli.map((o) => o.ad.toLowerCase()));
    const disarida = dizi(iz.bilinenler).map((x) => x && x.ad).filter((ad) => ad && !bagliAdlar.has(ad.toLowerCase()));
    let metin = t('izin.onayMetin');
    if (bagli.length) metin += t('izin.onayBagli');
    if (disarida.length) {
      metin += t('izin.onayDisarida', { adlar: disarida.slice(0, 8).join(', '), fazla: disarida.length > 8 ? disarida.length - 8 : 0 });
    }
    return sor(t('izin.onaySoru'), metin, t('genel.etkinlestir'));
  }

  // ------------------------------------------------------------ İnternetten katılım (playit.gg)
  // Kurulum (aracı indirme, playit.gg hesabına bağlama, bağlantıyı kaldırma) yalnızca sunucu bilgisayarından yapılır;
  // aç/kapa, durum ve adres telefondan girenlere de görünür. Tünel durumunu sunucu (sunucu-host.ps1) yazar.

  const internetDurumAdi = (d) => (['kapali', 'baslatiliyor', 'acik', 'hata'].includes(d) ? t('internet.durum.' + d) : String(d));
  const INTERNET_PORT = 19132;   // playit.gg bu tünel türünde oyunculara her zaman 19132'yi gösterir
  // Panelden gelen bağlantılar yalnızca playit.gg sayfalarıysa açılır.
  const PLAYIT_SAYFASI = /^https:\/\/playit\.gg\/[^\s"'<>\\]*$/;
  const PLAYIT_TALEP = /^https:\/\/playit\.gg\/claim\/[0-9A-Za-z]+$/;

  // Metni yalnızca değiştiyse yazar: sık yenilemeler kullanıcının yaptığı seçimi bozmasın.
  function metinYaz(e, metin) {
    if (e.textContent !== metin) e.textContent = metin;
  }

  // Metin varsa gösterir, yoksa öğeyi gizler.
  function sonucYaz(e, metin) {
    e.classList.toggle('gizli', !metin);
    metinYaz(e, metin || '');
  }

  // Adım numarası; adım bitince ✓, sürerken turuncu.
  function adimNo(e, no, tur) {
    e.className = 'adim-no' + (tur ? ' ' + tur : '');
    metinYaz(e, tur === 'tamam' ? '✓' : no);
  }

  const tunelBilgisi = () => hal.tunel || (hal.internet && hal.internet.tunel) || null;
  const internetPortu = (t) => (t && Number(t.port) > 0 ? Number(t.port) : INTERNET_PORT);
  const kurulumImzasi = (k) => JSON.stringify(k || null);

  // Hesap bağlama bağlantısı: yalnızca bağlama sürerken ve gerçekten bir playit.gg talep adresiyse.
  // Panel bu bağlantıyı yalnızca sunucu bilgisayarındaki sayfaya verir.
  function talepBaglantisi() {
    const k = hal.internet && hal.internet.kurulum;
    const u = k && k.suruyor && k.islem === 'bagla' ? k.baglanti : null;
    return typeof u === 'string' && PLAYIT_TALEP.test(u) ? u : null;
  }

  function internetUygula(r) {
    hal.internet = r;
    hal.internetHata = false;
    if (r && r.tunel) hal.tunel = r.tunel;
    const k = r && r.kurulum;
    if (!(k && k.suruyor)) hal.internetIptal = false;
    kurulumIzle(k);
  }

  // İndirme ve hesap bağlama arka planda sürer; sonucu bir kez bildirilir: işlem bu sayfada sürerken görüldüyse ya da
  // bu sayfadan başlatıldıktan sonra kayıt değiştiyse (çok kısa süren işlem). Bağlantıyı kaldırmanın sonucu isteğin
  // kendi yanıtıyla gösterildiği için burada bildirilmez.
  function kurulumIzle(k) {
    const iz = hal.internetIzlenen;
    if (k && k.suruyor) {
      // Kilit tutuluyor ama kayıt henüz (ya da artık) işlemin değil: işlem yeni başladı ve kaydını yazmadı ya da son
      // kaydını yazıp kilidi bırakıyor. Hangi işlem olduğu bilinmez; izlenen işlem korunur, sürdüğü görülmüş sayılır.
      if (!k.islem) {
        if (iz) iz.goruldu = true;
        return;
      }
      if (iz && iz.islem === k.islem) iz.goruldu = true;
      else hal.internetIzlenen = { islem: k.islem, imza: null, bas: Date.now(), goruldu: true };
      return;
    }
    if (!iz) return;
    if (k && k.islem === iz.islem && (iz.goruldu || kurulumImzasi(k) !== iz.imza)) {
      hal.internetIzlenen = null;
      if (k.islem !== 'sifirla' && k.mesaj) bildir(String(k.mesaj), k.asama === 'hata');
    } else if (iz.goruldu || Date.now() - iz.bas > 20000) {
      hal.internetIzlenen = null;   // sonucu okunamadı ya da işlem hiç başlamadı
    }
  }

  function iptalDugmesi(b, suruyor, mesgul) {
    const iptalEdiliyor = hal.internetIptal || hal.internetIslem === 'iptal';
    b.disabled = !suruyor || mesgul || hal.internetIptal;
    metinYaz(b, iptalEdiliyor ? t('genel.iptalEdiliyor') : t('genel.iptal'));
  }

  // İnternetten katılım için izin listesi açık ve en az bir kişilik olmalı (panel de aynı koşulu denetler).
  function kosulCiz() {
    const iz = hal.izinler;
    const n = hal.internet;
    const d = baglanti() ? hal.durum : null;
    const acik = iz ? !!iz.acik
      : n && typeof n.izinListesi === 'boolean' ? n.izinListesi
      : d ? !!d.izinListesi : null;
    // Panel listeyi okuyamadıysa (allowlist.json) kişi sayısı bilinmez; internetten katılım da açılamaz.
    const okunamadi = !!(iz && iz.hata);
    const kisi = iz && !okunamadi ? dizi(iz.liste).filter((x) => x && x.ad).length : null;
    const tur = acik == null ? '' : !acik || kisi === 0 || okunamadi ? 'eksik' : 'tamam';
    const metin = acik == null ? t('internet.kosulOkunuyor')
      : !acik ? t('internet.kosulKapali')
      : okunamadi ? t('internet.kosulOkunamadi')
      : kisi === 0 ? t('internet.kosulBos')
      : kisi ? t('internet.kosulKisi', { n: kisi })
      : t('internet.kosulAcik');
    $('internetKosul').className = 'kosul' + (tur ? ' ' + tur : '');
    metinYaz($('internetKosulMetin'), metin);
    $('btnIzinlereGit').classList.toggle('gizli', tur !== 'eksik');
  }

  function internetCiz() {
    const kart = $('kartInternet');
    kart.classList.toggle('gizli', hal.internetDesteksiz);
    if (hal.internetDesteksiz) return;
    const n = hal.internet;
    const tn = tunelBilgisi();
    const bagli = baglanti();
    const mesgul = hal.mesgul.has('internet');
    const istek = hal.internetIslem;
    const k = n && n.kurulum;
    const suruyor = !!(k && k.suruyor);
    const iz = hal.internetIzlenen;
    // Bu sayfadan başlatılan işlem, panel onu başlatıp kaydı yazana kadar (birkaç saniye) da sürüyor sayılır. Kilit
    // tutulurken kayıt henüz (ya da artık) işlemin değilse (islem boş) izlenen işlem, o da yoksa adı bilinmeyen bir işlem
    // sürüyor sayılır: düğmeler kilitli kalır.
    const surenIslem = suruyor ? (k.islem || (iz && iz.islem) || 'bilinmiyor') : iz && !iz.goruldu ? iz.islem : null;
    const adim = suruyor && k.asama === 'calisiyor' && k.adim ? String(k.adim) : null;
    const arac = !!(n && n.arac);
    const hesap = !!(n && n.hesap);
    const hazir = arac && hesap;
    const acik = !!(tn ? tn.acik : n && n.acik);
    const durum = (tn && tn.durum) || 'kapali';
    const kilitli = !n || !bagli || mesgul || !!surenIslem;

    $('internetRozet').dataset.durum = durum;
    metinYaz($('internetRozetMetin'), internetDurumAdi(durum));
    kosulCiz();

    // 1. adım: playit aracı
    const indiriliyor = surenIslem === 'indir';
    adimNo($('aracNo'), '1', arac ? 'tamam' : indiriliyor ? 'suruyor' : '');
    metinYaz($('aracBaslik'), arac ? t('internet.aracHazir', { surum: (n && n.aracSurumu) || '2.1.0' }) : t('internet.aracIndirBaslik'));
    if (n && n.aracSurumu) metinYaz($('aracSurum'), String(n.aracSurumu));
    if (n && Number(n.aracBoyutu) > 0) metinYaz($('aracBoyut'), boyutMetni(Number(n.aracBoyutu)));
    $('aracAciklama').classList.toggle('gizli', arac);
    const indir = $('btnAracIndir');
    indir.classList.toggle('gizli', arac || indiriliyor);
    indir.disabled = kilitli;
    metinYaz(indir, istek === 'kur' ? t('genel.baslatiliyor') : t('internet.indir'));
    $('aracIlerleme').classList.toggle('gizli', !indiriliyor);
    if (indiriliyor) {
      metinYaz($('aracAdim'), adim || t('genel.baslatiliyor'));
      const yuzde = adim ? /%\s*(\d{1,3})/.exec(adim) : null;
      const cubuk = $('aracCubuk');
      if (yuzde) cubuk.value = Math.min(100, Number(yuzde[1]));
      else cubuk.removeAttribute('value');
      iptalDugmesi($('btnAracIptal'), suruyor, mesgul);
    }
    sonucYaz($('aracSonuc'), !arac && !surenIslem && k && k.islem === 'indir' && k.asama === 'hata' ? k.mesaj : null);

    // 2. adım: playit.gg hesabı
    const baglaniyor = surenIslem === 'bagla';
    adimNo($('hesapNo'), '2', hesap ? 'tamam' : baglaniyor ? 'suruyor' : '');
    metinYaz($('hesapBaslik'), hesap ? t('internet.hesapBagli') : t('internet.hesapBagla'));
    $('hesapAciklama').classList.toggle('gizli', hesap || baglaniyor);
    const bagla = $('btnHesapBagla');
    bagla.classList.toggle('gizli', hesap || baglaniyor);
    bagla.disabled = kilitli || !arac;
    bagla.title = arac ? '' : t('internet.onceArac');
    metinYaz(bagla, istek === 'bagla' ? t('genel.baslatiliyor') : t('internet.bagla'));
    const kaldir = $('btnBaglantiKaldir');
    kaldir.classList.toggle('gizli', !hesap);
    kaldir.disabled = kilitli;
    metinYaz(kaldir, istek === 'sifirla' || surenIslem === 'sifirla' ? t('internet.kaldiriliyor') : t('internet.baglantiKaldir'));
    $('hesapTalep').classList.toggle('gizli', !baglaniyor);
    if (baglaniyor) {
      const url = talepBaglantisi();
      sonucYaz($('hesapBaglanti'), url);
      $('btnTalepAc').disabled = !url;
      $('btnTalepKopyala').disabled = !url;
      iptalDugmesi($('btnTalepIptal'), suruyor, mesgul);
      metinYaz($('hesapAdim'), adim || (url ? '' : t('internet.baglantiHazirlaniyor')));
    }
    sonucYaz($('hesapSonuc'), surenIslem || !k || k.asama !== 'hata' ? null
      : k.islem === 'bagla' && !hesap ? k.mesaj
      : k.islem === 'sifirla' && hesap ? k.mesaj
      : null);

    // 3. adım: aç/kapa (telefondan girenler de kullanabilir). Kurulum eksik olsa da açıksa kapatılabilir.
    const anahtar = $('internetAcik');
    if (!mesgul) anahtar.checked = acik;
    anahtar.disabled = !n || !bagli || mesgul || suruyor || (!acik && !hazir);
    const sunucu = bagli ? hal.durum.durum : null;
    // Sunucu yönetim süreci yokken (sunucu kapalı ya da sahipsiz) 'hata': playit aracı sahipsiz kalmış, tünel açık
    // olabilir. Ayar kapalı olsa da uyarı gösterilir; "Yeniden dene" bu durumda işe yaramaz (sunucu kapalı).
    const yetim = durum === 'hata' && (sunucu === 'kapali' || sunucu === 'sahipsiz');
    metinYaz($('internetDurum'), istek === 'ac' ? t('internet.aciliyor')
      : istek === 'kapat' ? t('internet.kapatiliyor')
      : !n ? (hal.internetHata ? t('genel.bilgiYok') : t('genel.okunuyor'))
      : yetim ? t('internet.yetim')
      : !acik && durum === 'hata' ? t('internet.kapaliSorun')
      : !acik && !hazir ? (hal.yerel ? t('internet.onceAdimlar') : t('internet.yalnizcaBilgisayar'))
      : !acik ? t('internet.kapaliAyniAg')
      : durum === 'acik' ? t('internet.acikFarkliAg')
      : durum === 'baslatiliyor' ? t('internet.acikHazirlaniyor')
      : durum === 'hata' ? t('internet.acikKurulamadi')
      : sunucu === 'calisiyor' ? t('internet.acikBirazdan')
      : sunucu === 'basliyor' ? t('internet.acikSunucuAciliyor')
      : sunucu === 'kapaniyor' ? t('internet.acikSunucuKapaniyor')
      : t('internet.acikSunucuKapali'));

    // Durum: arkadaşların yazacağı adres, son bilinen adres (sunucu kapalıyken), playit.gg iletisi, düğmeler.
    const adres = tn && tn.adres ? String(tn.adres) : null;
    const port = String(internetPortu(tn));
    const adresVar = acik && durum === 'acik' && !!adres;
    $('internetAdresKutu').classList.toggle('gizli', !adresVar);
    if (adresVar) {
      metinYaz($('internetAdres'), adres);
      metinYaz($('internetPort'), port);
    }
    sonucYaz($('internetSonAdres'), acik && durum === 'kapali' && adres
      ? t('internet.sonAdres', { adres, port }) : null);
    const mesaj = tn && tn.mesaj && (acik || durum === 'hata') ? String(tn.mesaj) : null;
    const mesajKutu = $('internetMesaj');
    if (mesaj) mesajKutu.className = 'mesaj ' + (durum === 'hata' ? 'hata' : durum === 'acik' ? 'uyari' : 'bilgi');
    sonucYaz(mesajKutu, mesaj);
    const site = acik && !!tn && typeof tn.webSitesi === 'string' && PLAYIT_SAYFASI.test(tn.webSitesi);
    const yenidenVar = acik && durum === 'hata' && !yetim;
    $('btnTunelSite').classList.toggle('gizli', !site);
    const yeniden = $('btnInternetYeniden');
    yeniden.classList.toggle('gizli', !yenidenVar);
    yeniden.disabled = !bagli || mesgul;
    metinYaz(yeniden, istek === 'yeniden' ? t('genel.gonderiliyor') : t('genel.yenidenDene'));
    $('internetDugmeler').classList.toggle('gizli', !site && !yenidenVar);
  }

  // Kurulum adımını başlatır (indir ya da bagla). Panel işlemi arka planda başlatıp hemen yanıt verir;
  // ilerleme ve sonuç /api/internet sorgulanarak izlenir.
  async function kurulumBaslat(istek, islem, yol) {
    if (hal.mesgul.has('internet')) return;
    const imza = kurulumImzasi(hal.internet && hal.internet.kurulum);
    await internetIstegi(istek, async () => {
      const s = await eylem(yol, {});
      if (s.tamam) hal.internetIzlenen = { islem, imza, bas: Date.now(), goruldu: false };
      return s;
    });
  }

  // Sürmekte olan indirmeyi ya da hesap bağlamayı durdurur; sonuç ("İptal edildi.") işlem bitince bildirilir.
  async function kurulumIptal() {
    if (hal.mesgul.has('internet') || hal.internetIptal) return;
    await internetIstegi('iptal', async () => {
      const s = await eylem('/api/internet/iptal', {}, true);
      if (s.tamam) hal.internetIptal = true;
      return s;
    });
  }

  // İnternet istekleri tek tek yapılır; bitince bilgi yeniden okunur, düğmeler ancak ondan sonra açılır.
  async function internetIstegi(istek, fn) {
    hal.mesgul.add('internet');
    hal.internetIslem = istek;
    internetCiz();
    try {
      return await fn();
    } finally {
      try {
        internetUygula(await al('/api/internet'));
      } catch (e) { /* bir sonraki turda yeniden denenir */ }
      hal.mesgul.delete('internet');
      hal.internetIslem = null;
      internetCiz();
      internetGorevi.simdi();   // sorgu aralığı yeni duruma göre (2 ya da 15 sn) yeniden kurulur
    }
  }

  // ------------------------------------------------------------ Konsol

  const konsol = $('konsol');

  // Yönetim sürecinin satırları Türkçede "[Yönetim <zaman>]", İngilizcede "[Manager <zaman>]" ile başlar (kayıt, yazıldığı
  // dilde kalır).
  const YONETIM_SATIRI = /^\[(Yönetim|Manager) /;

  function satirSinifi(s) {
    if (YONETIM_SATIRI.test(s)) return /HATA|ERROR/.test(s) ? 'h' : /UYARI|WARNING/.test(s) ? 'u' : 'y';
    if (/\bERROR\b|\bHATA\b/.test(s)) return 'h';
    if (/\bWARN/.test(s)) return 'u';
    if (/Player connected|Server started/.test(s)) return 'i';
    if (/Player disconnected/.test(s)) return 'c';
    return null;
  }

  // Oyunculara gönderilen mesajlar (tellraw) konsolda okunur biçimde gösterilir; kayıt dosyası değişmez.
  function satirGorunumu(s) {
    const m = /^(\[(?:Yönetim|Manager) [^\]]+\]) > tellraw @a (\{.*\})$/.exec(s);
    if (!m) return s;
    try {
      const metin = dizi(JSON.parse(m[2]).rawtext).map((p) => (p && p.text) || '').join('').replace(/§./g, '');
      return m[1] + ' ' + t('konsol.oyunculaMesaj') + metin;
    } catch (e) {
      return s;
    }
  }

  function logEkle(satirlar, bastan) {
    const altta = konsol.scrollHeight - konsol.scrollTop - konsol.clientHeight < 48;
    if (bastan) konsol.textContent = '';
    if (satirlar.length) {
      const bos = konsol.querySelector('.bos');
      if (bos) bos.remove();
      const parca = document.createDocumentFragment();
      for (const s of satirlar) {
        const e = el('div', { class: satirSinifi(s) }, satirGorunumu(s));
        if (e.textContent !== s) e.dataset.ham = s;   // dil değişince görünüm yeniden kurulur
        parca.append(e);
      }
      konsol.append(parca);
      while (konsol.childElementCount > 1500) konsol.firstElementChild.remove();
    }
    if (!konsol.childElementCount) {
      konsol.append(el('div', { class: 'bos' }, t('konsol.bos')));
    }
    if (altta || bastan) konsol.scrollTop = konsol.scrollHeight;
  }

  // ------------------------------------------------------------ Dünyalar

  function dunyaCiz() {
    const w = hal.dunyalar;
    const kapali = sunucuKapali();
    $('formDunya').querySelector('button').disabled = !kapali || hal.mesgul.has('dunya');
    const bilgi = $('dunyaBilgi');
    bilgi.textContent = kapali ? ''
      : guncellemeSuruyor() ? t('dunya.guncellemeSurerken')
      : bakimSuruyor() ? t('dunya.bakimda')
      : !baglanti() ? t('dunya.baglantiBekleniyor')
      : t('dunya.onceKapat');
    bilgi.classList.toggle('gizli', kapali);
    if (!w) return;

    const acik = baglanti() && ['calisiyor', 'basliyor', 'kapaniyor'].includes(hal.durum.durum);
    const ul = $('dunyaListe');
    zamanlariYenile(ul);
    const imza = JSON.stringify([w, kapali, acik]);
    if (ul.dataset.imza === imza) return;
    ul.dataset.imza = imza;
    odakKoruyarakCiz([ul], () => {
      ul.textContent = '';
      if (w.bekleyenYeni) {
        ul.append(el('li', { class: 'dunya aktif' },
          el('div', { class: 'govde' },
            el('div', { class: 'ad' }, w.bekleyenYeni, ' ', el('span', { class: 'etiket yeni' }, t('dunya.yeniEtiket'))),
            el('div', { class: 'alt' }, [t('dunya.ilkAcilista'), ayarMetni(w.mod, w.zorluk), w.tohum ? t('dunya.tohumMetni', { tohum: w.tohum }) : null]
              .filter(Boolean).join(' · '))),
          el('span', { class: 'etiket acik' }, t('dunya.secili'))));
      }
      for (const x of dizi(w.dunyalar)) {
        const ayar = x.aktif ? { mod: w.mod, zorluk: w.zorluk } : x.ayar;
        const sag = x.aktif
          ? el('span', { class: 'etiket acik' }, acik ? t('dunya.acik') : t('dunya.secili'))
          : el('button', {
            class: 'dugme ikincil kucuk',
            disabled: !kapali,
            title: kapali ? t('dunya.secBaslik') : t('dunya.onceSunucuyuKapat'),
            'data-anahtar': x.klasor,
            onclick: () => dunyaSec(x)
          }, t('dunya.sec'));
        ul.append(el('li', { class: 'dunya' + (x.aktif ? ' aktif' : '') },
          el('div', { class: 'govde' },
            el('div', { class: 'ad' }, x.ad, x.ad !== x.klasor ? el('span', { class: 'alt' }, t('dunya.klasor', { klasor: x.klasor })) : null),
            el('div', { class: 'alt' }, boyutMetni(x.bayt, x.boyutMB) + t('dunya.sonOynanma'),
              el('span', { 'data-zaman': x.sonDegisiklik }, goreli(x.sonDegisiklik)),
              ayar ? ' · ' + ayarMetni(ayar.mod, ayar.zorluk) : null)),
          sag));
      }
      if (!ul.childElementCount) ul.append(el('li', { class: 'bos' }, t('dunya.yok')));
    });
  }

  async function dunyaSec(x) {
    const tamam = await sor(t('dunya.secSoru', { ad: x.ad }), t('dunya.secSoruMetin'), t('dunya.sec'));
    if (!tamam) return;
    await eylem('/api/dunya/sec', { klasor: x.klasor });
    dunyaGorevi.simdi();
  }

  // ------------------------------------------------------------ Sürüm

  function surumCiz() {
    const s = hal.surum;
    if (!s) return;
    const kapali = sunucuKapali();
    const kart = $('kartSurum');
    const bakim = bakimSuruyor();
    const imza = JSON.stringify([s, kapali, bakim, hal.mesgul.has('guncelle'), hal.yerel, Math.floor(Date.now() / 60000)]);
    if (kart.dataset.imza === imza) return;
    kart.dataset.imza = imza;

    $('sKurulu').textContent = s.kurulu || t('surum.bilinmiyor');
    const kararli = $('sKararli');
    kararli.textContent = '';
    kararli.append(s.kararli || '—');
    if (s.guncellemeVar) kararli.append(' ', el('span', { class: 'etiket uyari' }, t('surum.yeniEtiket')));
    else if (s.kararli && s.kararli === s.kurulu) kararli.append(' ', el('span', { class: 'etiket acik' }, t('surum.kuruluEtiket')));
    $('sOnizleme').textContent = s.onizleme || '—';
    $('sKontrol').textContent = s.sonKontrol ? goreli(s.sonKontrol) : t('surum.henuzYapilmadi');

    const kutu = $('sGuncelle');
    kutu.textContent = '';
    const g = s.guncelleme;
    if (s.hata) kutu.append(el('p', { class: 'mesaj hata' }, s.hata));
    if (g && g.suruyor) {
      const yuzde = g.Yuzde == null ? null : Math.max(0, Math.min(100, Number(g.Yuzde)));
      kutu.append(el('div', { class: 'ilerleme' },
        el('div', { class: 'ilerleme-ust' },
          el('span', null, g.Asama || t('surum.guncelleniyor')),
          el('span', { class: 'soluk' }, yuzde == null ? '' : '%' + Math.round(yuzde))),
        el('progress', { max: '100', value: yuzde == null ? null : String(yuzde), 'aria-label': t('surum.ilerleme') })));
      return;
    }
    if (g && g.Durum === 'calisiyor' && !g.suruyor) {
      kutu.append(el('p', { class: 'mesaj hata' }, t('surum.yaridaKaldi')));
    } else if (g && g.Durum === 'hata' && yakin(g.Bitis, 72)) {
      kutu.append(el('p', { class: 'mesaj hata' }, t('surum.yapilamadi', { mesaj: g.Mesaj || t('surum.bilinmeyenHata') })));
    } else if (g && g.Durum === 'bitti' && g.Yeni && yakin(g.Bitis, 72)) {
      const ne = g.Eski && g.Eski !== g.Yeni ? t('surum.guncellendi', { eski: g.Eski, yeni: g.Yeni }) : t('surum.yenidenKuruldu', { yeni: g.Yeni });
      kutu.append(el('p', { class: 'mesaj tamam' }, ne + ' (' + goreli(g.Bitis) + ').'));
    }
    if (s.guncellemeVar) {
      // Güncelleme yalnızca sunucu bilgisayarındaki panelden başlatılabilir (telefonda düğme yok).
      const dugme = hal.yerel ? el('button', {
        class: 'dugme birincil',
        disabled: !kapali || hal.mesgul.has('guncelle'),
        onclick: guncelle
      }, hal.mesgul.has('guncelle') ? t('genel.baslatiliyor') : t('surum.guncelleDugme')) : null;
      kutu.append(el('div', { class: 'guncelle-kutu' },
        el('p', null, t('surum.yeniCiktiBas'), el('b', null, s.kararli), t('surum.yeniCiktiSon')),
        dugme,
        el('p', { class: 'not' }, !hal.yerel
          ? t('surum.yalnizcaBilgisayar')
          : kapali
          ? t('surum.onceYedek')
          : bakim ? t('surum.bakimda')
          : t('surum.onceKapat'))));
    } else if (s.kurulu && s.kararli && !s.hata) {
      kutu.append(el('p', { class: 'mesaj tamam' }, t('surum.enSonda')));
    }

    const ul = $('sGecmis');
    ul.textContent = '';
    for (const x of dizi(s.gecmis)) {
      ul.append(el('li', null,
        el('span', { class: 'mono' }, x.surum),
        el('span', { class: 'etiket' + (x.tur === 'kararli' ? ' acik' : '') }, turAdi(x.tur)),
        x.surum === s.kurulu ? el('span', { class: 'etiket yeni' }, t('surum.kuruluEtiket')) : null,
        el('span', { class: 'sag soluk', title: tamTarih(x.ilkGorulme) }, t('surum.ilkGorulme', { zaman: goreli(x.ilkGorulme) }))));
    }
    if (!ul.childElementCount) ul.append(el('li', { class: 'bos' }, t('surum.kayitYok')));
  }

  async function guncelle() {
    const s = hal.surum;
    const tamam = await sor(t('surum.soru'), t('surum.soruMetin', { eski: s.kurulu || '?', yeni: s.kararli }), t('surum.guncelle'));
    if (!tamam) return;
    hal.mesgul.add('guncelle');
    surumCiz();
    try {
      await eylem('/api/guncelle', {});
    } finally {
      hal.mesgul.delete('guncelle');
      surumGorevi.simdi();
    }
  }

  // ------------------------------------------------------------ Yedekler

  function yedekCiz() {
    const y = hal.yedekler;
    if (!y) return;
    const liste = dizi(y.yedekler);
    const ul = $('yedekListe');
    const bagli = baglanti();
    const guncelleme = guncellemeSuruyor();
    const bakim = bakimSuruyor();
    const kapali = sunucuKapali() && !guncelleme;
    zamanlariYenile(ul);
    const imza = JSON.stringify([liste, bagli, kapali, guncelleme, bakim, hal.geriYuklenen, hal.guvenlikYedegi]);
    if (ul.dataset.imza === imza) return;
    ul.dataset.imza = imza;
    odakKoruyarakCiz([ul], () => {
      ul.textContent = '';
      for (const x of liste) {
        const dunyalar = dizi(x.dunyalar).filter(Boolean);
        const alt = [];
        if (Array.isArray(x.dunyalar)) {
          alt.push(dunyalar.length === 1 ? t('yedek.dunyaTek', { ad: dunyalar[0] })
            : dunyalar.length ? t('yedek.dunyaSayi', { n: dunyalar.length }) : t('yedek.dunyaYok'));
        }
        alt.push(boyutMetni(x.bayt, x.boyutMB));
        const neden = !dunyalar.length ? t('yedek.nedenDunyaYok')
          : bakim ? t('yedek.nedenSuruyor')
          : !bagli ? t('yedek.nedenBaglanti')
          : guncelleme ? t('yedek.nedenGuncelleme')
          : !kapali ? t('dunya.onceSunucuyuKapat')
          : null;
        ul.append(el('li', null,
          el('div', { class: 'govde' },
            el('div', { title: tamTarih(x.tarih) }, el('span', { 'data-zaman': x.tarih }, goreli(x.tarih)),
              x.ad === hal.guvenlikYedegi
                ? [' ', el('span', { class: 'etiket yeni', title: t('yedek.oncesiBaslik') }, t('yedek.oncesi'))]
                : null),
            el('div', { class: 'alt', title: dunyalar.length > 1 ? dunyalar.join(', ') : null }, alt.join(' · '))),
          el('button', {
            type: 'button',
            class: 'dugme ikincil kucuk',
            disabled: !!neden,
            title: neden || t('yedek.geriYukleBaslik'),
            'data-anahtar': x.ad,
            onclick: () => geriYukle(x)
          }, bakim && hal.geriYuklenen === x.ad ? t('yedek.geriYukleniyor') : t('yedek.geriYukle'))));
      }
      if (!liste.length) ul.append(el('li', { class: 'bos' }, t('yedek.yok')));
    });
    // Geri yüklenen yedek, sırası gelse de bir sonraki yedeğe kadar silinmez: sınırın bir fazlası görülebilir.
    const enFazla = y.enFazla || 10;
    const fazla = liste.length - enFazla;
    const sayac = $('yedekSayac');
    sayac.textContent = Math.min(liste.length, enFazla) + ' / ' + enFazla + (fazla > 0 ? t('yedek.korunan', { n: fazla }) : '');
    sayac.title = fazla > 0 ? t('yedek.korunanBaslik') : '';
  }

  async function geriYukle(x) {
    const dunyalar = dizi(x.dunyalar).filter(Boolean);
    if (!dunyalar.length || !sunucuKapali() || guncellemeSuruyor()) return;
    const y = hal.yedekler || {};
    const enFazla = y.enFazla || 10;
    let metin = t('yedek.soruMetin', { tarih: tamTarih(x.tarih) || x.ad });
    const tumu = dizi(y.yedekler);
    if (tumu.length >= enFazla) {
      // Liste yeniden eskiye sıralı; geri yüklenen yedek (en eskisi olsa da) bir sonraki yedeğe kadar silinmez.
      metin += tumu[tumu.length - 1] && tumu[tumu.length - 1].ad === x.ad
        ? t('yedek.enEskiKorunur', { n: enFazla })
        : t('yedek.enEskiSilinir', { n: enFazla });
    }
    const dunya = await sor(t('yedek.soru'), metin, t('yedek.geriYukle'), true, {
      etiket: t('yedek.secimEtiket'),
      secenekler: dunyalar.map((ad) => ({ deger: ad, metin: ad === x.aktifDunya ? t('yedek.seciliOlan', { ad }) : ad })),
      secili: dunyalar.includes(x.aktifDunya) ? x.aktifDunya : dunyalar[0]
    });
    if (!dunya || !sunucuKapali() || guncellemeSuruyor()) return;
    hal.mesgul.add('geriyukle');
    hal.geriYuklenen = x.ad;
    durumCiz();
    dunyaCiz();
    surumCiz();
    let yanitGeldi = false;
    try {
      // Yanıt, geri yükleme bitince gelir (büyük dünyalarda birkaç dakika sürebilir).
      const s = await gonder('/api/yedek/geri-yukle', { ad: x.ad, dunya });
      yanitGeldi = true;
      bildir(s.mesaj || (s.tamam ? t('yedek.tamam') : t('yedek.yapilamadi')), !s.tamam);
      if (s.tamam && s.guvenlikYedegi) hal.guvenlikYedegi = s.guvenlikYedegi;
    } catch (e) {
      // Yanıt gelmediyse işlem sürüyor olabilir; satır, durum "bitti" diyene kadar "Geri yükleniyor…" kalır.
      bildir(t('yedek.yanitYok'), true);
    } finally {
      hal.mesgul.delete('geriyukle');
      if (yanitGeldi) hal.geriYuklenen = null;
      durumCiz();
      dunyaCiz();
      surumCiz();
      durumGorevi.simdi();
      yedekGorevi.simdi();
      dunyaGorevi.simdi();
      setTimeout(() => logGorevi.simdi(), 400);
    }
  }

  // ------------------------------------------------------------ Telefondan erişim (yalnızca sunucu bilgisayarında)

  const PIN_KALIBI = /^[0-9]{6,10}$/;

  function pinHatasi(pin1, pin2) {
    if (!PIN_KALIBI.test(pin1)) return t('pin.kalip');
    if (pin1 !== pin2) return t('pin.ayniDegil');
    return null;
  }

  function telefonCiz() {
    const kart = $('kartTelefon');
    const gorunur = hal.yerel === true && !hal.telefonDesteksiz;
    kart.classList.toggle('gizli', !gorunur);
    if (!gorunur) return;
    const tf = hal.telefon;
    const bagli = baglanti();
    const mesgul = hal.mesgul.has('telefon');
    const islem = hal.telefonIslem;
    const acik = !!(tf && tf.acik);

    // İşlem sürerken (soru penceresi dahil) anahtar kullanıcının bıraktığı konumda kalır.
    const anahtar = $('telefonAcik');
    if (!mesgul) anahtar.checked = acik;
    anahtar.disabled = !tf || !bagli || mesgul;
    // Ayar açık ama panel şu an yalnızca 127.0.0.1'de dinliyor (açılışta ağa açılamadı): telefonlar bağlanamaz. Panel bu
    // bilgiyi vermiyorsa (eski sürüm) uyarı gösterilmez.
    const agKapali = acik && tf.dinleniyor === false;
    const kuralYok = acik && tf.kural === false;
    const durum = $('telefonDurum');
    durum.textContent = islem === 'ac' ? t('telefon.aciliyor')
      : islem === 'kapat' ? t('telefon.kapatiliyor')
      : !tf ? (hal.telefonHata ? t('genel.bilgiYok') : t('genel.okunuyor'))
      : agKapali ? t('telefon.agKapali')
      : kuralYok ? t('telefon.kuralYok')
      : acik ? t('telefon.acik')
      : !tf.pinVar ? t('telefon.kapaliPinYok')
      : t('telefon.kapali');
    durum.classList.toggle('hata-metin', (agKapali || kuralYok) && !islem);

    // Telefonda açılacak adres(ler) ve seçili adresin (önce ilkinin) QR kodu; yalnızca açıkken ve panel ağdan
    // ulaşılabilirken. Birden fazla adres varsa (ör. VPN) ilki telefonların ağında olmayabilir: her adresin QR kodu seçilebilir.
    $('telefonAdresKutu').classList.toggle('gizli', !acik || agKapali);
    const adresler = acik && !agKapali ? dizi(tf.adresler).filter(Boolean) : [];
    const ul = $('telefonAdresler');
    const imza = JSON.stringify(adresler);
    if (ul.dataset.imza !== imza) {
      ul.dataset.imza = imza;
      const birdenFazla = adresler.length > 1;
      odakKoruyarakCiz([ul], () => {
        ul.textContent = '';
        for (const a of adresler) {
          ul.append(el('li', null,
            el('span', { class: 'buyuk-adres mono' }, a),
            el('button', {
              type: 'button',
              class: 'dugme ikincil kucuk',
              title: t('genel.adresiKopyala'),
              'aria-label': t('telefon.adresKopyalaEtiket', { adres: a }),
              'data-anahtar': 'kopyala ' + a,
              onclick: () => kopyala(a, t('telefon.adresKopyalandi', { adres: a }))
            }, t('genel.kopyala')),
            birdenFazla ? el('button', {
              type: 'button',
              class: 'dugme ikincil kucuk',
              title: t('telefon.qrBaslik'),
              'aria-label': t('telefon.qrEtiket', { adres: a }),
              'aria-pressed': 'false',
              'data-anahtar': 'qr ' + a,
              'data-qr': a,
              onclick: () => qrSec(a)
            }, t('telefon.qr')) : null));
        }
        if (!adresler.length) ul.append(el('li', { class: 'bos' }, t('telefon.adresYok')));
      });
      $('telefonAdresNot').classList.toggle('gizli', !birdenFazla);
      qrSec(adresler.includes(hal.telefonQr) ? hal.telefonQr : adresler[0]);
    }

    const pinDurum = $('pinDurum');
    pinDurum.textContent = !tf ? '' : tf.pinVar ? t('telefon.pinVar') : t('telefon.pinYok');
    pinDurum.className = tf && !tf.pinVar ? 'uyari-metin' : '';
    const pinDugme = $('btnPinKaydet');
    pinDugme.disabled = !tf || !bagli || mesgul;
    pinDugme.textContent = islem === 'pin' ? t('genel.kaydediliyor') : tf && tf.pinVar ? t('telefon.pinDegistir') : t('telefon.pinBelirle');

    const n = tf ? Number(tf.oturumSayisi) || 0 : 0;
    $('telefonOturum').textContent = !tf ? '—' : n ? t('telefon.oturumSayisi', { n }) : t('telefon.oturumYok');
    const oturumDugme = $('btnOturumKapat');
    // Sayı birkaç saniye eski olabilir (bir telefon az önce girmiş olabilir): erişim açıkken düğme hep kullanılabilir,
    // basılınca sayı yeniden okunur. Erişim kapalıyken hiçbir oturum geçerli değildir.
    oturumDugme.disabled = !tf || !bagli || mesgul || (!n && !acik);
    oturumDugme.textContent = islem === 'oturum' ? t('telefon.oturumKapatiliyor') : t('telefon.oturumKapat');
  }

  // QR kodu çizilecek adresi seçer; satırlardaki "QR kodu" düğmeleri yerinde işaretlenir (liste yeniden çizilmez).
  function qrSec(adres) {
    hal.telefonQr = adres || null;
    for (const b of $('telefonAdresler').querySelectorAll('button[data-qr]')) {
      const secili = b.dataset.qr === adres;
      b.classList.toggle('secili', secili);
      b.setAttribute('aria-pressed', secili ? 'true' : 'false');
    }
    qrCiz(adres);
  }

  // Telefon bilgisini hemen yeniden okur (ör. soru sorulmadan önce oturum sayısı güncel olsun); okunamazsa eldeki kalır.
  // Okurken kilitlenen düğmeden düşen odak geri verilir (ardından açılan soru penceresi kapanınca da oraya dönülür).
  async function telefonYenile() {
    const odak = odakKaydet();
    hal.mesgul.add('telefon');
    telefonCiz();
    try {
      hal.telefon = await al('/api/telefon');
      hal.telefonHata = false;
    } catch (e) { /* eldeki bilgiyle devam edilir */ }
    hal.mesgul.delete('telefon');
    telefonCiz();
    odakGeriVer(odak);
    return hal.telefon;
  }

  // Telefon işlemleri tek tek yapılır; bitince bilgi yeniden okunur, düğmeler ancak ondan sonra açılır.
  async function telefonIslemi(islem, fn) {
    hal.mesgul.add('telefon');
    hal.telefonIslem = islem;
    telefonCiz();
    try {
      return await fn();
    } finally {
      try {
        hal.telefon = await al('/api/telefon');
        hal.telefonHata = false;
      } catch (e) { /* bir sonraki turda yeniden denenir */ }
      hal.mesgul.delete('telefon');
      hal.telefonIslem = null;
      telefonCiz();
    }
  }

  // Adresin QR kodunu SVG olarak çizer (koyu modüller tek bir yol); telefonun kamerası okuyunca adres açılır.
  function qrCiz(adres) {
    const kutu = $('telefonQr');
    kutu.textContent = '';
    const m = adres ? qrMatris(adres) : null;
    kutu.classList.toggle('gizli', !m);
    if (!m) return;
    const SVG = 'http://www.w3.org/2000/svg';
    const boyut = m.length + 8; // her yanda okuyucuların beklediği 4 modüllük boşluk
    const svg = document.createElementNS(SVG, 'svg');
    svg.setAttribute('viewBox', '0 0 ' + boyut + ' ' + boyut);
    svg.setAttribute('class', 'qr-resim');
    svg.setAttribute('role', 'img');
    svg.setAttribute('aria-label', t('telefon.qrEtiket', { adres }));
    svg.setAttribute('shape-rendering', 'crispEdges');
    const zemin = document.createElementNS(SVG, 'rect');
    zemin.setAttribute('width', String(boyut));
    zemin.setAttribute('height', String(boyut));
    zemin.setAttribute('fill', '#fff');
    let d = '';
    m.forEach((satir, r) => satir.forEach((v, c) => {
      if (v) d += 'M' + (c + 4) + ' ' + (r + 4) + 'h1v1h-1z';
    }));
    const yol = document.createElementNS(SVG, 'path');
    yol.setAttribute('d', d);
    yol.setAttribute('fill', '#000');
    svg.append(zemin, yol);
    kutu.append(svg, el('span', { class: 'alt' }, t('telefon.kameraOkut')), el('span', { class: 'alt mono' }, adres));
  }

  // ------------------------------------------------------------ QR kodu
  // Kısa adresler için küçük bir QR kodlayıcı (ISO/IEC 18004): bayt kipi, hata düzeltme düzeyi M, sürüm 1–4
  // (en fazla 62 bayt). Modül matrisini (satır dizileri; 1 = koyu) döner, sığmazsa null. maske verilmezse
  // standarttaki ceza puanı en düşük olan maske seçilir.
  function qrMatris(metin, maske) {
    const BLOK = [null, [1, 16, 10], [1, 28, 16], [1, 44, 26], [2, 32, 18]]; // [blok, bloktaki veri, bloktaki düzeltme]
    const bayt = Array.from(new TextEncoder().encode(metin));
    let s = 1;
    while (s <= 4 && bayt.length > BLOK[s][0] * BLOK[s][1] - 2) s++;
    if (s > 4) return null;
    const [blokSayisi, veriSayisi, ecSayisi] = BLOK[s];
    const kapasite = blokSayisi * veriSayisi;

    // Veri: kip 0100, 8 bit uzunluk, baytlar, en fazla 4 bit sıfır, bayta tamamlama, dolgu baytları EC 11.
    const bitler = [];
    const yaz = (deger, uzunluk) => {
      for (let i = uzunluk - 1; i >= 0; i--) bitler.push((deger >>> i) & 1);
    };
    yaz(4, 4);
    yaz(bayt.length, 8);
    for (const b of bayt) yaz(b, 8);
    yaz(0, Math.min(4, kapasite * 8 - bitler.length));
    while (bitler.length % 8) bitler.push(0);
    const veri = [];
    for (let i = 0; i < bitler.length; i += 8) veri.push(bitler.slice(i, i + 8).reduce((a, b) => a * 2 + b, 0));
    for (let p = 0xec; veri.length < kapasite; p ^= 0xec ^ 0x11) veri.push(p);

    // Reed-Solomon hata düzeltme baytları: GF(256), indirgeme çokterimlisi 0x11d, üreteç kökleri 2^0 ... 2^(n-1).
    const us = [];
    const log = [];
    for (let i = 0, x = 1; i < 255; i++, x = (x << 1) ^ (x & 128 ? 0x11d : 0)) {
      us[i] = x;
      log[x] = i;
    }
    const carp = (a, b) => (a && b ? us[(log[a] + log[b]) % 255] : 0);
    let uretec = [1];
    for (let i = 0; i < ecSayisi; i++) {
      const y = uretec.concat(0);
      for (let j = 1; j < y.length; j++) y[j] ^= carp(uretec[j - 1], us[i]);
      uretec = y;
    }
    const duzeltme = (v) => {
      const k = v.concat(new Array(ecSayisi).fill(0));
      for (let i = 0; i < v.length; i++) {
        const c = k[i];
        if (c) for (let j = 0; j < uretec.length; j++) k[i + j] ^= carp(uretec[j], c);
      }
      return k.slice(v.length);
    };
    const bloklar = [];
    for (let b = 0; b < blokSayisi; b++) bloklar.push(veri.slice(b * veriSayisi, (b + 1) * veriSayisi));
    const ecler = bloklar.map(duzeltme);
    const kodlar = [];
    for (let i = 0; i < veriSayisi; i++) for (const v of bloklar) kodlar.push(v[i]);
    for (let i = 0; i < ecSayisi; i++) for (const e of ecler) kodlar.push(e[i]);

    // Sabit desenler: üç konum işareti (çevresindeki açık şeritle), zamanlama çizgileri, hizalama işareti.
    const n = 17 + 4 * s;
    const m = Array.from({ length: n }, () => new Array(n).fill(0));
    const sabit = Array.from({ length: n }, () => new Array(n).fill(false));
    const koy = (r, c, v) => {
      m[r][c] = v ? 1 : 0;
      sabit[r][c] = true;
    };
    for (const [r0, c0] of [[0, 0], [0, n - 7], [n - 7, 0]]) {
      for (let r = -1; r <= 7; r++) {
        for (let c = -1; c <= 7; c++) {
          const d = Math.max(Math.abs(r - 3), Math.abs(c - 3));
          if (r0 + r >= 0 && r0 + r < n && c0 + c >= 0 && c0 + c < n) koy(r0 + r, c0 + c, d !== 2 && d !== 4);
        }
      }
    }
    for (let i = 8; i < n - 8; i++) {
      koy(6, i, i % 2 === 0);
      koy(i, 6, i % 2 === 0);
    }
    if (s > 1) {
      for (let r = -2; r <= 2; r++) {
        for (let c = -2; c <= 2; c++) koy(n - 7 + r, n - 7 + c, Math.max(Math.abs(r), Math.abs(c)) !== 1);
      }
    }
    // Biçim bilgisi (düzey M = 00 ve maske, BCH(15,5), XOR 0x5412) iki kopya halinde; ayrıca hep koyu olan modül.
    const bicimYaz = (k) => {
      let r = k;
      for (let i = 0; i < 10; i++) r = (r << 1) ^ ((r >>> 9) * 0x537);
      const b = ((k << 10) | r) ^ 0x5412;
      const bit = (i) => (b >>> i) & 1;
      for (let i = 0; i < 6; i++) koy(i, 8, bit(i));
      koy(7, 8, bit(6));
      koy(8, 8, bit(7));
      koy(8, 7, bit(8));
      for (let i = 9; i < 15; i++) koy(8, 14 - i, bit(i));
      for (let i = 0; i < 8; i++) koy(8, n - 1 - i, bit(i));
      for (let i = 8; i < 15; i++) koy(n - 15 + i, 8, bit(i));
      koy(n - 8, 8, 1);
    };
    bicimYaz(0);

    // Veri bitleri: sağ alttan başlayıp iki sütunluk şeritler halinde yukarı/aşağı (6. sütun atlanır).
    let i = 0;
    for (let sag = n - 1; sag >= 1; sag -= 2) {
      if (sag === 6) sag = 5;
      const yukari = ((sag + 1) & 2) === 0;
      for (let d = 0; d < n; d++) {
        const r = yukari ? n - 1 - d : d;
        for (let c = sag; c > sag - 2; c--) {
          if (sabit[r][c]) continue;
          m[r][c] = i < kodlar.length * 8 ? (kodlar[i >>> 3] >>> (7 - (i & 7))) & 1 : 0;
          i++;
        }
      }
    }

    const MASKE = [
      (r, c) => (r + c) % 2 === 0,
      (r) => r % 2 === 0,
      (r, c) => c % 3 === 0,
      (r, c) => (r + c) % 3 === 0,
      (r, c) => (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0,
      (r, c) => (r * c) % 2 + (r * c) % 3 === 0,
      (r, c) => ((r * c) % 2 + (r * c) % 3) % 2 === 0,
      (r, c) => ((r + c) % 2 + (r * c) % 3) % 2 === 0
    ];
    const uygula = (k) => {
      for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (!sabit[r][c] && MASKE[k](r, c)) m[r][c] ^= 1;
    };
    // Ceza puanı: 5+ aynı renk dizisi, 2x2 aynı renk blok, konum işaretine benzeyen 1:1:3:1:1 dizisi, koyu oranı.
    const DESEN = [1, 0, 1, 1, 1, 0, 1];
    const ceza = () => {
      let p = 0;
      let koyu = 0;
      for (let a = 0; a < n; a++) {
        for (const yatay of [true, false]) {
          const v = (b) => (b < 0 || b >= n ? 0 : yatay ? m[a][b] : m[b][a]);
          let uzunluk = 1;
          for (let b = 1; b <= n; b++) {
            if (b < n && v(b) === v(b - 1)) uzunluk++;
            else {
              if (uzunluk >= 5) p += uzunluk - 2;
              uzunluk = 1;
            }
          }
          for (let b = 0; b + 7 <= n; b++) {
            if (!DESEN.every((x, k) => v(b + k) === x)) continue;
            const acik = (bas) => [0, 1, 2, 3].every((k) => v(bas + k) === 0);
            if (acik(b - 4) || acik(b + 7)) p += 40;
          }
        }
        for (let b = 0; b < n; b++) {
          koyu += m[a][b];
          if (a + 1 < n && b + 1 < n && m[a][b] === m[a][b + 1] && m[a][b] === m[a + 1][b] && m[a][b] === m[a + 1][b + 1]) p += 3;
        }
      }
      return p + Math.floor(Math.abs(koyu * 20 / (n * n) - 10)) * 10;
    };
    if (maske == null) {
      let enIyi = Infinity;
      for (let k = 0; k < 8; k++) {
        uygula(k);
        bicimYaz(k);
        const p = ceza();
        if (p < enIyi) {
          enIyi = p;
          maske = k;
        }
        uygula(k);
      }
    }
    uygula(maske);
    bicimYaz(maske);
    return m;
  }

  // ------------------------------------------------------------ Giriş (telefondan erişim)

  // Paneli telefondan açan, oturumu olmayan kullanıcıya panel yerine PIN ekranı gösterilir.
  // neden: 'baslangic' (sayfa açılırken), 'oturum' (sonradan 401 geldi), 'kapali' (telefondan erişim kapalı). Form her
  // zaman kullanılabilir: erişim kapalıyken giriş panelin nedenini yazdığı bir hatayla döner, açılınca da girilebilir.
  function girisGoster(neden) {
    const ilk = !hal.girisGerekli;
    hal.girisGerekli = true;
    document.body.classList.add('giris-modu');
    $('giris').classList.remove('gizli');
    girisBasligiYaz();
    const soru = $('soru');
    if (soru.open) soru.close();
    if (!ilk) return;
    const kapali = neden === 'kapali';
    hal.girisNeden = neden;
    girisAciklamasiYaz();
    $('girisHata').textContent = '';
    if (!kapali) $('girPin').focus();
  }

  function girisBasligiYaz() {
    document.title = t('sayfa.ad') + ' · ' + t('giris.dugme');
  }

  function girisAciklamasiYaz() {
    const neden = hal.girisNeden;
    $('girisAciklama').textContent = neden === 'kapali' ? t('giris.kapali')
      : neden === 'oturum' ? t('giris.oturum')
      : t('giris.baslangic');
  }

  // ------------------------------------------------------------ Görevler

  const oyuncuImzasi = (d) => dizi(d && d.oyuncular).map((o) => o.ad).join('\n');

  const durumGorevi = gorev(async () => {
    let d;
    try {
      d = await al('/api/durum');
    } catch (e) {
      if (!e.girisGerekli) {
        hal.kopuk++;
        if (hal.kopuk === 2) durumCiz();
      }
      throw e;
    }
    const onceki = hal.durum;
    const yenidenBaglandi = hal.kopuk >= 2;
    hal.kopuk = 0;
    hal.durum = d;
    if (d.internet) hal.tunel = d.internet;
    // Panel yeniden başlatıldıysa yeni sürüm olabilir: internetten katılımı bilmeyen panele bir kez daha sorulur.
    if (yenidenBaglandi && hal.internetDesteksiz) hal.internetYokla = true;
    hal.eskiOturum = d.eskiOturum && d.durum === 'kapali' ? hal.eskiOturum + 1 : 0;
    if (!d.bakimSuruyor && !hal.mesgul.has('geriyukle')) hal.geriYuklenen = null;
    durumCiz();
    const degisti = !onceki || yenidenBaglandi || onceki.durum !== d.durum ||
      onceki.guncellemeSuruyor !== d.guncellemeSuruyor || !!onceki.bakimSuruyor !== !!d.bakimSuruyor;
    if (degisti) {
      oyuncuGorevi.simdi();
      dunyaGorevi.simdi();
      yedekGorevi.simdi();
      surumGorevi.simdi();
      logGorevi.simdi();
      ayarGorevi.simdi();
      yonetimGorevi.simdi();
      izinGorevi.simdi();
      internetGorevi.simdi();
      if (hal.yerel) telefonGorevi.simdi();
      if (d.durum === 'calisiyor') kurallariYukle(false);
      else hal.kurallar = null;
    } else {
      if (oyuncuImzasi(onceki) !== oyuncuImzasi(d)) {
        oyuncuGorevi.simdi();
        konumGorevi.simdi();
        izinGorevi.simdi();   // "Tanınan oyuncular" ve sunucunun listeye yazdığı xuid'ler değişmiş olabilir
      }
      if (!!onceki.izinListesi !== !!d.izinListesi) izinGorevi.simdi();
      if (onceki.otoKapanmaDakika !== d.otoKapanmaDakika) yonetimGorevi.simdi();
      // İnternetten katılım açıldı/kapandı ya da tünelin durumu değişti: sorgu aralığı da (2/15 sn) yeniden kurulur.
      const ei = onceki.internet || {};
      const yi = d.internet || {};
      if (ei.durum !== yi.durum || !!ei.acik !== !!yi.acik) internetGorevi.simdi();
    }
  }, () => (hal.kopuk ? 3000 : document.hidden ? 10000 : 2000));

  const logGorevi = gorev(async () => {
    if (document.hidden && hal.log.konum >= 0) return;
    const r = await al('/api/log?dosya=' + encodeURIComponent(hal.log.dosya) + '&konum=' + hal.log.konum);
    if (!r.dosya) {
      if (!hal.log.bos) {
        logEkle([], true);
        hal.log = { dosya: '', konum: -1, bos: true };
      }
      return;
    }
    const satirlar = dizi(r.satirlar);
    if (r.bastan || satirlar.length) logEkle(satirlar, r.bastan);
    hal.log = { dosya: r.dosya, konum: r.konum, bos: false };
  }, () => (document.hidden ? 5000 : 1500));

  const oyuncuGorevi = gorev(async () => {
    if (document.hidden && hal.gecmis.length) return;
    const r = await al('/api/oyuncular');
    hal.gecmis = dizi(r.oyuncular);
    gecmisCiz();
  }, () => 10000);

  // Oyuncu konumları yalnızca panel açıkken ve biri bağlıyken istenir (sunucuya yük bindirmez).
  const konumGorevi = gorev(async () => {
    if (document.hidden || !sunucuHazir() || !dizi(hal.durum.oyuncular).length) return;
    await gonder('/api/konum', {});
    setTimeout(() => durumGorevi.simdi(), 800);
  }, () => 4000);

  const dunyaGorevi = gorev(async () => {
    if (document.hidden && hal.dunyalar) return;
    hal.dunyalar = await al('/api/dunyalar');
    dunyaCiz();
  }, () => 30000);

  const surumGorevi = gorev(async () => {
    if (document.hidden && hal.surum && !guncellemeSuruyor()) return;
    hal.surum = await al('/api/surum');
    surumCiz();
  }, () => (guncellemeSuruyor() ? 1500 : 300000));

  const yedekGorevi = gorev(async () => {
    if (document.hidden && hal.yedekler) return;
    hal.yedekler = await al('/api/yedekler');
    yedekCiz();
  }, () => 30000);

  const ayarGorevi = gorev(async () => {
    if (document.hidden && hal.ayarlar) return;
    hal.ayarlar = await al('/api/ayarlar');
    ayarCiz(false);
  }, () => 60000);

  const yonetimGorevi = gorev(async () => {
    if (document.hidden && hal.yonetim) return;
    hal.yonetim = await al('/api/yonetim');
    // Dil başka bir yerden (ör. telefondan ya da bilgisayardaki panelden) değiştirilmiş olabilir.
    const a = hal.yonetim && hal.yonetim.degerler;
    if (ayarVar(a, 'Dil') && !hal.mesgul.has('dil')) dilDegisti(a.Dil);
    yonetimCiz(false);
  }, () => 60000);

  // Bir liste işlemi sürerken atlanır; işlem bitince listeyi kendisi yeniden okur.
  const izinGorevi = gorev(async () => {
    if ((document.hidden && hal.izinler) || hal.mesgul.has('izin')) return;
    try {
      hal.izinler = await al('/api/izinler');
      hal.izinHata = false;
    } catch (e) {
      hal.izinHata = true;
      throw e;
    } finally {
      izinCiz();
    }
  }, () => 30000);

  // Telefondan erişim bilgisi; yalnızca sunucu bilgisayarında istenir. Bir işlem sürerken atlanır. Erişim açıkken
  // telefonlardan yeni giriş olabileceği için (oturum sayısı) 5 saniyede bir, kapalıyken 30 saniyede bir sorulur.
  // Panelin eski sürümü bu ucu bilmiyorsa (404) kart gizlenir.
  const telefonGorevi = gorev(async () => {
    if (!hal.yerel || hal.telefonDesteksiz || hal.mesgul.has('telefon') || (document.hidden && hal.telefon)) return;
    try {
      hal.telefon = await al('/api/telefon');
      hal.telefonHata = false;
    } catch (e) {
      if (e.kod === 404) hal.telefonDesteksiz = true;
      else hal.telefonHata = true;
      throw e;
    } finally {
      telefonCiz();
    }
  }, () => (hal.telefon && hal.telefon.acik ? 5000 : 30000));

  // İnternetten katılım: bir kurulum işlemi sürerken ya da bağlantı hazırlanırken 2 saniyede bir, yoksa 15 saniyede
  // bir sorulur (tünel durumu ayrıca /api/durum ile de gelir). Bir istek sürerken atlanır; sayfa gizliyken beklenir.
  // Panelin eski sürümü bu ucu bilmiyorsa (404) kart gizlenir ve sorgu durur; panel yeniden bağlanınca bir kez denenir.
  const internetGorevi = gorev(async () => {
    if (hal.mesgul.has('internet') || (hal.internetDesteksiz && !hal.internetYokla)) return;
    if (document.hidden && hal.internet && !hal.internetYokla) return;
    hal.internetYokla = false;
    try {
      internetUygula(await al('/api/internet'));
      hal.internetDesteksiz = false;
    } catch (e) {
      if (e.kod === 404) hal.internetDesteksiz = true;
      else if (!e.girisGerekli) hal.internetHata = true;
      throw e;
    } finally {
      internetCiz();
    }
  }, () => (hal.internetDesteksiz ? 600000 : internetSikSor() ? 2000 : 15000));

  function internetSikSor() {
    const k = hal.internet && hal.internet.kurulum;
    const tn = tunelBilgisi();
    return !!(k && k.suruyor) || !!hal.internetIzlenen || (!!tn && tn.durum === 'baslatiliyor');
  }

  // ------------------------------------------------------------ Olaylar

  $('btnBaslat').addEventListener('click', async () => {
    hal.mesgul.add('baslat');
    dugmeleriAyarla();
    try {
      await eylem('/api/baslat', {});
    } finally {
      hal.mesgul.delete('baslat');
      dugmeleriAyarla();
      logGorevi.simdi();
    }
  });

  $('btnKapat').addEventListener('click', async () => {
    const n = hal.durum ? dizi(hal.durum.oyuncular).length : 0;
    // Güç planı ayarı kapalıysa (GucPlaniDegistir: false) güç ayarlarından söz edilmez. Ayarı bilmeyen eski panel
    // sürümünde güç planı her zaman değiştirilir.
    const y = hal.yonetim && hal.yonetim.degerler;
    const guc = !(y && y.GucPlaniDegistir === false);
    const metin = n ? t('kapat.oyunculu', { n }) : t('kapat.bos') + (guc ? t('kapat.guc') : '');
    if (!await sor(t('kapat.soru'), metin, t('dugme.kapat'), true)) return;
    hal.mesgul.add('kapat');
    dugmeleriAyarla();
    try {
      await eylem('/api/kapat', {});
    } finally {
      hal.mesgul.delete('kapat');
      dugmeleriAyarla();
      logGorevi.simdi();
    }
  });

  $('btnKopyala').addEventListener('click', () => {
    const ip = hal.durum && adresSirasi(dizi(hal.durum.ip))[0];
    if (ip) kopyala(ip, t('telefon.adresKopyalandi', { adres: ip }));
  });

  $('formKomut').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('girKomut');
    const komut = g.value.trim();
    if (!komut) return;
    const yalin = komut.replace(/^\//, '').trim().toLowerCase();
    if (yalin === 'stop' || yalin === 'kapat') {
      const tamam = await sor(t('kapat.soru'), t('kapat.komutMetin'), t('dugme.kapat'), true);
      if (!tamam) return;
    }
    if (hal.komutlar[hal.komutlar.length - 1] !== komut) hal.komutlar.push(komut);
    if (hal.komutlar.length > 50) hal.komutlar.shift();
    hal.komutSira = -1;
    const s = await eylem('/api/komut', { komut }, true);
    if (s.tamam) g.value = '';
    setTimeout(() => logGorevi.simdi(), 350);
  });

  $('girKomut').addEventListener('keydown', (e) => {
    const k = hal.komutlar;
    if (!k.length || (e.key !== 'ArrowUp' && e.key !== 'ArrowDown')) return;
    e.preventDefault();
    if (e.key === 'ArrowUp') {
      hal.komutSira = hal.komutSira < 0 ? k.length - 1 : Math.max(0, hal.komutSira - 1);
      e.target.value = k[hal.komutSira];
    } else if (hal.komutSira >= 0) {
      hal.komutSira++;
      if (hal.komutSira >= k.length) {
        hal.komutSira = -1;
        e.target.value = '';
      } else {
        e.target.value = k[hal.komutSira];
      }
    }
  });

  $('formMesaj').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('girMesaj');
    const metin = g.value.trim();
    if (!metin) return;
    const s = await eylem('/api/mesaj', { metin });
    if (s.tamam) g.value = '';
    setTimeout(() => logGorevi.simdi(), 350);
  });

  $('formDunya').addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = e.currentTarget;
    const veri = {
      ad: f.elements.namedItem('ad').value.trim(),
      tohum: f.elements.namedItem('tohum').value.trim(),
      mod: f.elements.namedItem('mod').value,
      zorluk: f.elements.namedItem('zorluk').value
    };
    hal.mesgul.add('dunya');
    dunyaCiz();
    try {
      const s = await eylem('/api/dunya/yeni', veri);
      if (s.tamam) {
        f.reset();
        $('yeniDunya').open = false;
      }
    } finally {
      hal.mesgul.delete('dunya');
      dunyaCiz();
      dunyaGorevi.simdi();
    }
  });

  $('btnSurumKontrol').addEventListener('click', async (e) => {
    const b = e.currentTarget;
    b.disabled = true;
    b.textContent = t('surum.kontrolEdiliyor');
    try {
      hal.surum = await al('/api/surum?yenile=1');
      surumCiz();
      if (!hal.surum.hata) {
        bildir(hal.surum.guncellemeVar
          ? t('surum.yeniVar', { surum: hal.surum.kararli })
          : t('surum.enSondaSurum', { surum: hal.surum.kurulu || '?' }));
      }
    } catch (err) {
      bildir(t('surum.alinamadi'), true);
    } finally {
      b.disabled = false;
      b.textContent = t('surum.kontrol');
    }
  });

  // Hızlı komut düğmeleri: data-komut içindeki komutlar "|" ile ayrılır.
  $('kartKomutlar').addEventListener('click', async (e) => {
    const b = e.target.closest('button[data-komut], button[data-zorluk]');
    if (!b || b.disabled) return;
    b.dataset.bekliyor = '1';
    b.disabled = true;
    try {
      if (b.dataset.zorluk) {
        const z = b.dataset.zorluk;
        const s = await ayarKaydet({ difficulty: z }, true);
        if (s.tamam) {
          bildir(t('ayar.zorlukBildirim', { z: zorlukAdi(z) }));
          $('formAyar').elements.namedItem('difficulty').value = z;
        }
      } else {
        // data-bildirim, gösterilecek metnin anahtarıdır.
        await komutGonder(b.dataset.komut.split('|'), b.dataset.bildirim ? t(b.dataset.bildirim) : null);
      }
    } finally {
      delete b.dataset.bekliyor;
      dugmeleriAyarla();
    }
  });

  $('btnKuralYenile').addEventListener('click', () => kurallariYukle(true));

  const ayarForm = $('formAyar');
  const ayarDegisti = () => {
    hal.ayarKirli = true;
    ayarDugmeleri();
  };
  ayarForm.addEventListener('input', ayarDegisti);
  ayarForm.addEventListener('change', ayarDegisti);

  $('btnAyarGeriAl').addEventListener('click', () => {
    hal.ayarKirli = false;
    ayarCiz(true);
  });

  ayarForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!ayarForm.reportValidity()) return;
    const eski = (hal.ayarlar && hal.ayarlar.degerler) || {};
    const degerler = {};
    for (const ad of AYAR_ALANLARI) {
      const g = ayarForm.elements.namedItem(ad);
      if (!g) continue;
      const v = g.type === 'checkbox' ? g.checked : g.value.trim();
      if (String(v) !== String(eski[ad])) degerler[ad] = v;
    }
    if (!Object.keys(degerler).length) {
      hal.ayarKirli = false;
      ayarCiz(true);
      bildir(t('genel.degisiklikYok'));
      return;
    }
    if (degerler['default-player-permission-level'] === 'operator') {
      const tamam = await sor(t('ayar.operatorSoru'), t('ayar.operatorMetin'), t('oyuncu.yoneticiYap'), true);
      if (!tamam) return;
    }
    const s = await ayarKaydet(degerler, false);
    if (s.tamam) {
      hal.ayarKirli = false;
      ayarDugmeleri();
    }
  });

  const yonetimForm = $('formYonetim');
  const yonetimDegisti = (e) => {
    if (e.target === $('secDil')) return;   // dil seçimi ayrıca, hemen kaydedilir
    hal.yonetimKirli = true;
    yonetimDugmeleri();
  };
  yonetimForm.addEventListener('input', yonetimDegisti);
  yonetimForm.addEventListener('change', yonetimDegisti);

  $('btnYonetimGeriAl').addEventListener('click', () => {
    hal.yonetimKirli = false;
    yonetimCiz(true);
  });

  yonetimForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!yonetimForm.reportValidity()) return;
    const f = yonetimForm.elements;
    const metin = f.namedItem('hosgeldinMetni').value.trim();
    if (!metin) {
      bildir(t('yonetim.hosgeldinBos'), true);
      return;
    }
    const dk = f.namedItem('otoKapanmaDakika').value;
    const yeni = {
      otoKapanmaDakika: dk === '' ? null : Number(dk),
      hosgeldinAcik: f.namedItem('hosgeldinAcik').checked,
      hosgeldinMetni: metin
    };
    const eski = (hal.yonetim && hal.yonetim.degerler) || {};
    if (ayarVar(eski, 'GucPlaniDegistir')) yeni.GucPlaniDegistir = f.namedItem('GucPlaniDegistir').checked;
    const degerler = {};
    for (const [k, v] of Object.entries(yeni)) {
      if (v != null && v !== eski[k]) degerler[k] = v;
    }
    if (!Object.keys(degerler).length) {
      hal.yonetimKirli = false;
      yonetimCiz(true);
      bildir(t('genel.degisiklikYok'));
      return;
    }
    hal.mesgul.add('yonetim');
    yonetimDugmeleri();
    try {
      const s = await eylem('/api/yonetim', { degerler });
      if (s.tamam) hal.yonetimKirli = false;
    } finally {
      hal.mesgul.delete('yonetim');
      yonetimDugmeleri();
      yonetimGorevi.simdi();
    }
  });

  $('izinAcik').addEventListener('change', async (e) => {
    const acik = e.currentTarget.checked;
    // Soru penceresi açıkken durum yenilense de anahtar kullanıcının bıraktığı konumda kalsın.
    hal.mesgul.add('izin');
    izinCiz();
    let onay = true;
    try {
      if (acik) onay = await izinAcmaOnayi();
    } finally {
      hal.mesgul.delete('izin');
    }
    if (!onay) {
      izinCiz();
      return;
    }
    await izinIslemi(() => eylem('/api/izinler/ac', { acik }));
  });

  $('formIzin').addEventListener('submit', async (e) => {
    e.preventDefault();
    if (hal.mesgul.has('izin')) return;
    const g = $('girIzin');
    const ad = g.value.trim();
    if (!ad) return;
    if (ad.length > 32 || !OYUNCU_ADI.test(ad)) {
      bildir(t('izin.adKurali'), true);
      return;
    }
    const s = await izinEkle(ad);
    if (s && s.tamam) g.value = '';
  });

  $('btnHepsiniEkle').addEventListener('click', () => izinIslemi(async () => {
    const adlar = dizi(hal.izinler && hal.izinler.bilinenler).map((x) => x && x.ad).filter(Boolean);
    let eklenen = 0;
    const sorunlar = [];
    for (const ad of adlar) {
      let s;
      try {
        s = await gonder('/api/izinler/ekle', { ad });
      } catch (err) {
        sorunlar.push(t('izin.istekGonderilemedi', { ad }));
        break;
      }
      if (s.tamam) eklenen++;
      else sorunlar.push(ad + ': ' + (s.mesaj || t('izin.eklenemedi')));
    }
    if (eklenen) bildir(t('izin.eklendi', { n: eklenen }));
    if (sorunlar.length) bildir(t('izin.eklenemeyenler', { liste: sorunlar.join(' · ') }), true);
    durumGorevi.simdi();
  }));

  // PIN alanlarına yalnızca rakam yazılabilir.
  for (const id of ['girPin', 'girPin1', 'girPin2']) {
    $(id).addEventListener('input', (e) => {
      const g = e.currentTarget;
      const temiz = g.value.replace(/\D/g, '');
      if (temiz !== g.value) g.value = temiz;
    });
  }

  $('telefonAcik').addEventListener('change', async (e) => {
    const kutu = e.currentTarget;
    const acik = kutu.checked;
    const tf = hal.telefon;
    if (!tf || hal.mesgul.has('telefon')) {
      kutu.checked = !acik;
      return;
    }
    const govde = { acik };
    if (acik) {
      // PIN alanlarına yazılmış bir PIN varsa (ilk açılışta ya da PIN'i değiştirirken) açmayla birlikte o da kaydedilir;
      // yok sayılsaydı eski PIN geçerli kalırdı. Henüz PIN yoksa önce yazılması gerekir.
      const p1 = $('girPin1').value;
      const p2 = $('girPin2').value;
      const hata = p1 || p2 ? pinHatasi(p1, p2) : tf.pinVar ? null : t('telefon.oncePin');
      if (hata) {
        kutu.checked = false;
        bildir(hata, true);
        $('girPin1').focus();
        return;
      }
      if (p1) govde.pin = p1;
    }
    hal.mesgul.add('telefon');
    telefonCiz();
    let onay = false;
    try {
      onay = acik
        ? await sor(t('telefon.acSoru'),
          t('telefon.acMetin') +
          (tf.pinVar && govde.pin ? t('telefon.acMetinPin') : '') +
          (tf.kural ? '' : t('telefon.acMetinKural')) +
          t('telefon.acMetinSon'), t('genel.etkinlestir'))
        : await sor(t('telefon.kapatSoru'), t('telefon.kapatMetin'), t('genel.kapatDugme'));
    } finally {
      hal.mesgul.delete('telefon');
    }
    if (!onay) {
      telefonCiz();
      return;
    }
    // Açarken yanıt, bilgisayardaki izin penceresi yanıtlanınca gelir (en fazla birkaç dakika).
    const s = await telefonIslemi(acik ? 'ac' : 'kapat', () => eylem('/api/telefon', govde));
    // Panel PIN'i açma adımlarından önce kaydeder: açılamasa da (ör. izin penceresine "Hayır") PIN kaydedildiyse alanlar boşalır.
    if (govde.pin && s && (s.tamam || s.pinKaydedildi === true || /^(PIN kaydedildi|PIN saved)/i.test(String(s.mesaj || '')))) {
      $('girPin1').value = '';
      $('girPin2').value = '';
    }
  });

  $('formPin').addEventListener('submit', async (e) => {
    e.preventDefault();
    const tf = hal.telefon;
    if (!tf || hal.mesgul.has('telefon')) return;
    const p1 = $('girPin1').value;
    const hata = pinHatasi(p1, $('girPin2').value);
    if (hata) {
      bildir(hata, true);
      return;
    }
    if (tf.pinVar) {
      // Oturum sayısı birkaç saniye eski olabilir: sormadan önce yeniden okunur.
      const n = Number((await telefonYenile() || tf).oturumSayisi) || 0;
      const tamam = await sor(t('pin.degistirSoru'),
        n ? t('pin.degistirOturumlu', { n }) : t('pin.degistirMetin'), t('pin.degistir'));
      if (!tamam) return;
    }
    const s = await telefonIslemi('pin', () => eylem('/api/telefon', { pin: p1 }));
    if (s && s.tamam) {
      $('girPin1').value = '';
      $('girPin2').value = '';
    }
  });

  $('btnOturumKapat').addEventListener('click', async () => {
    if (hal.mesgul.has('telefon')) return;
    // Gösterilen sayı birkaç saniye eski olabilir (bir telefon az önce girmiş olabilir): önce yeniden okunur.
    const tf = await telefonYenile();
    const n = tf ? Number(tf.oturumSayisi) || 0 : 0;
    if (!n) {
      bildir(t('telefon.oturumYokBildirim'));
      return;
    }
    const tamam = await sor(t('telefon.oturumSoru'), t('telefon.oturumMetin', { n }), t('telefon.oturumlariKapat'), true);
    if (tamam) await telefonIslemi('oturum', () => eylem('/api/telefon/oturumlari-kapat', {}));
  });

  // İnternetten katılım: izin listesi koşulu sağlanmamışsa izin kartına götürür (kapalıysa anahtara, boşsa ad kutusuna).
  $('btnIzinlereGit').addEventListener('click', () => {
    const kart = $('kartIzinler');
    const sakin = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    kart.scrollIntoView({ behavior: sakin ? 'auto' : 'smooth', block: 'start' });
    const anahtar = $('izinAcik');
    const hedef = !anahtar.disabled && !anahtar.checked ? anahtar : $('girIzin');
    if (!hedef.disabled) hedef.focus({ preventScroll: true });
    kart.classList.add('vurgulu');
    setTimeout(() => kart.classList.remove('vurgulu'), 1600);
  });

  $('btnAracIndir').addEventListener('click', () => kurulumBaslat('kur', 'indir', '/api/internet/kur'));
  $('btnHesapBagla').addEventListener('click', () => kurulumBaslat('bagla', 'bagla', '/api/internet/bagla'));
  $('btnAracIptal').addEventListener('click', kurulumIptal);
  $('btnTalepIptal').addEventListener('click', kurulumIptal);

  // Hesap bağlama bağlantısı yalnızca tıklanınca, yeni sekmede ve bu sayfaya erişimi olmadan açılır.
  $('btnTalepAc').addEventListener('click', () => {
    const u = talepBaglantisi();
    if (u) window.open(u, '_blank', 'noopener');
  });

  $('btnTalepKopyala').addEventListener('click', () => {
    const u = talepBaglantisi();
    if (u) kopyala(u, t('internet.talepKopyalandi'));
  });

  $('internetAcik').addEventListener('change', async (e) => {
    const kutu = e.currentTarget;
    const acik = kutu.checked;
    if (!hal.internet || hal.mesgul.has('internet')) {
      kutu.checked = !acik;
      return;
    }
    // Sunucuda biri varken kapatmadan önce sorulur: internetten bağlananların bağlantısı kesilir.
    const tn = tunelBilgisi();
    const oyuncu = sunucuHazir() ? dizi(hal.durum.oyuncular).length : 0;
    if (!acik && oyuncu && tn && (tn.durum === 'acik' || tn.durum === 'baslatiliyor')) {
      // Soru penceresi açıkken durum yenilense de anahtar kullanıcının bıraktığı konumda kalsın.
      hal.mesgul.add('internet');
      internetCiz();
      let onay = false;
      try {
        onay = await sor(t('internet.kapatSoru'), t('internet.kapatMetin'), t('genel.kapatDugme'), true);
      } finally {
        hal.mesgul.delete('internet');
      }
      if (!onay) {
        internetCiz();
        return;
      }
    }
    await internetIstegi(acik ? 'ac' : 'kapat', () => eylem('/api/internet', { acik }));
  });

  $('btnBaglantiKaldir').addEventListener('click', async () => {
    if (hal.mesgul.has('internet')) return;
    const tamam = await sor(t('internet.kaldirSoru'), t('internet.kaldirMetin'), t('internet.baglantiKaldir'), true);
    // Panel işlemin bitmesini bekleyip (en fazla 30 sn) sonucunu yanıt olarak verir.
    if (tamam && !hal.mesgul.has('internet')) await internetIstegi('sifirla', () => eylem('/api/internet/sifirla', {}));
  });

  $('btnInternetYeniden').addEventListener('click', () => {
    if (!hal.mesgul.has('internet')) internetIstegi('yeniden', () => eylem('/api/internet/yeniden-dene', {}));
  });

  $('btnTunelSite').addEventListener('click', () => {
    const tn = tunelBilgisi();
    const u = tn && tn.webSitesi;
    if (typeof u === 'string' && PLAYIT_SAYFASI.test(u)) window.open(u, '_blank', 'noopener');
  });

  $('btnAdresKopyala').addEventListener('click', () => {
    const tn = tunelBilgisi();
    if (tn && tn.adres) kopyala(String(tn.adres), t('internet.adresKopyalandi', { adres: tn.adres }));
  });

  $('btnPortKopyala').addEventListener('click', () => {
    const port = String(internetPortu(tunelBilgisi()));
    kopyala(port, t('internet.portKopyalandi', { port }));
  });

  // Giriş: başarılıysa sayfa yeniden yüklenir (oturum çerezi panel tarafından konur, sayfadan okunamaz).
  $('formGiris').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('girPin');
    const hata = $('girisHata');
    const pin = g.value.trim();
    if (!PIN_KALIBI.test(pin)) {
      hata.textContent = t('giris.pinKalip');
      g.focus();
      return;
    }
    // Oturum bir çerezle tutulur: çerezler kapalıysa giriş tutunmaz (her denemede boşuna yeni bir oturum açılırdı).
    if (navigator.cookieEnabled === false) {
      hata.textContent = t('giris.cerezKapali');
      return;
    }
    const b = $('btnGiris');
    b.disabled = true;
    b.textContent = t('giris.yapiliyor');
    hata.textContent = '';
    try {
      const r = await fetch('/api/giris', {
        method: 'POST',
        cache: 'no-store',
        headers: { 'X-Panel': '1', 'Content-Type': 'application/json' },
        body: JSON.stringify({ pin })
      });
      let s = null;
      try { s = await r.json(); } catch (err) { /* JSON olmayan yanıt */ }
      if (r.ok && s && s.tamam) {
        // Tarayıcı oturum çerezini sakladı mı? Saklamadıysa (çerezler engelli) yenilenen sayfada aynı ekran hiçbir
        // açıklama olmadan geri gelirdi. Denetlenemezse yine yenilenir.
        let o = null;
        try { o = await (await fetch('/api/oturum', { cache: 'no-store' })).json(); } catch (err) { /* denetlenemedi */ }
        if (!o || o.girisGerekli !== true) {
          location.reload();
          return;
        }
        hata.textContent = t('giris.cerezSaklanmadi');
      } else {
        hata.textContent = (s && s.mesaj) || (r.status === 429 ? t('giris.cokDeneme')
          : r.status === 403 ? t('giris.erisimKapali')
          : t('giris.yapilamadi', { kod: r.status }));
      }
    } catch (err) {
      hata.textContent = t('giris.ulasilamadi');
    }
    b.disabled = false;
    b.textContent = t('giris.dugme');
    g.value = '';
    g.focus();
  });

  for (const b of document.querySelectorAll('[data-klasor]')) {
    b.addEventListener('click', async () => {
      try {
        const s = await gonder('/api/klasor-ac', { hangi: b.dataset.klasor });
        if (!s.tamam) bildir(s.mesaj || t('genel.klasorAcilamadi'), true);
      } catch (e) {
        bildir(t('genel.klasorAcilamadi'), true);
      }
    });
  }

  document.addEventListener('visibilitychange', () => {
    if (document.hidden || hal.yerel == null) return;
    durumGorevi.simdi();
    logGorevi.simdi();
    konumGorevi.simdi();
    internetGorevi.simdi();
    if (hal.yerel) telefonGorevi.simdi();
  });

  // ------------------------------------------------------------ Başlangıç

  // Önce oturum sorulur: telefondan açılmışsa PIN gerekebilir; telefonda yalnızca sunucu bilgisayarında
  // yapılabilen işlemler gizlenir. /api/oturum'u bilmeyen eski panel sürümünde adres 127.0.0.1 ya da
  // localhost ise sayfa yerel sayılır.
  async function basla() {
    let o = null;
    try { o = await al('/api/oturum'); } catch (e) { /* eski panel sürümü ya da geçici hata */ }
    // Panelin dili giriş ekranından önce uygulanır (/api/oturum oturum gerektirmez). Dili bildirmeyen eski panel Türkçedir.
    if (o) dilUygula(o.dil === 'en' ? 'en' : 'tr');
    if (hal.girisGerekli) return;
    hal.yerel = o && typeof o.yerel === 'boolean' ? o.yerel : ['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname);
    document.body.classList.toggle('yerel', hal.yerel);
    document.body.classList.toggle('uzak', !hal.yerel);
    if (o && o.girisGerekli) {
      girisGoster(o.telefonErisimi === false ? 'kapali' : 'baslangic');
      return;
    }
    durumGorevi.simdi();
    logGorevi.simdi();
    konumGorevi.simdi();
    ayarGorevi.simdi();
    if (hal.yerel) telefonGorevi.simdi();
  }

  // ------------------------------------------------------------ Dili uygulama

  // Metindeki **...** kısımları kalın yazılır (metin HTML olarak yorumlanmaz).
  function zenginYaz(e, metin) {
    e.textContent = '';
    String(metin).split('**').forEach((p, i) => {
      if (p) e.append(i % 2 ? el('b', null, p) : p);
    });
  }

  function statikMetinler() {
    for (const e of document.querySelectorAll('[data-i18n]')) e.textContent = t(e.dataset.i18n);
    for (const e of document.querySelectorAll('[data-i18n-zengin]')) zenginYaz(e, t(e.dataset.i18nZengin));
    for (const e of document.querySelectorAll('[data-i18n-placeholder]')) e.setAttribute('placeholder', t(e.dataset.i18nPlaceholder));
    for (const e of document.querySelectorAll('[data-i18n-title]')) e.setAttribute('title', t(e.dataset.i18nTitle));
    for (const e of document.querySelectorAll('[data-i18n-aria-label]')) e.setAttribute('aria-label', t(e.dataset.i18nAriaLabel));
  }

  // Panelin kurduğu metinler yeni dilde yeniden çizilir: önbellek imzaları silinir, bağlı oyuncu satırları yeniden kurulur
  // (açık "İşlemler" bölümleri açık kalır). Henüz veri gelmemiş bölümlere dokunulmaz (sabit metinleri yeterli).
  function yenidenCiz() {
    for (const e of document.querySelectorAll('[data-imza]')) e.removeAttribute('data-imza');
    const acikIslem = new Set();
    for (const [ad, s] of bagliSatirlar) {
      if (s.detay.open) acikIslem.add(ad);
      s.li.remove();
    }
    bagliSatirlar.clear();
    for (const o of $('formYonetim').querySelectorAll('option[data-sure]')) o.textContent = sure(Number(o.value));
    for (const e of konsol.querySelectorAll('[data-ham]')) e.textContent = satirGorunumu(e.dataset.ham);
    const bos = konsol.querySelector('.bos');
    if (bos) bos.textContent = t('konsol.bos');
    if ($('btnSurumKontrol').disabled) $('btnSurumKontrol').textContent = t('surum.kontrolEdiliyor');
    if (hal.girisGerekli) {
      girisBasligiYaz();
      girisAciklamasiYaz();
      return;
    }
    if (hal.durum || hal.kopuk >= 2) durumCiz();
    for (const ad of acikIslem) {
      const s = bagliSatirlar.get(ad);
      if (s) s.detay.open = true;
    }
    if (hal.dunyalar) dunyaCiz();
    surumCiz();
    ayarCiz(false);
    yonetimCiz(false);
  }

  let dilKuruldu = false;

  // Arayüzü verilen dile geçirir (sayfa yenilenmeden). Son dil tarayıcıda da saklanır: bir sonraki açılışta sayfa,
  // panelin yanıtı gelmeden doğru dilde görünür.
  function dilUygula(yeni) {
    const d = yeni === 'en' ? 'en' : 'tr';
    try { localStorage.setItem('sunucuPaneliDil', d); } catch (e) { /* saklanamadı; sorun değil */ }
    if (dilKuruldu && d === dil) return false;
    dilKuruldu = true;
    dil = d;
    document.documentElement.lang = d;
    bicimleriKur();
    statikMetinler();
    $('uygulamaAdi').setAttribute('content', t('sayfa.ad'));
    document.title = t('sayfa.ad');
    if (!hal.mesgul.has('dil')) $('secDil').value = d;
    yenidenCiz();
    return true;
  }

  // Dil değiştiyse panelin kendi metinleri (hata, adım, durum iletileri) de yeni dilde gelsin diye bilgiler yeniden okunur.
  function dilDegisti(yeni) {
    if (dilUygula(yeni)) panelMetinleriniYenile();
  }

  function panelMetinleriniYenile() {
    if (hal.girisGerekli) return;
    durumGorevi.simdi();
    dunyaGorevi.simdi();
    yedekGorevi.simdi();
    surumGorevi.simdi();
    izinGorevi.simdi();
    internetGorevi.simdi();
    if (hal.yerel) telefonGorevi.simdi();
  }

  // Dil seçimi (yönetim bölümü) seçilince hemen kaydedilir ve uygulanır; kaydedilemezse eski dile dönülür.
  $('secDil').addEventListener('change', async (e) => {
    const secim = e.currentTarget;
    const yeni = secim.value === 'en' ? 'en' : 'tr';
    const onceki = dil;
    const a = hal.yonetim && hal.yonetim.degerler;
    if (!a || hal.mesgul.has('dil') || yeni === onceki) return;
    hal.mesgul.add('dil');
    secim.disabled = true;
    dilUygula(yeni);
    let s = null;
    try {
      s = await gonder('/api/yonetim', { degerler: { Dil: yeni } });
    } catch (err) { /* aşağıda bildirilir */ }
    hal.mesgul.delete('dil');
    secim.disabled = false;
    if (s && s.tamam) {
      a.Dil = yeni;
      if (s.mesaj) bildir(s.mesaj);
      panelMetinleriniYenile();
      yonetimGorevi.simdi();
    } else {
      dilUygula(onceki);
      secim.value = onceki;
      bildir((s && s.mesaj) || t('genel.istekHatasi'), true);
    }
  });

  let kayitliDil = null;
  try { kayitliDil = localStorage.getItem('sunucuPaneliDil'); } catch (e) { /* tarayıcı izin vermiyor */ }
  dilUygula(kayitliDil === 'en' ? 'en' : 'tr');
  logEkle([], true);
  basla();
})();

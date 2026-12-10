// Server Panel UI. Data is read from ServerPanel.exe on this computer.
'use strict';
(() => {
  const $ = (id) => document.getElementById(id);

  // ------------------------------------------------------------ Language (Türkçe / English)
  // UI texts. Static texts in index.html are written from here via the data-i18n (textContent), data-i18n-rich (text with **bold**),
  // data-i18n-placeholder / -title / -aria-label attributes; every text panel.js builds is taken with t().
  // Placeholders such as {name} are filled with t(key, { name }) (left as is when no value is given). If a value is a
  // function (e.g. English singular/plural) it is called with the parameters. The language comes from the panel's setting (/api/session, /api/management).
  const TEXTS = {
    tr: {
      'page.title': 'Sunucu Paneli',
      'top.title': 'Minecraft Sunucusu',
      'top.address': 'Yerel ağ adresi {ips} · bağlantı noktası {port}',
      'top.noNetwork': 'Ağ bağlantısı bulunamadı',

      'common.connecting': 'Bağlanıyor…',
      'common.starting': 'Başlatılıyor…',
      'common.saving': 'Kaydediliyor…',
      'common.sending': 'Gönderiliyor…',
      'common.reading': 'Okunuyor…',
      'common.copy': 'Kopyala',
      'common.copyAddress': 'Adresi panoya kopyala',
      'common.save': 'Kaydet',
      'common.revert': 'Geri al',
      'common.off': 'Kapalı',
      'common.onLower': 'açık',
      'common.offLower': 'kapalı',
      'common.open': 'Aç',
      'common.enable': 'Aç',
      'common.closeButton': 'Kapat',
      'common.cancel': 'İptal',
      'common.cancelling': 'İptal ediliyor…',
      'common.dismiss': 'Vazgeç',
      'common.yes': 'Evet',
      'common.refresh': 'Yenile',
      'common.retry': 'Yeniden dene',
      'common.openFolder': 'Klasörü aç',
      'common.folderOpenFailed': 'Klasör açılamadı.',
      'common.port': 'Bağlantı noktası',
      'common.connectionWaiting': 'Bağlantı bekleniyor…',
      'common.noChanges': 'Değişiklik yok.',
      'common.requestError': 'İstek gönderilemedi; panel kapanmış olabilir.',
      'common.copied': 'Kopyalandı: {text}',
      'common.copyFailed': 'Kopyalanamadı. Elle yazın: {text}',
      'common.noInfo': 'Bilgi alınamadı.',

      'duration.underOneMinute': '1 dakikadan az',
      'duration.days': '{n} gün',
      'duration.hours': '{n} sa',
      'duration.minutes': '{n} dk',
      'time.justNow': 'az önce',
      'time.minutesAgo': '{n} dk önce',
      'time.today': 'bugün {clock}',
      'time.yesterday': 'dün {clock}',
      'time.tomorrow': 'yarın {clock}',

      'status.name.off': 'Kapalı',
      'status.name.starting': 'Başlıyor…',
      'status.name.running': 'Çalışıyor',
      'status.name.stopping': 'Kapanıyor…',
      'status.name.orphaned': 'Yönetimsiz çalışıyor',
    'status.name.restarting': 'Yeniden başlatılıyor…',
      'status.name.disconnected': 'Panel bağlantısı yok',
      'mode.survival': 'Hayatta kalma',
      'mode.creative': 'Yaratıcı',
      'mode.adventure': 'Macera',
      'difficulty.peaceful': 'Barışçıl',
      'difficulty.easy': 'Kolay',
      'difficulty.normal': 'Normal',
      'difficulty.hard': 'Zor',
      'dimension.0': 'Üst Dünya',
      'dimension.1': 'Nether',
      'dimension.2': 'End',
      'dimension.other': 'Boyut {n}',
      'releaseType.stable': 'Kararlı',
      'releaseType.preview': 'Önizleme',

      'button.start': 'Başlat',
      'button.stop': 'Kapat',
      'button.stopping': 'Kapatılıyor…',

      'status.title': 'Durum',
      'status.address': 'Telefonlardan bağlanma adresi',
      'status.addressCopyLabel': 'Bağlanma adresini kopyala',
      'status.world': 'Dünya',
      'status.version': 'Sunucu sürümü',
      'status.resources': 'İşlemci · bellek',
      'status.resourcesText': '%{cpu} işlemci · {ram} MB bellek',
      'status.lastShutdown': 'Son kapanış',
      'status.justStarted': 'az önce açıldı',
      'status.upFor': 'açılalı {duration}',
      'status.worldLoading': 'dünya yükleniyor',
    'status.crashRestarting': 'Sunucu beklenmedik şekilde kapandı (çıkış kodu {code}); yeniden başlatılıyor ({n}/{limit}).',
    'status.restartedAfterCrash': 'beklenmedik kapanıştan sonra {n} kez yeniden başlatıldı',
      'status.saving': 'dünya kaydediliyor, yedek alınıyor',
      'status.seeWarning': 'yukarıdaki uyarıya bakın',
      'status.updating': 'güncelleme sürüyor',
    'status.autoUpdating': 'başlatmadan önce güncellemeler denetleniyor',
    'status.updatePending': 'yeni sürüm {version}: kimse bağlı olmadığında güncellemek için yeniden başlatılacak',
    'status.updatePendingAt': 'yeni sürüm {version}: kimse bağlanmazsa {when} güncellemek için yeniden başlatılacak',
      'status.restoring': 'yedek geri yükleniyor',
      'status.toStart': 'açmak için Başlat düğmesine basın',
      'status.noNetwork': 'Ağ bağlantısı yok',
      'status.port': 'bağlantı noktası {port}',
      'status.addressJava': 'Bağlanma adresi',
      'status.portJava': 'bilgisayarlar (Java): bağlantı noktası {port}',
      'status.portGeyser': 'telefon ve tabletler (Geyser): bağlantı noktası {port}; LAN Oyunları\'nda görünmez, Oyna > Sunucular > Sunucu Ekle ile girilir',
      'status.lanName': ' · LAN listesinde "{name}"',
      'status.otherAddress': 'Bilgisayarın birden fazla ağ adresi var; telefonların bağlı olduğu Wi-Fi ağındaki adresi kullanın. Diğerleri: {ips}',
      'status.onNextStart': 'sonraki açılışta: {name}',
      'status.currentlyOpen': 'şu an açık',
      'status.newWorld': 'yeni; ilk açılışta oluşturulacak',
      'status.opensOnStart': 'sunucu açılınca bu dünya açılır',
      'status.max': 'en fazla {n}',
      'status.updateAvailable': 'güncelleme var',
      'status.autoShutdown': 'kimse yok · {ne} otomatik kapanır',
      'status.scheduledStop': 'planlı kapanış: {when}',
      'status.soon': 'birazdan',
      'status.later': '{duration} sonra',
      'lastShutdown.none': 'Henüz kayıt yok',
      'lastShutdown.automatic': 'kimse olmadığı için otomatik kapandı',
      'lastShutdown.scheduled': 'planlı gece kapanışı',
      'lastShutdown.backup': 'yedek alındı ({mb} MB)',
      'lastShutdown.force': 'sunucu zorla kapatıldı',
      'lastShutdown.problem': 'Sorun: {errors}',
      'lastShutdown.secondOk': 'yedek klasörlerine de kopyalandı',
      'lastShutdown.secondProblem': 'Yedek klasörüne kopyalanamadı: {message}',
      'lastShutdown.cloudStarted': 'bulut yüklemesi başladı',
      'lastShutdown.updateRestart': 'güncelleme için yeniden başlatıldı',
    'lastShutdown.crashRestarts': '{n} kez çöktü ve yeniden başlatıldı',
    'lastShutdown.restartGaveUp': 'çok sık çöktüğü için yeniden başlatılmadı',

      'banner.orphanedLocal': 'Sunucu, yönetim süreci olmadan çalışıyor; panelden kapatılamaz. Masaüstündeki "Sunucuyu Kapat" kısayolunu çalıştırın.',
      'banner.orphanedRemote': 'Sunucu, yönetim süreci olmadan çalışıyor; panelden kapatılamaz. Bilgisayarın masaüstündeki "Sunucuyu Kapat" kısayolunu çalıştırın.',
      'banner.update': 'Sunucu güncelleniyor. Güncelleme bitene kadar başlatılamaz.',
    'banner.autoUpdate': 'Otomatik güncelleme: başlatmadan önce yeni sürüm denetleniyor (varsa önce yedek alınıp kurulur). Sunucu ardından kendiliğinden açılır; Kapat düğmesi bekleyen başlatmayı iptal eder.',
      'banner.maintenance': 'Yedek geri yükleniyor. Bitene kadar sunucu başlatılamaz ve dünya değiştirilemez.',
      'banner.oldSession': 'Önceki oturum düzgün kapanmamış (örneğin bilgisayar kapandı). Güç ayarları hâlâ sunucu modunda olabilir.',
      'banner.fixPower': 'Güç ayarlarını düzelt',

      'player.title': 'Oyuncular',
    'stats.title': 'Oyuncu istatistikleri',
    'stats.world': 'Dünya',
    'stats.range': 'Süre',
    'stats.days7': '7 gün',
    'stats.days30': '30 gün',
    'stats.days90': '90 gün',
    'stats.player': 'Oyuncu',
    'stats.everyone': 'Herkes',
    'stats.empty': 'Henüz istatistik yok; oyuncular girip çıktıkça dolacak.',
    'stats.off': 'İstatistik toplama kapalı; Yönetim kartından açabilirsiniz.',
    'stats.perDay': 'Günlük oynama süresi',
    'stats.perWeek': 'Haftalık oynama süresi',
    'stats.chartLabel': 'Son {days} günde günlük oynama süresi; toplam {total}',
    'stats.chartLabelWeeks': 'Son {days} günde haftalık oynama süresi; toplam {total}',
    'stats.weekOf': '{date} haftası',
    'stats.byHour': 'Günün saatlerine göre',
    'stats.byHourLabel': 'En çok {from}–{to} arasında oynanmış',
    'stats.noTime': 'Bu sürede kimse oynamadı.',
    'stats.byPlayer': 'Oyunculara göre',
    'stats.lastSeen': 'Son görülme',
    'stats.online': 'Şu an bağlı',
    'stats.inRange': 'Son {days} gün',
    'stats.sessionCount': '{n} oturum',
    'stats.longest': 'En uzun oturum',
    'stats.average': 'ortalama {time}',
    'stats.lifetime': 'Tüm zamanlar',
    'stats.firstSeen': 'İlk görülme',
    'stats.activeDays': 'Oynanan gün',
    'stats.activeDaysValue': '{n} / {days}',
    'stats.peak': 'Aynı anda en çok',
    'stats.peakValue': '{n} oyuncu',
    'stats.players': 'Oyuncu sayısı',
    'stats.rowText': '{time} · {n} oturum',
    'stats.lastSeenText': 'son görülme {when}',
    'stats.since': 'Günlük kayıtlar {date} tarihinden beri tutuluyor; daha önceki süreler yalnızca "Tüm zamanlar" toplamında.',
    'stats.reset': 'İstatistikleri sıfırla',
    'stats.resetQuestion': 'İstatistikler sıfırlansın mı?',
    'stats.resetText': 'Bu sunucu türünün tüm oturum kayıtları silinir; bu geri alınamaz. Oyuncular kartındaki toplam süreler ve dünyalar olduğu gibi kalır.',
    'stats.resetYes': 'Sıfırla',
    'stats.progress': 'Ne kadar ilerlediler',
    'stats.progressPlayer': 'Oyuncu',
    'stats.progressDims': 'Gittiği boyutlar',
    'stats.progressFar': 'Merkeze (0, 0) en uzak',
    'stats.progressDeep': 'En derin',
    'stats.progressHigh': 'En yüksek',
    'stats.progressLevel': 'Seviye',
    'stats.blocks': '{n} blok',
    'stats.yValue': 'Y {y}',
    'stats.dimFirst': '{dim}: ilk kez {date}',
    'stats.dimFar': '{dim}: {n} blok',
    'stats.noProgress': 'Henüz konum örneği yok',
    'stats.changeSample': 'Sıklığı değiştir',
    'stats.approx': 'Konuma dayalı değerler (ilerleme ve ısı haritası) yaklaşıktır: oyuncular bağlıyken konumları {interval} alınır, aradaki hareketler görülmez.',
    'stats.dimension': 'Boyut',
    'stats.heatTitle': 'Nerede vakit geçirdiler',
    'stats.heatLess': 'az',
    'stats.heatMore': 'çok',
    'stats.heatLabel': 'Oyuncuların vakit geçirdiği yerler',
    'stats.heatNote': 'Her kare {cell}×{cell} blok; toplam {time}. X {x1} – {x2}, Z {z1} – {z2}.',
    'stats.heatEmpty': 'Bu boyutta henüz konum örneği yok.',
    'stats.heatCell': 'X {x}, Z {z} çevresi · {time}',
    'stats.heatCut': 'En çok vakit geçirilen {n} kare gösteriliyor.',
    'stats.javaTitle': 'Başarımlar ve oyun istatistikleri',
    'stats.advancements': 'Başarımlar',
    'stats.playTime': 'Oyun süresi',
    'stats.distance': 'Gidilen yol',
    'stats.deaths': 'Ölüm',
    'stats.mobKills': 'Yaratık',
    'stats.mined': 'Kazılan blok',
    'stats.km': '{n} km',
    'stats.advOf': '{done} / {total}',
    'stats.topMined': 'En çok: {name} ({n})',
    'stats.noJavaFiles': 'Dünyada bu oyuncunun dosyası yok',
    'stats.advByCategory': 'Bölümlere göre başarımlar',
    'stats.advRecent': 'Son kazanılanlar',
    'stats.cat.story': 'Hikâye',
    'stats.cat.nether': 'Nether',
    'stats.cat.end': 'End',
    'stats.cat.adventure': 'Macera',
    'stats.cat.husbandry': 'Hayvancılık',
    'stats.javaNote': 'Sunucunun dünya dosyalarından okunur (oyun bunları birkaç dakikada bir ve oyuncu çıkınca yazar). Başarımlar kimlikleriyle gösterilir; tarif başarımları sayılmaz.',
    'stats.javaNoTotal': 'Sunucunun dünya dosyalarından okunur. Toplam başarım sayısı, sunucu bir kez başlatıldıktan sonra görünür.',
    'stats.bedrockAchievements': 'Bedrock’ta başarımlar oyuncuların Xbox hesabında tutulur; sunucu bunları göremez.',
      'player.connected': 'Şu an bağlı',
      'player.offline': 'Bağlı olmayanlar',
      'player.heal': 'İyileştir ve doyur',
      'player.operatorBadge': 'yönetici',
      'player.operatorBadgeTitle': 'Bu oyuncu yönetici (operator)',
      'player.bedrockBadge': 'Bedrock',
      'player.bedrockBadgeTitle': 'Telefon, tablet ya da bilgisayardan (Bedrock Edition) Geyser ile giriyor',
      'player.remove': 'Çıkar',
      'player.removeTitle': '{name} adlı oyuncuyu sunucudan çıkar',
      'player.targetLabel': '{name} kimin yanına ışınlansın',
      'player.teleportTo': 'Yanına ışınla',
      'player.teleportToTitle': '{name} seçilen oyuncunun yanına gider',
      'player.makeOperator': 'Yönetici yap',
      'player.removeOperator': 'Yöneticilikten çıkar',
      'player.revokeOperator': '{name} artık yönetici olmasın',
      'player.grantOperator': '{name} yönetici olsun',
      'player.teleport': 'Işınla',
      'player.summonEveryone': 'Herkesi yanına çağır',
      'player.summonEveryoneTitle': 'Bağlı herkes {name} adlı oyuncunun yanına ışınlanır',
      'player.gameMode': 'Oyun modu',
      'player.health': 'Sağlık',
      'player.healTitle': 'Canı ve açlığı dolar',
      'player.permission': 'Yetki',
      'player.actions': 'İşlemler',
      'player.operatorQuestion': '{name} yönetici olsun mu?',
      'player.operatorQuestionText': 'Yönetici, oyunun içinden komut kullanabilir (hileler açıksa): ışınlanma, oyun modunu değiştirme, başkalarını sunucudan çıkarma gibi. Yalnızca güvendiğiniz kişileri yönetici yapın.',
      'player.noOthers': 'başka oyuncu yok',
      'player.teleported': '{name}, {target} adlı oyuncunun yanına ışınlandı.',
      'player.everyoneQuestion': 'Herkes {name} adlı oyuncunun yanına ışınlansın mı?',
      'player.everyoneQuestionText': 'Bağlı bütün oyuncular bulundukları yerden alınıp {name} adlı oyuncunun yanına gönderilir.',
      'player.everyoneTeleported': 'Herkes {name} adlı oyuncunun yanına ışınlandı.',
      'player.inMode': (p) => p.name + ' artık ' + String(p.mode).toLocaleLowerCase('tr-TR') + ' modunda.',
      'player.healed': '{name} iyileştirildi ve doyuruldu.',
      'player.positionWaiting': 'konum bekleniyor…',
      'player.positionTitle': 'Konum (X, Y, Z)',
      'map.title': 'Dünya haritası',
      'map.zoomIn': 'Yakınlaştır',
      'map.zoomOut': 'Uzaklaştır',
      'map.player': 'Oyuncuya git',
      'map.playerChoose': 'Oyuncuya git…',
      'map.dimension': 'Gösterilen boyut',
      'map.refresh': 'Şimdi yenile',
      'map.canvasLabel': 'Dünyanın üstten görünümü',
      'map.help': 'Sürükleyerek kaydırın; tekerlek, iki parmak ya da +/− ile yakınlaştırın. Nether ve End çizildiyse boyut listesinden seçilir (Nether’de tavanın altındaki zemin gösterilir); noktalar o boyuttaki bağlı oyunculardır.',
      'map.help3d': 'Sürükleyerek kaydırın; tekerlek, iki parmak ya da +/− ile yakınlaştırın. Yeterince yakınlaşınca harita kendiliğinden 3B olur; uzaklaşınca yüklenen yerler 3B kalır, çevresi 2B harita olarak görünür. Döndürmek için Shift ya da sağ tuşla sürükleyin (ya da döndürme düğmelerini veya Q/E tuşunu basılı tutun; kısa basış çeyrek tur). Kesit kaydırıcısı yeraltını gösterir: seçilen yüksekliğin üstü hiç gösterilmez. Nether ve End çizildiyse boyut listesinden seçilir; onlar yalnızca 2B gösterilir (Nether’de tavanın altındaki zemin). Noktalar o boyuttaki bağlı oyunculardır.',
      'map.updated': 'Son güncelleme: {time}',
      'map.never': 'Henüz çizilmedi',
      'map.drawing': 'çiziliyor…',
      'map.empty': 'Harita henüz hazır değil; ilk çizim birkaç dakika sürebilir.',
      'map.noWorld': 'Seçili dünya bulunamadı.',
      'map.locked': 'Bu sunucu sürümü kayıt sırasında dünya dosyalarını kilitli tutuyor; harita yalnızca sunucu kapalıyken yenilenir.',
      'map.error': 'Son yenileme yapılamadı: {error}',
      'map.view3d': 'Burada 3B',
      'map.view3dTitle': 'Haritanın ortasına (ya da seçili oyuncuya) 3B görünecek kadar yakınlaş',
      'map.heat': 'Isı haritası',
      'map.heatPlayer': 'Isı haritasındaki oyuncu',
      'map.heatNote': 'Isı haritası ({dim}): oyuncuların en çok vakit geçirdiği yerler ({cell}×{cell} blokluk kareler, koyu = çok). Değerler yaklaşıktır; oyuncular bağlıyken konumları {interval} alınır.',
      'map.heatOff': 'Isı haritası için Yönetim kartında oyuncu istatistiklerini açın.',
      'map.heatEmpty': 'Bu dünyada henüz konum örneği yok.',
      'player.view3d': '3B',
      'player.view3dTitle': '{name} oyuncusunun çevresini 3B göster',
      'world3d.rotateLeft': 'Sola döndür',
      'world3d.rotateRight': 'Sağa döndür',
      'world3d.height': 'Kesit',
      'world3d.surface': 'Yüzey',
      'world3d.underground': 'Yeraltı: Y = {y}',
      'world3d.loading': 'Yükleniyor… {done}/{total}',
      'world3d.stats': '{sections} bölüm · {faces} yüz',
      'world3d.tooMany': 'çok ayrıntılı; uzaklaşınca yavaşlayabilir',
      'world3d.error': 'Bir bölüm yüklenemedi ({status}).',
      'world3d.lost': 'Grafik bağlamı kayboldu; yeniden kuruluyor…',
      'world3d.fresh': 'Veriler son harita yenilemesi kadar güncel.',
      'world3d.flat': 'Doku paketi seçilmediği için bloklar düz renklerle çiziliyor (Yönetim > 3B görünüm için doku paketi).',
      'world3d.building': 'Doku atlası hazırlanıyor; şimdilik düz renkler.',
      'world3d.disclaimer': 'Resmî bir Minecraft ürünü değildir. Mojang veya Microsoft tarafından onaylanmamıştır ve onlarla ilişkili değildir.',
      'management.world3dAtlas': 'Doku atlası hazır: {name} {version} ({count} doku).',
      'management.world3dAtlasBuilding': 'Doku atlası hazırlanıyor…',
      'management.world3dAtlasError': 'Doku atlası hazırlanamadı: {error}',
      'player.onlineFor': 'bağlanalı {duration}',
      'player.connectedShort': 'bağlı',
      'player.emptyNobody': 'Şu an kimse bağlı değil.',
      'player.emptyStarting': 'Sunucu açılıyor…',
      'player.emptyStopping': 'Sunucu kapanıyor…',
      'player.emptyOff': 'Sunucu kapalı.',
      'player.counter': '{n} / {max} bağlı',
      'player.lastSeen': 'son görülme {time}',
      'player.total': 'toplam ',
      'player.timesJoined': '{n} kez bağlandı',
      'player.everyoneConnected': 'Tanınan herkes şu an bağlı.',
      'player.nobodyYet': 'Henüz kimse bağlanmadı. Sunucuya bir kez giren herkes burada görünür.',
      'player.kickQuestion': '{name} sunucudan çıkarılsın mı?',
      'player.kickQuestionText': 'Oyuncunun bağlantısı kesilir. İsterse hemen yeniden girebilir.',

      'command.title': 'Hızlı komutlar',
      'command.whileRunning': 'Sunucu çalışırken kullanılabilir.',
      'command.update': 'Güncelleme sürüyor.',
      'command.time': 'Zaman',
      'command.timeMorning': 'Sabah',
      'command.timeNoon': 'Öğle',
      'command.timeEvening': 'Akşam',
      'command.timeNight': 'Gece',
      'command.timeMorningNotification': 'Zaman: sabah',
      'command.timeNoonNotification': 'Zaman: öğle',
      'command.timeEveningNotification': 'Zaman: akşam',
      'command.timeNightNotification': 'Zaman: gece',
      'command.weather': 'Hava',
      'command.weatherOn': 'Açık',
      'command.weatherRain': 'Yağmur',
      'command.weatherThunder': 'Fırtına',
      'command.weatherOnNotification': 'Hava açtı',
      'command.weatherRainNotification': 'Yağmur başladı',
      'command.weatherThunderNotification': 'Fırtına başladı',
      'command.everyone': 'Herkes için',
      'command.everyoneAlive': 'Hayatta kalma moduna al',
      'command.everyoneHealedNotification': 'Herkes iyileştirildi ve doyuruldu',
      'command.everyoneAliveNotification': 'Herkes hayatta kalma modunda',
      'command.perPlayerNote': "Oyuncuya özel işlemler (ışınlama, oyun modu, iyileştirme) için Oyuncular bölümünde adın altındaki **İşlemler**'i açın.",

      'rule.title': 'Oyun kuralları',
      'rule.showCoordinates': 'Koordinatlar ekranda görünsün',
      'rule.keepInventory': 'Ölünce eşyalar kaybolmasın',
      'rule.playersSleepingPercentage': 'Geceyi geçmek için bir kişinin uyuması yetsin',
      'rule.doDayLightCycle': 'Zaman ilerlesin (kapalıysa gün hep aynı saatte kalır)',
      'rule.doWeatherCycle': 'Hava kendiliğinden değişsin',
      'rule.doMobSpawning': 'Yaratıklar doğsun',
      'rule.mobGriefing': 'Yaratıklar bloklara zarar verebilsin (Creeper patlaması vb.)',
      'rule.pvp': 'Oyuncular birbirine vurabilsin',
      'rule.doFireTick': 'Ateş yayılsın',
      'rule.tntExplodes': 'TNT patlasın',
      'rule.naturalRegeneration': 'Can kendiliğinden dolsun',
      'rule.doImmediateRespawn': 'Ölünce bekleme ekranı olmadan yeniden doğulsun',
      'rule.whileRunning': 'Sunucu çalışırken görünür ve değiştirilebilir.',
      'rule.reading': 'Sunucudan okunuyor…',
      'rule.unreadable': 'Okunamadı. Yenile düğmesine basın.',
      'rule.notReported': 'Sunucu oyun kurallarını bildirmedi.',
      'rule.unreadableNotification': 'Oyun kuralları okunamadı.',
      'rule.changed': '{text}: {status}',

      'settings.title': 'Sunucu ayarları',
      'settings.serverName': 'Sunucu adı (oyundaki listede görünen)',
      'settings.newMode': 'Yeni oyuncuların oyun modu',
      'settings.difficulty': 'Zorluk',
      'settings.maxPlayers': 'En fazla oyuncu',
      'settings.idleTimeout': 'Hareketsiz kalanı çıkar (dk, 0 = hiç)',
      'settings.viewDistance': 'Görüş mesafesi (5–32)',
      'settings.simulationDistance': 'Simülasyon mesafesi (4–12)',
      'settings.defaultPermission': 'Yeni oyuncuların yetkisi',
      'settings.permissionVisitor': 'Ziyaretçi (yalnızca gezer, blok kıramaz)',
      'settings.permissionMember': 'Üye (normal oyuncu)',
      'settings.permissionOperator': 'Yönetici (herkes komut kullanabilir)',
      'settings.forceMode': 'Oyun modu her girişte herkese yeniden uygulansın',
      'settings.cheats': 'Oyun içinden komut kullanılabilsin (hileler)',
      'settings.note': 'Zorluk ve yeni oyuncuların oyun modu hemen uygulanır. Diğerleri sunucu yeniden başlatılınca geçerli olur. Görüş mesafesini yükseltmek bilgisayarı yorar; 10 oyuncu için 10–12 iyidir.',
      'settings.difficultyNotification': 'Zorluk: {z}',
      'settings.operatorQuestion': 'Yeni oyuncular yönetici olsun mu?',
      'settings.operatorText': 'Sunucuya ilk kez giren herkes yönetici olur. Hileler açıksa oyunun içinden komut kullanabilir, başkalarını ışınlayabilir ya da çıkarabilir.',

      'management.title': 'Yönetim',
      'management.language': 'Dil (Language)',
      'management.autoShutdown': 'Kimse yokken otomatik kapat',
      'management.min1': '1 dk',
      'management.min5': '5 dk',
      'management.min15': '15 dk',
      'management.min30': '30 dk',
      'management.min60': '1 saat',
      'management.min90': '1,5 saat',
      'management.min120': '2 saat',
      'management.min180': '3 saat',
      'management.min240': '4 saat',
      'management.autoShutdownNote': 'Süre, son oyuncu çıkınca ya da sunucu açılınca başlar. Kapanırken dünya kaydedilir ve yedek alınır; tam o sırada biri girerse kapanma iptal edilir.',
      'management.scheduledStop': 'Her gün belirli bir saatte kapat (planlı gece kapanışı)',
      'management.scheduledStopTime': 'Kapanış saati',
      'management.scheduledStopNote': 'Sunucu o saatte açıksa, içerideki oyuncular 30 saniye önceden uyarılır; dünya kaydedilir ve yedek alınır. Sunucuyu hiçbir zaman açmaz. Sunucu bu saatten sonra açılırsa ertesi gün aynı saatte kapanır.',
      'management.scheduledStopInvalid': 'Kapanış saatini SS:DD biçiminde girin (örn. 23:00).',
      'management.backupFolders': 'Yedeklerin kopyalandığı klasörler (isteğe bağlı)',
      'management.backupFolderInput': 'Eklenecek yedek klasörü',
      'management.backupFolderAdd': 'Ekle',
      'management.backupFolderRemove': 'Kaldır',
      'management.backupFolderRemoveTitle': '{folder} klasörünü listeden çıkar (içindeki yedekler silinmez)',
      'management.backupFolderNone': 'Klasör yok: yedekler yalnızca bu bilgisayarda tutulur.',
      'management.backupFolderInvalid': 'Klasör tam bir yol olmalı (örn. D:\\Yedekler).',
      'management.backupFolderMax': 'En fazla {n} klasör seçilebilir.',
      'management.backupFolderSame': 'Bu klasör zaten listede.',
      'cloud.title': 'Bulut hesapları',
      'cloud.note': 'Oturum açınca sunucu her kapandığında en yeni yedek arka planda buluta da yüklenir ve orada en yeni 10 yedek tutulur. Yükleme sunucu açıkken bekler ve bilgisayarı uyanık tutmaz. Panel yalnızca kendi oluşturduğu klasöre erişir. Oturum yalnızca sunucu bilgisayarından açılır; geri yükleme her zaman bu bilgisayardaki yedeklerden yapılır.',
      'cloud.notConfigured': 'bu sürümde ayarlanmamış',
      'cloud.signedOut': 'bağlı değil',
      'cloud.signIn': 'Oturum aç',
      'cloud.signinPending': 'tarayıcıda oturum açılması bekleniyor',
      'cloud.openLink': 'Tarayıcı açılmadıysa buraya tıklayın',
      'cloud.cancel': 'İptal',
      'cloud.signOut': 'Oturumu kapat',
      'cloud.signOutQuestion': '{name} oturumu kapatılsın mı?',
      'cloud.signOutText': 'Bu bilgisayardaki erişim silinir ve yükleme durur. Yüklenmiş yedekler {name} içinde kalır.',
      'cloud.uploadNow': 'Şimdi yükle',
      'cloud.pause': 'Duraklat',
      'cloud.resume': 'Sürdür',
      'cloud.paused': 'duraklatıldı',
      'cloud.idle': 'hazır',
      'cloud.uploading': '{file} yükleniyor (%{percent})',
      'cloud.waiting': 'sonraki deneme: {when}',
      'cloud.needsSignIn': 'yeniden oturum açılmalı',
      'cloud.last': 'son yükleme: {file}, {when}',
      'cloud.problem': 'sorun: {message}',
      'cloud.remote': 'Bulutta: {list}',
      'cloud.remoteEdition': '{edition} {n} yedek',
      'cloud.remoteNone': 'henüz yedek yok',
      'cloud.remoteItem': '{backup} yedeği · {size} · yüklendi: {when}',
      'cloud.remoteChecked': 'Liste {when} güncellendi (her yüklemeden sonra).',
      'cloud.error.network': 'bağlantı kurulamadı',
      'cloud.error.server': 'sunucu hatası',
      'cloud.error.quota': 'bulutta yer kalmadı',
      'cloud.error.signin': 'oturum artık geçerli değil',
      'cloud.error.consent': 'izin verilmedi',
      'cloud.error.verify': 'yüklenen dosya doğrulanamadı',
      'cloud.error.local': 'yedek okunamadı',
      'cloud.error.api': 'bu sürümün Google projesinde Google Drive API kapalı (oturumunuz geçerli; açılınca yükleme kendiliğinden yeniden denenir)',
      'cloud.progress': 'Buluta yükleme ilerlemesi',
      'management.syncFolders': 'Bu bilgisayarda bulunan eşitleme klasörleri',
      'management.syncFolderNone': 'Eşitleme klasörü bulunamadı (OneDrive, Google Drive, Dropbox, iCloud Drive).',
      'management.syncFolderUnavailable': 'şu anda erişilemiyor',
      'management.syncFolderTitle': 'Yedekler {folder} klasörüne kopyalanır (yoksa oluşturulur).',
      'management.syncFolderNote': 'Bir klasörü işaretleyince yedekler içindeki "Minecraft Server Panel" klasörüne kopyalanır (yoksa oluşturulur); OneDrive, Google Drive ya da Dropbox uygulaması onları buluta yükler. iCloud Drive için Windows için iCloud uygulamasını kurun, klasörü burada görünür (Apple, iCloud Drive için doğrudan oturum açma sunmaz). Klasörler bilinen adlarından bulunur; işaretlemeden önce yolu kontrol edin.',
      'management.secondBackupExample': 'örn. D:\\Yedekler',
      'management.secondBackupNote': 'Her kapanışta alınan yedek bu klasörlere de kopyalanır (USB bellek, OneDrive, Google Drive, Dropbox ya da iCloud klasörü gibi; en fazla 5) ve her birinde en yeni 10 yedek tutulur; yalnızca backup_<tarih>.zip adlı dosyalar silinir. Takılı olmayan bir sürücü atlanır, ötekilere yine kopyalanır ve sunucu normal kapanır. Geri yükleme her zaman bu bilgisayardaki yedeklerden yapılır.',
      'management.summarySecondBackup': 'yedekler {n} klasöre kopyalanıyor',
      'management.summaryMinimap': 'dünya haritası açık',
      'management.minimap': 'Dünya haritası (panelde üstten görünüm)',
      'management.minimapInterval': 'Harita yenileme aralığı',
      'management.minimapNote': 'Harita bu bilgisayarda, panel açıkken arka planda düşük öncelikle çizilir; panel kapalıyken yenilenmez. Sunucu çalışırken dünya kaydı çok kısa bir süre duraklatılıp dosyaların kopyası alınır (Bedrock: save hold; Java: save-off ve save-all, ardından save-on); oyun bundan etkilenmez. Kopya ve harita diskte aşağı yukarı dünya boyutu kadar yer kaplar (app\\minimap klasörü). Üst Dünya, Nether ve End ayrı ayrı çizilir.',
      'management.world3dPack': '3B görünüm için doku paketi (isteğe bağlı)',
      'management.world3dPackExample': 'örn. D:\\bedrock-samples.zip',
      'management.world3dPackNote': '3B görünüm, Minecraft\'ın resmî Bedrock doku paketinin bu bilgisayardaki kendi kopyanızla dokulu çizilir: bir klasör ya da .zip dosyası (örn. Mojang\'ın bedrock-samples indirmesi ya da kurulu oyundaki resource_packs\\vanilla klasörü). Panel hiçbir doku içermez ve kendiliğinden hiçbir şey indirmez; seçtiğiniz paketten bu bilgisayarda bir doku atlası hazırlanır (app\\world3d klasörü) ve yalnızca panelinize gösterilir. Java dünyaları da aynı paketle çizilir (blok adları Bedrock karşılıklarına çevrilir). Boş bırakırsanız 3B görünüm düz renklerle çizilir.',
      'management.updateCheck': 'Panelin yeni sürümü çıkınca haber ver',
      'management.updateCheckNote': "Panel günde en fazla bir kez GitHub'a bu uygulamanın son sürümünü sorar; yeni sürüm varsa üstte sürüm sayfasına bağlantı gösterir. Hiçbir şey kendiliğinden indirilmez ya da kurulmaz; istekte panelin sürüm numarası dışında bilgi yoktur.",
    'management.autoUpdate': 'Sunucuyu otomatik güncel tut',
    'management.autoUpdateNote': "Sunucu her başlatılışında (panelden, telefondan ya da kısayolla) önce yeni bir kararlı sürüm olup olmadığına bakılır; varsa önce yedek alınır, sonra kurulur. Önizleme sürümleri ve Java'da Minecraft sürüm yükseltmeleri hiçbir zaman otomatik kurulmaz. Güncelleme yapılamazsa sunucu mevcut sürümle açılır. Telefonlar kendiliğinden güncellendiği için açık tutmanız önerilir.",
    'management.autoUpdateQuestion': 'Otomatik güncelleme açılsın mı?',
    'management.autoUpdateQuestionText': 'Bedrock sunucusu güncellendikten sonra açılan dünya eski sürümle açılamaz; geri dönmek gerekirse güncellemeden önce alınan yedek kullanılır. Henüz güncellenmemiş telefonlar yeni sürüme bağlanamaz; telefonlar genelde kendiliğinden güncellenir.',
    'management.autoUpdateTurnOn': 'Aç',
    'management.autoUpdateRestart': 'Sunucu açıkken yeni sürüm çıkarsa, kimse bağlı değilken güncelleyip yeniden başlat',
    'management.autoUpdateRestartMinutes': 'Kimse bağlı değilken bekleme süresi',
    'management.playerStats': 'Oyuncu istatistiklerini topla (kim, ne zaman, ne kadar oynadı)',
    'management.playerStatsNote': 'Kayıtlar yalnızca bu bilgisayarda tutulur, hiçbir yere gönderilmez ve yedeklere girmez; telefondan da görülebilir.',
    'management.crashRestart': 'Sunucu beklenmedik şekilde kapanırsa yeniden başlat',
    'management.crashRestartNote': '30 dakikada en fazla 3 kez denenir; sonra sunucu kapalı kalır. Panelden ya da kısayoldan kapatma, gece kapanışı ve otomatik kapanma bunu tetiklemez.',
    'management.positionSample': 'Oyuncu konumlarını alma sıklığı',
    'management.sample100': '0,1 saniyede bir',
    'management.sample250': '0,25 saniyede bir',
    'management.sample500': '0,5 saniyede bir',
    'management.sample1000': 'Saniyede bir',
    'management.sample2000': '2 saniyede bir',
    'management.sample5000': '5 saniyede bir',
    'management.sample10000': '10 saniyede bir',
    'management.sample20000': '20 saniyede bir',
    'management.sample30000': '30 saniyede bir',
    'management.sample60000': 'Dakikada bir',
    'management.positionSampleLoad': 'Bu kadar sık almak bilgisayarı zorlayabilir.',
    'management.positionSampleNote': 'Oyuncular bağlıyken konumları bu sıklıkla alınır: haritadaki oyuncu noktaları bu kadar akıcı hareket eder; "Ne kadar ilerlediler" ve ısı haritası bu örneklerden hesaplanır (yaklaşık değerler). İstatistik toplama kapalıyken konumlar yalnızca panel açıkken alınır.',
    'management.runningBackup': 'Sunucu açıkken düzenli yedek al',
    'management.runningBackupOff': 'Kapalı',
    'management.runningBackup1': 'Saatte bir',
    'management.runningBackup2': '2 saatte bir',
    'management.runningBackup4': '4 saatte bir',
    'management.runningBackup6': '6 saatte bir',
    'management.runningBackupNote': 'Sunucu durmaz; dosyalar kopyalanırken kayıt birkaç saniye bekletilir. Yalnızca son yedekten beri biri oynadıysa alınır. Bu yedeklerin en yeni 3\'ü tutulur.',
    'management.autoUpdateRestartNote': 'Sunucu açıkken iki saatte bir yeni sürüm denetlenir. Yeni bir kararlı sürüm varsa ve seçilen süre boyunca kimse bağlı değilse sunucu kapatılır (yedek alınır), güncellenir ve kendiliğinden yeniden açılır; bu sırada biri bağlanırsa iptal edilir. Planlı ya da otomatik kapanış yarım saat içindeyse yapılmaz; güncelleme bir sonraki açılışta olur. En fazla 6 saatte bir yapılır.',
    'management.min10': '10 dk',
      'appUpdate.text': 'Minecraft Server Panel için yeni sürüm var: {name} (kullandığınız sürüm {current}).',
      'appUpdate.link': 'Sürüm sayfasını aç',
      'appUpdate.dismiss': 'Kapat',
      'appUpdate.install': 'Şimdi güncelle',
      'appUpdate.installing': 'İndiriliyor…',
      'appUpdate.stopFirst': 'Güncellemek için önce sunucuyu kapatın.',
      'appUpdate.askTitle': 'Panel güncellensin mi?',
      'appUpdate.askText': '{tag} sürümü GitHub\'dan indirilip doğrulanacak ve kurulacak. Panel birkaç dakikalığına kapanıp kendiliğinden yeniden açılır; Minecraft sunucusu, dünyalar, yedekler ve ayarlar etkilenmez.',
      'appUpdate.askYes': 'Güncelle',
      'appUpdate.overlayTitle': 'Panel güncelleniyor',
      'appUpdate.overlayText': 'Güncelleme bitince bu sayfa kendiliğinden yenilenir. Minecraft sunucusu bundan etkilenmez.',
      'appUpdate.overlaySlow': 'Güncelleme uzun sürdü. Ayrıntılar app\\logs klasöründeki app-update_….log dosyasında; panel açılmazsa masaüstündeki kısayolla açın.',
      'appUpdate.resultOk': 'Panel {to} sürümüne güncellendi.',
      'appUpdate.resultFailed': 'Panel güncellenemedi; önceki sürüm ({from}) yerinde: {reason}. Ayrıntılar: app\\logs\\{log}',      'management.power': 'Sunucu açılınca Yüksek Performans güç planına geç, kapanınca geri al',
      'management.powerNote': 'Açıkken, prize takılı dizüstü bilgisayarın kapağını kapatmak da sunucuyu durdurmaz. Kapalıyken bilgisayarın güç ayarlarına hiç dokunulmaz. Sunucu çalışırken bilgisayar her iki durumda da uykuya geçmez. Değişiklik sunucunun bir sonraki açılışında geçerli olur.',
      'management.welcome': 'Girenlere hoş geldin mesajı',
      'management.welcomeText': 'Mesaj metni (en fazla 200 karakter)',
      'management.welcomeExample': 'örn. Hoş geldin {ad}!',
      'management.welcomeNote': '**{ad}** yerine girenin adı, **{sayi}** yerine o an sunucudaki kişi sayısı yazılır. Mesajı yalnızca giren oyuncu görür.',
      'management.welcomeEmpty': 'Hoş geldin mesajı boş olamaz.',
      'management.summaryShutsDown': 'kimse yokken {duration} sonra kapanır',
      'management.summaryAutoOff': 'otomatik kapanma kapalı',
      'management.summaryWelcome': 'hoş geldin mesajı {status}',
      'management.summaryScheduledStop': 'her gün {time} kapanır',
      'management.notSaved': '· kaydedilmedi',

      'allowlist.title': 'İzinli oyuncular',
      'allowlist.key': 'Yalnızca listedekiler girebilsin',
      'allowlist.note': 'Açıkken listede olmayan biri girmeye çalışırsa sunucu onu almaz. İnternetten katılım için bu ayarın açık olması gerekir. Ad, oyuncunun oyunda görünen Xbox adıyla (gamertag) aynı olmalı.',
      'allowlist.listed': 'Listedekiler',
      'allowlist.inputPlaceholder': 'Xbox oyuncu adı (gamertag)',
      'allowlist.inputLabel': 'Listeye eklenecek oyuncu adı',
      'allowlist.add': 'Ekle',
      'allowlist.known': 'Tanınan oyuncular',
      'allowlist.addAll': 'Hepsini ekle',
      'allowlist.internetWhileOn': 'İnternetten katılım açıkken kapatılamaz.',
      'allowlist.inMaintenance': 'Yedek geri yüklenirken değiştirilemez.',
      'allowlist.statusOnBut': 'Açık, ancak {error}',
      'allowlist.statusOffError': 'Kapalı: aynı ağdaki herkes girebilir. {error}',
      'allowlist.statusOff': 'Kapalı: aynı ağdaki herkes girebilir.',
      'allowlist.statusOn': 'Açık: yalnızca listedeki {n} kişi girebilir.',
      'allowlist.statusEmpty': 'Açık ama liste boş; şu an kimse yeni giriş yapamaz.',
      'allowlist.counter': '{n} kişi',
      'allowlist.remove': 'Çıkar',
      'allowlist.removeTitle': '{name} adlı oyuncuyu listeden çıkar',
      'allowlist.addTitle': '{name} adlı oyuncuyu listeye ekle',
      'allowlist.unreadable': 'Liste okunamadı.',
      'allowlist.empty': 'Liste boş. Aşağıya oyuncunun adını yazıp ekleyin.',
      'allowlist.confirmText': 'Listede olmayan biri girmeye çalışırsa sunucu onu almaz.',
      'allowlist.confirmConnected': ' Şu an bağlı olanlar listeye kendiliğinden eklenir.',
      'allowlist.confirmOutside': (p) => ' Listede olmayan tanınan oyuncular: ' + p.names + (p.more ? ' ve ' + p.more + ' kişi daha' : '') +
        '. Girebilmeleri için önce onları da listeye ekleyin.',
      'allowlist.confirmQuestion': 'Yalnızca listedekiler girebilsin mi?',
      'allowlist.nameRule': 'Oyuncu adında yalnızca İngilizce harfler, rakamlar ve tek boşluk olabilir (en fazla 32 karakter).',
      'allowlist.requestSendFailed': '{name}: istek gönderilemedi',
      'allowlist.addFailed': 'eklenemedi',
      'allowlist.added': '{n} oyuncu listeye eklendi.',
      'allowlist.notAdded': 'Eklenemeyenler: {list}',

      'internet.title': 'İnternetten katılım (playit.gg)',
      'internet.status.off': 'Kapalı',
      'internet.status.starting': 'Başlatılıyor',
      'internet.status.on': 'Açık',
      'internet.status.error': 'Sorun var',
      'internet.note': 'Farklı ağdaki arkadaşlarınız (mobil veri, kendi evleri) da katılabilir. Ücretsiz playit.gg hizmetiyle çalışır; modeminizde ayar gerekmez. İsteğe bağlıdır; kapalıyken hiçbir şey çalışmaz.',
      'internet.conditionReading': 'İzin listesi okunuyor…',
      'internet.goAllowlist': 'İzin listesine git',
      'internet.conditionOff': 'İzin listesi kapalı. İnternetten katılım için açık olmalı.',
      'internet.conditionUnreadable': 'İzin listesi okunamadı (allowlist.json bozuk ya da başka bir programda açık olabilir).',
      'internet.conditionEmpty': 'İzin listesi açık ama boş. Önce listeye en az bir oyuncu ekleyin.',
      'internet.conditionPlayers': 'İzin listesi açık: yalnızca listedeki {n} kişi girebilir.',
      'internet.conditionOn': 'İzin listesi açık: yalnızca listedekiler girebilir.',
      'internet.agentDownloadTitle': 'playit aracını indir',
      'internet.agentReady': 'playit aracı hazır (playitd {version})',
      'internet.download': 'İndir',
      'internet.agentDescriptionStart': "GitHub'dan playit'in resmî, imzalı aracı (playitd ",
      'internet.agentSize': '7,5 MB',
      'internet.agentDescriptionEnd': ') indirilir; dosya özeti ve imzası doğrulanır.',
      'internet.downloadProgress': 'playit aracının indirilme ilerlemesi',
      'internet.linkAccount': 'playit.gg hesabına bağla',
      'internet.accountLinked': 'playit.gg hesabına bağlı',
      'internet.link': 'Bağla',
      'internet.agentFirst': 'Önce playit aracını indirin.',
      'internet.unlink': 'Bağlantıyı kaldır',
      'internet.removing': 'Kaldırılıyor…',
      'internet.accountDescription': 'Ücretsiz bir playit.gg hesabı gerekir; onayı tarayıcıda siz verirsiniz.',
      'internet.claimNote': "Açılan sayfada playit.gg'ye giriş yapın (hesabınız yoksa ücretsiz oluşturun) ve bu bilgisayarı onaylayın. Bu bağlantıyı kimseyle paylaşmayın.",
      'internet.claimCopyLabel': 'Hesap bağlama bağlantısını kopyala',
      'internet.claimCopied': 'Bağlantı kopyalandı. Kimseyle paylaşmayın.',
      'internet.connectionPreparing': 'Bağlantı hazırlanıyor…',
      'internet.key': 'İnternetten katılım',
      'internet.starting': 'Açılıyor…',
      'internet.stopping': 'Kapatılıyor…',
      'internet.orphan': 'Sunucu kapalı, ancak playit aracı hâlâ çalışıyor; internetten katılım açık kalmış olabilir.',
      'internet.offProblem': 'Kapalı; playit aracıyla ilgili bir sorun bildirildi.',
      'internet.stepsFirst': 'Önce yukarıdaki iki adımı tamamlayın.',
      'internet.computerOnly': 'Kurulum yalnızca sunucu bilgisayarından yapılabilir.',
      'internet.offSameNetwork': 'Kapalı: yalnızca aynı ağdaki oyuncular katılabilir.',
      'internet.onDifferentNetwork': 'Açık: farklı ağdaki arkadaşlarınız da katılabilir.',
      'internet.onPreparing': 'Açık; bağlantı hazırlanıyor…',
      'internet.onSetupFailed': 'Açık, ancak bağlantı kurulamadı.',
      'internet.onSoon': 'Açık; birkaç saniye içinde başlar.',
      'internet.onServerStarting': 'Açık; sunucu açılıyor.',
      'internet.onServerStopping': 'Açık; sunucu kapanıyor.',
      'internet.onServerOff': 'Açık; sunucu kapalı.',
      'internet.serverAddress': 'Sunucu adresi',
      'internet.addressCopyLabel': 'Sunucu adresini kopyala',
      'internet.portCopyLabel': 'Bağlantı noktasını kopyala',
      'internet.addressCopied': 'Sunucu adresi kopyalandı: {address}',
      'internet.portCopied': 'Bağlantı noktası kopyalandı: {port}',
      'internet.friendNote': 'Arkadaşlarınız: Minecraft > Oyna > Sunucular > Sunucu Ekle; bu iki bilgiyi yazsın. İzin listesinde olmayan kimse giremez.',
      'internet.lastAddress': 'Son bilinen adres: {address} · bağlantı noktası {port}',
      'internet.tunnelSite': "playit.gg'de tünel oluştur",
      'internet.newFeature': 'Yeni bir özellik: ilk kez kullanırken bir arkadaşınızla mobil veriden deneyin.',
      'internet.stopQuestion': 'İnternetten katılım kapatılsın mı?',
      'internet.stopText': 'İnternetten bağlanmış oyuncuların bağlantısı kesilir; aynı ağdaki (Wi-Fi) oyuncular etkilenmez.',
      'internet.removeQuestion': 'playit.gg bağlantısı kaldırılsın mı?',
      'internet.removeText': 'Bu bilgisayarın playit.gg bağlantısı silinir ve internetten katılım kapanır. Hesabınızdaki kaydı playit.gg/account/agents sayfasından ayrıca silebilirsiniz.',

      'console.title': 'Konsol',
      'console.folder': 'Kayıt klasörünü aç',
      'console.commandPlaceholder': 'Sunucu komutu (örn. list)',
      'console.commandWhileRunning': 'Sunucu çalışırken komut gönderilebilir',
      'console.commandLabel': 'Sunucu komutu',
      'console.send': 'Gönder',
      'console.messagePlaceholder': 'Tüm oyunculara mesaj',
      'console.messageWhenSomeoneJoins': 'Biri bağlanınca mesaj gönderilebilir',
      'console.messageWhileRunning': 'Sunucu çalışırken mesaj gönderilebilir',
      'console.messageLabel': 'Oyunculara mesaj',
      'console.sendMessage': 'Mesaj gönder',
      'console.messagePlayers': 'Oyunculara mesaj: ',
      'console.empty': 'Henüz kayıt yok. Sunucu başlatıldığında çıktısı burada görünür.',

      'world.title': 'Dünyalar',
      'world.new': 'Yeni dünya oluştur',
      'world.name': 'Ad',
      'world.nameExample': 'örn. Ada Macerasi',
      'world.seed': 'Tohum (isteğe bağlı)',
      'world.seedPlaceholder': 'Boşsa rastgele',
      'world.mode': 'Oyun modu',
      'world.create': 'Oluştur',
      'world.note': 'Dünya, sunucu bir sonraki başlatılışında oluşturulur. Eski dünyalar silinmez; listeden yeniden açabilirsiniz.',
      'world.duringUpdate': 'Güncelleme sürerken dünya değiştirilemez.',
      'world.inMaintenance': 'Yedek geri yüklenirken dünya değiştirilemez.',
      'world.waitingForConnection': 'Panel bağlantısı bekleniyor.',
      'world.stopFirst': 'Dünya değiştirmek ya da yeni dünya oluşturmak için önce sunucuyu kapatın.',
      'world.newLabel': 'yeni',
      'world.onFirstStart': 'ilk açılışta oluşturulacak',
      'world.seedText': 'tohum {seed}',
      'world.selected': 'Seçili',
      'world.current': 'Açık',
      'world.selectTitle': 'Sunucu bir sonraki açılışta bu dünyayı açar',
      'world.stopServerFirst': 'Önce sunucuyu kapatın',
      'world.select': 'Seç',
      'world.folder': ' · klasör: {folder}',
      'world.lastPlayed': ' · son oynanma ',
      'world.none': 'Henüz dünya yok.',
      'world.selectQuestion': '"{name}" seçilsin mi?',
      'world.selectQuestionText': 'Sunucu bir sonraki başlatılışında bu dünyayı açar. Şu anki dünya silinmez; istediğiniz zaman yeniden seçebilirsiniz.',
      'transfer.export': 'Dışa aktar',
      'transfer.exportTitle': 'Bu dünyayı .mcworld dosyası olarak indir',
      'transfer.exporting': 'Hazırlanıyor…',
      'transfer.exported': '"{name}" indiriliyor.',
      'transfer.importTitle': 'Dünya içe aktar (.mcworld)',
      'transfer.file': 'Dosya',
      'transfer.activate': 'İçe aktarınca bu dünyayı seç (yalnızca sunucu kapalıyken)',
      'transfer.import': 'İçe aktar',
      'transfer.importing': 'Yükleniyor…',
      'transfer.importNote': "Dünya her zaman yeni bir klasöre açılır; var olan dünyalar değiştirilmez. Dosya en fazla 1 GB olabilir. Bir dünyayı indirmek için listede Dışa aktar'a basın (yalnızca sunucu kapalıyken).",
      'transfer.tooLarge': 'Dosya çok büyük (en fazla 1 GB).',
      'transfer.chooseFile': 'Önce bir dosya seçin.',
      'packs.title': 'Kaynak ve davranış paketleri',
      'packs.world': 'Dünya',
      'packs.upload': 'Paket yükle (.mcpack / .mcaddon)',
      'packs.install': 'Kur',
      'packs.uploadNote': 'Paket denetlenir, sunucunun paket klasörüne yeni bir klasörle kurulur ve seçili dünyada açılır. Bir .mcaddon birden çok paket içerebilir. Dosya en fazla 256 MB olabilir. Paketler yalnızca sunucu kapalıyken değiştirilebilir.',
      'packs.note': 'Oyuncular sunucuya girerken açık kaynak paketlerini otomatik indirir. Davranış paketleri dünyada deneysel özellik gerektiriyorsa önce dünyada o özelliği açmanız gerekebilir.',
      'packs.required': 'Sunucuda texturepack-required açık: kaynak paketlerini kabul etmeyen oyuncular giremez.',
      'packs.stopFirst': 'Paketleri değiştirmek için önce sunucuyu kapatın.',
      'packs.noWorld': '"{world}" dünyası henüz oluşturulmadı; paketleri sunucu bir kez açılıp kapandıktan sonra açabilirsiniz.',
      'packs.type.resource': 'kaynak paketi',
      'packs.type.behavior': 'davranış paketi',
      'packs.on': 'açık',
      'packs.turnOn': 'Aç',
      'packs.turnOff': 'Kapat',
      'packs.remove': 'Kaldır',
      'packs.removeTitle': 'Paketi bütün dünyalarda kapatıp klasörünü sil',
      'packs.removeQuestion': '"{name}" kaldırılsın mı?',
      'packs.removeQuestionText': 'Paket önce bütün dünyalarda kapatılır, sonra panelin kurduğu klasörü silinir. Dünyalar silinmez.',
      'packs.other': 'panel dışında eklenmiş (yalnızca bilgi)',
      'packs.none': 'Panelden kurulmuş paket yok.',
      'packs.tooLarge': 'Dosya çok büyük (en fazla 256 MB).',

      'version.title': 'Sürüm',
      'version.check': 'Şimdi kontrol et',
      'version.checking': 'Kontrol ediliyor…',
      'version.installed': 'Kurulu sürüm',
      'version.latest': 'En son sürüm',
      'version.preview': 'Önizleme (Preview)',
      'version.lastCheck': 'Son kontrol',
      'version.seen': 'Görülen sürümler',
      'version.note': 'Telefondaki sürüm oyunun ana ekranında sağ altta yazar. Telefon sunucudan yeniyse sunucuyu güncelleyin. Preview sürümünü kullanan telefonlar bu sunucuya giremez.',
      'version.unknown': 'bilinmiyor',
      'version.newLabel': 'yeni',
      'version.installedLabel': 'kurulu',
      'version.notYetChecked': 'henüz yapılmadı',
      'version.updating': 'Güncelleniyor…',
      'version.progress': 'Güncelleme ilerlemesi',
      'version.interrupted': 'Son güncelleme yarıda kaldı. Sunucu dosyaları değişmediyse eski sürümle çalışmaya devam eder; yeniden deneyebilirsiniz.',
      'version.failed': 'Son güncelleme yapılamadı: {message}',
      'version.unknownError': 'bilinmeyen hata',
      'version.updated': '{old} → {new} güncellendi',
      'version.reinstalled': '{new} yeniden kuruldu',
      'version.updateButton': 'Sunucuyu güncelle',
      'version.newReleasedStart': 'Yeni sürüm çıktı: ',
      'version.newReleasedEnd': '. Telefonlar güncellendiyse sunucuyu da güncelleyin.',
      'version.computerOnly': 'Güncelleme yalnızca sunucu bilgisayarındaki panelden başlatılabilir.',
      'version.backupFirst': 'Önce otomatik yedek alınır; dünyalar ve ayarlar korunur.',
      'version.inMaintenance': 'Yedek geri yüklenirken güncellenemez.',
      'version.stopFirst': 'Güncellemek için önce sunucuyu kapatın.',
      'version.upToDate': 'Sunucu en son sürümde.',
      'version.upToDateVersion': 'Sunucu en son sürümde ({version}).',
    'version.autoOn': 'Otomatik güncelleme açık: sunucu her başlatılışında önce yeni kararlı sürüm denetlenir.',
    'version.autoRunning': 'Başlatmadan önce güncellemeler denetleniyor; sunucu ardından kendiliğinden açılır.',
    'version.autoFailed': 'Son otomatik güncelleme yapılamadı: {message} Sunucu mevcut sürümle açıldı.',
    'version.autoFailedShort': 'Sunucu mevcut sürümle açıldı.',
    'version.autoSkipped': 'Son başlatmada güncellemeler denetlenemedi (internet bağlantısı?); sunucu mevcut sürümle açıldı.',
      'version.newAvailable': 'Yeni sürüm var: {version}',
      'version.fetchFailed': 'Sürüm bilgisi alınamadı.',
      'version.firstSeen': 'ilk görülme {time}',
      'version.recordNone': 'Henüz kayıt yok.',
      'version.question': 'Sunucu güncellensin mi?',
      'version.questionText': '{old} sürümünden {new} sürümüne geçilecek. Önce yedek alınır; dünyalar ve ayarlar korunur. İndirme birkaç dakika sürebilir.',
      'version.update': 'Güncelle',

      'backup.title': 'Yedekler',
      'backup.note': 'Her kapanışta otomatik alınır; en yeni 10 yedek tutulur. **Geri yükle**, yedekteki bir dünyayı geri getirir; o dünyanın şu anki hali önce yedeklenir. Yalnızca sunucu kapalıyken yapılabilir.',
      'backup.worldSingle': 'dünya: {name}',
      'backup.worldCount': '{n} dünya',
      'backup.worldNone': 'dünya yok',
      'backup.reasonWorldNone': 'Bu yedekte dünya bulunamadı',
      'backup.reasonRunning': 'Geri yükleme sürüyor',
      'backup.reasonConnection': 'Panel bağlantısı bekleniyor',
      'backup.reasonUpdate': 'Güncelleme sürerken geri yüklenemez',
      'backup.before': 'geri yükleme öncesi',
      'backup.beforeTitle': 'Son geri yüklemeden hemen önce alınan yedek',
      'backup.restoreTitle': 'Bu yedekteki bir dünyayı geri yükle',
      'backup.restore': 'Geri yükle',
      'backup.restoring': 'Geri yükleniyor…',
      'backup.none': 'Henüz yedek yok. İlk yedek sunucu kapatılınca alınır.',
      'backup.kept': ' (+{n} korunan)',
      'backup.keptTitle': 'Geri yüklenen yedek, sınır aşılsa da bir sonraki yedeğe kadar silinmez.',
      'backup.question': 'Yedekten geri yüklensin mi?',
      'backup.questionText': '{date} tarihli yedekten seçtiğiniz dünya geri yüklenir. Önce o dünyanın şu anki hali yedeklenir; sonra dünya bu yedekteki kopyasıyla değiştirilir ve sunucu bir sonraki açılışta bu dünyayı açar. Sunucu ayarları değişmez.',
      'backup.oldestKept': ' En fazla {n} yedek tutulur; geri yüklediğiniz bu yedek en eskisi olsa da bir sonraki yedeğe kadar silinmez.',
      'backup.oldestDeleted': ' En fazla {n} yedek tutulduğu için yeni yedek alınırken en eski yedek silinir.',
      'backup.choiceLabel': 'Geri yüklenecek dünya',
      'backup.selected': '{name} (yedek alınırken seçili olan)',
      'backup.ok': 'Geri yükleme tamamlandı.',
      'backup.failed': 'Geri yükleme yapılamadı.',
      'backup.responseNone': 'Geri yükleme isteğine yanıt alınamadı. İşlem sürüyorsa bitince listeler yenilenir; ayrıntılar kayıt klasöründeki geri yükleme kaydında.',
      'backup.second': 'Kopya: {folder} · {n} yedek',
      'backup.secondLast': ' · en yenisi {when}',
      'backup.secondUnavailable': 'Yedek klasörüne şu an ulaşılamıyor ({folder}). Sürücü takılınca sonraki yedekler yine kopyalanır.',
      'backup.importTitle': 'Dosyadan geri yükle…',
      'backup.importButton': 'Ekle ve geri yükle',
      'backup.importNote': 'Google Drive, OneDrive ya da başka bir yerden indirdiğiniz bir panel yedeğini (backup_….zip) seçin. Dosya önce yedekler listesine eklenir (asıl tarihiyle), sonra hangi dünyanın geri yükleneceğini seçersiniz. En fazla 4 GB. Eklenen yedek buluta yeniden yüklenmez; diğer yedekler gibi 10 yeni yedek alınınca silinir.',
      'backup.importTooLarge': 'Dosya çok büyük (en fazla 4 GB).',
      'backup.importStopFirst': 'Yedek listeye eklendi; geri yüklemek için önce sunucuyu kapatın.',

      'phone.title': 'Telefondan erişim',
      'phone.key': 'Bu panel telefonlardan da açılabilsin',
      'phone.note': 'Yalnızca bu bilgisayarla aynı Wi-Fi ağındaki telefonlar girebilir; girişte PIN sorulur. İlk açışta bu bilgisayarda Windows izin penceresi çıkar, **Evet** deyin. Açıkken panel arka planda çalışmaya devam eder ve Windows açılınca kendiliğinden başlar.',
      'phone.openAddress': 'Telefonun tarayıcısında şu adresi açın',
      'phone.addressNote': 'Bilgisayarın birden fazla ağ adresi var (ör. VPN ya da kablolu bağlantı): telefonun bağlı olduğu Wi-Fi ağındaki adresi açın. **QR kodu** düğmesi o adresin kodunu gösterir.',
      'phone.homeScreenNote': "Ana ekrana eklemek için iPhone'da Safari'de Paylaş → **Ana Ekrana Ekle**; Android'de Chrome menüsünde **Ana ekrana ekle**. Bağlantı şifresiz (http) olduğundan Android bunu uygulama olarak değil kısayol olarak ekler.",
      'phone.newPin': 'Yeni PIN (6–10 rakam)',
      'phone.newPinRepeat': 'Yeni PIN (tekrar)',
      'phone.setPin': 'PIN belirle',
      'phone.changePin': "PIN'i değiştir",
      'phone.pinNote': 'PIN değişince telefonlardaki oturumlar kapanır. Ev ağındaki bağlantı şifrelenmez; banka kartı ya da telefon kilidi gibi önemli bir yerde kullandığınız bir şifreyi PIN yapmayın.',
      'phone.pinExists': '· belirlendi',
      'phone.pinNone': '· henüz belirlenmedi',
      'phone.sessions': 'Telefon oturumları',
      'phone.closeSessions': 'Telefon oturumlarını kapat',
      'phone.closingSessions': 'Kapatılıyor…',
      'phone.sessionCount': '{n} oturum açık',
      'phone.sessionNone': 'Açık oturum yok',
      'phone.enabling': 'Açılıyor… Bu bilgisayarda Windows izin penceresi çıkarsa Evet deyin.',
      'phone.disabling': 'Kapatılıyor…',
      'phone.networkOff': 'Açık, ancak panel şu an yalnızca bu bilgisayardan açılabiliyor; telefonlar bağlanamaz. Kapatıp yeniden açın.',
      'phone.ruleNone': 'Açık, ancak Windows güvenlik duvarı izni bulunamadı; telefonlar bağlanamayabilir. Kapatıp yeniden açın.',
      'phone.on': 'Açık: aynı Wi-Fi ağındaki telefonlar PIN ile girebilir.',
      'phone.offNoPin': 'Kapalı. Açmak için önce bir PIN belirleyin.',
      'phone.off': 'Kapalı: panel yalnızca bu bilgisayardan açılabilir.',
      'phone.addressCopyLabel': '{address} adresini kopyala',
      'phone.addressCopied': 'Adres kopyalandı: {address}',
      'phone.qr': 'QR kodu',
      'phone.qrTitle': 'Bu adresin QR kodunu göster',
      'phone.qrLabel': 'QR kodu: {address}',
      'phone.addressNone': 'Bu bilgisayarın ağ adresi bulunamadı. Wi-Fi ağına bağlı mı?',
      'phone.scanWithCamera': 'Telefonun kamerasıyla okutun',
      'phone.pinFirst': 'Açmadan önce bir PIN belirleyin (6–10 rakam).',
      'phone.enableQuestion': 'Telefondan erişim açılsın mı?',
      'phone.enableText': 'Aynı Wi-Fi ağındaki telefonlar bu paneli tarayıcıda açıp PIN ile girebilir.',
      'phone.enableTextPin': ' Yazdığınız yeni PIN kaydedilir; eski PIN artık geçmez.',
      'phone.enableTextRule': ' Bu bilgisayarda Windows izin penceresi çıkacak; "Evet" deyin (güvenlik duvarına yalnızca ev ağı için izin eklenir).',
      'phone.enableTextEnd': ' Panel bundan sonra arka planda çalışır ve Windows açılınca kendiliğinden başlar.',
      'phone.disableQuestion': 'Telefondan erişim kapatılsın mı?',
      'phone.disableText': 'Telefonlardaki oturumlar kapanır ve panel yalnızca bu bilgisayardan açılabilir. Panel artık Windows ile birlikte başlamaz.',
      'phone.sessionNoneNotification': 'Açık telefon oturumu yok.',
      'phone.sessionQuestion': 'Telefon oturumları kapatılsın mı?',
      'phone.sessionText': 'Panele telefondan girilmiş {n} oturum kapanır. Telefonlardan yeniden girmek için PIN gerekir.',
      'phone.closeAllSessions': 'Oturumları kapat',
      'pin.pattern': 'PIN 6–10 rakamdan oluşmalı (yalnızca rakam).',
      'pin.mismatch': 'İki PIN aynı değil.',
      'pin.changeQuestion': 'PIN değiştirilsin mi?',
      'pin.changeWithSession': 'Telefonlardaki {n} oturum kapanır; telefonlardan yeni PIN ile yeniden girilir.',
      'pin.changeText': 'Telefonlardan bundan sonra yeni PIN ile girilir.',
      'pin.change': 'Değiştir',

      'login.short': "Bilgisayardaki panelde belirlenen PIN'i girin.",
      'login.button': 'Giriş',
      'login.forgot': "PIN'i unuttuysanız bilgisayardaki panelde **Telefondan erişim** bölümünden yenisini belirleyin.",
      'login.off': 'Telefondan erişim şu an kapalı. Bilgisayardaki panelde Telefondan erişim açılınca buradan girebilirsiniz.',
      'login.session': "Oturum kapandı (süresi doldu, PIN değişti ya da bilgisayardan kapatıldı). Devam etmek için PIN'i girin.",
      'login.initial': "Bu paneli telefondan kullanmak için bilgisayardaki panelde belirlenen PIN'i girin.",
      'login.pinPattern': 'PIN 6–10 rakamdan oluşur.',
      'login.cookieOff': 'Tarayıcıda çerezler kapalı. Giriş için bu siteye çerez izni verin.',
      'login.loggingIn': 'Giriş yapılıyor…',
      'login.cookieNotStored': 'PIN doğru, ancak tarayıcı oturum çerezini saklamadı. Bu site için çerezlere izin verip yeniden deneyin.',
      'login.tooManyAttempts': 'Çok fazla hatalı deneme. 10 dakika sonra yeniden deneyin.',
      'login.accessOff': 'Telefondan erişim kapalı. Bilgisayardaki panelden açılabilir.',
      'login.failed': 'Giriş yapılamadı (HTTP {code}).',
      'login.unreachable': 'Panele ulaşılamadı. Bilgisayar açık mı, telefon aynı Wi-Fi ağında mı?',

      'stop.question': 'Sunucu kapatılsın mı?',
      'stop.withPlayers': 'Bağlı {n} oyuncuya 30 saniye önceden haber verilir. Ardından dünya kaydedilir ve yedek alınır.',
      'stop.empty': 'Dünya kaydedilir ve yedek alınır.',
      'stop.power': ' Bilgisayarın güç ayarları eski haline döner.',
      'stop.commandText': 'Dünya kaydedilir ve yedek alınır. Bağlı oyunculara 30 saniye önceden haber verilir.',

      'footer.window': 'Bu pencereyi kapatmak sunucuyu kapatmaz.',
      'footer.serverFolder': 'Sunucu klasörünü aç',
      'theme.label': 'Tema',
      'theme.auto': 'Sistem ayarı',
      'theme.light': 'Açık',
      'theme.dark': 'Koyu',
      'theme.grass': 'Çimen',
      'theme.nether': 'Nether',
      'theme.end': 'End',
      'overlay.closed': 'Panel kapandı',
      'overlay.unreachable': 'Panele ulaşılamıyor',
      'overlay.localNote': 'Masaüstündeki **Sunucu Paneli** kısayoluyla yeniden açabilirsiniz. Minecraft sunucusu bundan etkilenmez.',
      'overlay.remoteNote': 'Bilgisayar kapalı ya da uykuda olabilir, telefon aynı Wi-Fi ağında olmayabilir ya da telefondan erişim kapatılmış olabilir. Bağlantı gelince sayfa kendiliğinden düzelir.',
      'edition.label': 'Sunucu türü',
      'banner.javaSetup': 'Java sunucusu henüz kurulu değil. Aşağıdaki "Java sunucusunu kur" bölümünden kurabilir ya da üstten Bedrock sunucusuna dönebilirsiniz.',
      'javaSetup.title': 'Java sunucusunu kur (Paper)',
      'javaSetup.note': 'Java Edition oyuncuları için ayrı bir sunucu kurulur: Paper sunucusu ve onu çalıştıran Java (Eclipse Temurin) internetten indirilir (yaklaşık 100 MB) ve indirilen dosyaların özeti doğrulanır. Bedrock sunucusu ve dünyaları olduğu gibi kalır; sunucu kapalıyken üstteki düğmeyle istediğiniz zaman geri dönebilirsiniz.',
      'javaSetup.eula': "Minecraft Son Kullanıcı Lisans Sözleşmesi'ni (EULA) okudum ve kabul ediyorum",
      'javaSetup.eulaLink': 'Sözleşmeyi aç (aka.ms/MinecraftEULA)',
      'javaSetup.memory': 'Sunucunun kullanabileceği bellek',
      'javaSetup.memoryRecommended': '4 GB (önerilen)',
      'javaSetup.memoryNote': 'Bellek, bilgisayarın toplam belleğinin yarısını geçemez; 10 oyuncuya kadar 4 GB yeterlidir. Sonradan Sunucu ayarları > Yönetim bölümünden değiştirilebilir.',
      'javaSetup.install': 'Kur',
      'javaSetup.installing': 'Kuruluyor…',
      'javaSetup.computerOnly': 'Kurulum yalnızca bilgisayardaki panelden yapılabilir.',
      'javaSetup.progress': 'Java sunucusunun kurulma ilerlemesi',
      'geyser.title': 'Bedrock oyuncuları (Geyser)',
      'geyser.key': 'Telefon ve tabletlerden (Bedrock Edition) girilebilsin',
      'geyser.note': 'Açılınca Geyser ve Floodgate eklentileri GeyserMC\'nin resmî sitesinden indirilir, özetleri doğrulanır ve Java sunucusuna kurulur. Bedrock oyuncuları Xbox hesaplarıyla girer; adlarının başına Floodgate öneki (varsayılan ".") eklenir. Kapatınca eklentiler silinmez, java\\plugins-disabled klasörüne taşınır. Yalnızca sunucu kapalıyken değiştirilebilir.',
      'geyser.update': 'Geyser\'i güncelle',
      'geyser.computerOnly': 'Açıp kapatmak yalnızca bilgisayardaki panelden yapılabilir.',
      'geyser.progress': 'Geyser kurulma ilerlemesi',
      'geyser.on': 'Açık',
      'geyser.off': 'Kapalı',
      'geyser.missing': 'Açık, ama eklentiler java\\plugins klasöründe yok: yeniden kurmak için kapatıp açın.',
      'geyser.badPrefix': 'Floodgate ayarındaki ad öneki kullanılamıyor (plugins\\floodgate\\config.yml): Bedrock oyuncuları listelerde tanınmaz.',
      'geyser.stopFirst': 'Değiştirmek için önce sunucuyu kapatın.',
      'geyser.installing': 'Geyser kuruluyor…',
      'geyser.failed': 'Geyser kurulamadı: {message}',
      'geyser.interrupted': 'Geyser kurulumu yarıda kesildi. Yeniden açabilirsiniz.',
      'geyser.turnOffQuestion': 'Bedrock oyuncuları kapatılsın mı?',
      'geyser.turnOffText': 'Geyser ve Floodgate java\\plugins-disabled klasörüne taşınır (silinmez); yeniden açınca oradan geri alınır.',
      'geyser.turnOff': 'Kapat',
      'geyser.join': 'Telefondan ya da tabletten: Oyna > Sunucular > Sunucu Ekle; adres {ip}, bağlantı noktası {port}. Sunucu "LAN Oyunları" listesinde görünmez. Cihaz bu bilgisayarla aynı ağda olmalı ve oyunun sürümünü Geyser desteklemeli (çok yeni bir sürüm Geyser güncellenene kadar giremeyebilir). Konsollar (Xbox, PlayStation, Switch) listeye kendi sunucu eklenemediği için giremez.',
      'geyser.joinNoNetwork': 'Telefondan ya da tabletten: Oyna > Sunucular > Sunucu Ekle; adres bu bilgisayarın yerel ağ adresi, bağlantı noktası {port}. Sunucu "LAN Oyunları" listesinde görünmez.',
      'javaSetup.eulaRequired': "Kurmak için önce Minecraft EULA'yı kabul edin.",
      'javaSetup.stopFirst': 'Kurmak için önce sunucuyu kapatın.',
      'javaSetup.failed': 'Kurulum tamamlanamadı: {message}',
      'javaSetup.interrupted': 'Kurulum yarıda kesildi. Yeniden deneyebilirsiniz.',
      'settings.motd': 'Sunucu açıklaması (sunucu listesinde görünen)',
      'settings.viewDistanceJava': 'Görüş mesafesi (3–32)',
      'settings.simulationDistanceJava': 'Simülasyon mesafesi (3–32)',
      'settings.spawnProtection': 'Doğma noktası koruması (blok, 0–64)',
      'settings.allowFlight': 'Uçmaya izin ver (kapalıyken uçan oyuncular hile şüphesiyle atılır)',
      'settings.pvp': 'Oyuncular birbirine zarar verebilsin (PvP)',
      'management.javaMemory': 'Java sunucusunun belleği',
      'management.javaMemoryNote': 'Sunucu bir sonraki açılışında geçerli olur. Bilgisayarın toplam belleğinin yarısını geçemez; 10 oyuncuya kadar 4 GB yeterlidir.',
      'allowlist.noteJava': 'Açıkken listede olmayan biri girmeye çalışırsa sunucu onu almaz. Ad, oyuncunun Java Edition kullanıcı adıyla aynı olmalı. Sunucu kapalıyken yalnızca daha önce bu sunucuya girmiş oyuncular eklenebilir; yeni bir oyuncuyu eklemek için sunucuyu açın.',
      'allowlist.offlineMode': 'server.properties dosyasında online-mode kapalı: oyuncu adları Mojang hesabıyla doğrulanmıyor, herkes listedeki bir adla girebilir.',
      'allowlist.inputPlaceholderJava': 'Java kullanıcı adı',
      'allowlist.nameRuleJava': 'Java kullanıcı adı 3–16 karakter olmalı; yalnızca İngilizce harfler, rakamlar ve _ olabilir.',
      'allowlist.nameRuleGeyser': 'Java kullanıcı adı 3–16 karakter olmalı; yalnızca İngilizce harfler, rakamlar ve _ olabilir. Bedrock oyuncusunu başına {prefix} koyarak yazın (ör. {prefix}Ali).',
      'allowlist.noteGeyser': 'Bedrock oyuncuları (Geyser): adı Xbox adının başına {prefix} koyarak yazın (ör. {prefix}Ali; boşluklar _ olur). Liste Floodgate ile tutulur; oyuncu daha önce girmemişse sunucu açıkken eklenmelidir.',
      'world.levelType': 'Dünya türü',
      'world.levelTypeNormal': 'Normal',
      'world.levelTypeFlat': 'Düz',
      'world.levelTypeLargeBiomes': 'Büyük biyomlar',
      'world.levelTypeAmplified': 'Yükseltilmiş (bilgisayarı yorar)',
      'version.newerMinecraft': 'Yeni Minecraft sürümü',
      'version.noteJava': 'Oyuncunun Minecraft Java sürümü sunucununkiyle aynı olmalı (oyunun başlatıcısında sürüm seçilebilir). Aynı Minecraft sürümünün yeni Paper yapıları hata düzeltmesidir; yeni bir Minecraft sürümüne geçiş ise dünyaları kalıcı olarak dönüştürür.',
      'version.runtime': 'Java: {name}',
      'version.newBuildStart': 'Yeni Paper yapısı çıktı: ',
      'version.newBuildEnd': '. Hata düzeltmeleri içerir; dünyalar ve ayarlar korunur.',
      'version.upgradeStart': 'Yeni Minecraft sürümü çıktı: ',
      'version.upgradeEnd': '. Geçiş dünyaları yeni sürüme dönüştürür ve geri alınamaz (önce yedek alınır). Oyuncuların da oyunda bu sürümü seçmesi gerekir.',
      'version.upgradeButton': 'Minecraft {version} sürümüne geç',
      'version.upgradeQuestion': 'Minecraft {version} sürümüne geçilsin mi?',
      'version.upgradeQuestionText': 'Sunucu {old} sürümünden Minecraft {new} sürümüne geçecek. Önce yedek alınır. Dünyalar yeni sürümde açıldıktan sonra eski sürümle açılamaz; oyuncuların da bu sürümü seçmesi gerekir.',
      'version.upgrade': 'Geç',
      'version.javaQuestionText': '{old} yerine {new} kurulacak. Önce yedek alınır; dünyalar ve ayarlar korunur.',
      'rule.doInsomnia': 'Uzun süre uyumayanlara fantomlar gelsin',
      'rule.showDeathMessages': 'Ölüm mesajları sohbette görünsün',
      'rule.announceAdvancements': 'Başarımlar sohbette duyurulsun',
      'rule.fallDamage': 'Düşme hasarı olsun',
      'rule.fireDamage': 'Ateş hasarı olsun',
      'rule.drowningDamage': 'Boğulma hasarı olsun',
      'banner.javaFirewall': 'Güvenlik duvarında Java sunucusu için izin kuralı yok: yerel ağdaki oyuncular bağlanamaz. Kuralları eklemek için Windows bir kez izin ister.',
      'banner.javaFirewallRemote': 'Güvenlik duvarında Java sunucusu için izin kuralı yok: yerel ağdaki oyuncular bağlanamaz. Kurallar bilgisayardaki panelden eklenebilir.',
      'banner.javaFirewallButton': 'Kuralları ekle',
      'banner.javaFirewallWaiting': 'Windows izni bekleniyor…',
      'diag.open': 'Bağlanamıyor musun? Kontrol et',
      'diag.title': 'Bağlantı kontrolü',
      'diag.again': 'Yeniden kontrol et',
      'diag.checking': 'Kontrol ediliyor…',
      'diag.checkedAt': '{time} itibarıyla',
      'diag.error': 'Kontrol yapılamadı; biraz sonra yeniden deneyin.',
      'diag.unknownProgram': 'bilinmeyen bir program',
      'diag.overall.ok': 'Bu bilgisayarda bağlanmayı engelleyen bir şey bulunmadı. Sorun sürerse aşağıdaki notlara bakın.',
      'diag.overall.warn': 'Bağlanmayı etkileyebilecek uyarılar var.',
      'diag.overall.fail': 'Bağlanmayı engelleyen sorunlar bulundu.',
      'diag.status.ok': 'Tamam',
      'diag.status.warn': 'Uyarı',
      'diag.status.fail': 'Sorun',
      'diag.status.info': 'Bilgi',
      'diag.status.skip': 'Atlandı',
      'diag.status.unknown': 'Bilinmiyor',
      'diag.noteNetwork': 'Telefon ile bilgisayar aynı ağda olmalı. Misafir Wi-Fi ağları ve bazı modemlerdeki "istemci yalıtımı" (AP isolation) ayarı cihazların birbirini görmesini engeller; panel bunu göremez.',
      'diag.noteIos': 'iPhone ve iPad\'de Ayarlar > Minecraft > Yerel Ağ izni açık olmalı.',
      'diag.noteSecurity': 'Başka bir güvenlik programının güvenlik duvarı da bağlantıları engelleyebilir; panel yalnızca Windows Güvenlik Duvarı\'nı denetler.',
      'diag.noteReadOnly': 'Bu kontrol yalnızca okur, hiçbir ayarı değiştirmez.',
      'diag.server': 'Sunucu',
      'diag.server.ok': 'Sunucu çalışıyor.',
      'diag.server.info': 'Sunucu açılıyor ya da kapanıyor; birkaç saniye sonra yeniden kontrol edin.',
      'diag.server.fail': 'Panelin yönetmediği bir sunucu çalışıyor; önce onu durdurun (üstteki uyarıya bakın).',
      'diag.server.skip': 'Sunucu kapalı: oyuncuların girebilmesi için başlatın. Diğer denetimler yine yapıldı.',
      'diag.ports': 'Bağlantı noktası',
      'diag.ports.ok': 'Sunucu {port} bağlantı noktasını dinliyor.',
      'diag.ports.fail': '{protocol} {port} bağlantı noktasını başka bir program kullanıyor: {program}. Sunucu bu noktayı açamaz; o programı kapatın (örneğin bu bilgisayarda açık Minecraft ya da başka bir sunucu).',
      'diag.ports.skip': 'Bağlantı noktası sunucu çalışırken denetlenir; şu an başka bir program onu tutmuyor.',
      'diag.ports.unknown': 'Bağlantı noktaları okunamadı.',
      'diag.portsClosed': 'Dinlenen bağlantı noktası',
      'diag.portsClosed.fail': 'Sunucu çalışıyor ama {protocol} {port} bağlantı noktasını dinlemiyor. Sunucuyu yeniden başlatın; sorun sürerse sunucu günlüğüne bakın.',
      'diag.portsClosed.warn': 'Sunucu IPv6 bağlantı noktasını ({protocol} {port}) dinlemiyor; IPv4 ile bağlanma etkilenmez.',
      'diag.customPort': 'Değiştirilmiş bağlantı noktası',
      'diag.customPort.warn': 'Sunucu {port} bağlantı noktasını kullanıyor; güvenlik duvarı kuralları yalnızca {default} için eklendi. Oyuncular giremiyorsa {default} değerine geri alın.',
      'diag.firewallRules': 'Güvenlik duvarı kuralları',
      'diag.firewallRules.ok': 'Sunucunun izin kuralları yerinde.',
      'diag.firewallRules.warn': 'Panelin eklediği izin kuralları eksik ya da değişmiş. Kuralları elle eklemediyseniz yerel ağdaki oyuncular giremeyebilir.',
      'diag.firewallRules.unknown': 'Güvenlik duvarı kuralları okunamadı.',
      'diag.firewallBlock': 'Engelleme kuralları',
      'diag.firewallBlock.ok': 'Sunucuyu özel ağda engelleyen bir kural yok.',
      'diag.firewallBlock.fail': 'Güvenlik duvarında sunucuyu özel ağda engelleyen {n} kural var (çoğunlukla Windows\'un "erişime izin verilsin mi" sorusunda İptal seçilince oluşur). Windows Defender Güvenlik Duvarı > Gelişmiş ayarlar > Gelen Kuralları içinde bulup kapatın; panel bu kuralları silmez.',
      'diag.firewallBlock.unknown': 'Engelleme kuralları okunamadı.',
      'diag.firewallProfile': 'Özel ağ güvenlik duvarı',
      'diag.firewallProfile.ok': 'Özel ağlarda izin kuralları geçerli.',
      'diag.firewallProfile.fail': 'Özel ağlar için "Tüm gelen bağlantıları engelle" açık: izin kuralları işlemez. Windows Güvenliği > Güvenlik duvarı ve ağ koruması > Özel ağ içinde bu seçeneği kapatın.',
      'diag.firewallProfile.unknown': 'Güvenlik duvarı ayarı okunamadı.',
      'diag.networkProfile': 'Ağ türü',
      'diag.networkProfile.ok': 'Bilgisayar özel ağda.',
      'diag.networkProfile.fail': 'Ağ "Ortak" olarak ayarlı ({names}): güvenlik duvarı sunucuya gelen bağlantıları engeller. Ev ağınızsa "Özel" yapın (Ayarlar > Ağ ve İnternet > ağın özellikleri).',
      'diag.networkProfile.warn': 'Bilgisayar bir etki alanı (iş) ağında ({names}): kuralları ağ yöneticisi belirler.',
      'diag.networkProfile.skip': 'Varsayılan ağ geçidi olan bir ağ bağlantısı yok.',
      'diag.networkProfile.unknown': 'Ağ türü okunamadı.',
      'diag.addresses': 'Adres',
      'diag.addresses.ok': 'Bu bilgisayarın yerel ağ adresi: {ip}',
      'diag.addresses.info': 'Bilgisayarın birden çok adresi var ({ips}); telefonun bağlı olduğu ağdakini kullanın.',
      'diag.addresses.warn': 'Bir bağlantı 169.254 ile başlayan bir adres almış ({ips}): o bağlantı modemden adres alamıyor.',
      'diag.addresses.fail': 'Bilgisayar bir yerel ağa bağlı değil.',
      'diag.javaVersion': 'Minecraft sürümü',
      'diag.javaVersion.info': 'Java sunucusu Minecraft {version} sürümünde: Java oyuncuları aynı sürümü seçmeli.',
      'diag.geyserVersion': 'Geyser',
      'diag.geyserVersion.ok': 'Geyser güncel.',
      'diag.geyserVersion.warn': 'Geyser\'in daha yeni bir sürümü var: oyunun yeni sürümündeki Bedrock oyuncuları giremeyebilir. Geyser kartından güncelleyin.',
      'diag.geyserVersion.unknown': 'Geyser sürümü henüz denetlenmedi.',
      'diag.version': 'Sunucu sürümü',
      'diag.version.ok': 'Sunucu sürümü ({installed}) güncel.',
      'diag.version.fail': 'Sunucu {installed} sürümünde, en yeni sürüm {latest}: güncellenmiş oyunlar eski sunucuya giremez. Sürüm kartından güncelleyin.',
      'diag.version.unknown': 'En yeni sürüm son bir gün içinde denetlenmedi; Sürüm kartından denetleyin.',
      'diag.joinBedrock': 'Nasıl girilir',
      'diag.joinBedrock.info': 'Telefon aynı ağdayken Minecraft > Oyna > Arkadaşlar > LAN Oyunları altında "{name}" görünür. Görünmezse Sunucular > Sunucu Ekle: adres {ip}, bağlantı noktası {port}.',
      'diag.joinJava': 'Java oyuncuları',
      'diag.joinJava.info': 'Minecraft Java Edition > Çok Oyunculu > Sunucu Ekle: adres {ip}:{port}.',
      'diag.joinGeyser': 'Bedrock oyuncuları',
      'diag.joinGeyser.info': 'Telefon ve tabletler Oyna > Sunucular > Sunucu Ekle ile girer: adres {ip}, bağlantı noktası {port}. Java sunucusu LAN Oyunları altında görünmez.',
      'diag.lanVisibility': 'LAN görünürlüğü',
      'diag.lanVisibility.warn': 'server.properties içinde enable-lan-visibility=false: sunucu LAN Oyunları altında görünmez, oyuncular adresle eklemeli.',
      'diag.allowlist': 'İzin listesi',
      'diag.allowlist.info': 'İzin listesi açık: yalnızca listedeki oyuncular girebilir.',
      'diag.full': 'Sunucu dolu',
      'diag.full.warn': 'Sunucu dolu ({n}/{max}): yeni oyuncular giremez.',
      'diag.disk': 'Boş disk alanı',
      'diag.disk.ok': '{drive} sürücüsünde {free} boş.',
      'diag.disk.warn': '{drive} sürücüsünde yalnızca {free} boş: yedekler yakında sığmayabilir. Yer açın.',
      'diag.disk.fail': '{drive} sürücüsünde yalnızca {free} boş: bir sonraki yedek sığmayabilir ve dünya zarar görebilir. Hemen yer açın.',
      'diag.disk.unknown': 'Boş alan okunamadı.',
      'diag.fix.versionCard': 'Sürüm kartına git',
      'diag.fix.geyserCard': 'Geyser kartına git',
      'diag.fixButton': 'Düzelt (Windows bir kez izin ister)',
      'diag.fixRemote': 'Ağ türü ve güvenlik duvarı kuralları bilgisayardaki panelden düzeltilebilir.',
      'diag.fixTitle': 'Bağlantı sorunlarını düzelt',
      'diag.fix.network': 'Ortak olarak ayarlı ağ Özel yapılacak ({names}).',
      'diag.fix.firewall': 'Sunucunun güvenlik duvarı izin kuralları yeniden oluşturulacak; başka kurallara dokunulmaz.',
      'diag.fixPublicWarning': 'Bunu yalnızca ev ağınızda yapın. Kafe, okul, otel gibi herkese açık ağlarda bunu yapmayın.',
      'diag.fixAsk': 'Windows bir kez yönetici izni ister.',
      'diag.fixYes': 'Düzelt',
      'diag.fixWaiting': 'Windows izni bekleniyor…',
      'join.title': 'Telefonda Minecraft\'a ekle',
      'join.link': 'Minecraft\'a ekle (bu telefonda)',
      'join.linkNote': 'Minecraft açılır ve sunucu Sunucular listesine eklenir. iPhone ve iPad\'de Minecraft açılsa da sunucu eklenmeyebilir. Açılmazsa ya da sunucu eklenmezse Sunucular → Sunucu Ekle ile adresi elle girin: {address}',
      'join.qrShow': 'Telefon kamerasıyla eklemek için QR kodu',
      'join.qrNote': 'Telefonun kamerasıyla tarayın: Minecraft açılır ve sunucu Sunucular listesine eklenir. iPhone ve iPad\'de sunucu eklenmeyebilir; o zaman Sunucular → Sunucu Ekle ile adresi elle girin. Konsollarda çalışmaz. Adres:',
      'join.qrLabel': 'Sunucuyu Minecraft\'a ekleyen QR kodu: {address}',
      'geyser.trust': 'İlk girişte oyunun sorduğu "Trust" (güven) sorusuna Evet deyin; bu bir kez sorulur.',
      'geyser.configWarning': 'Geyser ayarı telefonların bağlanmasını engelleyebilir: {problem}',
      'geyser.configFile': 'Ayar dosyası: java\\plugins\\Geyser-Spigot\\config.yml (panel bu dosyayı değiştirmez).',
      'geyser.problem.transport': 'bedrock.transport nethernet değil (both ile oyun, güvenlik duvarının izin vermediği webrtc-port bağlantı noktasına geçer)',
      'geyser.problem.address': 'bedrock.address 127.0.0.1: yalnızca bu bilgisayar bağlanabilir; 0.0.0.0 yapın',
      'geyser.problem.port': 'bedrock.port 19132 değil: güvenlik duvarı kuralları yalnızca 19132 için',
      'geyser.problem.nxs': 'signaling mode nxs: girişler Xbox hizmeti üzerinden kurulur; yerel ağ için builtin önerilir',
      'diag.geyserConfig': 'Geyser ayarları',
      'diag.geyserConfig.warn': 'Geyser ayarı telefonların bağlanmasını engelleyebilir: {problem}. Ayar dosyası java\\plugins\\Geyser-Spigot\\config.yml; panel bu dosyayı değiştirmez.',
      'banner.diskWarn': '{drive} sürücüsünde yalnızca {free} boş yer kaldı: yedekler yakında sığmayabilir.',
      'banner.diskFail': '{drive} sürücüsünde yalnızca {free} boş yer kaldı: bir sonraki yedek sığmayabilir. Hemen yer açın.',
      'backup.now': 'Şimdi yedek al',
      'backup.nowTitle': 'Sunucuyu kapatmadan dünyanın yedeğini al; bu yedek yalnızca bu bilgisayarda tutulur',
      'backup.kindRunning': 'çalışırken alındı',
      'backup.kindRunningTitle': 'Sunucu açıkken alınan yedek (yalnızca bu bilgisayarda tutulur)',
      'backup.kindCrash': 'çökme sonrası',
      'backup.kindCrashTitle': 'Sunucu beklenmedik şekilde kapandıktan sonra alınan yedek',
      'backup.liveHolding': 'Yedek alınıyor: dosyalar kopyalanıyor, kayıt birkaç saniye bekletiliyor…',
      'backup.liveZipping': 'Yedek sıkıştırılıyor; sunucu açık…',
      'backup.liveNext': 'Sonraki çalışırken yedek: {when} (biri oynadıysa)',
      'backup.liveFailed': 'Son çalışırken yedek alınamadı: {message}',
      'backup.liveLocked': 'Bu sunucu sürümü dosyaları kilitli tutuyor; çalışırken yedek alınamıyor, yedek kapanışta alınır.',
      'status.liveBackup': 'yedek alınıyor (sunucu açık)',
      'backup.diskFree': '{drive} sürücüsünde {free} boş'
    },
    en: {
      'page.title': 'Server Panel',
      'top.title': 'Minecraft Server',
      'top.address': 'Local network address {ips} · port {port}',
      'top.noNetwork': 'No network connection found',

      'common.connecting': 'Connecting…',
      'common.starting': 'Starting…',
      'common.saving': 'Saving…',
      'common.sending': 'Sending…',
      'common.reading': 'Loading…',
      'common.copy': 'Copy',
      'common.copyAddress': 'Copy the address to the clipboard',
      'common.save': 'Save',
      'common.revert': 'Revert',
      'common.off': 'Off',
      'common.onLower': 'on',
      'common.offLower': 'off',
      'common.open': 'Open',
      'common.enable': 'Turn on',
      'common.closeButton': 'Turn off',
      'common.cancel': 'Cancel',
      'common.cancelling': 'Cancelling…',
      'common.dismiss': 'Cancel',
      'common.yes': 'Yes',
      'common.refresh': 'Refresh',
      'common.retry': 'Try again',
      'common.openFolder': 'Open folder',
      'common.folderOpenFailed': 'Could not open the folder.',
      'common.port': 'Port',
      'common.connectionWaiting': 'Waiting for the connection…',
      'common.noChanges': 'Nothing has changed.',
      'common.requestError': 'Could not send the request; the panel may have closed.',
      'common.copied': 'Copied: {text}',
      'common.copyFailed': 'Could not copy. Type it in by hand: {text}',
      'common.noInfo': 'Could not get the information.',

      'duration.underOneMinute': 'less than a minute',
      'duration.days': (p) => (p.n === 1 ? '1 day' : p.n + ' days'),
      'duration.hours': '{n} h',
      'duration.minutes': '{n} min',
      'time.justNow': 'just now',
      'time.minutesAgo': '{n} min ago',
      'time.today': 'today {clock}',
      'time.yesterday': 'yesterday {clock}',
      'time.tomorrow': 'tomorrow {clock}',

      'status.name.off': 'Stopped',
      'status.name.starting': 'Starting…',
      'status.name.running': 'Running',
      'status.name.stopping': 'Stopping…',
      'status.name.orphaned': 'Running unmanaged',
    'status.name.restarting': 'Restarting…',
      'status.name.disconnected': 'No connection to the panel',
      'mode.survival': 'Survival',
      'mode.creative': 'Creative',
      'mode.adventure': 'Adventure',
      'difficulty.peaceful': 'Peaceful',
      'difficulty.easy': 'Easy',
      'difficulty.normal': 'Normal',
      'difficulty.hard': 'Hard',
      'dimension.0': 'Overworld',
      'dimension.1': 'Nether',
      'dimension.2': 'End',
      'dimension.other': 'Dimension {n}',
      'releaseType.stable': 'Stable',
      'releaseType.preview': 'Preview',

      'button.start': 'Start',
      'button.stop': 'Stop',
      'button.stopping': 'Stopping…',

      'status.title': 'Status',
      'status.address': 'Address for phones to join',
      'status.addressCopyLabel': 'Copy the join address',
      'status.world': 'World',
      'status.version': 'Server version',
      'status.resources': 'CPU · memory',
      'status.resourcesText': '{cpu}% CPU · {ram} MB memory',
      'status.lastShutdown': 'Last shutdown',
      'status.justStarted': 'just started',
      'status.upFor': 'up for {duration}',
      'status.worldLoading': 'loading the world',
    'status.crashRestarting': 'The server stopped unexpectedly (exit code {code}); restarting ({n}/{limit}).',
    'status.restartedAfterCrash': 'restarted {n} time(s) after an unexpected stop',
      'status.saving': 'saving the world and making a backup',
      'status.seeWarning': 'see the warning above',
      'status.updating': 'update in progress',
    'status.autoUpdating': 'checking for updates before the start',
    'status.updatePending': 'new version {version}: restarts to update once nobody is online',
    'status.updatePendingAt': 'new version {version}: restarts to update {when} if nobody joins',
      'status.restoring': 'restoring a backup',
      'status.toStart': 'press Start to launch it',
      'status.noNetwork': 'No network connection',
      'status.port': 'port {port}',
      'status.addressJava': 'Address to join',
      'status.portJava': 'computers (Java): port {port}',
      'status.portGeyser': 'phones and tablets (Geyser): port {port}; not under LAN Games, join with Play > Servers > Add Server',
      'status.lanName': ' · "{name}" in the LAN list',
      'status.otherAddress': 'This computer has more than one network address; use the one on the Wi-Fi network the phones are connected to. Others: {ips}',
      'status.onNextStart': 'next start: {name}',
      'status.currentlyOpen': 'loaded now',
      'status.newWorld': 'new; will be created on first start',
      'status.opensOnStart': 'opens when the server starts',
      'status.max': 'up to {n}',
      'status.updateAvailable': 'update available',
      'status.autoShutdown': 'nobody online · stops automatically {ne}',
      'status.scheduledStop': 'scheduled stop: {when}',
      'status.soon': 'any moment now',
      'status.later': 'in {duration}',
      'lastShutdown.none': 'Nothing recorded yet',
      'lastShutdown.automatic': 'stopped automatically because nobody was online',
      'lastShutdown.scheduled': 'scheduled nightly stop',
      'lastShutdown.backup': 'backed up ({mb} MB)',
      'lastShutdown.force': 'the server was force-stopped',
      'lastShutdown.problem': 'Problem: {errors}',
      'lastShutdown.secondOk': 'also copied to the backup folders',
      'lastShutdown.secondProblem': 'Not copied to a backup folder: {message}',
      'lastShutdown.cloudStarted': 'cloud upload started',
      'lastShutdown.updateRestart': 'restarted for an update',
    'lastShutdown.crashRestarts': 'crashed and was restarted {n} time(s)',
    'lastShutdown.restartGaveUp': 'not restarted again because it crashed too often',

      'banner.orphanedLocal': 'The server is running without its management process, so the panel cannot stop it. Use the desktop shortcut that stops the server.',
      'banner.orphanedRemote': "The server is running without its management process, so the panel cannot stop it. Use the shortcut that stops the server on the computer's desktop.",
      'banner.update': 'The server is being updated. It cannot be started until the update finishes.',
    'banner.autoUpdate': 'Automatic updates: checking for a newer version before the start (if there is one, a backup is made and it is installed first). The server then starts by itself; the Stop button cancels the pending start.',
      'banner.maintenance': 'A backup is being restored. Until it finishes, the server cannot be started and worlds cannot be changed.',
      'banner.oldSession': 'The previous session did not shut down cleanly (for example, the computer turned off). The power settings may still be in server mode.',
      'banner.fixPower': 'Fix power settings',

      'player.title': 'Players',
    'stats.title': 'Player statistics',
    'stats.world': 'World',
    'stats.range': 'Period',
    'stats.days7': '7 days',
    'stats.days30': '30 days',
    'stats.days90': '90 days',
    'stats.player': 'Player',
    'stats.everyone': 'Everyone',
    'stats.empty': 'No statistics yet; they fill in as players join and leave.',
    'stats.off': 'Collecting statistics is off; you can turn it on in the Management card.',
    'stats.perDay': 'Play time per day',
    'stats.perWeek': 'Play time per week',
    'stats.chartLabel': 'Play time per day over the last {days} days; {total} in total',
    'stats.chartLabelWeeks': 'Play time per week over the last {days} days; {total} in total',
    'stats.weekOf': 'Week of {date}',
    'stats.byHour': 'By hour of the day',
    'stats.byHourLabel': 'Most play time between {from} and {to}',
    'stats.noTime': 'Nobody played in this period.',
    'stats.byPlayer': 'By player',
    'stats.lastSeen': 'Last seen',
    'stats.online': 'Online now',
    'stats.inRange': 'Last {days} days',
    'stats.sessionCount': '{n} sessions',
    'stats.longest': 'Longest session',
    'stats.average': 'average {time}',
    'stats.lifetime': 'All time',
    'stats.firstSeen': 'First seen',
    'stats.activeDays': 'Days played',
    'stats.activeDaysValue': '{n} / {days}',
    'stats.peak': 'Most at once',
    'stats.peakValue': '{n} players',
    'stats.players': 'Players',
    'stats.rowText': '{time} · {n} sessions',
    'stats.lastSeenText': 'last seen {when}',
    'stats.since': 'Daily records start on {date}; earlier play time is only in the "All time" totals.',
    'stats.reset': 'Reset statistics',
    'stats.resetQuestion': 'Reset the statistics?',
    'stats.resetText': 'All session records of this server type are deleted; this cannot be undone. The total times in the Players card and the worlds stay as they are.',
    'stats.resetYes': 'Reset',
    'stats.progress': 'How far they got',
    'stats.progressPlayer': 'Player',
    'stats.progressDims': 'Dimensions',
    'stats.progressFar': 'Farthest from 0, 0',
    'stats.progressDeep': 'Deepest',
    'stats.progressHigh': 'Highest',
    'stats.progressLevel': 'Level',
    'stats.blocks': '{n} blocks',
    'stats.yValue': 'Y {y}',
    'stats.dimFirst': '{dim}: first visit {date}',
    'stats.dimFar': '{dim}: {n} blocks',
    'stats.noProgress': 'No position samples yet',
    'stats.changeSample': 'Change how often',
    'stats.approx': 'Position-based values (how far they got and the heatmap) are approximate: positions are taken {interval} while players are online, and moves in between are not seen.',
    'stats.dimension': 'Dimension',
    'stats.heatTitle': 'Where they spent time',
    'stats.heatLess': 'less',
    'stats.heatMore': 'more',
    'stats.heatLabel': 'Where the players spent time',
    'stats.heatNote': 'Each square is {cell}×{cell} blocks; {time} in total. X {x1} to {x2}, Z {z1} to {z2}.',
    'stats.heatEmpty': 'No position samples in this dimension yet.',
    'stats.heatCell': 'Around X {x}, Z {z} · {time}',
    'stats.heatCut': 'The {n} squares with the most time are shown.',
    'stats.javaTitle': 'Advancements and game statistics',
    'stats.advancements': 'Advancements',
    'stats.playTime': 'Play time',
    'stats.distance': 'Distance',
    'stats.deaths': 'Deaths',
    'stats.mobKills': 'Mobs',
    'stats.mined': 'Blocks mined',
    'stats.km': '{n} km',
    'stats.advOf': '{done} / {total}',
    'stats.topMined': 'Most: {name} ({n})',
    'stats.noJavaFiles': 'No file for this player in the world',
    'stats.advByCategory': 'Advancements by tab',
    'stats.advRecent': 'Latest ones',
    'stats.cat.story': 'Story',
    'stats.cat.nether': 'Nether',
    'stats.cat.end': 'End',
    'stats.cat.adventure': 'Adventure',
    'stats.cat.husbandry': 'Husbandry',
    'stats.javaNote': 'Read from the server’s world files (the game writes them every few minutes and when a player leaves). Advancements are shown by their ids; recipe advancements are not counted.',
    'stats.javaNoTotal': 'Read from the server’s world files. The total number of advancements appears once the server has been started.',
    'stats.bedrockAchievements': 'On Bedrock, achievements are kept on the players’ Xbox accounts; the server cannot see them.',
      'player.connected': 'Online now',
      'player.offline': 'Offline',
      'player.heal': 'Heal and feed',
      'player.operatorBadge': 'operator',
      'player.operatorBadgeTitle': 'This player is an operator',
      'player.bedrockBadge': 'Bedrock',
      'player.bedrockBadgeTitle': 'Joins from a phone, tablet or computer (Bedrock Edition) through Geyser',
      'player.remove': 'Kick',
      'player.removeTitle': 'Kick {name} from the server',
      'player.targetLabel': 'Player to teleport {name} to',
      'player.teleportTo': 'Teleport',
      'player.teleportToTitle': '{name} goes to the selected player',
      'player.makeOperator': 'Make operator',
      'player.removeOperator': 'Remove operator',
      'player.revokeOperator': 'Take operator status away from {name}',
      'player.grantOperator': 'Make {name} an operator',
      'player.teleport': 'Teleport',
      'player.summonEveryone': 'Bring everyone here',
      'player.summonEveryoneTitle': 'Everyone online is teleported to {name}',
      'player.gameMode': 'Game mode',
      'player.health': 'Health',
      'player.healTitle': 'Fills health and hunger',
      'player.permission': 'Permissions',
      'player.actions': 'Actions',
      'player.operatorQuestion': 'Make {name} an operator?',
      'player.operatorQuestionText': 'Operators can use commands in the game (if cheats are on): teleporting, changing game modes, kicking other players and more. Only make people you trust operators.',
      'player.noOthers': 'no other players',
      'player.teleported': '{name} was teleported to {target}.',
      'player.everyoneQuestion': 'Teleport everyone to {name}?',
      'player.everyoneQuestionText': 'All online players are taken from wherever they are and sent to {name}.',
      'player.everyoneTeleported': 'Everyone was teleported to {name}.',
      'player.inMode': '{name} is now in {mode} mode.',
      'player.healed': '{name} was healed and fed.',
      'player.positionWaiting': 'waiting for position…',
      'player.positionTitle': 'Position (X, Y, Z)',
      'map.title': 'World map',
      'map.zoomIn': 'Zoom in',
      'map.zoomOut': 'Zoom out',
      'map.player': 'Go to player',
      'map.playerChoose': 'Go to player…',
      'map.dimension': 'Dimension shown',
      'map.refresh': 'Refresh now',
      'map.canvasLabel': 'Top-down view of the world',
      'map.help': 'Drag to move; zoom with the wheel, two fingers or +/−. Once the Nether and the End are drawn, choose them in the dimension list (the Nether shows the ground below its roof); the dots are the players online in that dimension.',
      'map.help3d': 'Drag to move; zoom with the wheel, two fingers or +/−. Zoom in close and the map turns 3D by itself; zoom out again and the loaded places stay 3D with the 2D map around them. Drag with Shift or the right button to rotate (or hold the rotate buttons or Q/E; a short press turns a quarter). The Cut slider shows what is underground: nothing above the chosen height is shown. Once the Nether and the End are drawn, choose them in the dimension list; they are shown in 2D only (the Nether: the ground below its roof). The dots are the players online in that dimension.',
      'map.updated': 'Last updated: {time}',
      'map.never': 'Not drawn yet',
      'map.drawing': 'drawing…',
      'map.empty': 'The map is not ready yet; the first drawing may take a few minutes.',
      'map.noWorld': 'The selected world was not found.',
      'map.locked': 'This server version keeps the world files locked while saving; the map refreshes only while the server is stopped.',
      'map.error': 'The last refresh failed: {error}',
      'map.view3d': '3D here',
      'map.view3dTitle': 'Zoom in on the map centre (or the chosen player) until it is 3D',
      'map.heat': 'Heatmap',
      'map.heatPlayer': 'Player in the heatmap',
      'map.heatNote': 'Heatmap ({dim}): where the players spent the most time ({cell}×{cell} block squares, darker = more). The values are approximate; positions are taken {interval} while players are online.',
      'map.heatOff': 'Turn on the player statistics in the Management card for the heatmap.',
      'map.heatEmpty': 'No position samples in this world yet.',
      'player.view3d': '3D',
      'player.view3dTitle': 'Show the area around {name} in 3D',
      'world3d.rotateLeft': 'Rotate left',
      'world3d.rotateRight': 'Rotate right',
      'world3d.height': 'Cut',
      'world3d.surface': 'Surface',
      'world3d.underground': 'Underground: Y = {y}',
      'world3d.loading': 'Loading… {done}/{total}',
      'world3d.stats': '{sections} sections · {faces} faces',
      'world3d.tooMany': 'very detailed; may be slow when zoomed out',
      'world3d.error': 'A section could not be loaded ({status}).',
      'world3d.lost': 'The graphics context was lost; rebuilding…',
      'world3d.fresh': 'The data is as fresh as the last map refresh.',
      'world3d.flat': 'No texture pack is chosen, so blocks are drawn in flat colours (Management > Texture pack for the 3D view).',
      'world3d.building': 'The texture atlas is being prepared; flat colours for now.',
      'world3d.disclaimer': 'NOT AN OFFICIAL MINECRAFT PRODUCT. NOT APPROVED BY OR ASSOCIATED WITH MOJANG OR MICROSOFT.',
      'management.world3dAtlas': 'Texture atlas ready: {name} {version} ({count} textures).',
      'management.world3dAtlasBuilding': 'Preparing the texture atlas…',
      'management.world3dAtlasError': 'The texture atlas could not be prepared: {error}',
      'player.onlineFor': 'online for {duration}',
      'player.connectedShort': 'online',
      'player.emptyNobody': 'Nobody is online right now.',
      'player.emptyStarting': 'The server is starting…',
      'player.emptyStopping': 'The server is stopping…',
      'player.emptyOff': 'The server is stopped.',
      'player.counter': '{n} / {max} online',
      'player.lastSeen': 'last seen {time}',
      'player.total': 'total ',
      'player.timesJoined': (p) => (p.n === 1 ? 'joined once' : 'joined ' + p.n + ' times'),
      'player.everyoneConnected': 'Everyone known is online right now.',
      'player.nobodyYet': 'Nobody has joined yet. Everyone who joins the server shows up here.',
      'player.kickQuestion': 'Kick {name} from the server?',
      'player.kickQuestionText': 'The player is disconnected. They can rejoin right away if they want.',

      'command.title': 'Quick commands',
      'command.whileRunning': 'Available while the server is running.',
      'command.update': 'An update is in progress.',
      'command.time': 'Time',
      'command.timeMorning': 'Morning',
      'command.timeNoon': 'Noon',
      'command.timeEvening': 'Evening',
      'command.timeNight': 'Night',
      'command.timeMorningNotification': 'Time set to morning',
      'command.timeNoonNotification': 'Time set to noon',
      'command.timeEveningNotification': 'Time set to evening',
      'command.timeNightNotification': 'Time set to night',
      'command.weather': 'Weather',
      'command.weatherOn': 'Clear',
      'command.weatherRain': 'Rain',
      'command.weatherThunder': 'Thunder',
      'command.weatherOnNotification': 'The weather cleared up',
      'command.weatherRainNotification': 'It started raining',
      'command.weatherThunderNotification': 'A thunderstorm started',
      'command.everyone': 'Everyone',
      'command.everyoneAlive': 'Switch to Survival',
      'command.everyoneHealedNotification': 'Everyone was healed and fed',
      'command.everyoneAliveNotification': 'Everyone is now in Survival mode',
      'command.perPlayerNote': 'For actions on a single player (teleport, game mode, healing), open **Actions** under their name in the Players section.',

      'rule.title': 'Game rules',
      'rule.showCoordinates': 'Show coordinates on screen',
      'rule.keepInventory': 'Keep items after dying',
      'rule.playersSleepingPercentage': 'One sleeping player is enough to skip the night',
      'rule.doDayLightCycle': 'Time passes (when off, the time of day stays fixed)',
      'rule.doWeatherCycle': 'Weather changes on its own',
      'rule.doMobSpawning': 'Mobs spawn',
      'rule.mobGriefing': 'Mobs can damage blocks (Creeper explosions, etc.)',
      'rule.pvp': 'Players can hurt each other',
      'rule.doFireTick': 'Fire spreads',
      'rule.tntExplodes': 'TNT explodes',
      'rule.naturalRegeneration': 'Health regenerates naturally',
      'rule.doImmediateRespawn': 'Respawn right away, without the death screen',
      'rule.whileRunning': 'Shown and editable while the server is running.',
      'rule.reading': 'Reading from the server…',
      'rule.unreadable': 'Could not read them. Press Refresh.',
      'rule.notReported': 'The server did not report any game rules.',
      'rule.unreadableNotification': 'Could not read the game rules.',
      'rule.changed': '{text}: {status}',

      'settings.title': 'Server settings',
      'settings.serverName': 'Server name (shown in the in-game list)',
      'settings.newMode': 'Game mode for new players',
      'settings.difficulty': 'Difficulty',
      'settings.maxPlayers': 'Max players',
      'settings.idleTimeout': 'Kick idle players after (min, 0 = never)',
      'settings.viewDistance': 'View distance (5–32)',
      'settings.simulationDistance': 'Simulation distance (4–12)',
      'settings.defaultPermission': 'Permission level for new players',
      'settings.permissionVisitor': 'Visitor (can look around, cannot break blocks)',
      'settings.permissionMember': 'Member (regular player)',
      'settings.permissionOperator': 'Operator (everyone can use commands)',
      'settings.forceMode': 'Reapply the game mode to everyone each time they join',
      'settings.cheats': 'Allow commands in the game (cheats)',
      'settings.note': 'Difficulty and the game mode for new players apply right away. Everything else takes effect after the server restarts. A higher view distance puts more load on the computer; 10–12 works well for 10 players.',
      'settings.difficultyNotification': 'Difficulty: {z}',
      'settings.operatorQuestion': 'Make new players operators?',
      'settings.operatorText': 'Everyone who joins the server for the first time becomes an operator. If cheats are on, they can use commands in the game and teleport or kick other players.',

      'management.title': 'Management',
      'management.language': 'Language (Dil)',
      'management.autoShutdown': 'Stop automatically when nobody is online',
      'management.min1': '1 min',
      'management.min5': '5 min',
      'management.min15': '15 min',
      'management.min30': '30 min',
      'management.min60': '1 hour',
      'management.min90': '1.5 hours',
      'management.min120': '2 hours',
      'management.min180': '3 hours',
      'management.min240': '4 hours',
      'management.autoShutdownNote': 'The timer starts when the last player leaves or when the server starts. On shutdown the world is saved and backed up; if someone joins at that very moment, the shutdown is cancelled.',
      'management.scheduledStop': 'Stop every day at a set time (scheduled nightly stop)',
      'management.scheduledStopTime': 'Stop time',
      'management.scheduledStopNote': 'If the server is running at that time, players online are warned 30 seconds in advance; the world is saved and backed up. It never starts the server. If the server is started after that time, it stops at the same time the next day.',
      'management.scheduledStopInvalid': 'Enter the stop time as HH:MM (e.g. 23:00).',
      'management.backupFolders': 'Folders that backups are copied to (optional)',
      'management.backupFolderInput': 'Backup folder to add',
      'management.backupFolderAdd': 'Add',
      'management.backupFolderRemove': 'Remove',
      'management.backupFolderRemoveTitle': 'Remove {folder} from the list (the backups in it are not deleted)',
      'management.backupFolderNone': 'No folders: backups are kept on this computer only.',
      'management.backupFolderInvalid': 'The folder must be a full path (e.g. D:\\Backups).',
      'management.backupFolderMax': 'At most {n} folders can be chosen.',
      'management.backupFolderSame': 'This folder is already on the list.',
      'cloud.title': 'Cloud accounts',
      'cloud.note': 'Once you sign in, the newest backup is also uploaded to the cloud in the background every time the server stops, and the 10 newest are kept there. Uploads wait while the server runs and never keep the computer awake. The panel can only reach the folder it creates itself. Sign-in is only possible on the server computer; restores always use the backups on this computer.',
      'cloud.notConfigured': 'not configured in this build',
      'cloud.signedOut': 'not connected',
      'cloud.signIn': 'Sign in',
      'cloud.signinPending': 'waiting for the sign-in in the browser',
      'cloud.openLink': 'If the browser did not open, click here',
      'cloud.cancel': 'Cancel',
      'cloud.signOut': 'Sign out',
      'cloud.signOutQuestion': 'Sign out of {name}?',
      'cloud.signOutText': 'The access on this computer is deleted and uploads stop. Uploaded backups stay in {name}.',
      'cloud.uploadNow': 'Upload now',
      'cloud.pause': 'Pause',
      'cloud.resume': 'Resume',
      'cloud.paused': 'paused',
      'cloud.idle': 'ready',
      'cloud.uploading': 'uploading {file} ({percent}%)',
      'cloud.waiting': 'next try: {when}',
      'cloud.needsSignIn': 'sign in again',
      'cloud.last': 'last upload: {file}, {when}',
      'cloud.problem': 'problem: {message}',
      'cloud.remote': 'In the cloud: {list}',
      'cloud.remoteEdition': '{edition} {n} backups',
      'cloud.remoteNone': 'no backups yet',
      'cloud.remoteItem': 'backup of {backup} · {size} · uploaded: {when}',
      'cloud.remoteChecked': 'List updated {when} (after every upload).',
      'cloud.error.network': 'could not connect',
      'cloud.error.server': 'server error',
      'cloud.error.quota': 'no space left in the cloud',
      'cloud.error.signin': 'the sign-in is no longer valid',
      'cloud.error.consent': 'permission not granted',
      'cloud.error.verify': 'the uploaded file could not be verified',
      'cloud.error.local': 'the backup could not be read',
      'cloud.error.api': 'the Google Drive API is turned off in the Google project of this build (your sign-in is fine; the upload is retried on its own once it is on)',
      'cloud.progress': 'Cloud upload progress',
      'management.syncFolders': 'Sync folders found on this computer',
      'management.syncFolderNone': 'No sync folder found (OneDrive, Google Drive, Dropbox, iCloud Drive).',
      'management.syncFolderUnavailable': 'not reachable right now',
      'management.syncFolderTitle': 'Backups are copied to {folder} (created if missing).',
      'management.syncFolderNote': 'When you tick a folder, backups are copied to the "Minecraft Server Panel" folder inside it (created if missing); the OneDrive, Google Drive or Dropbox app then uploads them to the cloud. For iCloud Drive, install iCloud for Windows and its folder shows up here (Apple offers no direct sign-in for iCloud Drive). Folders are found by their usual names; check the path before ticking one.',
      'management.secondBackupExample': 'e.g. D:\\Backups',
      'management.secondBackupNote': 'Every backup made when the server stops is also copied to these folders (e.g. a USB drive or your OneDrive, Google Drive, Dropbox or iCloud folder; at most 5), and the 10 newest are kept in each; only files named backup_<date>.zip are ever deleted. A drive that is not connected is skipped, the other folders still get their copy and the server stops normally. Restores always use the backups on this computer.',
      'management.summarySecondBackup': 'backups copied to {n} folder(s)',
      'management.summaryMinimap': 'world map on',
      'management.minimap': 'World map (top-down view in the panel)',
      'management.minimapInterval': 'Map refresh interval',
      'management.minimapNote': 'The map is drawn on this computer in the background at low priority while the panel is running; it is not refreshed while the panel is closed. While the server runs, saving is paused for a very short moment to copy the world files (Bedrock: save hold; Java: save-off and save-all, then save-on); the game is not affected. The copy and the map take about as much disk space as the world itself (app\\minimap folder). The Overworld, the Nether and the End are drawn separately.',
      'management.world3dPack': 'Texture pack for the 3D view (optional)',
      'management.world3dPackExample': 'e.g. D:\\bedrock-samples.zip',
      'management.world3dPackNote': 'The 3D view is drawn with textures from your own copy of Minecraft\'s official Bedrock resource pack on this computer: a folder or a .zip file (e.g. Mojang\'s bedrock-samples download or the resource_packs\\vanilla folder of an installed game). The panel contains no textures and never downloads anything by itself; a texture atlas is prepared on this computer from the pack you choose (app\\world3d folder) and shown only in your panel. Java worlds are drawn with the same pack (their block names are mapped to the Bedrock ones). Leave it empty to draw the 3D view in flat colours.',
      'management.updateCheck': 'Tell me when a new version of the panel is out',
      'management.updateCheckNote': "At most once a day the panel asks GitHub for the latest release of this app; if there is a newer one, a link to its release page is shown at the top. Nothing is downloaded or installed automatically, and the request carries nothing but the panel's version number.",
    'management.autoUpdate': 'Keep the server up to date automatically',
    'management.autoUpdateNote': 'Each time the server starts (from the panel, a phone or the shortcut), it first checks for a newer stable version; if there is one, a backup is made and then it is installed. Preview versions and, on Java, Minecraft version upgrades are never installed automatically. If the update fails, the server starts with the current version. Phones update themselves, so keeping this on is recommended.',
    'management.autoUpdateQuestion': 'Turn on automatic updates?',
    'management.autoUpdateQuestionText': 'After a Bedrock server update, the world cannot be opened with the old version again; if you need to go back, the backup made before the update is the way. Phones that have not updated yet cannot join the new version; phones usually update themselves.',
    'management.autoUpdateTurnOn': 'Turn on',
    'management.autoUpdateRestart': 'If a new version comes out while the server is running, update and restart it while nobody is online',
    'management.autoUpdateRestartMinutes': 'Wait with nobody online',
    'management.playerStats': 'Collect player statistics (who played, when and for how long)',
    'management.playerStatsNote': 'The records are kept only on this computer, never sent anywhere and not put into backups; they can be viewed from phones too.',
    'management.crashRestart': 'Restart the server if it stops unexpectedly',
    'management.crashRestartNote': 'Tried at most 3 times in 30 minutes; after that the server stays stopped. Stopping from the panel or the shortcut, the nightly stop and the automatic shutdown never trigger it.',
    'management.positionSample': 'How often player positions are taken',
    'management.sample100': 'Every 0.1 seconds',
    'management.sample250': 'Every 0.25 seconds',
    'management.sample500': 'Every 0.5 seconds',
    'management.sample1000': 'Every second',
    'management.sample2000': 'Every 2 seconds',
    'management.sample5000': 'Every 5 seconds',
    'management.sample10000': 'Every 10 seconds',
    'management.sample20000': 'Every 20 seconds',
    'management.sample30000': 'Every 30 seconds',
    'management.sample60000': 'Every minute',
    'management.positionSampleLoad': 'Taking them this often may strain the computer.',
    'management.positionSampleNote': 'While players are online their positions are taken this often: the player dots on the map move this smoothly, and "How far they got" and the heatmap are worked out from these samples (approximate values). With collecting statistics off, positions are taken only while the panel is open.',
    'management.runningBackup': 'Back up regularly while the server runs',
    'management.runningBackupOff': 'Off',
    'management.runningBackup1': 'Every hour',
    'management.runningBackup2': 'Every 2 hours',
    'management.runningBackup4': 'Every 4 hours',
    'management.runningBackup6': 'Every 6 hours',
    'management.runningBackupNote': 'The server keeps running; saving pauses for a few seconds while the files are copied. Only made if someone played since the last one. The newest 3 of these are kept.',
    'management.autoUpdateRestartNote': 'While the server runs, it checks for a new version every two hours. If there is a newer stable version and nobody has been online for the chosen time, the server is stopped (a backup is made), updated and started again by itself; if someone joins meanwhile, it is cancelled. It is not done when a scheduled or automatic stop is due within half an hour; the update then happens at the next start. At most once every 6 hours.',
    'management.min10': '10 min',
      'appUpdate.text': 'A new version of Minecraft Server Panel is available: {name} (you are using {current}).',
      'appUpdate.link': 'Open the release page',
      'appUpdate.dismiss': 'Dismiss',
      'appUpdate.install': 'Update now',
      'appUpdate.installing': 'Downloading…',
      'appUpdate.stopFirst': 'Stop the server to update.',
      'appUpdate.askTitle': 'Update the panel?',
      'appUpdate.askText': 'Version {tag} will be downloaded from GitHub, verified and installed. The panel closes for a few minutes and reopens by itself; the Minecraft server, worlds, backups and settings are not affected.',
      'appUpdate.askYes': 'Update',
      'appUpdate.overlayTitle': 'The panel is updating',
      'appUpdate.overlayText': 'This page reloads by itself when the update has finished. The Minecraft server is not affected.',
      'appUpdate.overlaySlow': 'The update is taking long. Details are in app-update_….log in the app\\logs folder; if the panel does not open, open it with the desktop shortcut.',
      'appUpdate.resultOk': 'The panel was updated to version {to}.',
      'appUpdate.resultFailed': 'The panel could not be updated; the previous version ({from}) is in place: {reason}. Details: app\\logs\\{log}',      'management.power': 'Switch to the High Performance power plan while the server runs, and switch back when it stops',
      'management.powerNote': "When on, closing the lid of a plugged-in laptop won't stop the server either. When off, the computer's power settings are never touched. Either way, the computer won't go to sleep while the server is running. Changes apply the next time the server starts.",
      'management.welcome': 'Welcome message for players who join',
      'management.welcomeText': 'Message text (up to 200 characters)',
      'management.welcomeExample': 'e.g. Welcome, {ad}!',
      'management.welcomeNote': "**{ad}** is replaced with the player's name and **{sayi}** with the number of players online. Only the player who joins sees the message.",
      'management.welcomeEmpty': 'The welcome message cannot be empty.',
      'management.summaryShutsDown': 'stops after {duration} with nobody online',
      'management.summaryAutoOff': 'auto-stop off',
      'management.summaryWelcome': 'welcome message {status}',
      'management.summaryScheduledStop': 'stops daily at {time}',
      'management.notSaved': '· not saved',

      'allowlist.title': 'Allowlist',
      'allowlist.key': 'Only players on the list can join',
      'allowlist.note': "When on, the server turns away anyone who is not on the list. It must be on for online play. Each name must match the player's Xbox name (gamertag) as shown in the game.",
      'allowlist.listed': 'On the list',
      'allowlist.inputPlaceholder': 'Xbox gamertag',
      'allowlist.inputLabel': 'Name of the player to add to the list',
      'allowlist.add': 'Add',
      'allowlist.known': 'Known players',
      'allowlist.addAll': 'Add all',
      'allowlist.internetWhileOn': 'Cannot be turned off while online play is on.',
      'allowlist.inMaintenance': 'Cannot be changed while a backup is being restored.',
      'allowlist.statusOnBut': 'On, but {error}',
      'allowlist.statusOffError': 'Off: anyone on the same network can join. {error}',
      'allowlist.statusOff': 'Off: anyone on the same network can join.',
      'allowlist.statusOn': (p) => (p.n === 1 ? 'On: only the 1 player on the list can join.' : 'On: only the ' + p.n + ' players on the list can join.'),
      'allowlist.statusEmpty': 'On, but the list is empty; nobody new can join right now.',
      'allowlist.counter': (p) => (p.n === 1 ? '1 player' : p.n + ' players'),
      'allowlist.remove': 'Remove',
      'allowlist.removeTitle': 'Remove {name} from the list',
      'allowlist.addTitle': 'Add {name} to the list',
      'allowlist.unreadable': 'Could not read the list.',
      'allowlist.empty': 'The list is empty. Type a player name below to add them.',
      'allowlist.confirmText': 'Anyone not on the list who tries to join will be turned away.',
      'allowlist.confirmConnected': ' Players who are online now are added to the list automatically.',
      'allowlist.confirmOutside': (p) => ' Known players not on the list: ' + p.names + (p.more ? ' and ' + p.more + ' more' : '') +
        '. Add them to the list first so they can still join.',
      'allowlist.confirmQuestion': 'Allow only players on the list?',
      'allowlist.nameRule': 'Player names can only contain English letters, digits and single spaces (up to 32 characters).',
      'allowlist.requestSendFailed': '{name}: the request could not be sent',
      'allowlist.addFailed': 'could not be added',
      'allowlist.added': (p) => (p.n === 1 ? '1 player was added to the list.' : p.n + ' players were added to the list.'),
      'allowlist.notAdded': 'Not added: {list}',

      'internet.title': 'Online play (playit.gg)',
      'internet.status.off': 'Off',
      'internet.status.starting': 'Starting',
      'internet.status.on': 'On',
      'internet.status.error': 'Problem',
      'internet.note': "Friends on other networks (mobile data, their own homes) can join too. It uses the free playit.gg service, so you don't need to change anything on your router. It is optional; when it is off, none of it runs.",
      'internet.conditionReading': 'Reading the allowlist…',
      'internet.goAllowlist': 'Go to the allowlist',
      'internet.conditionOff': 'The allowlist is off. It must be on for online play.',
      'internet.conditionUnreadable': 'Could not read the allowlist (allowlist.json may be damaged or open in another program).',
      'internet.conditionEmpty': 'The allowlist is on but empty. Add at least one player first.',
      'internet.conditionPlayers': (p) => (p.n === 1 ? 'The allowlist is on: only the 1 player on it can join.' : 'The allowlist is on: only the ' + p.n + ' players on it can join.'),
      'internet.conditionOn': 'The allowlist is on: only players on it can join.',
      'internet.agentDownloadTitle': 'Download the playit agent',
      'internet.agentReady': 'playit agent ready (playitd {version})',
      'internet.download': 'Download',
      'internet.agentDescriptionStart': "Downloads playit's official, signed agent from GitHub (playitd ",
      'internet.agentSize': '7.5 MB',
      'internet.agentDescriptionEnd': ') and verifies its checksum and signature.',
      'internet.downloadProgress': 'playit agent download progress',
      'internet.linkAccount': 'Link a playit.gg account',
      'internet.accountLinked': 'Linked to a playit.gg account',
      'internet.link': 'Link',
      'internet.agentFirst': 'Download the playit agent first.',
      'internet.unlink': 'Unlink',
      'internet.removing': 'Unlinking…',
      'internet.accountDescription': 'Needs a free playit.gg account; you approve the link yourself in the browser.',
      'internet.claimNote': "On the page that opens, sign in to playit.gg (create a free account if you don't have one) and approve this computer. Don't share this link with anyone.",
      'internet.claimCopyLabel': 'Copy the account link',
      'internet.claimCopied': "Link copied. Don't share it with anyone.",
      'internet.connectionPreparing': 'Preparing the link…',
      'internet.key': 'Online play',
      'internet.starting': 'Turning on…',
      'internet.stopping': 'Turning off…',
      'internet.orphan': 'The server is stopped, but the playit agent is still running; online play may have been left on.',
      'internet.offProblem': 'Off; a problem with the playit agent was reported.',
      'internet.stepsFirst': 'Complete the two steps above first.',
      'internet.computerOnly': 'Setup can only be done on the server computer.',
      'internet.offSameNetwork': 'Off: only players on the same network can join.',
      'internet.onDifferentNetwork': 'On: friends on other networks can join too.',
      'internet.onPreparing': 'On; setting up the connection…',
      'internet.onSetupFailed': 'On, but the connection could not be set up.',
      'internet.onSoon': 'On; starts in a few seconds.',
      'internet.onServerStarting': 'On; the server is starting.',
      'internet.onServerStopping': 'On; the server is stopping.',
      'internet.onServerOff': 'On; the server is stopped.',
      'internet.serverAddress': 'Server address',
      'internet.addressCopyLabel': 'Copy the server address',
      'internet.portCopyLabel': 'Copy the port',
      'internet.addressCopied': 'Server address copied: {address}',
      'internet.portCopied': 'Port copied: {port}',
      'internet.friendNote': 'Your friends go to Minecraft > Play > Servers > Add Server and enter these two values. Nobody who is not on the allowlist can join.',
      'internet.lastAddress': 'Last known address: {address} · port {port}',
      'internet.tunnelSite': 'Create a tunnel on playit.gg',
      'internet.newFeature': 'This is a new feature: the first time, test it with a friend on mobile data.',
      'internet.stopQuestion': 'Turn off online play?',
      'internet.stopText': 'Players connected over the internet are disconnected; players on the same network (Wi-Fi) are not affected.',
      'internet.removeQuestion': 'Unlink playit.gg?',
      'internet.removeText': "This computer's playit.gg link is deleted and online play turns off. You can also remove its entry from your account at playit.gg/account/agents.",

      'console.title': 'Console',
      'console.folder': 'Open log folder',
      'console.commandPlaceholder': 'Server command (e.g. list)',
      'console.commandWhileRunning': 'Commands can be sent while the server is running',
      'console.commandLabel': 'Server command',
      'console.send': 'Send',
      'console.messagePlaceholder': 'Message to all players',
      'console.messageWhenSomeoneJoins': 'Messages can be sent once someone joins',
      'console.messageWhileRunning': 'Messages can be sent while the server is running',
      'console.messageLabel': 'Message to players',
      'console.sendMessage': 'Send message',
      'console.messagePlayers': 'Message to players: ',
      'console.empty': 'No log yet. The server output appears here once it starts.',

      'world.title': 'Worlds',
      'world.new': 'Create a new world',
      'world.name': 'Name',
      'world.nameExample': 'e.g. Island Adventure',
      'world.seed': 'Seed (optional)',
      'world.seedPlaceholder': 'Random if empty',
      'world.mode': 'Game mode',
      'world.create': 'Create',
      'world.note': 'The world is created the next time the server starts. Old worlds are kept; you can pick them again from the list.',
      'world.duringUpdate': 'Worlds cannot be changed during an update.',
      'world.inMaintenance': 'Worlds cannot be changed while a backup is being restored.',
      'world.waitingForConnection': 'Waiting for the panel connection.',
      'world.stopFirst': 'Stop the server first to switch worlds or create a new one.',
      'world.newLabel': 'new',
      'world.onFirstStart': 'will be created on first start',
      'world.seedText': 'seed {seed}',
      'world.selected': 'Selected',
      'world.current': 'Loaded',
      'world.selectTitle': 'The server opens this world the next time it starts',
      'world.stopServerFirst': 'Stop the server first',
      'world.select': 'Select',
      'world.folder': ' · folder: {folder}',
      'world.lastPlayed': ' · last played ',
      'world.none': 'No worlds yet.',
      'world.selectQuestion': 'Select "{name}"?',
      'world.selectQuestionText': 'The server opens this world the next time it starts. The current world is not deleted; you can select it again at any time.',
      'transfer.export': 'Export',
      'transfer.exportTitle': 'Download this world as a .mcworld file',
      'transfer.exporting': 'Preparing…',
      'transfer.exported': 'Downloading "{name}".',
      'transfer.importTitle': 'Import a world (.mcworld)',
      'transfer.file': 'File',
      'transfer.activate': 'Select this world after importing (only while the server is stopped)',
      'transfer.import': 'Import',
      'transfer.importing': 'Uploading…',
      'transfer.importNote': 'The world always goes into a new folder; existing worlds are never changed. The file can be at most 1 GB. To download a world, press Export in the list (only while the server is stopped).',
      'transfer.tooLarge': 'The file is too large (at most 1 GB).',
      'transfer.chooseFile': 'Choose a file first.',
      'packs.title': 'Resource and behavior packs',
      'packs.world': 'World',
      'packs.upload': 'Upload a pack (.mcpack / .mcaddon)',
      'packs.install': 'Install',
      'packs.uploadNote': "The pack is checked, installed into a new folder in the server's pack folder and turned on for the selected world. An .mcaddon can hold several packs. The file can be at most 256 MB. Packs can only be changed while the server is stopped.",
      'packs.note': 'Players download the resource packs that are on automatically when they join. If a behavior pack needs experimental features, you may have to turn those on in the world first.',
      'packs.required': "texturepack-required is on: players who don't accept the resource packs can't join.",
      'packs.stopFirst': 'Stop the server before changing packs.',
      'packs.noWorld': 'The world "{world}" has not been created yet; you can turn packs on after the server has started once.',
      'packs.type.resource': 'resource pack',
      'packs.type.behavior': 'behavior pack',
      'packs.on': 'on',
      'packs.turnOn': 'Turn on',
      'packs.turnOff': 'Turn off',
      'packs.remove': 'Remove',
      'packs.removeTitle': 'Turn the pack off in every world and delete its folder',
      'packs.removeQuestion': 'Remove "{name}"?',
      'packs.removeQuestionText': 'The pack is first turned off in every world, then the folder the panel installed is deleted. No world is deleted.',
      'packs.other': 'added outside the panel (read-only)',
      'packs.none': 'No packs installed from the panel.',
      'packs.tooLarge': 'The file is too large (at most 256 MB).',

      'version.title': 'Version',
      'version.check': 'Check now',
      'version.checking': 'Checking…',
      'version.installed': 'Installed version',
      'version.latest': 'Latest version',
      'version.preview': 'Preview',
      'version.lastCheck': 'Last checked',
      'version.seen': 'Versions seen',
      'version.note': "The phone's game version is shown at the bottom right of the Minecraft title screen. If the phones are newer than the server, update the server. Phones running a Preview build cannot join this server.",
      'version.unknown': 'unknown',
      'version.newLabel': 'new',
      'version.installedLabel': 'installed',
      'version.notYetChecked': 'not yet',
      'version.updating': 'Updating…',
      'version.progress': 'Update progress',
      'version.interrupted': 'The last update was interrupted. If the server files did not change, the server keeps running on the old version; you can try again.',
      'version.failed': 'The last update failed: {message}',
      'version.unknownError': 'unknown error',
      'version.updated': 'Updated {old} → {new}',
      'version.reinstalled': '{new} reinstalled',
      'version.updateButton': 'Update server',
      'version.newReleasedStart': 'A new version is out: ',
      'version.newReleasedEnd': '. If the phones have updated, update the server too.',
      'version.computerOnly': 'Updates can only be started from the panel on the server computer.',
      'version.backupFirst': 'A backup is made first; worlds and settings are kept.',
      'version.inMaintenance': 'Cannot update while a backup is being restored.',
      'version.stopFirst': 'Stop the server first to update.',
      'version.upToDate': 'The server is up to date.',
      'version.upToDateVersion': 'The server is up to date ({version}).',
    'version.autoOn': 'Automatic updates are on: each time the server starts, a newer stable version is checked for first.',
    'version.autoRunning': 'Checking for updates before the start; the server then starts by itself.',
    'version.autoFailed': 'The last automatic update failed: {message} The server started with the current version.',
    'version.autoFailedShort': 'The server started with the current version.',
    'version.autoSkipped': 'At the last start the updates could not be checked (internet connection?); the server started with the current version.',
      'version.newAvailable': 'New version available: {version}',
      'version.fetchFailed': 'Could not get the version information.',
      'version.firstSeen': 'first seen {time}',
      'version.recordNone': 'Nothing recorded yet.',
      'version.question': 'Update the server?',
      'version.questionText': 'The server will move from version {old} to {new}. A backup is made first; worlds and settings are kept. The download may take a few minutes.',
      'version.update': 'Update',

      'backup.title': 'Backups',
      'backup.note': "A backup is made automatically every time the server stops; the 10 newest are kept. **Restore** brings back a world from a backup; that world's current state is backed up first. Only possible while the server is stopped.",
      'backup.worldSingle': 'world: {name}',
      'backup.worldCount': '{n} worlds',
      'backup.worldNone': 'no worlds',
      'backup.reasonWorldNone': 'No world found in this backup',
      'backup.reasonRunning': 'A restore is in progress',
      'backup.reasonConnection': 'Waiting for the panel connection',
      'backup.reasonUpdate': 'Cannot restore during an update',
      'backup.before': 'before restore',
      'backup.beforeTitle': 'Backup made right before the last restore',
      'backup.restoreTitle': 'Restore a world from this backup',
      'backup.restore': 'Restore',
      'backup.restoring': 'Restoring…',
      'backup.none': 'No backups yet. The first one is made when the server stops.',
      'backup.kept': ' (+{n} kept)',
      'backup.keptTitle': 'The restored backup is kept until the next backup, even past the limit.',
      'backup.question': 'Restore from backup?',
      'backup.questionText': "The world you choose is restored from the backup of {date}. That world's current state is backed up first; then it is replaced with the copy from this backup, and the server opens it the next time it starts. Server settings do not change.",
      'backup.oldestKept': ' Up to {n} backups are kept; this backup is the oldest, but it will not be deleted before the next backup.',
      'backup.oldestDeleted': ' Since only {n} backups are kept, the oldest one is deleted when the new backup is made.',
      'backup.choiceLabel': 'World to restore',
      'backup.selected': '{name} (selected when the backup was made)',
      'backup.ok': 'Restore complete.',
      'backup.failed': 'The restore failed.',
      'backup.responseNone': 'No response to the restore request. If it is still running, the lists refresh when it finishes; details are in the restore log in the log folder.',
      'backup.second': 'Copy: {folder} · backups: {n}',
      'backup.secondLast': ' · newest {when}',
      'backup.secondUnavailable': 'The backup folder is not available right now ({folder}). Later backups are copied again once the drive is connected.',
      'backup.importTitle': 'Restore from a file…',
      'backup.importButton': 'Add and restore',
      'backup.importNote': 'Choose a panel backup (backup_….zip) you downloaded from Google Drive, OneDrive or elsewhere. The file is first added to the backup list (with its original date), then you choose which world to restore. At most 4 GB. An added backup is not uploaded to the cloud again; like every backup, it is deleted once 10 newer backups exist.',
      'backup.importTooLarge': 'The file is too large (at most 4 GB).',
      'backup.importStopFirst': 'The backup was added to the list; stop the server to restore it.',

      'phone.title': 'Phone access',
      'phone.key': 'Allow opening this panel from phones',
      'phone.note': 'Only phones on the same Wi-Fi network as this computer can sign in, and they are asked for the PIN. The first time, Windows shows a permission prompt on this computer; choose **Yes**. While on, the panel keeps running in the background and starts automatically with Windows.',
      'phone.openAddress': "Open this address in the phone's browser",
      'phone.addressNote': 'This computer has more than one network address (e.g. a VPN or a wired connection): open the address on the Wi-Fi network the phone is connected to. The **QR code** button shows the code for that address.',
      'phone.homeScreenNote': 'To add it to the home screen: on iPhone, in Safari tap Share → **Add to Home Screen**; on Android, open the Chrome menu and tap **Add to Home screen**. Because the connection is not encrypted (http), Android adds it as a shortcut rather than an app.',
      'phone.newPin': 'New PIN (6–10 digits)',
      'phone.newPinRepeat': 'New PIN (again)',
      'phone.setPin': 'Set PIN',
      'phone.changePin': 'Change PIN',
      'phone.pinNote': 'Changing the PIN signs out the phones. Traffic on your home network is not encrypted; do not use a code you use for something important, like a bank card or phone lock, as the PIN.',
      'phone.pinExists': '· set',
      'phone.pinNone': '· not set yet',
      'phone.sessions': 'Phone sessions',
      'phone.closeSessions': 'Sign out phones',
      'phone.closingSessions': 'Signing out…',
      'phone.sessionCount': (p) => (p.n === 1 ? '1 session open' : p.n + ' sessions open'),
      'phone.sessionNone': 'No open sessions',
      'phone.enabling': 'Turning on… If Windows shows a permission prompt on this computer, choose Yes.',
      'phone.disabling': 'Turning off…',
      'phone.networkOff': 'On, but right now the panel can only be opened on this computer, so phones cannot connect. Turn it off and on again.',
      'phone.ruleNone': 'On, but the Windows Firewall permission is missing; phones may not be able to connect. Turn it off and on again.',
      'phone.on': 'On: phones on the same Wi-Fi network can sign in with the PIN.',
      'phone.offNoPin': 'Off. Set a PIN first to turn it on.',
      'phone.off': 'Off: the panel can only be opened on this computer.',
      'phone.addressCopyLabel': 'Copy {address}',
      'phone.addressCopied': 'Address copied: {address}',
      'phone.qr': 'QR code',
      'phone.qrTitle': 'Show the QR code for this address',
      'phone.qrLabel': 'QR code: {address}',
      'phone.addressNone': "Could not find this computer's network address. Is it connected to Wi-Fi?",
      'phone.scanWithCamera': "Scan it with the phone's camera",
      'phone.pinFirst': 'Set a PIN (6–10 digits) before turning it on.',
      'phone.enableQuestion': 'Turn on phone access?',
      'phone.enableText': 'Phones on the same Wi-Fi network can open this panel in a browser and sign in with the PIN.',
      'phone.enableTextPin': ' The new PIN you typed is saved; the old PIN stops working.',
      'phone.enableTextRule': ' Windows will show a permission prompt on this computer; choose "Yes" (the firewall permission covers your home network only).',
      'phone.enableTextEnd': ' From then on, the panel runs in the background and starts automatically with Windows.',
      'phone.disableQuestion': 'Turn off phone access?',
      'phone.disableText': 'Phones are signed out and the panel can only be opened on this computer. The panel no longer starts with Windows.',
      'phone.sessionNoneNotification': 'No phone sessions are open.',
      'phone.sessionQuestion': 'Sign out all phones?',
      'phone.sessionText': (p) => (p.n === 1 ? 'The 1 phone session' : 'The ' + p.n + ' phone sessions') +
        ' signed in to the panel will be closed. Phones need the PIN to sign in again.',
      'phone.closeAllSessions': 'Sign out',
      'pin.pattern': 'The PIN must be 6–10 digits (numbers only).',
      'pin.mismatch': 'The two PINs do not match.',
      'pin.changeQuestion': 'Change the PIN?',
      'pin.changeWithSession': (p) => (p.n === 1 ? '1 phone session will be closed' : p.n + ' phone sessions will be closed') +
        '; phones sign in again with the new PIN.',
      'pin.changeText': 'From now on, phones sign in with the new PIN.',
      'pin.change': 'Change',

      'login.short': 'Enter the PIN set in the panel on the computer.',
      'login.button': 'Sign in',
      'login.forgot': 'Forgot the PIN? Set a new one under **Phone access** in the panel on the computer.',
      'login.off': 'Phone access is currently off. You can sign in here once Phone access is turned on in the panel on the computer.',
      'login.session': 'Your session has ended (it expired, the PIN changed, or it was signed out from the computer). Enter the PIN to continue.',
      'login.initial': 'To use this panel from your phone, enter the PIN set in the panel on the computer.',
      'login.pinPattern': 'The PIN is 6–10 digits.',
      'login.cookieOff': 'Cookies are turned off in this browser. Allow cookies for this site to sign in.',
      'login.loggingIn': 'Signing in…',
      'login.cookieNotStored': "The PIN is correct, but the browser didn't keep the session cookie. Allow cookies for this site and try again.",
      'login.tooManyAttempts': 'Too many wrong attempts. Try again in 10 minutes.',
      'login.accessOff': 'Phone access is off. It can be turned on in the panel on the computer.',
      'login.failed': 'Could not sign in (HTTP {code}).',
      'login.unreachable': 'Could not reach the panel. Is the computer on, and is the phone on the same Wi-Fi network?',

      'stop.question': 'Stop the server?',
      'stop.withPlayers': (p) => (p.n === 1 ? 'The player online gets' : 'The ' + p.n + ' players online get') +
        ' a 30-second warning. Then the world is saved and backed up.',
      'stop.empty': 'The world is saved and backed up.',
      'stop.power': " The computer's power settings are switched back.",
      'stop.commandText': 'The world is saved and backed up. Players online get a 30-second warning.',

      'footer.window': 'Closing this window does not stop the server.',
      'footer.serverFolder': 'Open server folder',
      'theme.label': 'Theme',
      'theme.auto': 'System setting',
      'theme.light': 'Light',
      'theme.dark': 'Dark',
      'theme.grass': 'Grass',
      'theme.nether': 'Nether',
      'theme.end': 'End',
      'overlay.closed': 'The panel has closed',
      'overlay.unreachable': 'Cannot reach the panel',
      'overlay.localNote': 'You can reopen it with the panel shortcut on the desktop. The Minecraft server is not affected.',
      'overlay.remoteNote': 'The computer may be off or asleep, the phone may not be on the same Wi-Fi network, or phone access may have been turned off. The page recovers by itself once the connection is back.',
      'edition.label': 'Server type',
      'banner.javaSetup': 'The Java server is not installed yet. You can install it in the "Install the Java server" section below, or switch back to the Bedrock server at the top.',
      'javaSetup.title': 'Install the Java server (Paper)',
      'javaSetup.note': 'A separate server is installed for Java Edition players: the Paper server and the Java runtime that runs it (Eclipse Temurin) are downloaded from the internet (about 100 MB) and their checksums are verified. The Bedrock server and its worlds stay as they are; while the server is stopped you can switch back at any time with the switch at the top.',
      'javaSetup.eula': 'I have read and accept the Minecraft End User License Agreement (EULA)',
      'javaSetup.eulaLink': 'Open the agreement (aka.ms/MinecraftEULA)',
      'javaSetup.memory': 'Memory the server may use',
      'javaSetup.memoryRecommended': '4 GB (recommended)',
      'javaSetup.memoryNote': 'The memory can be at most half of the computer\'s total memory; 4 GB is enough for up to 10 players. You can change it later under Server settings > Management.',
      'javaSetup.install': 'Install',
      'javaSetup.installing': 'Installing…',
      'javaSetup.computerOnly': 'The installation can only be started from the panel on the computer.',
      'javaSetup.progress': 'Java server installation progress',
      'geyser.title': 'Bedrock players (Geyser)',
      'geyser.key': 'Allow joining from phones and tablets (Bedrock Edition)',
      'geyser.note': 'When turned on, the Geyser and Floodgate plugins are downloaded from GeyserMC\'s official site, their checksums are verified and they are installed into the Java server. Bedrock players join with their Xbox account; their names get the Floodgate prefix (default "."). Turning it off does not delete the plugins: they are moved to the java\\plugins-disabled folder. Can only be changed while the server is stopped.',
      'geyser.update': 'Update Geyser',
      'geyser.computerOnly': 'It can only be turned on or off from the panel on the computer.',
      'geyser.progress': 'Geyser installation progress',
      'geyser.on': 'On',
      'geyser.off': 'Off',
      'geyser.missing': 'On, but the plugins are not in the java\\plugins folder: turn it off and on again to reinstall them.',
      'geyser.badPrefix': 'The name prefix in the Floodgate settings cannot be used (plugins\\floodgate\\config.yml): Bedrock players are not recognised in the lists.',
      'geyser.stopFirst': 'Stop the server first to change this.',
      'geyser.installing': 'Installing Geyser…',
      'geyser.failed': 'Geyser could not be installed: {message}',
      'geyser.interrupted': 'The Geyser installation was interrupted. You can turn it on again.',
      'geyser.turnOffQuestion': 'Turn off Bedrock players?',
      'geyser.turnOffText': 'Geyser and Floodgate are moved to the java\\plugins-disabled folder (not deleted); turning it on again takes them back from there.',
      'geyser.turnOff': 'Turn off',
      'geyser.join': 'From a phone or tablet: Play > Servers > Add Server; address {ip}, port {port}. The server does not appear under "LAN Games". The device must be on the same network as this computer and Geyser must support its game version (a very new version may not get in until Geyser is updated). Consoles (Xbox, PlayStation, Switch) cannot join, because they cannot add their own servers to the list.',
      'geyser.joinNoNetwork': 'From a phone or tablet: Play > Servers > Add Server; address: this computer\'s local network address, port {port}. The server does not appear under "LAN Games".',
      'javaSetup.eulaRequired': 'Accept the Minecraft EULA first to install.',
      'javaSetup.stopFirst': 'Stop the server first to install.',
      'javaSetup.failed': 'The installation could not be completed: {message}',
      'javaSetup.interrupted': 'The installation was interrupted. You can try again.',
      'settings.motd': 'Server description (shown in the server list)',
      'settings.viewDistanceJava': 'View distance (3–32)',
      'settings.simulationDistanceJava': 'Simulation distance (3–32)',
      'settings.spawnProtection': 'Spawn protection (blocks, 0–64)',
      'settings.allowFlight': 'Allow flying (when off, flying players are kicked as suspected cheaters)',
      'settings.pvp': 'Players can hurt each other (PvP)',
      'management.javaMemory': 'Java server memory',
      'management.javaMemoryNote': 'Takes effect the next time the server starts. It can be at most half of the computer\'s total memory; 4 GB is enough for up to 10 players.',
      'allowlist.noteJava': 'When on, the server refuses anyone who is not on the list. The name must match the player\'s Java Edition username. While the server is stopped, only players who have joined this server before can be added; start the server to add a new player.',
      'allowlist.offlineMode': 'online-mode is off in server.properties: player names are not verified with a Mojang account, so anyone can join with a name on the list.',
      'allowlist.inputPlaceholderJava': 'Java username',
      'allowlist.nameRuleJava': 'A Java username must be 3 to 16 characters long and can only contain English letters, digits and _.',
      'allowlist.nameRuleGeyser': 'A Java username must be 3 to 16 characters long and can only contain English letters, digits and _. Write a Bedrock player with {prefix} in front (e.g. {prefix}Alex).',
      'allowlist.noteGeyser': 'Bedrock players (Geyser): write the Xbox gamertag with {prefix} in front (e.g. {prefix}Alex; spaces become _). Floodgate keeps the list; a player who has not joined before must be added while the server is running.',
      'world.levelType': 'World type',
      'world.levelTypeNormal': 'Normal',
      'world.levelTypeFlat': 'Flat',
      'world.levelTypeLargeBiomes': 'Large biomes',
      'world.levelTypeAmplified': 'Amplified (heavy on the computer)',
      'version.newerMinecraft': 'Newer Minecraft version',
      'version.noteJava': 'Players need the same Minecraft Java version as the server (the version can be chosen in the game launcher). New Paper builds of the same Minecraft version are bug fixes; moving to a new Minecraft version converts the worlds for good.',
      'version.runtime': 'Java: {name}',
      'version.newBuildStart': 'A new Paper build is out: ',
      'version.newBuildEnd': '. It contains bug fixes; worlds and settings are kept.',
      'version.upgradeStart': 'A new Minecraft version is out: ',
      'version.upgradeEnd': '. Moving to it converts the worlds to the new version and cannot be undone (a backup is made first). Players also need to choose this version in the game.',
      'version.upgradeButton': 'Move to Minecraft {version}',
      'version.upgradeQuestion': 'Move to Minecraft {version}?',
      'version.upgradeQuestionText': 'The server will move from {old} to Minecraft {new}. A backup is made first. Once opened in the new version, worlds cannot be opened with the old version; players also need to choose this version.',
      'version.upgrade': 'Move',
      'version.javaQuestionText': '{new} will be installed in place of {old}. A backup is made first; worlds and settings are kept.',
      'rule.doInsomnia': 'Phantoms come to players who have not slept for a long time',
      'rule.showDeathMessages': 'Show death messages in chat',
      'rule.announceAdvancements': 'Announce advancements in chat',
      'rule.fallDamage': 'Fall damage',
      'rule.fireDamage': 'Fire damage',
      'rule.drowningDamage': 'Drowning damage',
      'banner.javaFirewall': 'There is no firewall allow rule for the Java server: players on the local network cannot connect. Windows asks for permission once to add the rules.',
      'banner.javaFirewallRemote': 'There is no firewall allow rule for the Java server: players on the local network cannot connect. The rules can be added from the panel on the computer.',
      'banner.javaFirewallButton': 'Add the rules',
      'banner.javaFirewallWaiting': 'Waiting for Windows permission…',
      'diag.open': 'Can\'t join? Run a check',
      'diag.title': 'Connection check',
      'diag.again': 'Check again',
      'diag.checking': 'Checking…',
      'diag.checkedAt': 'as of {time}',
      'diag.error': 'The check could not run; try again in a moment.',
      'diag.unknownProgram': 'an unknown program',
      'diag.overall.ok': 'Nothing on this computer that stops players from joining was found. If the problem continues, see the notes below.',
      'diag.overall.warn': 'There are warnings that may affect joining.',
      'diag.overall.fail': 'Problems that stop players from joining were found.',
      'diag.status.ok': 'OK',
      'diag.status.warn': 'Warning',
      'diag.status.fail': 'Problem',
      'diag.status.info': 'Info',
      'diag.status.skip': 'Skipped',
      'diag.status.unknown': 'Unknown',
      'diag.noteNetwork': 'The phone and the computer must be on the same network. Guest Wi-Fi networks and the "client isolation" (AP isolation) setting of some routers stop devices from seeing each other; the panel cannot see this.',
      'diag.noteIos': 'On iPhone and iPad, Settings > Minecraft > Local Network must be on.',
      'diag.noteSecurity': 'The firewall of another security program can also block connections; the panel checks only Windows Firewall.',
      'diag.noteReadOnly': 'This check only reads; it changes no setting.',
      'diag.server': 'Server',
      'diag.server.ok': 'The server is running.',
      'diag.server.info': 'The server is starting or stopping; check again in a few seconds.',
      'diag.server.fail': 'A server the panel does not manage is running; stop it first (see the warning at the top).',
      'diag.server.skip': 'The server is off: start it so players can join. The other checks were still done.',
      'diag.ports': 'Port',
      'diag.ports.ok': 'The server is listening on port {port}.',
      'diag.ports.fail': 'Another program is using {protocol} port {port}: {program}. The server cannot open it; close that program (for example Minecraft open on this computer, or another server).',
      'diag.ports.skip': 'The port is checked while the server runs; no other program holds it now.',
      'diag.ports.unknown': 'The ports could not be read.',
      'diag.portsClosed': 'Listening port',
      'diag.portsClosed.fail': 'The server is running but not listening on {protocol} port {port}. Restart the server; if the problem continues, check the server log.',
      'diag.portsClosed.warn': 'The server is not listening on the IPv6 port ({protocol} {port}); joining over IPv4 is not affected.',
      'diag.customPort': 'Changed port',
      'diag.customPort.warn': 'The server uses port {port}; the firewall rules were added only for {default}. If players cannot join, set it back to {default}.',
      'diag.firewallRules': 'Firewall rules',
      'diag.firewallRules.ok': 'The server\'s allow rules are in place.',
      'diag.firewallRules.warn': 'The allow rules the panel adds are missing or changed. Unless you added rules by hand, players on the local network may not be able to join.',
      'diag.firewallRules.unknown': 'The firewall rules could not be read.',
      'diag.firewallBlock': 'Block rules',
      'diag.firewallBlock.ok': 'No rule blocks the server on private networks.',
      'diag.firewallBlock.fail': 'There are {n} firewall rules that block the server on private networks (usually made when Cancel was chosen in the Windows "allow access" prompt). Find and turn them off in Windows Defender Firewall > Advanced settings > Inbound Rules; the panel does not delete them.',
      'diag.firewallBlock.unknown': 'The block rules could not be read.',
      'diag.firewallProfile': 'Private network firewall',
      'diag.firewallProfile.ok': 'Allow rules apply on private networks.',
      'diag.firewallProfile.fail': '"Block all incoming connections" is on for private networks: allow rules do not apply. Turn it off in Windows Security > Firewall & network protection > Private network.',
      'diag.firewallProfile.unknown': 'The firewall setting could not be read.',
      'diag.networkProfile': 'Network type',
      'diag.networkProfile.ok': 'The computer is on a private network.',
      'diag.networkProfile.fail': 'The network is set to "Public" ({names}): the firewall blocks connections to the server. If it is your home network, set it to "Private" (Settings > Network & internet > the network\'s properties).',
      'diag.networkProfile.warn': 'The computer is on a domain (work) network ({names}): the network administrator sets the rules.',
      'diag.networkProfile.skip': 'There is no network connection with a default gateway.',
      'diag.networkProfile.unknown': 'The network type could not be read.',
      'diag.addresses': 'Address',
      'diag.addresses.ok': 'This computer\'s local network address: {ip}',
      'diag.addresses.info': 'The computer has more than one address ({ips}); use the one on the network the phone is on.',
      'diag.addresses.warn': 'A connection got an address starting with 169.254 ({ips}): it cannot get an address from the router.',
      'diag.addresses.fail': 'The computer is not connected to a local network.',
      'diag.javaVersion': 'Minecraft version',
      'diag.javaVersion.info': 'The Java server runs Minecraft {version}: Java players must choose the same version.',
      'diag.geyserVersion': 'Geyser',
      'diag.geyserVersion.ok': 'Geyser is up to date.',
      'diag.geyserVersion.warn': 'A newer Geyser is available: Bedrock players on a newer game version may not be able to join. Update it from the Geyser card.',
      'diag.geyserVersion.unknown': 'The Geyser version has not been checked yet.',
      'diag.version': 'Server version',
      'diag.version.ok': 'The server version ({installed}) is up to date.',
      'diag.version.fail': 'The server is on {installed} and the newest version is {latest}: updated games cannot join an older server. Update it from the Version card.',
      'diag.version.unknown': 'The newest version was not checked in the last day; check it from the Version card.',
      'diag.joinBedrock': 'How to join',
      'diag.joinBedrock.info': 'With the phone on the same network, "{name}" appears under Minecraft > Play > Friends > LAN Games. If it does not, use Servers > Add Server: address {ip}, port {port}.',
      'diag.joinJava': 'Java players',
      'diag.joinJava.info': 'Minecraft Java Edition > Multiplayer > Add Server: address {ip}:{port}.',
      'diag.joinGeyser': 'Bedrock players',
      'diag.joinGeyser.info': 'Phones and tablets join with Play > Servers > Add Server: address {ip}, port {port}. The Java server does not appear under LAN Games.',
      'diag.lanVisibility': 'LAN visibility',
      'diag.lanVisibility.warn': 'enable-lan-visibility=false in server.properties: the server does not appear under LAN Games, players must add it by address.',
      'diag.allowlist': 'Allowlist',
      'diag.allowlist.info': 'The allowlist is on: only players on the list can join.',
      'diag.full': 'Server full',
      'diag.full.warn': 'The server is full ({n}/{max}): new players cannot join.',
      'diag.disk': 'Free disk space',
      'diag.disk.ok': '{free} free on drive {drive}.',
      'diag.disk.warn': 'Only {free} free on drive {drive}: backups may soon not fit. Free up some space.',
      'diag.disk.fail': 'Only {free} free on drive {drive}: the next backup may not fit and the world may be damaged. Free up space now.',
      'diag.disk.unknown': 'The free space could not be read.',
      'diag.fix.versionCard': 'Go to the Version card',
      'diag.fix.geyserCard': 'Go to the Geyser card',
      'diag.fixButton': 'Fix it (Windows asks for permission once)',
      'diag.fixRemote': 'The network type and the firewall rules can be fixed from the panel on the computer.',
      'diag.fixTitle': 'Fix the connection problems',
      'diag.fix.network': 'The network set to Public will be made Private ({names}).',
      'diag.fix.firewall': 'The server\'s firewall allow rules will be created again; other rules are not touched.',
      'diag.fixPublicWarning': 'Do this only on your home network. Do not do this on public networks such as cafes, schools or hotels.',
      'diag.fixAsk': 'Windows asks for administrator permission once.',
      'diag.fixYes': 'Fix',
      'diag.fixWaiting': 'Waiting for Windows permission…',
      'join.title': 'Add to Minecraft on a phone',
      'join.link': 'Add to Minecraft (on this phone)',
      'join.linkNote': 'Minecraft opens and the server is added to the Servers list. On iPhone and iPad Minecraft may open without adding the server. If it does not open or the server is not added, enter the address by hand under Servers → Add Server: {address}',
      'join.qrShow': 'QR code to add it with a phone camera',
      'join.qrNote': 'Scan it with the phone camera: Minecraft opens and the server is added to the Servers list. On iPhone and iPad the server may not be added; then enter the address by hand under Servers → Add Server. It does not work on consoles. Address:',
      'join.qrLabel': 'QR code that adds the server to Minecraft: {address}',
      'geyser.trust': 'Answer Yes to the "Trust" question the game asks on the first join; it is asked only once.',
      'geyser.configWarning': 'A Geyser setting may stop phones from joining: {problem}',
      'geyser.configFile': 'Settings file: java\\plugins\\Geyser-Spigot\\config.yml (the panel does not change this file).',
      'geyser.problem.transport': 'bedrock.transport is not nethernet (with both, play moves to webrtc-port, which the firewall does not allow)',
      'geyser.problem.address': 'bedrock.address is 127.0.0.1: only this computer can connect; set it to 0.0.0.0',
      'geyser.problem.port': 'bedrock.port is not 19132: the firewall rules cover only 19132',
      'geyser.problem.nxs': 'signaling mode is nxs: joins are set up through the Xbox service; builtin is recommended on a local network',
      'diag.geyserConfig': 'Geyser settings',
      'diag.geyserConfig.warn': 'A Geyser setting may stop phones from joining: {problem}. The settings file is java\\plugins\\Geyser-Spigot\\config.yml; the panel does not change it.',
      'banner.diskWarn': 'Only {free} of free space is left on drive {drive}: backups may soon not fit.',
      'banner.diskFail': 'Only {free} of free space is left on drive {drive}: the next backup may not fit. Free up space now.',
      'backup.now': 'Back up now',
      'backup.nowTitle': 'Back up the world without stopping the server; this backup is kept only on this computer',
      'backup.kindRunning': 'taken while running',
      'backup.kindRunningTitle': 'Backup made while the server was running (kept only on this computer)',
      'backup.kindCrash': 'after a crash',
      'backup.kindCrashTitle': 'Backup made after the server stopped unexpectedly',
      'backup.liveHolding': 'Backing up: copying the files, saving is paused for a few seconds…',
      'backup.liveZipping': 'Zipping the backup; the server keeps running…',
      'backup.liveNext': 'Next backup while running: {when} (if someone played)',
      'backup.liveFailed': 'The last backup while running failed: {message}',
      'backup.liveLocked': 'This server version keeps the world files locked; backups while running are not possible, the backup is made at shutdown.',
      'status.liveBackup': 'backing up (the server keeps running)',
      'backup.diskFree': '{free} free on drive {drive}'
    }
  };

  let language = 'tr';

  function t(key, p) {
    let v = TEXTS[language][key];
    if (v === undefined) v = TEXTS.tr[key];
    if (v === undefined) return key;
    if (typeof v === 'function') return v(p || {});
    return p ? v.replace(/\{(\w+)\}/g, (m, k) => (p[k] === undefined ? m : String(p[k]))) : v;
  }

  // Date and number formats follow the language. In English the browser's English locale (e.g. en-GB) is used if present.
  function localName() {
    if (language === 'tr') return 'tr-TR';
    const l = (navigator.languages || [navigator.language]).find((x) => /^en(-|$)/i.test(String(x || '')));
    return l || 'en-US';
  }

  const statusName = (d) => (TEXTS.tr['status.name.' + d] === undefined ? d : t('status.name.' + d));
  const modeName = (m) => (['survival', 'creative', 'adventure'].includes(m) ? t('mode.' + m) : m);
  const difficultyName = (z) => (['peaceful', 'easy', 'normal', 'hard'].includes(z) ? t('difficulty.' + z) : z);
  const typeName = (x) => (x === 'stable' || x === 'preview' ? t('releaseType.' + x) : x);

  const state = {
    status: null,      // /api/status
    edition: null,     // server type the page shows ('bedrock' / 'java'); null until the first status
    history: [],       // /api/players
    worlds: null,   // /api/worlds
    version: null,      // /api/version
    backups: null,   // /api/backups
    disconnected: 0,         // consecutive unanswered status requests
    oldSession: 0,
    diag: null,           // /api/diagnostics (connection check; loaded when its card is opened)
    diagLoading: false,
    diagError: false,
    diagFixing: false,
    busy: new Set(),
    log: { file: '', position: -1, empty: false },
    commands: [],
    commandQueue: -1,
    settings: null,         // /api/settings
    settingDirty: false,      // the settings form has unsaved changes
    rules: null,        // /api/gamerules (game rules read from the server)
    ruleLoading: false,
    management: null,         // /api/management (the panel's own settings: auto shutdown, welcome message)
    managementDirty: false,   // the management form has unsaved changes
    backupFolders: [],        // backup folders being edited in the management form
    loginReason: null,      // reason, if the login screen is open (the description is rewritten when the language changes)
    allowlist: null,         // /api/allowlist (allowlist)
    allowlistError: false,       // the allowlist could not be read
    backLoaded: null,    // file name of the backup being restored
    safetyBackup: null,  // file name of the safety backup taken before the last restore
    local: null,           // is the page open on the server computer (/api/session); false on a phone
    loginRequired: false,   // the login (PIN) screen is shown; requests stop
    phone: null,         // /api/phone (phone access setting; local only)
    phoneError: false,    // phone access info could not be read
    phoneUnsupported: false, // the panel does not know this feature (old version): the card is hidden
    phoneOperation: null,    // running phone operation: 'enable', 'stop', 'pin', 'session'
    phoneQr: null,       // phone address whose QR code is shown (the user picks one if there are several)
    internet: null,        // /api/internet (join over the internet: agent, account, setup progress)
    tunnel: null,           // latest tunnel state (internet in /api/status or tunnel in /api/internet)
    internetError: false,   // internet join info could not be read
    internetUnsupported: false, // the panel does not know this feature (old version): the card is hidden
    pollInternet: false,  // a panel considered unsupported reconnected (may be a new version): asked once
    internetOperation: null,   // running request: 'install', 'link', 'cancel', 'reset', 'enable', 'stop', 'again'
    internetWatched: null, // setup operation whose result is to be reported: { operation, signature, start, seen }
    internetCancel: false   // cancel was requested for the running setup operation
  };

  // World map card (see "World map" below). View: centre (cx, cz) in blocks, scale in screen pixels per block.
  const map = {
    info: null,             // /api/minimap
    versions: new Map(),    // 'level x z' -> tile version
    images: new Map(),      // tile URL -> { img, ready }; insertion order = least recently used first
    cx: 0, cz: 0, scale: 1,
    placed: false,          // the view was set from the map's bounds once
    pointers: new Map(),    // active pointers (drag / pinch)
    rotating: false,        // the drag rotates the view (3D renderer: right button or Shift)
    gl: null,               // World3D renderer of the canvas (WebGL2); null: the canvas 2D map below
    frame: 0,               // pending requestAnimationFrame
    visible: false,         // the card is on screen (live positions are read only then)
    live: new Map(),        // player name -> { from, to, t0, dur }: the newest sampled position and the glide to it
    liveMs: 1000,           // the host's sampling interval (PositionSampleMs)
    dim: 0,                 // dimension shown (0 Overworld, 1 Nether, 2 End); kept while the page is open
    heat: { on: false, player: '', data: null }   // heatmap overlay (GET /api/stats/heat, the dimension shown)
  };

  // Game rules shown. A rule the server does not report is not listed.
  // Text: t('rule.' + name).
  const RULES = [
    { name: 'showCoordinates' },
    { name: 'keepInventory' },
    { name: 'playersSleepingPercentage', on: '1', off: '100', isOn: (v) => Number(v) <= 1 },
    { name: 'doDayLightCycle' },
    { name: 'doWeatherCycle' },
    { name: 'doMobSpawning' },
    { name: 'mobGriefing' },
    { name: 'pvp' },
    { name: 'doFireTick' },
    { name: 'tntExplodes' },
    { name: 'naturalRegeneration' },
    { name: 'doImmediateRespawn' }
  ];
  // Java server game rules. name: the older camelCase name; alt: the Paper 26.x name (snake_case, several renamed). The panel
  // uses whichever the server reported. altOn/altOff/altIsOn: values when the 26.x rule is a number, not true/false.
  const JAVA_RULES = [
    { name: 'keepInventory', alt: 'keep_inventory' },
    { name: 'playersSleepingPercentage', alt: 'players_sleeping_percentage', on: '1', off: '100', isOn: (v) => Number(v) <= 1 },
    { name: 'doDaylightCycle', alt: 'advance_time', text: 'doDayLightCycle' },
    { name: 'doWeatherCycle', alt: 'advance_weather' },
    { name: 'doMobSpawning', alt: 'spawn_mobs' },
    { name: 'mobGriefing', alt: 'mob_griefing' },
    { name: 'doFireTick', alt: 'fire_spread_radius_around_player', altOn: '128', altOff: '0', altIsOn: (v) => Number(v) !== 0 },
    { name: 'naturalRegeneration', alt: 'natural_health_regeneration' },
    { name: 'doImmediateRespawn', alt: 'immediate_respawn' },
    { name: 'doInsomnia', alt: 'spawn_phantoms' },
    { name: 'showDeathMessages', alt: 'show_death_messages' },
    { name: 'announceAdvancements', alt: 'show_advancement_messages' },
    { name: 'fallDamage', alt: 'fall_damage' },
    { name: 'fireDamage', alt: 'fire_damage' },
    { name: 'drowningDamage', alt: 'drowning_damage' },
    { name: 'pvp' },
    { name: 'tntExplodes', alt: 'tnt_explodes' }
  ];
  // The rule as used with the name the server reported (the number values of a 26.x rule replace on/off/isOn).
  const javaRuleFor = (r, key) => (key === r.alt && r.altOn ? Object.assign({}, r, { on: r.altOn, off: r.altOff, isOn: r.altIsOn }) : r);  const ruleText = (r) => t('rule.' + (r.text || r.name));
  const SETTING_FIELDS = ['server-name', 'gamemode', 'difficulty', 'max-players', 'player-idle-timeout',
    'view-distance', 'tick-distance', 'default-player-permission-level', 'force-gamemode', 'allow-cheats'];
  // Java server (server.properties of Paper); pvp only if the file has it.
  const JAVA_SETTING_FIELDS = ['motd', 'gamemode', 'difficulty', 'max-players', 'player-idle-timeout',
    'view-distance', 'simulation-distance', 'spawn-protection', 'force-gamemode', 'allow-flight', 'pvp'];

  // ------------------------------------------------------------ Helpers

  function el(label, attrs, ...children) {
    const e = document.createElement(label);
    if (attrs) {
      for (const [k, v] of Object.entries(attrs)) {
        if (v == null || v === false) continue;
        if (k === 'class') e.className = v;
        else if (k === 'onclick') e.addEventListener('click', v);
        else e.setAttribute(k, v === true ? '' : String(v));
      }
    }
    for (const c of children.flat()) {
      if (c == null || c === false) continue;
      e.append(c instanceof Node ? c : String(c));
    }
    return e;
  }

  // Formats are rebuilt when the language changes (initFormats).
  let countFormat, timeFormat, dayFormat, yearFormat, fullFormat;
  function initFormats() {
    const y = localName();
    countFormat = new Intl.NumberFormat(y, { maximumFractionDigits: 1 });
    timeFormat = new Intl.DateTimeFormat(y, { hour: '2-digit', minute: '2-digit' });
    dayFormat = new Intl.DateTimeFormat(y, { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
    yearFormat = new Intl.DateTimeFormat(y, { day: 'numeric', month: 'short', year: 'numeric' });
    fullFormat = new Intl.DateTimeFormat(y, { dateStyle: 'long', timeStyle: 'short' });
  }
  initFormats();

  const count = (n) => (n == null || isNaN(n) ? '—' : countFormat.format(n));

  function sizeText(bytes, mb) {
    if (bytes == null || isNaN(bytes)) return count(mb) + ' MB';
    if (bytes < 1048576) return Math.max(1, Math.round(bytes / 1024)) + ' KB';
    if (bytes < 1073741824) return count(bytes / 1048576) + ' MB';
    return count(bytes / 1073741824) + ' GB';
  }
  const array = (x) => (Array.isArray(x) ? x : x == null ? [] : [x]);

  function date(s) {
    if (!s) return null;
    const d = new Date(s);
    return isNaN(d.getTime()) ? null : d;
  }

  function duration(minutes) {
    minutes = Math.max(0, Math.round(Number(minutes) || 0));
    if (minutes < 1) return t('duration.underOneMinute');
    const day = Math.floor(minutes / 1440);
    const clock = Math.floor((minutes % 1440) / 60);
    const mins = minutes % 60;
    if (day) return t('duration.days', { n: day }) + (clock ? ' ' + t('duration.hours', { n: clock }) : '');
    if (clock) return t('duration.hours', { n: clock }) + (mins ? ' ' + t('duration.minutes', { n: mins }) : '');
    return t('duration.minutes', { n: mins });
  }

  function relative(s) {
    const d = date(s);
    if (!d) return '—';
    const mins = (Date.now() - d.getTime()) / 60000;
    if (mins < 1) return t('time.justNow');
    if (mins < 60) return t('time.minutesAgo', { n: Math.floor(mins) });
    const today = new Date();
    today.setHours(0, 0, 0, 0);
    if (d >= today) return t('time.today', { clock: timeFormat.format(d) });
    const yesterday = new Date(today);
    yesterday.setDate(yesterday.getDate() - 1);
    if (d >= yesterday) return t('time.yesterday', { clock: timeFormat.format(d) });
    if (mins < 300 * 1440) return dayFormat.format(d);
    return yearFormat.format(d);
  }

  function fullDate(s) {
    const d = date(s);
    return d ? fullFormat.format(d) : null;
  }

  function near(s, clock) {
    const d = date(s);
    return !!d && Date.now() - d.getTime() < (clock || 24) * 3600000;
  }

  function settingText(mode, difficulty) {
    return [modeName(mode), difficultyName(difficulty)].filter(Boolean).join(' · ');
  }

  function colorClass(name) {
    let h = 0;
    for (const c of String(name)) h = (h * 31 + c.codePointAt(0)) >>> 0;
    return 'color' + (h % 8);
  }

  function avatar(name, offline) {
    const first = Array.from(String(name || '?').trim())[0] || '?';
    return el('div', { class: 'avatar ' + colorClass(name) + (offline ? ' offline' : ''), 'aria-hidden': 'true' },
      first.toLocaleUpperCase(localName()));
  }

  // ------------------------------------------------------------ Talking to the panel

  function httpError(r) {
    const e = new Error('HTTP ' + r.status);
    e.code = r.status;
    // The phone session is invalid (expired, PIN changed, sessions closed): the login screen opens.
    if (r.status === 401) {
      e.loginRequired = true;
      showLogin(state.status ? 'session' : 'start');
    }
    return e;
  }

  async function apiGet(path) {
    const r = await fetch(path, { cache: 'no-store' });
    if (!r.ok) throw httpError(r);
    return r.json();
  }

  async function apiPost(path, body) {
    const r = await fetch(path, {
      method: 'POST',
      cache: 'no-store',
      headers: { 'X-Panel': '1', 'Content-Type': 'application/json' },
      body: JSON.stringify(body || {})
    });
    if (r.status === 401) throw httpError(r);
    let data = null;
    try { data = await r.json(); } catch (e) { /* non-JSON response */ }
    if (!data) throw httpError(r);
    return data;
  }

  // Sends the request and shows the result as a notification. silent: no notification on success.
  async function action(path, body, silent) {
    try {
      const s = await apiPost(path, body);
      if (s.message && !(silent && s.done)) report(s.message, !s.done);
      return s;
    } catch (e) {
      report(t('common.requestError'), true);
      return { done: false };
    } finally {
      statusTask.now();
    }
  }

  // No notifications while the login screen is open (errors of interrupted requests must not mislead the user).
  function report(text, error) {
    if (!text || state.loginRequired) return;
    const b = el('div', { class: 'notification' + (error ? ' error' : '') }, text);
    $('notifications').append(b);
    setTimeout(() => {
      b.classList.add('leaving');
      setTimeout(() => b.remove(), 350);
    }, error ? 9000 : 5000);
  }

  // Sends one or more commands to the server in order; if all succeed, optionally shows a short notification.
  async function sendCommand(commands, successText) {
    let done = true;
    for (const command of array(commands)) {
      const s = await action('/api/command', { command }, true);
      if (!s.done) { done = false; break; }
    }
    if (done && successText) report(successText);
    setTimeout(() => logTask.now(), 400);
    return done;
  }

  // Player names are quoted in commands; names containing quotes or backslashes are rejected.
  const safeName = (name) => typeof name === 'string' && name.length > 0 && !/["\\\r\n]/.test(name);

  // Confirmation dialog; returns true/false. If choice ({ label, options: [{ value, text }], selected }) is given,
  // the dialog also shows a drop-down list: then it returns the selected value when confirmed, null when dismissed.
  function ask(title, text, yesText, dangerous, choice) {
    const d = $('question');
    $('questionTitle').textContent = title;
    $('questionText').textContent = text;
    const yes = $('questionYes');
    yes.textContent = yesText || t('common.yes');
    yes.className = 'button ' + (dangerous ? 'danger' : 'primary');
    const list = $('questionChoice');
    list.textContent = '';
    $('questionChoiceBox').classList.toggle('hidden', !choice);
    if (choice) {
      $('questionChoiceLabel').textContent = choice.label || '';
      for (const x of choice.options) list.append(el('option', { value: x.value }, x.text));
      if (choice.selected != null) list.value = choice.selected;
    }
    d.returnValue = '';
    return new Promise((decode) => {
      d.addEventListener('close', () => {
        const isYes = d.returnValue === 'yes';
        decode(choice ? (isYes && list.value ? list.value : null) : isYes);
      }, { once: true });
      d.showModal();
    });
  }

  // Periodic task: a new round does not start before the previous one ends; now() runs it without waiting.
  // Tasks stop while the login screen is open (the page reloads after login).
  function task(fn, interval) {
    let time = 0;
    let running = false;
    let repeat = false;
    async function run() {
      if (state.loginRequired) return;
      if (running) { repeat = true; return; }
      running = true;
      clearTimeout(time);
      try { await fn(); } catch (e) { /* retried on the next round */ }
      running = false;
      if (state.loginRequired) return;
      if (repeat) { repeat = false; run(); return; }
      time = setTimeout(run, interval());
    }
    return { now: run };
  }

  // Copies to the clipboard. On a phone the page is opened over plain http, so navigator.clipboard is missing;
  // then the old method (hidden text box + copy command) is tried. Must be called from inside a click handler.
  async function copy(text, successText) {
    let done = false;
    if (navigator.clipboard && window.isSecureContext) {
      try {
        await navigator.clipboard.writeText(text);
        done = true;
      } catch (e) { /* the method below is tried */ }
    }
    if (!done) {
      // select() moves focus to the temporary box; when the box is removed, focus goes back to the pressed button (otherwise
      // it falls to the top of the page and keyboard and screen reader users lose their place).
      const previous = document.activeElement;
      const t = el('textarea', { class: 'clipboard-temp', readonly: true, 'aria-hidden': 'true', tabindex: '-1' });
      t.value = text;
      document.body.append(t);
      t.select();
      t.setSelectionRange(0, text.length);
      try { done = document.execCommand('copy'); } catch (e) { done = false; }
      t.remove();
      if (previous && previous !== document.body && previous.isConnected && typeof previous.focus === 'function') {
        previous.focus({ preventScroll: true });
      }
    }
    if (done) report(successText || t('common.copied', { text }));
    else report(t('common.copyFailed', { text }), true);
  }

  // Relative times in lists ("5 min ago"; from the date in the data-time attribute) are updated in place without
  // redrawing the list, so row buttons (and keyboard focus) do not vanish every minute.
  function refreshTimes(container) {
    for (const z of container.querySelectorAll('[data-time]')) setText(z, relative(z.dataset.time));
  }

  // To keep keyboard focus: the focused element is saved (with its key (data-key) and position if it is in one of the
  // given lists). When the element disappears in a redraw or gets disabled, the browser drops focus to the top of the page;
  // restoreFocus then returns it to the same element, else to the button with the same key or position, else to the fallback.
  // If focus has moved elsewhere in the meantime, it is left alone.
  function saveFocus(containers) {
    const e = document.activeElement;
    if (!e || e === document.body) return null;
    const container = (containers || []).find((k) => k !== e && k.contains(e)) || null;
    return {
      e,
      container,
      key: container ? e.getAttribute('data-key') : null,
      queue: container ? Array.from(container.querySelectorAll('button')).indexOf(e) : -1
    };
  }

  function restoreFocus(k, backup) {
    if (!k) return;
    const current = document.activeElement;
    if (current && current !== document.body) return;
    const usable = (e) => (e && e.isConnected && !e.disabled ? e : null);
    let target = usable(k.e);
    if (!target && k.container) {
      const newButtons = Array.from(k.container.querySelectorAll('button'));
      target = usable(k.key == null ? null : newButtons.find((b) => b.getAttribute('data-key') === k.key)) ||
        usable(k.queue < 0 ? null : newButtons[Math.min(k.queue, newButtons.length - 1)]);
    }
    target = target || usable(backup);
    if (target) target.focus({ preventScroll: true });
  }

  // Redraws the list with draw(); if focus was on a button in the list, it moves to its counterpart after drawing.
  function renderKeepingFocus(containers, draw, backup) {
    const k = saveFocus(containers);
    draw();
    if (k && k.container) restoreFocus(k, backup);
  }

  const connected = () => state.disconnected < 2 && !!state.status;
  // A restore from backup ("maintenance") is running: until the response arrives if started from this panel, and while the status reports it.
  const maintenanceRunning = () => state.busy.has('restoring') || (connected() && !!state.status.maintenanceRunning);
  const serverOff = () => connected() && state.status.status === 'off' && !state.status.updateRunning && !maintenanceRunning();
  const serverReady = () => connected() && state.status.status === 'running';
  // auto-update.ps1 is checking or updating before a start (the server is not running yet).
  const autoUpdating = (d) => !!(d && d.autoUpdate && d.autoUpdate.running && d.status !== 'running');
  const updateRunning = () =>
    !!((state.status && state.status.updateRunning) || (state.version && state.version.update && state.version.update.running));
  // The panel runs the Java server (edition in /api/status; an older panel without editions is always Bedrock).
  const isJava = () => !!state.status && state.status.edition === 'java';
  const javaInfo = () => (state.status && state.status.editions && state.status.editions.java) || null;
  const javaMissing = () => isJava() && !!javaInfo() && !javaInfo().installed;
  const settingFields = () => (isJava() ? JAVA_SETTING_FIELDS : SETTING_FIELDS);
  // Java usernames: 3-16 English letters, digits and _ (commands take them without quotes).
  const JAVA_NAME = /^[A-Za-z0-9_]{3,16}$/;
  // Bedrock players on the Java server (Geyser + Floodgate): their names start with the Floodgate prefix (default ".") and are
  // accepted only while Geyser is on: the prefix + 1..(16 - prefix length) letters, digits or _.
  const geyserInfo = () => (javaInfo() && javaInfo().geyser) || null;
  const bedrockPrefix = () => {
    const g = geyserInfo();
    return g && g.enabled && typeof g.prefix === 'string' && g.prefix ? g.prefix : null;
  };
  const floodgateName = (name) => {
    const p = bedrockPrefix();
    if (!p || typeof name !== 'string' || !name.startsWith(p)) return false;
    const rest = name.slice(p.length);
    return rest.length >= 1 && rest.length <= 16 - p.length && /^[A-Za-z0-9_]+$/.test(rest);
  };
  const javaNameOk = (name) => JAVA_NAME.test(name) || floodgateName(name);

  // ------------------------------------------------------------ Status

  function renderStatus() {
    if (state.loginRequired) return;
    applyEdition();
    const d = state.status;
    const status = state.disconnected >= 2 || !d ? 'disconnected' : d.status;
    $('badge').dataset.status = status;
    $('badgeText').textContent = statusName(status);
    $('overlay').classList.toggle('hidden', state.disconnected < 2 || !!state.appUpdating);
    updateButtons();
    renderAppUpdateInstall();
    renderBanner();
    renderDiskNote();
    renderDiagnostics();
    renderJoin();
    renderOnline();
    renderHistory();
    mapPlayers();
    if (!d) return;

    const playerCount = array(d.players).length;
    document.title = t('page.title') + ' · ' + statusName(status) +
      (status === 'running' ? ' (' + playerCount + '/' + (d.maxPlayers || '?') + ')' : '');

    const ips = addressOrder(array(d.ip));
    $('topAddress').textContent = ips.length
      ? t('top.address', { ips: ips.join(', '), port: d.port })
      : t('top.noNetwork');

    // Status
    const dd = $('dStatus');
    dd.textContent = '';
    if (d.status === 'running') {
      const startup = date(d.ready || d.start);
      const mins = startup ? (Date.now() - startup.getTime()) / 60000 : 0;
      dd.append(statusName('running'), el('span', { class: 'alt' }, mins < 1 ? t('status.justStarted') : t('status.upFor', { duration: duration(mins) })));
      const scheduled = scheduledStopText(d.scheduledStop);
      if (scheduled) dd.append(el('span', { class: 'alt' }, scheduled));
      if (d.liveBackup && d.liveBackup.State) dd.append(el('span', { class: 'alt' }, t('status.liveBackup')));
      // Idle restart to update: a newer version is waiting for a moment when nobody is online.
      if (d.updatePending) {
        const at = date(d.updateRestartAt);
        dd.append(el('span', { class: 'alt' }, at
          ? t('status.updatePendingAt', { version: d.updatePending, when: clockText(at) })
          : t('status.updatePending', { version: d.updatePending })));
      }
    } else if (d.status === 'starting') {
      dd.append(statusName('starting'), el('span', { class: 'alt' }, t('status.worldLoading')));
      if (d.restarts > 0) dd.append(el('span', { class: 'alt warning-text' }, t('status.restartedAfterCrash', { n: count(d.restarts) })));
    } else if (d.status === 'restarting') {
      // Crash auto-restart: the server program stopped on its own; the server manager starts it again after a short wait.
      const crash = d.lastCrash || {};
      dd.append(statusName('restarting'), el('span', { class: 'alt warning-text' }, t('status.crashRestarting', {
        code: crash.ExitCode === null || crash.ExitCode === undefined ? '?' : String(crash.ExitCode), n: count(d.restarts || 1), limit: '3',
      })));
    } else if (d.status === 'stopping') {
      dd.append(statusName('stopping'), el('span', { class: 'alt' }, t('status.saving')));
    } else if (d.status === 'orphaned') {
      dd.append(statusName('orphaned'), el('span', { class: 'alt' }, t('status.seeWarning')));
    } else {
      dd.append(statusName('off'), el('span', { class: 'alt' },
        autoUpdating(d) ? t('status.autoUpdating')
          : d.updateRunning ? t('status.updating')
          : maintenanceRunning() ? t('status.restoring')
          : t('status.toStart')));
    }

    // Address
    const ip = ips[0];
    $('dAddress').textContent = ip || t('status.noNetwork');
    $('btnCopy').classList.toggle('hidden', !ip);
    // Java server: computers join on its own port, phones and tablets only through Geyser (its port, 19132 by default).
    const java = isJava();
    const geyser = java ? geyserInfo() : null;
    const label = $('dAddressLabel');
    label.dataset.i18n = java ? 'status.addressJava' : 'status.address';
    label.textContent = t(label.dataset.i18n);
    $('dPort').textContent = java
      ? t('status.portJava', { port: d.port }) + (geyser && geyser.enabled ? ' · ' + t('status.portGeyser', { port: geyser.port || 19132 }) : '')
      : t('status.port', { port: d.port }) + (d.serverName ? t('status.lanName', { name: d.serverName }) : '');
    // With several network connections (e.g. VPN, wired and wireless) the first address may not be on the phones' network.
    writeResult($('dOtherAddress'), ips.length > 1
      ? t('status.otherAddress', { ips: ips.slice(1).join(', ') })
      : null);

    // World
    const w = state.worlds;
    const world = $('dWorld');
    world.textContent = '';
    world.append(d.world || '—');
    const on = d.status === 'running' || d.status === 'starting' || d.status === 'restarting' || d.status === 'stopping';
    let alt;
    if (on && d.settingsWorld && d.settingsWorld !== d.world) alt = t('status.onNextStart', { name: d.settingsWorld });
    else {
      if (on) alt = t('status.currentlyOpen');
      else if (w && w.pendingNew && w.pendingNew === d.world) alt = t('status.newWorld');
      else alt = t('status.opensOnStart');
      if (w && (w.mode || w.difficulty)) alt += ' · ' + settingText(w.mode, w.difficulty);
    }
    world.append(el('span', { class: 'alt' }, alt));

    // Players
    const playersEl = $('dPlayer');
    playersEl.textContent = '';
    if (d.status === 'running') {
      playersEl.append(playerCount + ' / ' + (d.maxPlayers || '?'));
      const auto = autoShutdownText(d, playerCount);
      if (auto) playersEl.append(el('span', { class: 'alt' }, auto));
    } else {
      playersEl.append(t('status.max', { n: d.maxPlayers || '?' }));
    }

    // Version
    const versionEl = $('dVersion');
    versionEl.textContent = '';
    versionEl.append(d.version || '—');
    if (state.version && state.version.updateAvailable) versionEl.append(' ', el('span', { class: 'label warning' }, t('status.updateAvailable')));

    // Resource usage
    const k = d.source;
    $('dResources').textContent = k ? t('status.resourcesText', { cpu: count(k.cpu), ram: count(k.ramMB) }) : '—';

    // Last shutdown
    const lastShutdown = d.lastShutdown;
    const lastShutdownEl = $('dLastShutdown');
    lastShutdownEl.textContent = '';
    if (!lastShutdown || !lastShutdown.Time) lastShutdownEl.append(t('lastShutdown.none'));
    else {
      lastShutdownEl.append(relative(lastShutdown.Time));
      const errors = array(lastShutdown.Errors).filter(Boolean);
      const automatic = t('lastShutdown.automatic');
      const part = [];
      if (lastShutdown.Automatic) part.push(automatic);
      if (lastShutdown.Scheduled) part.push(t('lastShutdown.scheduled'));
      if (lastShutdown.UpdateRestart) part.push(t('lastShutdown.updateRestart'));
      if (lastShutdown.RestartGaveUp) part.push(t('lastShutdown.restartGaveUp'));
      else if (array(lastShutdown.Crashes).length > 0) part.push(t('lastShutdown.crashRestarts', { n: count(array(lastShutdown.Crashes).length) }));
      if (lastShutdown.Backup) part.push(t('lastShutdown.backup', { mb: count(lastShutdown.BackupMB) }));
      if (lastShutdown.SecondBackup === 'ok') part.push(t('lastShutdown.secondOk'));
      if (lastShutdown.Cloud === 'started') part.push(t('lastShutdown.cloudStarted'));
      if (lastShutdown.Forced) part.push(t('lastShutdown.force'));
      if (errors.length) {
        if (lastShutdown.Automatic) lastShutdownEl.append(el('span', { class: 'alt' }, automatic));
        lastShutdownEl.append(el('span', { class: 'alt error-text' }, t('lastShutdown.problem', { errors: errors.join(' · ') })));
      } else if (part.length) lastShutdownEl.append(el('span', { class: 'alt' }, part.join(' · ')));
      // The second copy never fails the stop; a missing drive or a failed copy is only shown as a warning.
      if (lastShutdown.SecondBackup === 'unavailable' || lastShutdown.SecondBackup === 'error') {
        lastShutdownEl.append(el('span', { class: 'alt warning-text' }, t('lastShutdown.secondProblem', { message: String(lastShutdown.SecondBackupMessage || lastShutdown.SecondBackup) })));
      }
    }
  }

  // Local network addresses reported by the panel. On a phone, the address that opened the page is known to reach
  // this computer from the phone's network: it is moved to the front if listed (on the computer the panel's order is kept).
  function addressOrder(ips) {
    const h = location.hostname;
    return state.local === false && ips.includes(h) ? [h].concat(ips.filter((x) => x !== h)) : ips;
  }

  // Next scheduled nightly stop reported by the server manager ("today 23:00" / "tomorrow 23:00"); null if there is none.
  function scheduledStopText(s) {
    const at = date(s);
    if (!at) return null;
    return t('status.scheduledStop', { when: clockText(at) });
  }

  // "today 23:00" / "tomorrow 23:00".
  function clockText(at) {
    const tomorrow = new Date();
    tomorrow.setHours(0, 0, 0, 0);
    tomorrow.setDate(tomorrow.getDate() + 1);
    const clock = timeFormat.format(at);
    return at >= tomorrow ? t('time.tomorrow', { clock }) : t('time.today', { clock });
  }

  // Time left until auto shutdown while the server is on and nobody is online (null if the setting is off or someone is online).
  function autoShutdownText(d, playerCount) {
    const minutes = Number(d.autoShutdownMinutes) || 0;
    const empty = date(d.idleSince);
    if (playerCount > 0 || minutes <= 0 || !empty) return null;
    const remaining = minutes - (Date.now() - empty.getTime()) / 60000;
    return t('status.autoShutdown', { ne: remaining < 1 ? t('status.soon') : t('status.later', { duration: duration(Math.ceil(remaining)) }) });
  }

  function updateButtons() {
    const d = connected() ? state.status : null;
    const m = state.busy;
    const operation = m.has('start') || m.has('stop');
    const start = $('btnStart');
    const stop = $('btnStop');
    start.disabled = !d || operation || d.status !== 'off' || !!d.updateRunning || maintenanceRunning() || javaMissing();
    // While an automatic update runs before a start, Stop cancels the pending start.
    stop.disabled = !d || operation || !(d.status === 'running' || d.status === 'starting' || d.status === 'restarting' || autoUpdating(d));
    start.textContent = m.has('start') ? t('common.starting') : t('button.start');
    stop.textContent = m.has('stop') ? t('button.stopping') : t('button.stop');

    const ready = !!d && d.status === 'running';
    const playerExists = ready && array(d.players).length > 0;
    $('inputCommand').disabled = !ready;
    $('formCommand').querySelector('button').disabled = !ready;
    $('inputMessage').disabled = !playerExists;
    $('formMessage').querySelector('button').disabled = !playerExists;
    $('inputCommand').placeholder = ready ? t('console.commandPlaceholder') : t('console.commandWhileRunning');
    $('inputMessage').placeholder = playerExists ? t('console.messagePlaceholder')
      : ready ? t('console.messageWhenSomeoneJoins') : t('console.messageWhileRunning');

    // Quick commands: while the server is running; the "for everyone" ones only while someone is online.
    for (const b of $('cardCommands').querySelectorAll('button[data-command], button[data-difficulty]')) {
      b.disabled = !ready || b.dataset.waiting === '1' || (b.hasAttribute('data-player') && !playerExists);
    }
    $('commandInfo').classList.toggle('hidden', ready);
    $('commandInfo').textContent = d && d.updateRunning ? t('command.update') : t('command.whileRunning');
    renderRule();
    settingButtons();
    managementButtons();
    renderAllowlist();
    renderBackup();
    renderPhone();
    renderInternet();
    renderEditionSwitch();
    renderJavaSetup();
    renderGeyser();
  }

  function renderBanner() {
    const s = $('banner');
    const d = connected() ? state.status : null;
    let type = null;
    let text = null;
    let button = null;
    if (d) {
      if (d.status === 'orphaned') {
        type = 'error';
        text = t(state.local === false ? 'banner.orphanedRemote' : 'banner.orphanedLocal');
      } else if (d.disk && d.disk.level === 'fail') {
        // Low disk space (GET /api/status disk; thresholds in Diagnostics.cs DiskSpace): the next backup may not fit.
        type = 'error';
        text = t('banner.diskFail', { free: sizeText(d.disk.free), drive: d.disk.drive || '' });
      } else if (autoUpdating(d)) {
        text = t('banner.autoUpdate');
      } else if (d.updateRunning) {
        text = t('banner.update');
      } else if (maintenanceRunning()) {
        text = t('banner.maintenance');
      } else if (javaMissing()) {
        text = t('banner.javaSetup');
      } else if (isJava() && javaInfo() && javaInfo().installed && javaInfo().rulesOk === false) {
        // The Java server's firewall rules are missing: players on the local network cannot connect. Added with one Windows
        // permission prompt, so only from the panel on the server computer.
        text = t(state.local ? 'banner.javaFirewall' : 'banner.javaFirewallRemote');
        if (state.local) button = el('button', { class: 'button secondary small', onclick: addJavaFirewall }, t('banner.javaFirewallButton'));
      } else if (state.oldSession >= 2) {
        text = t('banner.oldSession');
        button = el('button', { class: 'button secondary small', onclick: fixPower }, t('banner.fixPower'));
      } else if (d.disk && d.disk.level === 'warn') {
        text = t('banner.diskWarn', { free: sizeText(d.disk.free), drive: d.disk.drive || '' });
      }
    }
    if (!text) {
      s.classList.add('hidden');
      s.textContent = '';
      s.dataset.signature = '';
      return;
    }
    const signature = (type || '') + text;
    if (s.dataset.signature === signature) return;
    s.dataset.signature = signature;
    s.className = 'banner' + (type === 'error' ? ' error' : '');
    s.textContent = '';
    s.append(el('p', null, text));
    if (button) s.append(button);
  }

  async function addJavaFirewall(e) {
    const b = e.currentTarget;
    b.disabled = true;
    b.textContent = t('banner.javaFirewallWaiting');
    try {
      await action('/api/java/firewall', {});
    } finally {
      $('banner').dataset.signature = '';
      statusTask.now();
    }
  }

  async function fixPower(e) {
    e.currentTarget.disabled = true;
    await action('/api/stop', {});
    state.oldSession = 0;
  }

  // Free space on the server's drive under the backup list (from GET /api/status).
  function renderDiskNote() {
    const p = $('backupDisk');
    const k = connected() && state.status ? state.status.disk : null;
    p.className = 'note' + (k && k.level === 'fail' ? ' error-text' : k && k.level === 'warn' ? ' warning-text' : '');
    p.classList.toggle('hidden', !k || k.free == null);
    p.textContent = k && k.free != null ? t('backup.diskFree', { free: sizeText(k.free), drive: k.drive || '' }) : '';
  }

  // ------------------------------------------------------------ Connection check ("Can't join?")

  // A read-only check of what can stop players from joining (GET /api/diagnostics; the items and their order come from the
  // panel, Diagnostics.cs). The computer runs it afresh; a phone gets the panel's latest result (kept for 20 seconds).
  // Texts: diag.<id> (title) and diag.<id>.<status>.
  const DIAG_LABEL = { ok: 'on', warn: 'warning', fail: 'fail', info: 'new' };

  async function runDiagnostics() {
    $('cardDiagnostics').classList.remove('hidden');
    if (state.diagLoading) return;
    state.diagLoading = true;
    state.diagError = false;
    renderDiagnostics();
    try {
      const y = await apiGet('/api/diagnostics' + (state.local ? '?refresh=1' : ''));
      if (y && y.done) state.diag = y;
      else state.diagError = true;
    } catch (e) {
      state.diagError = true;
    } finally {
      state.diagLoading = false;
      renderDiagnostics();
    }
  }

  function diagParams(x) {
    const p = Object.assign({}, x.params || {});
    if (x.id === 'disk') p.free = sizeText(p.free);
    if (x.id === 'ports' && x.status === 'fail' && !p.program) p.program = t('diag.unknownProgram');
    if (x.id === 'networkProfile' && !p.names) p.names = '—';
    if (x.id === 'geyserConfig') p.problem = geyserProblem(p.setting);
    return p;
  }

  // Network type and firewall rules: fixed together with one Windows permission prompt (server computer only). The panel works out
  // again what to change; the dialog only lists it.
  async function fixConnection() {
    const items = array(state.diag && state.diag.items);
    const network = items.find((x) => x.fix === 'network');
    const firewall = items.some((x) => x.fix === 'firewall');
    if (!state.local || (!network && !firewall) || state.diagFixing) return;
    const lines = [];
    if (network) lines.push(t('diag.fix.network', diagParams(network)));
    if (firewall) lines.push(t('diag.fix.firewall'));
    if (network) lines.push(t('diag.fixPublicWarning'));
    lines.push(t('diag.fixAsk'));
    if (!await ask(t('diag.fixTitle'), lines.join(' '), t('diag.fixYes'))) return;
    state.diagFixing = true;
    renderDiagnostics();
    try {
      const s = await action('/api/diagnostics/fix', { network: !!network, firewall });
      if (s.diagnostics && s.diagnostics.done) state.diag = s.diagnostics;
    } finally {
      state.diagFixing = false;
      $('banner').dataset.signature = '';
      renderDiagnostics();
    }
  }

  function showCard(card) {
    if (card && !card.classList.contains('hidden')) card.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  function renderDiagnostics() {
    if ($('cardDiagnostics').classList.contains('hidden')) return;
    const y = state.diag;
    const ul = $('diagList');
    const fixes = array(y && y.items).filter((x) => x.fix === 'network' || x.fix === 'firewall');
    const fixButton = $('btnDiagnosticsFix');
    $('diagFix').classList.toggle('hidden', !state.local || !fixes.length || state.diagLoading);
    $('diagFixRemote').classList.toggle('hidden', state.local !== false || !fixes.length);
    fixButton.disabled = state.diagFixing;
    fixButton.textContent = state.diagFixing ? t('diag.fixWaiting') : t('diag.fixButton');
    const signature = JSON.stringify([y, state.diagLoading, state.diagError]);
    if (ul.dataset.signature === signature) return;
    ul.dataset.signature = signature;
    const again = $('btnDiagnosticsAgain');
    again.disabled = state.diagLoading;
    again.textContent = state.diagLoading ? t('diag.checking') : t('diag.again');
    const time = y && y.checkedAt ? new Date(y.checkedAt) : null;
    $('diagTime').textContent = time && !isNaN(time) ? t('diag.checkedAt', { time: timeFormat.format(time) }) : '';
    const summary = $('diagSummary');
    const fail = !state.diagLoading && (state.diagError || (y && y.overall === 'fail'));
    summary.className = 'note top-note' + (fail ? ' error-text' : '');
    summary.textContent = state.diagLoading ? t('diag.checking') : state.diagError ? t('diag.error')
      : y ? t('diag.overall.' + (y.overall === 'fail' || y.overall === 'warn' ? y.overall : 'ok')) : '';
    ul.textContent = '';
    for (const x of array(y && y.items)) {
      const key = 'diag.' + x.id;
      const fix = x.fix === 'versionCard' ? $('cardVersion') : x.fix === 'geyserCard' ? $('cardGeyser') : null;
      ul.append(el('li', null,
        el('span', { class: 'label' + (DIAG_LABEL[x.status] ? ' ' + DIAG_LABEL[x.status] : '') }, t('diag.status.' + x.status)),
        el('div', { class: 'body' },
          el('div', { class: 'name' }, t(key)),
          el('div', { class: 'alt' }, t(key + '.' + x.status, diagParams(x))),
          fix ? el('button', { type: 'button', class: 'link', onclick: () => showCard(fix) }, t('diag.fix.' + x.fix)) : null)));
    }
  }

  // ------------------------------------------------------------ Server type (Bedrock / Java)

  // The page follows the server type the panel reports: Bedrock-only parts are hidden for the Java server and the other way
  // round (body.java, see panel.css). Form fields of the hidden type are disabled so they are not validated or sent.
  function applyEdition() {
    if (!state.status) return;
    const edition = isJava() ? 'java' : 'bedrock';
    if (state.edition === edition) return;
    const switched = state.edition !== null;
    state.edition = edition;
    const java = edition === 'java';
    document.body.classList.toggle('java', java);
    for (const form of [$('formSetting'), $('formWorld')]) {
      for (const g of form.querySelectorAll('[data-java] input, [data-java] select')) g.disabled = !java;
      for (const g of form.querySelectorAll('[data-bedrock] input, [data-bedrock] select')) g.disabled = java;
    }
    $('formSetting').elements.namedItem('view-distance').min = java ? '3' : '5';
    const input = $('inputAllowlist');
    input.dataset.i18nPlaceholder = java ? 'allowlist.inputPlaceholderJava' : 'allowlist.inputPlaceholder';
    input.setAttribute('placeholder', t(input.dataset.i18nPlaceholder));
    input.maxLength = java ? 16 : 32;
    if (switched) {
      // Everything read for the other server type is stale: it is read again (statusTask asks the tasks).
      state.settings = null;
      state.settingDirty = false;
      state.rules = null;
      state.worlds = null;
      state.backups = null;
      state.version = null;
      state.allowlist = null;
      for (const e of document.querySelectorAll('[data-signature]')) e.removeAttribute('data-signature');
      $('worldList').textContent = '';
      $('backupList').textContent = '';
    }
  }

  function renderEditionSwitch() {
    const box = $('editionSwitch');
    const d = connected() ? state.status : null;
    // An older panel that does not know the Java server reports no editions: the switch stays hidden.
    box.classList.toggle('hidden', !d || !d.editions);
    if (!d || !d.editions) return;
    const busy = state.busy.has('edition');
    for (const [b, edition] of [[$('btnEditionBedrock'), 'bedrock'], [$('btnEditionJava'), 'java']]) {
      const selected = (d.edition === 'java' ? 'java' : 'bedrock') === edition;
      b.setAttribute('aria-pressed', selected ? 'true' : 'false');
      b.disabled = busy || selected || !d.canSwitch;
      b.title = !selected && !d.canSwitch && d.switchBlock ? String(d.switchBlock) : '';
    }
  }

  async function switchEdition(edition) {
    if (state.busy.has('edition')) return;
    state.busy.add('edition');
    renderEditionSwitch();
    try {
      await action('/api/edition', { edition });
    } finally {
      state.busy.delete('edition');
      statusTask.now();
    }
  }

  // Java server setup card: shown for the Java server while it is not installed (and while its installation runs).
  function renderJavaSetup() {
    const card = $('cardJavaSetup');
    const d = connected() ? state.status : null;
    const g = state.version && state.version.edition === 'java' ? state.version.update : null;
    const installing = !!(g && g.running) || state.busy.has('javaSetup');
    card.classList.toggle('hidden', !javaMissing());
    if (!javaMissing()) return;
    const eula = $('javaEula');
    const button = $('btnJavaInstall');
    eula.disabled = installing;
    $('javaMemory').disabled = installing;
    button.disabled = installing || !serverOff() || !d;
    button.textContent = installing ? t('javaSetup.installing') : t('javaSetup.install');
    button.title = d && !serverOff() && !installing ? t('javaSetup.stopFirst') : '';
    const progress = $('javaSetupProgress');
    progress.classList.toggle('hidden', !(g && g.running));
    if (g && g.running) {
      const percent = g.Percent == null ? null : Math.max(0, Math.min(100, Number(g.Percent)));
      $('javaSetupStage').textContent = g.Stage || t('javaSetup.installing');
      $('javaSetupPercent').textContent = percent == null ? '' : '%' + Math.round(percent);
      const bar = $('javaSetupBar');
      if (percent == null) bar.removeAttribute('value');
      else bar.value = percent;
    }
    writeResult($('javaSetupResult'), g && !g.running && g.Status === 'running' ? t('javaSetup.interrupted')
      : g && g.Status === 'error' && near(g.End, 72) ? t('javaSetup.failed', { message: g.Message || t('version.unknownError') })
      : null);
  }

  // Bedrock players on the Java server (Geyser + Floodgate): shown for an installed Java server. The switch changes it only while
  // the server is stopped and only on the computer; turning on runs java-update.ps1 -Geyser (its progress is in update.json, Kind geyser).
  function renderGeyser() {
    const card = $('cardGeyser');
    const j = javaInfo();
    const g = geyserInfo();
    const show = isJava() && !!j && !!j.installed && !!g;
    card.classList.toggle('hidden', !show);
    if (!show) return;
    const u = state.version && state.version.edition === 'java' && state.version.update && state.version.update.Kind === 'geyser' ? state.version.update : null;
    const installing = !!(u && u.running) || state.busy.has('geyser');
    const off = serverOff();
    const key = $('geyserEnabled');
    key.checked = state.busy.has('geyser') ? key.checked : !!g.enabled;
    key.disabled = !state.local || installing || !off || updateRunning();
    key.title = state.local && !off && !installing ? t('geyser.stopFirst') : '';
    const status = [g.enabled ? t('geyser.on') : t('geyser.off')];
    if (g.version) status.push(String(g.version));
    $('geyserStatus').textContent = ' · ' + status.join(' · ');
    $('geyserButtons').classList.toggle('hidden', !g.enabled);
    const update = $('btnGeyserUpdate');
    update.disabled = installing || !off || updateRunning();
    update.textContent = installing ? t('geyser.installing') : t('geyser.update');
    const progress = $('geyserProgress');
    progress.classList.toggle('hidden', !(u && u.running));
    if (u && u.running) {
      const percent = u.Percent == null ? null : Math.max(0, Math.min(100, Number(u.Percent)));
      $('geyserStage').textContent = u.Stage || t('geyser.installing');
      $('geyserPercent').textContent = percent == null ? '' : '%' + Math.round(percent);
      const bar = $('geyserBar');
      if (percent == null) bar.removeAttribute('value');
      else bar.value = percent;
    }
    const result = $('geyserResult');
    const failed = u && !u.running && (u.Status === 'running' || (u.Status === 'error' && near(u.End, 72)));
    const done = u && !u.running && u.Status === 'done' && near(u.End, 72) && u.Message;
    result.className = 'message' + (failed ? ' error' : ' done');
    writeResult(result, u && !u.running && u.Status === 'running' ? t('geyser.interrupted')
      : failed ? t('geyser.failed', { message: u.Message || t('version.unknownError') })
      : done ? String(u.Message)
      : g.enabled && !g.installed ? t('geyser.missing')
      : g.enabled && !g.prefix ? t('geyser.badPrefix')
      : null);
    const ip = connected() ? addressOrder(array(state.status.ip))[0] : null;
    writeResult($('geyserJoin'), !g.enabled ? null
      : ip ? t('geyser.join', { ip, port: g.port || 19132 }) : t('geyser.joinNoNetwork', { port: g.port || 19132 }));
    $('geyserTrust').classList.toggle('hidden', !g.enabled);
    // Settings in Geyser's config.yml that can stop phones from joining (read by the panel, never changed).
    const warnings = g.enabled ? array(g.warnings).filter((w) => typeof w === 'string') : [];
    const list = $('geyserWarnings');
    list.classList.toggle('hidden', !warnings.length);
    list.textContent = '';
    for (const w of warnings) list.append(el('li', null, t('geyser.configWarning', { problem: geyserProblem(w) })));
    if (warnings.length) list.append(el('li', null, t('geyser.configFile')));
  }

  const GEYSER_PROBLEMS = ['transport', 'address', 'port', 'nxs'];
  const geyserProblem = (w) => (GEYSER_PROBLEMS.includes(w) ? t('geyser.problem.' + w) : String(w));

  async function setGeyser(on) {
    if (state.busy.has('geyser') || !state.local) return;
    if (!on) {
      const yes = await ask(t('geyser.turnOffQuestion'), t('geyser.turnOffText'), t('geyser.turnOff'), true);
      if (!yes) {
        renderGeyser();
        return;
      }
    }
    state.busy.add('geyser');
    renderGeyser();
    try {
      await action('/api/java/geyser', { on });
    } finally {
      state.busy.delete('geyser');
      versionTask.now();
      statusTask.now();
    }
  }

  // ------------------------------------------------------------ Players

  const onlineRows = new Map();

  function createOnlineRow(name) {
    const s = { operator: false, pendingPermission: null };
    s.duration = el('span');
    s.position = el('div', { class: 'position' });
    s.badge = el('span', { class: 'label operator hidden', title: t('player.operatorBadgeTitle') }, t('player.operatorBadge'));
    s.bedrock = el('span', { class: 'label bedrock hidden', title: t('player.bedrockBadgeTitle') }, t('player.bedrockBadge'));
    s.at = el('button', {
      class: 'button secondary small',
      title: t('player.removeTitle', { name }),
      'aria-label': t('player.removeTitle', { name }),
      onclick: () => kickPlayer(name)
    }, t('player.remove'));
    const k = (text, fn, title) => el('button', { type: 'button', class: 'button secondary small', title: title, onclick: fn }, text);
    s.target = el('select', { class: 'small-choice', 'aria-label': t('player.targetLabel', { name }) });
    s.go = k(t('player.teleportTo'), () => teleport(name, s.target.value), t('player.teleportToTitle', { name }));
    s.permission = k(t('player.makeOperator'), () => changePermission(name, s));
    s.operation = el('fieldset', { class: 'operation-inner' },
      el('div', { class: 'button-line' }, el('span', { class: 'operation-label' }, t('player.teleport')), s.target, s.go,
        k(t('player.summonEveryone'), () => summonEveryone(name), t('player.summonEveryoneTitle', { name }))),
      el('div', { class: 'button-line' }, el('span', { class: 'operation-label' }, t('player.gameMode')),
        ['survival', 'creative', 'adventure'].map((m) => k(modeName(m), () => changeMode(name, m)))),
      el('div', { class: 'button-line' }, el('span', { class: 'operation-label' }, t('player.health')),
        k(t('player.heal'), () => heal(name), t('player.healTitle'))),
      el('div', { class: 'button-line' }, el('span', { class: 'operation-label' }, t('player.permission')), s.permission));
    s.detail = el('details', { class: 'operation' }, el('summary', null, t('player.actions')), s.operation);
    s.view3d = el('button', {
      type: 'button',
      class: 'button secondary small view3d hidden',
      title: t('player.view3dTitle', { name }),
      'aria-label': t('player.view3dTitle', { name }),
      onclick: () => open3d(onlinePlayer(name))
    }, t('player.view3d'));
    s.li = el('li', null,
      avatar(name, false),
      el('div', { class: 'body' }, el('div', { class: 'name' }, name, ' ', s.badge, ' ', s.bedrock), el('div', { class: 'alt' }, s.duration), el('div', { class: 'position-line' }, s.position, s.view3d),
        s.detail),
      s.at);
    return s;
  }

  // Operator badge and permission button. The server writes op/deop to permissions.json within a few seconds;
  // meanwhile (up to 10 s) the requested state is shown so the button does not jump back.
  function showPermission(s, o) {
    let operator = !!o.operator;
    const b = s.pendingPermission;
    if (b) {
      if (b.value === operator || Date.now() > b.last) s.pendingPermission = null;
      else operator = b.value;
    }
    s.operator = operator;
    s.badge.classList.toggle('hidden', !operator);
    const busy = state.busy.has('permission:' + o.name);
    s.permission.disabled = busy;
    s.permission.textContent = busy ? t('common.sending') : operator ? t('player.removeOperator') : t('player.makeOperator');
    s.permission.title = operator ? t('player.revokeOperator', { name: o.name }) : t('player.grantOperator', { name: o.name });
  }

  async function changePermission(name, s) {
    if (!safeName(name)) return;
    const build = !s.operator;
    if (build) {
      const done = await ask(t('player.operatorQuestion', { name }), t('player.operatorQuestionText'), t('player.makeOperator'));
      if (!done) return;
    }
    const key = 'permission:' + name;
    state.busy.add(key);
    renderOnline();
    try {
      const r = await action('/api/operator', { name, operator: build });
      if (r.done) s.pendingPermission = { value: build, last: Date.now() + 10000 };
    } finally {
      state.busy.delete(key);
      renderOnline();
    }
  }

  // The teleport list holds the online players other than the player themselves.
  function updateTargets(s, name, names) {
    const others = names.filter((x) => x !== name);
    const signature = others.join('\n');
    if (s.target.dataset.signature === signature) return;
    s.target.dataset.signature = signature;
    const selected = s.target.value;
    s.target.textContent = '';
    for (const x of others) s.target.append(el('option', { value: x }, x));
    if (!others.length) s.target.append(el('option', { value: '' }, t('player.noOthers')));
    else if (others.includes(selected)) s.target.value = selected;
    s.target.disabled = !others.length;
    s.go.disabled = !others.length;
  }

  // A player name in a command: quoted for the Bedrock server; the Java server takes usernames without quotes.
  const commandName = (name) => (isJava() ? name : '"' + name + '"');
  const commandNameOk = (name) => safeName(name) && (!isJava() || javaNameOk(name));

  async function teleport(name, target) {
    if (!commandNameOk(name) || !commandNameOk(target)) return;
    await sendCommand('tp ' + commandName(name) + ' ' + commandName(target), t('player.teleported', { name, target }));
  }

  async function summonEveryone(name) {
    if (!commandNameOk(name)) return;
    const done = await ask(t('player.everyoneQuestion', { name }), t('player.everyoneQuestionText', { name }), t('player.teleport'));
    if (done) await sendCommand('tp @a ' + commandName(name), t('player.everyoneTeleported', { name }));
  }

  async function changeMode(name, mode) {
    if (!commandNameOk(name)) return;
    await sendCommand('gamemode ' + mode + ' ' + commandName(name), t('player.inMode', { name, mode: modeName(mode) }));
  }

  async function heal(name) {
    if (!commandNameOk(name)) return;
    const commands = isJava()
      ? ['effect give ' + name + ' minecraft:instant_health 1 4 true', 'effect give ' + name + ' minecraft:saturation 1 10 true']
      : ['effect "' + name + '" instant_health 1 4 true', 'effect "' + name + '" saturation 1 10 true'];
    await sendCommand(commands, t('player.healed', { name }));
  }

  function writePosition(container, k) {
    const hasPosition = !!k && k.x != null && k.y != null && k.z != null;
    const signature = hasPosition ? [k.dimension, Math.floor(k.x), Math.floor(k.y), Math.floor(k.z)].join(',') : '-';
    if (container.dataset.signature === signature) return;
    container.dataset.signature = signature;
    container.textContent = '';
    if (!hasPosition) {
      container.append(el('span', { class: 'alt' }, t('player.positionWaiting')));
      return;
    }
    const b = Number(k.dimension) || 0;
    container.append(
      el('span', { class: 'label size' + (b >= 0 && b <= 2 ? b : 0) }, b >= 0 && b <= 2 ? t('dimension.' + b) : t('dimension.other', { n: b })),
      el('span', { class: 'mono', title: t('player.positionTitle') },
        'X ' + Math.floor(k.x) + ' · Y ' + Math.floor(k.y) + ' · Z ' + Math.floor(k.z)));
  }

  function renderOnline() {
    const ul = $('onlineList');
    const d = connected() ? state.status : null;
    const list = d ? array(d.players).filter((o) => o && o.name) : [];
    const names = new Set(list.map((o) => o.name));
    for (const [name, s] of onlineRows) {
      if (!names.has(name)) {
        s.li.remove();
        onlineRows.delete(name);
      }
    }
    list.forEach((o, i) => {
      let s = onlineRows.get(o.name);
      if (!s) {
        s = createOnlineRow(o.name);
        onlineRows.set(o.name, s);
      }
      const g = date(o.login);
      s.duration.textContent = g ? t('player.onlineFor', { duration: duration((Date.now() - g.getTime()) / 60000) }) : t('player.connectedShort');
      writePosition(s.position, o.position);
      // 3D exists for the Overworld only (open3d switches the map to it).
      s.view3d.classList.toggle('hidden', !(mapOn() && map.gl && o.position && Number(o.position.dimension) === 0 && o.position.x != null));
      showPermission(s, o);
      s.bedrock.classList.toggle('hidden', !(isJava() && o.bedrock));
      s.at.disabled = d.status !== 'running';
      s.operation.disabled = d.status !== 'running';
      updateTargets(s, o.name, list.map((x) => x.name));
      const nextNode = ul.children[i];
      if (nextNode !== s.li) ul.insertBefore(s.li, nextNode || null);
    });
    let empty = ul.querySelector('.empty');
    if (list.length) {
      if (empty) empty.remove();
    } else {
      const text = !d ? t('common.connectionWaiting')
        : d.status === 'running' ? t('player.emptyNobody')
        : d.status === 'starting' || d.status === 'restarting' ? t('player.emptyStarting')
        : d.status === 'stopping' ? t('player.emptyStopping')
        : t('player.emptyOff');
      if (!empty) {
        empty = el('li', { class: 'empty' });
        ul.append(empty);
      }
      empty.textContent = text;
    }
    $('playerCounter').textContent = d && d.status === 'running' ? t('player.counter', { n: list.length, max: d.maxPlayers || '?' }) : '';
  }

  function renderHistory() {
    const ul = $('historyList');
    const online = new Set(connected() ? array(state.status.players).map((o) => o.name) : []);
    const lines = array(state.history)
      .filter((o) => o && o.name && !o.online && !online.has(o.name))
      .sort((a, b) => String(b.lastLeave || b.lastJoin || '').localeCompare(String(a.lastLeave || a.lastJoin || '')))
      .map((o) => ({ name: o.name, bedrock: isJava() && !!o.bedrock, last: relative(o.lastLeave || o.lastJoin), total: duration(o.totalMinutes), session: Number(o.session) || 0 }));
    const signature = JSON.stringify([lines, state.history.length]);
    if (ul.dataset.signature === signature) return;
    ul.dataset.signature = signature;
    ul.textContent = '';
    for (const o of lines) {
      ul.append(el('li', null,
        avatar(o.name, true),
        el('div', { class: 'body' }, el('div', { class: 'name' }, o.name,
          o.bedrock ? [' ', el('span', { class: 'label bedrock', title: t('player.bedrockBadgeTitle') }, t('player.bedrockBadge'))] : null),
          el('div', { class: 'alt' }, t('player.lastSeen', { time: o.last }))),
        el('div', { class: 'stat' }, t('player.total'), el('b', null, o.total), el('br'), t('player.timesJoined', { n: o.session }))));
    }
    if (!lines.length) {
      ul.append(el('li', { class: 'empty' }, state.history.length ? t('player.everyoneConnected') : t('player.nobodyYet')));
    }
  }

  // 3D at a point of the Overworld: the map is centred on the player (followed while chosen) or stays at its centre, and
  // zoomed in until the renderer draws it in 3D.
  function onlinePlayer(name) {
    const d = connected() ? state.status : null;
    return (d ? array(d.players) : []).find((o) => o && o.name === name) || null;
  }

  function open3d(p) {
    if (!map.gl) return;
    if (map.dim !== 0) mapSetDim(0);
    if (p && p.position) {
      const select = $('mapPlayer');
      if ([...select.options].some((x) => x.value === p.name)) select.value = p.name;
      map.cx = Number(p.position.x);
      map.cz = Number(p.position.z);
    }
    map.gl.zoomTo3d();
    $('cardMap').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
    mapDraw();
  }

  async function kickPlayer(name) {
    const done = await ask(t('player.kickQuestion', { name }), t('player.kickQuestionText'), t('player.remove'), true);
    if (done) await action('/api/kick', { name });
  }

  // ------------------------------------------------------------ Game rules

  function renderRule() {
    const ul = $('ruleList');
    const ready = serverReady();
    const k = ready ? state.rules : null;
    $('btnRefreshRules').disabled = !ready || state.ruleLoading;
    const signature = JSON.stringify([ready, k, state.ruleLoading]);
    if (ul.dataset.signature === signature) return;
    ul.dataset.signature = signature;
    ul.textContent = '';
    if (!ready) {
      ul.append(el('li', { class: 'empty' }, t('rule.whileRunning')));
      return;
    }
    if (!k) {
      ul.append(el('li', { class: 'empty' }, state.ruleLoading ? t('rule.reading') : t('rule.unreadable')));
      return;
    }
    for (const rule of isJava() ? JAVA_RULES : RULES) {
      // The name the server reported (the Java server may report the 26.x name).
      const key = rule.name in k ? rule.name : isJava() && rule.alt && rule.alt in k ? rule.alt : null;
      if (!key) continue;
      const r = isJava() ? javaRuleFor(rule, key) : rule;
      const box = el('input', { type: 'checkbox' });
      box.checked = r.isOn ? r.isOn(k[key]) : k[key] === 'true';
      box.addEventListener('change', () => changeRule(r, box, key));
      ul.append(el('li', null, el('label', { class: 'rule', title: 'gamerule ' + key }, box, el('span', null, ruleText(r)))));
    }
    if (!ul.childElementCount) ul.append(el('li', { class: 'empty' }, t('rule.notReported')));
  }

  async function loadRules(manual) {
    if (!serverReady() || state.ruleLoading) return;
    state.ruleLoading = true;
    renderRule();
    try {
      const s = await apiPost('/api/gamerules', {});
      if (s.done && s.rules) state.rules = s.rules;
      else if (manual) report(s.message || t('rule.unreadableNotification'), true);
    } catch (e) {
      if (manual) report(t('rule.unreadableNotification'), true);
    } finally {
      state.ruleLoading = false;
      renderRule();
      setTimeout(() => logTask.now(), 400);
    }
  }

  async function changeRule(r, box, key) {
    const on = box.checked;
    const value = on ? (r.on || 'true') : (r.off || 'false');
    box.disabled = true;
    const done = await sendCommand('gamerule ' + key + ' ' + value,
      t('rule.changed', { text: ruleText(r), status: on ? t('common.onLower') : t('common.offLower') }));
    box.disabled = false;
    if (done && state.rules) {
      state.rules[key] = value;
      renderRule();
    } else {
      box.checked = !on;
    }
  }

  // ------------------------------------------------------------ Server settings

  function renderSetting(forced) {
    const a = state.settings && state.settings.values;
    for (const b of $('quickDifficulty').querySelectorAll('button')) {
      b.classList.toggle('selected', !!a && a.difficulty === b.dataset.difficulty);
    }
    // Newer Paper versions have no pvp key in server.properties: the row is shown only if the server reported it.
    $('rowPvp').classList.toggle('hidden', !(a && 'pvp' in a));
    if (!a || (state.settingDirty && !forced)) return;
    const f = $('formSetting');
    for (const name of settingFields()) {
      const g = f.elements.namedItem(name);
      if (!g) continue;
      const v = a[name] == null ? '' : String(a[name]);
      if (g.type === 'checkbox') g.checked = v === 'true';
      else g.value = v;
    }
    state.settingDirty = false;
    settingButtons();
  }

  function settingButtons() {
    const busy = state.busy.has('setting');
    $('btnSettingsSave').disabled = !state.settingDirty || busy || !connected() || updateRunning() || maintenanceRunning();
    $('btnSettingsRevert').disabled = !state.settingDirty || busy;
    $('btnSettingsSave').textContent = busy ? t('common.saving') : t('common.save');
  }

  async function saveSetting(values, silent) {
    state.busy.add('setting');
    settingButtons();
    try {
      return await action('/api/settings', { values }, silent);
    } finally {
      state.busy.delete('setting');
      settingButtons();
      settingTask.now();
      worldTask.now();
      setTimeout(() => logTask.now(), 400);
    }
  }

  // ------------------------------------------------------------ Management (auto shutdown, welcome message)

  // Does the panel know this setting (new version)? In an older panel the language and power plan rows stay hidden.
  const settingExists = (a, name) => !!a && Object.prototype.hasOwnProperty.call(a, name);

  function renderManagement(forced) {
    const a = state.management && state.management.values;
    const powerExists = settingExists(a, 'ChangePowerPlan');
    $('rowLanguage').classList.toggle('hidden', !settingExists(a, 'Language'));
    $('rowPower').classList.toggle('hidden', !powerExists);
    $('notePower').classList.toggle('hidden', !powerExists);
    const minimapExists = settingExists(a, 'minimapEnabled');
    for (const id of ['rowMinimap', 'rowMinimapInterval', 'noteMinimap']) $(id).classList.toggle('hidden', !minimapExists);
    const packExists = settingExists(a, 'world3dPackPath');
    for (const id of ['rowWorld3dPack', 'noteWorld3dPack']) $(id).classList.toggle('hidden', !packExists);
    // The language choice is separate from the form and saved as soon as it is picked (selectLanguage event); left alone while saving.
    if (settingExists(a, 'Language') && !state.busy.has('language')) $('selectLanguage').value = a.Language === 'en' ? 'en' : 'tr';
    if (a && (!state.managementDirty || forced)) {
      const f = $('formManagement').elements;
      if (a.autoShutdownMinutes != null) {
        const choice = f.namedItem('autoShutdownMinutes');
        const mins = String(a.autoShutdownMinutes);
        // A duration not in the list (hand-edited file) is shown correctly too (data-duration: its text is rewritten when the language changes).
        if (!Array.from(choice.options).some((o) => o.value === mins)) choice.append(el('option', { value: mins, 'data-duration': true }, duration(Number(mins))));
        choice.value = mins;
      }
      if (powerExists) f.namedItem('ChangePowerPlan').checked = a.ChangePowerPlan === true;
      f.namedItem('scheduledStopEnabled').checked = a.scheduledStopEnabled === true;
      if (a.scheduledStopTime) f.namedItem('scheduledStopTime').value = String(a.scheduledStopTime);
      state.backupFolders = backupFoldersOf(a);
      renderBackupFolders();
      f.namedItem('updateCheckEnabled').checked = a.updateCheckEnabled !== false;
      f.namedItem('autoUpdateEnabled').checked = a.autoUpdateEnabled === true;
      f.namedItem('autoUpdateRestartEnabled').checked = a.autoUpdateRestartEnabled === true;
      f.namedItem('autoUpdateRestartMinutes').value = String(a.autoUpdateRestartMinutes || 10);
      f.namedItem('playerStatsEnabled').checked = a.playerStatsEnabled !== false;
    f.namedItem('crashRestartEnabled').checked = a.crashRestartEnabled === true;
      if (settingExists(a, 'positionSampleMs')) f.namedItem('positionSampleMs').value = String(a.positionSampleMs || 1000);
      f.namedItem('runningBackupHours').value = String(typeof a.runningBackupHours === 'number' ? a.runningBackupHours : 0);
      if (minimapExists) {
        f.namedItem('minimapEnabled').checked = a.minimapEnabled === true;
        f.namedItem('minimapIntervalMinutes').value = String(a.minimapIntervalMinutes || 15);
      }
      if (packExists) f.namedItem('world3dPackPath').value = a.world3dPackPath == null ? '' : String(a.world3dPackPath);
      if (settingExists(a, 'javaMemoryMB') && a.javaMemoryMB != null) f.namedItem('javaMemoryMB').value = String(a.javaMemoryMB);
      f.namedItem('welcomeEnabled').checked = !!a.welcomeEnabled;
      f.namedItem('welcomeText').value = a.welcomeText == null ? '' : String(a.welcomeText);
      state.managementDirty = false;
    }
    scheduledStopRow();
    minimapRow();
    autoUpdateRow();
    sampleRow();
    managementButtons();
    renderAppUpdate();
    renderAppUpdateResult();
  }

  // New app release notice (GET /api/management appUpdate; null while the check is off or nothing newer is known). Only this
  // repository's release pages are linked; dismissing hides the notice for that release (a later release shows it again).
  const RELEASE_PAGE = /^https:\/\/github\.com\/YusufTahirOrhan\/minecraft-server-panel\/releases\/tag\/[A-Za-z0-9._-]{1,64}$/;
  const DISMISSED_RELEASE = 'serverPanelDismissedRelease';
  function dismissedRelease() {
    try { return localStorage.getItem(DISMISSED_RELEASE); } catch (e) { return null; }
  }
  function renderAppUpdate() {
    const u = state.management && state.management.appUpdate;
    const show = !!u && typeof u.url === 'string' && RELEASE_PAGE.test(u.url) && typeof u.tag === 'string' && dismissedRelease() !== u.tag;
    const box = $('appUpdateNotice');
    box.classList.toggle('hidden', !show);
    if (!show) return;
    $('appUpdateText').textContent = t('appUpdate.text', { name: String(u.name || u.tag), current: String(u.current || '') });
    $('appUpdateLink').href = u.url;
    renderAppUpdateInstall();
  }

  // "Update now" (server computer only): the panel downloads, verifies and installs the release of the notice; app-update.ps1
  // closes the panel and starts it again. Meanwhile an overlay is shown; the page reloads when /api/ping answers with another
  // version, or answers again after the panel was gone (the update failed and the previous version is back).
  function renderAppUpdateInstall() {
    const b = $('btnAppUpdateInstall');
    const busy = state.busy.has('appUpdate');
    const off = serverOff();
    b.disabled = busy || !!state.appUpdating || !state.local || !off || updateRunning() || state.busy.has('transfer');
    b.textContent = t(busy ? 'appUpdate.installing' : 'appUpdate.install');
    b.title = !busy && !off ? t('appUpdate.stopFirst') : '';
  }
  $('btnAppUpdateInstall').addEventListener('click', async () => {
    const u = state.management && state.management.appUpdate;
    if (!u || typeof u.tag !== 'string' || state.busy.has('appUpdate')) return;
    if (!(await ask(t('appUpdate.askTitle'), t('appUpdate.askText', { tag: u.tag }), t('appUpdate.askYes')))) return;
    state.busy.add('appUpdate');
    renderAppUpdateInstall();
    let s = null;
    try {
      s = await apiPost('/api/app-update/install', { tag: u.tag });
    } catch (e) {
      if (!e.loginRequired) report(t('common.requestError'), true);
    } finally {
      state.busy.delete('appUpdate');
      renderAppUpdateInstall();
    }
    if (!s) return;
    if (!s.done) { report(s.message, true); return; }
    waitForAppUpdate(String(u.current || ''));
  });
  function waitForAppUpdate(from) {
    state.appUpdating = { from, gone: false, started: Date.now() };
    $('overlay').classList.add('hidden');
    $('appUpdateOverlay').classList.remove('hidden');
    const poll = async () => {
      let version = null;
      try {
        const r = await fetch('/api/ping', { cache: 'no-store' });
        const d = r.ok ? await r.json() : null;
        const m = d && typeof d.message === 'string' ? /^panel (\S+)$/.exec(d.message) : null;
        version = m ? m[1] : null;
      } catch (e) { /* the panel is closed while it updates */ }
      if (version === null) state.appUpdating.gone = true;
      else if (version !== from || state.appUpdating.gone) { location.reload(); return; }
      if (Date.now() - state.appUpdating.started > 5 * 60000) $('appUpdateSlow').classList.remove('hidden');
      setTimeout(poll, 2000);
    };
    setTimeout(poll, 2000);
  }

  // The last panel update's result (GET /api/management appUpdateResult), shown once per result on this browser.
  const SEEN_APP_UPDATE_RESULT = 'serverPanelSeenAppUpdateResult';
  function renderAppUpdateResult() {
    const r = state.management && state.management.appUpdateResult;
    let seen = null;
    try { seen = localStorage.getItem(SEEN_APP_UPDATE_RESULT); } catch (e) { /* not stored */ }
    const show = !!r && typeof r.time === 'string' && r.time !== '' && seen !== r.time;
    const box = $('appUpdateResult');
    box.classList.toggle('hidden', !show);
    if (!show) return;
    box.classList.toggle('error', !r.ok);
    box.classList.toggle('info', !!r.ok);
    $('appUpdateResultText').textContent = r.ok
      ? t('appUpdate.resultOk', { to: String(r.to || '') })
      : t('appUpdate.resultFailed', { from: String(r.from || ''), reason: String(r.reason || ''), log: String(r.log || '') });
  }
  $('btnAppUpdateResultDismiss').addEventListener('click', () => {
    const r = state.management && state.management.appUpdateResult;
    if (r && typeof r.time === 'string') {
      try { localStorage.setItem(SEEN_APP_UPDATE_RESULT, r.time); } catch (e) { /* hidden until the page is reloaded */ }
    }
    $('appUpdateResult').classList.add('hidden');
  });
  $('btnAppUpdateDismiss').addEventListener('click', () => {
    const u = state.management && state.management.appUpdate;
    if (u && typeof u.tag === 'string') {
      try { localStorage.setItem(DISMISSED_RELEASE, u.tag); } catch (e) { /* not stored: hidden until the page is reloaded */ }
    }
    $('appUpdateNotice').classList.add('hidden');
  });
  $('appUpdateLink').addEventListener('click', (e) => {
    // The address is checked again right before it is opened.
    if (!RELEASE_PAGE.test(e.currentTarget.href)) e.preventDefault();
  });

  // The time can only be changed while the scheduled stop is on.
  function scheduledStopRow() {
    const f = $('formManagement').elements;
    f.namedItem('scheduledStopTime').disabled = !f.namedItem('scheduledStopEnabled').checked;
  }

  // The map refresh interval can only be changed while the map is on.
  function minimapRow() {
    const f = $('formManagement').elements;
    f.namedItem('minimapIntervalMinutes').disabled = !f.namedItem('minimapEnabled').checked;
  }

  // Position sampling interval: the load warning below SAMPLE_WARN_MS. Measured with a Bedrock server copy and 3 players on a
  // 4-core laptop CPU, the server manager used about 2 % of one core idle, 7 % at 2 s, 13 % at 1 s, 16 % at 0.5 s, 31 % at
  // 0.25 s and 35-49 % at 0.1 s (the server itself 3-5 % throughout), so the two shortest intervals get the warning.
  const SAMPLE_WARN_MS = 500;
  function sampleRow() {
    const v = Number(formManagement.elements.namedItem('positionSampleMs').value);
    notePositionSampleLoad.classList.toggle('hidden', !(v > 0 && v < SAMPLE_WARN_MS));
  }

  // The idle restart needs automatic updates; its wait time needs the idle restart.
  function autoUpdateRow() {
    const f = $('formManagement').elements;
    const restart = f.namedItem('autoUpdateRestartEnabled');
    restart.disabled = !f.namedItem('autoUpdateEnabled').checked;
    f.namedItem('autoUpdateRestartMinutes').disabled = restart.disabled || !restart.checked;
  }

  function managementButtons() {
    const busy = state.busy.has('management');
    const save = $('btnManagementSave');
    save.disabled = !state.managementDirty || busy || !connected() || !(state.management && state.management.values);
    save.textContent = busy ? t('common.saving') : t('common.save');
    $('btnManagementRevert').disabled = !state.managementDirty || busy;
    writeManagementSummary();
  }

  // Saved values are shown in the summary even while the section is collapsed.
  function writeManagementSummary() {
    const a = state.management && state.management.values;
    const part = [];
    if (a) {
      const mins = Number(a.autoShutdownMinutes) || 0;
      if (mins > 0) {
        const option = Array.from($('formManagement').elements.namedItem('autoShutdownMinutes').options)
          .find((o) => o.value === String(mins));
        part.push(t('management.summaryShutsDown', { duration: option ? option.textContent : duration(mins) }));
      } else {
        part.push(t('management.summaryAutoOff'));
      }
      if (a.scheduledStopEnabled === true && a.scheduledStopTime) part.push(t('management.summaryScheduledStop', { time: String(a.scheduledStopTime) }));
      if (backupFoldersOf(a).length) part.push(t('management.summarySecondBackup', { n: backupFoldersOf(a).length }));
      if (a.minimapEnabled === true) part.push(t('management.summaryMinimap'));
      part.push(t('management.summaryWelcome', { status: a.welcomeEnabled ? t('common.onLower') : t('common.offLower') }));
    }
    const summary = $('managementSummary');
    const signature = JSON.stringify([part, state.managementDirty]);
    if (summary.dataset.signature === signature) return;
    summary.dataset.signature = signature;
    summary.textContent = part.length ? '· ' + part.join(' · ') : '';
    if (state.managementDirty) summary.append(' ', el('span', { class: 'warning-text' }, t('management.notSaved')));
  }

  // ------------------------------------------------------------ Allowlist

  // Xbox player name (gamertag): English letters, digits and single spaces; the panel applies the same rule.
  const PLAYER_NAME = /^[A-Za-z0-9]+( [A-Za-z0-9]+)*$/;

  function renderAllowlist() {
    const trace = state.allowlist;
    const d = connected() ? state.status : null;
    const busy = state.busy.has('allowlist');
    const maintenance = maintenanceRunning();
    const internet = !!(d && d.internet && d.internet.on);
    // If the panel could not read allowlist.json (corrupt or open in another program) the list counts as unknown, not empty;
    // the "known players" sent then are meaningless since they were computed against an empty list.
    const unreadable = !!(trace && trace.error);
    const list = trace && !unreadable ? array(trace.list).filter((x) => x && x.name) : [];
    const knownPlayers = trace && !unreadable ? array(trace.known).filter((x) => x && x.name) : [];
    const on = trace ? !!trace.on : !!(d && d.allowlistEnabled);

    // While an operation runs the switch stays where the user left it; the real state is written when it ends.
    const key = $('allowlistEnabled');
    if (!busy) key.checked = on;
    key.disabled = !d || !trace || busy || maintenance || (on && internet);
    key.title = on && internet ? t('allowlist.internetWhileOn')
      : maintenance ? t('allowlist.inMaintenance') : '';
    const status = $('allowlistStatus');
    status.textContent = !trace ? ''
      : unreadable ? t(on ? 'allowlist.statusOnBut' : 'allowlist.statusOffError', { error: String(trace.error) })
      : !on ? t('allowlist.statusOff')
      : list.length ? t('allowlist.statusOn', { n: list.length })
      : t('allowlist.statusEmpty');
    status.classList.toggle('error-text', !!trace && (unreadable || (on && !list.length)));
    $('allowlistCounter').textContent = trace && !unreadable ? t('allowlist.counter', { n: list.length }) : '';
    $('allowlistOnlineMode').classList.toggle('hidden', !(isJava() && trace && trace.onlineMode === false));
    writeResult($('allowlistGeyser'), isJava() && bedrockPrefix() ? t('allowlist.noteGeyser', { prefix: bedrockPrefix() }) : null);
    renderCondition();   // Allowlist condition on the internet join card

    const locked = !d || !trace || busy || unreadable;
    $('inputAllowlist').disabled = !d || !trace || unreadable;
    $('formAllowlist').querySelector('button').disabled = locked;
    $('btnAddAll').disabled = locked || !knownPlayers.length;
    $('allowlistKnownBox').classList.toggle('hidden', !knownPlayers.length);

    // Rows are redrawn only when the list changes; while an operation runs the buttons are disabled in place (focus is not lost).
    const ul = $('allowlistList');
    const chips = $('knownList');
    const signature = JSON.stringify([list, knownPlayers, !!trace, !!d, state.allowlistError, unreadable]);
    if (ul.dataset.signature !== signature) {
      ul.dataset.signature = signature;
      renderKeepingFocus([ul, chips], () => {
        ul.textContent = '';
        for (const x of list) {
          ul.append(el('li', null,
            el('span', { class: 'name' }, x.name),
            el('button', {
              type: 'button',
              class: 'button secondary small',
              disabled: locked,
              title: t('allowlist.removeTitle', { name: x.name }),
              'aria-label': t('allowlist.removeTitle', { name: x.name }),
              'data-key': x.name,
              onclick: () => deleteAllowlist(x.name)
            }, t('allowlist.remove'))));
        }
        if (!list.length) {
          ul.append(el('li', { class: 'empty' }, trace ? (unreadable ? t('allowlist.unreadable') : t('allowlist.empty'))
            : !d ? t('common.connectionWaiting')
            : state.allowlistError ? t('allowlist.unreadable') : t('common.reading')));
        }
        chips.textContent = '';
        for (const x of knownPlayers) {
          chips.append(el('button', {
            type: 'button',
            class: 'chip',
            disabled: locked,
            title: t('allowlist.addTitle', { name: x.name }),
            'data-key': x.name,
            onclick: () => addAllowlist(x.name)
          }, '+ ' + x.name));
        }
      }, $('inputAllowlist'));
    }
    for (const b of ul.querySelectorAll('button')) b.disabled = locked;
    for (const b of chips.querySelectorAll('button')) b.disabled = locked;
  }

  // List operations run one at a time; when done the list is re-read and only then are the buttons enabled. Keyboard focus
  // that fell from a disabled button returns to the same button, or (if the row is gone) to the next one, when done.
  async function allowlistOperation(fn) {
    const focus = saveFocus([$('allowlistList'), $('knownList')]);
    state.busy.add('allowlist');
    renderAllowlist();
    try {
      return await fn();
    } finally {
      try {
        state.allowlist = await apiGet('/api/allowlist');
        state.allowlistError = false;
      } catch (e) { /* retried on the next round */ }
      state.busy.delete('allowlist');
      renderAllowlist();
      restoreFocus(focus, $('inputAllowlist'));
    }
  }

  const addAllowlist = (name) => allowlistOperation(() => action('/api/allowlist/add', { name }));
  const deleteAllowlist = (name) => allowlistOperation(() => action('/api/allowlist/remove', { name }));

  // Before turning the list on, the user is told who will be left out. If the list is empty and nobody is online
  // the panel rejects the request anyway (and says why); no question is asked then.
  async function allowlistEnableConfirm() {
    const trace = state.allowlist || {};
    if (trace.error) return true;   // list unreadable: the panel refuses to turn it on and says why; who is left out cannot be known
    const online = connected() ? array(state.status.players).filter((o) => o && o.name) : [];
    if (!array(trace.list).length && !online.length) return true;
    const onlineNames = new Set(online.map((o) => o.name.toLowerCase()));
    const outside = array(trace.known).map((x) => x && x.name).filter((name) => name && !onlineNames.has(name.toLowerCase()));
    let text = t('allowlist.confirmText');
    if (online.length) text += t('allowlist.confirmConnected');
    if (outside.length) {
      text += t('allowlist.confirmOutside', { names: outside.slice(0, 8).join(', '), more: outside.length > 8 ? outside.length - 8 : 0 });
    }
    return ask(t('allowlist.confirmQuestion'), text, t('common.enable'));
  }

  // ------------------------------------------------------------ Join over the internet (playit.gg)
  // Setup (downloading the agent, linking the playit.gg account, unlinking) is only done from the server computer;
  // on/off, status and address are also visible to phone users. The server (server-host.ps1) writes the tunnel state.

  // The tunnel state "connecting" uses the text key internet.status.starting.
  const internetStatusName = (d) => (d === 'connecting' ? t('internet.status.starting')
    : ['off', 'on', 'error'].includes(d) ? t('internet.status.' + d) : String(d));
  const INTERNET_PORT = 19132;   // playit.gg always shows 19132 to players for this tunnel type
  // Links from the panel are opened only if they are playit.gg pages.
  const PLAYIT_PAGE = /^https:\/\/playit\.gg\/[^\s"'<>\\]*$/;
  const PLAYIT_CLAIM = /^https:\/\/playit\.gg\/claim\/[0-9A-Za-z]+$/;

  // Writes the text only if it changed: frequent refreshes must not disturb the user's selection.
  function setText(e, text) {
    if (e.textContent !== text) e.textContent = text;
  }

  // Shows the text if there is one, otherwise hides the element.
  function writeResult(e, text) {
    e.classList.toggle('hidden', !text);
    setText(e, text || '');
  }

  // Step number; ✓ when the step is done, orange while running.
  function stepNo(e, no, type) {
    e.className = 'step-no' + (type ? ' ' + type : '');
    setText(e, type === 'done' ? '✓' : no);
  }

  const tunnelInfo = () => state.tunnel || (state.internet && state.internet.tunnel) || null;
  const internetPort = (t) => (t && Number(t.port) > 0 ? Number(t.port) : INTERNET_PORT);
  const setupSignature = (k) => JSON.stringify(k || null);

  // Account link URL: only while linking is running and only if it really is a playit.gg claim address.
  // The panel gives this URL only to the page on the server computer.
  function claimLink() {
    const k = state.internet && state.internet.setup;
    const u = k && k.running && k.operation === 'link' ? k.link : null;
    return typeof u === 'string' && PLAYIT_CLAIM.test(u) ? u : null;
  }

  function applyInternet(r) {
    state.internet = r;
    state.internetError = false;
    if (r && r.tunnel) state.tunnel = r.tunnel;
    const k = r && r.setup;
    if (!(k && k.running)) state.internetCancel = false;
    watchSetup(k);
  }

  // Download and account linking run in the background; the result is reported once: if the operation was seen running on
  // this page, or if the record changed after it was started from this page (a very short operation). The result of unlinking
  // is shown with the request's own response, so it is not reported here.
  function watchSetup(k) {
    const trace = state.internetWatched;
    if (k && k.running) {
      // The lock is held but the record is not (yet, or any more) the operation's: it just started and has not written its record,
      // or it wrote its last record and is releasing the lock. Which operation is unknown; the watched one is kept and counted as seen running.
      if (!k.operation) {
        if (trace) trace.seen = true;
        return;
      }
      if (trace && trace.operation === k.operation) trace.seen = true;
      else state.internetWatched = { operation: k.operation, signature: null, start: Date.now(), seen: true };
      return;
    }
    if (!trace) return;
    if (k && k.operation === trace.operation && (trace.seen || setupSignature(k) !== trace.signature)) {
      state.internetWatched = null;
      if (k.operation !== 'reset' && k.message) report(String(k.message), k.stage === 'error');
    } else if (trace.seen || Date.now() - trace.start > 20000) {
      state.internetWatched = null;   // the result could not be read or the operation never started
    }
  }

  function cancelButton(b, running, busy) {
    const cancelling = state.internetCancel || state.internetOperation === 'cancel';
    b.disabled = !running || busy || state.internetCancel;
    setText(b, cancelling ? t('common.cancelling') : t('common.cancel'));
  }

  // Joining over the internet needs the allowlist on with at least one player (the panel checks the same condition).
  function renderCondition() {
    const trace = state.allowlist;
    const n = state.internet;
    const d = connected() ? state.status : null;
    const on = trace ? !!trace.on
      : n && typeof n.allowlistEnabled === 'boolean' ? n.allowlistEnabled
      : d ? !!d.allowlistEnabled : null;
    // If the panel could not read the list (allowlist.json) the player count is unknown; internet join cannot be turned on either.
    const unreadable = !!(trace && trace.error);
    const players = trace && !unreadable ? array(trace.list).filter((x) => x && x.name).length : null;
    const type = on == null ? '' : !on || players === 0 || unreadable ? 'missing' : 'done';
    const text = on == null ? t('internet.conditionReading')
      : !on ? t('internet.conditionOff')
      : unreadable ? t('internet.conditionUnreadable')
      : players === 0 ? t('internet.conditionEmpty')
      : players ? t('internet.conditionPlayers', { n: players })
      : t('internet.conditionOn');
    $('internetCondition').className = 'condition' + (type ? ' ' + type : '');
    setText($('internetConditionText'), text);
    $('btnGoToAllowlist').classList.toggle('hidden', type !== 'missing');
  }

  function renderInternet() {
    const card = $('cardInternet');
    card.classList.toggle('hidden', state.internetUnsupported);
    if (state.internetUnsupported) return;
    const n = state.internet;
    const tunnelState = tunnelInfo();
    const online = connected();
    const busy = state.busy.has('internet');
    const request = state.internetOperation;
    const k = n && n.setup;
    const running = !!(k && k.running);
    const trace = state.internetWatched;
    // An operation started from this page counts as running until the panel starts it and writes the record (a few seconds). While
    // the lock is held and the record is not (yet, or any more) the operation's (operation empty), the watched operation, or else an
    // operation of unknown name, counts as running: the buttons stay disabled.
    const runningOperation = running ? (k.operation || (trace && trace.operation) || 'unknown') : trace && !trace.seen ? trace.operation : null;
    const step = running && k.stage === 'running' && k.step ? String(k.step) : null;
    const agent = !!(n && n.agent);
    const account = !!(n && n.account);
    const ready = agent && account;
    const on = !!(tunnelState ? tunnelState.on : n && n.on);
    const status = (tunnelState && tunnelState.status) || 'off';
    const locked = !n || !online || busy || !!runningOperation;

    $('internetBadge').dataset.status = status;
    setText($('internetBadgeText'), internetStatusName(status));
    renderCondition();

    // Step 1: playit agent
    const downloading = runningOperation === 'download';
    stepNo($('agentNo'), '1', agent ? 'done' : downloading ? 'running' : '');
    setText($('agentTitle'), agent ? t('internet.agentReady', { version: (n && n.agentVersion) || '2.1.0' }) : t('internet.agentDownloadTitle'));
    if (n && n.agentVersion) setText($('agentVersion'), String(n.agentVersion));
    if (n && Number(n.agentSize) > 0) setText($('agentSize'), sizeText(Number(n.agentSize)));
    $('agentDescription').classList.toggle('hidden', agent);
    const download = $('btnDownloadAgent');
    download.classList.toggle('hidden', agent || downloading);
    download.disabled = locked;
    setText(download, request === 'install' ? t('common.starting') : t('internet.download'));
    $('agentProgress').classList.toggle('hidden', !downloading);
    if (downloading) {
      setText($('agentStep'), step || t('common.starting'));
      const percent = step ? /%\s*(\d{1,3})/.exec(step) : null;
      const bar = $('agentBar');
      if (percent) bar.value = Math.min(100, Number(percent[1]));
      else bar.removeAttribute('value');
      cancelButton($('btnCancelAgent'), running, busy);
    }
    writeResult($('agentResult'), !agent && !runningOperation && k && k.operation === 'download' && k.stage === 'error' ? k.message : null);

    // Step 2: playit.gg account
    const connecting = runningOperation === 'link';
    stepNo($('accountNo'), '2', account ? 'done' : connecting ? 'running' : '');
    setText($('accountTitle'), account ? t('internet.accountLinked') : t('internet.linkAccount'));
    $('accountDescription').classList.toggle('hidden', account || connecting);
    const link = $('btnLinkAccount');
    link.classList.toggle('hidden', account || connecting);
    link.disabled = locked || !agent;
    link.title = agent ? '' : t('internet.agentFirst');
    setText(link, request === 'link' ? t('common.starting') : t('internet.link'));
    const remove = $('btnUnlink');
    remove.classList.toggle('hidden', !account);
    remove.disabled = locked;
    setText(remove, request === 'reset' || runningOperation === 'reset' ? t('internet.removing') : t('internet.unlink'));
    $('accountClaim').classList.toggle('hidden', !connecting);
    if (connecting) {
      const url = claimLink();
      writeResult($('accountClaimUrl'), url);
      $('btnOpenClaim').disabled = !url;
      $('btnCopyClaim').disabled = !url;
      cancelButton($('btnCancelClaim'), running, busy);
      setText($('accountStep'), step || (url ? '' : t('internet.connectionPreparing')));
    }
    writeResult($('accountResult'), runningOperation || !k || k.stage !== 'error' ? null
      : k.operation === 'link' && !account ? k.message
      : k.operation === 'reset' && account ? k.message
      : null);

    // Step 3: on/off (phone users can use it too). It can be turned off while on even if setup is incomplete.
    const key = $('internetEnabled');
    if (!busy) key.checked = on;
    key.disabled = !n || !online || busy || running || (!on && !ready);
    const server = online ? state.status.status : null;
    // 'error' while there is no server management process (server off or orphaned): the playit agent may be left orphaned with
    // the tunnel open. The warning is shown even if the setting is off; "Retry" does not help in this case (server off).
    const orphan = status === 'error' && (server === 'off' || server === 'orphaned');
    setText($('internetStatus'), request === 'enable' ? t('internet.starting')
      : request === 'stop' ? t('internet.stopping')
      : !n ? (state.internetError ? t('common.noInfo') : t('common.reading'))
      : orphan ? t('internet.orphan')
      : !on && status === 'error' ? t('internet.offProblem')
      : !on && !ready ? (state.local ? t('internet.stepsFirst') : t('internet.computerOnly'))
      : !on ? t('internet.offSameNetwork')
      : status === 'on' ? t('internet.onDifferentNetwork')
      : status === 'connecting' ? t('internet.onPreparing')
      : status === 'error' ? t('internet.onSetupFailed')
      : server === 'running' ? t('internet.onSoon')
      : server === 'starting' || server === 'restarting' ? t('internet.onServerStarting')
      : server === 'stopping' ? t('internet.onServerStopping')
      : t('internet.onServerOff'));

    // Status: the address friends type, the last known address (while the server is off), the playit.gg message, buttons.
    const address = tunnelState && tunnelState.address ? String(tunnelState.address) : null;
    const port = String(internetPort(tunnelState));
    const addressExists = on && status === 'on' && !!address;
    $('internetAddressBox').classList.toggle('hidden', !addressExists);
    if (addressExists) {
      setText($('internetAddress'), address);
      setText($('internetPort'), port);
    }
    writeResult($('internetLastAddress'), on && status === 'off' && address
      ? t('internet.lastAddress', { address, port }) : null);
    const message = tunnelState && tunnelState.message && (on || status === 'error') ? String(tunnelState.message) : null;
    const messageBox = $('internetMessage');
    if (message) messageBox.className = 'message ' + (status === 'error' ? 'error' : status === 'on' ? 'warning' : 'info');
    writeResult(messageBox, message);
    const site = on && !!tunnelState && typeof tunnelState.website === 'string' && PLAYIT_PAGE.test(tunnelState.website);
    const reloadNeeded = on && status === 'error' && !orphan;
    $('btnTunnelSite').classList.toggle('hidden', !site);
    const again = $('btnInternetRetry');
    again.classList.toggle('hidden', !reloadNeeded);
    again.disabled = !online || busy;
    setText(again, request === 'again' ? t('common.sending') : t('common.retry'));
    $('internetButtons').classList.toggle('hidden', !site && !reloadNeeded);
  }

  // Starts a setup step (download or link). The panel starts the operation in the background and answers at once;
  // progress and result are followed by polling /api/internet.
  async function startSetup(request, operation, path) {
    if (state.busy.has('internet')) return;
    const signature = setupSignature(state.internet && state.internet.setup);
    await internetRequest(request, async () => {
      const s = await action(path, {});
      if (s.done) state.internetWatched = { operation, signature, start: Date.now(), seen: false };
      return s;
    });
  }

  // Stops the running download or account linking; the result ("Cancelled.") is reported when the operation ends.
  async function setupCancel() {
    if (state.busy.has('internet') || state.internetCancel) return;
    await internetRequest('cancel', async () => {
      const s = await action('/api/internet/cancel', {}, true);
      if (s.done) state.internetCancel = true;
      return s;
    });
  }

  // Internet requests run one at a time; when done the info is re-read and only then are the buttons enabled.
  async function internetRequest(request, fn) {
    state.busy.add('internet');
    state.internetOperation = request;
    renderInternet();
    try {
      return await fn();
    } finally {
      try {
        applyInternet(await apiGet('/api/internet'));
      } catch (e) { /* retried on the next round */ }
      state.busy.delete('internet');
      state.internetOperation = null;
      renderInternet();
      internetTask.now();   // the poll interval is reset for the new state (2 or 15 s)
    }
  }

  // ------------------------------------------------------------ Console

  const console = $('console');

  // Lines of the management process start with "[Yönetim <time>]" in Turkish and "[Manager <time>]" in English (a log keeps
  // the language it was written in).
  const MANAGEMENT_LINE = /^\[(Yönetim|Manager) /;

  function rowClass(s) {
    if (MANAGEMENT_LINE.test(s)) return /HATA|ERROR/.test(s) ? 'h' : /UYARI|WARNING/.test(s) ? 'u' : 'y';
    if (/\bERROR\b|\bHATA\b/.test(s)) return 'h';
    if (/\bWARN/.test(s)) return 'u';
    if (/Player connected|Server started/.test(s)) return 'i';
    if (/Player disconnected/.test(s)) return 'c';
    return null;
  }

  // Messages sent to players (tellraw) are shown readably in the console; the log file is unchanged.
  function rowView(s) {
    const m = /^(\[(?:Yönetim|Manager) [^\]]+\]) > tellraw @a (\{.*\})$/.exec(s);
    if (!m) return s;
    try {
      const text = array(JSON.parse(m[2]).rawtext).map((p) => (p && p.text) || '').join('').replace(/§./g, '');
      return m[1] + ' ' + t('console.messagePlayers') + text;
    } catch (e) {
      return s;
    }
  }

  function addLog(lines, fromStart) {
    const atBottom = console.scrollHeight - console.scrollTop - console.clientHeight < 48;
    if (fromStart) console.textContent = '';
    if (lines.length) {
      const empty = console.querySelector('.empty');
      if (empty) empty.remove();
      const part = document.createDocumentFragment();
      for (const s of lines) {
        const e = el('div', { class: rowClass(s) }, rowView(s));
        if (e.textContent !== s) e.dataset.raw = s;   // the view is rebuilt when the language changes
        part.append(e);
      }
      console.append(part);
      while (console.childElementCount > 1500) console.firstElementChild.remove();
    }
    if (!console.childElementCount) {
      console.append(el('div', { class: 'empty' }, t('console.empty')));
    }
    if (atBottom || fromStart) console.scrollTop = console.scrollHeight;
  }

  // ------------------------------------------------------------ Worlds

  function renderWorld() {
    const w = state.worlds;
    const off = serverOff();
    $('formWorld').querySelector('button').disabled = !off || state.busy.has('world');
    const info = $('worldInfo');
    info.textContent = off ? ''
      : updateRunning() ? t('world.duringUpdate')
      : maintenanceRunning() ? t('world.inMaintenance')
      : !connected() ? t('world.waitingForConnection')
      : t('world.stopFirst');
    info.classList.toggle('hidden', off);
    if (!w) return;

    const on = connected() && ['running', 'starting', 'restarting', 'stopping'].includes(state.status.status);
    const ul = $('worldList');
    refreshTimes(ul);
    renderImport();
    const signature = JSON.stringify([w, off, on, state.exporting || null, state.busy.has('transfer'), isJava()]);
    if (ul.dataset.signature === signature) return;
    ul.dataset.signature = signature;
    renderKeepingFocus([ul], () => {
      ul.textContent = '';
      if (w.pendingNew) {
        ul.append(el('li', { class: 'world active' },
          el('div', { class: 'body' },
            el('div', { class: 'name' }, w.pendingNew, ' ', el('span', { class: 'label new' }, t('world.newLabel'))),
            el('div', { class: 'alt' }, [t('world.onFirstStart'), settingText(w.mode, w.difficulty), w.seed ? t('world.seedText', { seed: w.seed }) : null]
              .filter(Boolean).join(' · '))),
          el('span', { class: 'label on' }, t('world.selected'))));
      }
      for (const x of array(w.worlds)) {
        const setting = x.active ? { mode: w.mode, difficulty: w.difficulty } : x.setting;
        const choice = x.active
          ? el('span', { class: 'label on' }, on ? t('world.current') : t('world.selected'))
          : el('button', {
            class: 'button secondary small',
            disabled: !off,
            title: off ? t('world.selectTitle') : t('world.stopServerFirst'),
            'data-key': x.folder,
            onclick: () => selectWorld(x)
          }, t('world.select'));
        const exportButton = el('button', {
          type: 'button',
          class: 'button secondary small',
          disabled: !off || state.busy.has('transfer'),
          title: off ? t('transfer.exportTitle') : t('world.stopServerFirst'),
          'data-key': 'export:' + x.folder,
          onclick: () => exportWorld(x)
        }, state.exporting === x.folder ? t('transfer.exporting') : t('transfer.export'));
        // .mcworld export is for the Bedrock server only.
        const right = el('span', { class: 'button-line' }, isJava() ? null : exportButton, choice);
        ul.append(el('li', { class: 'world' + (x.active ? ' active' : '') },
          el('div', { class: 'body' },
            el('div', { class: 'name' }, x.name, x.name !== x.folder ? el('span', { class: 'alt' }, t('world.folder', { folder: x.folder })) : null),
            el('div', { class: 'alt' }, sizeText(x.bytes, x.sizeMB) + t('world.lastPlayed'),
              el('span', { 'data-time': x.lastChange }, relative(x.lastChange)),
              setting ? ' · ' + settingText(setting.mode, setting.difficulty) : null)),
          right));
      }
      if (!ul.childElementCount) ul.append(el('li', { class: 'empty' }, t('world.none')));
    });
  }

  async function selectWorld(x) {
    const done = await ask(t('world.selectQuestion', { name: x.name }), t('world.selectQuestionText'), t('world.select'));
    if (!done) return;
    await action('/api/world/select', { folder: x.folder });
    worldTask.now();
  }

  // ------------------------------------------------------------ World import/export (.mcworld)

  const WORLD_UPLOAD_LIMIT = 1024 * 1024 * 1024;   // the panel accepts at most 1 GB (ServerPanel.cs WorldUploadLimit)

  // Sends a file as the request body (uploads are not JSON); the response is the usual { done, message }.
  async function uploadFile(path, file) {
    const r = await fetch(path, {
      method: 'POST',
      cache: 'no-store',
      headers: { 'X-Panel': '1', 'Content-Type': 'application/octet-stream' },
      body: file
    });
    if (r.status === 401) throw httpError(r);
    let data = null;
    try { data = await r.json(); } catch (e) { /* non-JSON response */ }
    if (!data) throw httpError(r);
    return data;
  }

  // Export: the panel packs the world (server stopped) and returns a one-time link that the browser downloads.
  async function exportWorld(x) {
    if (!serverOff() || state.busy.has('transfer')) return;
    state.busy.add('transfer');
    state.exporting = x.folder;
    renderWorld();
    try {
      const s = await action('/api/world/export', { folder: x.folder }, true);
      if (s.done && s.token) {
        const a = el('a', { href: '/api/world/export/download?token=' + encodeURIComponent(s.token), download: s.fileName || 'world-export.mcworld', class: 'hidden' });
        document.body.append(a);
        a.click();
        a.remove();
        report(t('transfer.exported', { name: x.name }));
      }
    } finally {
      state.busy.delete('transfer');
      state.exporting = null;
      renderWorld();
    }
  }

  function renderImport() {
    const f = $('formImport');
    const busy = state.busy.has('transfer');
    const activate = f.elements.namedItem('activate');
    f.querySelector('button').disabled = busy || !connected();
    f.querySelector('button').textContent = state.busy.has('importing') ? t('transfer.importing') : t('transfer.import');
    activate.disabled = !serverOff();
    if (activate.disabled) activate.checked = false;
  }

  // ------------------------------------------------------------ Packs (.mcpack / .mcaddon)

  const PACK_UPLOAD_LIMIT = 256 * 1024 * 1024;   // ServerPanel.cs PackUploadLimit

  function renderPacks() {
    const p = state.packs;
    const select = $('packsWorld');
    const worlds = array(state.worlds && state.worlds.worlds).map((x) => x.folder);
    const current = p ? p.world : null;
    const selectSignature = JSON.stringify([worlds, current]);
    if (select.dataset.signature !== selectSignature) {
      select.dataset.signature = selectSignature;
      select.textContent = '';
      for (const w of worlds) select.append(el('option', { value: w }, w));
      if (current && !worlds.includes(current)) select.append(el('option', { value: current }, current));
      if (current) select.value = current;
    }
    const off = serverOff() && !!(p && p.off);
    const busy = state.busy.has('transfer');
    const form = $('formPack');
    form.querySelector('button').disabled = !off || busy;
    form.querySelector('button').textContent = state.busy.has('packUpload') ? t('transfer.importing') : t('packs.install');
    const info = $('packsInfo');
    const text = !connected() ? t('world.waitingForConnection')
      : !off ? t('packs.stopFirst')
      : p && !p.worldExists ? t('packs.noWorld', { world: String(p.world || '') })
      : '';
    info.textContent = text;
    info.classList.toggle('hidden', !text);
    $('packsRequired').classList.toggle('hidden', !(p && p.texturepackRequired));
    if (!p) return;
    const ul = $('packList');
    const signature = JSON.stringify([p, off, busy]);
    if (ul.dataset.signature === signature) return;
    ul.dataset.signature = signature;
    renderKeepingFocus([ul], () => {
      ul.textContent = '';
      for (const x of array(p.packs)) {
        const type = t(x.type === 'behavior' ? 'packs.type.behavior' : 'packs.type.resource');
        ul.append(el('li', null,
          el('div', { class: 'body' },
            el('div', { class: 'name' }, String(x.name), ' ', x.enabled ? el('span', { class: 'label on' }, t('packs.on')) : null),
            el('div', { class: 'alt' }, [type, 'v' + x.version, x.folder].join(' · '))),
          el('span', { class: 'button-line' },
            el('button', {
              type: 'button',
              class: 'button secondary small',
              disabled: !off || busy || !p.worldExists,
              title: off ? null : t('packs.stopFirst'),
              'data-key': 'toggle:' + x.uuid,
              onclick: () => togglePack(x)
            }, x.enabled ? t('packs.turnOff') : t('packs.turnOn')),
            el('button', {
              type: 'button',
              class: 'button secondary small',
              disabled: !off || busy,
              title: off ? t('packs.removeTitle') : t('packs.stopFirst'),
              'data-key': 'remove:' + x.uuid,
              onclick: () => removePack(x)
            }, t('packs.remove')))));
      }
      for (const x of array(p.others)) {
        ul.append(el('li', null,
          el('div', { class: 'body' },
            el('div', { class: 'name' }, String(x.uuid)),
            el('div', { class: 'alt' }, [t(x.type === 'behavior' ? 'packs.type.behavior' : 'packs.type.resource'), t('packs.other')].join(' · ')))));
      }
      if (!ul.childElementCount) ul.append(el('li', { class: 'empty' }, t('packs.none')));
    });
  }

  async function packOperation(fn) {
    state.busy.add('transfer');
    renderPacks();
    renderWorld();
    try {
      return await fn();
    } finally {
      state.busy.delete('transfer');
      packTask.now();
      renderWorld();
    }
  }

  const togglePack = (x) => packOperation(() => action('/api/packs/enable', { uuid: x.uuid, world: state.packs.world, enabled: !x.enabled }));

  async function removePack(x) {
    const yes = await ask(t('packs.removeQuestion', { name: String(x.name) }), t('packs.removeQuestionText'), t('packs.remove'), true);
    if (!yes) return;
    await packOperation(() => action('/api/packs/remove', { uuid: x.uuid }));
  }

  // ------------------------------------------------------------ Version

  function renderVersion() {
    const s = state.version;
    if (!s) return;
    const off = serverOff();
    const card = $('cardVersion');
    const maintenance = maintenanceRunning();
    const signature = JSON.stringify([s, off, maintenance, state.busy.has('update'), state.local, Math.floor(Date.now() / 60000)]);
    if (card.dataset.signature === signature) return;
    card.dataset.signature = signature;
    if (s.edition === 'java') {
      renderJavaVersion(s, off, maintenance);
      return;
    }

    $('sInstalled').textContent = s.installed || t('version.unknown');
    const stable = $('sStable');
    stable.textContent = '';
    stable.append(s.stable || '—');
    if (s.updateAvailable) stable.append(' ', el('span', { class: 'label warning' }, t('version.newLabel')));
    else if (s.stable && s.stable === s.installed) stable.append(' ', el('span', { class: 'label on' }, t('version.installedLabel')));
    $('sPreview').textContent = s.preview || '—';
    $('sChecked').textContent = s.lastCheck ? relative(s.lastCheck) : t('version.notYetChecked');

    const box = $('sUpdate');
    box.textContent = '';
    if (s.error) box.append(el('p', { class: 'message error' }, s.error));
    writeAutoUpdateState(box, s.auto, s.update);
    if (writeUpdateState(box, s.update)) return;
    if (s.updateAvailable) {
      // An update can only be started from the panel on the server computer (no button on a phone).
      const button = state.local ? el('button', {
        class: 'button primary',
        disabled: !off || state.busy.has('update'),
        onclick: () => update(false)
      }, state.busy.has('update') ? t('common.starting') : t('version.updateButton')) : null;
      box.append(el('div', { class: 'update-box' },
        el('p', null, t('version.newReleasedStart'), el('b', null, s.stable), t('version.newReleasedEnd')),
        button,
        el('p', { class: 'note' }, !state.local
          ? t('version.computerOnly')
          : off
          ? t('version.backupFirst')
          : maintenance ? t('version.inMaintenance')
          : t('version.stopFirst'))));
    } else if (s.installed && s.stable && !s.error) {
      box.append(el('p', { class: 'message done' }, t('version.upToDate')));
    }

    const ul = $('sHistory');
    ul.textContent = '';
    for (const x of array(s.history)) {
      ul.append(el('li', null,
        el('span', { class: 'mono' }, x.version),
        el('span', { class: 'label' + (x.type === 'stable' ? ' on' : '') }, typeName(x.type)),
        x.version === s.installed ? el('span', { class: 'label new' }, t('version.installedLabel')) : null,
        el('span', { class: 'right muted', title: fullDate(x.firstSeen) }, t('version.firstSeen', { time: relative(x.firstSeen) }))));
    }
    if (!ul.childElementCount) ul.append(el('li', { class: 'empty' }, t('version.recordNone')));
  }

  // Automatic updates (auto-update.ps1): shown only while the setting is on. A check running before a start, then the last
  // automatic result of the past 3 days (an update itself is shown by writeUpdateState from update.json).
  function writeAutoUpdateState(box, a, update) {
    if (!a || a.enabled !== true) return;
    const last = a.last || null;
    const recent = last && near(last.Time, 72);
    if (a.running && !(update && update.running)) box.append(el('p', { class: 'note' }, t('version.autoRunning')));
    else if (recent && last.Result === 'failed') {
      // When the update script itself failed, writeUpdateState already shows its error.
      const scriptError = update && update.Auto === true && update.Status === 'error' && near(update.End, 72);
      box.append(el('p', { class: 'message error' }, scriptError ? t('version.autoFailedShort') : t('version.autoFailed', { message: last.Message || t('version.unknownError') })));
    } else if (recent && last.Result === 'gaveUp' && last.Message) box.append(el('p', { class: 'message error' }, String(last.Message)));
    else if (recent && last.Result === 'skipped') box.append(el('p', { class: 'note' }, t('version.autoSkipped')));
    box.append(el('p', { class: 'note' }, t('version.autoOn')));
  }

  // Progress of a running update or the result of the last one; true while an update runs.
  function writeUpdateState(box, g) {
    if (g && g.running) {
      const percent = g.Percent == null ? null : Math.max(0, Math.min(100, Number(g.Percent)));
      box.append(el('div', { class: 'progress' },
        el('div', { class: 'progress-top' },
          el('span', null, g.Stage || t('version.updating')),
          el('span', { class: 'muted' }, percent == null ? '' : '%' + Math.round(percent))),
        el('progress', { max: '100', value: percent == null ? null : String(percent), 'aria-label': t('version.progress') })));
      return true;
    }
    if (g && g.Status === 'running' && !g.running) {
      box.append(el('p', { class: 'message error' }, t('version.interrupted')));
    } else if (g && g.Status === 'error' && near(g.End, 72)) {
      box.append(el('p', { class: 'message error' }, t('version.failed', { message: g.Message || t('version.unknownError') })));
    } else if (g && g.Status === 'done' && g.New && near(g.End, 72)) {
      const msg = g.Old && g.Old !== g.New ? t('version.updated', { old: g.Old, new: g.New }) : t('version.reinstalled', { new: g.New });
      box.append(el('p', { class: 'message done' }, msg + ' (' + relative(g.End) + ').'));
    }
    return false;
  }

  // Java server: installed Paper build and runtime, a newer build of the same Minecraft version (update) and a newer
  // Minecraft version (upgrade: the worlds are converted and cannot go back, so it is offered separately).
  function renderJavaVersion(s, off, maintenance) {
    const newLabel = () => el('span', { class: 'label warning' }, t('version.newLabel'));
    const installed = $('sInstalled');
    installed.textContent = '';
    installed.append(s.installed || t('version.unknown'));
    if (s.runtime) installed.append(el('span', { class: 'alt' }, t('version.runtime', { name: s.runtime })));
    const latestText = s.latestBuild && s.installedMinecraft ? 'Paper ' + s.installedMinecraft + ' #' + s.latestBuild : null;
    const latest = $('sStable');
    latest.textContent = '';
    latest.append(latestText || '—');
    if (s.updateAvailable) latest.append(' ', newLabel());
    else if (latestText && latestText === s.installed) latest.append(' ', el('span', { class: 'label on' }, t('version.installedLabel')));
    const minecraft = $('sMinecraft');
    minecraft.textContent = '';
    minecraft.append(s.upgradeAvailable && s.latestMinecraft ? s.latestMinecraft : '—');
    if (s.upgradeAvailable) minecraft.append(' ', newLabel());
    $('sChecked').textContent = s.checking ? t('version.checking') : s.lastCheck ? relative(s.lastCheck) : t('version.notYetChecked');

    const box = $('sUpdate');
    box.textContent = '';
    if (s.error) box.append(el('p', { class: 'message error' }, s.error));
    writeAutoUpdateState(box, s.auto, s.update);
    // A Geyser installation (java-update.ps1 -Geyser) is shown in the Bedrock players card; meanwhile no update can start.
    if (s.update && s.update.Kind === 'geyser') {
      if (s.update.running) {
        box.append(el('p', { class: 'note' }, t('geyser.installing')));
        return;
      }
    } else if (writeUpdateState(box, s.update)) return;
    const busy = state.busy.has('update');
    // As for the Bedrock server, updates are started only from the panel on the server computer.
    const button = (text, upgrade) => (state.local ? el('button', {
      class: 'button ' + (upgrade ? 'secondary' : 'primary'),
      disabled: !off || busy,
      onclick: () => update(upgrade)
    }, busy ? t('common.starting') : text) : null);
    const note = () => el('p', { class: 'note' }, !state.local ? t('version.computerOnly')
      : off ? t('version.backupFirst')
      : maintenance ? t('version.inMaintenance')
      : t('version.stopFirst'));
    if (s.updateAvailable) {
      box.append(el('div', { class: 'update-box' },
        el('p', null, t('version.newBuildStart'), el('b', null, latestText), t('version.newBuildEnd')),
        button(t('version.updateButton'), false), note()));
    }
    if (s.upgradeAvailable && s.latestMinecraft) {
      box.append(el('div', { class: 'update-box' },
        el('p', null, t('version.upgradeStart'), el('b', null, 'Minecraft ' + s.latestMinecraft), t('version.upgradeEnd')),
        button(t('version.upgradeButton', { version: s.latestMinecraft }), true), note()));
    }
    if (!s.updateAvailable && !s.upgradeAvailable && s.installed && s.lastCheck && !s.error) {
      box.append(el('p', { class: 'message done' }, t('version.upToDate')));
    }
  }

  async function update(upgrade) {
    const s = state.version;
    const java = s.edition === 'java';
    let done;
    if (java && upgrade) {
      done = await ask(t('version.upgradeQuestion', { version: s.latestMinecraft }),
        t('version.upgradeQuestionText', { old: s.installed || '?', new: s.latestMinecraft }), t('version.upgrade'), true);
    } else if (java) {
      done = await ask(t('version.question'),
        t('version.javaQuestionText', { old: s.installed || '?', new: 'Paper ' + s.installedMinecraft + ' #' + s.latestBuild }), t('version.update'));
    } else {
      done = await ask(t('version.question'), t('version.questionText', { old: s.installed || '?', new: s.stable }), t('version.update'));
    }
    if (!done) return;
    state.busy.add('update');
    renderVersion();
    try {
      await action('/api/update', java ? { upgrade: !!upgrade } : {});
    } finally {
      state.busy.delete('update');
      versionTask.now();
    }
  }

  // ------------------------------------------------------------ Backups

  function renderBackup() {
    renderBackupImport();
    const y = state.backups;
    if (!y) return;
    const list = array(y.backups);
    const ul = $('backupList');
    const online = connected();
    const update = updateRunning();
    const maintenance = maintenanceRunning();
    const off = serverOff() && !update;
    refreshTimes(ul);
    renderSecondBackup(y.folders ? y.folders : y.second ? [y.second] : []);
    renderLiveBackup();
    const signature = JSON.stringify([list, online, off, update, maintenance, state.backLoaded, state.safetyBackup]);
    if (ul.dataset.signature === signature) return;
    ul.dataset.signature = signature;
    renderKeepingFocus([ul], () => {
      ul.textContent = '';
      for (const x of list) {
        const worlds = array(x.worlds).filter(Boolean);
        const alt = [];
        if (Array.isArray(x.worlds)) {
          alt.push(worlds.length === 1 ? t('backup.worldSingle', { name: worlds[0] })
            : worlds.length ? t('backup.worldCount', { n: worlds.length }) : t('backup.worldNone'));
        }
        alt.push(sizeText(x.bytes, x.sizeMB));
        const reason = !worlds.length ? t('backup.reasonWorldNone')
          : maintenance ? t('backup.reasonRunning')
          : !online ? t('backup.reasonConnection')
          : update ? t('backup.reasonUpdate')
          : !off ? t('world.stopServerFirst')
          : null;
        ul.append(el('li', null,
          el('div', { class: 'body' },
            el('div', { title: fullDate(x.date) }, el('span', { 'data-time': x.date }, relative(x.date)),
              x.name === state.safetyBackup
                ? [' ', el('span', { class: 'label new', title: t('backup.beforeTitle') }, t('backup.before'))]
                : null,
              x.kind === 'running' ? [' ', el('span', { class: 'label', title: t('backup.kindRunningTitle') }, t('backup.kindRunning'))]
                : x.kind === 'crash' ? [' ', el('span', { class: 'label warning', title: t('backup.kindCrashTitle') }, t('backup.kindCrash'))]
                : null),
            el('div', { class: 'alt', title: worlds.length > 1 ? worlds.join(', ') : null }, alt.join(' · '))),
          el('button', {
            type: 'button',
            class: 'button secondary small',
            disabled: !!reason,
            title: reason || t('backup.restoreTitle'),
            'data-key': x.name,
            onclick: () => restore(x)
          }, maintenance && state.backLoaded === x.name ? t('backup.restoring') : t('backup.restore'))));
      }
      if (!list.length) ul.append(el('li', { class: 'empty' }, t('backup.none')));
    });
    // The restored backup is not deleted until the next backup even when its turn comes: one more than the limit may be shown.
    const maxCount = y.maxCount || 10;
    const more = list.length - maxCount;
    const counter = $('backupCounter');
    counter.textContent = Math.min(list.length, maxCount) + ' / ' + maxCount + (more > 0 ? t('backup.kept', { n: more }) : '');
    counter.title = more > 0 ? t('backup.keptTitle') : '';
  }

  // Backups while the server runs: the one in progress, the next one, the last failure; "Back up now" (server computer only).
  function renderLiveBackup() {
    const d = state.status;
    const live = d && d.status === 'running' && d.liveBackup ? d.liveBackup : null;
    const state0 = live ? live.State || null : null;
    // A backup just finished: the list is read again so that it shows.
    if (state.liveBackupState && !state0) backupTask.now();
    state.liveBackupState = state0;
    let text = '';
    if (state0 === 'holding') text = t('backup.liveHolding');
    else if (state0 === 'zipping') text = t('backup.liveZipping');
    else if (live && live.Locked) text = t('backup.liveLocked');
    else if (live && live.LastOk === false && live.LastMessage) text = t('backup.liveFailed', { message: String(live.LastMessage) });
    else if (live && live.Next) { const at = date(live.Next); if (at) text = t('backup.liveNext', { when: clockText(at) }); }
    const p = $('backupLive');
    p.textContent = text;
    p.classList.toggle('hidden', !text);
    p.classList.toggle('warning-text', !!live && !state0 && (live.Locked === true || live.LastOk === false));
    $('btnBackupNow').disabled = !live || !!state0 || state.busy.has('backupNow') || !connected();
  }

  // Backup folders (read-only): where the copies go and whether each drive is reachable right now.
  function renderSecondBackup(folders) {
    const ul = $('secondBackupInfo');
    const list = array(folders).filter(Boolean);
    ul.classList.toggle('hidden', !list.length);
    ul.textContent = '';
    for (const s of list) {
      const copies = array(s.backups);
      ul.append(el('li', { class: s.available ? null : 'warning-text' }, !s.available ? t('backup.secondUnavailable', { folder: String(s.folder) })
        : t('backup.second', { folder: String(s.folder), n: copies.length }) + (copies.length ? t('backup.secondLast', { when: relative(copies[0].date) }) : '')));
    }
  }

  // Backup folders in the management form (a draft until the form is saved; server computer only).
  const BACKUP_FOLDER = /^[A-Za-z]:\\/;
  const MAX_BACKUP_FOLDERS = 5;
  function backupFoldersOf(a) {
    if (!a) return [];
    if (Array.isArray(a.backupFolders)) return a.backupFolders.filter((x) => typeof x === 'string' && x);
    return a.secondBackupFolder ? [String(a.secondBackupFolder)] : [];
  }

  function renderBackupFolders() {
    const ul = $('backupFolderList');
    ul.textContent = '';
    for (const folder of state.backupFolders) {
      ul.append(el('li', null, el('span', { class: 'mono grow' }, folder),
        el('button', {
          type: 'button',
          class: 'button secondary small',
          title: t('management.backupFolderRemoveTitle', { folder }),
          onclick: () => changeBackupFolders(state.backupFolders.filter((x) => x !== folder))
        }, t('management.backupFolderRemove'))));
    }
    if (!state.backupFolders.length) ul.append(el('li', { class: 'empty' }, t('management.backupFolderNone')));
    $('btnAddBackupFolder').disabled = state.backupFolders.length >= MAX_BACKUP_FOLDERS;
    renderSyncFolders();
  }

  // Detected sync folders (GET /api/backup-folders/detect, server computer only): ticking one adds its
  // "Minecraft Server Panel" subfolder to the draft list; the panel creates it when the form is saved.
  const folderKey = (x) => String(x).replace(/\\+$/, '').toLowerCase();
  function renderSyncFolders() {
    const ul = $('syncFolderList');
    ul.textContent = '';
    const list = array(state.syncFolders && state.syncFolders.folders).filter((x) => x && x.suggested);
    for (const x of list) {
      const on = state.backupFolders.some((f) => folderKey(f) === folderKey(x.suggested));
      const box = el('input', {
        type: 'checkbox',
        checked: on,
        disabled: !on && (!x.available || state.backupFolders.length >= MAX_BACKUP_FOLDERS)
      });
      box.addEventListener('change', () => {
        changeBackupFolders(box.checked
          ? state.backupFolders.concat([String(x.suggested)])
          : state.backupFolders.filter((f) => folderKey(f) !== folderKey(x.suggested)));
      });
      ul.append(el('li', null, el('label', { class: 'box grow', title: t('management.syncFolderTitle', { folder: String(x.suggested) }) },
        box, ' ', el('span', null, String(x.label || x.kind || '')), ' ', el('span', { class: 'mono' }, String(x.suggested)),
        x.available ? null : el('span', { class: 'warning-text' }, ' (' + t('management.syncFolderUnavailable') + ')'))));
    }
    if (!list.length) ul.append(el('li', { class: 'empty' }, t('management.syncFolderNone')));
  }

  async function loadSyncFolders() {
    try { state.syncFolders = await apiGet('/api/backup-folders/detect'); } catch (e) { state.syncFolders = { folders: [] }; }
    renderSyncFolders();
  }

  function changeBackupFolders(list) {
    state.backupFolders = list;
    state.managementDirty = true;
    renderBackupFolders();
    managementButtons();
  }

  function addBackupFolder() {
    const g = $('inputBackupFolder');
    const folder = g.value.trim();
    if (!folder) return;
    if (!BACKUP_FOLDER.test(folder) || folder.length > 200) return report(t('management.backupFolderInvalid'), true);
    if (state.backupFolders.length >= MAX_BACKUP_FOLDERS) return report(t('management.backupFolderMax', { n: MAX_BACKUP_FOLDERS }), true);
    const key = (x) => x.replace(/\\+$/, '').toLowerCase();
    if (state.backupFolders.some((x) => key(x) === key(folder))) return report(t('management.backupFolderSame'), true);
    g.value = '';
    changeBackupFolders(state.backupFolders.concat([folder]));
  }

  const CLOUD_PROVIDERS = [['google', 'Google Drive', 'cloudGoogleEnabled'], ['onedrive', 'OneDrive', 'cloudOneDriveEnabled']];
  state.cloudAuthUrl = {};

  function cloudStateText(c) {
    if (!c.enabled) return t('cloud.paused');
    if (c.state === 'uploading' && c.progress) {
      const total = Number(c.progress.total) || 0;
      const percent = total > 0 ? Math.min(100, Math.floor((Number(c.progress.bytes) || 0) * 100 / total)) : 0;
      return t('cloud.uploading', { file: String(c.progress.file || ''), percent });
    }
    if (c.state === 'needsSignIn') return t('cloud.needsSignIn');
    if (c.state === 'waiting' && c.nextRetryUtc) return t('cloud.waiting', { when: fullDate(c.nextRetryUtc) || String(c.nextRetryUtc) });
    return t('cloud.idle');
  }

  // Our backups in the cloud per server (status.json "remote", read after every upload run): how many, and each one's backup
  // time, size and upload time. The box stays open across the 30-second refreshes.
  state.cloudRemoteOpen = {};
  function backupNameTime(name) {
    const m = /^backup_(\d{4})-(\d\d)-(\d\d)_(\d\d)-(\d\d)-(\d\d)\.zip$/.exec(String(name || ''));
    if (!m) return String(name || '');
    const d = new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]);
    return isNaN(d.getTime()) ? String(name) : fullFormat.format(d);
  }

  function cloudRemote(key, c) {
    const r = c.remote;
    if (!r || typeof r !== 'object') return null;
    const editions = [['bedrock', 'Bedrock'], ['java', 'Java']].filter(([k]) => Array.isArray(r[k]));
    if (!editions.length) return null;
    const list = editions.map(([k, name]) => t('cloud.remoteEdition', { edition: name, n: r[k].length })).join(' · ');
    const box = el('details', { class: 'cloud-remote' }, el('summary', null, t('cloud.remote', { list })));
    box.open = !!state.cloudRemoteOpen[key];
    box.addEventListener('toggle', () => { state.cloudRemoteOpen[key] = box.open; });
    for (const [k, name] of editions) {
      const items = r[k].map((x) => el('div', { class: 'muted' }, t('cloud.remoteItem', {
        backup: backupNameTime(x.name),
        size: Number(x.size) >= 0 ? sizeText(Number(x.size)) : '—',
        when: fullDate(x.createdUtc) || '—'
      })));
      box.append(el('div', { class: 'cloud-remote-edition' }, el('b', null, name), items.length ? items : el('div', { class: 'muted' }, t('cloud.remoteNone'))));
    }
    if (r.checkedUtc) box.append(el('div', { class: 'muted' }, t('cloud.remoteChecked', { when: relative(r.checkedUtc) })));
    return box;
  }

  function renderCloud() {    const ul = $('cloudList');
    const y = state.cloud;
    $('cloudAccounts').classList.toggle('hidden', !y || !y.providers);
    if (!y || !y.providers) return;
    ul.textContent = '';
    for (const [key, name, setting] of CLOUD_PROVIDERS) {
      const c = y.providers[key];
      if (!c) continue;
      const busy = state.busy.has('cloud');
      const parts = [el('b', null, name)];
      const button = (label, onclick) => el('button', { type: 'button', class: 'button secondary small', disabled: busy, onclick }, label);
      if (!c.available && !c.signedIn) parts.push(el('span', { class: 'muted' }, t('cloud.notConfigured')));
      else if (c.signinPending) {
        parts.push(el('span', null, t('cloud.signinPending')));
        if (state.local && state.cloudAuthUrl[key]) parts.push(el('a', { href: state.cloudAuthUrl[key], target: '_blank', rel: 'noopener noreferrer' }, t('cloud.openLink')));
        if (state.local) parts.push(button(t('cloud.cancel'), () => cloudAction('/api/cloud/signin/cancel', { provider: key })));
      } else if (!c.signedIn) {
        parts.push(el('span', { class: 'muted' }, t('cloud.signedOut')));
        if (state.local && c.available) parts.push(button(t('cloud.signIn'), () => cloudSignIn(key)));
      } else {
        if (c.account) parts.push(el('span', { class: 'mono' }, String(c.account)));
        parts.push(el('span', null, cloudStateText(c)));
        if (c.lastSuccess && c.lastSuccess.file) parts.push(el('span', { class: 'muted' }, t('cloud.last', { file: String(c.lastSuccess.file), when: relative(c.lastSuccess.timeUtc) })));
        if (c.lastError && c.lastError.code) parts.push(el('span', { class: 'warning-text' }, t('cloud.problem', { message: t('cloud.error.' + c.lastError.code) })));
        if (state.local) {
          if (c.enabled) parts.push(button(t('cloud.uploadNow'), () => cloudAction('/api/cloud/upload-now', {})));
          parts.push(button(t(c.enabled ? 'cloud.pause' : 'cloud.resume'), () => cloudAction('/api/management', { values: { [setting]: !c.enabled } })));
          parts.push(button(t('cloud.signOut'), () => cloudSignOut(key, name)));
        }
      }
      const li = el('li', null, parts);
      if (c.state === 'uploading' && c.progress && Number(c.progress.total) > 0) {
        li.append(el('progress', { max: String(Number(c.progress.total)), value: String(Number(c.progress.bytes) || 0), 'aria-label': t('cloud.progress') }));
      }
      if (c.signedIn) { const box = cloudRemote(key, c); if (box) li.append(box); }
      ul.append(li);
    }
  }

  async function cloudAction(path, body) {
    if (state.busy.has('cloud')) return null;
    state.busy.add('cloud');
    renderCloud();
    try {
      return await action(path, body);
    } finally {
      state.busy.delete('cloud');
      cloudTask.now();
      if (path === '/api/management') managementTask.now();
    }
  }

  async function cloudSignIn(key) {
    const s = await cloudAction('/api/cloud/signin', { provider: key });
    if (s && s.done && s.authUrl) {
      state.cloudAuthUrl[key] = String(s.authUrl);
      renderCloud();
    }
  }

  async function cloudSignOut(key, name) {
    if (!await ask(t('cloud.signOutQuestion', { name }), t('cloud.signOutText', { name }), t('cloud.signOut'), true)) return;
    delete state.cloudAuthUrl[key];
    await cloudAction('/api/cloud/signout', { provider: key });
  }

  async function restore(x) {
    const worlds = array(x.worlds).filter(Boolean);
    if (!worlds.length || !serverOff() || updateRunning()) return;
    const y = state.backups || {};
    const maxCount = y.maxCount || 10;
    let text = t('backup.questionText', { date: fullDate(x.date) || x.name });
    const all = array(y.backups);
    if (all.length >= maxCount) {
      // The list is sorted newest first; the restored backup (even if the oldest) is not deleted until the next backup.
      text += all[all.length - 1] && all[all.length - 1].name === x.name
        ? t('backup.oldestKept', { n: maxCount })
        : t('backup.oldestDeleted', { n: maxCount });
    }
    const world = await ask(t('backup.question'), text, t('backup.restore'), true, {
      label: t('backup.choiceLabel'),
      options: worlds.map((name) => ({ value: name, text: name === x.activeWorld ? t('backup.selected', { name }) : name })),
      selected: worlds.includes(x.activeWorld) ? x.activeWorld : worlds[0]
    });
    if (!world || !serverOff() || updateRunning()) return;
    state.busy.add('restoring');
    state.backLoaded = x.name;
    renderStatus();
    renderWorld();
    renderVersion();
    let responseArrived = false;
    try {
      // The response arrives when the restore ends (may take a few minutes for large worlds).
      const s = await apiPost('/api/backup/restore', { name: x.name, world });
      responseArrived = true;
      report(s.message || (s.done ? t('backup.ok') : t('backup.failed')), !s.done);
      if (s.done && s.safetyBackup) state.safetyBackup = s.safetyBackup;
    } catch (e) {
      // Without a response the operation may still be running; the row shows "Restoring…" until the status says it is done.
      report(t('backup.responseNone'), true);
    } finally {
      state.busy.delete('restoring');
      if (responseArrived) state.backLoaded = null;
      renderStatus();
      renderWorld();
      renderVersion();
      statusTask.now();
      backupTask.now();
      worldTask.now();
      setTimeout(() => logTask.now(), 400);
    }
  }

  // ------------------------------------------------------------ Restore from a file (server computer only)
  // The file is uploaded to the panel, checked and added to the backup list under its original date; then the usual restore
  // (world chooser, safety backup) runs with it.

  const BACKUP_UPLOAD_LIMIT = 4 * 1024 * 1024 * 1024;   // ServerPanel.cs BackupUploadLimit

  function renderBackupImport() {
    const button = $('formImportBackup').querySelector('button');
    button.disabled = state.busy.has('transfer') || !connected() || maintenanceRunning() || updateRunning();
    button.textContent = state.busy.has('backupImport') ? t('transfer.importing') : t('backup.importButton');
  }

  async function importBackup(f) {
    const file = f.elements.namedItem('file').files[0];
    if (!file) {
      report(t('transfer.chooseFile'), true);
      return;
    }
    if (file.size > BACKUP_UPLOAD_LIMIT) {
      report(t('backup.importTooLarge'), true);
      return;
    }
    if (state.busy.has('transfer')) return;
    state.busy.add('transfer');
    state.busy.add('backupImport');
    renderBackupImport();
    renderWorld();
    let s = null;
    try {
      s = await uploadFile('/api/backup/import?file=' + encodeURIComponent(file.name), file);
    } catch (err) {
      if (!err.loginRequired) report(t('common.requestError'), true);
    } finally {
      state.busy.delete('transfer');
      state.busy.delete('backupImport');
      renderBackupImport();
      renderWorld();
    }
    if (!s) return;
    if (!s.done) {
      report(s.message, true);
      return;
    }
    f.reset();
    $('importBackup').open = false;
    try {
      state.backups = await apiGet('/api/backups');
      renderBackup();
    } catch (err) {
      backupTask.now();
    }
    if (!serverOff() || updateRunning() || maintenanceRunning()) {
      report(t('backup.importStopFirst'));
      return;
    }
    report(s.message);
    await restore({ name: s.name, date: s.date, worlds: s.worlds, activeWorld: s.activeWorld });
  }

  // ------------------------------------------------------------ Phone access (only on the server computer)

  const PIN_PATTERN = /^[0-9]{6,10}$/;

  function pinError(pin1, pin2) {
    if (!PIN_PATTERN.test(pin1)) return t('pin.pattern');
    if (pin1 !== pin2) return t('pin.mismatch');
    return null;
  }

  function renderPhone() {
    const card = $('cardPhone');
    const visible = state.local === true && !state.phoneUnsupported;
    card.classList.toggle('hidden', !visible);
    if (!visible) return;
    const phone = state.phone;
    const online = connected();
    const busy = state.busy.has('phone');
    const operation = state.phoneOperation;
    const on = !!(phone && phone.on);

    // While an operation runs (including the question dialog) the switch stays where the user left it.
    const key = $('phoneEnabled');
    if (!busy) key.checked = on;
    key.disabled = !phone || !online || busy;
    // The setting is on but the panel is only listening on 127.0.0.1 now (it could not open to the network at startup): phones
    // cannot connect. If the panel does not report this (old version) no warning is shown.
    const networkOff = on && phone.listening === false;
    const ruleNone = on && phone.rule === false;
    const status = $('phoneStatus');
    status.textContent = operation === 'enable' ? t('phone.enabling')
      : operation === 'stop' ? t('phone.disabling')
      : !phone ? (state.phoneError ? t('common.noInfo') : t('common.reading'))
      : networkOff ? t('phone.networkOff')
      : ruleNone ? t('phone.ruleNone')
      : on ? t('phone.on')
      : !phone.hasPin ? t('phone.offNoPin')
      : t('phone.off');
    status.classList.toggle('error-text', (networkOff || ruleNone) && !operation);

    // Address(es) to open on the phone and the QR code of the selected one (the first by default); only while on and the panel
    // is reachable from the network. With several addresses (e.g. VPN) the first may not be on the phones' network: each address's QR code can be chosen.
    $('phoneAddressBox').classList.toggle('hidden', !on || networkOff);
    const addresses = on && !networkOff ? array(phone.addresses).filter(Boolean) : [];
    const ul = $('phoneAddresses');
    const signature = JSON.stringify(addresses);
    if (ul.dataset.signature !== signature) {
      ul.dataset.signature = signature;
      const moreThanOne = addresses.length > 1;
      renderKeepingFocus([ul], () => {
        ul.textContent = '';
        for (const a of addresses) {
          ul.append(el('li', null,
            el('span', { class: 'large-address mono' }, a),
            el('button', {
              type: 'button',
              class: 'button secondary small',
              title: t('common.copyAddress'),
              'aria-label': t('phone.addressCopyLabel', { address: a }),
              'data-key': 'copy ' + a,
              onclick: () => copy(a, t('phone.addressCopied', { address: a }))
            }, t('common.copy')),
            moreThanOne ? el('button', {
              type: 'button',
              class: 'button secondary small',
              title: t('phone.qrTitle'),
              'aria-label': t('phone.qrLabel', { address: a }),
              'aria-pressed': 'false',
              'data-key': 'qr ' + a,
              'data-qr': a,
              onclick: () => qrPickVersion(a)
            }, t('phone.qr')) : null));
        }
        if (!addresses.length) ul.append(el('li', { class: 'empty' }, t('phone.addressNone')));
      });
      $('phoneAddressNote').classList.toggle('hidden', !moreThanOne);
      qrPickVersion(addresses.includes(state.phoneQr) ? state.phoneQr : addresses[0]);
    }

    const pinStatus = $('pinStatus');
    pinStatus.textContent = !phone ? '' : phone.hasPin ? t('phone.pinExists') : t('phone.pinNone');
    pinStatus.className = phone && !phone.hasPin ? 'warning-text' : '';
    const pinButton = $('btnSavePin');
    pinButton.disabled = !phone || !online || busy;
    pinButton.textContent = operation === 'pin' ? t('common.saving') : phone && phone.hasPin ? t('phone.changePin') : t('phone.setPin');

    const n = phone ? Number(phone.sessionCount) || 0 : 0;
    $('phoneSession').textContent = !phone ? '—' : n ? t('phone.sessionCount', { n }) : t('phone.sessionNone');
    const sessionButton = $('btnCloseSessions');
    // The count may be a few seconds old (a phone may have just signed in): while access is on the button is always usable,
    // and the count is re-read when pressed. While access is off no session is valid.
    sessionButton.disabled = !phone || !online || busy || (!n && !on);
    sessionButton.textContent = operation === 'session' ? t('phone.closingSessions') : t('phone.closeSessions');
  }

  // Picks the address to draw the QR code for; the "QR code" buttons in the rows are marked in place (the list is not redrawn).
  function qrPickVersion(address) {
    state.phoneQr = address || null;
    for (const b of $('phoneAddresses').querySelectorAll('button[data-qr]')) {
      const selected = b.dataset.qr === address;
      b.classList.toggle('selected', selected);
      b.setAttribute('aria-pressed', selected ? 'true' : 'false');
    }
    renderQr(address);
  }

  // Re-reads the phone info right away (e.g. so the session count is current before a question); if it fails, the current info is kept.
  // Focus that fell from a button disabled while reading is restored (and returns there when a following question dialog closes).
  async function refreshPhone() {
    const focus = saveFocus();
    state.busy.add('phone');
    renderPhone();
    try {
      state.phone = await apiGet('/api/phone');
      state.phoneError = false;
    } catch (e) { /* continue with the info at hand */ }
    state.busy.delete('phone');
    renderPhone();
    restoreFocus(focus);
    return state.phone;
  }

  // Phone operations run one at a time; when done the info is re-read and only then are the buttons enabled.
  async function runPhoneOperation(operation, fn) {
    state.busy.add('phone');
    state.phoneOperation = operation;
    renderPhone();
    try {
      return await fn();
    } finally {
      try {
        state.phone = await apiGet('/api/phone');
        state.phoneError = false;
      } catch (e) { /* retried on the next round */ }
      state.busy.delete('phone');
      state.phoneOperation = null;
      renderPhone();
    }
  }

  // Draws the address's QR code as SVG (dark modules as one path); the phone camera opens the address when it reads it.
  function renderQr(address) {
    const box = $('phoneQr');
    box.textContent = '';
    const svg = address ? qrImage(address, t('phone.qrLabel', { address })) : null;
    box.classList.toggle('hidden', !svg);
    if (svg) box.append(svg, el('span', { class: 'alt' }, t('phone.scanWithCamera')), el('span', { class: 'alt mono' }, address));
  }

  // The QR code of a text as an SVG image (no inline styles: attributes only); null if the text does not fit.
  function qrImage(text, label) {
    const m = qrMatrix(text);
    if (!m) return null;
    const SVG = 'http://www.w3.org/2000/svg';
    const dimension = m.length + 8; // the 4-module quiet zone readers expect on each side
    const svg = document.createElementNS(SVG, 'svg');
    svg.setAttribute('viewBox', '0 0 ' + dimension + ' ' + dimension);
    svg.setAttribute('class', 'qr-image');
    svg.setAttribute('role', 'img');
    svg.setAttribute('aria-label', label);
    svg.setAttribute('shape-rendering', 'crispEdges');
    const background = document.createElementNS(SVG, 'rect');
    background.setAttribute('width', String(dimension));
    background.setAttribute('height', String(dimension));
    background.setAttribute('fill', '#fff');
    let d = '';
    m.forEach((line, r) => line.forEach((v, c) => {
      if (v) d += 'M' + (c + 4) + ' ' + (r + 4) + 'h1v1h-1z';
    }));
    const path = document.createElementNS(SVG, 'path');
    path.setAttribute('d', d);
    path.setAttribute('fill', '#000');
    svg.append(background, path);
    return svg;
  }

  // minecraft://?addExternalServer=<name>|<ip>:<port> (a community-documented link of Bedrock Edition): opens Minecraft and adds the
  // server to the Servers list without joining. The name is URL-encoded, has no "|" (the separator), no colour codes and is cut so
  // the link always fits a QR code. null without an address.
  function joinLink(name, ip, port) {
    if (!ip) return null;
    const chars = Array.from(String(name || '').replace(/\u00a7./g, '').replace(/[|\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim());
    while (chars.length && encodeURIComponent(chars.join('')).length > 96) chars.pop();
    const clean = chars.join('').trim() || 'Minecraft';
    return 'minecraft://?addExternalServer=' + encodeURIComponent(clean) + '|' + ip + ':' + port;
  }

  // "Add to Minecraft" in the Status card: on a phone a link that opens the game, on the computer a QR code of the same link to
  // scan with a phone. Bedrock server, or the Java server while Bedrock players (Geyser) are on; the address is always shown as text.
  function renderJoin() {
    const d = connected() ? state.status : null;
    const java = isJava();
    const g = java ? geyserInfo() : null;
    const ip = d ? addressOrder(array(d.ip))[0] : null;
    const port = java ? (g && g.enabled ? g.port || 19132 : null) : Number(d && d.port) || 19132;
    const link = port ? joinLink(d && d.serverName, ip, port) : null;
    const row = $('joinRow');
    row.classList.toggle('hidden', !link || state.local == null);
    const signature = JSON.stringify([link, state.local, language]);
    if (!link || row.dataset.signature === signature) return;
    row.dataset.signature = signature;
    const address = ip + ':' + port;
    const a = $('joinLink');
    a.setAttribute('href', link);
    a.classList.toggle('hidden', state.local !== false);
    $('joinLinkNote').classList.toggle('hidden', state.local !== false);
    $('joinLinkNote').textContent = t('join.linkNote', { address });
    const box = $('joinQrBox');
    box.classList.toggle('hidden', state.local !== true);
    const qr = $('joinQr');
    qr.textContent = '';
    const svg = state.local === true ? qrImage(link, t('join.qrLabel', { address })) : null;
    if (svg) qr.append(svg, el('span', { class: 'alt' }, t('join.qrNote')), el('span', { class: 'alt mono' }, address));
  }

  // ------------------------------------------------------------ QR code
  // A small QR encoder (ISO/IEC 18004) for the panel address and the "Add to Minecraft" link: byte mode, error correction
  // level M, versions 1–10 (up to 213 bytes). Returns the module matrix (arrays of rows; 1 = dark), or null if it does not fit.
  // Without a mask, the mask with the lowest penalty score of the standard is chosen. tests\ui\test-qr.js reads every symbol back.
  function qrMatrix(text, mask) {
    // Level M per version: [correction codewords per block, [block count, data codewords per block], ...]
    const BLOCK = [null, [10, [1, 16]], [16, [1, 28]], [26, [1, 44]], [18, [2, 32]], [24, [2, 43]],
      [16, [4, 27]], [18, [4, 31]], [22, [2, 38], [2, 39]], [22, [3, 36], [2, 37]], [26, [4, 43], [1, 44]]];
    const ALIGN = [null, [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50]];
    const bytes = Array.from(new TextEncoder().encode(text));
    const sizesOf = (v) => [].concat(...BLOCK[v].slice(1).map(([count, size]) => new Array(count).fill(size)));
    const capacityOf = (v) => sizesOf(v).reduce((a, b) => a + b, 0);
    const lengthBits = (v) => (v <= 9 ? 8 : 16);
    let s = 1;
    while (s <= 10 && 4 + lengthBits(s) + bytes.length * 8 > capacityOf(s) * 8) s++;
    if (s > 10) return null;
    const ecCount = BLOCK[s][0];
    const sizes = sizesOf(s);
    const capacity = capacityOf(s);

    // Data: mode 0100, length (8 bits, 16 from version 10), bytes, up to 4 zero bits, pad to a byte, pad bytes EC 11.
    const bits = [];
    const write = (value, length) => {
      for (let i = length - 1; i >= 0; i--) bits.push((value >>> i) & 1);
    };
    write(4, 4);
    write(bytes.length, lengthBits(s));
    for (const b of bytes) write(b, 8);
    write(0, Math.min(4, capacity * 8 - bits.length));
    while (bits.length % 8) bits.push(0);
    const data = [];
    for (let i = 0; i < bits.length; i += 8) data.push(bits.slice(i, i + 8).reduce((a, b) => a * 2 + b, 0));
    for (let p = 0xec; data.length < capacity; p ^= 0xec ^ 0x11) data.push(p);

    // Reed-Solomon error correction bytes: GF(256), reducing polynomial 0x11d, generator roots 2^0 ... 2^(n-1).
    const us = [];
    const log = [];
    for (let i = 0, x = 1; i < 255; i++, x = (x << 1) ^ (x & 128 ? 0x11d : 0)) {
      us[i] = x;
      log[x] = i;
    }
    const gfMul = (a, b) => (a && b ? us[(log[a] + log[b]) % 255] : 0);
    let generator = [1];
    for (let i = 0; i < ecCount; i++) {
      const y = generator.concat(0);
      for (let j = 1; j < y.length; j++) y[j] ^= gfMul(generator[j - 1], us[i]);
      generator = y;
    }
    const correction = (v) => {
      const k = v.concat(new Array(ecCount).fill(0));
      for (let i = 0; i < v.length; i++) {
        const c = k[i];
        if (c) for (let j = 0; j < generator.length; j++) k[i + j] ^= gfMul(generator[j], c);
      }
      return k.slice(v.length);
    };
    // Blocks (the longer ones last), interleaved codeword by codeword; a shorter block is skipped once it has run out.
    const blocks = [];
    for (let b = 0, at = 0; b < sizes.length; at += sizes[b], b++) blocks.push(data.slice(at, at + sizes[b]));
    const ecBlocks = blocks.map(correction);
    const codes = [];
    for (let i = 0; i < Math.max(...sizes); i++) for (const v of blocks) if (i < v.length) codes.push(v[i]);
    for (let i = 0; i < ecCount; i++) for (const e of ecBlocks) codes.push(e[i]);

    // Fixed patterns: three finder patterns (with their light separators), timing lines, alignment patterns.
    const n = 17 + 4 * s;
    const m = Array.from({ length: n }, () => new Array(n).fill(0));
    const fixed = Array.from({ length: n }, () => new Array(n).fill(false));
    const place = (r, c, v) => {
      m[r][c] = v ? 1 : 0;
      fixed[r][c] = true;
    };
    for (const [r0, c0] of [[0, 0], [0, n - 7], [n - 7, 0]]) {
      for (let r = -1; r <= 7; r++) {
        for (let c = -1; c <= 7; c++) {
          const d = Math.max(Math.abs(r - 3), Math.abs(c - 3));
          if (r0 + r >= 0 && r0 + r < n && c0 + c >= 0 && c0 + c < n) place(r0 + r, c0 + c, d !== 2 && d !== 4);
        }
      }
    }
    for (let i = 8; i < n - 8; i++) {
      place(6, i, i % 2 === 0);
      place(i, 6, i % 2 === 0);
    }
    const centres = ALIGN[s];
    const last = centres[centres.length - 1];
    for (const ar of centres) {
      for (const ac of centres) {
        if ((ar === 6 && ac === 6) || (ar === 6 && ac === last) || (ar === last && ac === 6)) continue;   // the finder corners
        for (let r = -2; r <= 2; r++) {
          for (let c = -2; c <= 2; c++) place(ar + r, ac + c, Math.max(Math.abs(r), Math.abs(c)) !== 1);
        }
      }
    }
    // Version information (version 7 and up: 6 bits and BCH(18,6), generator 0x1f25) in two 3x6 blocks.
    if (s >= 7) {
      let r = s;
      for (let i = 0; i < 12; i++) r = (r << 1) ^ ((r >>> 11) * 0x1f25);
      const v = (s << 12) | r;
      for (let i = 0; i < 18; i++) {
        const bit = (v >>> i) & 1;
        place(Math.floor(i / 3), n - 11 + (i % 3), bit);
        place(n - 11 + (i % 3), Math.floor(i / 3), bit);
      }
    }
    // Format info (level M = 00 and mask, BCH(15,5), XOR 0x5412) in two copies; plus the always-dark module.
    const writeFormatted = (k) => {
      let r = k;
      for (let i = 0; i < 10; i++) r = (r << 1) ^ ((r >>> 9) * 0x537);
      const b = ((k << 10) | r) ^ 0x5412;
      const bit = (i) => (b >>> i) & 1;
      for (let i = 0; i < 6; i++) place(i, 8, bit(i));
      place(7, 8, bit(6));
      place(8, 8, bit(7));
      place(8, 7, bit(8));
      for (let i = 9; i < 15; i++) place(8, 14 - i, bit(i));
      for (let i = 0; i < 8; i++) place(8, n - 1 - i, bit(i));
      for (let i = 8; i < 15; i++) place(n - 15 + i, 8, bit(i));
      place(n - 8, 8, 1);
    };
    writeFormatted(0);

    // Data bits: from the bottom right, in two-column strips going up/down (column 6 is skipped).
    let i = 0;
    for (let right = n - 1; right >= 1; right -= 2) {
      if (right === 6) right = 5;
      const up = ((right + 1) & 2) === 0;
      for (let d = 0; d < n; d++) {
        const r = up ? n - 1 - d : d;
        for (let c = right; c > right - 2; c--) {
          if (fixed[r][c]) continue;
          m[r][c] = i < codes.length * 8 ? (codes[i >>> 3] >>> (7 - (i & 7))) & 1 : 0;
          i++;
        }
      }
    }

    const MASK = [
      (r, c) => (r + c) % 2 === 0,
      (r) => r % 2 === 0,
      (r, c) => c % 3 === 0,
      (r, c) => (r + c) % 3 === 0,
      (r, c) => (Math.floor(r / 2) + Math.floor(c / 3)) % 2 === 0,
      (r, c) => (r * c) % 2 + (r * c) % 3 === 0,
      (r, c) => ((r * c) % 2 + (r * c) % 3) % 2 === 0,
      (r, c) => ((r + c) % 2 + (r * c) % 3) % 2 === 0
    ];
    const apply = (k) => {
      for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (!fixed[r][c] && MASK[k](r, c)) m[r][c] ^= 1;
    };
    // Penalty: runs of 5+ same color, 2x2 same-color blocks, 1:1:3:1:1 finder-like runs, dark ratio.
    const PATTERN = [1, 0, 1, 1, 1, 0, 1];
    const penalty = () => {
      let p = 0;
      let dark = 0;
      for (let a = 0; a < n; a++) {
        for (const horizontal of [true, false]) {
          const v = (b) => (b < 0 || b >= n ? 0 : horizontal ? m[a][b] : m[b][a]);
          let length = 1;
          for (let b = 1; b <= n; b++) {
            if (b < n && v(b) === v(b - 1)) length++;
            else {
              if (length >= 5) p += length - 2;
              length = 1;
            }
          }
          for (let b = 0; b + 7 <= n; b++) {
            if (!PATTERN.every((x, k) => v(b + k) === x)) continue;
            const on = (start) => [0, 1, 2, 3].every((k) => v(start + k) === 0);
            if (on(b - 4) || on(b + 7)) p += 40;
          }
        }
        for (let b = 0; b < n; b++) {
          dark += m[a][b];
          if (a + 1 < n && b + 1 < n && m[a][b] === m[a][b + 1] && m[a][b] === m[a + 1][b] && m[a][b] === m[a + 1][b + 1]) p += 3;
        }
      }
      return p + Math.floor(Math.abs(dark * 20 / (n * n) - 10)) * 10;
    };
    if (mask == null) {
      let best = Infinity;
      for (let k = 0; k < 8; k++) {
        apply(k);
        writeFormatted(k);
        const p = penalty();
        if (p < best) {
          best = p;
          mask = k;
        }
        apply(k);
      }
    }
    apply(mask);
    writeFormatted(mask);
    return m;
  }

  // ------------------------------------------------------------ Login (phone access)

  // A user who opens the panel from a phone without a session sees the PIN screen instead of the panel.
  // reason: 'start' (while the page opens), 'session' (a 401 came later), 'off' (phone access is off). The form is always
  // usable: while access is off, login returns an error with the panel's reason, and once access is on the user can sign in.
  function showLogin(reason) {
    const first = !state.loginRequired;
    state.loginRequired = true;
    document.body.classList.add('login-mode');
    $('login').classList.remove('hidden');
    writeLoginTitle();
    const question = $('question');
    if (question.open) question.close();
    if (!first) return;
    const off = reason === 'off';
    state.loginReason = reason;
    writeLoginDescription();
    $('loginError').textContent = '';
    if (!off) $('inputPin').focus();
  }

  function writeLoginTitle() {
    document.title = t('page.title') + ' · ' + t('login.button');
  }

  function writeLoginDescription() {
    const reason = state.loginReason;
    $('loginDescription').textContent = reason === 'off' ? t('login.off')
      : reason === 'session' ? t('login.session')
      : t('login.initial');
  }

  // ------------------------------------------------------------ Tasks

  const playerSignature = (d) => array(d && d.players).map((o) => o.name).join('\n');

  const statusTask = task(async () => {
    let d;
    try {
      d = await apiGet('/api/status');
    } catch (e) {
      if (!e.loginRequired) {
        state.disconnected++;
        if (state.disconnected === 2) renderStatus();
      }
      throw e;
    }
    const previous = state.status;
    const reconnected = state.disconnected >= 2;
    state.disconnected = 0;
    state.status = d;
    if (d.internet) state.tunnel = d.internet;
    // If the panel restarted it may be a new version: a panel that did not know internet join is asked once more.
    if (reconnected && state.internetUnsupported) state.pollInternet = true;
    state.oldSession = d.oldSession && d.status === 'off' ? state.oldSession + 1 : 0;
    if (!d.maintenanceRunning && !state.busy.has('restoring')) state.backLoaded = null;
    renderStatus();
    const changed = !previous || reconnected || previous.status !== d.status || previous.edition !== d.edition ||
      previous.updateRunning !== d.updateRunning || !!previous.maintenanceRunning !== !!d.maintenanceRunning;
    if (changed) {
      playerTask.now();
      worldTask.now();
      packTask.now();
      backupTask.now();
      versionTask.now();
      logTask.now();
      settingTask.now();
      managementTask.now();
      allowlistTask.now();
      internetTask.now();
      if (state.local) phoneTask.now();
      if (d.status === 'running') loadRules(false);
      else state.rules = null;
    } else {
      if (playerSignature(previous) !== playerSignature(d)) {
        playerTask.now();
        positionTask.now();
        allowlistTask.now();   // "Known players" and the xuids the server wrote to the list may have changed
      }
      if (!!previous.allowlistEnabled !== !!d.allowlistEnabled) allowlistTask.now();
      if (previous.autoShutdownMinutes !== d.autoShutdownMinutes) managementTask.now();
      // Internet join turned on/off or the tunnel state changed: the poll interval (2/15 s) is reset too.
      const oldInternet = previous.internet || {};
      const newInternet = d.internet || {};
      if (oldInternet.status !== newInternet.status || !!oldInternet.on !== !!newInternet.on) internetTask.now();
    }
  }, () => (state.disconnected ? 3000 : document.hidden ? 10000 : 2000));

  const logTask = task(async () => {
    if (document.hidden && state.log.position >= 0) return;
    const r = await apiGet('/api/log?file=' + encodeURIComponent(state.log.file) + '&position=' + state.log.position);
    if (!r.file) {
      if (!state.log.empty) {
        addLog([], true);
        state.log = { file: '', position: -1, empty: true };
      }
      return;
    }
    const lines = array(r.lines);
    if (r.fromStart || lines.length) addLog(lines, r.fromStart);
    state.log = { file: r.file, position: r.position, empty: false };
  }, () => (document.hidden ? 5000 : 1500));

  const playerTask = task(async () => {
    if (document.hidden && state.history.length) return;
    const r = await apiGet('/api/players');
    state.history = array(r.players);
    renderHistory();
  }, () => 10000);

  // Player positions are requested only while the panel is open and someone is online (no load on the server).
  const positionTask = task(async () => {
    if (document.hidden || !serverReady() || !array(state.status.players).length) return;
    await apiPost('/api/positions', {});
    setTimeout(() => statusTask.now(), 800);
  }, () => 4000);

  const worldTask = task(async () => {
    if (document.hidden && state.worlds) return;
    state.worlds = await apiGet('/api/worlds');
    renderWorld();
    renderPacks();
  }, () => 30000);

  const packTask = task(async () => {
    if (document.hidden && state.packs) return;
    const world = state.packWorld ? '?world=' + encodeURIComponent(state.packWorld) : '';
    state.packs = await apiGet('/api/packs' + world);
    renderPacks();
  }, () => 60000);

  // The Java server's check runs in the background (checking: true): the version is then read every 2 s until it is over.
  const versionChecking = () => !!(state.version && state.version.checking);
  const versionTask = task(async () => {
    if (document.hidden && state.version && !updateRunning() && !versionChecking()) return;
    state.version = await apiGet('/api/version');
    renderVersion();
    renderGeyser();
    reportVersionCheck();
  }, () => (updateRunning() ? 1500 : versionChecking() ? 2000 : 300000));

  // "Check now" was pressed: the result is reported (and the button given back) once the check is over.
  let versionCheckAsked = false;
  function reportVersionCheck() {
    const v = state.version;
    if (!versionCheckAsked || !v || v.checking) return;
    versionCheckAsked = false;
    const b = $('btnCheckVersion');
    b.disabled = false;
    b.textContent = t('version.check');
    if (v.error) return;
    const java = v.edition === 'java';
    const newer = !java ? (v.updateAvailable ? v.stable : null)
      : v.updateAvailable ? 'Paper ' + v.installedMinecraft + ' #' + v.latestBuild
      : v.upgradeAvailable ? 'Minecraft ' + v.latestMinecraft : null;
    report(newer ? t('version.newAvailable', { version: newer }) : t('version.upToDateVersion', { version: v.installed || '?' }));
  }

  const backupTask = task(async () => {
    if (document.hidden && state.backups) return;
    state.backups = await apiGet('/api/backups');
    renderBackup();
    cloudTask.now();
  }, () => 30000);

  // Cloud accounts (GET /api/cloud): every 2 s while a sign-in waits in the browser or an upload runs, otherwise with the backups.
  const cloudBusy = () => !!(state.cloud && (state.cloud.signinPending || state.cloud.workerRunning));
  const cloudTask = task(async () => {
    if (document.hidden && state.cloud) return;
    const before = cloudBusy();
    state.cloud = await apiGet('/api/cloud');
    renderCloud();
    if (before && !cloudBusy()) { backupTask.now(); managementTask.now(); }
  }, () => (cloudBusy() ? 2000 : 30000));

  const settingTask = task(async () => {
    if (document.hidden && state.settings) return;
    state.settings = await apiGet('/api/settings');
    renderSetting(false);
  }, () => 60000);

  const managementTask = task(async () => {
    if (document.hidden && state.management) return;
    state.management = await apiGet('/api/management');
    // The language may have been changed elsewhere (e.g. from a phone or the panel on the computer).
    const a = state.management && state.management.values;
    if (settingExists(a, 'Language') && !state.busy.has('language')) languageChanged(a.Language);
    renderManagement(false);
    if (state.local && !state.syncFolders) await loadSyncFolders();
    if (state.local && settingExists(a, 'world3dPackPath')) await world3dAtlasNote();
  }, () => 60000);

  // Settings: state of the texture atlas of the chosen pack (GET /api/world3d), only on the server computer.
  async function world3dAtlasNote() {
    let w = null;
    try { w = await apiGet('/api/world3d'); } catch (e) { /* shown again on the next round */ }
    let text = null;
    if (w && w.packSet) {
      if (w.atlas) text = t('management.world3dAtlas', { name: String(w.atlas.name || ''), version: String(w.atlas.version || ''), count: Number(w.atlas.count) || 0 });
      else if (w.building) text = t('management.world3dAtlasBuilding');
      else if (w.error) text = t('management.world3dAtlasError', { error: String(w.error) });
    }
    $('noteWorld3dAtlas').classList.toggle('hidden', !text);
    $('noteWorld3dAtlas').textContent = text || '';
  }

  // Skipped while a list operation runs; the operation re-reads the list itself when done.
  const allowlistTask = task(async () => {
    if ((document.hidden && state.allowlist) || state.busy.has('allowlist')) return;
    try {
      state.allowlist = await apiGet('/api/allowlist');
      state.allowlistError = false;
    } catch (e) {
      state.allowlistError = true;
      throw e;
    } finally {
      renderAllowlist();
    }
  }, () => 30000);

  // Phone access info; requested only on the server computer. Skipped while an operation runs. While access is on it is
  // polled every 5 seconds since phones may sign in (session count), every 30 seconds while off.
  // If the panel's old version does not know this endpoint (404) the card is hidden.
  const phoneTask = task(async () => {
    if (!state.local || state.phoneUnsupported || state.busy.has('phone') || (document.hidden && state.phone)) return;
    try {
      state.phone = await apiGet('/api/phone');
      state.phoneError = false;
    } catch (e) {
      if (e.code === 404) state.phoneUnsupported = true;
      else state.phoneError = true;
      throw e;
    } finally {
      renderPhone();
    }
  }, () => (state.phone && state.phone.on ? 5000 : 30000));

  // Internet join: polled every 2 seconds while a setup operation runs or the link is being prepared, otherwise every 15
  // seconds (the tunnel state also comes with /api/status). Skipped while a request runs; waits while the page is hidden.
  // If the panel's old version does not know this endpoint (404) the card is hidden and polling stops; tried once more when the panel reconnects.
  const internetTask = task(async () => {
    if (state.busy.has('internet') || (state.internetUnsupported && !state.pollInternet)) return;
    if (document.hidden && state.internet && !state.pollInternet) return;
    state.pollInternet = false;
    try {
      applyInternet(await apiGet('/api/internet'));
      state.internetUnsupported = false;
    } catch (e) {
      if (e.code === 404) state.internetUnsupported = true;
      else if (!e.loginRequired) state.internetError = true;
      throw e;
    } finally {
      renderInternet();
    }
  }, () => (state.internetUnsupported ? 600000 : internetFastPoll() ? 2000 : 15000));

  function internetFastPoll() {
    const k = state.internet && state.internet.setup;
    const tunnelState = tunnelInfo();
    return !!(k && k.running) || !!state.internetWatched || (!!tunnelState && tunnelState.status === 'connecting');
  }

  // ------------------------------------------------------------ Events

  $('btnStart').addEventListener('click', async () => {
    state.busy.add('start');
    updateButtons();
    try {
      await action('/api/start', {});
    } finally {
      state.busy.delete('start');
      updateButtons();
      logTask.now();
    }
  });

  $('btnBackupNow').addEventListener('click', async () => {
    if (state.busy.has('backupNow')) return;
    state.busy.add('backupNow');
    renderLiveBackup();
    try {
      await action('/api/backup/now', {});
    } finally {
      state.busy.delete('backupNow');
      renderLiveBackup();
    }
  });

  $('btnStop').addEventListener('click', async () => {
    const n = state.status ? array(state.status.players).length : 0;
    // If the power plan setting is off (ChangePowerPlan: false) power settings are not mentioned. An older panel that does not
    // know the setting always switches the power plan.
    const y = state.management && state.management.values;
    const power = !(y && y.ChangePowerPlan === false);
    const text = n ? t('stop.withPlayers', { n }) : t('stop.empty') + (power ? t('stop.power') : '');
    if (!await ask(t('stop.question'), text, t('button.stop'), true)) return;
    state.busy.add('stop');
    updateButtons();
    try {
      await action('/api/stop', {});
    } finally {
      state.busy.delete('stop');
      updateButtons();
      logTask.now();
    }
  });

  $('btnDiagnostics').addEventListener('click', () => {
    runDiagnostics();
    $('cardDiagnostics').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
  });
  $('btnDiagnosticsAgain').addEventListener('click', runDiagnostics);
  $('btnDiagnosticsFix').addEventListener('click', fixConnection);
  $('btnDiagnosticsClose').addEventListener('click', () => $('cardDiagnostics').classList.add('hidden'));

  $('btnCopy').addEventListener('click', () => {
    const ip = state.status && addressOrder(array(state.status.ip))[0];
    if (ip) copy(ip, t('phone.addressCopied', { address: ip }));
  });

  $('formCommand').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('inputCommand');
    const command = g.value.trim();
    if (!command) return;
    const plain = command.replace(/^\//, '').trim().toLowerCase();
    if (plain === 'stop' || plain === 'stop') {
      const done = await ask(t('stop.question'), t('stop.commandText'), t('button.stop'), true);
      if (!done) return;
    }
    if (state.commands[state.commands.length - 1] !== command) state.commands.push(command);
    if (state.commands.length > 50) state.commands.shift();
    state.commandQueue = -1;
    const s = await action('/api/command', { command }, true);
    if (s.done) g.value = '';
    setTimeout(() => logTask.now(), 350);
  });

  $('inputCommand').addEventListener('keydown', (e) => {
    const k = state.commands;
    if (!k.length || (e.key !== 'ArrowUp' && e.key !== 'ArrowDown')) return;
    e.preventDefault();
    if (e.key === 'ArrowUp') {
      state.commandQueue = state.commandQueue < 0 ? k.length - 1 : Math.max(0, state.commandQueue - 1);
      e.target.value = k[state.commandQueue];
    } else if (state.commandQueue >= 0) {
      state.commandQueue++;
      if (state.commandQueue >= k.length) {
        state.commandQueue = -1;
        e.target.value = '';
      } else {
        e.target.value = k[state.commandQueue];
      }
    }
  });

  $('formMessage').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('inputMessage');
    const text = g.value.trim();
    if (!text) return;
    const s = await action('/api/message', { text });
    if (s.done) g.value = '';
    setTimeout(() => logTask.now(), 350);
  });

  $('formWorld').addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = e.currentTarget;
    const data = {
      name: f.elements.namedItem('name').value.trim(),
      seed: f.elements.namedItem('seed').value.trim(),
      mode: f.elements.namedItem('mode').value,
      difficulty: f.elements.namedItem('difficulty').value
    };
    if (isJava()) data.levelType = f.elements.namedItem('levelType').value;
    state.busy.add('world');
    renderWorld();
    try {
      const s = await action('/api/world/new', data);
      if (s.done) {
        f.reset();
        $('newWorld').open = false;
      }
    } finally {
      state.busy.delete('world');
      renderWorld();
      worldTask.now();
    }
  });

  $('formImport').addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = e.currentTarget;
    const file = f.elements.namedItem('file').files[0];
    if (!file) {
      report(t('transfer.chooseFile'), true);
      return;
    }
    if (file.size > WORLD_UPLOAD_LIMIT) {
      report(t('transfer.tooLarge'), true);
      return;
    }
    const activate = f.elements.namedItem('activate').checked && serverOff();
    state.busy.add('transfer');
    state.busy.add('importing');
    renderWorld();
    try {
      const s = await uploadFile('/api/world/import' + (activate ? '?activate=1' : ''), file);
      report(s.message, !s.done);
      if (s.done) {
        f.reset();
        $('importWorld').open = false;
      }
    } catch (err) {
      if (!err.loginRequired) report(t('common.requestError'), true);
    } finally {
      state.busy.delete('transfer');
      state.busy.delete('importing');
      renderWorld();
      worldTask.now();
      statusTask.now();
    }
  });

  $('formImportBackup').addEventListener('submit', (e) => {
    e.preventDefault();
    importBackup(e.currentTarget);
  });

  $('packsWorld').addEventListener('change', (e) => {
    state.packWorld = e.currentTarget.value;
    packTask.now();
  });

  $('formPack').addEventListener('submit', async (e) => {
    e.preventDefault();
    const f = e.currentTarget;
    const file = f.elements.namedItem('file').files[0];
    if (!file) {
      report(t('transfer.chooseFile'), true);
      return;
    }
    if (file.size > PACK_UPLOAD_LIMIT) {
      report(t('packs.tooLarge'), true);
      return;
    }
    state.busy.add('packUpload');
    try {
      await packOperation(async () => {
        try {
          const s = await uploadFile('/api/packs/upload?file=' + encodeURIComponent(file.name), file);
          report(s.message, !s.done);
          if (s.done) {
            f.reset();
            $('packUpload').open = false;
          }
        } catch (err) {
          if (!err.loginRequired) report(t('common.requestError'), true);
        }
      });
    } finally {
      state.busy.delete('packUpload');
      renderPacks();
    }
  });

  $('btnCheckVersion').addEventListener('click', async (e) => {
    const b = e.currentTarget;
    b.disabled = true;
    b.textContent = t('version.checking');
    try {
      state.version = await apiGet('/api/version?refresh=1');
      versionCheckAsked = true;
      renderVersion();
      renderGeyser();
      reportVersionCheck();
      if (versionCheckAsked) setTimeout(() => versionTask.now(), 2000);
    } catch (err) {
      versionCheckAsked = false;
      report(t('version.fetchFailed'), true);
      b.disabled = false;
      b.textContent = t('version.check');
    }
  });

  // Quick command buttons: commands in data-command are separated by "|".
  $('cardCommands').addEventListener('click', async (e) => {
    const b = e.target.closest('button[data-command], button[data-difficulty]');
    if (!b || b.disabled) return;
    b.dataset.waiting = '1';
    b.disabled = true;
    try {
      if (b.dataset.difficulty) {
        const z = b.dataset.difficulty;
        const s = await saveSetting({ difficulty: z }, true);
        if (s.done) {
          report(t('settings.difficultyNotification', { z: difficultyName(z) }));
          $('formSetting').elements.namedItem('difficulty').value = z;
        }
      } else {
        // data-notification is the key of the text to show; data-command-java holds the Java server's form of the command.
        const command = isJava() && b.dataset.commandJava ? b.dataset.commandJava : b.dataset.command;
        await sendCommand(command.split('|'), b.dataset.notification ? t(b.dataset.notification) : null);
      }
    } finally {
      delete b.dataset.waiting;
      updateButtons();
    }
  });

  $('btnRefreshRules').addEventListener('click', () => loadRules(true));

  $('btnEditionBedrock').addEventListener('click', () => switchEdition('bedrock'));
  $('btnEditionJava').addEventListener('click', () => switchEdition('java'));

  $('geyserEnabled').addEventListener('change', (e) => setGeyser(e.currentTarget.checked));
  $('btnGeyserUpdate').addEventListener('click', () => setGeyser(true));

  $('formJavaSetup').addEventListener('submit', async (e) => {
    e.preventDefault();
    if (state.busy.has('javaSetup') || !state.local) return;
    if (!$('javaEula').checked) {
      report(t('javaSetup.eulaRequired'), true);
      return;
    }
    state.busy.add('javaSetup');
    renderJavaSetup();
    try {
      await action('/api/java/setup', { acceptEula: true, memoryMB: Number($('javaMemory').value) });
    } finally {
      state.busy.delete('javaSetup');
      versionTask.now();
      statusTask.now();
    }
  });

  const settingForm = $('formSetting');
  const settingChanged = () => {
    state.settingDirty = true;
    settingButtons();
  };
  settingForm.addEventListener('input', settingChanged);
  settingForm.addEventListener('change', settingChanged);

  $('btnSettingsRevert').addEventListener('click', () => {
    state.settingDirty = false;
    renderSetting(true);
  });

  settingForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!settingForm.reportValidity()) return;
    const old = (state.settings && state.settings.values) || {};
    const values = {};
    for (const name of settingFields()) {
      const g = settingForm.elements.namedItem(name);
      if (!g || (name === 'pvp' && !('pvp' in old))) continue;
      const v = g.type === 'checkbox' ? g.checked : g.value.trim();
      if (String(v) !== String(old[name])) values[name] = v;
    }
    if (!Object.keys(values).length) {
      state.settingDirty = false;
      renderSetting(true);
      report(t('common.noChanges'));
      return;
    }
    if (values['default-player-permission-level'] === 'operator') {
      const done = await ask(t('settings.operatorQuestion'), t('settings.operatorText'), t('player.makeOperator'), true);
      if (!done) return;
    }
    const s = await saveSetting(values, false);
    if (s.done) {
      state.settingDirty = false;
      settingButtons();
    }
  });

  const managementForm = $('formManagement');
  // Scheduled stop time: HH:MM, 00:00-23:59 (the panel and the scripts use the same rule).
  const STOP_TIME = /^([01][0-9]|2[0-3]):[0-5][0-9]$/;
  const managementChanged = (e) => {
    if (e.target === $('selectLanguage') || e.target === $('inputBackupFolder')) return;   // the language is saved right away; a folder counts once added
    state.managementDirty = true;
    scheduledStopRow();
    minimapRow();
    autoUpdateRow();
    sampleRow();
    managementButtons();
  };
  managementForm.addEventListener('input', managementChanged);
  managementForm.addEventListener('change', managementChanged);

  $('btnAddBackupFolder').addEventListener('click', addBackupFolder);
  $('inputBackupFolder').addEventListener('keydown', (e) => {
    if (e.key === 'Enter') {
      e.preventDefault();
      addBackupFolder();
    }
  });

  $('btnManagementRevert').addEventListener('click', () => {
    state.managementDirty = false;
    renderManagement(true);
  });

  managementForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (!managementForm.reportValidity()) return;
    const f = managementForm.elements;
    const text = f.namedItem('welcomeText').value.trim();
    if (!text) {
      report(t('management.welcomeEmpty'), true);
      return;
    }
    const scheduledOn = f.namedItem('scheduledStopEnabled').checked;
    const stopTime = f.namedItem('scheduledStopTime').value;
    if (scheduledOn && !STOP_TIME.test(stopTime)) {
      report(t('management.scheduledStopInvalid'), true);
      return;
    }
    const mins = f.namedItem('autoShutdownMinutes').value;
    const newValue = {
      autoShutdownMinutes: mins === '' ? null : Number(mins),
      scheduledStopEnabled: scheduledOn,
      scheduledStopTime: STOP_TIME.test(stopTime) ? stopTime : null,
      welcomeEnabled: f.namedItem('welcomeEnabled').checked,
      welcomeText: text,
    };
    const old = (state.management && state.management.values) || {};
    // Backup folders: only changed on the server computer (the list is hidden on phones and the panel refuses it from them).
    const foldersChanged = state.local && JSON.stringify(state.backupFolders) !== JSON.stringify(backupFoldersOf(old));
    if (settingExists(old, 'ChangePowerPlan')) newValue.ChangePowerPlan = f.namedItem('ChangePowerPlan').checked;
    // Only changed on the server computer (the checkbox is hidden on phones and the panel refuses it from them).
    if (state.local && settingExists(old, 'updateCheckEnabled')) newValue.updateCheckEnabled = f.namedItem('updateCheckEnabled').checked;
    // Automatic server updates (server computer only); turning them on is confirmed (a Bedrock update cannot be undone).
    if (state.local && settingExists(old, 'autoUpdateEnabled')) {
      newValue.autoUpdateEnabled = f.namedItem('autoUpdateEnabled').checked;
      if (newValue.autoUpdateEnabled && old.autoUpdateEnabled !== true &&
          !await ask(t('management.autoUpdateQuestion'), t('management.autoUpdateQuestionText'), t('management.autoUpdateTurnOn'))) return;
      if (settingExists(old, 'autoUpdateRestartEnabled')) {
        newValue.autoUpdateRestartEnabled = f.namedItem('autoUpdateRestartEnabled').checked;
        newValue.autoUpdateRestartMinutes = Number(f.namedItem('autoUpdateRestartMinutes').value);
      }
    }
    // Player statistics (server computer only: whether this computer records who plays when).
    if (state.local && settingExists(old, 'playerStatsEnabled')) newValue.playerStatsEnabled = f.namedItem('playerStatsEnabled').checked;
    // Crash auto-restart (server computer only: it makes the server start again by itself).
    if (state.local && settingExists(old, 'crashRestartEnabled')) newValue.crashRestartEnabled = f.namedItem('crashRestartEnabled').checked;
    if (state.local && settingExists(old, 'positionSampleMs')) newValue.positionSampleMs = Number(f.namedItem('positionSampleMs').value);
    // Backups while running (server computer only: they pause the world saves and use this computer's disk); sent as a number.
    if (state.local && settingExists(old, 'runningBackupHours')) newValue.runningBackupHours = Number(f.namedItem('runningBackupHours').value);
    // The world map settings too (server computer only).
    if (state.local && settingExists(old, 'minimapEnabled')) {
      newValue.minimapEnabled = f.namedItem('minimapEnabled').checked;
      newValue.minimapIntervalMinutes = Number(f.namedItem('minimapIntervalMinutes').value);
    }
    if (state.local && settingExists(old, 'world3dPackPath')) newValue.world3dPackPath = f.namedItem('world3dPackPath').value.trim();
    // Java server memory (the row is shown only for the Java server).
    if (isJava() && settingExists(old, 'javaMemoryMB')) newValue.javaMemoryMB = Number(f.namedItem('javaMemoryMB').value);
    const values = {};
    for (const [k, v] of Object.entries(newValue)) {
      if (v != null && v !== old[k]) values[k] = v;
    }
    if (foldersChanged) values.backupFolders = state.backupFolders.slice();
    if (!Object.keys(values).length) {
      state.managementDirty = false;
      renderManagement(true);
      report(t('common.noChanges'));
      return;
    }
    state.busy.add('management');
    managementButtons();
    try {
      const s = await action('/api/management', { values });
      if (s.done) state.managementDirty = false;
    } finally {
      state.busy.delete('management');
      managementButtons();
      managementTask.now();
      mapTask.now();
    }
  });

  $('allowlistEnabled').addEventListener('change', async (e) => {
    const on = e.currentTarget.checked;
    // Keep the switch where the user left it even if the status refreshes while the question dialog is open.
    state.busy.add('allowlist');
    renderAllowlist();
    let confirm = true;
    try {
      if (on) confirm = await allowlistEnableConfirm();
    } finally {
      state.busy.delete('allowlist');
    }
    if (!confirm) {
      renderAllowlist();
      return;
    }
    await allowlistOperation(() => action('/api/allowlist/enable', { on }));
  });

  $('formAllowlist').addEventListener('submit', async (e) => {
    e.preventDefault();
    if (state.busy.has('allowlist')) return;
    const g = $('inputAllowlist');
    const name = g.value.trim();
    if (!name) return;
    if (isJava() ? !javaNameOk(name) : name.length > 32 || !PLAYER_NAME.test(name)) {
      report(isJava() && bedrockPrefix() ? t('allowlist.nameRuleGeyser', { prefix: bedrockPrefix() }) : t(isJava() ? 'allowlist.nameRuleJava' : 'allowlist.nameRule'), true);
      return;
    }
    const s = await addAllowlist(name);
    if (s && s.done) g.value = '';
  });

  $('btnAddAll').addEventListener('click', () => allowlistOperation(async () => {
    const names = array(state.allowlist && state.allowlist.known).map((x) => x && x.name).filter(Boolean);
    let added = 0;
    const problems = [];
    for (const name of names) {
      let s;
      try {
        s = await apiPost('/api/allowlist/add', { name });
      } catch (err) {
        problems.push(t('allowlist.requestSendFailed', { name }));
        break;
      }
      if (s.done) added++;
      else problems.push(name + ': ' + (s.message || t('allowlist.addFailed')));
    }
    if (added) report(t('allowlist.added', { n: added }));
    if (problems.length) report(t('allowlist.notAdded', { list: problems.join(' · ') }), true);
    statusTask.now();
  }));

  // Only digits can be typed in the PIN fields.
  for (const id of ['inputPin', 'inputPin1', 'inputPin2']) {
    $(id).addEventListener('input', (e) => {
      const g = e.currentTarget;
      const clean = g.value.replace(/\D/g, '');
      if (clean !== g.value) g.value = clean;
    });
  }

  $('phoneEnabled').addEventListener('change', async (e) => {
    const box = e.currentTarget;
    const on = box.checked;
    const phone = state.phone;
    if (!phone || state.busy.has('phone')) {
      box.checked = !on;
      return;
    }
    const body = { on };
    if (on) {
      // If a PIN was typed in the PIN fields (first time or while changing the PIN) it is saved together with turning on;
      // if it were ignored the old PIN would stay valid. Without a PIN one must be typed first.
      const p1 = $('inputPin1').value;
      const p2 = $('inputPin2').value;
      const error = p1 || p2 ? pinError(p1, p2) : phone.hasPin ? null : t('phone.pinFirst');
      if (error) {
        box.checked = false;
        report(error, true);
        $('inputPin1').focus();
        return;
      }
      if (p1) body.pin = p1;
    }
    state.busy.add('phone');
    renderPhone();
    let confirm = false;
    try {
      confirm = on
        ? await ask(t('phone.enableQuestion'),
          t('phone.enableText') +
          (phone.hasPin && body.pin ? t('phone.enableTextPin') : '') +
          (phone.rule ? '' : t('phone.enableTextRule')) +
          t('phone.enableTextEnd'), t('common.enable'))
        : await ask(t('phone.disableQuestion'), t('phone.disableText'), t('common.closeButton'));
    } finally {
      state.busy.delete('phone');
    }
    if (!confirm) {
      renderPhone();
      return;
    }
    // When turning on, the response arrives once the permission prompt on the computer is answered (up to a few minutes).
    const s = await runPhoneOperation(on ? 'enable' : 'stop', () => action('/api/phone', body));
    // The panel saves the PIN before the steps to turn on: if the PIN was saved, the fields are cleared even if turning on fails (e.g. "No" in the permission prompt).
    if (body.pin && s && (s.done || s.pinSaved === true || /^(PIN kaydedildi|PIN saved)/i.test(String(s.message || '')))) {
      $('inputPin1').value = '';
      $('inputPin2').value = '';
    }
  });

  $('formPin').addEventListener('submit', async (e) => {
    e.preventDefault();
    const phone = state.phone;
    if (!phone || state.busy.has('phone')) return;
    const p1 = $('inputPin1').value;
    const error = pinError(p1, $('inputPin2').value);
    if (error) {
      report(error, true);
      return;
    }
    if (phone.hasPin) {
      // The session count may be a few seconds old: it is re-read before asking.
      const n = Number((await refreshPhone() || phone).sessionCount) || 0;
      const done = await ask(t('pin.changeQuestion'),
        n ? t('pin.changeWithSession', { n }) : t('pin.changeText'), t('pin.change'));
      if (!done) return;
    }
    const s = await runPhoneOperation('pin', () => action('/api/phone', { pin: p1 }));
    if (s && s.done) {
      $('inputPin1').value = '';
      $('inputPin2').value = '';
    }
  });

  $('btnCloseSessions').addEventListener('click', async () => {
    if (state.busy.has('phone')) return;
    // The count shown may be a few seconds old (a phone may have just signed in): it is re-read first.
    const phone = await refreshPhone();
    const n = phone ? Number(phone.sessionCount) || 0 : 0;
    if (!n) {
      report(t('phone.sessionNoneNotification'));
      return;
    }
    const done = await ask(t('phone.sessionQuestion'), t('phone.sessionText', { n }), t('phone.closeAllSessions'), true);
    if (done) await runPhoneOperation('session', () => action('/api/phone/close-sessions', {}));
  });

  // Internet join: if the allowlist condition is not met, goes to the allowlist card (to the switch if off, to the name box if empty).
  $('btnGoToAllowlist').addEventListener('click', () => {
    const card = $('cardAllowlist');
    const idle = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    card.scrollIntoView({ behavior: idle ? 'auto' : 'smooth', block: 'start' });
    const key = $('allowlistEnabled');
    const target = !key.disabled && !key.checked ? key : $('inputAllowlist');
    if (!target.disabled) target.focus({ preventScroll: true });
    card.classList.add('highlighted');
    setTimeout(() => card.classList.remove('highlighted'), 1600);
  });

  // Statistics: "Change how often" opens Management and goes to the position sampling setting (computer only).
  $('btnStatsSample').addEventListener('click', () => {
    $('managementSection').open = true;
    const field = formManagement.elements.namedItem('positionSampleMs');
    const idle = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    field.closest('label').scrollIntoView({ behavior: idle ? 'auto' : 'smooth', block: 'center' });
    if (!field.disabled) field.focus({ preventScroll: true });
  });

  $('btnDownloadAgent').addEventListener('click', () => startSetup('install', 'download', '/api/internet/install'));
  $('btnLinkAccount').addEventListener('click', () => startSetup('link', 'link', '/api/internet/link'));
  $('btnCancelAgent').addEventListener('click', setupCancel);
  $('btnCancelClaim').addEventListener('click', setupCancel);

  // The account link URL opens only on click, in a new tab, without access to this page.
  $('btnOpenClaim').addEventListener('click', () => {
    const u = claimLink();
    if (u) window.open(u, '_blank', 'noopener');
  });

  $('btnCopyClaim').addEventListener('click', () => {
    const u = claimLink();
    if (u) copy(u, t('internet.claimCopied'));
  });

  $('internetEnabled').addEventListener('change', async (e) => {
    const box = e.currentTarget;
    const on = box.checked;
    if (!state.internet || state.busy.has('internet')) {
      box.checked = !on;
      return;
    }
    // Asked before stopping while someone is on the server: players connected over the internet are disconnected.
    const tunnelState = tunnelInfo();
    const player = serverReady() ? array(state.status.players).length : 0;
    if (!on && player && tunnelState && (tunnelState.status === 'on' || tunnelState.status === 'connecting')) {
      // Keep the switch where the user left it even if the status refreshes while the question dialog is open.
      state.busy.add('internet');
      renderInternet();
      let confirm = false;
      try {
        confirm = await ask(t('internet.stopQuestion'), t('internet.stopText'), t('common.closeButton'), true);
      } finally {
        state.busy.delete('internet');
      }
      if (!confirm) {
        renderInternet();
        return;
      }
    }
    await internetRequest(on ? 'enable' : 'stop', () => action('/api/internet', { on }));
  });

  $('btnUnlink').addEventListener('click', async () => {
    if (state.busy.has('internet')) return;
    const done = await ask(t('internet.removeQuestion'), t('internet.removeText'), t('internet.unlink'), true);
    // The panel waits for the operation to finish (up to 30 s) and returns its result as the response.
    if (done && !state.busy.has('internet')) await internetRequest('reset', () => action('/api/internet/reset', {}));
  });

  $('btnInternetRetry').addEventListener('click', () => {
    if (!state.busy.has('internet')) internetRequest('again', () => action('/api/internet/retry', {}));
  });

  $('btnTunnelSite').addEventListener('click', () => {
    const tunnelState = tunnelInfo();
    const u = tunnelState && tunnelState.website;
    if (typeof u === 'string' && PLAYIT_PAGE.test(u)) window.open(u, '_blank', 'noopener');
  });

  $('btnCopyAddress').addEventListener('click', () => {
    const tunnelState = tunnelInfo();
    if (tunnelState && tunnelState.address) copy(String(tunnelState.address), t('internet.addressCopied', { address: tunnelState.address }));
  });

  $('btnCopyPort').addEventListener('click', () => {
    const port = String(internetPort(tunnelInfo()));
    copy(port, t('internet.portCopied', { port }));
  });

  // Login: on success the page reloads (the session cookie is set by the panel and cannot be read by the page).
  $('formLogin').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('inputPin');
    const error = $('loginError');
    const pin = g.value.trim();
    if (!PIN_PATTERN.test(pin)) {
      error.textContent = t('login.pinPattern');
      g.focus();
      return;
    }
    // The session is kept in a cookie: with cookies off login does not stick (each attempt would open a new session for nothing).
    if (navigator.cookieEnabled === false) {
      error.textContent = t('login.cookieOff');
      return;
    }
    const b = $('btnLogin');
    b.disabled = true;
    b.textContent = t('login.loggingIn');
    error.textContent = '';
    try {
      const r = await fetch('/api/login', {
        method: 'POST',
        cache: 'no-store',
        headers: { 'X-Panel': '1', 'Content-Type': 'application/json' },
        body: JSON.stringify({ pin })
      });
      let s = null;
      try { s = await r.json(); } catch (err) { /* non-JSON response */ }
      if (r.ok && s && s.done) {
        // Did the browser keep the session cookie? If not (cookies blocked) the same screen would come back after the reload
        // without explanation. If it cannot be checked, the page reloads anyway.
        let o = null;
        try { o = await (await fetch('/api/session', { cache: 'no-store' })).json(); } catch (err) { /* could not be checked */ }
        if (!o || o.loginRequired !== true) {
          location.reload();
          return;
        }
        error.textContent = t('login.cookieNotStored');
      } else {
        error.textContent = (s && s.message) || (r.status === 429 ? t('login.tooManyAttempts')
          : r.status === 403 ? t('login.accessOff')
          : t('login.failed', { code: r.status }));
      }
    } catch (err) {
      error.textContent = t('login.unreachable');
    }
    b.disabled = false;
    b.textContent = t('login.button');
    g.value = '';
    g.focus();
  });

  for (const b of document.querySelectorAll('[data-folder]')) {
    b.addEventListener('click', async () => {
      try {
        const s = await apiPost('/api/open-folder', { which: b.dataset.folder });
        if (!s.done) report(s.message || t('common.folderOpenFailed'), true);
      } catch (e) {
        report(t('common.folderOpenFailed'), true);
      }
    });
  }

  // ------------------------------------------------------------ World map
  // Tiles come from /api/minimap/tile as PNG: level 0 is one region (512 x 512 blocks, 1 px per block), level l shows 2^l
  // regions per side in one 512 px picture. The canvas is drawn only when something changed (one requestAnimationFrame);
  // tile pictures are kept in a small LRU. A tile URL carries its version, so a redrawn tile is loaded again and an
  // unchanged one comes from the browser cache. One dimension is shown at a time (map.dim; the list offers the Nether and
  // the End once they have tiles); players are the online players with a position in that dimension. 3D: Overworld only.
  const MAP_TILE = 512, MAP_LEVELS = 4, MAP_MIN_SCALE = 1 / 16, MAP_MAX_SCALE = 8, MAP_CACHE = 64;
  const MAP_PLAYER_COLORS = ['#2e7d32', '#1565c0', '#6a1b9a', '#c62828', '#ef6c00', '#00838f', '#ad1457', '#4e5d6c'];

  const mapTask = task(async () => {
    if (document.hidden && map.info) return;
    const r = await apiGet('/api/minimap');
    map.info = r;
    if (!mapDims().includes(map.dim)) mapSetDim(0);
    mapVersions();
    renderMap();
  }, () => (!map.info || !map.info.enabled ? 60000 : map.info.running ? 5000 : 30000));

  function mapOn() { return !!map.info && map.info.enabled === true; }

  // Dimensions offered: the Overworld always, the Nether and the End once they have tiles (/api/minimap "dimensions").
  function mapDims() {
    const r = map.info;
    return [0].concat(array(r && r.dimensions).map(Number).filter((d) => d === 1 || d === 2));
  }

  // Tile versions of the dimension shown: "tiles" is the Overworld's, "dimensionTiles" { "1": [...], "2": [...] } the others'.
  function mapVersions() {
    const r = map.info;
    const list = !r ? [] : map.dim === 0 ? array(r.tiles) : array(r.dimensionTiles && r.dimensionTiles[String(map.dim)]);
    map.versions = new Map(list.filter((x) => Array.isArray(x) && x.length === 4).map((x) => [x[0] + ' ' + x[1] + ' ' + x[2], x[3]]));
  }

  // Drawn area of the dimension shown ({ minRx, maxRx, minRz, maxRz } in regions), or null.
  function mapBounds() {
    const r = map.info;
    if (!r) return null;
    const b = r.dimensionBounds && r.dimensionBounds[String(map.dim)];
    if (b && typeof b === 'object') return b;
    return map.dim === 0 && r.state && r.state.bounds ? r.state.bounds : null;
  }

  // Shows another dimension: its tiles, its players and heatmap; the view is fitted to its drawn area again. Following a
  // player stops; the 3D controls are hidden outside the Overworld.
  function mapSetDim(d) {
    if (d === map.dim) return;
    map.dim = d;
    map.placed = false;
    $('mapPlayer').value = '';
    map.heat.data = null;
    mapVersions();
    if (map.info) renderMap();
    if (map.heat.on) heatTask.now();
  }

  // The map folder's key is in the URL: Bedrock and Java (or a replaced world) can have a tile with the same level, place and
  // version, and the browser keeps tiles for a year.
  function mapTileUrl(level, x, z, v) {
    const k = map.info && typeof map.info.key === 'string' ? '&k=' + encodeURIComponent(map.info.key) : '';
    return '/api/minimap/tile?d=' + map.dim + '&l=' + level + '&x=' + x + '&z=' + z + '&v=' + v + k;
  }

  // Text next to the cut slider (3D renderer only).
  function mapCutText() {
    const v = Number($('mapCut').value);
    $('mapCutValue').textContent = v >= 320 ? t('world3d.surface') : t('world3d.underground', { y: v });
    $('mapCut').setAttribute('aria-valuetext', $('mapCutValue').textContent);
  }

  function renderMap() {
    const r = map.info;
    $('cardMap').classList.toggle('hidden', !mapOn());
    if (!mapOn()) return;
    $('mapWorld').textContent = r.world ? '· ' + r.world : '';
    if (map.gl) mapCutText();
    // Dimension list (hidden while only the Overworld has a map); the 3D controls only for the Overworld.
    const dims = mapDims();
    const dimSelect = $('mapDim');
    if (dimSelect.dataset.signature !== dims.join(' ') + ' ' + language) {
      dimSelect.dataset.signature = dims.join(' ') + ' ' + language;
      dimSelect.replaceChildren(...dims.map((d) => el('option', { value: String(d) }, t('dimension.' + d))));
    }
    dimSelect.value = String(map.dim);
    dimSelect.classList.toggle('hidden', dims.length < 2);
    for (const id of ['btnMap3d', 'mapCutRow']) $(id).classList.toggle('hidden', !map.gl || map.dim !== 0);
    const st = r.state && typeof r.state === 'object' ? r.state : null;
    const run = r.run && typeof r.run === 'object' ? r.run : null;
    let updated = st && st.time ? t('map.updated', { time: relative(st.time) }) : t('map.never');
    if (r.running) updated += ' · ' + t('map.drawing');
    $('mapUpdated').textContent = updated;
    let note = null;
    if (run && (run.locked === true || run.mode === 'locked-fallback')) note = t('map.locked');
    else if (run && run.result === 'error' && run.error) note = t('map.error', { error: String(run.error) });
    writeResult($('mapNote'), note);
    const empty = !r.world ? t('map.noWorld') : map.versions.size ? null : t('map.empty');
    $('mapEmpty').classList.toggle('hidden', !empty);
    $('mapEmpty').textContent = empty || '';
    if (!map.placed && mapBounds()) mapFit(mapBounds());
    if (map.gl) map.gl.snapshot(String(r.world || '') + ' ' + String(st && st.time || '') + ' ' + String(st && st.generation || ''));
    if (map.heat.on && map.heat.data && (map.heat.data.world !== r.world || Number(map.heat.data.dim) !== map.dim)) heatTask.now();
    renderMapHeat();
    mapPlayers();
    mapDraw();
  }

  // First view: the whole drawn area, at most 1 px per block.
  function mapFit(b) {
    const c = $('mapCanvas');
    const w = c.clientWidth, h = c.clientHeight;
    if (!w || !h) return;
    const x0 = b.minRx * MAP_TILE, x1 = (b.maxRx + 1) * MAP_TILE, z0 = b.minRz * MAP_TILE, z1 = (b.maxRz + 1) * MAP_TILE;
    if (![x0, x1, z0, z1].every(Number.isFinite)) return;
    map.cx = (x0 + x1) / 2;
    map.cz = (z0 + z1) / 2;
    map.scale = mapClamp(Math.min(1, w / (x1 - x0), h / (z1 - z0)));
    map.placed = true;
  }

  const mapClamp = (s) => Math.min(map.gl ? map.gl.limits.maxScale : MAP_MAX_SCALE, Math.max(MAP_MIN_SCALE, s));

  // Online players with a position in the dimension shown (positions older than 30 s are not sent by the panel). A live
  // position (below) replaces the one in the status while the card is on screen.
  function mapPlayerList() {
    const d = connected() ? state.status : null;
    const now = performance.now();
    return (d ? array(d.players) : []).map((o) => {
      const e = o && o.name ? map.live.get(o.name) : null;
      return e ? Object.assign({}, o, { position: mapLiveAt(e, now) }) : o;
    }).filter((o) => o && o.name && o.position && Number(o.position.dimension) === map.dim
      && Number.isFinite(Number(o.position.x)) && Number.isFinite(Number(o.position.z)));
  }

  // Live player dots: while the card is on screen, the newest sample (GET /api/positions) is read as often as the server
  // manager samples (PositionSampleMs), and each dot glides from where it is drawn to the new place over one interval (a jump
  // of more than 64 blocks or to another dimension is not animated).
  const liveTask = task(async () => {
    if (document.hidden || !map.visible || !mapOn() || !serverReady() || !array(state.status.players).length) {
      map.live.clear();
      return;
    }
    const r = await apiGet('/api/positions');
    map.liveMs = Math.max(100, Number(r.sampleMs) || 1000);
    mapLive(array(r.players));
  }, () => (map.visible && mapOn() ? Math.max(200, map.liveMs) : 5000));

  function mapLive(list) {
    const now = performance.now();
    const seen = new Set();
    for (const o of list) {
      if (!o || !o.name) continue;
      const to = { x: Number(o.x), y: Number(o.y), z: Number(o.z), yaw: Number(o.yaw), dimension: Number(o.dimension) };
      if (!Number.isFinite(to.x) || !Number.isFinite(to.z)) continue;
      seen.add(o.name);
      const e = map.live.get(o.name);
      const from = e ? mapLiveAt(e, now) : null;
      const same = from && from.x === to.x && from.z === to.z && from.y === to.y && from.yaw === to.yaw;
      const jump = !from || from.dimension !== to.dimension || Math.hypot(to.x - from.x, to.z - from.z) > 64;
      map.live.set(o.name, { from: jump ? to : from, to, t0: now, dur: jump || same ? 0 : Math.min(Math.max(map.liveMs, 200), 2000) });
    }
    for (const k of [...map.live.keys()]) if (!seen.has(k)) map.live.delete(k);
    mapDraw();
  }

  function mapLiveAt(e, now) {
    const k = e.dur > 0 ? Math.min(1, (now - e.t0) / e.dur) : 1;
    const lerp = (a, b) => (Number.isFinite(a) && Number.isFinite(b) ? a + (b - a) * k : b);
    const turn = ((e.to.yaw - e.from.yaw) % 360 + 540) % 360 - 180;   // the shorter way round
    return { x: lerp(e.from.x, e.to.x), y: lerp(e.from.y, e.to.y), z: lerp(e.from.z, e.to.z),
      yaw: Number.isFinite(turn) ? e.from.yaw + turn * k : e.to.yaw, dimension: e.to.dimension };
  }

  const mapGliding = () => [...map.live.values()].some((e) => e.dur > 0 && performance.now() - e.t0 < e.dur);

  // Heatmap overlay: time per 16 x 16 block cell in the dimension shown for everyone or one player, in five orange steps
  // (square root scale, so a few very busy places do not hide the rest).
  const heatTask = task(async () => {
    if (document.hidden || !map.heat.on || !mapOn() || !map.info.world) return;
    const dim = map.dim;
    const h = await apiGet('/api/stats/heat?dim=' + dim + '&world=' + encodeURIComponent(map.info.world) + '&player=' + encodeURIComponent(map.heat.player));
    if (dim !== map.dim) return;   // another dimension was chosen meanwhile (it asks again)
    map.heat.data = h;
    renderMapHeat();
    mapDraw();
  }, () => 60000);

  const spotLevel = (v, max) => Math.max(1, Math.min(5, Math.ceil(5 * Math.sqrt(Math.max(0, v) / (max || 1)))));
  const spotColours = () => {
    const css = getComputedStyle(document.documentElement);
    return [1, 2, 3, 4, 5].map((i) => css.getPropertyValue('--spot-' + i).trim() || '#d9661f');
  };

  function renderMapHeat() {
    const h = map.heat.data;
    const select = $('mapHeatPlayer');
    select.disabled = !map.heat.on;
    const players = array(h && h.players);
    const signature = players.map((p) => p.key + ' ' + p.name).join('\n');
    if (select.dataset.signature !== signature) {
      select.dataset.signature = signature;
      while (select.options.length > 1) select.remove(1);
      for (const p of players) select.append(el('option', { value: p.key }, p.name));
    }
    select.value = players.some((p) => p.key === map.heat.player) ? map.heat.player : '';
    let note = null;
    if (map.heat.on && h) {
      if (h.enabled === false && !array(h.cells).length) note = t('map.heatOff');
      else if (!array(h.cells).length) note = t('map.heatEmpty');
      else note = t('map.heatNote', { cell: h.cell, interval: sampleText(map.liveMs), dim: t('dimension.' + map.dim) });
    }
    $('mapHeatNote').classList.toggle('hidden', !note);
    $('mapHeatNote').textContent = note || '';
  }

  // The heat cells for drawing (null while the overlay is off or empty).
  function mapHeatCells() {
    const h = map.heat.on && map.heat.data;
    if (!h || !array(h.cells).length) return null;
    return { cell: Number(h.cell) || 16, max: Number(h.maxSeconds) || 1, cells: h.cells, colours: spotColours(), level: spotLevel };
  }

  // Player choice list and dots (called on every status update).
  function mapPlayers() {
    if (!mapOn()) return;
    const list = mapPlayerList();
    const select = $('mapPlayer');
    const signature = list.map((o) => o.name).join('\n');
    if (select.dataset.signature !== signature) {
      select.dataset.signature = signature;
      const chosen = select.value;
      while (select.options.length > 1) select.remove(1);
      for (const o of list) select.append(el('option', { value: o.name }, o.name));
      select.value = list.some((o) => o.name === chosen) ? chosen : '';
    }
    select.disabled = !list.length;
    // A chosen player is followed while the choice stays.
    const followed = list.find((o) => o.name === select.value);
    if (followed) {
      map.cx = Number(followed.position.x);
      map.cz = Number(followed.position.z);
    }
    mapDraw();
  }

  function mapDraw() {
    if (!map.frame && mapOn()) map.frame = requestAnimationFrame(mapPaint);
  }

  // A tile picture (loaded on first use, kept in the LRU); null if the tile does not exist.
  function mapImage(level, x, z, load) {
    const v = map.versions.get(level + ' ' + x + ' ' + z);
    if (v == null) return null;
    const url = mapTileUrl(level, x, z, v);
    let e = map.images.get(url);
    if (e) {
      map.images.delete(url);
      map.images.set(url, e);
      return e;
    }
    if (!load) return null;
    e = { img: new Image(), ready: false };
    e.img.decoding = 'async';
    e.img.addEventListener('load', () => { e.ready = true; mapDraw(); });
    e.img.src = url;
    map.images.set(url, e);
    while (map.images.size > MAP_CACHE) {
      const oldest = map.images.keys().next().value;
      map.images.get(oldest).img.removeAttribute('src');
      map.images.delete(oldest);
    }
    return e;
  }

  let mapChecker = null;
  function mapPattern(g, a, b) {
    const key = a + b;
    if (!mapChecker || mapChecker.key !== key) {
      const c = document.createElement('canvas');
      c.width = c.height = 16;
      const p = c.getContext('2d');
      p.fillStyle = a;
      p.fillRect(0, 0, 16, 16);
      p.fillStyle = b;
      p.fillRect(0, 0, 8, 8);
      p.fillRect(8, 8, 8, 8);
      mapChecker = { key, pattern: g.createPattern(c, 'repeat') };
    }
    return mapChecker.pattern;
  }

  function mapPaint() {
    map.frame = 0;
    const c = $('mapCanvas');
    const w = c.clientWidth, h = c.clientHeight;
    if (!w || !h || !mapOn()) return;
    if (!map.placed && mapBounds()) mapFit(mapBounds());
    if (map.gl) {
      mapFollow();
      map.gl.render();
      if (mapGliding()) mapDraw();
      return;
    }
    const dpr = window.devicePixelRatio || 1;
    if (c.width !== Math.round(w * dpr) || c.height !== Math.round(h * dpr)) {
      c.width = Math.round(w * dpr);
      c.height = Math.round(h * dpr);
    }
    const g = c.getContext('2d');
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    const css = getComputedStyle(document.documentElement);
    g.fillStyle = mapPattern(g, css.getPropertyValue('--input-bg').trim() || '#f7f9f7', css.getPropertyValue('--line').trim() || '#e1e6e2');
    g.fillRect(0, 0, w, h);
    const s = map.scale;
    mapFollow();
    const level = Math.max(0, Math.min(MAP_LEVELS, Math.floor(Math.log2(1 / s))));
    const span = MAP_TILE * 2 ** level;   // blocks per tile side
    const left = map.cx - w / 2 / s, top = map.cz - h / 2 / s;
    g.imageSmoothingEnabled = s < 1;
    for (let z = Math.floor(top / span); z * span < top + h / s; z++) {
      for (let x = Math.floor(left / span); x * span < left + w / s; x++) {
        const x0 = Math.round((x * span - left) * s), x1 = Math.round(((x + 1) * span - left) * s);
        const z0 = Math.round((z * span - top) * s), z1 = Math.round(((z + 1) * span - top) * s);
        const e = mapImage(level, x, z, true);
        if (e && e.ready) {
          g.drawImage(e.img, x0, z0, x1 - x0, z1 - z0);
          continue;
        }
        if (!e) continue;
        // Still loading: the coarser level, if it is loaded already, stands in for it.
        for (let up = level + 1; up <= MAP_LEVELS; up++) {
          const k = 2 ** (up - level);
          const px = Math.floor(x / k), pz = Math.floor(z / k);
          const p = mapImage(up, px, pz, false);
          if (!p || !p.ready) continue;
          const part = MAP_TILE / k;
          g.drawImage(p.img, (x - px * k) * part, (z - pz * k) * part, part, part, x0, z0, x1 - x0, z1 - z0);
          break;
        }
      }
    }
    const heat = mapHeatCells();
    if (heat) {
      g.globalAlpha = 0.65;
      const size = Math.max(1, heat.cell * s);
      for (const [cx, cz, v] of heat.cells) {
        const x0 = (cx * heat.cell - left) * s, z0 = (cz * heat.cell - top) * s;
        if (x0 > w || z0 > h || x0 + size < 0 || z0 + size < 0) continue;
        g.fillStyle = heat.colours[heat.level(v, heat.max) - 1];
        g.fillRect(x0, z0, size, size);
      }
      g.globalAlpha = 1;
    }
    // Players: dot, a tick for the direction they face (Bedrock yaw: 0 = south (+Z), 90 = west (-X)) and the name.
    g.font = '600 12px system-ui, sans-serif';
    g.lineJoin = 'round';
    for (const o of mapPlayerList()) {
      const px = (Number(o.position.x) - left) * s, pz = (Number(o.position.z) - top) * s;
      if (px < -50 || pz < -50 || px > w + 50 || pz > h + 50) continue;
      const colour = MAP_PLAYER_COLORS[Number(colorClass(o.name).slice(5)) || 0];
      const yaw = Number(o.position.yaw);
      if (Number.isFinite(yaw)) {
        const a = yaw * Math.PI / 180;
        g.beginPath();
        g.moveTo(px, pz);
        g.lineTo(px - Math.sin(a) * 13, pz + Math.cos(a) * 13);
        g.lineWidth = 3;
        g.strokeStyle = colour;
        g.stroke();
      }
      g.beginPath();
      g.arc(px, pz, 6, 0, Math.PI * 2);
      g.fillStyle = colour;
      g.fill();
      g.lineWidth = 2;
      g.strokeStyle = '#ffffff';
      g.stroke();
      g.lineWidth = 3;
      g.strokeStyle = 'rgba(0, 0, 0, .65)';
      g.strokeText(o.name, px + 10, pz + 4);
      g.fillStyle = '#ffffff';
      g.fillText(o.name, px + 10, pz + 4);
    }
    if (mapGliding()) mapDraw();
  }

  // A chosen player is followed while the choice stays (also between two samples, as the dot glides).
  function mapFollow() {
    const name = $('mapPlayer').value;
    const p = name ? mapPlayerList().find((o) => o.name === name) : null;
    if (p) {
      map.cx = Number(p.position.x);
      map.cz = Number(p.position.z);
    }
  }

  // Zoom by factor f keeping the block under (px, py) (canvas CSS pixels) in place.
  function mapZoom(f, px, py) {
    if (map.gl) {
      map.gl.zoomAt(f, px, py);
      mapDraw();
      return;
    }
    const c = $('mapCanvas');
    const w = c.clientWidth, h = c.clientHeight;
    if (px == null) { px = w / 2; py = h / 2; }
    const s = map.scale, n = mapClamp(s * f);
    const wx = map.cx + (px - w / 2) / s, wz = map.cz + (py - h / 2) / s;
    map.cx = wx - (px - w / 2) / n;
    map.cz = wz - (py - h / 2) / n;
    map.scale = n;
    mapDraw();
  }

  function mapPan(dx, dy) {
    $('mapPlayer').value = '';   // moving the map stops following a player
    if (map.gl) map.gl.pan(dx, dy);
    else {
      map.cx -= dx / map.scale;
      map.cz -= dy / map.scale;
    }
    mapDraw();
  }

  (() => {
    const c = $('mapCanvas');
    // WebGL2 renderer (world3d.js): 2D tiles as a ground plane, 3D sections when zoomed in. Without WebGL2 the canvas
    // 2D map above stays, without the 3D controls.
    if (window.World3D) {
      map.gl = World3D.attach({
        canvas: c, overlay: $('mapOverlay'), map, t: (k, o) => t(k, o),
        tileUrl: (level, x, z) => {
          const v = map.versions.get(level + ' ' + x + ' ' + z);
          return v == null ? null : mapTileUrl(level, x, z, v);
        },
        players: mapPlayerList,
        heat: mapHeatCells,
        flat: () => map.dim !== 0,   // the Nether and the End: 2D tiles only
        playerColour: (name) => MAP_PLAYER_COLORS[Number(colorClass(name).slice(5)) || 0],
        redraw: mapDraw,
        onStatus: (s) => {
          writeResult($('map3dStatus'), s.text || null);
          $('map3dNote').classList.toggle('hidden', !s.note);
          $('map3dNote').textContent = s.note || '';
        }
      });
    }
    for (const id of ['btnMapLeft', 'btnMapRight', 'mapCutRow', 'mapOverlay', 'btnMap3d', 'noteMap3dDisclaimer']) $(id).classList.toggle('hidden', !map.gl);
    $('mapHelp').textContent = t(map.gl ? 'map.help3d' : 'map.help');
    $('mapHelp').dataset.i18n = map.gl ? 'map.help3d' : 'map.help';
    mapCutText();
    $('mapCut').addEventListener('input', () => {
      mapCutText();
      if (map.gl) map.gl.setCut(Number($('mapCut').value));
    });
    // Rotate buttons: held, the view turns smoothly; a click is an eased quarter turn (spinEnd decides by the press
    // length). Keyboard activation (Enter / Space) arrives as a click without a pointer press.
    for (const [id, d] of [['btnMapLeft', 1], ['btnMapRight', -1]]) {
      const b = $(id);
      b.addEventListener('pointerdown', (e) => {
        if (!map.gl || (e.pointerType === 'mouse' && e.button !== 0)) return;
        b.setPointerCapture(e.pointerId);
        map.gl.spinStart(d);
      });
      for (const ev of ['pointerup', 'pointercancel', 'lostpointercapture']) b.addEventListener(ev, () => { if (map.gl) map.gl.spinEnd(d); });
      b.addEventListener('click', (e) => { if (map.gl && e.detail === 0) map.gl.turn(d); });
    }
    c.addEventListener('contextmenu', (e) => { if (map.gl) e.preventDefault(); });
    const point = (e) => {
      const r = c.getBoundingClientRect();
      return { x: e.clientX - r.left, y: e.clientY - r.top };
    };
    c.addEventListener('pointerdown', (e) => {
      const rotate = !!map.gl && (e.button === 2 || e.shiftKey);
      if (e.pointerType === 'mouse' && e.button !== 0 && !rotate) return;
      c.setPointerCapture(e.pointerId);
      if (!map.pointers.size) map.rotating = rotate;
      map.pointers.set(e.pointerId, point(e));
      c.classList.add('dragging');
    });
    c.addEventListener('pointermove', (e) => {
      const before = map.pointers.get(e.pointerId);
      if (!before) return;
      const now = point(e);
      if (map.pointers.size === 1) {
        if (map.rotating && map.gl) {
          map.gl.rotate(now.x - before.x, now.y - before.y);
          mapDraw();
        } else mapPan(now.x - before.x, now.y - before.y);
      } else if (map.pointers.size === 2) {
        // Pinch: zoom by the change of the distance between the two fingers, around their midpoint, and follow the midpoint.
        const other = [...map.pointers.entries()].find(([id]) => id !== e.pointerId)[1];
        const d0 = Math.hypot(before.x - other.x, before.y - other.y), d1 = Math.hypot(now.x - other.x, now.y - other.y);
        const m0 = { x: (before.x + other.x) / 2, y: (before.y + other.y) / 2 }, m1 = { x: (now.x + other.x) / 2, y: (now.y + other.y) / 2 };
        if (d0 > 0 && d1 > 0) mapZoom(d1 / d0, m1.x, m1.y);
        mapPan(m1.x - m0.x, m1.y - m0.y);
      }
      map.pointers.set(e.pointerId, now);
    });
    const end = (e) => {
      map.pointers.delete(e.pointerId);
      if (!map.pointers.size) c.classList.remove('dragging');
    };
    c.addEventListener('pointerup', end);
    c.addEventListener('pointercancel', end);
    c.addEventListener('wheel', (e) => {
      e.preventDefault();
      const p = point(e);
      const dy = e.deltaMode === 1 ? e.deltaY * 33 : e.deltaY;
      mapZoom(Math.min(2, Math.max(0.5, Math.exp(-dy * 0.002))), p.x, p.y);
    }, { passive: false });
    c.addEventListener('dblclick', (e) => {
      const p = point(e);
      mapZoom(2, p.x, p.y);
    });
    c.addEventListener('keydown', (e) => {
      const step = 60;
      if (e.key === 'ArrowLeft') mapPan(step, 0);
      else if (e.key === 'ArrowRight') mapPan(-step, 0);
      else if (e.key === 'ArrowUp') mapPan(0, step);
      else if (e.key === 'ArrowDown') mapPan(0, -step);
      else if (e.key === '+' || e.key === '=') mapZoom(2);
      else if (e.key === '-' || e.key === '_') mapZoom(0.5);
      else if (map.gl && (e.key === 'q' || e.key === 'Q')) map.gl.spinStart(1);
      else if (map.gl && (e.key === 'e' || e.key === 'E')) map.gl.spinStart(-1);
      else return;
      e.preventDefault();
    });
    // Q / E released (or the map loses the focus): a held key stops turning, a tap becomes an eased quarter turn.
    c.addEventListener('keyup', (e) => { if (map.gl && /^[qQeE]$/.test(e.key)) map.gl.spinEnd(/^[qQ]$/.test(e.key) ? 1 : -1); });
    c.addEventListener('blur', () => { if (map.gl) map.gl.spinEnd(); });
    if (typeof ResizeObserver === 'function') new ResizeObserver(() => mapDraw()).observe(c);
    else window.addEventListener('resize', () => mapDraw());
    $('mapDim').addEventListener('change', (e) => mapSetDim(Number(e.currentTarget.value) || 0));
    $('btnMapZoomIn').addEventListener('click', () => mapZoom(2));
    $('btnMapZoomOut').addEventListener('click', () => mapZoom(0.5));
    $('btnMap3d').addEventListener('click', () => {
      const p = $('mapPlayer').value ? mapPlayerList().find((o) => o.name === $('mapPlayer').value) : null;
      open3d(p);
    });
    $('mapHeat').addEventListener('change', (e) => {
      map.heat.on = e.currentTarget.checked;
      renderMapHeat();
      mapDraw();
      if (map.heat.on) heatTask.now();
    });
    $('mapHeatPlayer').addEventListener('change', (e) => {
      map.heat.player = e.currentTarget.value;
      heatTask.now();
    });
    if ('IntersectionObserver' in window) {
      new IntersectionObserver((entries) => {
        const visible = entries.some((x) => x.isIntersecting);
        const appeared = visible && !map.visible;
        map.visible = visible;
        if (appeared) liveTask.now();
      }).observe($('cardMap'));
    } else map.visible = true;
    $('mapPlayer').addEventListener('change', () => {
      if ($('mapPlayer').value && map.scale < 1) map.scale = 1;
      mapPlayers();
    });
    $('btnMapRefresh').addEventListener('click', async (e) => {
      const b = e.currentTarget;
      b.disabled = true;
      try {
        await action('/api/minimap/refresh', {});
        await mapTask.now();
      } finally {
        setTimeout(() => { b.disabled = false; }, 3000);
      }
    });
  })();

  // ------------------------------------------------------------ Player statistics
  // GET /api/stats: minutes per day and per hour of the day, per player (opaque keys; a player's colour follows the player, never
  // the rank). Drawn as SVG sized to the card (1 unit = 1 pixel) with CSS classes for the colours (strict CSP: no inline styles).
  // Refreshed every minute, only while the card is on screen and the page is visible.
  const SVG_NS = 'http://www.w3.org/2000/svg';
  const stats = { data: null, days: 7, world: '', player: '', visible: false, heat: null, heatDim: 0, heatView: null };

  // The sampling interval as text ("every second"), from the management choice texts.
  const SAMPLE_TEXT = { 100: 'management.sample100', 250: 'management.sample250', 500: 'management.sample500', 1000: 'management.sample1000',
    2000: 'management.sample2000', 5000: 'management.sample5000', 10000: 'management.sample10000', 20000: 'management.sample20000',
    30000: 'management.sample30000', 60000: 'management.sample60000' };
  const sampleText = (ms) => t(SAMPLE_TEXT[ms] || SAMPLE_TEXT[1000]).toLocaleLowerCase(language === 'en' ? 'en' : 'tr');

  function svgEl(name, attrs, text) {
    const e = document.createElementNS(SVG_NS, name);
    for (const [k, v] of Object.entries(attrs || {})) if (v != null) e.setAttribute(k, String(v));
    if (text != null) e.textContent = text;
    return e;
  }
  const svgTitle = (text) => svgEl('title', null, text);
  const statsColor = (c) => 'p' + (c >= 1 && c <= 8 ? c : 0);
  const pad2 = (n) => String(n).padStart(2, '0');
  const num = (n) => Math.round(n * 10) / 10;

  function statsDay(s) {
    const [y, m, d] = String(s).split('-').map(Number);
    return new Date(y, m - 1, d);
  }

  // Bars: one per day (7 and 30 days) or per week starting on Monday (90 days).
  function statsBuckets(d) {
    const series = array(d.series);
    const dayText = new Intl.DateTimeFormat(localName(), { day: 'numeric', month: 'short' });
    const weekdayText = new Intl.DateTimeFormat(localName(), { weekday: 'short' });
    if (d.days !== 90) {
      const last = series.length - 1;
      return series.map((s, i) => {
        const day = statsDay(s.date);
        const label = d.days === 7 ? weekdayText.format(day) : (i % 5 === last % 5 ? dayText.format(day) : '');
        return { title: dayText.format(day), label, byPlayer: s.byPlayer || {} };
      });
    }
    const weeks = [];
    for (const s of series) {
      const day = statsDay(s.date);
      const monday = new Date(day);
      monday.setDate(day.getDate() - ((day.getDay() + 6) % 7));
      let w = weeks[weeks.length - 1];
      if (!w || w.key !== monday.getTime()) {
        w = { key: monday.getTime(), title: t('stats.weekOf', { date: dayText.format(monday) }), label: dayText.format(monday), byPlayer: {} };
        weeks.push(w);
      }
      for (const [k, v] of Object.entries(s.byPlayer || {})) w.byPlayer[k] = (w.byPlayer[k] || 0) + Number(v || 0);
    }
    weeks.forEach((w, i) => { if (i % 2 !== (weeks.length - 1) % 2) w.label = ''; });
    return weeks;
  }

  // Axis step in hours: at most four grid lines.
  function statsStep(maxHours) {
    for (const s of [0.25, 0.5, 1, 2, 3, 4, 6, 8, 12, 24, 48, 96, 168]) if (maxHours / s <= 4) return s;
    return Math.ceil(maxHours / 4);
  }
  const statsTick = (hours) => (hours < 1 ? t('duration.minutes', { n: Math.round(hours * 60) }) : t('duration.hours', { n: count(hours) }));

  // A bar whose top corners are rounded (the data end); the bottom stays on the baseline.
  function roundedTop(x, y, w, h, r) {
    r = Math.max(0, Math.min(r, w / 2, h));
    return 'M' + num(x) + ',' + num(y + h) + 'V' + num(y + r) + 'Q' + num(x) + ',' + num(y) + ' ' + num(x + r) + ',' + num(y) +
      'H' + num(x + w - r) + 'Q' + num(x + w) + ',' + num(y) + ' ' + num(x + w) + ',' + num(y + r) + 'V' + num(y + h) + 'Z';
  }

  function renderStatsChart(d, shown) {
    const box = $('statsDays');
    box.textContent = '';
    const buckets = statsBuckets(d);
    if (!buckets.length) return;
    const W = Math.max(280, Math.round(box.clientWidth || 600)), H = 200, left = 48, right = 4, top = 8, bottom = 24;
    const plotW = W - left - right, plotH = H - top - bottom;
    const totals = buckets.map((b) => shown.reduce((a, p) => a + Number(b.byPlayer[p.key] || 0), 0));
    const total = totals.reduce((a, b) => a + b, 0);
    const step = statsStep(Math.max(Math.max(...totals) / 60, 0.25));
    const ceiling = Math.max(step, Math.ceil(Math.max(...totals) / 60 / step) * step);
    const y = (minutes) => top + plotH - (minutes / 60 / ceiling) * plotH;
    const svg = svgEl('svg', { viewBox: '0 0 ' + W + ' ' + H, width: W, height: H, class: 'stats-svg', role: 'img',
      'aria-label': t(d.days === 90 ? 'stats.chartLabelWeeks' : 'stats.chartLabel', { days: d.days, total: duration(total) }) });
    for (let v = 0; v <= ceiling + 1e-9; v += step) {
      const yy = num(y(v * 60)) + 0.5;
      svg.append(svgEl('line', { x1: left, x2: W - right, y1: yy, y2: yy, class: v === 0 ? 'stats-axis' : 'stats-grid' }));
      svg.append(svgEl('text', { x: left - 6, y: yy + 4, class: 'stats-tick', 'text-anchor': 'end' }, v === 0 ? '0' : statsTick(v)));
    }
    const slot = plotW / buckets.length;
    const barW = Math.max(2, Math.min(32, slot - Math.max(2, slot * 0.3)));
    buckets.forEach((b, i) => {
      const x = left + slot * i + (slot - barW) / 2;
      const g = svgEl('g', { class: 'stats-bar' });
      const lines = shown.filter((p) => b.byPlayer[p.key] > 0).map((p) => p.name + ': ' + duration(b.byPlayer[p.key]));
      const hit = svgEl('rect', { x: num(left + slot * i), y: top, width: num(slot), height: plotH, class: 'stats-hit' });
      hit.append(svgTitle([b.title + ' · ' + duration(totals[i])].concat(lines).join('\n')));
      g.append(hit);
      const parts = shown.filter((p) => b.byPlayer[p.key] > 0);
      let sum = 0;
      parts.forEach((p, j) => {
        const m = Number(b.byPlayer[p.key]);
        const y0 = y(sum), y1 = y(sum + m);
        sum += m;
        // 2 px gap between stacked parts (the card colour shows through)
        const h = Math.max(1, y0 - y1 - (j > 0 ? 2 : 0));
        const mark = j === parts.length - 1
          ? svgEl('path', { d: roundedTop(x, y1, barW, h, 4), class: 'stats-seg ' + statsColor(p.color) })
          : svgEl('rect', { x: num(x), y: num(y1), width: num(barW), height: num(h), class: 'stats-seg ' + statsColor(p.color) });
        mark.append(svgTitle(p.name + ' · ' + duration(m) + ' · ' + b.title));
        g.append(mark);
      });
      svg.append(g);
      if (b.label) svg.append(svgEl('text', { x: num(left + slot * i + slot / 2), y: H - 6, class: 'stats-tick', 'text-anchor': 'middle' }, b.label));
    });
    box.append(svg);
  }

  // Hours of the day: one cell per hour, a single hue from light (little) to dark (much); 0 = nobody played then.
  function renderStatsHours(hours) {
    const box = $('statsHours');
    box.textContent = '';
    const max = Math.max(0, ...hours);
    const W = Math.max(280, Math.round(box.clientWidth || 600)), H = 46, left = 48, right = 4;
    const slot = (W - left - right) / 24;
    const busiest = hours.indexOf(max);
    const svg = svgEl('svg', { viewBox: '0 0 ' + W + ' ' + H, width: W, height: H, class: 'stats-svg', role: 'img',
      'aria-label': max > 0 ? t('stats.byHourLabel', { from: pad2(busiest) + ':00', to: pad2((busiest + 1) % 24) + ':00' }) : t('stats.noTime') });
    hours.forEach((m, h) => {
      const level = max <= 0 || m < 0.05 ? 0 : Math.min(4, 1 + Math.floor((m / max) * 3.999));
      const r = svgEl('rect', { x: num(left + slot * h + 1), y: 2, width: num(Math.max(1, slot - 2)), height: 24, rx: 3, class: 'stats-heat h' + level });
      r.append(svgTitle(pad2(h) + ':00–' + pad2((h + 1) % 24) + ':00 · ' + duration(m)));
      svg.append(r);
      if (h % 3 === 0) svg.append(svgEl('text', { x: num(left + slot * h + slot / 2), y: H - 4, class: 'stats-tick', 'text-anchor': 'middle' }, pad2(h)));
    });
    box.append(svg);
  }

  function statsTile(label, value, note) {
    return el('div', { class: 'stats-tile' }, el('span', { class: 'stats-tile-label' }, label), el('strong', { class: 'stats-tile-value' }, value),
      note ? el('span', { class: 'alt' }, note) : null);
  }

  function renderStatsTiles(d, p) {
    const box = $('statsTiles');
    box.textContent = '';
    if (p) {
      box.append(
        statsTile(t('stats.lastSeen'), p.online ? t('stats.online') : relative(p.lastSeen)),
        statsTile(t('stats.inRange', { days: d.days }), duration(p.rangeMinutes), t('stats.sessionCount', { n: p.rangeSessions })),
        statsTile(t('stats.longest'), duration(p.longestSessionMinutes), p.rangeSessions ? t('stats.average', { time: duration(p.avgSessionMinutes) }) : null),
        statsTile(t('stats.lifetime'), duration(p.lifetimeMinutes), t('stats.sessionCount', { n: p.lifetimeSessions })),
        statsTile(t('stats.firstSeen'), p.firstSeen ? yearFormat.format(date(p.firstSeen)) : '—'));
      return;
    }
    const peakAt = date(d.peakAt);
    box.append(
      statsTile(t('stats.inRange', { days: d.days }), duration(d.totalMinutes)),
      statsTile(t('stats.activeDays'), t('stats.activeDaysValue', { n: d.activeDays, days: d.days })),
      statsTile(t('stats.peak'), t('stats.peakValue', { n: d.peakPlayers || 0 }), peakAt ? relative(d.peakAt) : null),
      statsTile(t('stats.players'), String(array(d.players).length)));
  }

  function renderStatsLegend(shown) {
    const box = $('statsLegend');
    box.textContent = '';
    const withTime = shown.filter((p) => p.rangeMinutes > 0);
    box.classList.toggle('hidden', withTime.length < 2);
    for (const p of withTime) box.append(el('span', { class: 'stats-key' }, el('span', { class: 'stats-swatch ' + statsColor(p.color), 'aria-hidden': 'true' }), p.name));
  }

  function renderStatsPlayers(players) {
    const list = $('statsPlayers');
    list.textContent = '';
    const max = Math.max(0, ...players.map((p) => p.rangeMinutes));
    for (const p of players) {
      const bar = el('span', { class: 'stats-row-bar', 'aria-hidden': 'true' });
      const svg = svgEl('svg', { viewBox: '0 0 100 8', preserveAspectRatio: 'none', class: 'stats-row-svg' });
      if (max > 0 && p.rangeMinutes > 0) svg.append(svgEl('rect', { x: 0, y: 0, width: num(Math.max(1, (p.rangeMinutes / max) * 100)), height: 8, class: statsColor(p.color) }));
      bar.append(svg);
      const button = el('button', { type: 'button', class: 'stats-row-button', 'aria-pressed': String(stats.player === p.key) },
        el('span', { class: 'stats-swatch ' + statsColor(p.color), 'aria-hidden': 'true' }),
        el('span', { class: 'stats-name' }, p.name),
        p.online ? el('span', { class: 'stats-online' }, t('stats.online')) : null,
        el('span', { class: 'stats-row-text' }, t('stats.rowText', { time: duration(p.rangeMinutes), n: p.rangeSessions }) +
          (p.online ? '' : ' · ' + t('stats.lastSeenText', { when: relative(p.lastSeen) }))),
        bar);
      button.addEventListener('click', () => {
        stats.player = stats.player === p.key ? '' : p.key;
        renderStats();
      });
      list.append(el('li', null, button));
    }
  }

  // How far they got: one row per player (the chosen one only, if any). Position-based values are approximate.
  function renderStatsProgress(d, shown) {
    const table = $('statsProgress');
    table.textContent = '';
    const java = d.edition === 'java';
    const heads = ['stats.progressPlayer', 'stats.progressDims', 'stats.progressFar', 'stats.progressDeep', 'stats.progressHigh'];
    if (java) heads.push('stats.progressLevel');
    table.append(el('thead', null, el('tr', null, ...heads.map((k) => el('th', { scope: 'col' }, t(k))))));
    const body = el('tbody');
    const yText = (y) => (y == null ? '—' : t('stats.yValue', { y: count(y) }));
    for (const p of shown) {
      const g = p.progress;
      const dims = array(g && g.dims);
      if (!dims.length) {
        body.append(el('tr', null, el('td', null, p.name), el('td', { colspan: String(heads.length - 1), class: 'alt' }, t('stats.noProgress'))));
        continue;
      }
      const chips = dims.map((x) => el('span', { class: 'stats-dim', title: x.first ? t('stats.dimFirst', { dim: t('dimension.' + x.dim), date: yearFormat.format(date(x.first)) }) : null }, t('dimension.' + x.dim)));
      const over = dims.find((x) => x.dim === 0) || dims[0];
      const far = el('td', { title: dims.filter((x) => x.far != null).map((x) => t('stats.dimFar', { dim: t('dimension.' + x.dim), n: count(x.far) })).join('\n') },
        over.far == null ? '—' : t('stats.blocks', { n: count(over.far) }));
      const ys = dims.filter((x) => x.minY != null);
      const cells = [el('td', null, p.name), el('td', null, ...chips), far,
        el('td', null, yText(ys.length ? Math.min(...ys.map((x) => x.minY)) : null)),
        el('td', null, yText(ys.length ? Math.max(...ys.map((x) => x.maxY)) : null))];
      if (java) cells.push(el('td', null, g.xpLevel == null ? '—' : count(g.xpLevel)));
      body.append(el('tr', null, ...cells));
    }
    table.append(body);
  }

  // Where they spent time: the heat cells of one dimension for everyone or the chosen player, fitted to the canvas.
  function renderStatsHeat() {
    const c = $('statsHeatCanvas');
    const h = stats.heat;
    const dimSelect = $('statsHeatDim');
    if (!dimSelect.options.length) for (const x of [0, 1, 2]) dimSelect.append(el('option', { value: String(x) }, t('dimension.' + x)));
    for (const o of dimSelect.options) o.textContent = t('dimension.' + o.value);
    dimSelect.value = String(stats.heatDim);
    const w = c.clientWidth, hh = c.clientHeight;
    if (!w || !hh) return;
    const dpr = window.devicePixelRatio || 1;
    c.width = Math.round(w * dpr);
    c.height = Math.round(hh * dpr);
    const g = c.getContext('2d');
    g.setTransform(dpr, 0, 0, dpr, 0, 0);
    g.clearRect(0, 0, w, hh);
    const cells = array(h && h.cells);
    stats.heatView = null;
    if (!cells.length) {
      $('statsHeatNote').textContent = t('stats.heatEmpty');
      c.setAttribute('aria-label', t('stats.heatEmpty'));
      return;
    }
    const n = Number(h.cell) || 16, max = Number(h.maxSeconds) || 1;
    let x0 = Infinity, x1 = -Infinity, z0 = Infinity, z1 = -Infinity;
    for (const [cx, cz] of cells) { x0 = Math.min(x0, cx); x1 = Math.max(x1, cx); z0 = Math.min(z0, cz); z1 = Math.max(z1, cz); }
    x0 -= 1; z0 -= 1; x1 += 2; z1 += 2;   // a cell of margin around
    const scale = Math.min(w / ((x1 - x0) * n), hh / ((z1 - z0) * n));
    const ox = (w - (x1 - x0) * n * scale) / 2, oz = (hh - (z1 - z0) * n * scale) / 2;
    const size = n * scale;
    const css = getComputedStyle(document.documentElement);
    // 0, 0 (the world centre) as thin lines when it is in view
    g.strokeStyle = css.getPropertyValue('--line-strong').trim() || '#999999';
    g.lineWidth = 1;
    const at0x = ox + (0 - x0 * n) * scale, at0z = oz + (0 - z0 * n) * scale;
    g.beginPath();
    if (at0x > 0 && at0x < w) { g.moveTo(at0x, 0); g.lineTo(at0x, hh); }
    if (at0z > 0 && at0z < hh) { g.moveTo(0, at0z); g.lineTo(w, at0z); }
    g.stroke();
    const colours = spotColours();
    const byCell = new Map();
    for (const [cx, cz, v] of cells) {
      byCell.set(cx + ',' + cz, v);
      g.fillStyle = colours[spotLevel(v, max) - 1];
      const gap = size >= 6 ? 1 : 0;
      g.fillRect(ox + (cx - x0) * size + gap / 2, oz + (cz - z0) * size + gap / 2, Math.max(1, size - gap), Math.max(1, size - gap));
    }
    stats.heatView = { x0, z0, ox, oz, size, n, byCell };
    const note = t('stats.heatNote', { cell: n, time: duration(Number(h.totalSeconds) / 60), x1: count((x0 + 1) * n), x2: count((x1 - 1) * n - 1), z1: count((z0 + 1) * n), z2: count((z1 - 1) * n - 1) });
    $('statsHeatNote').textContent = Number(h.cellCount) > cells.length ? note + ' ' + t('stats.heatCut', { n: count(cells.length) }) : note;
    c.setAttribute('aria-label', t('stats.heatLabel') + '. ' + note);
  }

  const statsHeatTask = task(async () => {
    if (document.hidden || !stats.visible || !stats.data) return;
    stats.heat = await apiGet('/api/stats/heat?world=' + encodeURIComponent(stats.data.world || '') + '&player=' + encodeURIComponent(stats.player) + '&dim=' + stats.heatDim);
    renderStatsHeat();
  }, () => 60000);

  // Java: advancements done / total (per category for one player) and a few vanilla statistics from the world's player files.
  // Advancements appear by their id made readable ("story/mine_stone" -> "Mine stone"), never by the game's own titles.
  const ADV_CATEGORIES = ['story', 'nether', 'end', 'adventure', 'husbandry'];

  function statsBar(done, total, label) {
    const share = total > 0 ? Math.max(0, Math.min(1, done / total)) : 0;
    const s = svgEl('svg', { class: 'stats-bar', viewBox: '0 0 100 8', preserveAspectRatio: 'none', role: 'img', 'aria-label': label });
    s.append(svgEl('rect', { class: 'stats-bar-track', x: 0, y: 0, width: 100, height: 8, rx: 4 }));
    if (share > 0) s.append(svgEl('rect', { class: 'stats-bar-fill', x: 0, y: 0, width: Math.max(2, share * 100), height: 8, rx: 4 }));
    s.append(svgTitle(label));
    return s;
  }

  function advText(a) {
    if (!a) return '—';
    return a.total ? t('stats.advOf', { done: count(a.done), total: count(a.total) }) : count(a.done);
  }

  function renderStatsJava(d, shown, selected) {
    const java = d.edition === 'java';
    $('statsJavaSection').classList.toggle('hidden', !java);
    $('statsBedrockNote').classList.toggle('hidden', java);
    if (!java) return;
    const table = $('statsJava');
    table.textContent = '';
    const heads = ['stats.progressPlayer', 'stats.advancements', 'stats.playTime', 'stats.distance', 'stats.deaths', 'stats.mobKills', 'stats.mined'];
    table.append(el('thead', null, el('tr', null, ...heads.map((k) => el('th', { scope: 'col' }, t(k))))));
    const body = el('tbody');
    let any = false;
    for (const p of shown) {
      const j = p.java;
      if (!j) {
        body.append(el('tr', null, el('td', null, p.name), el('td', { colspan: String(heads.length - 1), class: 'alt' }, t('stats.noJavaFiles'))));
        continue;
      }
      any = true;
      const a = j.advancements, s = j.stats;
      const advCell = el('td', null, advText(a));
      if (a && a.total) advCell.append(statsBar(a.done, a.total, t('stats.advOf', { done: count(a.done), total: count(a.total) })));
      body.append(el('tr', null, el('td', null, p.name), advCell,
        el('td', null, s ? duration(s.playMinutes) : '—'),
        el('td', null, s ? t('stats.km', { n: Number(s.distanceKm).toLocaleString(language === 'en' ? 'en' : 'tr', { maximumFractionDigits: 1 }) }) : '—'),
        el('td', null, s ? count(s.deaths) : '—'),
        el('td', null, s ? count(s.mobKills) : '—'),
        el('td', { title: s && s.topMined ? t('stats.topMined', { name: s.topMined, n: count(s.topMinedCount) }) : null }, s ? count(s.mined) : '—')));
    }
    table.append(body);
    // One player: advancements per category and the latest ones.
    const detail = $('statsJavaDetail');
    detail.textContent = '';
    const a = selected && selected.java && selected.java.advancements;
    if (a) {
      const list = el('ul', { class: 'stats-adv-cats' });
      for (const c of array(a.categories)) {
        const label = t('stats.cat.' + c.id) + ': ' + (c.total != null ? t('stats.advOf', { done: count(c.done), total: count(c.total) }) : count(c.done));
        list.append(el('li', null, el('span', { class: 'stats-adv-name' }, t('stats.cat.' + c.id)),
          c.total ? statsBar(c.done, c.total, label) : el('span'),
          el('span', { class: 'stats-adv-count' }, c.total != null ? count(c.done) + ' / ' + count(c.total) : count(c.done))));
      }
      detail.append(el('h4', null, t('stats.advByCategory')), list);
      const recent = array(a.recent);
      if (recent.length) {
        detail.append(el('h4', null, t('stats.advRecent')),
          el('ul', { class: 'stats-adv-recent' }, ...recent.map((r) => el('li', null, el('span', null, r.name), ' ', el('span', { class: 'alt' }, relative(r.at))))));
      }
    }
    $('statsJavaNote').textContent = any ? (d.advancementTotal ? t('stats.javaNote') : t('stats.javaNoTotal')) : '';
  }

  function renderStats() {
    const d = stats.data;
    const players = array(d && d.players);
    const has = players.length > 0;
    $('statsEmpty').classList.toggle('hidden', has);
    $('statsOff').classList.toggle('hidden', !d || d.enabled !== false);
    $('statsBody').classList.toggle('hidden', !has);
    const worlds = array(d && d.worlds);
    const ws = $('statsWorldSelect');
    ws.textContent = '';
    for (const w of worlds) ws.append(el('option', { value: w }, w || '—'));
    if (d) ws.value = d.world;
    $('statsWorldLine').classList.toggle('hidden', worlds.length < 2);
    for (const b of document.querySelectorAll('#statsRange button')) b.setAttribute('aria-pressed', String(Number(b.dataset.days) === stats.days));
    if (!has) return;
    if (stats.player && !players.some((p) => p.key === stats.player)) stats.player = '';
    const ps = $('statsPlayer');
    ps.textContent = '';
    ps.append(el('option', { value: '' }, t('stats.everyone')));
    for (const p of players) ps.append(el('option', { value: p.key }, p.name));
    ps.value = stats.player;
    const selected = players.find((p) => p.key === stats.player) || null;
    const shown = selected ? [selected] : players;
    renderStatsTiles(d, selected);
    $('statsChartTitle').textContent = t(d.days === 90 ? 'stats.perWeek' : 'stats.perDay');
    renderStatsChart(d, shown);
    renderStatsLegend(shown);
    renderStatsHours(array(selected ? selected.hours : d.hours).map(Number));
    renderStatsPlayers(players);
    $('statsSince').textContent = d.since ? t('stats.since', { date: yearFormat.format(statsDay(d.since)) }) : '';
    renderStatsProgress(d, shown);
    renderStatsHeat();
    $('statsApprox').textContent = t('stats.approx', { interval: sampleText(Number(d.sampleMs) || 1000) });
    renderStatsJava(d, shown, selected);
  }

  const statsTask = task(async () => {
    if (document.hidden || !stats.visible) return;
    stats.data = await apiGet('/api/stats?days=' + stats.days + (stats.world ? '&world=' + encodeURIComponent(stats.world) : ''));
    renderStats();
    statsHeatTask.now();
  }, () => 60000);

  (function () {
    const card = $('cardStats');
    if ('IntersectionObserver' in window) {
      new IntersectionObserver((entries) => {
        const visible = entries.some((e) => e.isIntersecting);
        const appeared = visible && !stats.visible;
        stats.visible = visible;
        if (appeared) statsTask.now();
      }).observe(card);
    } else {
      stats.visible = true;
    }
    for (const b of document.querySelectorAll('#statsRange button')) {
      b.addEventListener('click', () => {
        stats.days = Number(b.dataset.days) || 7;
        statsTask.now();
      });
    }
    $('statsWorldSelect').addEventListener('change', (e) => {
      stats.world = e.target.value;
      stats.player = '';
      statsTask.now();
    });
    $('statsPlayer').addEventListener('change', (e) => {
      stats.player = e.target.value;
      renderStats();
      statsHeatTask.now();
    });
    // The heat colours come from CSS (--spot-1..5, light and dark sets): redrawn when the theme changes (theme.js).
    document.addEventListener('themechange', () => { renderStatsHeat(); mapDraw(); });
    $('statsHeatDim').addEventListener('change', (e) => {
      stats.heatDim = Number(e.target.value) || 0;
      statsHeatTask.now();
    });
    $('statsHeatCanvas').addEventListener('mousemove', (e) => {
      const v = stats.heatView;
      const c = e.currentTarget;
      if (!v) { c.removeAttribute('title'); return; }
      const r = c.getBoundingClientRect();
      const cx = Math.floor((e.clientX - r.left - v.ox) / v.size) + v.x0, cz = Math.floor((e.clientY - r.top - v.oz) / v.size) + v.z0;
      const s = v.byCell.get(cx + ',' + cz);
      if (s == null) c.removeAttribute('title');
      else c.setAttribute('title', t('stats.heatCell', { x: count(cx * v.n + v.n / 2), z: count(cz * v.n + v.n / 2), time: duration(s / 60) }));
    });
    $('btnStatsReset').addEventListener('click', async () => {
      if (!await ask(t('stats.resetQuestion'), t('stats.resetText'), t('stats.resetYes'), true)) return;
      await action('/api/stats/reset', {});
      statsTask.now();
    });
    let resizeTimer = 0;
    window.addEventListener('resize', () => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => { if (stats.data && stats.visible) renderStats(); }, 200);
    });
  })();

  document.addEventListener('visibilitychange', () => {
    if (document.hidden || state.local == null) return;
    statusTask.now();
    logTask.now();
    positionTask.now();
    mapTask.now();
    liveTask.now();
    heatTask.now();
    internetTask.now();
    statsTask.now();
    if (state.local) phoneTask.now();
  });

  // ------------------------------------------------------------ Startup

  // The session is asked first: opened from a phone, a PIN may be needed; on a phone, operations possible only on the
  // server computer are hidden. With an old panel version that does not know /api/session, the page counts as local if
  // the address is 127.0.0.1 or localhost.
  async function init() {
    let o = null;
    try { o = await apiGet('/api/session'); } catch (e) { /* old panel version or temporary error */ }
    // The panel's language is applied before the login screen (/api/session needs no session). An old panel that does not report the language is Turkish.
    if (o) applyLanguage(o.language === 'en' ? 'en' : 'tr');
    if (state.loginRequired) return;
    state.local = o && typeof o.local === 'boolean' ? o.local : ['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname);
    document.body.classList.toggle('local', state.local);
    document.body.classList.toggle('remote', !state.local);
    if (o && o.loginRequired) {
      showLogin(o.phoneAccess === false ? 'off' : 'start');
      return;
    }
    statusTask.now();
    logTask.now();
    positionTask.now();
    settingTask.now();
    mapTask.now();
    liveTask.now();
    if (state.local) phoneTask.now();
  }

  // ------------------------------------------------------------ Applying the language

  // Parts of the text in **...** are written in bold (the text is not interpreted as HTML).
  function writeRich(e, text) {
    e.textContent = '';
    String(text).split('**').forEach((p, i) => {
      if (p) e.append(i % 2 ? el('b', null, p) : p);
    });
  }

  function staticTexts() {
    for (const e of document.querySelectorAll('[data-i18n]')) e.textContent = t(e.dataset.i18n);
    for (const e of document.querySelectorAll('[data-i18n-rich]')) writeRich(e, t(e.dataset.i18nRich));
    for (const e of document.querySelectorAll('[data-i18n-placeholder]')) e.setAttribute('placeholder', t(e.dataset.i18nPlaceholder));
    for (const e of document.querySelectorAll('[data-i18n-title]')) e.setAttribute('title', t(e.dataset.i18nTitle));
    for (const e of document.querySelectorAll('[data-i18n-aria-label]')) e.setAttribute('aria-label', t(e.dataset.i18nAriaLabel));
  }

  // Texts built by the panel are redrawn in the new language: cached signatures are cleared, online player rows are rebuilt
  // (open "Actions" sections stay open). Sections with no data yet are left alone (their static texts are enough).
  function rerender() {
    for (const e of document.querySelectorAll('[data-signature]')) e.removeAttribute('data-signature');
    const pendingOperation = new Set();
    for (const [name, s] of onlineRows) {
      if (s.detail.open) pendingOperation.add(name);
      s.li.remove();
    }
    onlineRows.clear();
    for (const o of $('formManagement').querySelectorAll('option[data-duration]')) o.textContent = duration(Number(o.value));
    for (const e of console.querySelectorAll('[data-raw]')) e.textContent = rowView(e.dataset.raw);
    const empty = console.querySelector('.empty');
    if (empty) empty.textContent = t('console.empty');
    if ($('btnCheckVersion').disabled) $('btnCheckVersion').textContent = t('version.checking');
    if (state.loginRequired) {
      writeLoginTitle();
      writeLoginDescription();
      return;
    }
    if (state.status || state.disconnected >= 2) renderStatus();
    for (const name of pendingOperation) {
      const s = onlineRows.get(name);
      if (s) s.detail.open = true;
    }
    if (state.worlds) renderWorld();
    renderPacks();
    renderVersion();
    renderSetting(false);
    renderManagement(false);
    renderCloud();
    renderMap();
  }

  let languageInstalled = false;

  // Theme of this device (theme.js keeps and applies it; the choice is not sent to the server).
  function renderThemeSelect() {
    const select = $('selectTheme');
    const pt = window.panelTheme;
    if (!pt) { select.closest('label').classList.add('hidden'); return; }
    select.replaceChildren(...pt.names.map((n) => el('option', { value: n }, t('theme.' + n))));
    select.value = pt.get();
  }
  $('selectTheme').addEventListener('change', (e) => { if (window.panelTheme) window.panelTheme.set(e.target.value); });
  document.addEventListener('themechange', () => { if (window.panelTheme) $('selectTheme').value = window.panelTheme.get(); });

  // Switches the UI to the given language (without reloading). The last language is also stored in the browser: on the next
  // visit the page shows in the right language before the panel answers.
  function applyLanguage(newValue) {
    const d = newValue === 'en' ? 'en' : 'tr';
    try { localStorage.setItem('serverPanelLanguage', d); } catch (e) { /* could not be stored; not a problem */ }
    if (languageInstalled && d === language) return false;
    languageInstalled = true;
    language = d;
    document.documentElement.lang = d;
    initFormats();
    staticTexts();
    renderThemeSelect();
    $('appName').setAttribute('content', t('page.title'));
    document.title = t('page.title');
    if (!state.busy.has('language')) $('selectLanguage').value = d;
    rerender();
    return true;
  }

  // If the language changed, the info is re-read so the panel's own texts (error, step, status messages) come in the new language too.
  function languageChanged(newValue) {
    if (applyLanguage(newValue)) refreshPanelTexts();
  }

  function refreshPanelTexts() {
    if (state.loginRequired) return;
    statusTask.now();
    worldTask.now();
    backupTask.now();
    versionTask.now();
    allowlistTask.now();
    internetTask.now();
    if (state.local) phoneTask.now();
  }

  // The language choice (management section) is saved and applied as soon as it is picked; if saving fails it reverts to the old language.
  $('selectLanguage').addEventListener('change', async (e) => {
    const choice = e.currentTarget;
    const newValue = choice.value === 'en' ? 'en' : 'tr';
    const previous = language;
    const a = state.management && state.management.values;
    if (!a || state.busy.has('language') || newValue === previous) return;
    state.busy.add('language');
    choice.disabled = true;
    applyLanguage(newValue);
    let s = null;
    try {
      s = await apiPost('/api/management', { values: { Language: newValue } });
    } catch (err) { /* reported below */ }
    state.busy.delete('language');
    choice.disabled = false;
    if (s && s.done) {
      a.Language = newValue;
      if (s.message) report(s.message);
      refreshPanelTexts();
      managementTask.now();
    } else {
      applyLanguage(previous);
      choice.value = previous;
      report((s && s.message) || t('common.requestError'), true);
    }
  });

  let savedLanguage = null;
  try {
    savedLanguage = localStorage.getItem('serverPanelLanguage');
    // 2.x stored the language under the old key: read it once; applyLanguage() then writes the new key.
    if (savedLanguage === null) savedLanguage = localStorage.getItem('sunucuPaneliDil');
  } catch (e) { /* the browser does not allow it */ }
  applyLanguage(savedLanguage === 'en' ? 'en' : 'tr');
  addLog([], true);
  init();
})();

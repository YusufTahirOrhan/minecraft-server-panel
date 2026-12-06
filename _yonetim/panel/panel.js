// Sunucu Paneli arayüzü. Veriler bu bilgisayardaki SunucuPaneli.exe'den okunur.
'use strict';
(() => {
  const $ = (id) => document.getElementById(id);

  const DURUM_ADI = {
    kapali: 'Kapalı',
    basliyor: 'Başlıyor…',
    calisiyor: 'Çalışıyor',
    kapaniyor: 'Kapanıyor…',
    sahipsiz: 'Yönetimsiz çalışıyor',
    baglanti: 'Panel bağlantısı yok'
  };
  const MOD_ADI = { survival: 'Hayatta kalma', creative: 'Yaratıcı', adventure: 'Macera' };
  const ZORLUK_ADI = { peaceful: 'Barışçıl', easy: 'Kolay', normal: 'Normal', hard: 'Zor' };
  const BOYUT_ADI = ['Üst Dünya', 'Nether', 'End'];
  const TUR_ADI = { kararli: 'Kararlı', onizleme: 'Önizleme' };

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
  const KURALLAR = [
    { ad: 'showCoordinates', metin: 'Koordinatlar ekranda görünsün' },
    { ad: 'keepInventory', metin: 'Ölünce eşyalar kaybolmasın' },
    { ad: 'playersSleepingPercentage', metin: 'Geceyi geçmek için bir kişinin uyuması yetsin', acik: '1', kapali: '100', acikMi: (v) => Number(v) <= 1 },
    { ad: 'doDayLightCycle', metin: 'Zaman ilerlesin (kapalıysa gün hep aynı saatte kalır)' },
    { ad: 'doWeatherCycle', metin: 'Hava kendiliğinden değişsin' },
    { ad: 'doMobSpawning', metin: 'Yaratıklar doğsun' },
    { ad: 'mobGriefing', metin: 'Yaratıklar bloklara zarar verebilsin (Creeper patlaması vb.)' },
    { ad: 'pvp', metin: 'Oyuncular birbirine vurabilsin' },
    { ad: 'doFireTick', metin: 'Ateş yayılsın' },
    { ad: 'tntExplodes', metin: 'TNT patlasın' },
    { ad: 'naturalRegeneration', metin: 'Can kendiliğinden dolsun' },
    { ad: 'doImmediateRespawn', metin: 'Ölünce bekleme ekranı olmadan yeniden doğulsun' }
  ];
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

  const sayiBicim = new Intl.NumberFormat('tr-TR', { maximumFractionDigits: 1 });
  const saatBicim = new Intl.DateTimeFormat('tr-TR', { hour: '2-digit', minute: '2-digit' });
  const gunBicim = new Intl.DateTimeFormat('tr-TR', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
  const yilBicim = new Intl.DateTimeFormat('tr-TR', { day: 'numeric', month: 'short', year: 'numeric' });
  const tamBicim = new Intl.DateTimeFormat('tr-TR', { dateStyle: 'long', timeStyle: 'short' });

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
    if (dakika < 1) return '1 dakikadan az';
    const gun = Math.floor(dakika / 1440);
    const saat = Math.floor((dakika % 1440) / 60);
    const dk = dakika % 60;
    if (gun) return gun + ' gün' + (saat ? ' ' + saat + ' sa' : '');
    if (saat) return saat + ' sa' + (dk ? ' ' + dk + ' dk' : '');
    return dk + ' dk';
  }

  function goreli(s) {
    const d = tarih(s);
    if (!d) return '—';
    const dk = (Date.now() - d.getTime()) / 60000;
    if (dk < 1) return 'az önce';
    if (dk < 60) return Math.floor(dk) + ' dk önce';
    const bugun = new Date();
    bugun.setHours(0, 0, 0, 0);
    if (d >= bugun) return 'bugün ' + saatBicim.format(d);
    const dun = new Date(bugun);
    dun.setDate(dun.getDate() - 1);
    if (d >= dun) return 'dün ' + saatBicim.format(d);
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
    return [MOD_ADI[mod] || mod, ZORLUK_ADI[zorluk] || zorluk].filter(Boolean).join(' · ');
  }

  function renkSinifi(ad) {
    let h = 0;
    for (const c of String(ad)) h = (h * 31 + c.codePointAt(0)) >>> 0;
    return 'renk' + (h % 8);
  }

  function avatar(ad, cevrimdisi) {
    const ilk = Array.from(String(ad || '?').trim())[0] || '?';
    return el('div', { class: 'avatar ' + renkSinifi(ad) + (cevrimdisi ? ' cevrimdisi' : ''), 'aria-hidden': 'true' },
      ilk.toLocaleUpperCase('tr-TR'));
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
      bildir('İstek gönderilemedi; panel kapanmış olabilir.', true);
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
    evet.textContent = evetMetni || 'Evet';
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
    if (tamam) bildir(basariMetni || 'Kopyalandı: ' + metin);
    else bildir('Kopyalanamadı. Elle yazın: ' + metin, true);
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
    $('rozetMetin').textContent = DURUM_ADI[durum] || durum;
    $('perde').classList.toggle('gizli', hal.kopuk < 2);
    dugmeleriAyarla();
    seritCiz();
    bagliCiz();
    gecmisCiz();
    if (!d) return;

    const oyuncuSayisi = dizi(d.oyuncular).length;
    document.title = 'Sunucu Paneli · ' + (DURUM_ADI[durum] || durum) +
      (durum === 'calisiyor' ? ' (' + oyuncuSayisi + '/' + (d.maxOyuncu || '?') + ')' : '');

    const ipler = adresSirasi(dizi(d.ip));
    $('ustAdres').textContent = ipler.length
      ? 'Yerel ağ adresi ' + ipler.join(', ') + ' · bağlantı noktası ' + d.port
      : 'Ağ bağlantısı bulunamadı';

    // Durum
    const dd = $('dDurum');
    dd.textContent = '';
    if (d.durum === 'calisiyor') {
      const t = tarih(d.hazir || d.baslangic);
      const dk = t ? (Date.now() - t.getTime()) / 60000 : 0;
      dd.append(DURUM_ADI.calisiyor, el('span', { class: 'alt' }, dk < 1 ? 'az önce açıldı' : 'açılalı ' + sure(dk)));
    } else if (d.durum === 'basliyor') {
      dd.append(DURUM_ADI.basliyor, el('span', { class: 'alt' }, 'dünya yükleniyor'));
    } else if (d.durum === 'kapaniyor') {
      dd.append(DURUM_ADI.kapaniyor, el('span', { class: 'alt' }, 'dünya kaydediliyor, yedek alınıyor'));
    } else if (d.durum === 'sahipsiz') {
      dd.append('Yönetimsiz çalışıyor', el('span', { class: 'alt' }, 'yukarıdaki uyarıya bakın'));
    } else {
      dd.append(DURUM_ADI.kapali, el('span', { class: 'alt' },
        d.guncellemeSuruyor ? 'güncelleme sürüyor'
          : bakimSuruyor() ? 'yedek geri yükleniyor'
          : 'açmak için Başlat düğmesine basın'));
    }

    // Adres
    const ip = ipler[0];
    $('dAdres').textContent = ip || 'Ağ bağlantısı yok';
    $('btnKopyala').classList.toggle('gizli', !ip);
    $('dPort').textContent = 'bağlantı noktası ' + d.port + (d.sunucuAdi ? ' · LAN listesinde "' + d.sunucuAdi + '"' : '');
    // Birden fazla ağ bağlantısı varsa (ör. VPN, kablolu ve kablosuz ağ) ilk adres telefonların ağında olmayabilir.
    sonucYaz($('dDigerAdres'), ipler.length > 1
      ? 'Bilgisayarın birden fazla ağ adresi var; telefonların bağlı olduğu Wi-Fi ağındaki adresi kullanın. Diğerleri: ' +
        ipler.slice(1).join(', ')
      : null);

    // Dünya
    const w = hal.dunyalar;
    const dunya = $('dDunya');
    dunya.textContent = '';
    dunya.append(d.dunya || '—');
    const acik = d.durum === 'calisiyor' || d.durum === 'basliyor' || d.durum === 'kapaniyor';
    let alt;
    if (acik && d.ayarDunya && d.ayarDunya !== d.dunya) alt = 'sonraki açılışta: ' + d.ayarDunya;
    else {
      if (acik) alt = 'şu an açık';
      else if (w && w.bekleyenYeni && w.bekleyenYeni === d.dunya) alt = 'yeni; ilk açılışta oluşturulacak';
      else alt = 'sunucu açılınca bu dünya açılır';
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
      oy.append('en fazla ' + (d.maxOyuncu || '?'));
    }

    // Sürüm
    const sv = $('dSurum');
    sv.textContent = '';
    sv.append(d.surum || '—');
    if (hal.surum && hal.surum.guncellemeVar) sv.append(' ', el('span', { class: 'etiket uyari' }, 'güncelleme var'));

    // Kaynak kullanımı
    const k = d.kaynak;
    $('dKaynak').textContent = k ? '%' + sayi(k.cpu) + ' işlemci · ' + sayi(k.ramMB) + ' MB bellek' : '—';

    // Son kapanış
    const sk = d.sonKapanis;
    const skEl = $('dSonKapanis');
    skEl.textContent = '';
    if (!sk || !sk.Zaman) skEl.append('Henüz kayıt yok');
    else {
      skEl.append(goreli(sk.Zaman));
      const hatalar = dizi(sk.Hatalar).filter(Boolean);
      const otomatik = 'kimse olmadığı için otomatik kapandı';
      const parca = [];
      if (sk.Otomatik) parca.push(otomatik);
      if (sk.Yedek) parca.push('yedek alındı (' + sayi(sk.YedekMB) + ' MB)');
      if (sk.Zorla) parca.push('sunucu zorla kapatıldı');
      if (hatalar.length) {
        if (sk.Otomatik) skEl.append(el('span', { class: 'alt' }, otomatik));
        skEl.append(el('span', { class: 'alt hata-metin' }, 'Sorun: ' + hatalar.join(' · ')));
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
    return 'kimse yok · ' + (kalan < 1 ? 'birazdan' : sure(Math.ceil(kalan)) + ' sonra') + ' otomatik kapanır';
  }

  function dugmeleriAyarla() {
    const d = baglanti() ? hal.durum : null;
    const m = hal.mesgul;
    const islem = m.has('baslat') || m.has('kapat');
    const baslat = $('btnBaslat');
    const kapat = $('btnKapat');
    baslat.disabled = !d || islem || d.durum !== 'kapali' || !!d.guncellemeSuruyor || bakimSuruyor();
    kapat.disabled = !d || islem || !(d.durum === 'calisiyor' || d.durum === 'basliyor');
    baslat.textContent = m.has('baslat') ? 'Başlatılıyor…' : 'Başlat';
    kapat.textContent = m.has('kapat') ? 'Kapatılıyor…' : 'Kapat';

    const hazir = !!d && d.durum === 'calisiyor';
    const oyuncuVar = hazir && dizi(d.oyuncular).length > 0;
    $('girKomut').disabled = !hazir;
    $('formKomut').querySelector('button').disabled = !hazir;
    $('girMesaj').disabled = !oyuncuVar;
    $('formMesaj').querySelector('button').disabled = !oyuncuVar;
    $('girKomut').placeholder = hazir ? 'Sunucu komutu (örn. list)' : 'Sunucu çalışırken komut gönderilebilir';
    $('girMesaj').placeholder = oyuncuVar ? 'Tüm oyunculara mesaj'
      : hazir ? 'Biri bağlanınca mesaj gönderilebilir' : 'Sunucu çalışırken mesaj gönderilebilir';

    // Hızlı komutlar: sunucu çalışırken; "herkes için" olanlar ancak biri bağlıyken.
    for (const b of $('kartKomutlar').querySelectorAll('button[data-komut], button[data-zorluk]')) {
      b.disabled = !hazir || b.dataset.bekliyor === '1' || (b.hasAttribute('data-oyuncu') && !oyuncuVar);
    }
    $('komutBilgi').classList.toggle('gizli', hazir);
    $('komutBilgi').textContent = d && d.guncellemeSuruyor ? 'Güncelleme sürüyor.' : 'Sunucu çalışırken kullanılabilir.';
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
        metin = 'Sunucu, yönetim süreci olmadan çalışıyor; panelden kapatılamaz. ' +
          (hal.yerel === false ? 'Bilgisayarın masaüstündeki' : 'Masaüstündeki') + ' "Sunucuyu Kapat" kısayolunu çalıştırın.';
      } else if (d.guncellemeSuruyor) {
        metin = 'Sunucu güncelleniyor. Güncelleme bitene kadar başlatılamaz.';
      } else if (bakimSuruyor()) {
        metin = 'Yedek geri yükleniyor. Bitene kadar sunucu başlatılamaz ve dünya değiştirilemez.';
      } else if (hal.eskiOturum >= 2) {
        metin = 'Önceki oturum düzgün kapanmamış (örneğin bilgisayar kapandı). Güç ayarları hâlâ sunucu modunda olabilir.';
        dugme = el('button', { class: 'dugme ikincil kucuk', onclick: gucDuzelt }, 'Güç ayarlarını düzelt');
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
    s.rozet = el('span', { class: 'etiket yonetici gizli', title: 'Bu oyuncu yönetici (operator)' }, 'yönetici');
    s.at = el('button', {
      class: 'dugme ikincil kucuk',
      title: ad + ' adlı oyuncuyu sunucudan çıkar',
      'aria-label': ad + ' adlı oyuncuyu sunucudan çıkar',
      onclick: () => oyuncuAt(ad)
    }, 'Çıkar');
    const k = (metin, fn, baslik) => el('button', { type: 'button', class: 'dugme ikincil kucuk', title: baslik, onclick: fn }, metin);
    s.hedef = el('select', { class: 'kucuk-secim', 'aria-label': ad + ' kimin yanına ışınlansın' });
    s.git = k('Yanına ışınla', () => isinla(ad, s.hedef.value), ad + ' seçilen oyuncunun yanına gider');
    s.yetki = k('Yönetici yap', () => yetkiDegistir(ad, s));
    s.islem = el('fieldset', { class: 'islem-ic' },
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, 'Işınla'), s.hedef, s.git,
        k('Herkesi yanına çağır', () => herkesiCagir(ad), 'Bağlı herkes ' + ad + ' adlı oyuncunun yanına ışınlanır')),
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, 'Oyun modu'),
        ['survival', 'creative', 'adventure'].map((m) => k(MOD_ADI[m], () => modDegistir(ad, m)))),
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, 'Sağlık'),
        k('İyileştir ve doyur', () => iyilestir(ad), 'Canı ve açlığı dolar')),
      el('div', { class: 'dugme-satir' }, el('span', { class: 'islem-etiket' }, 'Yetki'), s.yetki));
    s.li = el('li', null,
      avatar(ad, false),
      el('div', { class: 'govde' }, el('div', { class: 'ad' }, ad, ' ', s.rozet), el('div', { class: 'alt' }, s.sure), s.konum,
        el('details', { class: 'islem' }, el('summary', null, 'İşlemler'), s.islem)),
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
    s.yetki.textContent = mesgul ? 'Gönderiliyor…' : yonetici ? 'Yöneticilikten çıkar' : 'Yönetici yap';
    s.yetki.title = yonetici ? o.ad + ' artık yönetici olmasın' : o.ad + ' yönetici olsun';
  }

  async function yetkiDegistir(ad, s) {
    if (!adGuvenli(ad)) return;
    const yap = !s.yonetici;
    if (yap) {
      const tamam = await sor(ad + ' yönetici olsun mu?',
        'Yönetici, oyunun içinden komut kullanabilir (hileler açıksa): ışınlanma, oyun modunu değiştirme, başkalarını sunucudan çıkarma gibi. Yalnızca güvendiğiniz kişileri yönetici yapın.',
        'Yönetici yap');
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
    if (!digerleri.length) s.hedef.append(el('option', { value: '' }, 'başka oyuncu yok'));
    else if (digerleri.includes(secili)) s.hedef.value = secili;
    s.hedef.disabled = !digerleri.length;
    s.git.disabled = !digerleri.length;
  }

  async function isinla(ad, hedef) {
    if (!adGuvenli(ad) || !adGuvenli(hedef)) return;
    await komutGonder('tp "' + ad + '" "' + hedef + '"', ad + ', ' + hedef + ' adlı oyuncunun yanına ışınlandı.');
  }

  async function herkesiCagir(ad) {
    if (!adGuvenli(ad)) return;
    const tamam = await sor('Herkes ' + ad + ' adlı oyuncunun yanına ışınlansın mı?',
      'Bağlı bütün oyuncular bulundukları yerden alınıp ' + ad + ' adlı oyuncunun yanına gönderilir.', 'Işınla');
    if (tamam) await komutGonder('tp @a "' + ad + '"', 'Herkes ' + ad + ' adlı oyuncunun yanına ışınlandı.');
  }

  async function modDegistir(ad, mod) {
    if (!adGuvenli(ad)) return;
    await komutGonder('gamemode ' + mod + ' "' + ad + '"', ad + ' artık ' + (MOD_ADI[mod] || mod).toLocaleLowerCase('tr-TR') + ' modunda.');
  }

  async function iyilestir(ad) {
    if (!adGuvenli(ad)) return;
    await komutGonder(['effect "' + ad + '" instant_health 1 4 true', 'effect "' + ad + '" saturation 1 10 true'],
      ad + ' iyileştirildi ve doyuruldu.');
  }

  function konumYaz(kap, k) {
    const var_ = !!k && k.x != null && k.y != null && k.z != null;
    const imza = var_ ? [k.boyut, Math.floor(k.x), Math.floor(k.y), Math.floor(k.z)].join(',') : '-';
    if (kap.dataset.imza === imza) return;
    kap.dataset.imza = imza;
    kap.textContent = '';
    if (!var_) {
      kap.append(el('span', { class: 'alt' }, 'konum bekleniyor…'));
      return;
    }
    const b = Number(k.boyut) || 0;
    kap.append(
      el('span', { class: 'etiket boyut' + (b >= 0 && b <= 2 ? b : 0) }, BOYUT_ADI[b] || 'Boyut ' + b),
      el('span', { class: 'mono', title: 'Konum (X, Y, Z)' },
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
      s.sure.textContent = g ? 'bağlanalı ' + sure((Date.now() - g.getTime()) / 60000) : 'bağlı';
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
      const metin = !d ? 'Bağlantı bekleniyor…'
        : d.durum === 'calisiyor' ? 'Şu an kimse bağlı değil.'
        : d.durum === 'basliyor' ? 'Sunucu açılıyor…'
        : d.durum === 'kapaniyor' ? 'Sunucu kapanıyor…'
        : 'Sunucu kapalı.';
      if (!bos) {
        bos = el('li', { class: 'bos' });
        ul.append(bos);
      }
      bos.textContent = metin;
    }
    $('oyuncuSayac').textContent = d && d.durum === 'calisiyor' ? liste.length + ' / ' + (d.maxOyuncu || '?') + ' bağlı' : '';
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
        el('div', { class: 'govde' }, el('div', { class: 'ad' }, o.ad), el('div', { class: 'alt' }, 'son görülme ' + o.son)),
        el('div', { class: 'istatistik' }, 'toplam ', el('b', null, o.toplam), el('br'), o.oturum + ' kez bağlandı')));
    }
    if (!satirlar.length) {
      ul.append(el('li', { class: 'bos' }, hal.gecmis.length
        ? 'Tanınan herkes şu an bağlı.'
        : 'Henüz kimse bağlanmadı. Sunucuya bir kez giren herkes burada görünür.'));
    }
  }

  async function oyuncuAt(ad) {
    const tamam = await sor(ad + ' sunucudan çıkarılsın mı?',
      'Oyuncunun bağlantısı kesilir. İsterse hemen yeniden girebilir.', 'Çıkar', true);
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
      ul.append(el('li', { class: 'bos' }, 'Sunucu çalışırken görünür ve değiştirilebilir.'));
      return;
    }
    if (!k) {
      ul.append(el('li', { class: 'bos' }, hal.kuralYukleniyor ? 'Sunucudan okunuyor…' : 'Okunamadı. Yenile düğmesine basın.'));
      return;
    }
    for (const r of KURALLAR) {
      if (!(r.ad in k)) continue;
      const kutu = el('input', { type: 'checkbox' });
      kutu.checked = r.acikMi ? r.acikMi(k[r.ad]) : k[r.ad] === 'true';
      kutu.addEventListener('change', () => kuralDegistir(r, kutu));
      ul.append(el('li', null, el('label', { class: 'kural', title: 'gamerule ' + r.ad }, kutu, el('span', null, r.metin))));
    }
    if (!ul.childElementCount) ul.append(el('li', { class: 'bos' }, 'Sunucu oyun kurallarını bildirmedi.'));
  }

  async function kurallariYukle(elle) {
    if (!sunucuHazir() || hal.kuralYukleniyor) return;
    hal.kuralYukleniyor = true;
    kuralCiz();
    try {
      const s = await gonder('/api/kurallar', {});
      if (s.tamam && s.kurallar) hal.kurallar = s.kurallar;
      else if (elle) bildir(s.mesaj || 'Oyun kuralları okunamadı.', true);
    } catch (e) {
      if (elle) bildir('Oyun kuralları okunamadı.', true);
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
    const tamam = await komutGonder('gamerule ' + r.ad + ' ' + deger, r.metin + ': ' + (acik ? 'açık' : 'kapalı'));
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
    $('btnAyarKaydet').textContent = mesgul ? 'Kaydediliyor…' : 'Kaydet';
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

  function yonetimCiz(zorla) {
    const a = hal.yonetim && hal.yonetim.degerler;
    if (a && (!hal.yonetimKirli || zorla)) {
      const f = $('formYonetim').elements;
      if (a.otoKapanmaDakika != null) {
        const secim = f.namedItem('otoKapanmaDakika');
        const dk = String(a.otoKapanmaDakika);
        // Listede olmayan bir süre (elle yazılmış dosya) da doğru görünsün.
        if (!Array.from(secim.options).some((o) => o.value === dk)) secim.append(el('option', { value: dk }, sure(Number(dk))));
        secim.value = dk;
      }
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
    kaydet.textContent = mesgul ? 'Kaydediliyor…' : 'Kaydet';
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
        parca.push('kimse yokken ' + (secenek ? secenek.textContent : sure(dk)) + ' sonra kapanır');
      } else {
        parca.push('otomatik kapanma kapalı');
      }
      parca.push('hoş geldin mesajı ' + (a.hosgeldinAcik ? 'açık' : 'kapalı'));
    }
    const ozet = $('yonetimOzet');
    const imza = JSON.stringify([parca, hal.yonetimKirli]);
    if (ozet.dataset.imza === imza) return;
    ozet.dataset.imza = imza;
    ozet.textContent = parca.length ? '· ' + parca.join(' · ') : '';
    if (hal.yonetimKirli) ozet.append(' ', el('span', { class: 'uyari-metin' }, '· kaydedilmedi'));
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
    anahtar.title = acik && internet ? 'İnternetten katılım açıkken kapatılamaz.'
      : bakim ? 'Yedek geri yüklenirken değiştirilemez.' : '';
    const durum = $('izinDurum');
    durum.textContent = !iz ? ''
      : okunamadi ? (acik ? 'Açık, ancak ' : 'Kapalı: aynı ağdaki herkes girebilir. ') + String(iz.hata)
      : !acik ? 'Kapalı: aynı ağdaki herkes girebilir.'
      : liste.length ? 'Açık: yalnızca listedeki ' + liste.length + ' kişi girebilir.'
      : 'Açık ama liste boş; şu an kimse yeni giriş yapamaz.';
    durum.classList.toggle('hata-metin', !!iz && (okunamadi || (acik && !liste.length)));
    $('izinSayac').textContent = iz && !okunamadi ? liste.length + ' kişi' : '';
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
              title: x.ad + ' adlı oyuncuyu listeden çıkar',
              'aria-label': x.ad + ' adlı oyuncuyu listeden çıkar',
              'data-anahtar': x.ad,
              onclick: () => izinSil(x.ad)
            }, 'Çıkar')));
        }
        if (!liste.length) {
          ul.append(el('li', { class: 'bos' }, iz ? (okunamadi ? 'Liste okunamadı.' : 'Liste boş. Aşağıya oyuncunun adını yazıp ekleyin.')
            : !d ? 'Bağlantı bekleniyor…'
            : hal.izinHata ? 'Liste okunamadı.' : 'Okunuyor…'));
        }
        cipler.textContent = '';
        for (const x of bilinen) {
          cipler.append(el('button', {
            type: 'button',
            class: 'cip',
            disabled: kilitli,
            title: x.ad + ' adlı oyuncuyu listeye ekle',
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
    let metin = 'Listede olmayan biri girmeye çalışırsa sunucu onu almaz.';
    if (bagli.length) metin += ' Şu an bağlı olanlar listeye kendiliğinden eklenir.';
    if (disarida.length) {
      metin += ' Listede olmayan tanınan oyuncular: ' + disarida.slice(0, 8).join(', ') +
        (disarida.length > 8 ? ' ve ' + (disarida.length - 8) + ' kişi daha' : '') +
        '. Girebilmeleri için önce onları da listeye ekleyin.';
    }
    return sor('Yalnızca listedekiler girebilsin mi?', metin, 'Aç');
  }

  // ------------------------------------------------------------ İnternetten katılım (playit.gg)
  // Kurulum (aracı indirme, playit.gg hesabına bağlama, bağlantıyı kaldırma) yalnızca sunucu bilgisayarından yapılır;
  // aç/kapa, durum ve adres telefondan girenlere de görünür. Tünel durumunu sunucu (sunucu-host.ps1) yazar.

  const INTERNET_DURUM_ADI = { kapali: 'Kapalı', baslatiliyor: 'Başlatılıyor', acik: 'Açık', hata: 'Sorun var' };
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
    metinYaz(b, iptalEdiliyor ? 'İptal ediliyor…' : 'İptal');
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
    const metin = acik == null ? 'İzin listesi okunuyor…'
      : !acik ? 'İzin listesi kapalı. İnternetten katılım için açık olmalı.'
      : okunamadi ? 'İzin listesi okunamadı (allowlist.json bozuk ya da başka bir programda açık olabilir).'
      : kisi === 0 ? 'İzin listesi açık ama boş. Önce listeye en az bir oyuncu ekleyin.'
      : kisi ? 'İzin listesi açık: yalnızca listedeki ' + kisi + ' kişi girebilir.'
      : 'İzin listesi açık: yalnızca listedekiler girebilir.';
    $('internetKosul').className = 'kosul' + (tur ? ' ' + tur : '');
    metinYaz($('internetKosulMetin'), metin);
    $('btnIzinlereGit').classList.toggle('gizli', tur !== 'eksik');
  }

  function internetCiz() {
    const kart = $('kartInternet');
    kart.classList.toggle('gizli', hal.internetDesteksiz);
    if (hal.internetDesteksiz) return;
    const n = hal.internet;
    const t = tunelBilgisi();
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
    const acik = !!(t ? t.acik : n && n.acik);
    const durum = (t && t.durum) || 'kapali';
    const kilitli = !n || !bagli || mesgul || !!surenIslem;

    $('internetRozet').dataset.durum = durum;
    metinYaz($('internetRozetMetin'), INTERNET_DURUM_ADI[durum] || String(durum));
    kosulCiz();

    // 1. adım: playit aracı
    const indiriliyor = surenIslem === 'indir';
    adimNo($('aracNo'), '1', arac ? 'tamam' : indiriliyor ? 'suruyor' : '');
    metinYaz($('aracBaslik'), arac ? 'playit aracı hazır (playitd ' + ((n && n.aracSurumu) || '2.1.0') + ')' : 'playit aracını indir');
    if (n && n.aracSurumu) metinYaz($('aracSurum'), String(n.aracSurumu));
    if (n && Number(n.aracBoyutu) > 0) metinYaz($('aracBoyut'), boyutMetni(Number(n.aracBoyutu)));
    $('aracAciklama').classList.toggle('gizli', arac);
    const indir = $('btnAracIndir');
    indir.classList.toggle('gizli', arac || indiriliyor);
    indir.disabled = kilitli;
    metinYaz(indir, istek === 'kur' ? 'Başlatılıyor…' : 'İndir');
    $('aracIlerleme').classList.toggle('gizli', !indiriliyor);
    if (indiriliyor) {
      metinYaz($('aracAdim'), adim || 'Başlatılıyor…');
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
    metinYaz($('hesapBaslik'), hesap ? 'playit.gg hesabına bağlı' : 'playit.gg hesabına bağla');
    $('hesapAciklama').classList.toggle('gizli', hesap || baglaniyor);
    const bagla = $('btnHesapBagla');
    bagla.classList.toggle('gizli', hesap || baglaniyor);
    bagla.disabled = kilitli || !arac;
    bagla.title = arac ? '' : 'Önce playit aracını indirin.';
    metinYaz(bagla, istek === 'bagla' ? 'Başlatılıyor…' : 'Bağla');
    const kaldir = $('btnBaglantiKaldir');
    kaldir.classList.toggle('gizli', !hesap);
    kaldir.disabled = kilitli;
    metinYaz(kaldir, istek === 'sifirla' || surenIslem === 'sifirla' ? 'Kaldırılıyor…' : 'Bağlantıyı kaldır');
    $('hesapTalep').classList.toggle('gizli', !baglaniyor);
    if (baglaniyor) {
      const url = talepBaglantisi();
      sonucYaz($('hesapBaglanti'), url);
      $('btnTalepAc').disabled = !url;
      $('btnTalepKopyala').disabled = !url;
      iptalDugmesi($('btnTalepIptal'), suruyor, mesgul);
      metinYaz($('hesapAdim'), adim || (url ? '' : 'Bağlantı hazırlanıyor…'));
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
    metinYaz($('internetDurum'), istek === 'ac' ? 'Açılıyor…'
      : istek === 'kapat' ? 'Kapatılıyor…'
      : !n ? (hal.internetHata ? 'Bilgi alınamadı.' : 'Okunuyor…')
      : yetim ? 'Sunucu kapalı, ancak playit aracı hâlâ çalışıyor; internetten katılım açık kalmış olabilir.'
      : !acik && durum === 'hata' ? 'Kapalı; playit aracıyla ilgili bir sorun bildirildi.'
      : !acik && !hazir ? (hal.yerel ? 'Önce yukarıdaki iki adımı tamamlayın.' : 'Kurulum yalnızca sunucu bilgisayarından yapılabilir.')
      : !acik ? 'Kapalı: yalnızca aynı ağdaki oyuncular katılabilir.'
      : durum === 'acik' ? 'Açık: farklı ağdaki arkadaşlarınız da katılabilir.'
      : durum === 'baslatiliyor' ? 'Açık; bağlantı hazırlanıyor…'
      : durum === 'hata' ? 'Açık, ancak bağlantı kurulamadı.'
      : sunucu === 'calisiyor' ? 'Açık; birkaç saniye içinde başlar.'
      : sunucu === 'basliyor' ? 'Açık; sunucu açılıyor.'
      : sunucu === 'kapaniyor' ? 'Açık; sunucu kapanıyor.'
      : 'Açık; sunucu kapalı.');

    // Durum: arkadaşların yazacağı adres, son bilinen adres (sunucu kapalıyken), playit.gg iletisi, düğmeler.
    const adres = t && t.adres ? String(t.adres) : null;
    const port = String(internetPortu(t));
    const adresVar = acik && durum === 'acik' && !!adres;
    $('internetAdresKutu').classList.toggle('gizli', !adresVar);
    if (adresVar) {
      metinYaz($('internetAdres'), adres);
      metinYaz($('internetPort'), port);
    }
    sonucYaz($('internetSonAdres'), acik && durum === 'kapali' && adres
      ? 'Son bilinen adres: ' + adres + ' · bağlantı noktası ' + port : null);
    const mesaj = t && t.mesaj && (acik || durum === 'hata') ? String(t.mesaj) : null;
    const mesajKutu = $('internetMesaj');
    if (mesaj) mesajKutu.className = 'mesaj ' + (durum === 'hata' ? 'hata' : durum === 'acik' ? 'uyari' : 'bilgi');
    sonucYaz(mesajKutu, mesaj);
    const site = acik && !!t && typeof t.webSitesi === 'string' && PLAYIT_SAYFASI.test(t.webSitesi);
    const yenidenVar = acik && durum === 'hata' && !yetim;
    $('btnTunelSite').classList.toggle('gizli', !site);
    const yeniden = $('btnInternetYeniden');
    yeniden.classList.toggle('gizli', !yenidenVar);
    yeniden.disabled = !bagli || mesgul;
    metinYaz(yeniden, istek === 'yeniden' ? 'Gönderiliyor…' : 'Yeniden dene');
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

  function satirSinifi(s) {
    if (s.startsWith('[Yönetim')) return /HATA/.test(s) ? 'h' : /UYARI/.test(s) ? 'u' : 'y';
    if (/\bERROR\b|\bHATA\b/.test(s)) return 'h';
    if (/\bWARN/.test(s)) return 'u';
    if (/Player connected|Server started/.test(s)) return 'i';
    if (/Player disconnected/.test(s)) return 'c';
    return null;
  }

  // Oyunculara gönderilen mesajlar (tellraw) konsolda okunur biçimde gösterilir; kayıt dosyası değişmez.
  function satirGorunumu(s) {
    const m = /^(\[Yönetim [^\]]+\]) > tellraw @a (\{.*\})$/.exec(s);
    if (!m) return s;
    try {
      const metin = dizi(JSON.parse(m[2]).rawtext).map((p) => (p && p.text) || '').join('').replace(/§./g, '');
      return m[1] + ' Oyunculara mesaj: ' + metin;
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
      for (const s of satirlar) parca.append(el('div', { class: satirSinifi(s) }, satirGorunumu(s)));
      konsol.append(parca);
      while (konsol.childElementCount > 1500) konsol.firstElementChild.remove();
    }
    if (!konsol.childElementCount) {
      konsol.append(el('div', { class: 'bos' }, 'Henüz kayıt yok. Sunucu başlatıldığında çıktısı burada görünür.'));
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
      : guncellemeSuruyor() ? 'Güncelleme sürerken dünya değiştirilemez.'
      : bakimSuruyor() ? 'Yedek geri yüklenirken dünya değiştirilemez.'
      : !baglanti() ? 'Panel bağlantısı bekleniyor.'
      : 'Dünya değiştirmek ya da yeni dünya oluşturmak için önce sunucuyu kapatın.';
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
            el('div', { class: 'ad' }, w.bekleyenYeni, ' ', el('span', { class: 'etiket yeni' }, 'yeni')),
            el('div', { class: 'alt' }, ['ilk açılışta oluşturulacak', ayarMetni(w.mod, w.zorluk), w.tohum ? 'tohum ' + w.tohum : null]
              .filter(Boolean).join(' · '))),
          el('span', { class: 'etiket acik' }, 'Seçili')));
      }
      for (const x of dizi(w.dunyalar)) {
        const ayar = x.aktif ? { mod: w.mod, zorluk: w.zorluk } : x.ayar;
        const sag = x.aktif
          ? el('span', { class: 'etiket acik' }, acik ? 'Açık' : 'Seçili')
          : el('button', {
            class: 'dugme ikincil kucuk',
            disabled: !kapali,
            title: kapali ? 'Sunucu bir sonraki açılışta bu dünyayı açar' : 'Önce sunucuyu kapatın',
            'data-anahtar': x.klasor,
            onclick: () => dunyaSec(x)
          }, 'Seç');
        ul.append(el('li', { class: 'dunya' + (x.aktif ? ' aktif' : '') },
          el('div', { class: 'govde' },
            el('div', { class: 'ad' }, x.ad, x.ad !== x.klasor ? el('span', { class: 'alt' }, ' · klasör: ' + x.klasor) : null),
            el('div', { class: 'alt' }, boyutMetni(x.bayt, x.boyutMB) + ' · son oynanma ',
              el('span', { 'data-zaman': x.sonDegisiklik }, goreli(x.sonDegisiklik)),
              ayar ? ' · ' + ayarMetni(ayar.mod, ayar.zorluk) : null)),
          sag));
      }
      if (!ul.childElementCount) ul.append(el('li', { class: 'bos' }, 'Henüz dünya yok.'));
    });
  }

  async function dunyaSec(x) {
    const tamam = await sor('"' + x.ad + '" seçilsin mi?',
      'Sunucu bir sonraki başlatılışında bu dünyayı açar. Şu anki dünya silinmez; istediğiniz zaman yeniden seçebilirsiniz.', 'Seç');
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

    $('sKurulu').textContent = s.kurulu || 'bilinmiyor';
    const kararli = $('sKararli');
    kararli.textContent = '';
    kararli.append(s.kararli || '—');
    if (s.guncellemeVar) kararli.append(' ', el('span', { class: 'etiket uyari' }, 'yeni'));
    else if (s.kararli && s.kararli === s.kurulu) kararli.append(' ', el('span', { class: 'etiket acik' }, 'kurulu'));
    $('sOnizleme').textContent = s.onizleme || '—';
    $('sKontrol').textContent = s.sonKontrol ? goreli(s.sonKontrol) : 'henüz yapılmadı';

    const kutu = $('sGuncelle');
    kutu.textContent = '';
    const g = s.guncelleme;
    if (s.hata) kutu.append(el('p', { class: 'mesaj hata' }, s.hata));
    if (g && g.suruyor) {
      const yuzde = g.Yuzde == null ? null : Math.max(0, Math.min(100, Number(g.Yuzde)));
      kutu.append(el('div', { class: 'ilerleme' },
        el('div', { class: 'ilerleme-ust' },
          el('span', null, g.Asama || 'Güncelleniyor…'),
          el('span', { class: 'soluk' }, yuzde == null ? '' : '%' + Math.round(yuzde))),
        el('progress', { max: '100', value: yuzde == null ? null : String(yuzde), 'aria-label': 'Güncelleme ilerlemesi' })));
      return;
    }
    if (g && g.Durum === 'calisiyor' && !g.suruyor) {
      kutu.append(el('p', { class: 'mesaj hata' }, 'Son güncelleme yarıda kaldı. Sunucu dosyaları değişmediyse eski sürümle çalışmaya devam eder; yeniden deneyebilirsiniz.'));
    } else if (g && g.Durum === 'hata' && yakin(g.Bitis, 72)) {
      kutu.append(el('p', { class: 'mesaj hata' }, 'Son güncelleme yapılamadı: ' + (g.Mesaj || 'bilinmeyen hata')));
    } else if (g && g.Durum === 'bitti' && g.Yeni && yakin(g.Bitis, 72)) {
      const ne = g.Eski && g.Eski !== g.Yeni ? g.Eski + ' → ' + g.Yeni + ' güncellendi' : g.Yeni + ' yeniden kuruldu';
      kutu.append(el('p', { class: 'mesaj tamam' }, ne + ' (' + goreli(g.Bitis) + ').'));
    }
    if (s.guncellemeVar) {
      // Güncelleme yalnızca sunucu bilgisayarındaki panelden başlatılabilir (telefonda düğme yok).
      const dugme = hal.yerel ? el('button', {
        class: 'dugme birincil',
        disabled: !kapali || hal.mesgul.has('guncelle'),
        onclick: guncelle
      }, hal.mesgul.has('guncelle') ? 'Başlatılıyor…' : 'Sunucuyu güncelle') : null;
      kutu.append(el('div', { class: 'guncelle-kutu' },
        el('p', null, 'Yeni sürüm çıktı: ', el('b', null, s.kararli), '. Telefonlar güncellendiyse sunucuyu da güncelleyin.'),
        dugme,
        el('p', { class: 'not' }, !hal.yerel
          ? 'Güncelleme yalnızca sunucu bilgisayarındaki panelden başlatılabilir.'
          : kapali
          ? 'Önce otomatik yedek alınır; dünyalar ve ayarlar korunur.'
          : bakim ? 'Yedek geri yüklenirken güncellenemez.'
          : 'Güncellemek için önce sunucuyu kapatın.')));
    } else if (s.kurulu && s.kararli && !s.hata) {
      kutu.append(el('p', { class: 'mesaj tamam' }, 'Sunucu en son sürümde.'));
    }

    const ul = $('sGecmis');
    ul.textContent = '';
    for (const x of dizi(s.gecmis)) {
      ul.append(el('li', null,
        el('span', { class: 'mono' }, x.surum),
        el('span', { class: 'etiket' + (x.tur === 'kararli' ? ' acik' : '') }, TUR_ADI[x.tur] || x.tur),
        x.surum === s.kurulu ? el('span', { class: 'etiket yeni' }, 'kurulu') : null,
        el('span', { class: 'sag soluk', title: tamTarih(x.ilkGorulme) }, 'ilk görülme ' + goreli(x.ilkGorulme))));
    }
    if (!ul.childElementCount) ul.append(el('li', { class: 'bos' }, 'Henüz kayıt yok.'));
  }

  async function guncelle() {
    const s = hal.surum;
    const tamam = await sor('Sunucu güncellensin mi?',
      (s.kurulu || '?') + ' sürümünden ' + s.kararli + ' sürümüne geçilecek. Önce yedek alınır; dünyalar ve ayarlar korunur. İndirme birkaç dakika sürebilir.',
      'Güncelle');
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
          alt.push(dunyalar.length === 1 ? 'dünya: ' + dunyalar[0] : dunyalar.length ? dunyalar.length + ' dünya' : 'dünya yok');
        }
        alt.push(boyutMetni(x.bayt, x.boyutMB));
        const neden = !dunyalar.length ? 'Bu yedekte dünya bulunamadı'
          : bakim ? 'Geri yükleme sürüyor'
          : !bagli ? 'Panel bağlantısı bekleniyor'
          : guncelleme ? 'Güncelleme sürerken geri yüklenemez'
          : !kapali ? 'Önce sunucuyu kapatın'
          : null;
        ul.append(el('li', null,
          el('div', { class: 'govde' },
            el('div', { title: tamTarih(x.tarih) }, el('span', { 'data-zaman': x.tarih }, goreli(x.tarih)),
              x.ad === hal.guvenlikYedegi
                ? [' ', el('span', { class: 'etiket yeni', title: 'Son geri yüklemeden hemen önce alınan yedek' }, 'geri yükleme öncesi')]
                : null),
            el('div', { class: 'alt', title: dunyalar.length > 1 ? dunyalar.join(', ') : null }, alt.join(' · '))),
          el('button', {
            type: 'button',
            class: 'dugme ikincil kucuk',
            disabled: !!neden,
            title: neden || 'Bu yedekteki bir dünyayı geri yükle',
            'data-anahtar': x.ad,
            onclick: () => geriYukle(x)
          }, bakim && hal.geriYuklenen === x.ad ? 'Geri yükleniyor…' : 'Geri yükle')));
      }
      if (!liste.length) ul.append(el('li', { class: 'bos' }, 'Henüz yedek yok. İlk yedek sunucu kapatılınca alınır.'));
    });
    // Geri yüklenen yedek, sırası gelse de bir sonraki yedeğe kadar silinmez: sınırın bir fazlası görülebilir.
    const enFazla = y.enFazla || 10;
    const fazla = liste.length - enFazla;
    const sayac = $('yedekSayac');
    sayac.textContent = Math.min(liste.length, enFazla) + ' / ' + enFazla + (fazla > 0 ? ' (+' + fazla + ' korunan)' : '');
    sayac.title = fazla > 0 ? 'Geri yüklenen yedek, sınır aşılsa da bir sonraki yedeğe kadar silinmez.' : '';
  }

  async function geriYukle(x) {
    const dunyalar = dizi(x.dunyalar).filter(Boolean);
    if (!dunyalar.length || !sunucuKapali() || guncellemeSuruyor()) return;
    const y = hal.yedekler || {};
    const enFazla = y.enFazla || 10;
    let metin = (tamTarih(x.tarih) || x.ad) + ' tarihli yedekten seçtiğiniz dünya geri yüklenir. ' +
      'Önce o dünyanın şu anki hali yedeklenir; sonra dünya bu yedekteki kopyasıyla değiştirilir ve sunucu bir sonraki açılışta bu dünyayı açar. ' +
      'Sunucu ayarları değişmez.';
    const tumu = dizi(y.yedekler);
    if (tumu.length >= enFazla) {
      // Liste yeniden eskiye sıralı; geri yüklenen yedek (en eskisi olsa da) bir sonraki yedeğe kadar silinmez.
      metin += tumu[tumu.length - 1] && tumu[tumu.length - 1].ad === x.ad
        ? ' En fazla ' + enFazla + ' yedek tutulur; geri yüklediğiniz bu yedek en eskisi olsa da bir sonraki yedeğe kadar silinmez.'
        : ' En fazla ' + enFazla + ' yedek tutulduğu için yeni yedek alınırken en eski yedek silinir.';
    }
    const dunya = await sor('Yedekten geri yüklensin mi?', metin, 'Geri yükle', true, {
      etiket: 'Geri yüklenecek dünya',
      secenekler: dunyalar.map((ad) => ({ deger: ad, metin: ad === x.aktifDunya ? ad + ' (yedek alınırken seçili olan)' : ad })),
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
      bildir(s.mesaj || (s.tamam ? 'Geri yükleme tamamlandı.' : 'Geri yükleme yapılamadı.'), !s.tamam);
      if (s.tamam && s.guvenlikYedegi) hal.guvenlikYedegi = s.guvenlikYedegi;
    } catch (e) {
      // Yanıt gelmediyse işlem sürüyor olabilir; satır, durum "bitti" diyene kadar "Geri yükleniyor…" kalır.
      bildir('Geri yükleme isteğine yanıt alınamadı. İşlem sürüyorsa bitince listeler yenilenir; ayrıntılar kayıt klasöründeki geri yükleme kaydında.', true);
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
    if (!PIN_KALIBI.test(pin1)) return 'PIN 6–10 rakamdan oluşmalı (yalnızca rakam).';
    if (pin1 !== pin2) return 'İki PIN aynı değil.';
    return null;
  }

  function telefonCiz() {
    const kart = $('kartTelefon');
    const gorunur = hal.yerel === true && !hal.telefonDesteksiz;
    kart.classList.toggle('gizli', !gorunur);
    if (!gorunur) return;
    const t = hal.telefon;
    const bagli = baglanti();
    const mesgul = hal.mesgul.has('telefon');
    const islem = hal.telefonIslem;
    const acik = !!(t && t.acik);

    // İşlem sürerken (soru penceresi dahil) anahtar kullanıcının bıraktığı konumda kalır.
    const anahtar = $('telefonAcik');
    if (!mesgul) anahtar.checked = acik;
    anahtar.disabled = !t || !bagli || mesgul;
    // Ayar açık ama panel şu an yalnızca 127.0.0.1'de dinliyor (açılışta ağa açılamadı): telefonlar bağlanamaz. Panel bu
    // bilgiyi vermiyorsa (eski sürüm) uyarı gösterilmez.
    const agKapali = acik && t.dinleniyor === false;
    const kuralYok = acik && t.kural === false;
    const durum = $('telefonDurum');
    durum.textContent = islem === 'ac' ? 'Açılıyor… Bu bilgisayarda Windows izin penceresi çıkarsa Evet deyin.'
      : islem === 'kapat' ? 'Kapatılıyor…'
      : !t ? (hal.telefonHata ? 'Bilgi alınamadı.' : 'Okunuyor…')
      : agKapali ? 'Açık, ancak panel şu an yalnızca bu bilgisayardan açılabiliyor; telefonlar bağlanamaz. Kapatıp yeniden açın.'
      : kuralYok ? 'Açık, ancak Windows güvenlik duvarı izni bulunamadı; telefonlar bağlanamayabilir. Kapatıp yeniden açın.'
      : acik ? 'Açık: aynı Wi-Fi ağındaki telefonlar PIN ile girebilir.'
      : !t.pinVar ? 'Kapalı. Açmak için önce bir PIN belirleyin.'
      : 'Kapalı: panel yalnızca bu bilgisayardan açılabilir.';
    durum.classList.toggle('hata-metin', (agKapali || kuralYok) && !islem);

    // Telefonda açılacak adres(ler) ve seçili adresin (önce ilkinin) QR kodu; yalnızca açıkken ve panel ağdan
    // ulaşılabilirken. Birden fazla adres varsa (ör. VPN) ilki telefonların ağında olmayabilir: her adresin QR kodu seçilebilir.
    $('telefonAdresKutu').classList.toggle('gizli', !acik || agKapali);
    const adresler = acik && !agKapali ? dizi(t.adresler).filter(Boolean) : [];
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
              title: 'Adresi panoya kopyala',
              'aria-label': a + ' adresini kopyala',
              'data-anahtar': 'kopyala ' + a,
              onclick: () => kopyala(a, 'Adres kopyalandı: ' + a)
            }, 'Kopyala'),
            birdenFazla ? el('button', {
              type: 'button',
              class: 'dugme ikincil kucuk',
              title: 'Bu adresin QR kodunu göster',
              'aria-label': 'QR kodu: ' + a,
              'aria-pressed': 'false',
              'data-anahtar': 'qr ' + a,
              'data-qr': a,
              onclick: () => qrSec(a)
            }, 'QR kodu') : null));
        }
        if (!adresler.length) ul.append(el('li', { class: 'bos' }, 'Bu bilgisayarın ağ adresi bulunamadı. Wi-Fi ağına bağlı mı?'));
      });
      $('telefonAdresNot').classList.toggle('gizli', !birdenFazla);
      qrSec(adresler.includes(hal.telefonQr) ? hal.telefonQr : adresler[0]);
    }

    const pinDurum = $('pinDurum');
    pinDurum.textContent = !t ? '' : t.pinVar ? '· belirlendi' : '· henüz belirlenmedi';
    pinDurum.className = t && !t.pinVar ? 'uyari-metin' : '';
    const pinDugme = $('btnPinKaydet');
    pinDugme.disabled = !t || !bagli || mesgul;
    pinDugme.textContent = islem === 'pin' ? 'Kaydediliyor…' : t && t.pinVar ? "PIN'i değiştir" : 'PIN belirle';

    const n = t ? Number(t.oturumSayisi) || 0 : 0;
    $('telefonOturum').textContent = !t ? '—' : n ? n + ' oturum açık' : 'Açık oturum yok';
    const oturumDugme = $('btnOturumKapat');
    // Sayı birkaç saniye eski olabilir (bir telefon az önce girmiş olabilir): erişim açıkken düğme hep kullanılabilir,
    // basılınca sayı yeniden okunur. Erişim kapalıyken hiçbir oturum geçerli değildir.
    oturumDugme.disabled = !t || !bagli || mesgul || (!n && !acik);
    oturumDugme.textContent = islem === 'oturum' ? 'Kapatılıyor…' : 'Telefon oturumlarını kapat';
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
    svg.setAttribute('aria-label', 'QR kodu: ' + adres);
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
    kutu.append(svg, el('span', { class: 'alt' }, 'Telefonun kamerasıyla okutun'), el('span', { class: 'alt mono' }, adres));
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
    document.title = 'Sunucu Paneli · Giriş';
    const soru = $('soru');
    if (soru.open) soru.close();
    if (!ilk) return;
    const kapali = neden === 'kapali';
    $('girisAciklama').textContent = kapali
      ? 'Telefondan erişim şu an kapalı. Bilgisayardaki panelde Telefondan erişim açılınca buradan girebilirsiniz.'
      : neden === 'oturum'
      ? "Oturum kapandı (süresi doldu, PIN değişti ya da bilgisayardan kapatıldı). Devam etmek için PIN'i girin."
      : "Bu paneli telefondan kullanmak için bilgisayardaki panelde belirlenen PIN'i girin.";
    $('girisHata').textContent = '';
    if (!kapali) $('girPin').focus();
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
    const t = tunelBilgisi();
    return !!(k && k.suruyor) || !!hal.internetIzlenen || (!!t && t.durum === 'baslatiliyor');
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
    const metin = n
      ? 'Bağlı ' + n + ' oyuncuya 30 saniye önceden haber verilir. Ardından dünya kaydedilir ve yedek alınır.'
      : 'Dünya kaydedilir ve yedek alınır. Bilgisayarın güç ayarları eski haline döner.';
    if (!await sor('Sunucu kapatılsın mı?', metin, 'Kapat', true)) return;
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
    if (ip) kopyala(ip, 'Adres kopyalandı: ' + ip);
  });

  $('formKomut').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('girKomut');
    const komut = g.value.trim();
    if (!komut) return;
    const yalin = komut.replace(/^\//, '').trim().toLowerCase();
    if (yalin === 'stop' || yalin === 'kapat') {
      const tamam = await sor('Sunucu kapatılsın mı?', 'Dünya kaydedilir ve yedek alınır. Bağlı oyunculara 30 saniye önceden haber verilir.', 'Kapat', true);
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
    b.textContent = 'Kontrol ediliyor…';
    try {
      hal.surum = await al('/api/surum?yenile=1');
      surumCiz();
      if (!hal.surum.hata) {
        bildir(hal.surum.guncellemeVar
          ? 'Yeni sürüm var: ' + hal.surum.kararli
          : 'Sunucu en son sürümde (' + (hal.surum.kurulu || '?') + ').');
      }
    } catch (err) {
      bildir('Sürüm bilgisi alınamadı.', true);
    } finally {
      b.disabled = false;
      b.textContent = 'Şimdi kontrol et';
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
          bildir('Zorluk: ' + (ZORLUK_ADI[z] || z));
          $('formAyar').elements.namedItem('difficulty').value = z;
        }
      } else {
        await komutGonder(b.dataset.komut.split('|'), b.dataset.bildirim || null);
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
      bildir('Değişiklik yok.');
      return;
    }
    if (degerler['default-player-permission-level'] === 'operator') {
      const tamam = await sor('Yeni oyuncular yönetici olsun mu?',
        'Sunucuya ilk kez giren herkes yönetici olur. Hileler açıksa oyunun içinden komut kullanabilir, başkalarını ışınlayabilir ya da çıkarabilir.',
        'Yönetici yap', true);
      if (!tamam) return;
    }
    const s = await ayarKaydet(degerler, false);
    if (s.tamam) {
      hal.ayarKirli = false;
      ayarDugmeleri();
    }
  });

  const yonetimForm = $('formYonetim');
  const yonetimDegisti = () => {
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
      bildir('Hoş geldin mesajı boş olamaz.', true);
      return;
    }
    const dk = f.namedItem('otoKapanmaDakika').value;
    const yeni = {
      otoKapanmaDakika: dk === '' ? null : Number(dk),
      hosgeldinAcik: f.namedItem('hosgeldinAcik').checked,
      hosgeldinMetni: metin
    };
    const eski = (hal.yonetim && hal.yonetim.degerler) || {};
    const degerler = {};
    for (const [k, v] of Object.entries(yeni)) {
      if (v != null && v !== eski[k]) degerler[k] = v;
    }
    if (!Object.keys(degerler).length) {
      hal.yonetimKirli = false;
      yonetimCiz(true);
      bildir('Değişiklik yok.');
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
      bildir('Oyuncu adında yalnızca İngilizce harfler, rakamlar ve tek boşluk olabilir (en fazla 32 karakter).', true);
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
        sorunlar.push(ad + ': istek gönderilemedi');
        break;
      }
      if (s.tamam) eklenen++;
      else sorunlar.push(ad + ': ' + (s.mesaj || 'eklenemedi'));
    }
    if (eklenen) bildir(eklenen + ' oyuncu listeye eklendi.');
    if (sorunlar.length) bildir('Eklenemeyenler: ' + sorunlar.join(' · '), true);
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
    const t = hal.telefon;
    if (!t || hal.mesgul.has('telefon')) {
      kutu.checked = !acik;
      return;
    }
    const govde = { acik };
    if (acik) {
      // PIN alanlarına yazılmış bir PIN varsa (ilk açılışta ya da PIN'i değiştirirken) açmayla birlikte o da kaydedilir;
      // yok sayılsaydı eski PIN geçerli kalırdı. Henüz PIN yoksa önce yazılması gerekir.
      const p1 = $('girPin1').value;
      const p2 = $('girPin2').value;
      const hata = p1 || p2 ? pinHatasi(p1, p2) : t.pinVar ? null : 'Açmadan önce bir PIN belirleyin (6–10 rakam).';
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
        ? await sor('Telefondan erişim açılsın mı?',
          'Aynı Wi-Fi ağındaki telefonlar bu paneli tarayıcıda açıp PIN ile girebilir.' +
          (t.pinVar && govde.pin ? ' Yazdığınız yeni PIN kaydedilir; eski PIN artık geçmez.' : '') +
          (t.kural ? '' : ' Bu bilgisayarda Windows izin penceresi çıkacak; "Evet" deyin (güvenlik duvarına yalnızca ev ağı için izin eklenir).') +
          ' Panel bundan sonra arka planda çalışır ve Windows açılınca kendiliğinden başlar.', 'Aç')
        : await sor('Telefondan erişim kapatılsın mı?',
          'Telefonlardaki oturumlar kapanır ve panel yalnızca bu bilgisayardan açılabilir. Panel artık Windows ile birlikte başlamaz.',
          'Kapat');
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
    if (govde.pin && s && (s.tamam || s.pinKaydedildi === true || /^PIN kaydedildi/.test(String(s.mesaj || '')))) {
      $('girPin1').value = '';
      $('girPin2').value = '';
    }
  });

  $('formPin').addEventListener('submit', async (e) => {
    e.preventDefault();
    const t = hal.telefon;
    if (!t || hal.mesgul.has('telefon')) return;
    const p1 = $('girPin1').value;
    const hata = pinHatasi(p1, $('girPin2').value);
    if (hata) {
      bildir(hata, true);
      return;
    }
    if (t.pinVar) {
      // Oturum sayısı birkaç saniye eski olabilir: sormadan önce yeniden okunur.
      const n = Number((await telefonYenile() || t).oturumSayisi) || 0;
      const tamam = await sor('PIN değiştirilsin mi?',
        n ? 'Telefonlardaki ' + n + ' oturum kapanır; telefonlardan yeni PIN ile yeniden girilir.'
          : 'Telefonlardan bundan sonra yeni PIN ile girilir.', 'Değiştir');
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
    const t = await telefonYenile();
    const n = t ? Number(t.oturumSayisi) || 0 : 0;
    if (!n) {
      bildir('Açık telefon oturumu yok.');
      return;
    }
    const tamam = await sor('Telefon oturumları kapatılsın mı?',
      'Panele telefondan girilmiş ' + n + ' oturum kapanır. Telefonlardan yeniden girmek için PIN gerekir.',
      'Oturumları kapat', true);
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
    if (u) kopyala(u, 'Bağlantı kopyalandı. Kimseyle paylaşmayın.');
  });

  $('internetAcik').addEventListener('change', async (e) => {
    const kutu = e.currentTarget;
    const acik = kutu.checked;
    if (!hal.internet || hal.mesgul.has('internet')) {
      kutu.checked = !acik;
      return;
    }
    // Sunucuda biri varken kapatmadan önce sorulur: internetten bağlananların bağlantısı kesilir.
    const t = tunelBilgisi();
    const oyuncu = sunucuHazir() ? dizi(hal.durum.oyuncular).length : 0;
    if (!acik && oyuncu && t && (t.durum === 'acik' || t.durum === 'baslatiliyor')) {
      // Soru penceresi açıkken durum yenilense de anahtar kullanıcının bıraktığı konumda kalsın.
      hal.mesgul.add('internet');
      internetCiz();
      let onay = false;
      try {
        onay = await sor('İnternetten katılım kapatılsın mı?',
          'İnternetten bağlanmış oyuncuların bağlantısı kesilir; aynı ağdaki (Wi-Fi) oyuncular etkilenmez.', 'Kapat', true);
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
    const tamam = await sor('playit.gg bağlantısı kaldırılsın mı?',
      'Bu bilgisayarın playit.gg bağlantısı silinir ve internetten katılım kapanır. Hesabınızdaki kaydı playit.gg/account/agents sayfasından ayrıca silebilirsiniz.',
      'Bağlantıyı kaldır', true);
    // Panel işlemin bitmesini bekleyip (en fazla 30 sn) sonucunu yanıt olarak verir.
    if (tamam && !hal.mesgul.has('internet')) await internetIstegi('sifirla', () => eylem('/api/internet/sifirla', {}));
  });

  $('btnInternetYeniden').addEventListener('click', () => {
    if (!hal.mesgul.has('internet')) internetIstegi('yeniden', () => eylem('/api/internet/yeniden-dene', {}));
  });

  $('btnTunelSite').addEventListener('click', () => {
    const t = tunelBilgisi();
    const u = t && t.webSitesi;
    if (typeof u === 'string' && PLAYIT_SAYFASI.test(u)) window.open(u, '_blank', 'noopener');
  });

  $('btnAdresKopyala').addEventListener('click', () => {
    const t = tunelBilgisi();
    if (t && t.adres) kopyala(String(t.adres), 'Sunucu adresi kopyalandı: ' + t.adres);
  });

  $('btnPortKopyala').addEventListener('click', () => {
    const port = String(internetPortu(tunelBilgisi()));
    kopyala(port, 'Bağlantı noktası kopyalandı: ' + port);
  });

  // Giriş: başarılıysa sayfa yeniden yüklenir (oturum çerezi panel tarafından konur, sayfadan okunamaz).
  $('formGiris').addEventListener('submit', async (e) => {
    e.preventDefault();
    const g = $('girPin');
    const hata = $('girisHata');
    const pin = g.value.trim();
    if (!PIN_KALIBI.test(pin)) {
      hata.textContent = 'PIN 6–10 rakamdan oluşur.';
      g.focus();
      return;
    }
    // Oturum bir çerezle tutulur: çerezler kapalıysa giriş tutunmaz (her denemede boşuna yeni bir oturum açılırdı).
    if (navigator.cookieEnabled === false) {
      hata.textContent = 'Tarayıcıda çerezler kapalı. Giriş için bu siteye çerez izni verin.';
      return;
    }
    const b = $('btnGiris');
    b.disabled = true;
    b.textContent = 'Giriş yapılıyor…';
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
        hata.textContent = 'PIN doğru, ancak tarayıcı oturum çerezini saklamadı. Bu site için çerezlere izin verip yeniden deneyin.';
      } else {
        hata.textContent = (s && s.mesaj) || (r.status === 429 ? 'Çok fazla hatalı deneme. 10 dakika sonra yeniden deneyin.'
          : r.status === 403 ? 'Telefondan erişim kapalı. Bilgisayardaki panelden açılabilir.'
          : 'Giriş yapılamadı (HTTP ' + r.status + ').');
      }
    } catch (err) {
      hata.textContent = 'Panele ulaşılamadı. Bilgisayar açık mı, telefon aynı Wi-Fi ağında mı?';
    }
    b.disabled = false;
    b.textContent = 'Giriş';
    g.value = '';
    g.focus();
  });

  for (const b of document.querySelectorAll('[data-klasor]')) {
    b.addEventListener('click', async () => {
      try {
        const s = await gonder('/api/klasor-ac', { hangi: b.dataset.klasor });
        if (!s.tamam) bildir(s.mesaj || 'Klasör açılamadı.', true);
      } catch (e) {
        bildir('Klasör açılamadı.', true);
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

  logEkle([], true);
  basla();
})();

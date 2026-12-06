// Minecraft Bedrock sunucusu – yerel yönetim paneli.
// Varsayılan olarak yalnızca bu bilgisayardan açılır (http://127.0.0.1:19150). "Telefondan erişim" açılırsa aynı ağdaki
// telefonlar da http://<bilgisayarın yerel ağ adresi>:19150 adresinden PIN ile girebilir.
// "İnternetten katılım" (isteğe bağlı, playit.gg) farklı ağlardaki oyuncuların da girmesini sağlar: panel kurulumu
// başlatır ve ayarı yazar; playit aracını sunucu yönetim süreci (sunucu-host.ps1) çalıştırır.
// Arayüz dosyaları _yonetim\panel\ klasöründedir. Yeniden derlemek için: _yonetim\kaynak\derle.ps1
// Pencere kapatıldıktan 10 dakika sonra panel kendiliğinden kapanır (telefondan erişim açıkken kapanmaz); sunucuyu etkilemez.
// Kurulum klasörü serbesttir: panel, kendi exe'sinin bulunduğu <kurulum klasörü>\_yonetim klasöründen yolları bulur.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

namespace SunucuPaneli
{
    class Istek
    {
        public string Yontem = "";
        public string Yol = "";
        public string Sorgu = "";
        public Dictionary<string, string> Basliklar = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public byte[] Govde = new byte[0];
        public bool Yerel;             // bağlantı bu bilgisayardan mı (TCP karşı ucu 127.0.0.1 / ::1)
        public string UzakIP = "?";    // bağlanan cihazın adresi (hatalı PIN sınırı için)
        public string YenilenenJeton;  // oturumun son kullanımı güncellendiyse çerez de yenilenir

        public string Param(string ad)
        {
            foreach (var parca in Sorgu.Split('&'))
            {
                if (parca.Length == 0) continue;
                int e = parca.IndexOf('=');
                string k = e >= 0 ? parca.Substring(0, e) : parca;
                if (Uri.UnescapeDataString(k) == ad)
                    return e >= 0 ? Uri.UnescapeDataString(parca.Substring(e + 1).Replace('+', ' ')) : "";
            }
            return null;
        }

        public Dictionary<string, object> Json()
        {
            if (Govde.Length == 0) return new Dictionary<string, object>();
            try
            {
                var o = new JavaScriptSerializer().DeserializeObject(Encoding.UTF8.GetString(Govde)) as Dictionary<string, object>;
                return o ?? new Dictionary<string, object>();
            }
            catch { return new Dictionary<string, object>(); }
        }
    }

    class Yanit
    {
        public int Kod = 200;
        public string Tur = "application/json; charset=utf-8";
        public byte[] Veri = new byte[0];
        public List<string> EkBasliklar = new List<string>();   // ör. "Set-Cookie: ..." (tek satır)
    }

    // oyuncular.json'daki bir kayıt (daha önce bağlanmış oyuncu).
    class OyuncuKaydi
    {
        public string Ad = "";
        public string Xuid = "";
        public string SonGiris = "";
    }

    // Bir yedek zip'inin içindekiler; dosya adı, boyutu ve değişme zamanıyla önbellekte tutulur.
    class YedekOzeti
    {
        public long Boyut;
        public long Zaman;
        public List<string> Dunyalar = new List<string>();
        public string AktifDunya;
    }

    // Telefondan girişte açılan oturum (oturumlar.json). Belirtecin kendisi saklanmaz, yalnızca SHA-256 özeti.
    class OturumKaydi
    {
        public string Ozet = "";
        public DateTime Olusturma;
        public DateTime SonKullanim;
        public string Cihaz = "";
    }

    // Hatalı PIN denemelerini sınırlar: bir adresten 10 dakikada en fazla 5, tüm cihazlardan saatte en fazla 30.
    // Zaman dışarıdan verilir (UTC); sınıf kendi kilidini kullanır.
    class DenemeSiniri
    {
        public int AdresSiniri = 5;
        public TimeSpan AdresSuresi = TimeSpan.FromMinutes(10);
        public int GenelSinir = 30;
        public TimeSpan GenelSure = TimeSpan.FromHours(1);
        readonly List<KeyValuePair<string, DateTime>> hatalar = new List<KeyValuePair<string, DateTime>>();

        public bool Engelli(string adres, DateTime simdi)
        {
            lock (hatalar)
            {
                Ayikla(simdi);
                if (hatalar.Count >= GenelSinir) return true;
                int adet = 0;
                foreach (var h in hatalar)
                    if (h.Key == adres && simdi - h.Value < AdresSuresi) adet++;
                return adet >= AdresSiniri;
            }
        }

        public void HataEkle(string adres, DateTime simdi)
        {
            lock (hatalar)
            {
                Ayikla(simdi);
                hatalar.Add(new KeyValuePair<string, DateTime>(adres, simdi));
            }
        }

        // Doğru PIN girilince o adresin hatalı denemeleri silinir.
        public void Temizle(string adres)
        {
            lock (hatalar) hatalar.RemoveAll(h => h.Key == adres);
        }

        // Süresi geçenler (ve saat geri alındıysa ileri tarihli kalanlar) atılır.
        void Ayikla(DateTime simdi)
        {
            hatalar.RemoveAll(h => simdi - h.Value >= GenelSure || h.Value - simdi > TimeSpan.FromMinutes(1));
        }
    }

    // Paneli dinleyen TCP soketi: telefondan erişim kapalıyken yalnızca yerel adreste (127.0.0.1), açıkken tüm IPv4
    // adreslerinde (0.0.0.0). Aynı bağlantı noktasında ikisi birden açılamadığı için değiştirirken kilit altında önce eski
    // dinleyici durdurulur, sonra yenisi başlatılır; her an en fazla bir dinleyici vardır. Kabul döngüsü durdurulan
    // dinleyicinin hatasını görünce yenisiyle sürer; hiç dinleyici kalmamışsa istenen adresi aralıklarla yeniden dener.
    // Daha önce kabul edilmiş bağlantılar (ör. değişikliği isteyen istek) dinleyici değişince kopmaz.
    // Soketler alt süreçlere kalıtılmaz (bkz. KalitimiKapat).
    // Aynı anda işlenen bağlantılar sınırlıdır: ağdan bir adresten en çok 8, ağdan toplam en çok 32, bu bilgisayardan
    // (geri döngü adresi) en çok 64. Sınırı aşan bağlantı hemen kapatılır; ağdaki tek bir cihaz paneli meşgul edemez.
    class Dinleyici
    {
        readonly object kilit = new object();
        readonly IPAddress yerelAdres, genelAdres;
        readonly int port;
        TcpListener aktif;       // o an dinleyen (null: hiçbiri)
        bool aktifGenel;         // aktif dinleyici genel adreste mi
        bool istenenGenel;       // dinleyici kalmadıysa kabul döngüsünün açmaya çalışacağı adres
        public Action<Exception> HataBildir = delegate { };
        internal int AdresSiniri = 8, UzakSinir = 32, YerelSinir = 64;
        readonly object sayacKilidi = new object();
        readonly Dictionary<string, int> adresBaglantilari = new Dictionary<string, int>();
        int uzakBaglanti, yerelBaglanti;

        public Dinleyici(IPAddress yerelAdres, IPAddress genelAdres, int port)
        {
            this.yerelAdres = yerelAdres;
            this.genelAdres = genelAdres;
            this.port = port;
        }

        public bool Dinliyor { get { lock (kilit) return aktif != null; } }
        public bool Genel { get { lock (kilit) return aktif != null && aktifGenel; } }

        // .NET Framework soketleri kalıtılabilir oluşturur: panelin başlattığı uzun ömürlü bir süreç (sunucu-host.ps1,
        // internet.ps1 ve onların başlattığı bedrock_server, playitd) dinleme soketinin bir kopyasını alırsa, panel kapansa
        // ya da dinleyiciyi değiştirse de bağlantı noktası o süreçte açık kalır (panel yeniden açılamaz, telefondan erişim
        // açılıp kapatılamaz). Bu yüzden dinleme soketi ve kabul edilen bağlantılar alt süreçlere kalıtılmaz.
        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetHandleInformation(IntPtr nesne, uint maske, uint bayraklar);

        internal static void KalitimiKapat(Socket s)
        {
            try { SetHandleInformation(s.Handle, 1, 0); }   // HANDLE_FLAG_INHERIT kaldırılır
            catch { }
        }

        // Bağlantı noktası kısa süreli çakışmalara karşı birkaç kez denenir.
        TcpListener Baslat(bool genel)
        {
            SocketException son = null;
            for (int deneme = 0; deneme < 5; deneme++)
            {
                if (deneme > 0) Thread.Sleep(200);
                var l = new TcpListener(genel ? genelAdres : yerelAdres, port);
                KalitimiKapat(l.Server);
                try { l.Start(); return l; }
                catch (SocketException e) { son = e; }
            }
            throw son;
        }

        // Dinleyiciyi istenen adrese taşır. Başarılıysa null, değilse hata metni döner. Genel adrese geçilemezse yerel
        // adrese dönülür; yerel adres de alınamazsa kabul döngüsü yerel adresi yeniden dener. İstenmeden hiçbir zaman genel
        // adreste kalınmaz.
        public string Ayarla(bool genel)
        {
            lock (kilit)
            {
                if (aktif != null && aktifGenel == genel) { istenenGenel = genel; return null; }
                if (aktif != null)
                {
                    try { aktif.Stop(); } catch (Exception e) { HataBildir(e); }
                    aktif = null;
                }
                try
                {
                    aktif = Baslat(genel);
                    aktifGenel = genel;
                    istenenGenel = genel;
                    return null;
                }
                catch (Exception e)
                {
                    HataBildir(e);
                    istenenGenel = false;
                    if (genel)
                    {
                        try { aktif = Baslat(false); aktifGenel = false; }
                        catch (Exception e2) { HataBildir(e2); }
                    }
                    return e.Message;
                }
            }
        }

        // Hiç dönmez: gelen her bağlantı için isle iş parçacığı havuzunda çağrılır.
        public void KabulDongusu(WaitCallback isle)
        {
            int basarisiz = 0;
            while (true)
            {
                TcpListener l;
                lock (kilit)
                {
                    if (aktif == null)
                    {
                        try { aktif = Baslat(istenenGenel); aktifGenel = istenenGenel; basarisiz = 0; }
                        catch (Exception e) { if (basarisiz++ % 30 == 0) HataBildir(e); }
                    }
                    l = aktif;
                }
                if (l == null) { Thread.Sleep(2000); continue; }
                TcpClient c;
                try { c = l.AcceptTcpClient(); }
                catch (Exception e)
                {
                    // Dinleyici değiştirildiyse eskisinin hatası beklenen bir durumdur; yenisiyle devam edilir.
                    bool degisti;
                    lock (kilit) degisti = !ReferenceEquals(l, aktif);
                    if (!degisti) { HataBildir(e); Thread.Sleep(200); }
                    continue;
                }
                KalitimiKapat(c.Client);
                string anahtar;
                if (!YerAyir(c, out anahtar))
                {
                    try { c.Close(); } catch { }
                    continue;
                }
                var baglanti = c;
                ThreadPool.QueueUserWorkItem(delegate
                {
                    try { isle(baglanti); }
                    finally { YerBirak(anahtar); }
                });
            }
        }

        // Bağlantıya yer ayırır; sınır doluysa false döner. anahtar: YerBirak'a verilecek değer (null: geri döngü adresi).
        internal bool YerAyir(TcpClient c, out string anahtar)
        {
            anahtar = null;
            IPAddress adres = null;
            try
            {
                var uc = c.Client.RemoteEndPoint as IPEndPoint;
                if (uc != null) adres = uc.Address;
            }
            catch { }
            if (adres != null && adres.IsIPv4MappedToIPv6) adres = adres.MapToIPv4();
            lock (sayacKilidi)
            {
                if (adres != null && IPAddress.IsLoopback(adres))
                {
                    if (yerelBaglanti >= YerelSinir) return false;
                    yerelBaglanti++;
                    return true;
                }
                var ad = adres != null ? adres.ToString() : "?";
                int n;
                adresBaglantilari.TryGetValue(ad, out n);
                if (n >= AdresSiniri || uzakBaglanti >= UzakSinir) return false;
                adresBaglantilari[ad] = n + 1;
                uzakBaglanti++;
                anahtar = ad;
                return true;
            }
        }

        internal void YerBirak(string anahtar)
        {
            lock (sayacKilidi)
            {
                if (anahtar == null) { yerelBaglanti--; return; }
                uzakBaglanti--;
                int n;
                if (adresBaglantilari.TryGetValue(anahtar, out n))
                {
                    if (n <= 1) adresBaglantilari.Remove(anahtar);
                    else adresBaglantilari[anahtar] = n - 1;
                }
            }
        }
    }

    // Telefondan erişim için yan etkisiz yardımcılar: PIN özeti, oturum belirteci, çerez, Host/Origin denetimi, oturum
    // listesi, güvenlik duvarı denetim çıktısı ve kısayol. Program'ın durumuna dokunmadıkları için tek başlarına sınanabilir.
    static class Erisim
    {
        internal const int PinYinelemesi = 100000;                                         // PBKDF2 yineleme sayısı
        internal const int EnFazlaOturum = 20;
        internal static readonly TimeSpan OturumOmru = TimeSpan.FromDays(30);             // son kullanımdan itibaren
        internal static readonly TimeSpan KullanimYazmaAraligi = TimeSpan.FromHours(1);    // son kullanım en fazla saatte bir yazılır
        internal const string CerezAdi = "oturum";

        // PIN yalnızca rakamlardan oluşur, 6-10 hane.
        internal static bool PinBicimiGecerli(string pin)
        {
            if (pin == null || pin.Length < 6 || pin.Length > 10) return false;
            foreach (char c in pin) if (c < '0' || c > '9') return false;
            return true;
        }

        // Saklanan biçim: pbkdf2$<yineleme>$<tuz, Base64>$<özet, Base64> (16 bayt rastgele tuz, 20 bayt özet: HMAC-SHA1 blok
        // boyu; fazlası doğrulamayı iki kat yavaşlatır, güvenlik katmaz). PIN'in kendisi hiçbir yerde saklanmaz.
        internal const int PinOzetUzunlugu = 20;

        internal static string PinOzetle(string pin)
        {
            var tuz = new byte[16];
            using (var rng = new RNGCryptoServiceProvider()) rng.GetBytes(tuz);
            byte[] ozet;
            using (var kdf = new Rfc2898DeriveBytes(pin, tuz, PinYinelemesi)) ozet = kdf.GetBytes(PinOzetUzunlugu);
            return "pbkdf2$" + PinYinelemesi.ToString(CultureInfo.InvariantCulture) + "$" + Convert.ToBase64String(tuz) + "$" + Convert.ToBase64String(ozet);
        }

        static bool PinOzetiniCoz(string kayit, out int yineleme, out byte[] tuz, out byte[] ozet)
        {
            yineleme = 0; tuz = null; ozet = null;
            if (string.IsNullOrEmpty(kayit)) return false;
            var p = kayit.Split('$');
            if (p.Length != 4 || p[0] != "pbkdf2") return false;
            if (!int.TryParse(p[1], NumberStyles.None, CultureInfo.InvariantCulture, out yineleme) || yineleme < 10000 || yineleme > 1000000) return false;
            try
            {
                tuz = Convert.FromBase64String(p[2]);
                ozet = Convert.FromBase64String(p[3]);
            }
            catch (FormatException) { return false; }
            return tuz.Length >= 8 && tuz.Length <= 64 && ozet.Length >= 16 && ozet.Length <= 64;
        }

        internal static bool PinOzetiGecerli(string kayit)
        {
            int yineleme;
            byte[] tuz, ozet;
            return PinOzetiniCoz(kayit, out yineleme, out tuz, out ozet);
        }

        // Özetler sabit sürede karşılaştırılır (yanıt süresinden PIN hakkında bilgi çıkarılamasın). Eski kayıtlardaki daha uzun
        // (ör. 32 bayt) özetlerin yalnızca ilk 20 baytı (PBKDF2'nin ilk bloğu, PIN'i tek başına belirler) hesaplanıp
        // karşılaştırılır; böylece onlar da tek blok sürede doğrulanır.
        internal static bool PinDogrula(string pin, string kayit)
        {
            int yineleme;
            byte[] tuz, beklenen;
            if (pin == null || !PinOzetiniCoz(kayit, out yineleme, out tuz, out beklenen)) return false;
            int n = Math.Min(beklenen.Length, PinOzetUzunlugu);
            if (n < beklenen.Length)
            {
                var ilk = new byte[n];
                Buffer.BlockCopy(beklenen, 0, ilk, 0, n);
                beklenen = ilk;
            }
            byte[] hesap;
            using (var kdf = new Rfc2898DeriveBytes(pin, tuz, yineleme)) hesap = kdf.GetBytes(n);
            return SabitSuredeEsit(hesap, beklenen);
        }

        [System.Runtime.CompilerServices.MethodImpl(System.Runtime.CompilerServices.MethodImplOptions.NoInlining | System.Runtime.CompilerServices.MethodImplOptions.NoOptimization)]
        internal static bool SabitSuredeEsit(byte[] a, byte[] b)
        {
            if (a == null || b == null) return false;
            int fark = a.Length ^ b.Length;
            int n = Math.Min(a.Length, b.Length);
            for (int i = 0; i < n; i++) fark |= a[i] ^ b[i];
            return fark == 0;
        }

        // Oturum belirteci: 32 rastgele bayt, Base64url (dolgusuz) = 43 karakter.
        internal static string YeniJeton()
        {
            var b = new byte[32];
            using (var rng = new RNGCryptoServiceProvider()) rng.GetBytes(b);
            return Convert.ToBase64String(b).TrimEnd('=').Replace('+', '-').Replace('/', '_');
        }

        internal static bool JetonBicimiGecerli(string j)
        {
            if (j == null || j.Length != 43) return false;
            foreach (char c in j)
                if (!((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_')) return false;
            return true;
        }

        // Belirtecin SHA-256 özeti (küçük harfli onaltılık, 64 karakter); oturumlar.json'da belirteç yerine bu saklanır.
        internal static string JetonOzeti(string j)
        {
            using (var sha = SHA256.Create())
            {
                var h = sha.ComputeHash(Encoding.ASCII.GetBytes(j ?? ""));
                var sb = new StringBuilder(64);
                foreach (byte x in h) sb.Append(x.ToString("x2", CultureInfo.InvariantCulture));
                return sb.ToString();
            }
        }

        internal static bool OzetBicimiGecerli(string s)
        {
            if (s == null || s.Length != 64) return false;
            foreach (char c in s) if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
            return true;
        }

        internal static string CerezBasligi(string jeton)
        {
            return "Set-Cookie: " + CerezAdi + "=" + jeton + "; Path=/; Max-Age=2592000; HttpOnly; SameSite=Strict";
        }

        // "Cookie: a=1; oturum=xyz" başlığından bir çerezin değeri; yoksa null.
        internal static string CerezDegeri(string baslik, string ad)
        {
            if (string.IsNullOrEmpty(baslik)) return null;
            foreach (var parca in baslik.Split(';'))
            {
                int e = parca.IndexOf('=');
                if (e < 0 || parca.Substring(0, e).Trim() != ad) continue;
                var v = parca.Substring(e + 1).Trim();
                if (v.Length >= 2 && v[0] == '"' && v[v.Length - 1] == '"') v = v.Substring(1, v.Length - 2);
                return v;
            }
            return null;
        }

        // Host başlığı: 127.0.0.1:<port> ve localhost:<port> her zaman; telefondan erişim açıkken bu bilgisayarın yerel ağ
        // adresleri (<ip>:<port>) de. Başka her ad reddedilir (DNS yeniden bağlama saldırılarına karşı).
        internal static bool HostKabul(string host, int port, bool telefonAcik, IEnumerable<string> ipler)
        {
            if (string.IsNullOrEmpty(host)) return false;
            var h = host.Trim().ToLowerInvariant();
            var sonek = ":" + port.ToString(CultureInfo.InvariantCulture);
            if (h == "127.0.0.1" + sonek || h == "localhost" + sonek) return true;
            if (!telefonAcik || ipler == null || !h.EndsWith(sonek, StringComparison.Ordinal)) return false;
            var ip = h.Substring(0, h.Length - sonek.Length);
            return ip.Length > 0 && ipler.Any(x => string.Equals(x, ip, StringComparison.OrdinalIgnoreCase));
        }

        // POST'ta Origin başlığı varsa isteğin kendi adresi olmalı: "http://" + Host.
        internal static bool OriginKabul(string origin, string host)
        {
            if (origin == null) return true;
            if (string.IsNullOrEmpty(host)) return false;
            return string.Equals(origin.Trim(), "http://" + host.Trim(), StringComparison.OrdinalIgnoreCase);
        }

        // Tarayıcı kimliğinden kısa cihaz adı, ör. "Android 14 - Chrome" (en fazla 60 karakter; yalnızca sabit sözcükler
        // ve sürüm rakamları alınır).
        internal static string CihazOzeti(string ua)
        {
            ua = ua ?? "";
            string sistem;
            if (ua.Contains("iPhone")) sistem = "iPhone";
            else if (ua.Contains("iPad")) sistem = "iPad";
            else if (ua.Contains("Android"))
            {
                var m = Regex.Match(ua, @"Android ([0-9]{1,2})");
                sistem = m.Success ? "Android " + m.Groups[1].Value : "Android";
            }
            else if (ua.Contains("Windows")) sistem = "Windows";
            else if (ua.Contains("Macintosh") || ua.Contains("Mac OS")) sistem = "Mac";
            else if (ua.Contains("Linux")) sistem = "Linux";
            else sistem = "Bilinmeyen cihaz";
            string tarayici = "";
            if (ua.Contains("SamsungBrowser")) tarayici = "Samsung Internet";
            else if (ua.Contains("EdgA/") || ua.Contains("EdgiOS/") || ua.Contains("Edg/")) tarayici = "Edge";
            else if (ua.Contains("OPR/") || ua.Contains("OPT/")) tarayici = "Opera";
            else if (ua.Contains("Firefox/") || ua.Contains("FxiOS/")) tarayici = "Firefox";
            else if (ua.Contains("CriOS/") || ua.Contains("Chrome/")) tarayici = "Chrome";
            else if (ua.Contains("Safari/")) tarayici = "Safari";
            var s = tarayici.Length > 0 ? sistem + " - " + tarayici : sistem;
            return s.Length > 60 ? s.Substring(0, 60) : s;
        }

        // ---- Oturum listesi (oturumlar.json): [ { Ozet, Olusturma, SonKullanim, Cihaz } ], en fazla 20 kayıt.

        // Süresi dolanları (son kullanımdan 30 gün geçmiş) ve ileri tarihli olanları (saat geri alınmış ya da dosya bozuk)
        // çıkarır; bir şey çıkarıldıysa true.
        internal static bool SuresiDolanlariAyikla(List<OturumKaydi> liste, DateTime simdi)
        {
            return liste.RemoveAll(o => simdi - o.SonKullanim > OturumOmru || o.SonKullanim > simdi.AddDays(1) || o.Olusturma > simdi.AddDays(1)) > 0;
        }

        // Özeti eşleşen geçerli oturumu bulur (yoksa null). degisti: liste kaydedilmeli; yenilendi: bu oturumun son kullanım
        // zamanı güncellendi (en fazla saatte bir).
        internal static OturumKaydi OturumBul(List<OturumKaydi> liste, string ozet, DateTime simdi, out bool degisti, out bool yenilendi)
        {
            degisti = SuresiDolanlariAyikla(liste, simdi);
            yenilendi = false;
            if (!OzetBicimiGecerli(ozet)) return null;
            var aranan = Encoding.ASCII.GetBytes(ozet);
            OturumKaydi bulunan = null;
            foreach (var o in liste)
                if (SabitSuredeEsit(Encoding.ASCII.GetBytes(o.Ozet), aranan)) bulunan = o;
            if (bulunan != null && simdi - bulunan.SonKullanim >= KullanimYazmaAraligi)
            {
                bulunan.SonKullanim = simdi;
                degisti = true;
                yenilendi = true;
            }
            return bulunan;
        }

        // Yeni oturumu ekler; 20 kayıt doluysa en uzun süredir kullanılmayanlar çıkarılır.
        internal static void OturumEkle(List<OturumKaydi> liste, OturumKaydi yeni, DateTime simdi)
        {
            SuresiDolanlariAyikla(liste, simdi);
            liste.RemoveAll(o => o.Ozet == yeni.Ozet);
            while (liste.Count >= EnFazlaOturum) liste.Remove(liste.OrderBy(o => o.SonKullanim).First());
            liste.Add(yeni);
        }

        // JSON'dan okunan değer (dizi) → kayıtlar; bozuk kayıtlar atlanır.
        internal static List<OturumKaydi> OturumlariCoz(object kok)
        {
            var l = new List<OturumKaydi>();
            var dizi = kok as object[];
            if (dizi == null) return l;
            foreach (var o in dizi)
            {
                var d = o as Dictionary<string, object>;
                if (d == null) continue;
                var k = new OturumKaydi();
                k.Ozet = (Metin(d, "Ozet") ?? "").Trim().ToLowerInvariant();
                DateTime olusturma, son;
                if (!OzetBicimiGecerli(k.Ozet) || !Tarih(Metin(d, "Olusturma"), out olusturma) || !Tarih(Metin(d, "SonKullanim"), out son)) continue;
                k.Olusturma = olusturma;
                k.SonKullanim = son;
                var cihaz = Metin(d, "Cihaz") ?? "";
                k.Cihaz = cihaz.Length > 60 ? cihaz.Substring(0, 60) : cihaz;
                if (!l.Any(x => x.Ozet == k.Ozet)) l.Add(k);
            }
            return l;
        }

        internal static List<object> OturumlariHazirla(List<OturumKaydi> liste)
        {
            var r = new List<object>();
            foreach (var k in liste)
            {
                var d = new Dictionary<string, object>();
                d["Ozet"] = k.Ozet;
                d["Olusturma"] = k.Olusturma.ToString("s", CultureInfo.InvariantCulture);
                d["SonKullanim"] = k.SonKullanim.ToString("s", CultureInfo.InvariantCulture);
                d["Cihaz"] = k.Cihaz;
                r.Add(d);
            }
            return r;
        }

        static string Metin(Dictionary<string, object> d, string k)
        {
            object o;
            return d.TryGetValue(k, out o) && o != null ? Convert.ToString(o, CultureInfo.InvariantCulture) : null;
        }

        static bool Tarih(string s, out DateTime t)
        {
            return DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out t);
        }

        // Güvenlik duvarı denetiminin çıktısı (gizli PowerShell; bu programa ait her kural için bir satır, sonda BITTI):
        //   KURAL|<yön>|<eylem>|<etkin>|<profil>|<protokol>|<yerel bağlantı noktası>|<uzak adres>
        // Uygun sayılması için tam olarak şu iki kural olmalı (ikisi de gelen yönde ve etkin): TCP <port> izni yalnızca Özel
        // ağda (profil 2) ve yerel alt ağdan (LocalSubnet); Etki alanı + Ortak ağlarda (1 + 4 = 5) her şeyi engelleyen kural.
        internal static bool KuralCiktisiUygun(string cikti, int port)
        {
            if (cikti == null) return false;
            bool bitti = false, izin = false, engel = false;
            int adet = 0;
            var portMetni = port.ToString(CultureInfo.InvariantCulture);
            foreach (var ham in cikti.Split('\n'))
            {
                var satir = ham.Trim();
                if (satir == "BITTI") { bitti = true; continue; }
                if (!satir.StartsWith("KURAL|", StringComparison.Ordinal)) continue;
                adet++;
                var p = satir.Substring(6).Split('|');
                if (p.Length != 7 || !Ayni(p[0], "Inbound") || !Ayni(p[2], "True")) continue;
                if (Ayni(p[1], "Allow") && p[3] == "2" && Ayni(p[4], "TCP") && p[5] == portMetni && Ayni(p[6], "LocalSubnet")) izin = true;
                else if (Ayni(p[1], "Block") && p[3] == "5" && Ayni(p[4], "Any") && Ayni(p[5], "Any") && Ayni(p[6], "Any")) engel = true;
            }
            return bitti && izin && engel && adet == 2;
        }

        static bool Ayni(string a, string b) { return string.Equals(a, b, StringComparison.OrdinalIgnoreCase); }

        // .lnk kısayolu oluşturur (WScript.Shell COM nesnesi; C# 5'te dynamic olmadığı için yansımayla çağrılır).
        internal static void KisayolOlustur(string lnk, string hedef, string argumanlar, string calismaKlasoru, string aciklama, string simge)
        {
            var tur = Type.GetTypeFromProgID("WScript.Shell");
            if (tur == null) throw new InvalidOperationException("WScript.Shell kullanılamıyor.");
            object kabuk = Activator.CreateInstance(tur);
            object kisayol = null;
            try
            {
                kisayol = tur.InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod, null, kabuk, new object[] { lnk });
                var kt = kisayol.GetType();
                kt.InvokeMember("TargetPath", System.Reflection.BindingFlags.SetProperty, null, kisayol, new object[] { hedef });
                kt.InvokeMember("Arguments", System.Reflection.BindingFlags.SetProperty, null, kisayol, new object[] { argumanlar });
                kt.InvokeMember("WorkingDirectory", System.Reflection.BindingFlags.SetProperty, null, kisayol, new object[] { calismaKlasoru });
                kt.InvokeMember("Description", System.Reflection.BindingFlags.SetProperty, null, kisayol, new object[] { aciklama });
                kt.InvokeMember("IconLocation", System.Reflection.BindingFlags.SetProperty, null, kisayol, new object[] { simge });
                kt.InvokeMember("WindowStyle", System.Reflection.BindingFlags.SetProperty, null, kisayol, new object[] { 7 });   // simge durumunda
                kt.InvokeMember("Save", System.Reflection.BindingFlags.InvokeMethod, null, kisayol, null);
            }
            finally
            {
                if (kisayol != null) System.Runtime.InteropServices.Marshal.ReleaseComObject(kisayol);
                System.Runtime.InteropServices.Marshal.ReleaseComObject(kabuk);
            }
        }
    }

    // İnternetten katılım (playit.gg) için yan etkisiz yardımcılar: internet.ps1'in yazdığı kurulum.json ve internet.json ile
    // sunucu yönetim sürecinin durum.json'a yazdığı Internet kaydı burada yorumlanır. Dosyalar bozuk, eksik ya da beklenmedik
    // biçimdeyse güvenli varsayılanlar kullanılır. Program'ın durumuna dokunmadıkları için tek başlarına sınanabilir.
    static class Internet
    {
        internal const string AracSurumu = "2.1.0";       // ortak.ps1: $PlayitSurum
        internal const long AracBoyutu = 7868512;          // ortak.ps1: $PlayitBoyut (sabitlenmiş sürümün bayt sayısı)
        internal const int OyunPortu = 19132;              // ortak.ps1: $InternetPort (playit bu tünel türünde hep 19132 verir)
        internal const string YaridaKaldi = "İşlem yarıda kaldı; yeniden deneyin.";
        static readonly string[] Islemler = { "indir", "bagla", "sifirla" };
        static readonly string[] Asamalar = { "calisiyor", "tamam", "hata", "iptal" };
        static readonly string[] TunelDurumlari = { "kapali", "baslatiliyor", "acik", "hata" };
        // Hesap bağlama adresi (kurulum.json Baglanti): yalnızca playit.gg'nin bağlama sayfası kabul edilir.
        static readonly Regex BaglantiDeseni = new Regex(@"^https://playit\.gg/claim/[0-9A-Za-z]{1,128}\z");
        // Tüneli siteden oluşturma sayfası (durum.json WebSitesiBaglantisi).
        static readonly Regex WebSitesiDeseni = new Regex(@"^https://playit\.gg/[0-9A-Za-z/_.?=&%-]{0,400}\z");
        static readonly Regex AjanDeseni = new Regex(@"^[0-9A-Za-z-]{1,64}\z");

        // Anahtar önce birebir, bulunamazsa büyük/küçük harf gözetmeden aranır.
        static object Al(Dictionary<string, object> d, string k)
        {
            if (d == null) return null;
            object o;
            if (d.TryGetValue(k, out o)) return o;
            foreach (var kv in d)
                if (string.Equals(kv.Key, k, StringComparison.OrdinalIgnoreCase)) return kv.Value;
            return null;
        }

        static string Metin(Dictionary<string, object> d, string k) { return Al(d, k) as string; }

        static int? Sayi(object o)
        {
            if (o is int) return (int)o;
            if (o is long)
            {
                long l = (long)o;
                return l >= int.MinValue && l <= int.MaxValue ? (int?)(int)l : null;
            }
            if (o is decimal)
            {
                decimal m = (decimal)o;
                return m == decimal.Truncate(m) && m >= int.MinValue && m <= int.MaxValue ? (int?)(int)m : null;
            }
            return null;
        }

        // Listedeki değerlerden biriyse onu (birebir), değilse null.
        static string Secenek(string s, string[] secenekler)
        {
            return s != null && secenekler.Contains(s) ? s : null;
        }

        // Gösterilecek metin: kırpılır, denetim karakterleri boşluğa çevrilir, en çok 500 karakter; boşsa null.
        internal static string TekSatir(string s)
        {
            if (s == null) return null;
            var sb = new StringBuilder(s.Length);
            foreach (char c in s) sb.Append(char.IsControl(c) ? ' ' : c);
            var t = sb.ToString().Trim();
            if (t.Length == 0) return null;
            return t.Length > 500 ? t.Substring(0, 500) : t;
        }

        // Sunucu adresi (tünel ana bilgisayar adı ya da IP): boşluk ve denetim karakteri içermeyen, en çok 255 karakter.
        internal static string AdresAyikla(string s)
        {
            if (s == null) return null;
            s = s.Trim();
            if (s.Length == 0 || s.Length > 255) return null;
            foreach (char c in s) if (char.IsControl(c) || char.IsWhiteSpace(c)) return null;
            return s;
        }

        internal static string BaglantiAyikla(string s)
        {
            return s != null && BaglantiDeseni.IsMatch(s) ? s : null;
        }

        internal static string WebSitesiAyikla(string s)
        {
            return s != null && WebSitesiDeseni.IsMatch(s) ? s : null;
        }

        // internet.json'daki ajan kimliği (gizli değildir; playit.gg'deki tünel oluşturma sayfasının adresinde kullanılır).
        internal static string AjanKimligi(Dictionary<string, object> internetKaydi)
        {
            var s = Metin(internetKaydi, "AgentId");
            return s != null && AjanDeseni.IsMatch(s) ? s : null;
        }

        internal static string IslemAdi(Dictionary<string, object> k) { return Secenek(Metin(k, "Islem"), Islemler); }
        internal static string AsamaAdi(Dictionary<string, object> k) { return Secenek(Metin(k, "Asama"), Asamalar); }
        internal static string SonMesaj(Dictionary<string, object> k) { return TekSatir(Metin(k, "Mesaj")); }

        // kurulum.json'daki kayıt, pid'i verilen süreçle (internet.ps1'in powershell süreci; Pid = $PID) yazılmış mı?
        // Windows süreç numaralarını yeniden kullandığı için başlatma anından eski kayıtlar da elenir.
        internal static bool BuIslemin(Dictionary<string, object> k, int pid, DateTime baslangic)
        {
            int? p = Sayi(Al(k, "Pid"));
            if (!p.HasValue || p.Value != pid) return false;
            var zm = Metin(k, "Zaman");
            DateTime z;
            if (zm != null && DateTime.TryParse(zm, CultureInfo.InvariantCulture, DateTimeStyles.None, out z) && z < baslangic.AddSeconds(-2)) return false;
            return true;
        }

        // GET /api/internet "kurulum" nesnesi. k: kurulum.json (yoksa ya da okunamadıysa null); suruyor: internet.ps1'in kilidi
        // (Local\MCBedrockSunucuInternet) şu an tutuluyor mu; yerel: istek bu bilgisayardan mı. Hesap bağlama adresi bir
        // erişim anahtarı gibidir: yalnızca yerel isteklere ve yalnızca işlem sürerken verilir.
        internal static Dictionary<string, object> KurulumOzeti(Dictionary<string, object> k, bool suruyor, bool yerel)
        {
            string asama = AsamaAdi(k);
            if (suruyor && asama != "calisiyor")
            {
                // İşlem yeni başladı ve kendi kaydını henüz yazmadı (dosyadaki kayıt öncekinden kalma ya da okunamadı).
                return KurulumNesnesi(null, "calisiyor", null, null, null, true, null);
            }
            if (asama == null) return null;
            string islem = IslemAdi(k);
            // Kaydın yazıldığı an (kurulum.json Zaman): aynı sonucun yeni bir denemeden mi, öncekinden mi kaldığı ayırt edilsin.
            string zaman = TekSatir(Metin(k, "Zaman"));
            // "calisiyor" yazıp kilidi bırakmış: işlem yarıda kesilmiş (ör. bilgisayar kapandı).
            if (!suruyor && asama == "calisiyor") return KurulumNesnesi(islem, "hata", null, YaridaKaldi, null, false, zaman);
            string baglanti = yerel && asama == "calisiyor" ? BaglantiAyikla(Metin(k, "Baglanti")) : null;
            return KurulumNesnesi(islem, asama, TekSatir(Metin(k, "Adim")), SonMesaj(k), baglanti, suruyor, zaman);
        }

        static Dictionary<string, object> KurulumNesnesi(string islem, string asama, string adim, string mesaj, string baglanti, bool suruyor, string zaman)
        {
            var r = new Dictionary<string, object>();
            r["islem"] = islem;
            r["asama"] = asama;
            r["adim"] = adim;
            r["mesaj"] = mesaj;
            r["baglanti"] = baglanti;
            r["suruyor"] = suruyor;
            r["zaman"] = zaman;
            return r;
        }

        // /api/durum "internet" ve GET /api/internet "tunel" nesnesi: { acik, durum, adres, port, mesaj, webSitesi }.
        // acik: InternetAcik ayarı; host: sunucu yönetim süreci çalışıyor mu; ic: durum.json'daki Internet kaydı;
        // sunucuDurumu: durum.json'daki Durum; sonAdres: internet.json'daki SonAdres (sunucu kapalıyken gösterilen son adres);
        // sahipsizArac: yönetim süreci yokken bu kurulumun playit aracı çalışıyor mu (tünel açık kalmış olabilir).
        internal static Dictionary<string, object> TunelOzeti(bool acik, bool host, Dictionary<string, object> ic, string sunucuDurumu, string sonAdres, bool sahipsizArac)
        {
            var r = new Dictionary<string, object>();
            r["acik"] = acik;
            if (!host)
            {
                r["durum"] = sahipsizArac ? "hata" : "kapali";
                r["adres"] = AdresAyikla(sonAdres);
                r["port"] = OyunPortu;
                r["mesaj"] = sahipsizArac
                    ? "playit aracı sunucu yönetim süreci olmadan çalışıyor; internetten katılım açık kalmış olabilir. Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın."
                    : acik ? "Sunucu açılınca internetten katılım da başlar." : null;
                r["webSitesi"] = null;
                return r;
            }
            string durum = Secenek(Metin(ic, "Durum"), TunelDurumlari) ?? "kapali";
            int? port = Sayi(Al(ic, "Port"));
            string mesaj = TekSatir(Metin(ic, "Mesaj"));
            // Ayar açık ama yönetim süreci internetten katılımı henüz başlatmadı (sunucu hazırlanıyor ya da ayar birkaç
            // saniye içinde okunacak).
            if (mesaj == null && acik && durum == "kapali" && ic != null)
            {
                if (sunucuDurumu == "calisiyor") mesaj = "İnternetten katılım birkaç saniye içinde başlar.";
                else if (sunucuDurumu != "kapaniyor" && sunucuDurumu != "yedekleniyor") mesaj = "Sunucu hazır olunca internetten katılım da başlar.";
            }
            r["durum"] = durum;
            r["adres"] = AdresAyikla(Metin(ic, "Adres"));
            r["port"] = port.HasValue && port.Value > 0 && port.Value <= 65535 ? port.Value : OyunPortu;
            r["mesaj"] = mesaj;
            r["webSitesi"] = WebSitesiAyikla(Metin(ic, "WebSitesiBaglantisi"));
            return r;
        }
    }

    static class Program
    {
        const int Port = 19150;
        const string PanelSurumu = "2.0";
        // Yollar exe'nin konumundan bulunur: <kurulum klasörü>\_yonetim\SunucuPaneli.exe (sıra önemli: önce PanelExe, sonra
        // Yonetim, sonra Kok). Application.ExecutablePath kullanılmaz: klasör adında '#' ya da '%41' gibi bir parça varsa
        // yanlış yol verir. PanelExe güvenlik duvarı kurallarında ve başlangıç kısayolunda da kullanılır.
        static readonly string PanelExe = Path.GetFullPath(typeof(Program).Assembly.Location);
        static readonly string Yonetim = Path.GetDirectoryName(PanelExe);
        static readonly string Kok = Path.GetDirectoryName(Yonetim) ?? Yonetim;
        static readonly string Komutlar = Path.Combine(Yonetim, "komutlar");
        static readonly string Loglar = Path.Combine(Yonetim, "loglar");
        static readonly string Yedekler = Path.Combine(Kok, "yedekler");
        static readonly string Dunyalar = Path.Combine(Kok, "worlds");
        static readonly string Arayuz = Path.Combine(Yonetim, "panel");
        static readonly string DurumDosya = Path.Combine(Yonetim, "durum.json");
        static readonly string SonKapanisDosya = Path.Combine(Yonetim, "son-kapanis.json");
        static readonly string OyuncuDosya = Path.Combine(Yonetim, "oyuncular.json");
        static readonly string KonumDosya = Path.Combine(Yonetim, "konumlar.json");
        static readonly string SurumDosya = Path.Combine(Yonetim, "surumler.json");
        static readonly string GuncellemeDosya = Path.Combine(Yonetim, "guncelleme.json");
        static readonly string DunyaAyarDosya = Path.Combine(Yonetim, "dunya-ayarlari.json");
        static readonly string HataDosya = Path.Combine(Yonetim, "panel-hata.log");
        static readonly string HostHataDosya = Path.Combine(Yonetim, "host-hata.txt");
        static readonly string YonetimAyarDosya = Path.Combine(Yonetim, "yonetim-ayarlari.json");
        static readonly string OturumDosya = Path.Combine(Yonetim, "oturumlar.json");    // telefon oturumları (belirteç özetleri)
        static readonly string AyarDosya = Path.Combine(Kok, "server.properties");
        static readonly string IzinDosya = Path.Combine(Kok, "allowlist.json");
        static readonly string YetkiDosya = Path.Combine(Kok, "permissions.json");
        static readonly string SunucuExe = Path.Combine(Kok, "bedrock_server.exe");
        static readonly string HostBetik = Path.Combine(Yonetim, "sunucu-host.ps1");
        static readonly string OrtakBetik = Path.Combine(Yonetim, "ortak.ps1");
        static readonly string GuncelleBetik = Path.Combine(Yonetim, "guncelle.ps1");
        static readonly string GeriYukleBetik = Path.Combine(Yonetim, "geri-yukle.ps1");
        static readonly string InternetBetik = Path.Combine(Yonetim, "internet.ps1");
        static readonly string PlayitKlasor = Path.Combine(Yonetim, "playit");              // yalnızca playitd.exe
        static readonly string PlayitExe = Path.Combine(PlayitKlasor, "playitd.exe");
        const string HostMutexAdi = @"Local\MCBedrockSunucuHost";
        const string GuncellemeMutexAdi = @"Local\MCBedrockSunucuGuncelleme";
        const string PanelMutexAdi = @"Local\MCBedrockSunucuPaneli";
        const string BakimMutexAdi = @"Local\MCBedrockSunucuBakim";   // geri-yukle.ps1 yedek geri yüklerken tutar
        const string InternetMutexAdi = @"Local\MCBedrockSunucuInternet";   // internet.ps1 kurulum işlemi (indir/bağla/sıfırla) sürerken tutar
        const string SurumAdresi = "https://net-secondary.web.minecraft-services.net/api/v1.0/download/links";
        static readonly string Adres = "http://127.0.0.1:" + Port + "/";
        static readonly TimeSpan BosBeklemeSiniri = TimeSpan.FromMinutes(10);
        static readonly string[] Modlar = { "survival", "creative", "adventure" };
        static readonly string[] Zorluklar = { "peaceful", "easy", "normal", "hard" };
        static readonly Regex OyuncuAdiDeseni = new Regex(@"^[A-Za-z0-9]+( [A-Za-z0-9]+)*\z");
        static readonly Regex YedekAdiDeseni = new Regex(@"^yedek_[0-9_-]+\.zip\z");
        static readonly TimeSpan GeriYuklemeSiniri = TimeSpan.FromMinutes(15);

        static Mutex panelMutex;
        static long sonIstek = DateTime.UtcNow.Ticks;
        static readonly object kilit = new object();
        static readonly object islemKilidi = new object();
        static readonly object surumKilidi = new object();
        static DateTime sonKonumIstegi = DateTime.MinValue;
        static int cpuPid;
        static double cpuMs = -1;
        static DateTime cpuZaman;
        static double cpuYuzde;
        static string surumOnbellek;
        static DateTime surumOnbellekZamani = DateTime.MinValue;
        static List<string> ipOnbellek = new List<string>();
        static DateTime ipOnbellekZamani = DateTime.MinValue;
        static volatile bool geriYuklemeSuruyor;   // panelin başlattığı geri yükleme ve ardından yapılacak ayar kaydı bitmedi
        static readonly object yedekKilidi = new object();
        static readonly Dictionary<string, YedekOzeti> yedekOnbellek = new Dictionary<string, YedekOzeti>(StringComparer.OrdinalIgnoreCase);

        // Telefondan erişim
        static Dinleyici dinleyici;
        static volatile bool telefonErisimi;                        // kayıtlı TelefonErisimi ayarı (açılışta ve değişince güncellenir)
        static readonly object yonetimAyarKilidi = new object();    // yonetim-ayarlari.json'u oku-değiştir-yaz yapanlar bunu tutar
        static readonly object telefonKilidi = new object();        // telefondan erişimi açma/kapama ve PIN değiştirme sırayla yapılır
        static readonly object girisKilidi = new object();          // PIN denemeleri sırayla doğrulanır (sınır kesin işlesin)
        static readonly object oturumKilidi = new object();
        static readonly object guvenlikDuvariKilidi = new object();
        static readonly DenemeSiniri denemeSiniri = new DenemeSiniri();
        static List<OturumKaydi> oturumlar;                         // null: henüz okunmadı
        static string oturumDamgasi;                                // oturumlar.json'un son okunan/yazılan hali (boyut:zaman)
        static bool kuralVar;
        static DateTime kuralZamani = DateTime.MinValue;
        static string baslangicKisayolu = BaslangicKisayoluYolu();

        // İnternetten katılım: kullanıcıya özel veri klasörü (%LOCALAPPDATA%\MCSunucuPaneli\playit). Panel buradan yalnızca
        // kurulum.json ve internet.json'u okur; playit.toml'un (gizli anahtar) yalnızca var olup olmadığına bakılır.
        static string internetVeri = InternetVeriKlasoru();

        [STAThread]
        static int Main(string[] args)
        {
            bool tarayici = !args.Contains("--tarayici-yok");
            bool yeni;
            panelMutex = new Mutex(true, PanelMutexAdi, out yeni);
            if (!yeni)
            {
                // Panel zaten açık: yalnızca penceresini aç.
                if (tarayici) PencereAc();
                return 0;
            }
            // Telefondan erişim açıksa ve güvenlik duvarı kuralları yerindeyse ağdaki tüm IPv4 adreslerinde, değilse yalnızca
            // 127.0.0.1'de dinlenir (kural yokken ağa açılırsa Windows kendi "erişime izin ver" penceresini gösterir).
            telefonErisimi = (bool)YonetimAyarlari()["TelefonErisimi"];
            bool genel = telefonErisimi && PanelKurallariVar(true);
            if (telefonErisimi && !genel)
                HataYaz("Telefondan erişim açık ama güvenlik duvarı kuralları bulunamadı; panel şimdilik yalnızca bu bilgisayardan açılır (kurallar birkaç dakikada bir yeniden denetlenir). Kurallar silindiyse paneldeki \"Telefondan erişim\" bölümünden erişimi kapatıp yeniden açın.");
            dinleyici = new Dinleyici(IPAddress.Loopback, IPAddress.Any, Port);
            dinleyici.HataBildir = HataYaz;
            var hata = dinleyici.Ayarla(genel);
            if (!dinleyici.Dinliyor)
            {
                MessageBox.Show("Panel açılamadı: " + Port + " numaralı bağlantı noktasını başka bir program kullanıyor.\n\n" + hata,
                    "Sunucu Paneli", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
            if (tarayici) PencereAc();
            // Ağdan gelebilecek en çok bağlantı (Dinleyici.UzakSinir) da hemen bir iş parçacığı bulsun; bu bilgisayardan gelen
            // istekler iş parçacığı havuzunun yavaş büyümesini beklemesin.
            int isci, gc;
            ThreadPool.GetMinThreads(out isci, out gc);
            ThreadPool.SetMinThreads(Math.Max(isci, 48), gc);
            var bekci = new Thread(Bekci);
            bekci.IsBackground = true;
            bekci.Start();
            dinleyici.KabulDongusu(Isle);
            return 0;
        }

        // Arka plan görevleri (ilk tur hemen, sonra 15 saniyede bir): önceki oturumdan kalanları temizler, ağa açılamamış
        // telefon erişimini yeniden dener, yazılamamış oturum listesini yeniden yazar. Pencere kapandıktan sonra bir süre istek
        // gelmezse paneli kapatır; telefondan erişim açıkken panel arka planda açık kalır (telefonlar her an bağlanabilsin).
        static void Bekci()
        {
            for (bool ilk = true; ; ilk = false)
            {
                if (!ilk) Thread.Sleep(15000);
                try { EskiOturumuOtomatikTemizle(); } catch (Exception e) { HataYaz(e); }
                try { TelefonDinlemesiniOnar(); } catch (Exception e) { HataYaz(e); }
                try { BekleyenOturumlariYaz(); } catch (Exception e) { HataYaz(e); }
                if (telefonErisimi) continue;
                var bos = DateTime.UtcNow - new DateTime(Interlocked.Read(ref sonIstek), DateTimeKind.Utc);
                if (bos > BosBeklemeSiniri) Environment.Exit(0);
            }
        }

        // Telefondan erişim açık ama panel ağa açılamamışsa (ör. açılışta güvenlik duvarı kuralları okunamadı ya da bağlantı
        // noktası o an kullanılıyordu) 1, 2, 5 ve 10 dakika sonra, sonra 10 dakikada bir yeniden denenir. Kurallar yalnızca
        // okunur; arka planda hiçbir zaman oluşturulmaz (izin penceresi çıkmaz).
        static readonly int[] TelefonDenemeDakikalari = { 1, 2, 5, 10 };
        static readonly Stopwatch calismaSuresi = Stopwatch.StartNew();
        static int telefonDenemesi;
        static TimeSpan? telefonDenemeZamani;

        static void TelefonDinlemesiniOnar()
        {
            if (dinleyici == null || !telefonErisimi || dinleyici.Genel)
            {
                telefonDenemesi = 0;
                telefonDenemeZamani = null;
                return;
            }
            var simdi = calismaSuresi.Elapsed;
            if (!telefonDenemeZamani.HasValue)
            {
                telefonDenemeZamani = simdi + TimeSpan.FromMinutes(TelefonDenemeDakikalari[0]);
                return;
            }
            if (simdi < telefonDenemeZamani.Value) return;
            telefonDenemesi = Math.Min(telefonDenemesi + 1, TelefonDenemeDakikalari.Length - 1);
            telefonDenemeZamani = simdi + TimeSpan.FromMinutes(TelefonDenemeDakikalari[telefonDenemesi]);
            if (!PanelKurallariVar(true)) return;   // sürebilir (en çok 60 sn): telefon kilidi dışında
            string hata = null;
            lock (telefonKilidi)
            {
                // Kilit altında yeniden bakılır: o arada erişim kapatıldıysa ağa açılmaz.
                if (telefonErisimi && !dinleyici.Genel) hata = dinleyici.Ayarla(true);
            }
            if (dinleyici.Genel) HataYaz("Telefondan erişim: panel yeniden ağa açıldı.");
            else if (hata != null) HataYaz("Telefondan erişim: panel ağa açılamadı (" + hata + "); yeniden denenecek.");
        }

        // ---------------------------------------------------------------- HTTP

        static void Isle(object o)
        {
            var c = (TcpClient)o;
            try
            {
                using (c)
                {
                    c.ReceiveTimeout = 15000;
                    c.SendTimeout = 15000;
                    var ns = c.GetStream();
                    var istek = IstekOku(ns);
                    if (istek == null) return;
                    UzakBilgisiniAl(c, istek);
                    Interlocked.Exchange(ref sonIstek, DateTime.UtcNow.Ticks);
                    Yanit y;
                    try { y = Yonlendir(istek); }
                    catch (OkunamadiHatasi e) { HataYaz(e.Message); y = JsonYanit(Sonuc(false, e.Message), 500); }
                    catch (Exception e) { HataYaz(e); y = JsonYanit(Sonuc(false, "Beklenmeyen hata: " + e.Message), 500); }
                    // Oturum kullanıldıkça çerezin süresi de uzar (oturumun son kullanım zamanıyla birlikte, en fazla saatte bir).
                    if (istek.YenilenenJeton != null) y.EkBasliklar.Add(Erisim.CerezBasligi(istek.YenilenenJeton));
                    YanitYaz(ns, y);
                }
            }
            catch { }
        }

        // İsteğin geldiği adres ve isteğin "yerel" (PIN gerekmez) olup olmadığı. Yerel istek, bu bilgisayarda panelle aynı
        // Windows oturumunda çalışan bir programdan gelir: TCP karşı ucu geri döngü adresi (127.x.x.x) olmalı ve bağlantıyı
        // açan süreç YerelProgram'ın koşullarını sağlamalıdır. Örneğin playit aracı internetten gelen tünel trafiğini
        // 127.0.0.1'den iletir; başka kullanıcıların oturumları ve hizmet olarak çalışan yönlendiriciler de aynı adresten
        // bağlanır. Bunlar ve süreci bulunamayan her bağlantı uzak sayılır (oturum ve PIN gerekir). Adres okunamazsa da uzak.
        static void UzakBilgisiniAl(TcpClient c, Istek i)
        {
            try
            {
                var uc = c.Client.RemoteEndPoint as IPEndPoint;
                if (uc == null) return;
                var adres = uc.Address;
                if (adres.IsIPv4MappedToIPv6) adres = adres.MapToIPv4();
                i.UzakIP = adres.ToString();
                i.Yerel = IPAddress.IsLoopback(adres) && YerelProgram(new IPEndPoint(adres, uc.Port), c.Client.LocalEndPoint as IPEndPoint);
            }
            catch { }
        }

        [DllImport("iphlpapi.dll", SetLastError = true)]
        static extern uint GetExtendedTcpTable(IntPtr tablo, ref int boyut, bool sirala, int adresAilesi, int tabloTuru, uint ayrilmis);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr OpenProcess(uint erisim, bool kalitim, int pid);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "QueryFullProcessImageNameW")]
        static extern bool QueryFullProcessImageName(IntPtr surec, uint bayraklar, StringBuilder yol, ref int uzunluk);

        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool CloseHandle(IntPtr nesne);

        static readonly int panelOturumu = PanelOturumu();

        static int PanelOturumu()
        {
            try { using (var p = Process.GetCurrentProcess()) return p.SessionId; }
            catch { return -1; }
        }

        // Panelin kabul ettiği bağlantıyı açan süreç (yalnızca IPv4; panel IPv6'da dinlemez); bulunamazsa 0. Bağlantının
        // karşı ucu (uzak) o sürecin bağlantı tablosunda yerel uç, panelin ucu (yerel) da uzak uç olarak görünür.
        static int BaglantiSureci(IPEndPoint uzak, IPEndPoint yerel)
        {
            if (uzak == null || yerel == null || uzak.AddressFamily != AddressFamily.InterNetwork || yerel.AddressFamily != AddressFamily.InterNetwork) return 0;
            int boyut = 0;
            GetExtendedTcpTable(IntPtr.Zero, ref boyut, false, 2, 4, 0);   // AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS
            for (int deneme = 0; deneme < 4 && boyut > 0; deneme++)
            {
                int ayrilan = boyut + 4096;   // tablo iki çağrı arasında büyüyebilir
                IntPtr tablo = Marshal.AllocHGlobal(ayrilan);
                try
                {
                    boyut = ayrilan;
                    uint sonuc = GetExtendedTcpTable(tablo, ref boyut, false, 2, 4, 0);
                    if (sonuc == 122) continue;   // ERROR_INSUFFICIENT_BUFFER: boyut gerekeni taşır
                    if (sonuc != 0) return 0;
                    int adet = Marshal.ReadInt32(tablo);
                    if (adet < 0 || 4L + 24L * adet > ayrilan) return 0;
                    for (int i = 0; i < adet; i++)
                    {
                        // MIB_TCPROW_OWNER_PID: durum, yerel adres, yerel port, uzak adres, uzak port, süreç (24 bayt; portlar ağ
                        // bayt sırasında, alt 16 bitte).
                        var satir = new IntPtr(tablo.ToInt64() + 4 + 24L * i);
                        if (AgPortu(Marshal.ReadInt32(satir, 8)) != uzak.Port || AgPortu(Marshal.ReadInt32(satir, 16)) != yerel.Port) continue;
                        if (!new IPAddress((uint)Marshal.ReadInt32(satir, 4)).Equals(uzak.Address)) continue;
                        if (!new IPAddress((uint)Marshal.ReadInt32(satir, 12)).Equals(yerel.Address)) continue;
                        return Marshal.ReadInt32(satir, 20);
                    }
                    return 0;
                }
                finally { Marshal.FreeHGlobal(tablo); }
            }
            return 0;
        }

        static int AgPortu(int deger)
        {
            return ((deger & 0xFF) << 8) | ((deger >> 8) & 0xFF);
        }

        // Tam yolu (OpenProcess yetkisi yoksa ya da süreç bittiyse null).
        static string SurecYolu(int pid)
        {
            IntPtr h = OpenProcess(0x1000, false, pid);   // PROCESS_QUERY_LIMITED_INFORMATION
            if (h == IntPtr.Zero) return null;
            try
            {
                var sb = new StringBuilder(1024);
                int n = sb.Capacity;
                return QueryFullProcessImageName(h, 0, sb, ref n) && n > 0 ? sb.ToString(0, n) : null;
            }
            finally { CloseHandle(h); }
        }

        // Bağlantıyı açan süreç bulunabiliyor, panelle aynı Windows oturumunda çalışıyor, playit aracı değil ve playit
        // klasörlerinden (PlayitKlasor, internet veri klasörü) çalışmıyor mu? Bilgi alınamazsa hayır.
        static bool YerelProgram(IPEndPoint uzak, IPEndPoint yerel)
        {
            try
            {
                int pid = BaglantiSureci(uzak, yerel);
                if (pid <= 4 || panelOturumu < 0) return false;   // 0: bulunamadı, 4: System
                using (var p = Process.GetProcessById(pid))
                {
                    if (p.SessionId != panelOturumu) return false;
                    if (p.ProcessName.StartsWith("playit", StringComparison.OrdinalIgnoreCase)) return false;
                }
                var yol = SurecYolu(pid);
                return yol != null && !AltindaMi(yol, PlayitKlasor) && !AltindaMi(yol, internetVeri);
            }
            catch { return false; }
        }

        const int BaslikSiniri = 32 * 1024;                                // istek satırı ve başlıklar
        const int GovdeSiniri = 64 * 1024;                                 // gövde: her POST küçük bir JSON nesnesidir
        static readonly TimeSpan IstekSuresi = TimeSpan.FromSeconds(10);   // isteğin tamamı bu sürede gelmelidir

        // Süre sınırıyla okur: her okuma isteğin kalan süresi kadar bekler; süre dolduysa IOException (bağlantı kapatılır).
        static int SureliOku(NetworkStream ns, byte[] b, Stopwatch sure)
        {
            var kalan = IstekSuresi - sure.Elapsed;
            if (kalan <= TimeSpan.Zero) throw new IOException("İstek süresi doldu.");
            ns.ReadTimeout = Math.Max(1, (int)Math.Ceiling(kalan.TotalMilliseconds));
            return ns.Read(b, 0, b.Length);
        }

        static Istek IstekOku(NetworkStream ns)
        {
            var sure = Stopwatch.StartNew();
            var tampon = new MemoryStream();
            var b = new byte[8192];
            int basBitis = -1;
            while (basBitis < 0)
            {
                int n = SureliOku(ns, b, sure);
                if (n <= 0) return null;
                int onceki = (int)tampon.Length;
                tampon.Write(b, 0, n);
                // Yalnızca yeni gelen baytlar taranır; önceki okumanın son 3 baytı da (\r\n\r\n iki okumaya bölünmüş olabilir).
                basBitis = BaslikSonu(tampon.GetBuffer(), Math.Max(0, onceki - 3), (int)tampon.Length);
                if (basBitis < 0 && tampon.Length > BaslikSiniri) return null;
            }
            var tum = tampon.ToArray();
            var satirlar = Encoding.ASCII.GetString(tum, 0, basBitis).Split(new[] { "\r\n" }, StringSplitOptions.None);
            var ilk = satirlar[0].Split(' ');
            if (ilk.Length < 2) return null;
            var ist = new Istek();
            ist.Yontem = ilk[0].ToUpperInvariant();
            int q = ilk[1].IndexOf('?');
            ist.Yol = q >= 0 ? ilk[1].Substring(0, q) : ilk[1];
            ist.Sorgu = q >= 0 ? ilk[1].Substring(q + 1) : "";
            for (int i = 1; i < satirlar.Length; i++)
            {
                int c = satirlar[i].IndexOf(':');
                if (c > 0) ist.Basliklar[satirlar[i].Substring(0, c).Trim()] = satirlar[i].Substring(c + 1).Trim();
            }
            int uzunluk = 0;
            string cl;
            if (ist.Basliklar.TryGetValue("Content-Length", out cl)) int.TryParse(cl, out uzunluk);
            if (uzunluk < 0 || uzunluk > GovdeSiniri) return null;
            var govde = new MemoryStream();
            int govdeBas = basBitis + 4;
            govde.Write(tum, govdeBas, tum.Length - govdeBas);
            while (govde.Length < uzunluk)
            {
                int n = SureliOku(ns, b, sure);
                if (n <= 0) break;
                govde.Write(b, 0, n);
            }
            ist.Govde = govde.ToArray();
            return ist;
        }

        // b[bas..uzunluk) içinde başlıkların sonu (\r\n\r\n) aranır; bulunursa başladığı konum, yoksa -1.
        static int BaslikSonu(byte[] b, int bas, int uzunluk)
        {
            for (int i = bas; i + 3 < uzunluk; i++)
                if (b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10) return i;
            return -1;
        }

        static string DurumMetni(int kod)
        {
            switch (kod)
            {
                case 200: return "OK";
                case 401: return "Unauthorized";
                case 403: return "Forbidden";
                case 404: return "Not Found";
                case 405: return "Method Not Allowed";
                case 429: return "Too Many Requests";
                case 500: return "Internal Server Error";
                default: return "Error";
            }
        }

        static void YanitYaz(NetworkStream ns, Yanit y)
        {
            var sb = new StringBuilder();
            sb.Append("HTTP/1.1 ").Append(y.Kod).Append(' ').Append(DurumMetni(y.Kod)).Append("\r\n");
            sb.Append("Content-Type: ").Append(y.Tur).Append("\r\n");
            sb.Append("Content-Length: ").Append(y.Veri.Length).Append("\r\n");
            sb.Append("Cache-Control: no-store\r\n");
            sb.Append("X-Content-Type-Options: nosniff\r\n");
            sb.Append("X-Frame-Options: DENY\r\n");
            sb.Append("Referrer-Policy: no-referrer\r\n");
            if (y.Tur.StartsWith("text/html"))
                sb.Append("Content-Security-Policy: default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'\r\n");
            foreach (var b in y.EkBasliklar)
                if (b.IndexOfAny(new[] { '\r', '\n' }) < 0) sb.Append(b).Append("\r\n");   // satır sonu içeren başlık yazılmaz
            sb.Append("Connection: close\r\n\r\n");
            var bas = Encoding.ASCII.GetBytes(sb.ToString());
            ns.Write(bas, 0, bas.Length);
            ns.Write(y.Veri, 0, y.Veri.Length);
            ns.Flush();
        }

        // Yalnızca panelin kendi adresleriyle gelen istekler kabul edilir: 127.0.0.1:19150, localhost:19150 ve telefondan
        // erişim açıkken bu bilgisayarın yerel ağ adresleri (başka adla gelen istekler, ör. DNS yeniden bağlama, reddedilir).
        static bool HostGecerli(Istek i)
        {
            string h;
            if (!i.Basliklar.TryGetValue("Host", out h)) return false;
            if (Erisim.HostKabul(h, Port, false, null)) return true;
            return telefonErisimi && Erisim.HostKabul(h, Port, true, YerelIPler());
        }

        // POST'ta X-Panel: 1 başlığı zorunludur; Origin varsa isteğin kendi adresi olmalıdır
        // (başka sitelerin tarayıcı üzerinden panele istek göndermesi engellenir).
        static bool PostGecerli(Istek i)
        {
            string x;
            if (!i.Basliklar.TryGetValue("X-Panel", out x) || x != "1") return false;
            string o, h;
            if (!i.Basliklar.TryGetValue("Origin", out o)) return true;
            return i.Basliklar.TryGetValue("Host", out h) && Erisim.OriginKabul(o, h);
        }

        // Telefondan (uzak cihazdan) oturum açmadan istenebilenler: giriş sayfasını gösterecek dosyalar ve giriş uçları.
        static readonly string[] UzaktanAcikYollar = {
            "/", "/panel.css", "/panel.js", "/favicon.svg", "/favicon.ico", "/manifest.webmanifest",
            "/ikon-180.png", "/ikon-192.png", "/ikon-512.png", "/api/oturum"
        };

        // Yalnızca sunucu bilgisayarından yapılabilecek işlemler (alt yollarıyla birlikte).
        static readonly string[] YalnizcaYerelYollar = {
            "/api/telefon", "/api/klasor-ac", "/api/guncelle",
            "/api/internet/kur", "/api/internet/bagla", "/api/internet/iptal", "/api/internet/sifirla"
        };

        static bool UzaktanAcik(Istek i)
        {
            if (i.Yontem == "GET") return UzaktanAcikYollar.Contains(i.Yol);
            return i.Yontem == "POST" && i.Yol == "/api/giris";
        }

        static bool YalnizcaYerel(string yol)
        {
            return YalnizcaYerelYollar.Any(y => yol == y || yol.StartsWith(y + "/", StringComparison.Ordinal));
        }

        static Yanit GirisGerekli()
        {
            var d = new Dictionary<string, object>();
            d["tamam"] = false;
            d["girisGerekli"] = true;
            d["mesaj"] = "Giriş gerekli.";
            return JsonYanit(d, 401);
        }

        static Yanit Yonlendir(Istek i)
        {
            if (!HostGecerli(i)) return MetinYanit(403, "Yasak");
            // Uzak cihazlar (telefonlar) giriş sayfası dışında geçerli bir oturum ister; bazı işlemler yalnızca yereldir.
            if (!i.Yerel)
            {
                if (!UzaktanAcik(i) && !OturumGecerli(i)) return GirisGerekli();
                if (YalnizcaYerel(i.Yol)) return JsonYanit(Sonuc(false, "Bu işlem yalnızca sunucu bilgisayarından yapılabilir."), 403);
            }
            if (i.Yontem == "GET")
            {
                switch (i.Yol)
                {
                    case "/": return DosyaYanit("index.html", "text/html; charset=utf-8");
                    case "/panel.css": return DosyaYanit("panel.css", "text/css; charset=utf-8");
                    case "/panel.js": return DosyaYanit("panel.js", "application/javascript; charset=utf-8");
                    case "/favicon.svg": return DosyaYanit("favicon.svg", "image/svg+xml");
                    case "/favicon.ico": return DosyaYanit("favicon.svg", "image/svg+xml");
                    case "/manifest.webmanifest": return DosyaYanit("manifest.webmanifest", "application/manifest+json; charset=utf-8");
                    case "/ikon-180.png": return DosyaYanit("ikon-180.png", "image/png");
                    case "/ikon-192.png": return DosyaYanit("ikon-192.png", "image/png");
                    case "/ikon-512.png": return DosyaYanit("ikon-512.png", "image/png");
                    case "/api/oturum": return JsonYanit(OturumBilgisi(i));
                    case "/api/telefon": return JsonYanit(TelefonBilgisi());
                    case "/api/ping": return JsonYanit(Sonuc(true, "panel " + PanelSurumu));
                    case "/api/durum": return JsonYanit(DurumBilgisi());
                    case "/api/oyuncular": return JsonYanit(OyuncuGecmisi());
                    case "/api/log": return JsonYanit(LogParcasi(i.Param("dosya"), i.Param("konum")));
                    case "/api/dunyalar": return JsonYanit(DunyaListesi());
                    case "/api/surum": return JsonYanit(SurumBilgisi(i.Param("yenile") == "1"));
                    case "/api/yedekler": return JsonYanit(YedekListesi());
                    case "/api/ayarlar": return JsonYanit(AyarListesi());
                    case "/api/yonetim": return JsonYanit(YonetimBilgisi());
                    case "/api/izinler": return JsonYanit(IzinBilgisi());
                    case "/api/internet": return JsonYanit(InternetDurumu(i.Yerel));
                }
                return MetinYanit(404, "Bulunamadı");
            }
            if (i.Yontem == "POST")
            {
                if (!PostGecerli(i)) return MetinYanit(403, "Yasak");
                var g = i.Json();
                switch (i.Yol)
                {
                    case "/api/baslat": return JsonYanit(Baslat());
                    case "/api/kapat": return JsonYanit(Kapat());
                    case "/api/komut": return JsonYanit(KomutCalistir(Str(g, "komut")));
                    case "/api/mesaj": return JsonYanit(MesajGonder(Str(g, "metin")));
                    case "/api/at": return JsonYanit(OyuncuAt(Str(g, "ad")));
                    case "/api/konum": return JsonYanit(KonumIste());
                    case "/api/dunya/sec": return JsonYanit(DunyaSec(Str(g, "klasor")));
                    case "/api/dunya/yeni": return JsonYanit(DunyaYeni(g));
                    case "/api/guncelle": return JsonYanit(GuncellemeBaslat());
                    case "/api/klasor-ac": return JsonYanit(KlasorAc(Str(g, "hangi")));
                    case "/api/ayarlar": return JsonYanit(AyarKaydet(g));
                    case "/api/kurallar": return JsonYanit(OyunKurallari());
                    case "/api/yonetim": return JsonYanit(YonetimKaydet(g));
                    case "/api/izinler/ekle": return JsonYanit(IzinEkle(Str(g, "ad")));
                    case "/api/izinler/sil": return JsonYanit(IzinSil(Str(g, "ad")));
                    case "/api/izinler/ac": return JsonYanit(IzinListesiAc(g));
                    case "/api/yonetici": return JsonYanit(YoneticiYap(g));
                    case "/api/yedek/geri-yukle": return JsonYanit(GeriYukle(Str(g, "ad"), Str(g, "dunya")));
                    case "/api/giris": return GirisYap(i, g);
                    case "/api/telefon": return JsonYanit(TelefonAyarla(g));
                    case "/api/telefon/oturumlari-kapat": return JsonYanit(TelefonOturumlariniKapat());
                    case "/api/internet": return JsonYanit(InternetAyarla(g));
                    case "/api/internet/kur": return JsonYanit(InternetKur());
                    case "/api/internet/bagla": return JsonYanit(InternetBagla());
                    case "/api/internet/iptal": return JsonYanit(InternetIptal());
                    case "/api/internet/sifirla": return JsonYanit(InternetSifirla());
                    case "/api/internet/yeniden-dene": return JsonYanit(InternetYenidenDene());
                }
                return MetinYanit(404, "Bulunamadı");
            }
            return MetinYanit(405, "İzin verilmiyor");
        }

        static Yanit DosyaYanit(string ad, string tur)
        {
            var yol = Path.Combine(Arayuz, ad);
            if (!File.Exists(yol)) return MetinYanit(404, "Bulunamadı");
            var y = new Yanit();
            y.Tur = tur;
            y.Veri = File.ReadAllBytes(yol);
            return y;
        }

        static Yanit JsonYanit(object o, int kod = 200)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            var y = new Yanit();
            y.Kod = kod;
            y.Veri = Encoding.UTF8.GetBytes(s.Serialize(o));
            return y;
        }

        static Yanit MetinYanit(int kod, string metin)
        {
            var y = new Yanit();
            y.Kod = kod;
            y.Tur = "text/plain; charset=utf-8";
            y.Veri = Encoding.UTF8.GetBytes(metin);
            return y;
        }

        // ---------------------------------------------------------------- Yardımcılar

        static Dictionary<string, object> Sonuc(bool tamam, string mesaj)
        {
            var d = new Dictionary<string, object>();
            d["tamam"] = tamam;
            d["mesaj"] = mesaj;
            return d;
        }

        static string Str(Dictionary<string, object> d, string k)
        {
            object o;
            if (d == null || !d.TryGetValue(k, out o) || o == null) return null;
            return Convert.ToString(o, CultureInfo.InvariantCulture);
        }

        static object[] Dizi(Dictionary<string, object> d, string k)
        {
            object o;
            if (d == null || !d.TryGetValue(k, out o) || o == null) return null;
            var a = o as object[];
            if (a != null) return a;
            var sozluk = o as Dictionary<string, object>;
            return sozluk != null ? new object[] { sozluk } : null;
        }

        // Anahtar önce birebir, bulunamazsa büyük/küçük harf gözetmeden aranır (PowerShell de böyle okur).
        static object Deger(Dictionary<string, object> d, string k)
        {
            if (d == null) return null;
            object o;
            if (d.TryGetValue(k, out o)) return o;
            foreach (var kv in d)
                if (string.Equals(kv.Key, k, StringComparison.OrdinalIgnoreCase)) return kv.Value;
            return null;
        }

        // JSON sayısı ya da sayı metni tam sayıysa değerini, değilse null döner.
        static int? TamSayi(object o)
        {
            if (o == null || o is bool) return null;
            if (o is int) return (int)o;
            if (o is long)
            {
                long l = (long)o;
                return l >= int.MinValue && l <= int.MaxValue ? (int?)(int)l : null;
            }
            if (o is decimal)
            {
                decimal m = (decimal)o;
                return m == decimal.Truncate(m) && m >= int.MinValue && m <= int.MaxValue ? (int?)(int)m : null;
            }
            if (o is double)
            {
                double x = (double)o;
                return x == Math.Floor(x) && x >= int.MinValue && x <= int.MaxValue ? (int?)(int)x : null;
            }
            var s = o as string;
            int n;
            if (s != null && int.TryParse(s.Trim(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out n)) return n;
            return null;
        }

        // İstekten gelen açık/kapalı değeri: JSON true/false ya da "true"/"false" metni; başka bir şeyse null.
        static bool? Mantiksal(object o)
        {
            if (o is bool) return (bool)o;
            var s = o as string;
            if (s == "true") return true;
            if (s == "false") return false;
            return null;
        }

        static bool TarihOku(string s, out DateTime t)
        {
            return DateTime.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out t);
        }

        static string MetinOku(string yol)
        {
            for (int i = 0; i < 10; i++)
            {
                try
                {
                    if (!File.Exists(yol)) return null;
                    using (var fs = new FileStream(yol, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var sr = new StreamReader(fs, Encoding.UTF8, true))
                        return sr.ReadToEnd();
                }
                catch (FileNotFoundException) { return null; }
                catch (DirectoryNotFoundException) { return null; }
                catch (IOException) { Thread.Sleep(50); }
                catch (UnauthorizedAccessException) { Thread.Sleep(50); }
            }
            return null;
        }

        static object JsonOku(string yol)
        {
            var m = MetinOku(yol);
            if (string.IsNullOrWhiteSpace(m)) return null;
            try
            {
                var s = new JavaScriptSerializer();
                s.MaxJsonLength = int.MaxValue;
                return s.DeserializeObject(m);
            }
            catch { return null; }
        }

        // Okunup değiştirilerek geri yazılacak bir dosya var ama okunamadı (ör. başka bir program kullanıyor). Hiçbir şey
        // yazılmamıştır; Isle mesajı olduğu gibi gösterir.
        class OkunamadiHatasi : IOException
        {
            public OkunamadiHatasi(string ad)
                : base(ad + " okunamadı (başka bir program kullanıyor olabilir); değişiklik kaydedilmedi. Biraz sonra yeniden deneyin.") { }
        }

        // Değiştirilip geri yazılacak metin dosyası: yoksa "", varsa içeriği; var ama okunamıyorsa OkunamadiHatasi (boş sanılıp
        // üzerine yazılmasın).
        static string MetinOkuYazmakIcin(string yol, string ad)
        {
            var m = MetinOku(yol);
            if (m != null) return m;
            if (File.Exists(yol)) throw new OkunamadiHatasi(ad);
            return "";
        }

        // Değiştirilip geri yazılacak JSON nesnesi: dosya yoksa ya da boşsa boş nesne; var ama okunamıyorsa OkunamadiHatasi.
        // İçeriği geçersizse (bozuk) varsayılanlarla devam edilir; bozuk içerik önce <ad>.bozuk.json olarak saklanır.
        static Dictionary<string, object> JsonNesnesiYazmakIcin(string yol)
        {
            var ad = Path.GetFileName(yol);
            var m = MetinOkuYazmakIcin(yol, ad);
            if (string.IsNullOrWhiteSpace(m)) return new Dictionary<string, object>();
            Dictionary<string, object> d = null;
            try
            {
                var s = new JavaScriptSerializer();
                s.MaxJsonLength = int.MaxValue;
                d = s.DeserializeObject(m) as Dictionary<string, object>;
            }
            catch { }
            if (d != null) return d;
            var bozuk = Path.ChangeExtension(yol, ".bozuk.json");
            try { File.WriteAllText(bozuk, m, new UTF8Encoding(false)); }
            catch (Exception e) { HataYaz(e); throw new OkunamadiHatasi(ad); }
            HataYaz(ad + " geçersizdi; varsayılan değerlerle devam edildi (eski içerik: " + Path.GetFileName(bozuk) + ").");
            return new Dictionary<string, object>();
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, EntryPoint = "MoveFileExW")]
        static extern bool MoveFileEx(string kaynak, string hedef, uint bayraklar);

        // Atomik yazma: önce <yol>.tmp yazılır, sonra tek adımda hedefin yerine taşınır (MoveFileEx; hedef yoksa oluşur, varsa
        // değiştirilir; okuyanlar dosyayı hiçbir an eksik görmez). Hedef o an başka bir süreçte açıksa IOException ya da
        // UnauthorizedAccessException fırlatılır (MetinYazTekrarla yeniden dener).
        static void MetinYaz(string yol, string metin)
        {
            var gecici = yol + ".tmp";
            File.WriteAllText(gecici, metin, new UTF8Encoding(false));
            if (!MoveFileEx(gecici, yol, 1 | 8))   // MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH
                Marshal.ThrowExceptionForHR(Marshal.GetHRForLastWin32Error());
        }

        static void JsonYaz(string yol, object o)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            MetinYazTekrarla(yol, s.Serialize(o));
        }

        // Dosyayı başka bir süreç (sunucu ya da yönetim süreci) o an okuyorsa değiştirme kısa aralıklarla yeniden denenir.
        // Yine olmazsa geçici dosya silinir ve hata fırlatılır.
        static void MetinYazTekrarla(string yol, string metin)
        {
            for (int deneme = 1; ; deneme++)
            {
                try { MetinYaz(yol, metin); return; }
                catch (IOException) { if (deneme >= 10) { GeciciyiSil(yol); throw; } }
                catch (UnauthorizedAccessException) { if (deneme >= 10) { GeciciyiSil(yol); throw; } }
                Thread.Sleep(100);
            }
        }

        static void GeciciyiSil(string yol)
        {
            try { File.Delete(yol + ".tmp"); } catch { }
        }

        // ASCII dışı karakterler \uXXXX olarak yazılır; dosya hangi kodlamayla okunursa okunsun aynı anlaşılır.
        // (JSON'da ASCII dışı karakter yalnızca metin değerlerinde bulunabildiği için sonuç yine geçerli JSON'dur.)
        static string AsciiJson(string json)
        {
            var sb = new StringBuilder(json.Length + 16);
            foreach (char ch in json)
            {
                if (ch > 126) sb.Append("\\u").Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.ToString();
        }

        static void HataYaz(Exception e)
        {
            HataYaz(e.ToString());
        }

        static void HataYaz(string metin)
        {
            try
            {
                lock (kilit)
                {
                    var fi = new FileInfo(HataDosya);
                    if (fi.Exists && fi.Length > 512 * 1024) fi.Delete();
                    File.AppendAllText(HataDosya, DateTime.Now.ToString("s") + "  " + metin + Environment.NewLine, new UTF8Encoding(false));
                }
            }
            catch { }
        }

        static string PowerShellYolu()
        {
            return Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        }

        // ciktiOku: standart çıktı UTF-8 olarak okunmak üzere yönlendirilir. Bu durumda çıktı sürekli okunmalıdır
        // (ör. StandardOutput.ReadToEndAsync); okunmazsa tampon dolar ve süreç beklemede kalır.
        static Process GizliPowerShell(string argumanlar, bool ciktiOku = false)
        {
            var psi = new ProcessStartInfo(PowerShellYolu(), argumanlar);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = Yonetim;
            if (ciktiOku)
            {
                psi.RedirectStandardOutput = true;
                psi.StandardOutputEncoding = new UTF8Encoding(false);
            }
            return Process.Start(psi);
        }

        // -EncodedCommand ile çalıştırılacak betik için tek tırnaklı PowerShell metni. PowerShell'in tek tırnak
        // saydığı tüm işaretler (' ‘ ’ ‚ ‛) ikilenir; böylece yol ya da ad betiğin dışına taşamaz.
        static string PsMetin(string s)
        {
            var sb = new StringBuilder("'");
            foreach (char ch in s)
            {
                sb.Append(ch);
                if (ch == '\'' || ch == (char)0x2018 || ch == (char)0x2019 || ch == (char)0x201A || ch == (char)0x201B) sb.Append(ch);
            }
            return sb.Append('\'').ToString();
        }

        static string KodluKomut(string betik)
        {
            return "-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand " + Convert.ToBase64String(Encoding.Unicode.GetBytes(betik));
        }

        // yol, klasörün içinde mi (klasörün kendisi sayılmaz)?
        static bool AltindaMi(string yol, string klasor)
        {
            try
            {
                var k = Path.GetFullPath(klasor).TrimEnd('\\') + "\\";
                return Path.GetFullPath(yol).StartsWith(k, StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        static bool MutexVar(string ad)
        {
            Mutex m;
            if (Mutex.TryOpenExisting(ad, out m)) { m.Dispose(); return true; }
            return false;
        }

        static bool HostCalisiyor() { return MutexVar(HostMutexAdi); }
        static bool GuncellemeSuruyor() { return MutexVar(GuncellemeMutexAdi); }

        // Yedek geri yükleniyor mu: geri-yukle.ps1 bakım kilidini tutuyor ya da panelin başlattığı geri yükleme (ve ardından
        // yapılacak oyun modu/zorluk kaydı) henüz bitmedi (bkz. GeriYukle).
        static bool BakimSuruyor() { return geriYuklemeSuruyor || MutexVar(BakimMutexAdi); }

        static int SahipsizSunucuSayisi()
        {
            int adet = 0;
            foreach (var p in Process.GetProcessesByName("bedrock_server"))
            {
                try { if (string.Equals(p.MainModule.FileName, SunucuExe, StringComparison.OrdinalIgnoreCase)) adet++; }
                catch { }
                finally { p.Dispose(); }
            }
            return adet;
        }

        // Bu kurulumun çalışan playitd süreçlerinin numaraları (tam yolu PlayitExe olanlar), küçükten büyüğe.
        static List<int> PlayitSurecleri()
        {
            var l = new List<int>();
            foreach (var p in Process.GetProcessesByName("playitd"))
            {
                try { if (string.Equals(p.MainModule.FileName, PlayitExe, StringComparison.OrdinalIgnoreCase)) l.Add(p.Id); }
                catch { }
                finally { p.Dispose(); }
            }
            l.Sort();
            return l;
        }

        static bool SunucuKapali()
        {
            return !HostCalisiyor() && SahipsizSunucuSayisi() == 0;
        }

        // Yönetim süreci durum.json'u yeniden yazarken dosya çok kısa bir an bulunmayabilir: süreç çalışıyorsa birkaç kez
        // yeniden bakılır.
        static Dictionary<string, object> DurumOku()
        {
            var d = JsonOku(DurumDosya) as Dictionary<string, object>;
            for (int i = 0; i < 3 && d == null && HostCalisiyor(); i++)
            {
                Thread.Sleep(25);
                d = JsonOku(DurumDosya) as Dictionary<string, object>;
            }
            return d;
        }

        static bool SunucuHazir()
        {
            if (!HostCalisiyor()) return false;
            return Str(DurumOku(), "Durum") == "calisiyor";
        }

        static string AyarOku(string anahtar)
        {
            return OzellikDegeri(MetinOku(AyarDosya), anahtar);
        }

        // server.properties biçimindeki metinden bir anahtarın değeri (yorum satırları atlanır).
        static string OzellikDegeri(string m, string anahtar)
        {
            if (m == null) return null;
            foreach (var satir in m.Split('\n'))
            {
                var s = satir.TrimEnd('\r');
                if (s.TrimStart().StartsWith("#")) continue;
                int e = s.IndexOf('=');
                if (e > 0 && s.Substring(0, e).Trim() == anahtar) return s.Substring(e + 1).Trim();
            }
            return null;
        }

        static void AyarYaz(Dictionary<string, string> degerler)
        {
            var m = MetinOkuYazmakIcin(AyarDosya, "server.properties");
            string nl = m.Contains("\r\n") ? "\r\n" : "\n";
            var satirlar = m.Split('\n').Select(x => x.TrimEnd('\r')).ToList();
            if (satirlar.Count > 0 && satirlar[satirlar.Count - 1] == "") satirlar.RemoveAt(satirlar.Count - 1);
            var kalan = new Dictionary<string, string>(degerler);
            for (int i = 0; i < satirlar.Count; i++)
            {
                var s = satirlar[i];
                if (s.TrimStart().StartsWith("#")) continue;
                int e = s.IndexOf('=');
                if (e <= 0) continue;
                var k = s.Substring(0, e).Trim();
                string v;
                if (kalan.TryGetValue(k, out v)) { satirlar[i] = k + "=" + v; kalan.Remove(k); }
            }
            foreach (var kv in kalan) satirlar.Add(kv.Key + "=" + kv.Value);
            MetinYazTekrarla(AyarDosya, string.Join(nl, satirlar) + nl);
        }

        static string KuruluSurum()
        {
            try
            {
                var fi = new FileInfo(SunucuExe);
                if (!fi.Exists) return null;
                var anahtar = fi.LastWriteTimeUtc.Ticks + ":" + fi.Length;
                lock (kilit)
                {
                    if (surumOnbellek != null && surumOnbellek.StartsWith(anahtar + "|")) return surumOnbellek.Substring(anahtar.Length + 1);
                    var s = FileVersionInfo.GetVersionInfo(SunucuExe).FileVersion;
                    surumOnbellek = anahtar + "|" + s;
                    return s;
                }
            }
            catch { return null; }
        }

        static List<string> YerelIPler()
        {
            lock (kilit)
            {
                if ((DateTime.UtcNow - ipOnbellekZamani).TotalSeconds < 15) return ipOnbellek;
            }
            // Telefonların bağlı olduğu ev ağının adresi önce gelsin (ilk adres durum kartında ve QR kodunda kullanılır): önce
            // Wi-Fi, sonra kablolu (açıklamasında sanal/VPN izi olmayan Ethernet), en son diğerleri; her grupta önce 192.168/16,
            // sonra 172.16/12, sonra 10/8, en son diğer adresler. Hiçbir adres elenmez; eşitlerde Windows'un sırası korunur
            // (OrderBy kararlıdır).
            var adaylar = new List<KeyValuePair<int, string>>();
            try
            {
                foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                    var p = ni.GetIPProperties();
                    if (!p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any))) continue;
                    int sinif = BagdastiriciSinifi(ni.NetworkInterfaceType, ni.Description);
                    foreach (var u in p.UnicastAddresses)
                        if (u.Address.AddressFamily == AddressFamily.InterNetwork)
                            adaylar.Add(new KeyValuePair<int, string>(sinif * 4 + AdresSinifi(u.Address), u.Address.ToString()));
                }
            }
            catch { }
            var l = adaylar.OrderBy(k => k.Key).Select(k => k.Value).ToList();
            lock (kilit) { ipOnbellek = l; ipOnbellekZamani = DateTime.UtcNow; }
            return l;
        }

        // Ethernet türündeki bir bağdaştırıcının açıklamasında bunlardan biri geçiyorsa sanal ya da VPN bağdaştırıcısıdır
        // (büyük/küçük harf fark etmez; "tap" yalnızca sözcük başında: "TAP-Windows Adapter", "tap0901").
        static readonly Regex SanalBagdastiriciIzi = new Regex(@"virtual|vpn|\btap|tunnel|hamachi|radmin|hyper-v|virtualbox|vmware",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        // 0: Wi-Fi, 1: kablolu (açıklamasında sanal/VPN izi olmayan Ethernet), 2: diğerleri.
        static int BagdastiriciSinifi(NetworkInterfaceType tur, string aciklama)
        {
            switch (tur)
            {
                case NetworkInterfaceType.Wireless80211: return 0;
                case NetworkInterfaceType.Ethernet:
                case NetworkInterfaceType.GigabitEthernet:
                case NetworkInterfaceType.FastEthernetT:
                case NetworkInterfaceType.FastEthernetFx:
                    return SanalBagdastiriciIzi.IsMatch(aciklama ?? "") ? 2 : 1;
                default: return 2;
            }
        }

        // Aynı gruptaki adreslerin sırası: 0: 192.168/16, 1: 172.16/12, 2: 10/8, 3: diğerleri.
        static int AdresSinifi(IPAddress a)
        {
            var b = a.GetAddressBytes();
            if (b.Length != 4) return 3;
            if (b[0] == 192 && b[1] == 168) return 0;
            if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return 1;
            if (b[0] == 10) return 2;
            return 3;
        }

        static void KomutDosyasiYaz(string komut)
        {
            Directory.CreateDirectory(Komutlar);
            var ad = DateTime.Now.ToString("yyyyMMdd-HHmmss-fff") + "-" + Guid.NewGuid().ToString("N").Substring(0, 6);
            var gecici = Path.Combine(Komutlar, ad + ".tmp");
            File.WriteAllText(gecici, komut, new UTF8Encoding(false));
            File.Move(gecici, Path.Combine(Komutlar, ad + ".cmd.txt"));
        }

        // Oyuna gönderilen metin JSON içinde; ASCII dışı karakterler \uXXXX olarak kaçırılır.
        static string JsonMetin(string s)
        {
            var sb = new StringBuilder();
            foreach (char ch in s)
            {
                if (ch == '"') sb.Append("\\\"");
                else if (ch == '\\') sb.Append("\\\\");
                else if (ch < 32 || ch > 126) sb.Append("\\u").Append(((int)ch).ToString("x4"));
                else sb.Append(ch);
            }
            return sb.ToString();
        }

        // ---------------------------------------------------------------- Durum

        static Dictionary<string, object> DurumBilgisi()
        {
            var s = new Dictionary<string, object>();
            bool host = HostCalisiyor();
            var d = DurumOku();
            string durum;
            if (host)
            {
                string ds = Str(d, "Durum");
                if (ds == "calisiyor") durum = "calisiyor";
                else if (ds == "kapaniyor" || ds == "yedekleniyor") durum = "kapaniyor";
                else durum = "basliyor";
            }
            else durum = SahipsizSunucuSayisi() > 0 ? "sahipsiz" : "kapali";

            s["durum"] = durum;
            s["eskiOturum"] = !host && d != null;
            s["guncellemeSuruyor"] = GuncellemeSuruyor();
            s["ip"] = YerelIPler();
            s["port"] = AyarOku("server-port") ?? "19132";
            s["sunucuAdi"] = AyarOku("server-name");
            s["maxOyuncu"] = AyarOku("max-players");
            s["ayarDunya"] = AyarOku("level-name");
            s["dunya"] = host && Str(d, "Dunya") != null ? Str(d, "Dunya") : AyarOku("level-name");
            s["surum"] = host && Str(d, "Surum") != null ? Str(d, "Surum") : KuruluSurum();
            s["baslangic"] = host ? Str(d, "Baslangic") : null;
            s["hazir"] = host ? Str(d, "Hazir") : null;
            s["simdi"] = DateTime.Now.ToString("s");

            var ya = YonetimAyarlari();
            int? oto = host ? TamSayi(Deger(d, "OtoKapanmaDakika")) : null;
            s["otoKapanmaDakika"] = oto.HasValue ? oto.Value : (int)ya["OtoKapanmaDakika"];
            s["bosBaslangic"] = host ? Str(d, "BosBaslangic") : null;
            s["bakimSuruyor"] = BakimSuruyor();
            s["izinListesi"] = AyarOku("allow-list") == "true";
            s["internet"] = InternetBilgisi(ya, host, d, host ? null : InternetKaydi());

            var oyuncular = new List<object>();
            if (host && d != null)
            {
                var konumlar = KonumlariOku();
                var detay = Dizi(d, "OyuncuDetay");
                if (detay != null)
                {
                    var yoneticiler = YoneticiXuidleri();
                    foreach (var o in detay)
                    {
                        var od = o as Dictionary<string, object>;
                        if (od == null) continue;
                        var r = new Dictionary<string, object>();
                        var ad = Str(od, "Ad") ?? "";
                        var xuid = (Str(od, "Xuid") ?? "").Trim();
                        r["ad"] = ad;
                        r["giris"] = Str(od, "Giris");
                        r["yonetici"] = xuid.Length > 0 && yoneticiler.Contains(xuid);
                        Dictionary<string, object> k;
                        if (konumlar.TryGetValue(ad, out k)) r["konum"] = k;
                        oyuncular.Add(r);
                    }
                }
                else
                {
                    var adlar = Dizi(d, "Oyuncular");
                    if (adlar != null)
                        foreach (var a in adlar)
                        {
                            var r = new Dictionary<string, object>();
                            r["ad"] = Convert.ToString(a, CultureInfo.InvariantCulture);
                            r["yonetici"] = false;
                            oyuncular.Add(r);
                        }
                }
            }
            s["oyuncular"] = oyuncular;
            s["kaynak"] = host ? SurecKaynak(Str(d, "SunucuPid")) : null;
            s["sonKapanis"] = JsonOku(SonKapanisDosya);
            return s;
        }

        // permissions.json'da "operator" yetkisi olan oyuncuların xuid'leri (sunucu op/deop'u buraya kaydeder).
        static HashSet<string> YoneticiXuidleri()
        {
            var h = new HashSet<string>(StringComparer.Ordinal);
            var kok = JsonOku(YetkiDosya);
            var dizi = kok as object[];
            if (dizi == null && kok is Dictionary<string, object>) dizi = new object[] { kok };
            if (dizi == null) return h;
            foreach (var o in dizi)
            {
                var e = o as Dictionary<string, object>;
                var x = (Str(e, "xuid") ?? "").Trim();
                if (x.Length > 0 && string.Equals(Str(e, "permission"), "operator", StringComparison.OrdinalIgnoreCase)) h.Add(x);
            }
            return h;
        }

        static Dictionary<string, Dictionary<string, object>> KonumlariOku()
        {
            var sonuc = new Dictionary<string, Dictionary<string, object>>();
            var k = JsonOku(KonumDosya) as Dictionary<string, object>;
            DateTime zaman;
            if (k == null || !TarihOku(Str(k, "Zaman"), out zaman) || (DateTime.Now - zaman).TotalSeconds > 30) return sonuc;
            var liste = Dizi(k, "Oyuncular");
            if (liste == null) return sonuc;
            foreach (var o in liste)
            {
                var d = o as Dictionary<string, object>;
                var ad = Str(d, "Ad");
                if (ad == null) continue;
                var r = new Dictionary<string, object>();
                r["boyut"] = d.ContainsKey("Boyut") ? d["Boyut"] : 0;
                r["x"] = d.ContainsKey("X") ? d["X"] : null;
                r["y"] = d.ContainsKey("Y") ? d["Y"] : null;
                r["z"] = d.ContainsKey("Z") ? d["Z"] : null;
                r["zaman"] = Str(k, "Zaman");
                sonuc[ad] = r;
            }
            return sonuc;
        }

        static Dictionary<string, object> SurecKaynak(string pidMetni)
        {
            int pid;
            if (!int.TryParse(pidMetni, out pid)) return null;
            try
            {
                using (var p = Process.GetProcessById(pid))
                {
                    double ms = p.TotalProcessorTime.TotalMilliseconds;
                    var simdi = DateTime.UtcNow;
                    var r = new Dictionary<string, object>();
                    lock (kilit)
                    {
                        if (cpuPid == pid && cpuMs >= 0)
                        {
                            double gecen = (simdi - cpuZaman).TotalMilliseconds;
                            if (gecen >= 1000)
                            {
                                cpuYuzde = Math.Max(0, (ms - cpuMs) / gecen / Environment.ProcessorCount * 100.0);
                                cpuMs = ms;
                                cpuZaman = simdi;
                            }
                        }
                        else
                        {
                            cpuPid = pid; cpuMs = ms; cpuZaman = simdi; cpuYuzde = 0;
                        }
                        r["cpu"] = Math.Round(cpuYuzde, 1);
                    }
                    r["ramMB"] = Math.Round(p.WorkingSet64 / 1048576.0);
                    return r;
                }
            }
            catch { return null; }
        }

        // ---------------------------------------------------------------- Oyuncular

        static Dictionary<string, object> OyuncuGecmisi()
        {
            var bagliXuid = new Dictionary<string, string>();
            var bagliAd = new Dictionary<string, string>();
            if (HostCalisiyor())
            {
                var detay = Dizi(DurumOku(), "OyuncuDetay");
                if (detay != null)
                    foreach (var o in detay)
                    {
                        var od = o as Dictionary<string, object>;
                        if (od == null) continue;
                        var x = Str(od, "Xuid");
                        var a = Str(od, "Ad");
                        var g = Str(od, "Giris");
                        if (!string.IsNullOrEmpty(x)) bagliXuid[x] = g;
                        if (a != null) bagliAd[a] = g;
                    }
            }
            var liste = new List<Dictionary<string, object>>();
            var kok = JsonOku(OyuncuDosya);
            var veri = kok as object[];
            if (veri == null && kok is Dictionary<string, object>) veri = new object[] { kok };
            if (veri != null)
                foreach (var o in veri)
                {
                    var k = o as Dictionary<string, object>;
                    if (k == null) continue;
                    string xuid = Str(k, "Xuid"), ad = Str(k, "Ad");
                    var r = new Dictionary<string, object>();
                    r["ad"] = ad;
                    r["ilkGiris"] = Str(k, "IlkGiris");
                    r["sonGiris"] = Str(k, "SonGiris");
                    r["sonCikis"] = Str(k, "SonCikis");
                    double dk;
                    double.TryParse(Str(k, "ToplamDakika") ?? "0", NumberStyles.Float, CultureInfo.InvariantCulture, out dk);
                    int oturum;
                    int.TryParse(Str(k, "OturumSayisi") ?? "0", out oturum);
                    string giris = null;
                    bool bagli = (xuid != null && bagliXuid.TryGetValue(xuid, out giris)) || (ad != null && bagliAd.TryGetValue(ad, out giris));
                    DateTime gt;
                    if (bagli && TarihOku(giris, out gt)) dk += Math.Max(0, (DateTime.Now - gt).TotalMinutes);
                    r["toplamDakika"] = Math.Round(dk, 1);
                    r["oturum"] = oturum;
                    r["bagli"] = bagli;
                    liste.Add(r);
                }
            var sirali = liste.OrderByDescending(x => (bool)x["bagli"]).ThenByDescending(x => (x["sonGiris"] as string) ?? "").Cast<object>().ToList();
            var sonuc = new Dictionary<string, object>();
            sonuc["oyuncular"] = sirali;
            return sonuc;
        }

        // Daha önce bağlanan oyuncular (oyuncular.json), en son gireni önce.
        static List<OyuncuKaydi> GecmisKayitlari()
        {
            var l = new List<OyuncuKaydi>();
            var kok = JsonOku(OyuncuDosya);
            var veri = kok as object[];
            if (veri == null && kok is Dictionary<string, object>) veri = new object[] { kok };
            if (veri == null) return l;
            foreach (var o in veri)
            {
                var k = o as Dictionary<string, object>;
                var ad = (Str(k, "Ad") ?? "").Trim();
                if (ad.Length == 0) continue;
                var kayit = new OyuncuKaydi();
                kayit.Ad = ad;
                kayit.Xuid = (Str(k, "Xuid") ?? "").Trim();
                kayit.SonGiris = Str(k, "SonGiris") ?? "";
                l.Add(kayit);
            }
            return l.OrderByDescending(x => x.SonGiris, StringComparer.Ordinal).ToList();
        }

        // ---------------------------------------------------------------- İzinli oyuncular (allowlist.json)
        // server.properties'te allow-list=true iken yalnızca allowlist.json'daki oyuncular girebilir. Biçim:
        // [ { "ignoresPlayerLimit": false, "name": "<ad>", "xuid": "<rakamlar>" } ] (xuid isteğe bağlı).
        // Sunucu dosyayı kendisi de yeniden yazabilir (xuid'leri doldurur); kayıtlardaki diğer alanlar korunur.

        const string IzinOkunamadi = "allowlist.json okunamadı; dosya bozuk ya da başka bir program tarafından kullanılıyor olabilir.";

        // Okunamazsa (bozuk ya da kilitli) null döner; dosya yoksa ya da boşsa boş liste döner.
        static List<Dictionary<string, object>> IzinListesiOku()
        {
            var liste = new List<Dictionary<string, object>>();
            if (!File.Exists(IzinDosya)) return liste;
            var m = MetinOku(IzinDosya);
            if (m == null) return File.Exists(IzinDosya) ? null : liste;
            if (string.IsNullOrWhiteSpace(m)) return liste;
            object kok;
            try
            {
                var s = new JavaScriptSerializer();
                s.MaxJsonLength = int.MaxValue;
                kok = s.DeserializeObject(m);
            }
            catch { return null; }
            var dizi = kok as object[];
            if (dizi == null)
            {
                var tek = kok as Dictionary<string, object>;
                if (tek == null) return null;
                dizi = new object[] { tek };
            }
            foreach (var o in dizi)
            {
                var e = o as Dictionary<string, object>;
                if (e != null) liste.Add(e);
            }
            return liste;
        }

        // Atomik yazar; UTF-8 (BOM'suz).
        static void IzinListesiYaz(List<Dictionary<string, object>> liste)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            MetinYazTekrarla(IzinDosya, s.Serialize(liste));
        }

        static string IzinAdi(Dictionary<string, object> e) { return (Str(e, "name") ?? "").Trim(); }
        static string IzinXuid(Dictionary<string, object> e) { return (Str(e, "xuid") ?? "").Trim(); }

        static Dictionary<string, object> IzinKaydi(string ad, string xuid)
        {
            var e = new Dictionary<string, object>();
            e["ignoresPlayerLimit"] = false;
            e["name"] = ad;
            if (xuid.Length > 0) e["xuid"] = xuid;
            return e;
        }

        // Aynı ad (büyük/küçük harf gözetmeden) ya da aynı xuid listede var mı?
        static bool ListedeMi(List<Dictionary<string, object>> liste, string ad, string xuid)
        {
            return liste.Any(e => string.Equals(IzinAdi(e), ad, StringComparison.OrdinalIgnoreCase) || (xuid.Length > 0 && IzinXuid(e) == xuid));
        }

        // İki kayıt aynı oyuncu mu: ikisinde de xuid varsa xuid'e, yoksa ada (büyük/küçük harf gözetmeden) bakılır.
        static bool AyniOyuncu(string ad1, string xuid1, string ad2, string xuid2)
        {
            if (xuid1.Length > 0 && xuid2.Length > 0) return xuid1 == xuid2;
            return string.Equals(ad1, ad2, StringComparison.OrdinalIgnoreCase);
        }

        static Dictionary<string, object> AdXuid(string ad, string xuid)
        {
            var r = new Dictionary<string, object>();
            r["ad"] = ad;
            r["xuid"] = string.IsNullOrEmpty(xuid) ? null : xuid;
            return r;
        }

        static Dictionary<string, object> IzinBilgisi()
        {
            var r = new Dictionary<string, object>();
            r["acik"] = AyarOku("allow-list") == "true";
            var liste = IzinListesiOku();
            if (liste == null)
            {
                r["hata"] = IzinOkunamadi;
                liste = new List<Dictionary<string, object>>();
            }
            r["liste"] = liste.Where(e => IzinAdi(e).Length > 0)
                .OrderBy(e => IzinAdi(e), StringComparer.CurrentCultureIgnoreCase)
                .Select(e => (object)AdXuid(IzinAdi(e), IzinXuid(e))).ToList();
            r["bilinenler"] = GecmisKayitlari()
                .Where(k => !liste.Any(e => AyniOyuncu(k.Ad, k.Xuid, IzinAdi(e), IzinXuid(e))))
                .Select(k => (object)AdXuid(k.Ad, k.Xuid)).ToList();
            return r;
        }

        static Dictionary<string, object> IzinEkle(string ad)
        {
            ad = (ad ?? "").Trim();
            if (ad.Length == 0 || ad.Length > 32) return Sonuc(false, "Oyuncu adı 1 ile 32 karakter arasında olmalı.");
            lock (islemKilidi)
            {
                // Ad yalnızca harf, rakam ve kelimeler arasında tek boşluk içerebilir. Sunucuya daha önce bağlanmış bir
                // oyuncunun adı (sunucunun bildirdiği biçimiyle) bu kurala uymasa da kabul edilir.
                var kayit = GecmisKayitlari().FirstOrDefault(k => string.Equals(k.Ad, ad, StringComparison.OrdinalIgnoreCase));
                if (!OyuncuAdiDeseni.IsMatch(ad) && (kayit == null || !KomutAdiGecerli(kayit.Ad)))
                    return Sonuc(false, "Geçersiz oyuncu adı: yalnızca harf, rakam ve kelimeler arasında tek boşluk kullanılabilir.");
                string xuid = "";
                if (kayit != null) { ad = kayit.Ad; xuid = kayit.Xuid; }
                var liste = IzinListesiOku();
                if (liste == null) return Sonuc(false, IzinOkunamadi);
                if (ListedeMi(liste, ad, xuid)) return Sonuc(true, ad + " zaten listede.");
                liste.Add(IzinKaydi(ad, xuid));
                IzinListesiYaz(liste);
                if (HostCalisiyor()) KomutDosyasiYaz("allowlist reload");
                return Sonuc(true, ad + " izin listesine eklendi.");
            }
        }

        static Dictionary<string, object> IzinSil(string ad)
        {
            ad = (ad ?? "").Trim();
            if (ad.Length == 0) return Sonuc(false, "Oyuncu adı boş.");
            lock (islemKilidi)
            {
                var liste = IzinListesiOku();
                if (liste == null) return Sonuc(false, IzinOkunamadi);
                var bulunan = liste.FirstOrDefault(e => string.Equals(IzinAdi(e), ad, StringComparison.OrdinalIgnoreCase));
                if (bulunan == null) return Sonuc(true, ad + " zaten listede değil.");
                ad = IzinAdi(bulunan);
                liste.RemoveAll(e => string.Equals(IzinAdi(e), ad, StringComparison.OrdinalIgnoreCase));
                IzinListesiYaz(liste);
                if (HostCalisiyor()) KomutDosyasiYaz("allowlist reload");
                var mesaj = ad + " izin listesinden çıkarıldı.";
                if (liste.Count == 0 && AyarOku("allow-list") == "true") mesaj += " Liste boş; şu an kimse yeni giriş yapamaz.";
                return Sonuc(true, mesaj);
            }
        }

        // Açarken önce şu an bağlı olan oyuncular listeye eklenir (dışarıda kalmasınlar diye).
        // Sunucu çalışıyorsa ayar hemen de uygulanır (allowlist on/off yalnızca çalışma süresince geçerlidir;
        // kalıcı ayar server.properties'teki allow-list'tir).
        static Dictionary<string, object> IzinListesiAc(Dictionary<string, object> g)
        {
            bool? acik = Mantiksal(Deger(g, "acik"));
            if (!acik.HasValue) return Sonuc(false, "Geçersiz istek.");
            lock (islemKilidi)
            {
                if (GuncellemeSuruyor()) return Sonuc(false, "Güncelleme sürerken izin listesi açılıp kapatılamaz.");
                if (BakimSuruyor()) return Sonuc(false, "Yedek geri yüklenirken izin listesi açılıp kapatılamaz.");
                bool host = HostCalisiyor();
                var degis = new Dictionary<string, string>();
                if (!acik.Value)
                {
                    // Ayar dosyası okunamıyorsa (OkunamadiHatasi) liste kapatılmaz: internetten katılım açık olabilir.
                    if ((bool)YonetimAyarlariYazmakIcin()["InternetAcik"]) return Sonuc(false, "İnternetten katılım açıkken izin listesi kapatılamaz.");
                    if (AyarOku("allow-list") != "false") { degis["allow-list"] = "false"; AyarYaz(degis); }
                    if (host) KomutDosyasiYaz("allowlist off");
                    return Sonuc(true, "İzin listesi kapatıldı; ağdaki herkes girebilir.");
                }
                var liste = IzinListesiOku();
                if (liste == null) return Sonuc(false, IzinOkunamadi);
                var eklenen = new List<string>();
                var detay = host ? Dizi(DurumOku(), "OyuncuDetay") : null;
                if (detay != null)
                    foreach (var o in detay)
                    {
                        var od = o as Dictionary<string, object>;
                        var ad = (Str(od, "Ad") ?? "").Trim();
                        var xuid = (Str(od, "Xuid") ?? "").Trim();
                        if (!KomutAdiGecerli(ad) || ListedeMi(liste, ad, xuid)) continue;
                        liste.Add(IzinKaydi(ad, xuid));
                        eklenen.Add(ad);
                    }
                if (liste.Count == 0) return Sonuc(false, "Önce listeye en az bir oyuncu ekleyin; yoksa kimse giremez.");
                if (eklenen.Count > 0) IzinListesiYaz(liste);
                if (AyarOku("allow-list") != "true") { degis["allow-list"] = "true"; AyarYaz(degis); }
                if (host) KomutDosyasiYaz(eklenen.Count > 0 ? "allowlist reload\nallowlist on" : "allowlist on");
                var mesaj = "İzin listesi açıldı; artık yalnızca listedeki oyuncular girebilir.";
                if (eklenen.Count > 0) mesaj += " Şu an bağlı oldukları için listeye eklenenler: " + string.Join(", ", eklenen) + ".";
                return Sonuc(true, mesaj);
            }
        }

        // ---------------------------------------------------------------- Konsol

        static string AktifLogYolu()
        {
            if (HostCalisiyor())
            {
                var l = Str(DurumOku(), "Log");
                if (l != null && File.Exists(l)) return l;
            }
            try
            {
                var son = new DirectoryInfo(Loglar).GetFiles("sunucu_*.log").OrderByDescending(f => f.Name).FirstOrDefault();
                return son == null ? null : son.FullName;
            }
            catch { return null; }
        }

        static Dictionary<string, object> LogParcasi(string istenenDosya, string konumMetni)
        {
            var r = new Dictionary<string, object>();
            var yol = AktifLogYolu();
            if (yol == null || !File.Exists(yol))
            {
                r["dosya"] = null; r["konum"] = 0; r["satirlar"] = new string[0]; r["bastan"] = true;
                return r;
            }
            string ad = Path.GetFileName(yol);
            long konum;
            if (!long.TryParse(konumMetni, out konum)) konum = -1;
            using (var fs = new FileStream(yol, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            {
                long uzunluk = fs.Length;
                bool bastan = istenenDosya != ad || konum < 0 || konum > uzunluk;
                long bas = bastan ? Math.Max(0, uzunluk - 96 * 1024) : konum;
                fs.Position = bas;
                int okunacak = (int)Math.Min(uzunluk - bas, 1024 * 1024);
                var buf = new byte[okunacak];
                int n = 0;
                while (n < okunacak)
                {
                    int k = fs.Read(buf, n, okunacak - n);
                    if (k <= 0) break;
                    n += k;
                }
                int sonSatir = n > 0 ? Array.LastIndexOf(buf, (byte)10, n - 1) : -1;
                int baslangic = 0;
                if (bastan && bas > 0 && n > 0)
                {
                    int ilk = Array.IndexOf(buf, (byte)10, 0, n);
                    baslangic = ilk >= 0 ? ilk + 1 : n;
                }
                var satirlar = new List<string>();
                if (sonSatir >= baslangic)
                {
                    var metin = Encoding.UTF8.GetString(buf, baslangic, sonSatir - baslangic + 1);
                    foreach (var s in metin.Split('\n'))
                    {
                        var t = s.TrimEnd('\r');
                        if (t.Length > 0) satirlar.Add(t);
                    }
                }
                if (bastan && satirlar.Count > 400) satirlar = satirlar.GetRange(satirlar.Count - 400, 400);
                r["dosya"] = ad;
                r["konum"] = sonSatir >= 0 ? bas + sonSatir + 1 : bas;
                r["satirlar"] = satirlar;
                r["bastan"] = bastan;
            }
            return r;
        }

        // ---------------------------------------------------------------- Eylemler

        static Dictionary<string, object> Baslat()
        {
            lock (islemKilidi)
            {
                if (HostCalisiyor()) return Sonuc(true, "Sunucu zaten çalışıyor.");
                if (SahipsizSunucuSayisi() > 0)
                    return Sonuc(false, "Yönetim süreci olmadan çalışan bir sunucu var. Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın.");
                if (GuncellemeSuruyor()) return Sonuc(false, "Güncelleme sürüyor; bitince başlatabilirsiniz.");
                if (BakimSuruyor()) return Sonuc(false, "Yedek geri yükleniyor; bitince başlatabilirsiniz.");
                using (GizliPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + HostBetik + "\"")) { }
                var bitis = DateTime.UtcNow.AddSeconds(20);
                while (DateTime.UtcNow < bitis)
                {
                    if (HostCalisiyor()) return Sonuc(true, "Sunucu başlatılıyor; birkaç saniye içinde hazır olur.");
                    Thread.Sleep(200);
                }
                var hata = MetinOku(HostHataDosya);
                return Sonuc(false, "Sunucu başlatılamadı. Ayrıntılar konsolda." + (string.IsNullOrWhiteSpace(hata) ? "" : " " + hata.Trim()));
            }
        }

        static Dictionary<string, object> Kapat()
        {
            lock (islemKilidi)
            {
                if (HostCalisiyor())
                {
                    KomutDosyasiYaz("__KAPAT__");
                    return Sonuc(true, "Kapatma isteği gönderildi. Bağlı oyuncu varsa 30 saniye önceden uyarılır; sonra dünya kaydedilir ve yedek alınır.");
                }
                if (SahipsizSunucuSayisi() > 0)
                    return Sonuc(false, "Sunucu yönetim süreci olmadan çalışıyor; panelden düzgün kapatılamıyor. Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın.");
                bool durumVardi = File.Exists(DurumDosya);
                bool playitVardi = PlayitSurecleri().Count > 0;
                if (durumVardi || playitVardi)
                {
                    // Önceki oturum düzgün kapanmamış: güç ayarlarını eski haline döndür, kalan playit aracını kapat.
                    EskiOturumuTemizle(false);
                    if (HostCalisiyor()) return Sonuc(false, "Sunucu bu arada başlatıldı; kapatmak için yeniden deneyin.");
                    if (durumVardi && File.Exists(DurumDosya))
                        return Sonuc(false, "Güç ayarları geri yüklenemedi. Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın.");
                    if (playitVardi && PlayitSurecleri().Count > 0)
                        return Sonuc(false, "Arka planda kalan playit aracı (internetten katılım) kapatılamadı. Masaüstündeki \"Sunucuyu Kapat\" kısayolunu çalıştırın.");
                    var mesaj = durumVardi ? "Önceki oturumdan kalan güç ayarları eski haline döndürüldü." : null;
                    if (playitVardi) mesaj = Birlestir(mesaj, "Arka planda kalan playit aracı (internetten katılım) kapatıldı.");
                    return Sonuc(true, mesaj);
                }
                return Sonuc(true, "Sunucu zaten kapalı.");
            }
        }

        // ---- Önceki oturumdan kalanlar. Sunucu yönetim süreci beklenmedik biçimde kapandıysa (ör. Windows sunucu açıkken
        // kapandı) durum.json kalır, güç ayarları (Yüksek performans planı, kapak ayarı) geri alınmamış olur ve playit aracı
        // açık kalmış olabilir.

        static string sonTemizlikDamgasi;   // otomatik temizliğin son denendiği durum (aynı durum için yalnızca bir kez denenir)

        // Yönetim süreci ve sunucu çalışmıyorken bu kurulumun arkada kalan playit aracını durdurur; durum.json okunabiliyorsa
        // güç ayarlarını eski haline döndürür ve dosyayı siler. Gizli bir PowerShell'le ortak.ps1/internet.ps1 yardımcılarını
        // kullanır (en çok 30 saniye beklenir); her adımdan önce yönetim sürecinin o arada başlamadığına bakılır, başladıysa
        // hiçbir şeye dokunulmaz. otomatik: panelin kendiliğinden yaptığı temizlik; kullanıcı o arada başka bir güç planı
        // seçtiyse (etkin plan artık Yüksek performans değilse) plan değiştirilmez.
        static void EskiOturumuTemizle(bool otomatik)
        {
            var komut = ". " + PsMetin(OrtakBetik) + "\n"
                + "try { . " + PsMetin(InternetBetik) + " } catch { }\n"
                + "if ((Host-Calisiyor) -or @(Sunucu-Surecleri).Count -gt 0) { exit 0 }\n"
                + "if (@(Playit-Surecleri).Count -gt 0) {\n"
                + "  if (Get-Command -Name 'Playit-Artiklari-Durdur' -CommandType Function -ErrorAction SilentlyContinue) { [void](Playit-Artiklari-Durdur 5000) }\n"
                + "  else { Playit-Surecleri | Stop-Process -Force -ErrorAction SilentlyContinue }\n"
                + "}\n"
                + "$d = Durum-Oku\n"
                + "if ($d -and -not (Host-Calisiyor)) {\n"
                + (otomatik
                    ? "  $plan = $null\n"
                      + "  try { Guc-Hazirla; $plan = [McSunucu.Guc]::AktifPlan() } catch { }\n"
                      + "  if ($plan -ne $PlanYuksekPerformans) { try { $d.OncekiPlan = $null } catch { } }\n"
                    : "")
                + "  Guc-GeriYukle $d | Out-Null\n"
                + "  if (-not (Host-Calisiyor)) { Remove-Item -LiteralPath $DurumDosya -Force }\n"
                + "}\n";
            using (var p = GizliPowerShell(KodluKomut(komut)))
                if (!p.WaitForExit(30000)) HataYaz("Önceki oturumdan kalanlar 30 saniyede temizlenemedi.");
        }

        // Panel açılınca ve 15 saniyede bir (Bekci): yönetim süreci ve sunucu çalışmıyorken okunabilir bir durum.json ya da bu
        // kurulumun playit aracı kaldıysa EskiOturumuTemizle(true). Kullanıcı işlemlerini bekletmez (işlem kilidi o an
        // tutuluyorsa sonraki tura kalır) ve aynı durum için bir kez dener; olmazsa paneldeki uyarı ve "Sunucuyu Kapat"
        // kısayolu kalır.
        static void EskiOturumuOtomatikTemizle()
        {
            if (!Monitor.TryEnter(islemKilidi)) return;
            try
            {
                if (HostCalisiyor()) { sonTemizlikDamgasi = null; return; }
                bool durum = File.Exists(DurumDosya) && DurumOku() != null;
                var playit = PlayitSurecleri();
                if (!durum && playit.Count == 0) { sonTemizlikDamgasi = null; return; }
                if (SahipsizSunucuSayisi() > 0) return;
                var damga = DosyaDamgasi(DurumDosya) + "|" + string.Join(",", playit);
                if (damga == sonTemizlikDamgasi) return;
                sonTemizlikDamgasi = damga;
                EskiOturumuTemizle(true);
                if (HostCalisiyor()) return;
                var kalan = new List<string>();
                if (durum && File.Exists(DurumDosya)) kalan.Add("güç ayarları geri yüklenemedi");
                if (playit.Count > 0 && PlayitSurecleri().Count > 0) kalan.Add("playit aracı kapatılamadı");
                HataYaz(kalan.Count == 0
                    ? "Önceki oturumdan kalanlar temizlendi" + (durum ? " (güç ayarları eski haline döndürüldü)" : "") + (playit.Count > 0 ? " (playit aracı kapatıldı)" : "") + "."
                    : "Önceki oturumdan kalanlar temizlenemedi: " + string.Join(", ", kalan) + ".");
            }
            finally { Monitor.Exit(islemKilidi); }
        }

        // Konsoldan izin listesini açıp kapatma (allowlist on/off; eski adı whitelist, execute ... run ile de) panelin kendi
        // yolundan yapılır: ayar server.properties'e de yazılır ve internetten katılım açıkken liste kapatılamaz.
        static readonly Regex IzinListesiKomutu = new Regex(@"^(?:execute\b.*?\brun\s+)?(?:allowlist|whitelist)\s+(on|off)\b", RegexOptions.CultureInvariant);

        static Dictionary<string, object> KomutCalistir(string komut)
        {
            komut = (komut ?? "").Trim();
            if (komut.StartsWith("/")) komut = komut.Substring(1).Trim();
            if (komut.Length == 0) return Sonuc(false, "Komut boş.");
            if (komut.Length > 400 || komut.IndexOfAny(new[] { '\r', '\n' }) >= 0) return Sonuc(false, "Komut tek satır ve en fazla 400 karakter olmalı.");
            if (komut.StartsWith("__")) return Sonuc(false, "Bu komut kullanılamaz.");
            var kucuk = komut.ToLowerInvariant();
            if (kucuk == "stop" || kucuk == "kapat") return Kapat();
            var izin = IzinListesiKomutu.Match(kucuk);
            if (izin.Success)
            {
                var g = new Dictionary<string, object>();
                g["acik"] = izin.Groups[1].Value == "on";
                return IzinListesiAc(g);
            }
            if (!HostCalisiyor()) return Sonuc(false, "Sunucu çalışmıyor.");
            KomutDosyasiYaz(komut);
            return Sonuc(true, "Komut gönderildi.");
        }

        static Dictionary<string, object> MesajGonder(string metin)
        {
            metin = (metin ?? "").Trim();
            if (metin.Length == 0) return Sonuc(false, "Mesaj boş.");
            if (metin.Length > 250) return Sonuc(false, "Mesaj en fazla 250 karakter olabilir.");
            if (metin.IndexOfAny(new[] { '\r', '\n' }) >= 0) return Sonuc(false, "Mesaj tek satır olmalı.");
            if (!SunucuHazir()) return Sonuc(false, "Sunucu çalışmıyor.");
            var bagli = Dizi(DurumOku(), "OyuncuDetay");
            if (bagli == null || bagli.Length == 0) return Sonuc(false, "Şu an bağlı oyuncu yok; mesaj gönderilmedi.");
            KomutDosyasiYaz("tellraw @a {\"rawtext\":[{\"text\":\"" + JsonMetin("\u00a7e[Sunucu]\u00a7f " + metin) + "\"}]}");
            return Sonuc(true, "Mesaj tüm oyunculara gönderildi.");
        }

        static Dictionary<string, object> OyuncuAt(string ad)
        {
            if (string.IsNullOrWhiteSpace(ad) || ad.IndexOfAny(new[] { '"', '\\', '\r', '\n' }) >= 0) return Sonuc(false, "Geçersiz oyuncu adı.");
            if (!SunucuHazir()) return Sonuc(false, "Sunucu çalışmıyor.");
            KomutDosyasiYaz("kick \"" + ad + "\"");
            return Sonuc(true, ad + " sunucudan çıkarıldı. İsterse yeniden girebilir.");
        }

        // Komutlarda tırnak içinde kullanılabilecek ad: boş değil; ", \ ve kontrol karakteri (satır sonu vb.) içermez.
        static bool KomutAdiGecerli(string ad)
        {
            return !string.IsNullOrWhiteSpace(ad) && ad.IndexOfAny(new[] { '"', '\\' }) < 0 && !ad.Any(char.IsControl);
        }

        // Bağlı oyuncuyu yönetici (operatör) yapar ya da yöneticilikten çıkarır. Sunucu bunu permissions.json'a kaydeder.
        static Dictionary<string, object> YoneticiYap(Dictionary<string, object> g)
        {
            var ad = (Str(g, "ad") ?? "").Trim();
            bool? yonetici = Mantiksal(Deger(g, "yonetici"));
            if (!KomutAdiGecerli(ad)) return Sonuc(false, "Geçersiz oyuncu adı.");
            if (!yonetici.HasValue) return Sonuc(false, "Geçersiz istek.");
            if (!SunucuHazir()) return Sonuc(false, "Sunucu çalışmıyor.");
            string bagliAd = null;
            var detay = Dizi(DurumOku(), "OyuncuDetay");
            if (detay != null)
                foreach (var o in detay)
                {
                    var a = Str(o as Dictionary<string, object>, "Ad");
                    if (a != null && string.Equals(a, ad, StringComparison.OrdinalIgnoreCase)) { bagliAd = a; break; }
                }
            if (bagliAd == null) return Sonuc(false, ad + " şu an sunucuda değil. Yetki yalnızca bağlı oyunculara verilebilir ya da alınabilir.");
            if (!KomutAdiGecerli(bagliAd)) return Sonuc(false, "Geçersiz oyuncu adı.");
            KomutDosyasiYaz((yonetici.Value ? "op \"" : "deop \"") + bagliAd + "\"");
            if (!yonetici.Value) return Sonuc(true, bagliAd + " artık yönetici değil.");
            if (AyarOku("allow-cheats") == "true") return Sonuc(true, bagliAd + " artık yönetici; oyunun içinden komut kullanabilir.");
            return Sonuc(true, bagliAd + " artık yönetici. Oyunun içinden komut yazabilmesi için Sunucu ayarlarında 'Oyun içinden komut kullanılabilsin'i açıp sunucuyu yeniden başlatın.");
        }

        static Dictionary<string, object> KonumIste()
        {
            lock (kilit)
            {
                if ((DateTime.UtcNow - sonKonumIstegi).TotalSeconds < 2.5) return Sonuc(true, "");
                sonKonumIstegi = DateTime.UtcNow;
            }
            if (!SunucuHazir()) return Sonuc(false, "Sunucu çalışmıyor.");
            KomutDosyasiYaz("__KONUM__");
            return Sonuc(true, "");
        }

        // ---------------------------------------------------------------- Dünyalar

        static bool GecerliKlasorAdi(string ad)
        {
            if (string.IsNullOrWhiteSpace(ad) || ad == "." || ad == "..") return false;
            return ad.IndexOfAny(Path.GetInvalidFileNameChars()) < 0;
        }

        static string Turkceden(string s)
        {
            var sb = new StringBuilder(s.Length);
            foreach (char c in s)
            {
                switch (c)
                {
                    case 'ç': sb.Append('c'); break;
                    case 'Ç': sb.Append('C'); break;
                    case 'ğ': sb.Append('g'); break;
                    case 'Ğ': sb.Append('G'); break;
                    case 'ı': sb.Append('i'); break;
                    case 'İ': sb.Append('I'); break;
                    case 'ö': sb.Append('o'); break;
                    case 'Ö': sb.Append('O'); break;
                    case 'ş': sb.Append('s'); break;
                    case 'Ş': sb.Append('S'); break;
                    case 'ü': sb.Append('u'); break;
                    case 'Ü': sb.Append('U'); break;
                    default: sb.Append(c); break;
                }
            }
            return sb.ToString();
        }

        static Dictionary<string, object> DunyaAyarlari()
        {
            return JsonOku(DunyaAyarDosya) as Dictionary<string, object> ?? new Dictionary<string, object>();
        }

        // Değiştirilip geri yazılacak (ya da uygulanacak) dünya ayarları: dosya var ama okunamıyorsa OkunamadiHatasi; böylece
        // okunamayan dosya yalnızca etkin dünyanın ayarıyla ezilmez (bkz. JsonNesnesiYazmakIcin).
        static Dictionary<string, object> DunyaAyarlariYazmakIcin()
        {
            return JsonNesnesiYazmakIcin(DunyaAyarDosya);
        }

        // Oyun modu ve zorluk server.properties'te tektir; dünya değiştirirken her dünyanın kendi ayarı saklanır.
        static void AktifDunyaAyariniSakla(Dictionary<string, object> a)
        {
            var aktif = AyarOku("level-name");
            if (string.IsNullOrEmpty(aktif)) return;
            var d = new Dictionary<string, object>();
            d["mod"] = AyarOku("gamemode") ?? "survival";
            d["zorluk"] = AyarOku("difficulty") ?? "easy";
            a[aktif] = d;
        }

        static Dictionary<string, object> DunyaListesi()
        {
            var aktif = AyarOku("level-name");
            var ayarlar = DunyaAyarlari();
            var liste = new List<object>();
            bool aktifVar = false;
            if (Directory.Exists(Dunyalar))
            {
                foreach (var dir in new DirectoryInfo(Dunyalar).GetDirectories().OrderBy(x => x.Name))
                {
                    long boyut = 0;
                    DateTime son = dir.LastWriteTime;
                    try
                    {
                        foreach (var f in dir.EnumerateFiles("*", SearchOption.AllDirectories))
                        {
                            boyut += f.Length;
                            if (f.LastWriteTime > son) son = f.LastWriteTime;
                        }
                    }
                    catch { }
                    string gorunen = null;
                    try
                    {
                        var lt = Path.Combine(dir.FullName, "levelname.txt");
                        if (File.Exists(lt)) gorunen = File.ReadAllText(lt, Encoding.UTF8).Trim();
                    }
                    catch { }
                    var r = new Dictionary<string, object>();
                    r["klasor"] = dir.Name;
                    r["ad"] = string.IsNullOrEmpty(gorunen) ? dir.Name : gorunen;
                    r["boyutMB"] = Math.Round(boyut / 1048576.0, 1);
                    r["bayt"] = boyut;
                    r["sonDegisiklik"] = son.ToString("s");
                    bool buAktif = string.Equals(dir.Name, aktif, StringComparison.OrdinalIgnoreCase);
                    if (buAktif) aktifVar = true;
                    r["aktif"] = buAktif;
                    object ayar;
                    if (ayarlar.TryGetValue(dir.Name, out ayar)) r["ayar"] = ayar;
                    liste.Add(r);
                }
            }
            var s = new Dictionary<string, object>();
            s["aktif"] = aktif;
            s["bekleyenYeni"] = aktifVar ? null : aktif;
            s["mod"] = AyarOku("gamemode");
            s["zorluk"] = AyarOku("difficulty");
            s["tohum"] = AyarOku("level-seed");
            s["dunyalar"] = liste;
            s["kapali"] = SunucuKapali() && !GuncellemeSuruyor() && !BakimSuruyor();
            return s;
        }

        static Dictionary<string, object> DunyaSec(string klasor)
        {
            lock (islemKilidi)
            {
                if (BakimSuruyor()) return Sonuc(false, "Yedek geri yükleniyor; bitince dünya değiştirebilirsiniz.");
                if (!SunucuKapali() || GuncellemeSuruyor()) return Sonuc(false, "Dünya değiştirmek için önce sunucuyu kapatın.");
                // Gelen ad, worlds klasöründeki klasörlerle karşılaştırılır ve klasörün gerçek adı yazılır: Windows'un başka bir
                // klasöre çözdüğü adlar ("...", ". .", "Dunya1." gibi) seçilemez.
                DirectoryInfo bulunan = null;
                if (GecerliKlasorAdi(klasor) && Directory.Exists(Dunyalar))
                {
                    var klasorler = new DirectoryInfo(Dunyalar).GetDirectories();
                    bulunan = klasorler.FirstOrDefault(x => x.Name == klasor)
                        ?? klasorler.FirstOrDefault(x => string.Equals(x.Name, klasor, StringComparison.OrdinalIgnoreCase));
                }
                if (bulunan == null) return Sonuc(false, "Dünya bulunamadı.");
                klasor = bulunan.Name;
                // Sondaki nokta ve boşluğu Windows yok sayar: böyle adlı bir klasör sunucuda başka bir klasör olarak açılırdı.
                if (klasor.EndsWith(".") || klasor.EndsWith(" ")) return Sonuc(false, "Bu dünyanın klasör adı nokta ya da boşlukla bittiği için seçilemez.");
                var a = DunyaAyarlariYazmakIcin();
                AktifDunyaAyariniSakla(a);
                var degis = new Dictionary<string, string>();
                degis["level-name"] = klasor;
                KayitliDunyaAyariniEkle(a, klasor, degis);
                AyarYaz(degis);
                JsonYaz(DunyaAyarDosya, a);
                return Sonuc(true, "\"" + klasor + "\" seçildi. Sunucuyu başlattığınızda bu dünya açılır.");
            }
        }

        // Dünyanın dunya-ayarlari.json'da kayıtlı oyun modu ve zorluğu (geçerliyse) server.properties değişikliklerine eklenir.
        // Kayıt adı önce birebir, bulunamazsa büyük/küçük harf gözetmeden aranır (Windows klasör adları gibi).
        static void KayitliDunyaAyariniEkle(Dictionary<string, object> a, string klasor, Dictionary<string, string> degis)
        {
            var d = Deger(a, klasor) as Dictionary<string, object>;
            if (d == null) return;
            var mod = Str(d, "mod");
            var zorluk = Str(d, "zorluk");
            if (Modlar.Contains(mod)) degis["gamemode"] = mod;
            if (Zorluklar.Contains(zorluk)) degis["difficulty"] = zorluk;
        }

        static Dictionary<string, object> DunyaYeni(Dictionary<string, object> g)
        {
            lock (islemKilidi)
            {
                if (BakimSuruyor()) return Sonuc(false, "Yedek geri yükleniyor; bitince yeni dünya oluşturabilirsiniz.");
                if (!SunucuKapali() || GuncellemeSuruyor()) return Sonuc(false, "Yeni dünya için önce sunucuyu kapatın.");
                var ad = Regex.Replace(Turkceden((Str(g, "ad") ?? "").Trim()), @"\s+", " ");
                if (ad.Length == 0 || ad.Length > 40) return Sonuc(false, "Dünya adı 1 ile 40 karakter arasında olmalı.");
                if (!Regex.IsMatch(ad, @"^[A-Za-z0-9 _\-]+$")) return Sonuc(false, "Dünya adında yalnızca harf, rakam, boşluk, - ve _ kullanın.");
                if (Directory.Exists(Path.Combine(Dunyalar, ad))) return Sonuc(false, "Bu adda bir dünya zaten var; listeden seçebilirsiniz.");
                var tohum = (Str(g, "tohum") ?? "").Trim();
                if (tohum.Length > 40 || tohum.IndexOfAny(new[] { '\r', '\n' }) >= 0) return Sonuc(false, "Tohum en fazla 40 karakter olmalı.");
                var mod = Str(g, "mod") ?? "survival";
                var zorluk = Str(g, "zorluk") ?? "easy";
                if (!Modlar.Contains(mod) || !Zorluklar.Contains(zorluk)) return Sonuc(false, "Geçersiz oyun modu ya da zorluk.");
                var a = DunyaAyarlariYazmakIcin();
                AktifDunyaAyariniSakla(a);
                var degis = new Dictionary<string, string>();
                degis["level-name"] = ad;
                degis["level-seed"] = tohum;
                degis["gamemode"] = mod;
                degis["difficulty"] = zorluk;
                AyarYaz(degis);
                var d = new Dictionary<string, object>();
                d["mod"] = mod;
                d["zorluk"] = zorluk;
                a[ad] = d;
                JsonYaz(DunyaAyarDosya, a);
                return Sonuc(true, "\"" + ad + "\" hazır. Sunucuyu başlattığınızda bu dünya sıfırdan oluşturulur; eski dünyalar silinmez.");
            }
        }

        // ---------------------------------------------------------------- Sunucu ayarları ve oyun kuralları

        static readonly string[] AyarAnahtarlari = {
            "server-name", "gamemode", "difficulty", "force-gamemode", "allow-cheats", "max-players",
            "view-distance", "tick-distance", "player-idle-timeout", "default-player-permission-level"
        };
        static readonly string[] Yetkiler = { "visitor", "member", "operator" };
        static readonly object kuralKilidi = new object();

        static Dictionary<string, object> AyarListesi()
        {
            var d = new Dictionary<string, object>();
            foreach (var k in AyarAnahtarlari) d[k] = AyarOku(k);
            var r = new Dictionary<string, object>();
            r["degerler"] = d;
            r["calisiyor"] = SunucuHazir();
            return r;
        }

        static string SayiAraligi(ref string v, int min, int max, string ad)
        {
            int n;
            if (!int.TryParse(v, NumberStyles.None, CultureInfo.InvariantCulture, out n) || n < min || n > max)
                return ad + " " + min + " ile " + max + " arasında olmalı.";
            v = n.ToString(CultureInfo.InvariantCulture);
            return null;
        }

        // Geçersizse hata metni döner; geçerliyse null döner ve v temizlenmiş değeri taşır.
        static string AyarDogrula(string k, ref string v)
        {
            v = (v ?? "").Trim();
            switch (k)
            {
                case "server-name":
                    v = Regex.Replace(v, @"\s+", " ");
                    if (v.Length == 0 || v.Length > 50) return "Sunucu adı 1 ile 50 karakter arasında olmalı.";
                    if (v.IndexOf(';') >= 0 || v.Any(char.IsControl)) return "Sunucu adında ; kullanılamaz.";
                    return null;
                case "gamemode": return Modlar.Contains(v) ? null : "Geçersiz oyun modu.";
                case "difficulty": return Zorluklar.Contains(v) ? null : "Geçersiz zorluk.";
                case "force-gamemode":
                case "allow-cheats": return v == "true" || v == "false" ? null : "Geçersiz değer.";
                case "default-player-permission-level": return Yetkiler.Contains(v) ? null : "Geçersiz yetki seviyesi.";
                case "max-players": return SayiAraligi(ref v, 1, 30, "En fazla oyuncu");
                case "view-distance": return SayiAraligi(ref v, 5, 32, "Görüş mesafesi");
                case "tick-distance": return SayiAraligi(ref v, 4, 12, "Simülasyon mesafesi");
                case "player-idle-timeout": return SayiAraligi(ref v, 0, 1440, "Boşta kalma süresi");
            }
            return "\"" + k + "\" panelden değiştirilemez.";
        }

        static Dictionary<string, object> AyarKaydet(Dictionary<string, object> g)
        {
            lock (islemKilidi)
            {
                object o = null;
                if (g != null) g.TryGetValue("degerler", out o);
                var gelen = o as Dictionary<string, object>;
                if (gelen == null || gelen.Count == 0) return Sonuc(false, "Değişiklik yok.");
                if (GuncellemeSuruyor()) return Sonuc(false, "Güncelleme sürerken ayar değiştirilemez.");
                if (BakimSuruyor()) return Sonuc(false, "Yedek geri yüklenirken ayar değiştirilemez.");
                var degis = new Dictionary<string, string>();
                foreach (var kv in gelen)
                {
                    string v = kv.Value is bool ? ((bool)kv.Value ? "true" : "false") : Convert.ToString(kv.Value, CultureInfo.InvariantCulture);
                    var hata = AyarDogrula(kv.Key, ref v);
                    if (hata != null) return Sonuc(false, hata);
                    if (AyarOku(kv.Key) != v) degis[kv.Key] = v;
                }
                if (degis.Count == 0) return Sonuc(true, "Ayarlar zaten böyle.");
                // Dünya ayarları önce okunur: okunamazsa (OkunamadiHatasi) hiçbir şey yazılmaz.
                bool dunyaAyari = degis.ContainsKey("gamemode") || degis.ContainsKey("difficulty");
                var a = dunyaAyari ? DunyaAyarlariYazmakIcin() : null;
                AyarYaz(degis);
                if (dunyaAyari)
                {
                    AktifDunyaAyariniSakla(a);
                    JsonYaz(DunyaAyarDosya, a);
                }
                bool calisiyor = SunucuHazir();
                var anlik = new List<string>();
                string z;
                if (calisiyor && degis.TryGetValue("difficulty", out z)) { KomutDosyasiYaz("difficulty " + z); anlik.Add("zorluk"); }
                if (calisiyor && degis.TryGetValue("gamemode", out z)) { KomutDosyasiYaz("defaultgamemode " + z); anlik.Add("yeni oyuncuların oyun modu"); }
                bool yeniden = calisiyor && degis.Keys.Any(k => k != "difficulty" && k != "gamemode");
                var mesaj = "Ayarlar kaydedildi.";
                if (anlik.Count > 0) mesaj += " Hemen uygulandı: " + string.Join(", ", anlik) + ".";
                if (yeniden) mesaj += " Diğer değişiklikler sunucu yeniden başlatılınca geçerli olur.";
                if (!calisiyor) mesaj += " Sunucu açılınca geçerli olur.";
                var r = Sonuc(true, mesaj);
                r["yenidenGerekli"] = yeniden;
                return r;
            }
        }

        // Sunucuya "gamerule" gönderir ve kayıtta çıkan tek satırlık listeyi okur.
        static Dictionary<string, object> OyunKurallari()
        {
            if (!SunucuHazir()) return Sonuc(false, "Sunucu çalışmıyor.");
            lock (kuralKilidi)
            {
                var yol = AktifLogYolu();
                if (yol == null || !File.Exists(yol)) return Sonuc(false, "Sunucu kaydı bulunamadı.");
                long bas = new FileInfo(yol).Length;
                KomutDosyasiYaz("gamerule");
                var bitis = DateTime.UtcNow.AddSeconds(5);
                while (DateTime.UtcNow < bitis)
                {
                    Thread.Sleep(250);
                    var satir = SonrakiSatiriBul(yol, bas, "commandBlockOutput = ");
                    if (satir == null) continue;
                    var k = new Dictionary<string, object>();
                    foreach (Match m in Regex.Matches(satir, @"(\w+) = ([^,\s]+)")) k[m.Groups[1].Value] = m.Groups[2].Value;
                    var r = Sonuc(true, "");
                    r["kurallar"] = k;
                    return r;
                }
                return Sonuc(false, "Oyun kuralları okunamadı; sunucu yanıt vermedi.");
            }
        }

        static string SonrakiSatiriBul(string yol, long bas, string aranan)
        {
            try
            {
                using (var fs = new FileStream(yol, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    if (fs.Length <= bas) return null;
                    fs.Position = bas;
                    var buf = new byte[(int)Math.Min(fs.Length - bas, 256 * 1024)];
                    int n = 0, k;
                    while (n < buf.Length && (k = fs.Read(buf, n, buf.Length - n)) > 0) n += k;
                    var parcalar = Encoding.UTF8.GetString(buf, 0, n).Split('\n');
                    for (int i = 0; i < parcalar.Length - 1; i++)
                        if (parcalar[i].Contains(aranan)) return parcalar[i].TrimEnd('\r');
                }
            }
            catch { }
            return null;
        }

        // ---------------------------------------------------------------- Yönetim ayarları (yonetim-ayarlari.json)
        // Panel yazar, sunucu-host.ps1 okur. Dosya ya da anahtar yoksa veya değer geçersizse varsayılan kullanılır.

        static readonly int[] OtoKapanmaSecenekleri = { 0, 30, 60, 90, 120, 180, 240 };   // dakika; 0 = kapalı
        const int VarsayilanOtoKapanma = 60;
        const string VarsayilanHosgeldin = "Hoş geldin {ad}! Şu an sunucuda {sayi} kişi var.";
        static readonly string[] YonetimAnahtarlari = { "OtoKapanmaDakika", "HosgeldinAcik", "HosgeldinMetni", "InternetAcik", "TelefonErisimi", "PinOzet" };

        // Geçersizse hata metni döner; geçerliyse null döner ve m temizlenmiş metni taşır.
        static string HosgeldinDogrula(ref string m)
        {
            m = (m ?? "").Trim();
            if (m.Length == 0 || m.Length > 200) return "Hoş geldin mesajı 1 ile 200 karakter arasında olmalı.";
            if (m.Any(char.IsControl)) return "Hoş geldin mesajı tek satır olmalı.";
            return null;
        }

        // Bilinen anahtarlar her zaman bulunur (eksik ya da geçersizse varsayılanla); dosyadaki diğer anahtarlar korunur.
        // Dosyayı değiştirenler oku-değiştir-yaz sırasında yonetimAyarKilidi'ni tutar ve YonetimAyarlariYazmakIcin'i kullanır.
        static Dictionary<string, object> YonetimAyarlari()
        {
            return YonetimAyarlariniDuzenle(JsonOku(YonetimAyarDosya) as Dictionary<string, object>);
        }

        // Değiştirilip geri yazılacak ayarlar: dosya var ama okunamıyorsa OkunamadiHatasi (bkz. JsonNesnesiYazmakIcin); böylece
        // okunamayan dosya varsayılanlarla (ör. PIN'siz) ezilmez.
        static Dictionary<string, object> YonetimAyarlariYazmakIcin()
        {
            return YonetimAyarlariniDuzenle(JsonNesnesiYazmakIcin(YonetimAyarDosya));
        }

        static Dictionary<string, object> YonetimAyarlariniDuzenle(Dictionary<string, object> ham)
        {
            var a = new Dictionary<string, object>();
            int? dk = TamSayi(Deger(ham, "OtoKapanmaDakika"));
            a["OtoKapanmaDakika"] = dk.HasValue && OtoKapanmaSecenekleri.Contains(dk.Value) ? dk.Value : VarsayilanOtoKapanma;
            object o = Deger(ham, "HosgeldinAcik");
            a["HosgeldinAcik"] = o is bool ? (bool)o : true;
            var metin = Deger(ham, "HosgeldinMetni") as string;
            a["HosgeldinMetni"] = metin != null && HosgeldinDogrula(ref metin) == null ? metin : VarsayilanHosgeldin;
            o = Deger(ham, "InternetAcik");
            a["InternetAcik"] = o is bool ? (bool)o : false;
            // Telefondan erişim yalnızca geçerli bir PIN özeti varken açık sayılır (PIN'in kendisi hiçbir yerde saklanmaz).
            var pinOzeti = Deger(ham, "PinOzet") as string;
            a["PinOzet"] = pinOzeti != null && Erisim.PinOzetiGecerli(pinOzeti) ? pinOzeti : null;
            o = Deger(ham, "TelefonErisimi");
            a["TelefonErisimi"] = o is bool && (bool)o && a["PinOzet"] != null;
            if (ham != null)
                foreach (var kv in ham)
                    if (!YonetimAnahtarlari.Any(k => string.Equals(k, kv.Key, StringComparison.OrdinalIgnoreCase))) a[kv.Key] = kv.Value;
            return a;
        }

        // Atomik yazar (önce .tmp, sonra değiştirme). ASCII dışı karakterler kaçırılır; PowerShell dosyayı hangi
        // kodlamayla okursa okusun "Hoş geldin" gibi metinler bozulmaz.
        static void YonetimAyarYaz(Dictionary<string, object> a)
        {
            var s = new JavaScriptSerializer();
            s.MaxJsonLength = int.MaxValue;
            MetinYazTekrarla(YonetimAyarDosya, AsciiJson(s.Serialize(a)));
        }

        static Dictionary<string, object> YonetimBilgisi()
        {
            var a = YonetimAyarlari();
            var d = new Dictionary<string, object>();
            d["otoKapanmaDakika"] = a["OtoKapanmaDakika"];
            d["hosgeldinAcik"] = a["HosgeldinAcik"];
            d["hosgeldinMetni"] = a["HosgeldinMetni"];
            d["internetAcik"] = a["InternetAcik"];
            var r = new Dictionary<string, object>();
            r["degerler"] = d;
            return r;
        }

        static Dictionary<string, object> YonetimKaydet(Dictionary<string, object> g)
        {
            lock (islemKilidi)
            lock (yonetimAyarKilidi)
            {
                var gelen = Deger(g, "degerler") as Dictionary<string, object>;
                if (gelen == null || gelen.Count == 0) return Sonuc(false, "Değişiklik yok.");
                var a = YonetimAyarlariYazmakIcin();
                foreach (var kv in gelen)
                {
                    switch (kv.Key)
                    {
                        case "otoKapanmaDakika":
                            {
                                int? dk = TamSayi(kv.Value);
                                if (!dk.HasValue || !OtoKapanmaSecenekleri.Contains(dk.Value)) return Sonuc(false, "Otomatik kapanma süresi geçersiz.");
                                a["OtoKapanmaDakika"] = dk.Value;
                                break;
                            }
                        case "hosgeldinAcik":
                            {
                                bool? acik = Mantiksal(kv.Value);
                                if (!acik.HasValue) return Sonuc(false, "Geçersiz değer.");
                                a["HosgeldinAcik"] = acik.Value;
                                break;
                            }
                        case "hosgeldinMetni":
                            {
                                var metin = kv.Value as string;
                                var hata = metin == null ? "Hoş geldin mesajı 1 ile 200 karakter arasında olmalı." : HosgeldinDogrula(ref metin);
                                if (hata != null) return Sonuc(false, hata);
                                a["HosgeldinMetni"] = metin;
                                break;
                            }
                        case "internetAcik":
                            {
                                // İnternetten katılım kendi bölümünden açılıp kapatılır; aynı değer gelirse yok sayılır.
                                bool? acik = Mantiksal(kv.Value);
                                if (acik.HasValue && acik.Value == (bool)a["InternetAcik"]) break;
                                return Sonuc(false, "İnternetten katılım bu bölümden değiştirilemez.");
                            }
                        default:
                            return Sonuc(false, "\"" + kv.Key + "\" panelden değiştirilemez.");
                    }
                }
                YonetimAyarYaz(a);
                var mesaj = "Kaydedildi.";
                if (HostCalisiyor()) mesaj += " Sunucu birkaç saniye içinde yeni ayarı kullanır.";
                return Sonuc(true, mesaj);
            }
        }

        // ---------------------------------------------------------------- İnternetten katılım (playit.gg)
        // Kurulum yalnızca bu bilgisayardan yapılır: panel internet.ps1'i gizli ve kendisinden bağımsız bir süreç olarak
        // başlatır (-Islem Indir: playit aracını indirip doğrular; Bagla: playit.gg hesabına bağlar; Sifirla: bağlantıyı
        // kaldırır). Betik ilerlemesini kurulum.json'a yazar ve çalışırken Local\MCBedrockSunucuInternet kilidini tutar (aynı
        // anda tek işlem). playit aracını (playitd) yalnızca sunucu yönetim süreci çalıştırır: InternetAcik açıksa sunucu
        // hazır olunca başlatır ve durumunu durum.json'daki Internet kaydına yazar. Panel gizli anahtarı (playit.toml) hiç
        // okumaz; hesap bağlama adresini yalnızca yerel isteklere verir.

        // %LOCALAPPDATA%\MCSunucuPaneli\playit (ortak.ps1'deki $InternetVeri ile aynı kural).
        static string InternetVeriKlasoru()
        {
            string kok = null;
            try { kok = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData); }
            catch { }
            if (string.IsNullOrEmpty(kok)) kok = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (string.IsNullOrEmpty(kok)) kok = Yonetim;
            return Path.Combine(kok, "MCSunucuPaneli", "playit");
        }

        static string PlayitToml { get { return Path.Combine(internetVeri, "playit.toml"); } }      // gizli anahtar: yalnızca varlığına bakılır
        static string InternetDosya { get { return Path.Combine(internetVeri, "internet.json"); } }
        static string KurulumDosya { get { return Path.Combine(internetVeri, "kurulum.json"); } }
        static string IptalIsareti { get { return Path.Combine(internetVeri, "iptal"); } }

        const string InternetMesgul = "Başka bir internet işlemi sürüyor.";
        const string IzinListesiGerekli = "İnternetten katılım için önce 'İzinli oyuncular' listesini açın ve en az bir oyuncu ekleyin.";
        static readonly TimeSpan InternetIlkKayitSiniri = TimeSpan.FromSeconds(10);
        static readonly TimeSpan SifirlamaSiniri = TimeSpan.FromSeconds(30);

        // playitd.exe indirilmiş mi? (Sabitlenmiş sürümün boyutunda olmalı; özeti ve imzası indirilirken denetlenir.)
        static bool AracHazir()
        {
            try
            {
                var f = new FileInfo(PlayitExe);
                return f.Exists && f.Length == Internet.AracBoyutu;
            }
            catch { return false; }
        }

        // Bu bilgisayar bir playit.gg hesabına bağlı mı? Dosyanın içeriği (gizli anahtar) okunmaz.
        static bool HesapVar()
        {
            try { return File.Exists(PlayitToml); }
            catch { return false; }
        }

        static bool InternetIslemiSuruyor()
        {
            try { return MutexVar(InternetMutexAdi); }
            catch (UnauthorizedAccessException) { return true; }   // kilit var ama bu süreç açamıyor
        }

        static Dictionary<string, object> KurulumKaydi() { return JsonOku(KurulumDosya) as Dictionary<string, object>; }
        static Dictionary<string, object> InternetKaydi() { return JsonOku(InternetDosya) as Dictionary<string, object>; }

        // /api/durum "internet" ve GET /api/internet "tunel". Sunucu yönetim süreci çalışıyorsa durum.json'daki Internet
        // kaydından; çalışmıyorsa durum "kapali" (bu kurulumun playit aracı yine de çalışıyorsa "hata") ve internet.json'daki
        // son bilinen adres (internetKaydi yalnızca o zaman okunur).
        static Dictionary<string, object> InternetBilgisi(Dictionary<string, object> ayarlar, bool host, Dictionary<string, object> durum, Dictionary<string, object> internetKaydi)
        {
            var ic = host ? Deger(durum, "Internet") as Dictionary<string, object> : null;
            return Internet.TunelOzeti((bool)ayarlar["InternetAcik"], host, ic, host ? Str(durum, "Durum") : null,
                host ? null : Deger(internetKaydi, "SonAdres") as string, !host && PlayitSurecleri().Count > 0);
        }

        // Önce kilide, sonra dosyaya bakılır; dosya "calisiyor" derken kilit yoksa bir kez daha bakılır (tam o arada yeni
        // bir işlem başlamış olabilir). Böylece süren bir işlem hiçbir zaman "yarıda kaldı" görünmez.
        static Dictionary<string, object> KurulumBilgisi(bool yerel)
        {
            bool suruyor = InternetIslemiSuruyor();
            var k = KurulumKaydi();
            if (!suruyor && Internet.AsamaAdi(k) == "calisiyor") suruyor = InternetIslemiSuruyor();
            return Internet.KurulumOzeti(k, suruyor, yerel);
        }

        // GET /api/internet
        static Dictionary<string, object> InternetDurumu(bool yerel)
        {
            var ya = YonetimAyarlari();
            bool host = HostCalisiyor();
            var ik = InternetKaydi();
            var r = new Dictionary<string, object>();
            r["acik"] = (bool)ya["InternetAcik"];
            r["arac"] = AracHazir();
            r["aracSurumu"] = Internet.AracSurumu;
            r["aracBoyutu"] = Internet.AracBoyutu;
            r["hesap"] = HesapVar();
            r["izinListesi"] = AyarOku("allow-list") == "true";
            r["kurulum"] = KurulumBilgisi(yerel);
            r["tunel"] = InternetBilgisi(ya, host, host ? DurumOku() : null, ik);
            r["agentId"] = Internet.AjanKimligi(ik);
            return r;
        }

        // yonetim-ayarlari.json'daki InternetAcik'i değiştirir (oku-değiştir-yaz; PIN özeti dahil diğer ayarlar korunur).
        static void InternetAyariniYaz(bool acik)
        {
            lock (yonetimAyarKilidi)
            {
                var a = YonetimAyarlariYazmakIcin();
                if ((bool)a["InternetAcik"] == acik) return;
                a["InternetAcik"] = acik;
                YonetimAyarYaz(a);
            }
        }

        // POST /api/internet { acik } (yerel ya da telefon oturumu). Açmak için kurulum tamamlanmış ve izin listesi açık, içinde
        // en az bir oyuncu olmalı (internetten herkes giremesin). Kapatmak her zaman serbesttir. İzin listesini kapatma
        // (IzinListesiAc) da islemKilidi altında InternetAcik'e baktığı için ikisi birbirini bozmaz.
        static Dictionary<string, object> InternetAyarla(Dictionary<string, object> g)
        {
            bool? acik = Mantiksal(Deger(g, "acik"));
            if (!acik.HasValue) return Sonuc(false, "Geçersiz istek.");
            lock (islemKilidi)
            {
                if (!acik.Value)
                {
                    InternetAyariniYaz(false);
                    return Sonuc(true, "Kapatıldı.");
                }
                if (InternetIslemiSuruyor()) return Sonuc(false, InternetMesgul);
                if (!AracHazir() || !HesapVar()) return Sonuc(false, "Önce kurulum adımlarını tamamlayın.");
                if (AyarOku("allow-list") != "true") return Sonuc(false, IzinListesiGerekli);
                var liste = IzinListesiOku();
                if (liste == null) return Sonuc(false, IzinOkunamadi);
                if (!liste.Any(e => IzinAdi(e).Length > 0)) return Sonuc(false, IzinListesiGerekli);
                InternetAyariniYaz(true);
                return Sonuc(true, HostCalisiyor()
                    ? "Açıldı. Adres birkaç saniye içinde burada görünür."
                    : "Açıldı. Sunucu açılınca internetten katılım da başlar.");
            }
        }

        // Kurulum işlemi başlatılabilir mi? Uygunsa null, değilse nedeni.
        static string InternetEngeli()
        {
            if (InternetIslemiSuruyor()) return InternetMesgul;
            if (!File.Exists(InternetBetik)) return "İnternet betiği (internet.ps1) bulunamadı; uygulamayı yeniden kurun.";
            return null;
        }

        // pid'i verilen internet.ps1 sürecinin kurulum.json kaydını bekler: sonunaKadar ise son aşamaya (tamam/hata/iptal),
        // değilse ilk kaydına kadar. Süreç biterse ya da süre dolarsa durur; bu işlemin gördüğü son kaydı (yoksa null) döner.
        static Dictionary<string, object> KurulumKaydiniBekle(Process p, DateTime baslangic, DateTime bitisUtc, bool sonunaKadar)
        {
            int pid = p.Id;
            Dictionary<string, object> son = null;
            while (true)
            {
                var k = KurulumKaydi();
                if (k != null && Internet.BuIslemin(k, pid, baslangic))
                {
                    son = k;
                    if (!sonunaKadar || Internet.AsamaAdi(k) != "calisiyor") return k;
                }
                bool bitti;
                try { bitti = p.HasExited; }
                catch { bitti = true; }
                if (bitti)
                {
                    k = KurulumKaydi();   // çıkmadan hemen önce yazmış olabilir
                    return k != null && Internet.BuIslemin(k, pid, baslangic) ? k : son;
                }
                if (DateTime.UtcNow >= bitisUtc) return son;
                Thread.Sleep(150);
            }
        }

        static Dictionary<string, object> KurulumSonucu(Dictionary<string, object> k, string tamamMesaji, string hataMesaji)
        {
            bool tamam = Internet.AsamaAdi(k) == "tamam";
            return Sonuc(tamam, Internet.SonMesaj(k) ?? (tamam ? tamamMesaji : hataMesaji));
        }

        // internet.ps1'i gizli ve panelden bağımsız başlatır: powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass
        // -WindowStyle Hidden -File "<_yonetim>\internet.ps1" -Islem <islem> (panel kapansa da sürer). Çağıran islemKilidi'ni
        // tutar. Betiğin bu işlem için ilk kaydı yazması (en çok 10 sn) beklenir; böylece hemen ardından gelen durum sorguları
        // önceki işlemin kaydını göstermez. Betik başladıysa null döner: p dolu (çağıran kapatır), ilkKayit bu işlemin ilk
        // gördüğümüz kaydı (yavaş başladıysa null). Başlatılamadıysa sonucu döner (p null).
        static Dictionary<string, object> InternetBetiginiBaslat(string islem, out Process p, out DateTime baslangic, out Dictionary<string, object> ilkKayit)
        {
            p = null;
            ilkKayit = null;
            baslangic = DateTime.Now;
            Process s;
            try
            {
                s = GizliPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + InternetBetik + "\" -Islem " + islem);
            }
            catch (Exception e)
            {
                HataYaz(e);
                return Sonuc(false, "İnternet işlemi başlatılamadı.");
            }
            ilkKayit = KurulumKaydiniBekle(s, baslangic, DateTime.UtcNow.Add(InternetIlkKayitSiniri), false);
            bool bitti;
            try { bitti = s.HasExited; }
            catch { bitti = true; }
            if (ilkKayit == null && bitti)
            {
                var k = KurulumKaydi();   // süre dolarken yazıp çıkmış olabilir
                if (k != null && Internet.BuIslemin(k, s.Id, baslangic)) ilkKayit = k;
            }
            if (ilkKayit != null || !bitti) { p = s; return null; }   // kayıt yazdı ya da yavaş başladı ama sürüyor
            int kod = -1;
            try { kod = s.ExitCode; }
            catch { }
            s.Dispose();
            if (kod == 3) return Sonuc(false, InternetMesgul);   // internet.ps1: kilit başka bir işlemde, hiçbir şey yazılmadı
            return Sonuc(false, "İnternet işlemi başlatılamadı (çıkış kodu " + kod + ").");
        }

        // İndirme ve hesap bağlama arka planda sürer: betik başladıysa başlama mesajı döner (hemen başarıyla bitse de; sonuç,
        // diğer sonuçlar gibi GET /api/internet'teki kurulum kaydından okunur). Hemen hatayla ya da iptalle bittiyse o sonuç döner.
        static Dictionary<string, object> KurulumBaslat(string islem, string baslamaMesaji)
        {
            Process p;
            DateTime baslangic;
            Dictionary<string, object> ilk;
            var hata = InternetBetiginiBaslat(islem, out p, out baslangic, out ilk);
            if (hata != null) return hata;
            p.Dispose();
            var asama = Internet.AsamaAdi(ilk);
            if (asama == "hata" || asama == "iptal") return KurulumSonucu(ilk, null, "İnternet işlemi tamamlanamadı.");
            return Sonuc(true, baslamaMesaji);
        }

        // POST /api/internet/kur (yalnızca yerel): playit aracını indirir ve doğrular; ilerleme GET /api/internet'te.
        static Dictionary<string, object> InternetKur()
        {
            lock (islemKilidi)
            {
                var engel = InternetEngeli();
                if (engel != null) return Sonuc(false, engel);
                return KurulumBaslat("Indir", "İndirme başladı.");
            }
        }

        // POST /api/internet/bagla (yalnızca yerel): hesap bağlama adresi GET /api/internet'te (yalnızca yerel isteklere).
        static Dictionary<string, object> InternetBagla()
        {
            lock (islemKilidi)
            {
                var engel = InternetEngeli();
                if (engel != null) return Sonuc(false, engel);
                if (!AracHazir()) return Sonuc(false, "Önce playit aracını indirin.");
                if (HesapVar()) return Sonuc(false, "Bu bilgisayar zaten bir playit.gg hesabına bağlı. Önce bağlantıyı kaldırın.");
                return KurulumBaslat("Bagla", "Hesap bağlama başladı.");
            }
        }

        // POST /api/internet/iptal (yalnızca yerel): iptal işareti bırakılır; internet.ps1 (indirme ve hesap bağlama) her
        // döngüde bakar, işareti siler ve "iptal" ile biter.
        static Dictionary<string, object> InternetIptal()
        {
            if (!InternetIslemiSuruyor()) return Sonuc(true, "Sürmekte olan bir internet işlemi yok.");
            try
            {
                Directory.CreateDirectory(internetVeri);
                File.WriteAllBytes(IptalIsareti, new byte[0]);
            }
            catch (Exception e)
            {
                HataYaz(e);
                return Sonuc(false, "İptal edilemedi; yeniden deneyin.");
            }
            return Sonuc(true, "İptal ediliyor…");
        }

        // POST /api/internet/sifirla (yalnızca yerel): önce InternetAcik kapatılır, sonra internet.ps1 -Islem Sifirla çalışan
        // playit aracını durdurur ve bağlantı dosyalarını siler. Sonucu en çok 30 sn beklenir (islemKilidi yalnızca betik
        // ilk kaydını yazana kadar tutulur; sonrasında diğer kurulum işlemleri betiğin kilidini görüp reddedilir).
        static Dictionary<string, object> InternetSifirla()
        {
            Process p;
            DateTime baslangic, bitis;
            Dictionary<string, object> ilk;
            lock (islemKilidi)
            {
                var engel = InternetEngeli();
                if (engel != null) return Sonuc(false, engel);
                InternetAyariniYaz(false);
                bitis = DateTime.UtcNow.Add(SifirlamaSiniri);
                var hata = InternetBetiginiBaslat("Sifirla", out p, out baslangic, out ilk);
                if (hata != null) return hata;
            }
            using (p)
            {
                // İlk kayıt zaten sonuçsa hemen döner.
                var k = KurulumKaydiniBekle(p, baslangic, bitis, true);
                var asama = Internet.AsamaAdi(k);
                if (asama != null && asama != "calisiyor") return KurulumSonucu(k, "Bağlantı kaldırıldı.", "Bağlantı kaldırılamadı.");
                bool bitti;
                try { bitti = p.HasExited; }
                catch { bitti = true; }
                if (!bitti) return Sonuc(false, "Bağlantı kaldırma 30 saniyede bitmedi; işlem arka planda sürüyor olabilir.");
                int kod = -1;
                try { kod = p.ExitCode; }
                catch { }
                return Sonuc(false, "Bağlantı kaldırılamadı (çıkış kodu " + kod + ").");
            }
        }

        // POST /api/internet/yeniden-dene (yerel ya da telefon oturumu): sunucu yönetim süreci tünel denemesinin
        // bekleme sürelerini sıfırlayıp hemen yeniden dener (komut sunucuya iletilmez).
        static Dictionary<string, object> InternetYenidenDene()
        {
            lock (islemKilidi)
            {
                if (!HostCalisiyor()) return Sonuc(false, "Sunucu kapalı.");
                KomutDosyasiYaz("__INTERNET_YENIDEN__");
                return Sonuc(true, "Yeniden deneniyor…");
            }
        }

        // ---------------------------------------------------------------- Telefondan erişim
        // Açıkken panel tüm IPv4 adreslerinde dinler; aynı ağdaki telefonlar PIN ile girer (oturum çerezi 30 gün, kullanıldıkça
        // uzar). Bu bilgisayardan (127.0.0.1) gelen istekler PIN istemez. Açmak için güvenlik duvarı kuralları gerekir (yoksa bir
        // kez yönetici izniyle oluşturulur). Açıkken panel kendiliğinden kapanmaz ve Windows açılışında arka planda başlar.

        // GET /api/oturum
        static Dictionary<string, object> OturumBilgisi(Istek i)
        {
            var r = new Dictionary<string, object>();
            r["yerel"] = i.Yerel;
            r["girisGerekli"] = !i.Yerel && !OturumGecerli(i);
            r["telefonErisimi"] = telefonErisimi;
            return r;
        }

        // İstekte geçerli bir oturum çerezi var mı? Telefondan erişim kapalıyken hiçbir oturum geçerli değildir.
        static bool OturumGecerli(Istek i)
        {
            if (!telefonErisimi) return false;
            string cerez;
            if (!i.Basliklar.TryGetValue("Cookie", out cerez)) return false;
            var jeton = Erisim.CerezDegeri(cerez, Erisim.CerezAdi);
            if (!Erisim.JetonBicimiGecerli(jeton)) return false;
            bool yenilendi;
            if (!OturumDogrula(Erisim.JetonOzeti(jeton), out yenilendi)) return false;
            if (yenilendi) i.YenilenenJeton = jeton;
            return true;
        }

        // POST /api/giris { pin }: PIN doğruysa yeni bir oturum açılır ve çerezi gönderilir. Hatalı denemeler sınırlıdır
        // (sınır aşılınca PIN hiç denenmez).
        static Yanit GirisYap(Istek i, Dictionary<string, object> g)
        {
            // Oturumların kapatılma sayacı ayarlardan önce okunur: giriş sürerken PIN değişir ya da erişim kapatılırsa eski
            // PIN'le oturum açılmaz (bkz. OturumAc).
            int nesil;
            lock (oturumKilidi) nesil = oturumNesli;
            var ayarlar = YonetimAyarlari();
            var ozet = ayarlar["PinOzet"] as string;
            if (!telefonErisimi || !(bool)ayarlar["TelefonErisimi"] || ozet == null)
                return JsonYanit(Sonuc(false, "Telefondan erişim kapalı. Sunucu bilgisayarındaki panelden açılabilir."), 403);
            var pin = (Str(g, "pin") ?? "").Trim();
            lock (girisKilidi)
            {
                var simdi = DateTime.UtcNow;
                if (denemeSiniri.Engelli(i.UzakIP, simdi))
                {
                    var y = JsonYanit(Sonuc(false, "Çok fazla hatalı deneme. 10 dakika sonra yeniden deneyin."), 429);
                    y.EkBasliklar.Add("Retry-After: 600");
                    return y;
                }
                if (!Erisim.PinBicimiGecerli(pin) || !Erisim.PinDogrula(pin, ozet))
                {
                    denemeSiniri.HataEkle(i.UzakIP, simdi);
                    return JsonYanit(Sonuc(false, "PIN hatalı."));
                }
                denemeSiniri.Temizle(i.UzakIP);
            }
            var jeton = Erisim.YeniJeton();
            string tarayici;
            i.Basliklar.TryGetValue("User-Agent", out tarayici);
            if (!OturumAc(Erisim.JetonOzeti(jeton), Erisim.CihazOzeti(tarayici), nesil))
            {
                if (!telefonErisimi) return JsonYanit(Sonuc(false, "Telefondan erişim kapalı. Sunucu bilgisayarındaki panelden açılabilir."), 403);
                return JsonYanit(Sonuc(false, "Oturum açılamadı; yeniden deneyin."));
            }
            var yanit = JsonYanit(Sonuc(true, "Giriş yapıldı."));
            yanit.EkBasliklar.Add(Erisim.CerezBasligi(jeton));
            return yanit;
        }

        // GET /api/telefon (yalnızca bu bilgisayardan)
        static Dictionary<string, object> TelefonBilgisi()
        {
            var a = YonetimAyarlari();
            var r = new Dictionary<string, object>();
            r["acik"] = (bool)a["TelefonErisimi"];
            r["pinVar"] = a["PinOzet"] != null;
            r["dinleniyor"] = dinleyici != null && dinleyici.Genel;   // panel şu an ağdan ulaşılabilir mi (yalnızca 127.0.0.1 değil)
            r["adresler"] = TelefonAdresleri();
            r["oturumSayisi"] = OturumSayisi();
            r["kural"] = PanelKurallariVar(false);
            return r;
        }

        static List<string> TelefonAdresleri()
        {
            return YerelIPler().Select(ip => "http://" + ip + ":" + Port).ToList();
        }

        // POST /api/telefon { acik?, pin? } (yalnızca bu bilgisayardan). PIN değişince tüm telefon oturumları kapanır.
        static Dictionary<string, object> TelefonAyarla(Dictionary<string, object> g)
        {
            string pin = null;
            var pinDegeri = Deger(g, "pin");
            if (pinDegeri != null)
            {
                pin = (Convert.ToString(pinDegeri, CultureInfo.InvariantCulture) ?? "").Trim();
                if (!Erisim.PinBicimiGecerli(pin)) return Sonuc(false, "PIN 6 ile 10 arasında rakamdan oluşmalı.");
            }
            bool? acik = null;
            var acikDegeri = Deger(g, "acik");
            if (acikDegeri != null)
            {
                acik = Mantiksal(acikDegeri);
                if (!acik.HasValue) return Sonuc(false, "Geçersiz istek.");
            }
            if (pin == null && !acik.HasValue) return Sonuc(false, "Değişiklik yok.");
            lock (telefonKilidi)
            {
                string onEk = null;
                bool pinKaydedildi = false, oturumlarKaldi = false;
                if (pin != null)
                {
                    var ozet = Erisim.PinOzetle(pin);
                    lock (yonetimAyarKilidi)
                    {
                        var a = YonetimAyarlariYazmakIcin();
                        a["PinOzet"] = ozet;
                        YonetimAyarYaz(a);
                    }
                    pinKaydedildi = true;
                    oturumlarKaldi = !OturumlariKapat();
                    onEk = oturumlarKaldi ? "PIN kaydedildi, ancak eski telefon oturumları kalıcı olarak kapatılamadı (oturumlar.json yazılamadı). " + OturumYazmaUyarisi
                        : telefonErisimi ? "PIN kaydedildi; telefonlarda yeniden giriş yapılması gerekir." : "PIN kaydedildi.";
                }
                Dictionary<string, object> r;
                try { r = !acik.HasValue ? Sonuc(true, onEk) : acik.Value ? TelefonuAc(onEk) : TelefonuKapat(onEk); }
                catch (Exception e)
                {
                    // PIN kaydedildiyse sonraki adımın hatası da bu yanıtla bildirilir (pinKaydedildi ile); yoksa Isle'ye kalır.
                    if (!pinKaydedildi) throw;
                    HataYaz(e);
                    r = Sonuc(false, Birlestir(onEk, e is OkunamadiHatasi ? e.Message : "Beklenmeyen hata: " + e.Message));
                }
                // Arayüz PIN alanlarını buna göre boşaltır: PIN yazıldıysa sonraki adımlar başarısız olsa da true.
                if (pinKaydedildi) r["pinKaydedildi"] = true;
                if (oturumlarKaldi) r["tamam"] = false;
                return r;
            }
        }

        const string OturumYazmaUyarisi = "Panel kaydetmeyi arka planda yeniden deniyor; o zamana kadar panel yeniden başlarsa eski oturumlar geri gelebilir.";

        // Sıra: PIN var mı → güvenlik duvarı kuralları (gerekirse UAC) → kaydet → ağa aç → Windows açılışı kısayolu.
        static Dictionary<string, object> TelefonuAc(string onEk)
        {
            if (YonetimAyarlariYazmakIcin()["PinOzet"] == null) return Sonuc(false, Birlestir(onEk, "Önce bir PIN belirleyin (6-10 rakam)."));
            if (!PanelKurallariVar(true))
            {
                var hata = PanelKurallariniOlustur();
                if (hata != null) return Sonuc(false, Birlestir(onEk, hata));
                if (!PanelKurallariVar(true)) return Sonuc(false, Birlestir(onEk, "Güvenlik duvarı kuralları oluşturulamadı; telefondan erişim açılamadı."));
            }
            TelefonAyariniYaz(true);
            if (!telefonErisimi) return Sonuc(false, Birlestir(onEk, "Önce bir PIN belirleyin (6-10 rakam)."));
            var dinlemeHatasi = dinleyici != null ? dinleyici.Ayarla(true) : null;
            if (dinlemeHatasi != null)
            {
                try { TelefonAyariniYaz(false); }
                catch (Exception e) { HataYaz(e); telefonErisimi = false; }
                return Sonuc(false, Birlestir(onEk, "Panel ağa açılamadı (" + Port + " numaralı bağlantı noktası): " + dinlemeHatasi));
            }
            string kisayolHatasi = null;
            try { BaslangicKisayoluOlustur(); }
            catch (Exception e) { HataYaz(e); kisayolHatasi = e.Message; }
            var mesaj = "Telefondan erişim açıldı.";
            mesaj += kisayolHatasi == null
                ? " Panel artık arka planda açık kalır ve Windows açılınca kendiliğinden başlar."
                : " Panel arka planda açık kalır, ancak Windows açılışı için kısayol oluşturulamadı (" + kisayolHatasi + ").";
            var adresler = TelefonAdresleri();
            if (adresler.Count == 0) mesaj += " Bilgisayarın yerel ağ adresi şu an bulunamadı; Wi-Fi'ye bağlanınca adres burada görünür.";
            else if (adresler.Count == 1) mesaj += " Telefon bu bilgisayarla aynı Wi-Fi ağındayken tarayıcıda şu adresi açın: " + adresler[0];
            else mesaj += " Telefon bu bilgisayarla aynı Wi-Fi ağındayken tarayıcıda şu adreslerden birini açın: " + string.Join(" ya da ", adresler);
            var r = Sonuc(true, Birlestir(onEk, mesaj));
            r["adresler"] = adresler;
            return r;
        }

        // Kaydet → yalnızca 127.0.0.1'de dinle → kısayolu sil → telefon oturumlarını kapat. Ayar kaydedilemese de erişim
        // (bellekte) kapatılır ve diğer adımlar yapılır.
        static Dictionary<string, object> TelefonuKapat(string onEk)
        {
            string kayitHatasi = null;
            try { TelefonAyariniYaz(false); }
            catch (Exception e) { HataYaz(e); kayitHatasi = e.Message; telefonErisimi = false; }
            Interlocked.Exchange(ref sonIstek, DateTime.UtcNow.Ticks);   // kendiliğinden kapanma süresi bundan sonra işler
            var dinlemeHatasi = dinleyici != null ? dinleyici.Ayarla(false) : null;
            string kisayolHatasi = null;
            try { BaslangicKisayoluSil(); }
            catch (Exception e) { HataYaz(e); kisayolHatasi = e.Message; }
            bool oturumlarKapandi = OturumlariKapat();
            var mesaj = "Telefondan erişim kapatıldı; panel artık yalnızca bu bilgisayardan açılır. Telefon oturumları kapatıldı.";
            if (dinlemeHatasi != null) mesaj += " (Panelin bağlantı noktası yeniden açılırken sorun oluştu; panel birkaç saniye içinde yeniden dener.)";
            if (kisayolHatasi != null) mesaj += " (Windows açılış kısayolu silinemedi: " + kisayolHatasi + ")";
            if (!oturumlarKapandi) mesaj += " (Oturumlar oturumlar.json'a kaydedilemedi; panel yeniden deniyor.)";
            if (kayitHatasi != null)
                return Sonuc(false, Birlestir(onEk, "Telefondan erişim şimdilik kapatıldı, ancak ayar kaydedilemedi: " + kayitHatasi
                    + " Panel yeniden başlarsa erişim yeniden açık olabilir."));
            return Sonuc(true, Birlestir(onEk, mesaj));
        }

        // POST /api/telefon/oturumlari-kapat (yalnızca bu bilgisayardan)
        static Dictionary<string, object> TelefonOturumlariniKapat()
        {
            if (!OturumlariKapat())
                return Sonuc(false, "Telefon oturumları kapatıldı, ancak oturumlar.json yazılamadı. " + OturumYazmaUyarisi);
            return Sonuc(true, "Telefon oturumları kapatıldı; telefonlarda yeniden PIN girilmesi gerekir.");
        }

        // TelefonErisimi ayarını kaydeder (PIN yoksa açık kaydedilmez) ve bellekteki değeri günceller. Ayar dosyası okunamazsa
        // ya da yazılamazsa hata fırlatır (bellekteki değer değişmez).
        static void TelefonAyariniYaz(bool acik)
        {
            lock (yonetimAyarKilidi)
            {
                var a = YonetimAyarlariYazmakIcin();
                a["TelefonErisimi"] = acik && a["PinOzet"] != null;
                YonetimAyarYaz(a);
                telefonErisimi = (bool)a["TelefonErisimi"];
            }
        }

        static string Birlestir(string onEk, string mesaj)
        {
            return string.IsNullOrEmpty(onEk) ? mesaj : onEk + " " + mesaj;
        }

        // ---- Telefon oturumları (oturumlar.json). Liste bellekte tutulur; dosya dışarıdan değişirse (ör. silinirse) yeniden
        // okunur. Yazma atomiktir; bir oturumun son kullanım zamanı en fazla saatte bir yazılır.

        static string DosyaDamgasi(string yol)
        {
            try
            {
                var fi = new FileInfo(yol);
                return fi.Exists ? fi.Length + ":" + fi.LastWriteTimeUtc.Ticks : "yok";
            }
            catch { return "?"; }
        }

        static bool oturumKirli;                                    // bellekteki liste oturumlar.json'a yazılamadı (yeniden denenir)
        static DateTime oturumYazmaZamani = DateTime.MinValue;      // son yazma denemesi (UTC)
        static int oturumNesli;                                     // oturumlar her kapatılışta artar (bkz. OturumAc)

        // oturumKilidi içinde çağrılır. Son yazma başarısız olduysa (ör. kapatılan oturumlar kaydedilemedi) dosyadaki eski liste
        // okunmaz: bellekteki liste geçerlidir ve en fazla 10 saniyede bir yeniden yazılmaya çalışılır.
        static List<OturumKaydi> OturumListesi()
        {
            if (oturumKirli && oturumlar != null)
            {
                var simdi = DateTime.UtcNow;
                if (simdi - oturumYazmaZamani >= TimeSpan.FromSeconds(10) || simdi < oturumYazmaZamani) OturumlariYaz();
                return oturumlar;
            }
            var damga = DosyaDamgasi(OturumDosya);
            if (oturumlar != null && damga == oturumDamgasi) return oturumlar;
            var m = MetinOku(OturumDosya);
            if (m == null && damga != "yok")
            {
                // Dosya var ama şu an okunamadı (ör. kısa süreli kilit): bellektekiyle devam edilir, sonra yeniden okunur.
                if (oturumlar == null) oturumlar = new List<OturumKaydi>();
                return oturumlar;
            }
            object kok = null;
            if (!string.IsNullOrWhiteSpace(m))
            {
                try { kok = new JavaScriptSerializer().DeserializeObject(m); } catch { }
            }
            oturumlar = Erisim.OturumlariCoz(kok);
            oturumDamgasi = damga;
            return oturumlar;
        }

        // oturumKilidi içinde çağrılır. Yazılamazsa false döner; bellekteki liste geçerli kalır ve yazma yeniden denenir (bkz.
        // OturumListesi, BekleyenOturumlariYaz).
        static bool OturumlariYaz()
        {
            bool tamam = false;
            try
            {
                MetinYazTekrarla(OturumDosya, new JavaScriptSerializer().Serialize(Erisim.OturumlariHazirla(oturumlar)));
                tamam = true;
            }
            catch (Exception e) { HataYaz(e); }
            oturumKirli = !tamam;
            oturumYazmaZamani = DateTime.UtcNow;
            oturumDamgasi = DosyaDamgasi(OturumDosya);
            return tamam;
        }

        // Bekci: yazılamamış bir oturum listesi varsa (ör. kapatılan oturumlar) yeniden yazmayı dener.
        static void BekleyenOturumlariYaz()
        {
            lock (oturumKilidi)
                if (oturumKirli) OturumListesi();
        }

        static bool OturumDogrula(string ozet, out bool yenilendi)
        {
            lock (oturumKilidi)
            {
                bool degisti;
                var o = Erisim.OturumBul(OturumListesi(), ozet, DateTime.Now, out degisti, out yenilendi);
                if (degisti) OturumlariYaz();
                return o != null;
            }
        }

        // Yeni oturum açar. nesil: girişin başında (ayarlar okunmadan önce) okunan oturumNesli. O arada oturumlar kapatıldıysa
        // (PIN değişti, erişim kapatıldı ya da "Telefon oturumlarını kapat") ya da erişim kapalıysa açılmaz ve false döner.
        static bool OturumAc(string ozet, string cihaz, int nesil)
        {
            lock (oturumKilidi)
            {
                if (nesil != oturumNesli || !telefonErisimi) return false;
                var simdi = DateTime.Now;
                var k = new OturumKaydi();
                k.Ozet = ozet;
                k.Olusturma = simdi;
                k.SonKullanim = simdi;
                k.Cihaz = cihaz;
                Erisim.OturumEkle(OturumListesi(), k, simdi);
                OturumlariYaz();
                return true;
            }
        }

        // Tüm telefon oturumlarını kapatır (bellekte hemen). oturumlar.json yazılamazsa silinmeye çalışılır; o da olmazsa false
        // döner: yazma arka planda yeniden denenir, o zamana kadar panel yeniden başlarsa eski oturumlar geri gelebilir.
        static bool OturumlariKapat()
        {
            lock (oturumKilidi)
            {
                oturumNesli++;
                bool yazilmali = File.Exists(OturumDosya) || (oturumlar != null && oturumlar.Count > 0);
                oturumlar = new List<OturumKaydi>();
                if (yazilmali && !OturumlariYaz())
                {
                    try { File.Delete(OturumDosya); } catch (Exception e) { HataYaz(e); }
                    if (File.Exists(OturumDosya)) return false;
                }
                oturumKirli = false;
                oturumDamgasi = DosyaDamgasi(OturumDosya);
                return true;
            }
        }

        static int OturumSayisi()
        {
            lock (oturumKilidi)
            {
                var liste = OturumListesi();
                if (Erisim.SuresiDolanlariAyikla(liste, DateTime.Now)) OturumlariYaz();
                return liste.Count;
            }
        }

        // ---- Güvenlik duvarı: grup "Minecraft Sunucu Paneli", program bu exe. TCP 19150 yalnızca Özel ağda ve yerel alt
        // ağdan izinli; Etki alanı ve Ortak ağlarda gelen her bağlantı engelli. Kurulum (kurulum.ps1) da aynı kuralları ekler.

        const string GuvenlikDuvariGrubu = "Minecraft Sunucu Paneli";

        // Kurallar yerinde mi? Gizli bir PowerShell ile, yönetici izni olmadan okunur (birkaç saniye sürer); sonuç 10 dakika
        // saklanır. taze: saklanan sonuç kullanılmaz.
        static bool PanelKurallariVar(bool taze)
        {
            lock (guvenlikDuvariKilidi)
            {
                if (!taze && DateTime.UtcNow - kuralZamani < TimeSpan.FromMinutes(10)) return kuralVar;
                kuralVar = KurallariDenetle();
                kuralZamani = DateTime.UtcNow;
                return kuralVar;
            }
        }

        // Bu programın gruptaki kurallarını listeler (yönetici izni gerekmez); çıktısı Erisim.KuralCiktisiUygun ile denetlenir.
        static string KuralDenetimBetigi()
        {
            return "try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }\n"
                + "$ProgressPreference = 'SilentlyContinue'\n"
                + "$grup = " + PsMetin(GuvenlikDuvariGrubu) + "\n"
                + "$program = " + PsMetin(PanelExe) + "\n"
                + "try {\n"
                + "  foreach ($k in @(Get-NetFirewallRule -Group $grup -ErrorAction SilentlyContinue)) {\n"
                + "    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)\n"
                + "    if (-not [string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { continue }\n"
                + "    $pf = $k | Get-NetFirewallPortFilter\n"
                + "    $af = $k | Get-NetFirewallAddressFilter\n"
                + "    $s = @([string]$k.Direction, [string]$k.Action, [string]$k.Enabled, [string][int]$k.Profile, [string]$pf.Protocol, (@($pf.LocalPort) -join ','), (@($af.RemoteAddress) -join ','))\n"
                + "    [Console]::Out.WriteLine('KURAL|' + ($s -join '|'))\n"
                + "  }\n"
                + "  [Console]::Out.WriteLine('BITTI')\n"
                + "} catch { [Console]::Out.WriteLine('HATA|' + $_.Exception.Message) }\n";
        }

        static bool KurallariDenetle()
        {
            try
            {
                using (var p = GizliPowerShell(KodluKomut(KuralDenetimBetigi()), true))
                {
                    var cikti = p.StandardOutput.ReadToEndAsync();   // çıktı sürekli okunur; tampon dolup süreç beklemez
                    if (!p.WaitForExit(60000))
                    {
                        try { p.Kill(); } catch { }
                        HataYaz("Güvenlik duvarı kuralları 60 saniyede okunamadı.");
                        return false;
                    }
                    var metin = cikti.Wait(5000) ? cikti.Result : null;
                    // Denetim sonuna kadar çalışmadıysa (HATA satırı ya da hiç çıktı yok) kural yok sayılır; nedeni günlüğe yazılır.
                    if (metin == null || !metin.Contains("BITTI"))
                        HataYaz("Güvenlik duvarı kuralları okunamadı (çıkış kodu " + p.ExitCode + "): " + (metin ?? "").Trim());
                    return Erisim.KuralCiktisiUygun(metin, Port);
                }
            }
            catch (Exception e) { HataYaz(e); return false; }
        }

        // Bu programın gruptaki kurallarını silip iki kuralı yeniden oluşturan betik (yönetici izniyle çalıştırılır).
        static string KuralOlusturmaBetigi()
        {
            return "$ErrorActionPreference = 'Stop'\n"
                + "$grup = " + PsMetin(GuvenlikDuvariGrubu) + "\n"
                + "$program = " + PsMetin(PanelExe) + "\n"
                + "$aciklama = " + PsMetin("Minecraft Sunucu Paneli, telefondan erişim: " + PanelExe) + "\n"
                + "$kod = 0\n"
                + "try {\n"
                + "  foreach ($k in @(Get-NetFirewallRule -Group $grup -ErrorAction SilentlyContinue)) {\n"
                + "    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)\n"
                + "    if ([string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { $k | Remove-NetFirewallRule }\n"
                + "  }\n"
                + "  New-NetFirewallRule -DisplayName " + PsMetin("Sunucu Paneli (telefondan erişim, TCP " + Port + ")") + " -Group $grup -Description $aciklama"
                + " -Direction Inbound -Action Allow -Profile Private -Program $program -Protocol TCP -LocalPort " + Port + " -RemoteAddress LocalSubnet | Out-Null\n"
                + "  New-NetFirewallRule -DisplayName " + PsMetin("Sunucu Paneli (genel ağlarda engelli)") + " -Group $grup -Description $aciklama"
                + " -Direction Inbound -Action Block -Profile Domain,Public -Program $program | Out-Null\n"
                + "} catch { $kod = 1 }\n"
                + "exit $kod\n";
        }

        // Kuralları yönetici izniyle (UAC) yeniden oluşturur. Kullanıcı izin vermezse ya da işlem 2 dakikada bitmezse hata
        // metni, aksi halde null döner (sonuç ayrıca yeniden denetlenmelidir).
        static string PanelKurallariniOlustur()
        {
            var psi = new ProcessStartInfo(PowerShellYolu(), "-WindowStyle Hidden " + KodluKomut(KuralOlusturmaBetigi()));
            psi.UseShellExecute = true;
            psi.Verb = "runas";
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            psi.WorkingDirectory = Yonetim;
            // İzin penceresi öndeki pencereye (paneli gösteren tarayıcı) bağlanır; bağlanmazsa Windows onu görev çubuğunda
            // yanıp sönen bir düğme olarak açar.
            var onde = OndekiPencere();
            if (onde != IntPtr.Zero)
            {
                psi.ErrorDialog = true;
                psi.ErrorDialogParentHandle = onde;
            }
            Process p;
            try { p = Process.Start(psi); }
            catch (System.ComponentModel.Win32Exception e)
            {
                if (e.NativeErrorCode == 1223) return "Bilgisayardaki izin penceresine 'Evet' demeden telefondan erişim açılamaz.";   // ERROR_CANCELLED
                HataYaz(e);
                return "Güvenlik duvarı kuralları için yönetici izni istenemedi: " + e.Message;
            }
            if (p == null) return null;
            using (p)
            {
                if (!p.WaitForExit(120000)) return "Güvenlik duvarı kuralları 2 dakikada oluşturulamadı.";
            }
            return null;
        }

        [System.Runtime.InteropServices.DllImport("user32.dll")]
        static extern IntPtr GetForegroundWindow();

        static IntPtr OndekiPencere()
        {
            try { return GetForegroundWindow(); }
            catch { return IntPtr.Zero; }
        }

        // ---- Windows açılışında başlatma: kullanıcının Başlangıç klasöründe "Sunucu Paneli (telefon).lnk" →
        // <_yonetim>\SunucuPaneli.exe --tarayici-yok (pencere açmaz; yalnızca arka planda dinler).

        static string BaslangicKisayoluYolu()
        {
            try
            {
                var klasor = Environment.GetFolderPath(Environment.SpecialFolder.Startup);
                return string.IsNullOrEmpty(klasor) ? null : Path.Combine(klasor, "Sunucu Paneli (telefon).lnk");
            }
            catch { return null; }
        }

        static void BaslangicKisayoluOlustur()
        {
            if (baslangicKisayolu == null) throw new InvalidOperationException("Başlangıç klasörü bulunamadı.");
            Erisim.KisayolOlustur(baslangicKisayolu, PanelExe, "--tarayici-yok", Yonetim,
                "Minecraft Sunucu Paneli: telefondan erişim için arka planda çalışır.", PanelExe + ",0");
        }

        static void BaslangicKisayoluSil()
        {
            if (baslangicKisayolu != null && File.Exists(baslangicKisayolu)) File.Delete(baslangicKisayolu);
        }

        // ---------------------------------------------------------------- Sürümler

        static bool DahaYeni(string aday, string mevcut)
        {
            Version a, m;
            return aday != null && mevcut != null && Version.TryParse(aday, out a) && Version.TryParse(mevcut, out m) && a > m;
        }

        static Dictionary<string, string> SurumleriGetir()
        {
            try { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288; }
            catch { ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12; }
            var istek = (HttpWebRequest)WebRequest.Create(SurumAdresi);
            istek.Timeout = 15000;
            istek.ReadWriteTimeout = 15000;
            istek.UserAgent = "SunucuPaneli/" + PanelSurumu;
            istek.Accept = "application/json";
            string metin;
            using (var yanit = (HttpWebResponse)istek.GetResponse())
            using (var sr = new StreamReader(yanit.GetResponseStream(), Encoding.UTF8))
                metin = sr.ReadToEnd();
            var kok = new JavaScriptSerializer().DeserializeObject(metin) as Dictionary<string, object>;
            object[] linkler = null;
            if (kok != null)
            {
                object sonucNesnesi;
                var sonuc = kok.TryGetValue("result", out sonucNesnesi) ? sonucNesnesi as Dictionary<string, object> : kok;
                linkler = Dizi(sonuc, "links");
            }
            if (linkler == null) throw new Exception("Beklenmeyen yanıt biçimi.");
            var r = new Dictionary<string, string>();
            foreach (var o in linkler)
            {
                var l = o as Dictionary<string, object>;
                var tur = Str(l, "downloadType");
                var url = Str(l, "downloadUrl");
                if (url == null) continue;
                var m = Regex.Match(url, @"bedrock-server-([0-9.]+)\.zip", RegexOptions.IgnoreCase);
                if (!m.Success) continue;
                if (tur == "serverBedrockWindows") r["kararli"] = m.Groups[1].Value;
                else if (tur == "serverBedrockPreviewWindows") r["onizleme"] = m.Groups[1].Value;
            }
            if (!r.ContainsKey("kararli")) throw new Exception("Windows sunucu sürümü bulunamadı.");
            return r;
        }

        static Dictionary<string, object> SurumBilgisi(bool yenile)
        {
            string hata = null;
            Dictionary<string, object> kayit;
            lock (surumKilidi)
            {
                kayit = JsonOku(SurumDosya) as Dictionary<string, object> ?? new Dictionary<string, object>();
                DateTime sk;
                bool gerekli = yenile || !TarihOku(Str(kayit, "sonKontrol"), out sk) || (DateTime.Now - sk).TotalHours >= 6;
                if (gerekli)
                {
                    try
                    {
                        var s = SurumleriGetir();
                        var simdi = DateTime.Now.ToString("s");
                        kayit["sonKontrol"] = simdi;
                        kayit["kararli"] = s.ContainsKey("kararli") ? s["kararli"] : null;
                        kayit["onizleme"] = s.ContainsKey("onizleme") ? s["onizleme"] : null;
                        var gecmis = (Dizi(kayit, "gecmis") ?? new object[0]).ToList();
                        foreach (var kv in s)
                        {
                            bool zatenVar = gecmis.Any(x => Str(x as Dictionary<string, object>, "surum") == kv.Value);
                            if (zatenVar) continue;
                            var e = new Dictionary<string, object>();
                            e["surum"] = kv.Value;
                            e["tur"] = kv.Key;
                            e["ilkGorulme"] = simdi;
                            gecmis.Add(e);
                        }
                        kayit["gecmis"] = gecmis;
                        JsonYaz(SurumDosya, kayit);
                    }
                    catch (Exception e)
                    {
                        hata = "En son sürüm öğrenilemedi (internet bağlantısını kontrol edin): " + e.Message;
                    }
                }
            }
            var kurulu = KuruluSurum();
            var r = new Dictionary<string, object>();
            r["kurulu"] = kurulu;
            r["kararli"] = Str(kayit, "kararli");
            r["onizleme"] = Str(kayit, "onizleme");
            r["sonKontrol"] = Str(kayit, "sonKontrol");
            r["guncellemeVar"] = DahaYeni(Str(kayit, "kararli"), kurulu);
            r["gecmis"] = (Dizi(kayit, "gecmis") ?? new object[0])
                .OfType<Dictionary<string, object>>()
                .OrderByDescending(x => { Version v; return Version.TryParse(Str(x, "surum"), out v) ? v : new Version(0, 0); })
                .Cast<object>().ToList();
            r["hata"] = hata;
            r["guncelleme"] = GuncellemeDurumu();
            r["kapali"] = SunucuKapali();
            return r;
        }

        static Dictionary<string, object> GuncellemeDurumu()
        {
            var d = JsonOku(GuncellemeDosya) as Dictionary<string, object>;
            if (d == null) return null;
            d["suruyor"] = GuncellemeSuruyor();
            return d;
        }

        static Dictionary<string, object> GuncellemeBaslat()
        {
            lock (islemKilidi)
            {
                if (GuncellemeSuruyor()) return Sonuc(true, "Güncelleme zaten sürüyor.");
                if (BakimSuruyor()) return Sonuc(false, "Yedek geri yükleniyor; bitince güncelleyebilirsiniz.");
                if (!SunucuKapali()) return Sonuc(false, "Güncellemek için önce sunucuyu kapatın.");
                if (!File.Exists(GuncelleBetik)) return Sonuc(false, "Güncelleme betiği bulunamadı.");
                using (GizliPowerShell("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + GuncelleBetik + "\" -Panel")) { }
                var bitis = DateTime.UtcNow.AddSeconds(10);
                while (DateTime.UtcNow < bitis && !GuncellemeSuruyor()) Thread.Sleep(200);
                return Sonuc(true, "Güncelleme başladı.");
            }
        }

        // ---------------------------------------------------------------- Yedekler ve klasörler

        static Dictionary<string, object> YedekListesi()
        {
            var liste = new List<object>();
            var adlar = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (Directory.Exists(Yedekler))
                foreach (var f in new DirectoryInfo(Yedekler).GetFiles("yedek_*.zip").OrderByDescending(x => x.Name))
                {
                    var r = new Dictionary<string, object>();
                    r["ad"] = f.Name;
                    r["boyutMB"] = Math.Round(f.Length / 1048576.0, 1);
                    r["bayt"] = f.Length;
                    r["tarih"] = f.LastWriteTime.ToString("s");
                    // Elle adlandırılmış zip'ler geri yüklenemez (ad kalıbı yedek_<tarih>.zip olmalı); içleri açılmaz.
                    var oz = YedekAdiDeseni.IsMatch(f.Name) ? YedekOzetiGetir(f) : null;
                    r["dunyalar"] = oz != null ? oz.Dunyalar : new List<string>();
                    r["aktifDunya"] = oz != null ? oz.AktifDunya : null;
                    adlar.Add(f.Name);
                    liste.Add(r);
                }
            lock (yedekKilidi)
                foreach (var eski in yedekOnbellek.Keys.Where(k => !adlar.Contains(k)).ToList()) yedekOnbellek.Remove(eski);
            var s = new Dictionary<string, object>();
            s["yedekler"] = liste;
            s["enFazla"] = 10;
            return s;
        }

        // Zip'in içindekiler dosya adı, boyut ve değişme zamanına göre önbellekten verilir (liste 30 sn'de bir yenilenir).
        static YedekOzeti YedekOzetiGetir(FileInfo f)
        {
            long boyut = f.Length, zaman = f.LastWriteTimeUtc.Ticks;
            YedekOzeti oz;
            lock (yedekKilidi)
                if (yedekOnbellek.TryGetValue(f.Name, out oz) && oz.Boyut == boyut && oz.Zaman == zaman) return oz;
            oz = YedekIcerigiOku(f.FullName);
            oz.Boyut = boyut;
            oz.Zaman = zaman;
            lock (yedekKilidi) yedekOnbellek[f.Name] = oz;
            return oz;
        }

        // Yalnızca zip'in içindekiler listesi okunur: worlds/<klasör>/level.dat bulunan dünya klasörleri ve
        // yedeğin server.properties'indeki level-name (o an seçili olan dünya).
        static YedekOzeti YedekIcerigiOku(string yol)
        {
            var oz = new YedekOzeti();
            try
            {
                using (var zip = ZipFile.OpenRead(yol))
                {
                    var gorulen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var e in zip.Entries)
                    {
                        var ad = e.FullName.Replace('\\', '/');
                        if (ad.StartsWith("worlds/", StringComparison.Ordinal))
                        {
                            var parca = ad.Split('/');
                            if (parca.Length == 3 && string.Equals(parca[2], "level.dat", StringComparison.OrdinalIgnoreCase)
                                && GeriYuklenebilirDunyaAdi(parca[1]) && gorulen.Add(parca[1]))
                                oz.Dunyalar.Add(parca[1]);
                        }
                        else if (ad == "server.properties" && e.Length <= 1024 * 1024)
                        {
                            using (var sr = new StreamReader(e.Open(), Encoding.UTF8, true))
                            {
                                var v = OzellikDegeri(sr.ReadToEnd(), "level-name");
                                oz.AktifDunya = string.IsNullOrEmpty(v) ? null : v;
                            }
                        }
                    }
                }
            }
            catch (Exception hata) { HataYaz(hata); }
            oz.Dunyalar.Sort(StringComparer.CurrentCultureIgnoreCase);
            return oz;
        }

        // Geri yüklenebilecek dünya klasörü adı (geri-yukle.ps1 ile aynı kural): düz klasör adı; ".." içermez,
        // nokta ya da boşlukla bitmez, aygıt adı (CON, NUL, COM1 ...) değildir, en fazla 200 karakterdir.
        static bool GeriYuklenebilirDunyaAdi(string ad)
        {
            if (!GecerliKlasorAdi(ad) || ad.Length > 200 || ad.Contains("..")) return false;
            char son = ad[ad.Length - 1];
            if (son == '.' || son == ' ') return false;
            return !Regex.IsMatch(ad, @"^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
        }

        static string DegerMetni(Dictionary<string, object> d, string k)
        {
            var o = Deger(d, k);
            return o == null ? null : Convert.ToString(o, CultureInfo.InvariantCulture);
        }

        // Bir yedekteki tek bir dünyayı geri-yukle.ps1 ile geri yükler; sunucu tamamen kapalı olmalıdır.
        // Betik önce mevcut durumun güvenlik yedeğini alır, dünyayı değiştirir ve level-name'i bu dünyaya ayarlar;
        // server.properties, allowlist.json ve permissions.json yedekten geri yüklenmez.
        // İşlem kilidi yalnızca betik bakım kilidini (Local\MCBedrockSunucuBakim) alana kadar tutulur; sonrasında
        // diğer işlemler bakım kilidini görüp reddeder, böylece panel istekleri dakikalarca bekletilmez. Betik bittikten
        // sonra panel, geri yüklenen dünyanın kayıtlı oyun modunu ve zorluğunu uygular; bu da bitene kadar geriYuklemeSuruyor
        // açık kalır (BakimSuruyor: sunucu başlatılamaz, dünya ve ayarlar değiştirilemez). İstek 15 dakikada yanıtlanmazsa
        // bekleme ve bu son adım arka planda sürer.
        static Dictionary<string, object> GeriYukle(string ad, string dunya)
        {
            if (ad == null || !YedekAdiDeseni.IsMatch(ad)) return Sonuc(false, "Geçersiz yedek adı.");
            if (!GeriYuklenebilirDunyaAdi(dunya)) return Sonuc(false, "Geçersiz dünya adı.");
            Process p = null;
            Task<string> cikti;
            string secilen, oncekiDunya;
            lock (islemKilidi)
            {
                if (BakimSuruyor()) return Sonuc(false, "Bir geri yükleme zaten sürüyor.");
                if (GuncellemeSuruyor()) return Sonuc(false, "Güncelleme sürüyor; bitince geri yükleyebilirsiniz.");
                if (!SunucuKapali()) return Sonuc(false, "Geri yüklemek için önce sunucuyu kapatın.");
                var dosya = new FileInfo(Path.Combine(Yedekler, ad));
                if (!dosya.Exists || !AltindaMi(dosya.FullName, Yedekler)) return Sonuc(false, "Yedek bulunamadı.");
                secilen = YedekOzetiGetir(dosya).Dunyalar.FirstOrDefault(x => string.Equals(x, dunya, StringComparison.OrdinalIgnoreCase));
                if (secilen == null) return Sonuc(false, "Bu yedekte \"" + dunya + "\" adlı dünya yok.");
                if (!File.Exists(GeriYukleBetik)) return Sonuc(false, "Geri yükleme betiği (geri-yukle.ps1) bulunamadı.");
                // Betik level-name'i geri yüklenen dünyaya çevirir; o an seçili dünyanın oyun modu ve zorluğu önce saklanır
                // (dünya değiştirmedeki gibi), geri dönüldüğünde kaybolmasın. Dünya ayarları okunamazsa saklanmaz (dosya ezilmez).
                oncekiDunya = AyarOku("level-name");
                try
                {
                    var ayarlar = DunyaAyarlariYazmakIcin();
                    AktifDunyaAyariniSakla(ayarlar);
                    JsonYaz(DunyaAyarDosya, ayarlar);
                }
                catch (Exception e) { HataYaz(e); }
                // -File yerine -EncodedCommand: yol ve dünya adı tek tırnaklı metin olarak geçer ("-" ile başlayan bir ad
                // parametre sanılmaz) ve çıktı UTF-8'e çevrilir (yoksa Türkçe karakterler bozulur).
                var betik = "try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }\n"
                    + "& " + PsMetin(GeriYukleBetik) + " -Yedek " + PsMetin(dosya.FullName) + " -Dunya " + PsMetin(secilen) + " -Panel\n"
                    + "exit $LASTEXITCODE\n";
                geriYuklemeSuruyor = true;
                try
                {
                    p = GizliPowerShell(KodluKomut(betik), true);
                    cikti = p.StandardOutput.ReadToEndAsync();   // çıktı sürekli okunur; tampon dolup betik beklemez
                }
                catch
                {
                    if (p != null) p.Dispose();
                    geriYuklemeSuruyor = false;
                    throw;
                }
                var kilitBitis = DateTime.UtcNow.AddSeconds(60);
                while (DateTime.UtcNow < kilitBitis && !MutexVar(BakimMutexAdi) && !p.HasExited) Thread.Sleep(200);
            }
            bool devredildi = false;
            try
            {
                var bitis = DateTime.UtcNow + GeriYuklemeSiniri;
                while (!CiktiBekle(cikti, 1000))
                {
                    Interlocked.Exchange(ref sonIstek, DateTime.UtcNow.Ticks);   // sürerken panel kendiliğinden kapanmasın
                    if (DateTime.UtcNow > bitis)
                    {
                        var surec = p;
                        var t = new Thread(() => GeriYuklemeyiArkadaBitir(surec, cikti, secilen, oncekiDunya));
                        t.IsBackground = true;
                        t.Start();
                        devredildi = true;
                        return Sonuc(false, "Geri yükleme 15 dakikada bitmedi; arka planda sürüyor olabilir. Bitince sunucuyu başlatabilirsiniz; ayrıntılar loglar klasöründeki geri-yukleme kaydında.");
                    }
                }
                return GeriYuklemeSonucu(p, CiktiMetni(cikti), secilen, oncekiDunya);
            }
            finally
            {
                if (!devredildi)
                {
                    p.Dispose();
                    geriYuklemeSuruyor = false;
                }
            }
        }

        // Çıktı geldi mi (betik bitip çıktısını kapattı mı)? Okuma hata verdiyse de bitmiş sayılır.
        static bool CiktiBekle(Task<string> cikti, int ms)
        {
            try { return cikti.Wait(ms); }
            catch (AggregateException) { return true; }
        }

        static string CiktiMetni(Task<string> cikti)
        {
            if (!cikti.IsCompleted) return null;
            try { return cikti.Result; }
            catch (AggregateException e) { HataYaz(e); return null; }
        }

        // 15 dakikayı aşan geri yükleme: betik bitene kadar beklenir (panel bu arada kendiliğinden kapanmaz), sonra sonucu
        // uygulanır ve günlüğe yazılır. Betik bittiği halde çıktısı 30 saniyede kapanmazsa sonuç bilinmez sayılır.
        static void GeriYuklemeyiArkadaBitir(Process p, Task<string> cikti, string secilen, string oncekiDunya)
        {
            try
            {
                var cikisSuresi = new Stopwatch();
                while (!CiktiBekle(cikti, 1000))
                {
                    Interlocked.Exchange(ref sonIstek, DateTime.UtcNow.Ticks);
                    bool bitti;
                    try { bitti = p.HasExited; } catch { bitti = true; }
                    if (!bitti) continue;
                    if (!cikisSuresi.IsRunning) cikisSuresi.Start();
                    else if (cikisSuresi.Elapsed > TimeSpan.FromSeconds(30)) break;
                }
                var r = GeriYuklemeSonucu(p, CiktiMetni(cikti), secilen, oncekiDunya);
                HataYaz("Süresi aşan geri yükleme bitti: " + Str(r, "mesaj"));
            }
            catch (Exception e) { HataYaz(e); }
            finally
            {
                try { p.Dispose(); } catch { }
                geriYuklemeSuruyor = false;
            }
        }

        // Betiğin son çıktı satırındaki sonuç ({ Tamam, Mesaj, GuvenlikYedegi }) okunur. Başka bir dünya geri yüklendiyse
        // (betik level-name'i o dünyaya çevirdiyse; sonuç satırı okunamasa da level-name'e bakılır) o dünyanın kayıtlı oyun
        // modu ve zorluğu uygulanır (dünya seçmedeki gibi; kaydı yoksa server.properties'teki değerler kalır).
        // geriYuklemeSuruyor hâlâ açıkken çağrılır.
        static Dictionary<string, object> GeriYuklemeSonucu(Process p, string metin, string secilen, string oncekiDunya)
        {
            Interlocked.Exchange(ref sonIstek, DateTime.UtcNow.Ticks);
            int kod = -1;
            try { if (p.WaitForExit(10000)) kod = p.ExitCode; } catch { }
            Dictionary<string, object> sonuc = null;
            var satirlar = (metin ?? "").Split('\n').Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
            if (satirlar.Count > 0)
            {
                try { sonuc = new JavaScriptSerializer().DeserializeObject(satirlar[satirlar.Count - 1]) as Dictionary<string, object>; }
                catch { }
            }
            var tamam = Deger(sonuc, "Tamam") as bool?;
            string ayarUyarisi = null;
            if (!string.Equals(secilen, oncekiDunya, StringComparison.OrdinalIgnoreCase))
            {
                // server.properties okunamazsa betiğin bildirdiği sonuca güvenilir.
                var simdiki = AyarOku("level-name");
                if (simdiki != null ? string.Equals(simdiki, secilen, StringComparison.OrdinalIgnoreCase) : tamam == true)
                {
                    try
                    {
                        lock (islemKilidi)
                        {
                            var degis = new Dictionary<string, string>();
                            KayitliDunyaAyariniEkle(DunyaAyarlariYazmakIcin(), secilen, degis);
                            if (degis.Count > 0) AyarYaz(degis);
                        }
                    }
                    catch (Exception e)
                    {
                        HataYaz(e);
                        ayarUyarisi = " (Bu dünyanın kayıtlı oyun modu ve zorluğu uygulanamadı; Sunucu ayarları kartından kontrol edin.)";
                    }
                }
            }
            if (!tamam.HasValue)
                return Sonuc(false, "Geri yükleme betiği sonuç bildirmedi (çıkış kodu " + kod + "). Ayrıntılar loglar klasöründeki geri-yukleme kaydında." + ayarUyarisi);
            var mesaj = DegerMetni(sonuc, "Mesaj");
            if (string.IsNullOrWhiteSpace(mesaj)) mesaj = tamam.Value ? "Dünya yedekten geri yüklendi." : "Geri yükleme yapılamadı.";
            mesaj += ayarUyarisi;
            var r = Sonuc(tamam.Value, mesaj);
            r["guvenlikYedegi"] = DegerMetni(sonuc, "GuvenlikYedegi");
            return r;
        }

        static Dictionary<string, object> KlasorAc(string hangi)
        {
            string yol = null;
            switch (hangi)
            {
                case "yedekler": yol = Yedekler; break;
                case "dunyalar": yol = Dunyalar; break;
                case "loglar": yol = Loglar; break;
                case "sunucu": yol = Kok; break;
            }
            if (yol == null || !Directory.Exists(yol)) return Sonuc(false, "Klasör bulunamadı.");
            Process.Start("explorer.exe", "\"" + yol + "\"");
            return Sonuc(true, "");
        }

        // ---------------------------------------------------------------- Pencere

        // Varsayılan tarayıcı Chrome ya da Edge ise panel, adres çubuğu olmayan ayrı bir pencerede açılır.
        static void PencereAc()
        {
            var tarayici = UygulamaTarayicisi();
            if (tarayici != null)
            {
                try
                {
                    var psi = new ProcessStartInfo(tarayici, "--app=" + Adres + " --window-size=1320,900");
                    psi.UseShellExecute = false;
                    Process.Start(psi);
                    return;
                }
                catch (Exception e) { HataYaz(e); }
            }
            try { Process.Start(Adres); } catch (Exception e) { HataYaz(e); }
        }

        static string UygulamaTarayicisi()
        {
            string progId = null;
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice"))
                    if (k != null) progId = k.GetValue("ProgId") as string;
            }
            catch { }
            string exe = null;
            if (progId == null || progId.StartsWith("MSEdgeHTM", StringComparison.OrdinalIgnoreCase)) exe = "msedge.exe";
            else if (progId.StartsWith("ChromeHTML", StringComparison.OrdinalIgnoreCase)) exe = "chrome.exe";
            if (exe == null) return null;
            foreach (var kok in new[] { Registry.CurrentUser, Registry.LocalMachine })
            {
                try
                {
                    using (var k = kok.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\" + exe))
                    {
                        var yol = k == null ? null : k.GetValue(null) as string;
                        if (!string.IsNullOrEmpty(yol))
                        {
                            yol = yol.Trim('"');
                            if (File.Exists(yol)) return yol;
                        }
                    }
                }
                catch { }
            }
            return null;
        }
    }
}

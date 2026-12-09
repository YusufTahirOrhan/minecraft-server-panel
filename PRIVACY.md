# Privacy

*Türkçe özet aşağıda.*

Minecraft Server Panel runs entirely on your own computer. It has no server of its own, collects no analytics and
sends nothing to its authors.

## Cloud backup (Google Drive, OneDrive)

Only if you sign in under **Backups** → **Cloud accounts**:

- **What is accessed.** Google Drive: only files the app created itself (permission `drive.file`), i.e. the
  `Minecraft Server Panel` folder and the backups in it. OneDrive: only the app's own folder
  (`Apps\Minecraft Server Panel`, permission `Files.ReadWrite.AppFolder`). The app also reads your account's e-mail
  address or user name (`openid`, `email` / `profile`) to show which account is signed in.
- **What is sent.** Your world backups (`backup_<date>.zip`), directly from your computer to Google or Microsoft.
  Nothing else. Backups you add with **Restore from a file…** and backups made while the server runs or after a crash
  stay on this computer and are never uploaded.
- **What is stored.** The sign-in (a refresh token) is stored on your computer only, encrypted for your Windows user
  with Windows DPAPI, in `%LOCALAPPDATA%\MinecraftServerPanel\cloud`, together with the upload status and a small
  log without tokens or addresses. The token is never shown in the panel and never sent to phones; phones see only
  the upload status, not the account.
- **Deleting it.** **Sign out** in the panel deletes the sign-in on your computer and, for Google, revokes the
  app's access. For Microsoft, remove the permission at https://account.live.com/consent/Manage (personal account)
  or https://myapps.microsoft.com (work or school account). Uninstalling signs out too. Backups already uploaded
  stay in your account until you delete them.

Google's and Microsoft's own privacy policies apply to the data stored in your accounts.

## Player statistics

On by default; it can be turned off under **Management** on the server computer. The server manager records when
each player joins and leaves (world, name, Xbox user ID or Java UUID, start and end time) in pp\stats (pp\java\stats
for the Java server). The records stay on your computer: they are not uploaded, not put into backups, and phones
signed in to the panel see only totals per player, without IDs. **Reset statistics** in the panel deletes them.

While statistics are on and players are online, the server manager also samples their positions (every second by
default; adjustable under **Management**) and keeps only aggregates per world and player in the same folder: the
dimensions visited, the farthest distance from 0, 0, the lowest and highest Y, the seconds spent per 16 × 16 block
square (the heatmap) and, on the Java server, the XP level. No trail of positions is stored. The latest positions are
also kept briefly in positions.json for the live map (deleted when the server stops). On the Java server the card also
shows advancements and game statistics, which the game itself keeps in the world's player files; the panel only reads
them (it writes just a count of the server's advancements, app\java\stats\advancement-total.json).

## Other network use

- **Update notice** (can be turned off): at most once a day the panel asks GitHub for the latest release of this
  app; the request carries only the panel's version number. **Update now** downloads that release's files from
  github.com (GitHub's download servers) only when you click it, with the same request header.
- **Minecraft server and Java/Paper/Geyser updates** download from Microsoft, Adoptium, PaperMC and GeyserMC when
  you install or update them.
- **Automatic server updates** (off by default): while turned on, every start of the server first asks Microsoft's
  download list (Bedrock) or PaperMC and, while Geyser is on, GeyserMC (Java) for the newest stable version. The
  requests carry only a generic `MinecraftServerPanel` user agent; nothing about you, your worlds or your players.
  With the idle restart to update also on, a running server asks the same addresses every two hours.
- **Online play** (optional) uses playit.gg; see its own policy.
- **Connection check** ("Can't join?"): reads only this computer's own state (listening ports, Windows Firewall
  rules, network profiles, free disk space) and sends nothing anywhere.

---

## Türkçe özet

Panel tamamen kendi bilgisayarınızda çalışır; kendi sunucusu yoktur, kullanım verisi toplamaz ve yapımcılarına bir
şey göndermez.

**Bulut yedeği** yalnızca **Yedekler** → **Bulut hesapları** altında oturum açarsanız çalışır. Google Drive'da yalnızca
uygulamanın kendi oluşturduğu dosyalara (`drive.file`), OneDrive'da yalnızca uygulamanın kendi klasörüne
(`Uygulamalar\Minecraft Server Panel`, `Files.ReadWrite.AppFolder`) erişilir; hangi hesabın bağlı olduğunu göstermek
için e-posta adresi ya da kullanıcı adı okunur. Gönderilen tek şey dünya yedeklerinizdir (**Dosyadan geri yükle…** ile eklenen
yedekler ve sunucu açıkken ya da çökme sonrası alınan yedekler hiçbir zaman yüklenmez, bilgisayarınızda kalır). Oturum bilgisi yalnızca
bilgisayarınızda, Windows kullanıcınıza özel şifrelenmiş olarak (Windows DPAPI) `%LOCALAPPDATA%\MinecraftServerPanel\cloud`
klasöründe tutulur; panelde gösterilmez, telefonlara gönderilmez. **Oturumu kapat** bu bilgisayardaki oturumu siler ve
Google'da erişimi kaldırır; Microsoft'ta izni https://account.live.com/consent/Manage (kişisel hesap) ya da
https://myapps.microsoft.com (iş ya da okul hesabı) adresinden kaldırın. Kaldırma da oturumları kapatır. Yüklenmiş
yedekler siz silene kadar hesabınızda kalır.

**Oyuncu istatistikleri** (varsayılan açık; sunucu bilgisayarında **Yönetim** altından kapatılabilir): yönetim süreci her
oyuncunun giriş ve çıkışını (dünya, ad, Xbox kullanıcı kimliği ya da Java UUID, başlangıç ve bitiş zamanı) pp\stats
klasörüne (Java sunucusunda pp\java\stats) kaydeder. Kayıtlar bilgisayarınızda kalır: hiçbir yere yüklenmez, yedeklere
girmez; panele giriş yapmış telefonlar yalnızca oyuncu başına toplamları kimlikler olmadan görür. Paneldeki
**İstatistikleri sıfırla** bunları siler. İstatistikler açıkken ve oyuncular bağlıyken yönetim süreci konumlarını da
örnekler (varsayılan olarak saniyede bir; **Yönetim** altından değiştirilebilir) ve aynı klasörde dünya ve oyuncu başına
yalnızca toplu değerleri tutar: gidilen boyutlar, merkeze (0, 0) en uzak mesafe, en düşük ve en yüksek Y, 16 × 16
blokluk karelerde geçirilen saniyeler (ısı haritası) ve Java sunucusunda deneyim seviyesi. Konumların izi saklanmaz.
Son konumlar canlı harita için kısa süre positions.json dosyasında da tutulur (sunucu kapanınca silinir). Java
sunucusunda kart, oyunun kendisinin dünyanın oyuncu dosyalarında tuttuğu başarımları ve oyun istatistiklerini de gösterir;
panel bunları yalnızca okur (yalnızca sunucudaki başarım sayısını app\java\stats\advancement-total.json dosyasına yazar).

**Diğer ağ kullanımı:** Güncelleme bildirimi (kapatılabilir) günde en fazla bir kez GitHub'a yalnızca panel sürümünü
göndererek son sürümü sorar; **Şimdi güncelle** yalnızca tıkladığınızda o sürümün dosyalarını github.com'dan (GitHub'ın
indirme sunucularından) indirir. Sunucu, Java, Paper ve Geyser kurulum ve güncellemeleri Microsoft, Adoptium, PaperMC ve
GeyserMC'den indirilir. **Otomatik güncelleme** (varsayılan olarak kapalı) açıkken sunucu her başlatılışında önce aynı
adreslere en yeni kararlı sürüm sorulur (kimse bağlı değilken güncelleyip yeniden başlatma da açıksa, çalışan sunucu iki
saatte bir sorar); isteklerde sizinle, dünyalarınızla ya da oyuncularınızla ilgili hiçbir bilgi
yoktur. İnternetten katılım (isteğe bağlı) playit.gg'yi kullanır. **Bağlantı kontrolü** yalnızca bu bilgisayarın
kendi durumunu (dinlenen bağlantı noktaları, Windows Güvenlik Duvarı kuralları, ağ profilleri, boş disk alanı) okur ve
hiçbir yere bir şey göndermez.

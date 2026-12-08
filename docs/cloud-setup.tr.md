# Bulut yedeği: uygulamanın kaydı (yayımlayanlar için)

*English: [cloud-setup.md](cloud-setup.md)*

Panel en yeni yedeği Google Drive'a ve OneDrive'a yükleyebilir. Bunun için Google'ın ve Microsoft'un uygulamayı
tanıması gerekir: her biri için bir kez kayıt yapılır ve bir **istemci kimliği** (client ID) alınır. Kullanıcılar bunu
yapmaz; sürümü yayımlayan kişi bir kez yapar. İstemci kimliği yoksa panel o hizmeti **"bu sürümde ayarlanmamış"**
olarak gösterir. Yedek klasörleri (USB bellek, eşitleme klasörleri) her durumda çalışır.

Kimlikler `app\src\Cloud.cs` dosyasına yazılır:

```csharp
public static class CloudClients
{
    public const string GoogleClientId = "";        // xxxxxxxx.apps.googleusercontent.com
    public const string GoogleClientSecret = "";    // yalnızca Google isterse (9. adım)
    public const string MicrosoftClientId = "";     // Application (client) ID GUID
}
```

İkisi de *genel istemcidir* (public client): panel kullanıcının bilgisayarında çalışır ve bir sırrı saklayamaz; bu
yüzden PKCE ile yetkilendirme kodu akışını ve panelin kendisine dönen bir loopback adresini kullanır
(Google için `http://127.0.0.1:19150/oauth/callback`, Microsoft için `http://localhost:19150/oauth/callback`).
İstemci kimliği gizli değildir, depoya yazılabilir.

## Google Drive (Google Cloud Console)

Uygulama yalnızca `drive.file` iznini ister: yalnızca kendi oluşturduğu dosyaları (Drive'ım içinde bir
`Minecraft Server Panel` klasörü) görebilir ve değiştirebilir; hangi hesabın bağlı olduğunu göstermek için de
`openid` ve `email` izinlerini ister. `drive.file` hassas olmayan bir izindir; uygulama Google'ın güvenlik
incelemesi olmadan yayımlanabilir.

1. https://console.cloud.google.com/ adresini açın ve uygulamanın sahibi olacak Google hesabıyla oturum açın.
   Sorulursa koşulları kabul edin.
2. Üst çubuktaki proje seçicide **New project** (Yeni proje) seçin. Ad: `Minecraft Server Panel`. **Create**
   düğmesine basın, sonra yeni projeyi seçin.
3. Menü → **APIs & Services** → **Library** → **Google Drive API** arayın → **Enable**.
4. Menü → **Google Auth Platform** (eski konsollarda **APIs & Services** → **OAuth consent screen**) → **Get started**:
   - Uygulama adı `Minecraft Server Panel`, destek e-postası = kendi adresiniz → **Next**.
   - Audience (Hedef kitle): **External** → **Next**.
   - İletişim e-postası → **Next**.
   - Kullanıcı verisi politikasını kabul edin → **Create**.
5. **Branding**: isterseniz ana sayfa olarak GitHub deposunu ve bir gizlilik politikası bağlantısı (depodaki
   `PRIVACY.md`) ekleyin. Bunlar yalnızca ileride marka doğrulaması isterseniz gerekir.
6. **Data Access** → **Add or remove scopes**: `.../auth/userinfo.email` ve `openid` işaretleyin,
   `https://www.googleapis.com/auth/drive.file` iznini elle ekleyin → **Update** → **Save**. `drive.file` izninin
   hassas olmayan izinler (non-sensitive scopes) arasında göründüğünü kontrol edin.
7. **Audience** → *Publishing status* altında **Publish app** düğmesine basıp onaylayın. Bu önemlidir: uygulama
   *Testing* durumundayken yalnızca listedeki test kullanıcıları oturum açabilir ve oturumları 7 gün sonra sona erer.
8. **Clients** → **Create client** → Application type **Desktop app**, ad `Minecraft Server Panel (desktop)` →
   **Create**. **Client ID** değerini `GoogleClientId` içine kopyalayın. `GoogleClientSecret` şimdilik boş kalsın.
   Masaüstü istemcileri için konsolda yönlendirme adresi girilmez; panelin bağlantı noktasıyla loopback adresi kabul
   edilir.
9. Derleyin (`Setup.cmd` dosyasını yeniden çalıştırın ya da `app\src\build.ps1`), paneli sunucu bilgisayarında açın ve
   **Yedekler** → **Bulut hesapları** bölümünde Google Drive'ın yanındaki **Oturum aç** düğmesine basın. Google'da
   oturum açabildiğiniz hâlde sonraki sayfa "Google Drive oturum açmayı kabul etmedi" diyorsa Google büyük olasılıkla
   istemci sırrını (client secret) istiyordur: aynı istemcinin `GOCSPX-` ile başlayan sırrını `GoogleClientSecret`
   içine kopyalayıp yeniden derleyin. Google, masaüstü istemcilerinin sırrının gizli sayılmadığını belirtir; yine de
   GitHub'a gönderirken gizli bilgi taraması (secret scanning) uyarı verebilir.
10. Sunucuyu bir kez açıp kapatın ve yedeğin Drive'ım → `Minecraft Server Panel` klasöründe göründüğünü kontrol edin.
11. Kimlik(ler)i içeren `Cloud.cs` dosyasını commit edin.

Kullanıcı olarak erişimi sonradan görmek ya da kaldırmak için: Google Hesabı → **Güvenlik** → **Üçüncü taraf
uygulamalar ve hizmetler**. Paneldeki **Oturumu kapat** düğmesi de Google'daki erişimi kaldırır.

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
   GitHub'a gönderirken gizli bilgi taraması (secret scanning) uyarı verebilir. Bu yüzden bu depo sırrı git'e koymaz:
   sırrı tek başına `tools\google-client-secret.txt` dosyasına yazın (git bu dosyayı yok sayar);
   `tools\make-release.ps1` onu yalnızca sürüm ZIP'indeki `Cloud.cs` içine yazar. Yerel bir derlemeyi denemek için
   `Cloud.cs` içine geçici olarak yazın ve o satırı commit etmeyin.
   OneDrive için not: doğrulanmış yayımcı olmadan, kuruluşu kullanıcı onayını kapatmış iş ya da okul hesapları oturum
   açamaz (uygulamayı yöneticileri onaylamalıdır); kişisel Microsoft hesapları bundan etkilenmez.
10. Sunucuyu bir kez açıp kapatın ve yedeğin Drive'ım → `Minecraft Server Panel` klasöründe göründüğünü kontrol edin.
11. Kimlik(ler)i içeren `Cloud.cs` dosyasını commit edin.

Kullanıcı olarak erişimi sonradan görmek ya da kaldırmak için: Google Hesabı → **Güvenlik** → **Üçüncü taraf
uygulamalar ve hizmetler**. Paneldeki **Oturumu kapat** düğmesi de Google'daki erişimi kaldırır.

## OneDrive (Microsoft Entra)

Uygulama `Files.ReadWrite.AppFolder` iznini ister: yalnızca kullanıcının OneDrive'ındaki kendi klasörüne,
`Uygulamalar\Minecraft Server Panel` klasörüne erişebilir (klasör, uygulama kaydının adını taşır); hesabı göstermek ve
oturumu sürdürmek için de `openid`, `profile` ve `offline_access` izinlerini ister. Kişisel Microsoft hesapları da iş
ya da okul hesapları da çalışır (`common` yetkilisi).

1. https://entra.microsoft.com/ adresini açın ve oturum açın. Uygulama kayıtları bir dizinde (tenant) durur; hesabınızın
   dizini yoksa örneğin ücretsiz bir Azure hesabıyla bir tane oluşturun.
2. **Identity** → **Applications** → **App registrations** → **New registration**.
3. Ad: `Minecraft Server Panel`. Bu ad OneDrive'daki `Uygulamalar\Minecraft Server Panel` klasörünün adı olur; sonradan
   değiştirmeyin.
4. Supported account types: **Accounts in any organizational directory and personal Microsoft accounts**.
5. Redirect URI: platform **Public client/native (mobile & desktop)**, adres `http://localhost/oauth/callback`.
   **Register** düğmesine basın. (Microsoft `localhost` için bağlantı noktasına bakmaz; bu adres panelin
   `http://localhost:19150/oauth/callback` adresiyle eşleşir.)
6. **Overview** sayfasındaki **Application (client) ID** değerini `MicrosoftClientId` içine kopyalayın.
7. **API permissions** → **Add a permission** → **Microsoft Graph** → **Delegated permissions** →
   `Files.ReadWrite.AppFolder`, `offline_access`, `openid` ve `profile` işaretleyin → **Add permissions**.
   "Grant admin consent" düğmesine basmayın; kullanıcılar oturum açarken izni kendileri verir.
8. **Authentication**: **Allow public client flows** ayarını **No** bırakın. İleride oturum açma AADSTS7000218
   hatasıyla biterse **Yes** yapıp kaydedin.
9. İsteğe bağlı, daha sağlam: panel yalnızca IPv4'te dinler. `localhost` adresini önce IPv6 ile deneyen tarayıcılar
   IPv4'e geri döner; dönmeyen bir tarayıcı olursa **Manifest** içinde `http://127.0.0.1/oauth/callback` adresini
   ekleyin (portaldaki kutu `127.0.0.1` kabul etmez) ve `app\src\CloudMicrosoft.cs` içindeki
   `MicrosoftAuth.RedirectUri` değerini `http://127.0.0.1:19150/oauth/callback` yapın.
10. İsteğe bağlı, iş hesapları için: **Branding & properties** → yayımcı etki alanı. Doğrulanmış yayımcı olmadan bazı
    kuruluşlar uygulamanın bir yönetici tarafından onaylanmasını ister.
11. Derleyin, **Yedekler** → **Bulut hesapları** → OneDrive ile kişisel bir hesapla ve olabiliyorsa bir iş hesabıyla
    oturum açın, sunucuyu bir kez kapatın ve OneDrive'da `Uygulamalar\Minecraft Server Panel` klasörünü kontrol edin.
    `Cloud.cs` dosyasını commit edin.

Microsoft'ta uygulamanın tek bir oturumu geri alması mümkün değildir. Paneldeki **Oturumu kapat** düğmesi sunucu
bilgisayarındaki oturumu siler; izni tamamen kaldırmak için kişisel hesapta https://account.live.com/consent/Manage,
iş ya da okul hesabında https://myapps.microsoft.com kullanılır.

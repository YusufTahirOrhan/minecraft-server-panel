# İnternetten katılım (playit.gg) – yardımcı fonksiyonlar ve kurulum işlemleri.
# İki kullanımı var:
#  1) sunucu-host.ps1 ve kapat.ps1 bu dosyayı yükler (dot-source): yalnızca fonksiyonlar tanımlanır; yüklerken hiçbir
#     dosya, mutex, süreç ya da ağ işlemi yapılmaz.
#  2) Panel gizli olarak çalıştırır (sunucu da tünel için):
#       powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File internet.ps1 -Islem Indir|Bagla|Sifirla|Tunel
#     Indir / Bagla / Sifirla ilerlemesini kurulum.json'a yazar (panel okur). Çıkış kodu: 0 tamam, 1 hata ya da iptal,
#     3 başka bir internet işlemi sürüyor (hiçbir şey yazılmaz).
#     Tunel yalnızca sunucu (sunucu-host.ps1) tarafından başlatılır; kurulum.json'a yazmaz, sonucu internet.json'a yazar.
#     Çıkış kodu: 0 tünel kimliği biliniyor, 2 playit.gg reddetti (RedMesaji + Reddedildi), 1 başka sorun (ağ vb.).
# Gizli ajan anahtarı (playit.toml) ile hesap bağlama kodu ve bağlantısı hiçbir loga, JSON dosyasına ya da komut
# satırına yazılmaz (bağlantı yalnızca bağlama sürerken kurulum.json'daki Baglanti alanındadır).
param([string]$Islem)

if (-not (Get-Command -Name 'Yonetim-Ayarlari' -CommandType Function -ErrorAction SilentlyContinue)) {
  . (Join-Path $PSScriptRoot 'ortak.ps1')
}

# ---------------------------------------------------------------- Metinler

# Kullanıcıya gösterilen metinler geçerli dildedir (Dil-Metni, ortak.ps1); dosyalara yazılmış olanlar yazıldıkları dilde kalır.
function Internet-Metni([string]$ad) {
  switch ($ad) {
    'ag'         { return (Dil-Metni "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin." "Could not reach playit.gg; check your internet connection.") }
    'site'       { return (Dil-Metni "Tüneli playit.gg sitesinden oluşturun: açılan sayfada Minecraft Bedrock > 'Bedrock Dedicated Server' seçip yerel bağlantı noktasını 19132 yapın. Oluşunca adres burada kendiliğinden görünür." "Create the tunnel on the playit.gg website: on the page that opens, choose Minecraft Bedrock > 'Bedrock Dedicated Server' and set the local port to 19132. Once it exists, the address shows up here automatically.") }
    'gecersiz'   { return (Dil-Metni "playit bağlantısı artık geçerli değil (bu bilgisayar playit.gg hesabından silinmiş olabilir). Panelde 'Bağlantıyı kaldır', ardından 'playit.gg hesabına bağla' ile yeniden bağlayın." "The playit link is no longer valid (this computer may have been removed from the playit.gg account). In the panel, press 'Unlink', then 'Link' to link it again.") }
    'kurulum'    { return (Dil-Metni 'playit kurulumu tamamlanmamış; panelden tamamlayın.' 'The playit setup is not finished; finish it in the panel.') }
    'tasima'     { return (Dil-Metni 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).' 'Online play does not work with this server setting (server.properties: transport must be nethernet).') }
    'sunucuHata' { return (Dil-Metni 'playit.gg şu an isteği işleyemedi; biraz sonra yeniden denenecek.' 'playit.gg could not handle the request right now; it will be retried shortly.') }
    'sinir'      { return (Dil-Metni 'playit.gg hesabınızdaki ajan sınırı dolu. playit.gg/account/agents sayfasından kullanmadığınız kayıtları silin.' 'Your playit.gg account has reached its agent limit. Delete the ones you no longer use at playit.gg/account/agents.') }
  }
  return $null
}

# playit.gg'nin tünel retlerini (TunnelCreateErrorV1 adları ya da AuthError iletileri) kullanıcı metnine çevirir.
# Dönen: @{ Mesaj = <geçerli dilde metin>; WebSitesiGerekli = <tünel playit.gg sitesinden oluşturulmalı mı> }
function Red-Mesaji([string]$kod) {
  if ($kod -ceq 'RequiresVerifiedAccount') {
    $m = Dil-Metni "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın." "Your playit.gg account's email address is not verified. Verify it with the link in the email playit.gg sent you, then press 'Try again'."; $s = $false
  } elseif (@('AccountTunnelLimitReached', 'AccountUnassignedTunnelLimitReached') -ccontains $kod) {
    $m = Dil-Metni "playit.gg hesabınızdaki tünel sınırı dolu. playit.gg/account/tunnels sayfasından kullanmadığınız tünelleri silip 'Yeniden dene'ye basın." "Your playit.gg account has reached its tunnel limit. Delete the tunnels you no longer use at playit.gg/account/tunnels, then press 'Try again'."; $s = $false
  } elseif (@('RequiresPlayitPremium', 'RegionRequiresPlayitPremium', 'PublicPortRequiresPlayitPremium') -ccontains $kod) {
    $m = Dil-Metni 'playit.gg bu tünel için ücretli plan istiyor.' 'playit.gg requires a paid plan for this tunnel.'; $s = $true
  } elseif (@('AgentVersionTooOld', 'AgentVersionUnknown', 'InvalidTunnelConfig') -ccontains $kod) {
    $m = Dil-Metni "playit.gg bu araç sürümünü henüz kabul etmedi; birkaç dakika sonra 'Yeniden dene'ye basın. Sorun sürerse panelin yeni sürümü gerekir." "playit.gg does not accept this agent version yet; press 'Try again' in a few minutes. If the problem continues, a newer version of the panel is needed."; $s = $false
  } elseif (@('InvalidAgentKey', 'NoLongerValid') -ccontains $kod) {
    $m = Internet-Metni 'gecersiz'; $s = $false
  } else {
    # AgentNotSelfManaged, SelfManagedAgentCanOnlyAffectSelf ve diğer tüm retler: tünel siteden oluşturulur.
    $m = Internet-Metni 'site'; $s = $true
  }
  return @{ Mesaj = $m; WebSitesiGerekli = $s }
}

# Başarısız bir Playit-Api sonucunu sınıflandırır.
# Kod 2 = playit.gg reddetti (Reddedildi yazılır); Kod 1 = geçici sorun (ağ, 429, sunucu hatası).
function Api-Sonucu-Yorumla($r) {
  $tur = [string]$r.Durum
  if ($tur -eq 'fail') {
    $red = Red-Mesaji ([string]$r.Veri)
    return @{ Kod = 2; Mesaj = $red.Mesaj; WebSitesiGerekli = [bool]$red.WebSitesiGerekli; Neden = (Api-Sorun-Ozeti $r) }
  }
  if ($tur -eq 'error') {
    $hataTuru = ''; $ileti = ''
    if ($r.Veri -and $r.Veri -isnot [string]) { $hataTuru = [string]$r.Veri.type; $ileti = [string]$r.Veri.message }
    if ($hataTuru -eq 'internal') { return @{ Kod = 1; Mesaj = (Internet-Metni 'sunucuHata'); WebSitesiGerekli = $false; Neden = 'internal' } }
    $red = Red-Mesaji $ileti
    return @{ Kod = 2; Mesaj = $red.Mesaj; WebSitesiGerekli = [bool]$red.WebSitesiGerekli; Neden = (Api-Sorun-Ozeti $r) }
  }
  # Yanıt hiç gelmediyse ağ sorunu; geldi ama okunamadıysa (429, 5xx, HTML) playit.gg tarafında geçici sorun.
  if ([int]$r.Kod -gt 0) { return @{ Kod = 1; Mesaj = (Internet-Metni 'sunucuHata'); WebSitesiGerekli = $false; Neden = (Api-Sorun-Ozeti $r) } }
  return @{ Kod = 1; Mesaj = (Internet-Metni 'ag'); WebSitesiGerekli = $false; Neden = (Api-Sorun-Ozeti $r) }
}

# Bir Playit-Api sonucunun loga yazılabilecek kısa özeti: yalnızca durum, enum adı / hata türü ya da HTTP kodu
# (API'nin serbest metinleri ve istek içerikleri loga girmez). Tek istisna: yalnızca harf kelimeleri ve küçük
# sayılardan oluşan hata açıklamaları (ör. "Agent version must be at most 30 characters"); anahtar, kod ya da
# bağlantı bu kalıba uymaz.
function Api-Sorun-Ozeti($r) {
  $s = [string]$r.Durum
  if ($r.Veri -is [string]) {
    if ([string]$r.Veri -cmatch '^[A-Za-z][A-Za-z0-9 ]{0,60}$') { $s += ' ' + [string]$r.Veri }
  } elseif ($r.Veri) {
    $tur = [string]$r.Veri.type
    $ileti = [string]$r.Veri.message
    if ($tur -cmatch '^[a-z-]{1,30}$') { $s += ' ' + $tur }
    if ($ileti -cmatch '^[A-Za-z]{1,60}$') { $s += ' ' + $ileti }
    elseif ($ileti.Length -le 120 -and $ileti -cmatch '^[A-Za-z]+( ([A-Za-z]+|[0-9]{1,4}))+$' -and $ileti -cnotmatch '[A-Fa-f]{10,}') { $s += ': ' + $ileti }
  }
  if ([int]$r.Kod -gt 0) { $s += ' (HTTP ' + [int]$r.Kod + ')' }
  return $s
}

# ---------------------------------------------------------------- Dosyalar

function Internet-Log([string]$m) {
  try {
    if (-not (Test-Path -LiteralPath $InternetLoglar)) { New-Item -ItemType Directory -Path $InternetLoglar -Force | Out-Null }
    if ((Test-Path -LiteralPath $InternetLog) -and (Get-Item -LiteralPath $InternetLog).Length -gt 1MB) {
      Move-Item -LiteralPath $InternetLog -Destination ($InternetLog + '.1') -Force
    }
    $satir = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' [' + [string]$InternetEtiketi + '] ' + $m + "`r`n"
    [IO.File]::AppendAllText($InternetLog, $satir, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

# Geçici dosyayı hedefin yerine koyar (aynı klasörde; varsa eskisinin yerine atomik olarak).
function Internet-Yerine-Koy([string]$gecici, [string]$hedef) {
  for ($i = 0; ; $i++) {
    try {
      # [NullString]::Value: PowerShell $null'ı string parametresine "" olarak geçirir; Replace gerçek null ister.
      if ([IO.File]::Exists($hedef)) { [IO.File]::Replace($gecici, $hedef, [NullString]::Value) } else { [IO.File]::Move($gecici, $hedef) }
      return
    } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
  }
}

# JSON dosyasını UTF-8 (BOM'suz) olarak atomik yazar (geçici dosya + yer değiştirme). Hata olursa fırlatır.
function Internet-Json-Yaz([string]$yol, $nesne) {
  $klasor = Split-Path -Parent $yol
  if (-not (Test-Path -LiteralPath $klasor)) { New-Item -ItemType Directory -Path $klasor -Force | Out-Null }
  $gecici = $yol + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  try {
    [IO.File]::WriteAllText($gecici, (ConvertTo-Json -InputObject $nesne -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    Internet-Yerine-Koy $gecici $yol
  } finally {
    if ([IO.File]::Exists($gecici)) { Remove-Item -LiteralPath $gecici -Force -ErrorAction SilentlyContinue }
  }
}

function Internet-Json-Oku([string]$yol) {
  if (-not (Test-Path -LiteralPath $yol)) { return $null }
  for ($i = 0; $i -lt 5; $i++) {
    try {
      $metin = [IO.File]::ReadAllText($yol, [Text.Encoding]::UTF8)
      if ([string]::IsNullOrWhiteSpace($metin)) { return $null }
      return (ConvertFrom-Json -InputObject $metin)
    } catch { Start-Sleep -Milliseconds 50 }
  }
  return $null
}

function Internet-Durumu-Bos {
  [ordered]@{ AgentId = $null; TunelId = $null; SonAdres = $null; SonAdresZamani = $null; Reddedildi = $null; RedMesaji = $null; SonDeneme = $null; WebSitesiGerekli = $false }
}

# internet.json (gizli olmayan durum). Dosya yoksa ya da bozuksa varsayılanlar; hiç hata fırlatmaz.
function Internet-Durumu {
  $d = Internet-Durumu-Bos
  try {
    $j = Internet-Json-Oku $InternetDosya
    if ($j -is [Management.Automation.PSCustomObject]) {
      foreach ($k in @($d.Keys)) {
        $p = $j.PSObject.Properties[$k]
        if (-not $p -or $null -eq $p.Value) { continue }
        if ($k -eq 'WebSitesiGerekli') { if ($p.Value -is [bool]) { $d[$k] = [bool]$p.Value } }
        elseif ($p.Value -is [string] -and $p.Value.Length -gt 0) { $d[$k] = [string]$p.Value }
      }
    }
  } catch { }
  return $d
}

function Internet-Durumu-Yaz($d) { Internet-Json-Yaz $InternetDosya $d }

# kurulum.json: son kurulum işleminin ilerlemesi. Baglanti (hesap bağlama adresi) yalnızca bağlama sürerken doludur.
# Yazılamazsa işlem durmaz (yalnızca loglanır).
function Kurulum-Yaz([string]$islem, [string]$asama, $adim, $baglanti, $mesaj) {
  $k = [ordered]@{
    Islem    = $islem
    Pid      = $PID
    Asama    = $asama
    Adim     = $(if ([string]::IsNullOrEmpty([string]$adim)) { $null } else { [string]$adim })
    Baglanti = $(if ([string]::IsNullOrEmpty([string]$baglanti)) { $null } else { [string]$baglanti })
    Mesaj    = $(if ([string]::IsNullOrEmpty([string]$mesaj)) { $null } else { [string]$mesaj })
    Zaman    = (Get-Date).ToString('s')
  }
  try { Internet-Json-Yaz $KurulumDosya $k } catch { Internet-Log ((Dil-Metni 'UYARI: kurulum.json yazılamadı: ' 'WARNING: could not write kurulum.json: ') + $_.Exception.Message) }
}

# ---------------------------------------------------------------- Gizli anahtar (playit.toml)

function Anahtar-Gecerli($hex) {
  if ($hex -isnot [string]) { return $false }
  return ($hex.Length -ge 2 -and $hex.Length -le 1024 -and ($hex.Length % 2) -eq 0 -and $hex -cmatch '^[0-9a-fA-F]+$')
}

# playit.toml'den anahtarı okur (TOML biçimi ya da düz onaltılık). Yoksa ya da geçersizse $null.
function Anahtar-Oku {
  try {
    if (-not (Test-Path -LiteralPath $PlayitToml)) { return $null }
    $metin = [IO.File]::ReadAllText($PlayitToml, [Text.Encoding]::UTF8).Trim()
    $hex = $null
    if ($metin -cmatch '(?m)^\s*secret_key\s*=\s*"([0-9a-fA-F]+)"\s*$') { $hex = $Matches[1] }
    elseif (Anahtar-Gecerli $metin) { $hex = $metin }
    if (Anahtar-Gecerli $hex) { return $hex }
  } catch { }
  return $null
}

# Tam olarak şu baytları yazar: secret_key = "<hex>" + LF (ASCII, BOM yok), geçici dosya + yer değiştirme ile.
function Anahtar-Yaz([string]$hex) {
  if (-not (Anahtar-Gecerli $hex)) { throw (Dil-Metni 'Geçersiz anahtar biçimi.' 'Invalid key format.') }
  if (-not (Test-Path -LiteralPath $InternetVeri)) { New-Item -ItemType Directory -Path $InternetVeri -Force | Out-Null }
  $gecici = $PlayitToml + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  try {
    [IO.File]::WriteAllBytes($gecici, [Text.Encoding]::ASCII.GetBytes('secret_key = "' + $hex + '"' + "`n"))
    Internet-Yerine-Koy $gecici $PlayitToml
  } finally {
    if ([IO.File]::Exists($gecici)) { Remove-Item -LiteralPath $gecici -Force -ErrorAction SilentlyContinue }
  }
}

# Hesap bağlama kodu: 8 rastgele bayt = 16 küçük harfli onaltılık karakter.
function Talep-Kodu {
  $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
  $b = New-Object byte[] 8
  try { $rng.GetBytes($b) } finally { $rng.Dispose() }
  return (-join ($b | ForEach-Object { $_.ToString('x2') }))
}

# ---------------------------------------------------------------- Sunucu ayarları

# server.properties'te transport nethernet dışında bir değerse kullanıcı metni, uygunsa $null.
function Tasima-Denetle {
  $t = Ayar-Oku 'transport'
  if ($null -ne $t -and $t.Trim().Length -gt 0 -and $t.Trim() -ine 'nethernet') { return (Internet-Metni 'tasima') }
  return $null
}

function Sunucu-Portu {
  $v = Ayar-Oku 'server-port'
  $n = 0
  if ($v -and [int]::TryParse($v.Trim(), [ref]$n) -and $n -ge 1 -and $n -le 65535) { return $n }
  return 19132
}

# ---------------------------------------------------------------- Adres ve tünel seçimi (yan etkisiz)

# Oyuncuların yazacağı sunucu adresi: display_address'in sonundaki ":<sayı>" atılır (bağlantı noktası her zaman 19132).
function Adres-Ayikla($goruntu) {
  if ([string]::IsNullOrWhiteSpace([string]$goruntu)) { return $null }
  $a = ([string]$goruntu).Trim()
  if ($a -match '^\[([^\]]+)\](:\d+)?$') { return $Matches[1] }   # [IPv6]:port -> IPv6
  if (($a.Split(':').Count - 1) -ge 2) { return $a }                 # köşeli parantezsiz IPv6: olduğu gibi
  return ($a -replace ':\d+$', '')
}

function Tunel-Ajan-Kimligi($t) {
  $o = $t.origin
  if (-not $o) { return $null }
  foreach ($ic in @($o.details, $o.data)) {
    if ($ic -and $ic -isnot [string] -and $ic.agent_id) { return [string]$ic.agent_id }
  }
  return $null
}

function Tunel-Yerel-Portu($t) {
  $o = $t.origin
  if (-not $o) { return $null }
  foreach ($ic in @($o.details, $o.data)) {
    if (-not $ic -or $ic -is [string]) { continue }
    if ($null -ne $ic.local_port -and ([string]$ic.local_port) -match '^\d+$') { return [int]$ic.local_port }
    foreach ($ayar in @($ic.config_data, $ic.config)) {
      if (-not $ayar -or $ayar -is [string]) { continue }
      foreach ($f in @($ayar.fields)) {
        if ($f -and [string]$f.name -eq 'local_port' -and ([string]$f.value) -match '^\d+$') { return [int]$f.value }
      }
    }
  }
  return $null
}

# /v1/tunnels/list yanıtındaki tünellerden bizimkini seçer: tür nethernet-with-signaling, köken ajanı bizim ajan;
# yerel bağlantı noktası sunucununkiyle aynı olan tercih edilir. Yoksa $null.
function Tunel-Bul($tuneller, [string]$agentId, [int]$port) {
  if ([string]::IsNullOrEmpty($agentId)) { return $null }
  $aday = $null
  foreach ($t in @($tuneller)) {
    if (-not $t -or $t -is [string]) { continue }
    if ([string]$t.tunnel_type -ne 'nethernet-with-signaling') { continue }
    $a = Tunel-Ajan-Kimligi $t
    if (-not $a -or $a -ine $agentId) { continue }
    if ((Tunel-Yerel-Portu $t) -eq $port) { return $t }
    if (-not $aday) { $aday = $t }
  }
  return $aday
}

# get_state tünellerinden bizimkini seçer: önce kimliği internet.json TunelId olan, yoksa hedefi 127.0.0.1:<port> olan.
function Tunel-Sec($tuneller, $tunelId, [int]$port) {
  $liste = @($tuneller | Where-Object { $_ -and $_ -isnot [string] })
  if (-not [string]::IsNullOrEmpty([string]$tunelId)) {
    foreach ($t in $liste) { if ([string]$t.id -ieq [string]$tunelId) { return $t } }
  }
  $hedef = '127.0.0.1:' + $port
  foreach ($t in $liste) { if ([string]$t.destination -eq $hedef) { return $t } }
  return $null
}

# Hazırlanan (pending) tünellerden bizimkini seçer: yalnızca kimliği internet.json TunelId olan. TunelId bilinmiyorsa
# $null (hesaptaki başka bir tünel bizimki sayılmaz; tünel alt süreci listeye bakıp kimliği kaydeder).
function Bekleyen-Sec($bekleyenler, $tunelId) {
  if ([string]::IsNullOrEmpty([string]$tunelId)) { return $null }
  foreach ($b in @($bekleyenler | Where-Object { $_ -and $_ -isnot [string] })) { if ([string]$b.id -ieq [string]$tunelId) { return $b } }
  return $null
}

# Gösterilecek ilk önemli playit duyurusu (önce Critical, sonra High); yoksa $null.
function Uyari-Sec($uyarilar) {
  foreach ($oncelik in 'Critical', 'High') {
    foreach ($u in @($uyarilar)) {
      if ($u -and $u -isnot [string] -and [string]$u.priority -eq $oncelik -and -not [string]::IsNullOrWhiteSpace([string]$u.message)) { return [string]$u.message }
    }
  }
  return $null
}

# /v1/tunnels/create gövdesi. Yeni biçim playit.gg sitesinin kendi isteğidir; eski biçim yalnızca "validation"
# hatasında bir kez denenir.
function Tunel-Govdesi([string]$agentId, [int]$port, [bool]$eskiBicim) {
  $origin = [ordered]@{ type = 'agent'; data = [ordered]@{ agent_id = $agentId; config = [ordered]@{ fields = @(
          [ordered]@{ name = 'local_ip'; value = '127.0.0.1' },
          [ordered]@{ name = 'local_port'; value = [string]$port },
          [ordered]@{ name = 'route_udp_to_outgoing_ip4'; value = 'true' }) } } }
  if ($eskiBicim) {
    return [ordered]@{
      ports       = [ordered]@{ type = 'tunnel-type'; details = 'nethernet-with-signaling' }
      origin      = $origin
      enabled     = $true
      alloc       = [ordered]@{ type = 'region'; details = [ordered]@{ region = 'global'; port = $null } }
      name        = $PlayitTunelAdi
      firewall_id = $null
    }
  }
  return [ordered]@{
    name     = $PlayitTunelAdi
    protocol = [ordered]@{ type = 'tunnel-type'; details = 'nethernet-with-signaling' }
    origin   = $origin
    endpoint = [ordered]@{ type = 'region'; details = [ordered]@{ region = 'global'; port = $null } }
    enabled  = $true
  }
}

# ---------------------------------------------------------------- playit.gg API

# api.playit.gg'ye POST (JSON). Dönen: @{ Durum = 'success'|'fail'|'error'|'ag'; Veri = <data>; Kod = <HTTP durum kodu> }.
# HTTP ya da ağ hatalarında hata fırlatmaz ('ag'; 429 da 'ag'). Gövde ve anahtar loglanmaz.
function Playit-Api([string]$yol, $govde, [string]$anahtar) {
  $sonuc = @{ Durum = 'ag'; Veri = 'baglanti'; Kod = 0 }
  try {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }
    if ($null -eq $govde) { $metin = '{}' }
    elseif ($govde -is [string]) { $metin = $govde }
    else { $metin = ConvertTo-Json -InputObject $govde -Depth 10 -Compress }
    $bayt = (New-Object System.Text.UTF8Encoding($false)).GetBytes($metin)
    $istek = [Net.HttpWebRequest]([Net.WebRequest]::Create($PlayitApi + $yol))
    $istek.Method = 'POST'
    $istek.ContentType = 'application/json'
    $istek.Accept = 'application/json'
    $istek.UserAgent = 'BedrockServerPanel/2.1'
    $istek.Timeout = 20000
    $istek.ReadWriteTimeout = 20000
    $istek.AllowAutoRedirect = $false
    try { $istek.ServicePoint.Expect100Continue = $false } catch { }   # gövde beklemeden gönderilir
    if (-not [string]::IsNullOrEmpty($anahtar)) { $istek.Headers['Authorization'] = 'Agent-Key ' + $anahtar }
    $istek.ContentLength = $bayt.Length
    $akis = $istek.GetRequestStream()
    try { $akis.Write($bayt, 0, $bayt.Length) } finally { $akis.Dispose() }
    $yanit = $null
    try { $yanit = $istek.GetResponse() }
    catch {
      $ex = $_.Exception
      while ($ex -and $ex -isnot [Net.WebException]) { $ex = $ex.InnerException }
      if ($ex -and $ex.Response) { $yanit = $ex.Response } else { $sonuc.Veri = 'baglanti'; return $sonuc }
    }
    $govdeMetni = ''
    try {
      $sonuc.Kod = [int]$yanit.StatusCode
      $okuyucu = New-Object System.IO.StreamReader($yanit.GetResponseStream(), (New-Object System.Text.UTF8Encoding($false)))
      try { $govdeMetni = $okuyucu.ReadToEnd() } finally { $okuyucu.Dispose() }
    } finally { $yanit.Close() }
    if ($sonuc.Kod -eq 429) { $sonuc.Veri = 'TooManyRequests'; return $sonuc }
    $j = $null
    try { $j = ConvertFrom-Json -InputObject $govdeMetni } catch { }
    if ($j -is [Management.Automation.PSCustomObject] -and @('success', 'fail', 'error') -ccontains [string]$j.status) {
      $sonuc.Durum = [string]$j.status
      $sonuc.Veri = $j.data
    } else {
      $sonuc.Veri = 'HTTP ' + $sonuc.Kod
    }
    return $sonuc
  } catch {
    return $sonuc
  }
}

# ---------------------------------------------------------------- playitd IPC (adlandırılmış kanal, sürüm 3)

function Ipc-Satir-Oku($okuyucu, [datetime]$bitis) {
  $kalan = [int][math]::Min(2000, ($bitis - (Get-Date)).TotalMilliseconds)
  if ($kalan -le 0) { return $null }
  $gorev = $okuyucu.ReadLineAsync()
  if (-not $gorev.Wait($kalan)) { return $null }
  $satir = $gorev.Result
  if ([string]::IsNullOrWhiteSpace($satir)) { return $null }
  return (ConvertFrom-Json -InputObject $satir)
}

# Tek bir IPC isteği (ör. 'get_state', 'stop'): yanıtın data.response nesnesini döndürür, olmazsa $null.
# Süre sınırlı (bağlanma 1 sn; merhaba + yanıt toplam en çok 3 sn, her satır en çok 2 sn); hiç hata fırlatmaz.
function Playit-Ipc([string]$tur) {
  if ($tur -cnotmatch '^[a-z_]{1,40}$') { return $null }
  $boru = $null; $okuyucu = $null; $yazici = $null
  try {
    $boru = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PlayitBoruAdi, [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
    $boru.Connect(1000)
    $kodlama = New-Object System.Text.UTF8Encoding($false)   # BOM ilk isteği bozar
    $okuyucu = New-Object System.IO.StreamReader($boru, $kodlama, $false, 4096, $true)
    $yazici = New-Object System.IO.StreamWriter($boru, $kodlama, 1024, $true)
    $yazici.NewLine = "`n"
    $yazici.AutoFlush = $true
    $bitis = (Get-Date).AddMilliseconds(3000)
    $merhaba = Ipc-Satir-Oku $okuyucu $bitis
    if ($null -eq $merhaba -or [string]$merhaba.message_kind -ne 'hello') { return $null }
    $surum = $null
    try { $surum = [int]$merhaba.data.protocol.ipc_version } catch { }
    if ($surum -ne 3) { return $null }
    $yazici.WriteLine('{"ipc_version":3,"request_id":1,"request":{"type":"' + $tur + '"}}')
    while ($true) {
      $m = Ipc-Satir-Oku $okuyucu $bitis
      if ($null -eq $m) { return $null }
      if ([string]$m.message_kind -eq 'response' -and $m.data) {
        $kimlik = $m.data.request_id
        if ($null -eq $kimlik -or [string]$kimlik -eq '1') { return $m.data.response }
      }
    }
  } catch {
    return $null
  } finally {
    foreach ($n in @($okuyucu, $yazici, $boru)) { if ($n) { try { $n.Dispose() } catch { } } }
  }
}

# get_state özeti: @{ Durum = <running|starting|waiting_for_secret|has_invalid_secret|disabled_over_limit|error|stopping|ipc_hata>;
#   Tuneller = @(); Bekleyen = @(); Uyarilar = @(); AgentId; Hata = @{ Kod; Mesaj } | $null }. Ulaşılamazsa $null.
function Playit-Durum {
  $y = Playit-Ipc 'get_state'
  if ($null -eq $y) { return $null }
  $s = @{ Durum = $null; Tuneller = @(); Bekleyen = @(); Uyarilar = @(); AgentId = $null; Hata = $null }
  if ([string]$y.type -eq 'error') {
    $s.Durum = 'ipc_hata'
    if ($y.data -and $y.data -isnot [string]) { $s.Hata = @{ Kod = [string]$y.data.code; Mesaj = [string]$y.data.message } }
    return $s
  }
  if ([string]$y.type -ne 'state' -or -not $y.data -or $y.data -is [string]) { return $null }
  $s.Durum = [string]$y.data.state
  $v = $y.data.data
  if ($v -and $v -isnot [string]) {
    if ($s.Durum -eq 'running') {
      $s.Tuneller = @($v.tunnels | Where-Object { $_ })
      $s.Bekleyen = @($v.pending_tunnels | Where-Object { $_ })
      $s.Uyarilar = @($v.notices | Where-Object { $_ })
      if ($v.agent_id) { $s.AgentId = [string]$v.agent_id }
    } elseif ($null -ne $v.code) {
      $s.Hata = @{ Kod = [string]$v.code; Mesaj = [string]$v.message }
    }
  }
  return $s
}

# playit kanalı (kullanıcıya özel ad) şu an bir playitd'de açık mı? Kanal yoksa en çok yaklaşık 300 ms sürer.
# Meşgul ya da erişilemeyen (ör. yönetici olarak çalışan) kanal da "var" sayılır. Hiç hata fırlatmaz.
function Playit-Boru-Var {
  $boru = $null
  try {
    $boru = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PlayitBoruAdi, [System.IO.Pipes.PipeDirection]::InOut)
    $boru.Connect(300)
    return $true
  } catch {
    $e = $_.Exception
    while ($e.InnerException -and ($e -is [System.Management.Automation.MethodInvocationException] -or $e -is [System.Management.Automation.RuntimeException])) { $e = $e.InnerException }
    return ($e -is [System.UnauthorizedAccessException] -or $e -is [System.IO.IOException])
  } finally {
    if ($boru) { try { $boru.Dispose() } catch { } }
  }
}

# Bu kurulumun çalışan playitd süreçlerini durdurur: IPC 'stop', en çok $beklemeMs bekleme, sonra yola göre sonlandırma.
# Yola uyan süreç yoksa kanala bakar: başka bir klasörden kalmış bir playitd kanalı tutuyorsa (yenisi başlayamaz)
# ona da IPC 'stop' gönderilir ve kanal kapanana dek beklenir. Dönen: durdurulan (bulunan) süreç sayısı. Hata fırlatmaz.
function Playit-Artiklari-Durdur([int]$beklemeMs = 5000) {
  $liste = @()
  try { $liste = @(Playit-Surecleri) } catch { }
  if ($liste.Count -eq 0) {
    try {
      if (-not (Playit-Boru-Var)) { return 0 }
      if ($null -eq (Playit-Ipc 'stop')) { return 0 }
      $bitis = (Get-Date).AddMilliseconds($beklemeMs)
      while ((Playit-Boru-Var) -and (Get-Date) -lt $bitis) { Start-Sleep -Milliseconds 200 }
      return 1
    } catch { return 0 }
  }
  [void](Playit-Ipc 'stop')
  $bitis = (Get-Date).AddMilliseconds($beklemeMs)
  foreach ($s in $liste) {
    try {
      $kalan = [int][math]::Max(0, ($bitis - (Get-Date)).TotalMilliseconds)
      if (-not $s.WaitForExit($kalan)) { $s.Kill(); [void]$s.WaitForExit(3000) }
    } catch { }
  }
  try { foreach ($s in @(Playit-Surecleri)) { try { $s.Kill(); [void]$s.WaitForExit(3000) } catch { } } } catch { }
  return $liste.Count
}

# ---------------------------------------------------------------- İndirme

function Playit-Arac-Hazir {
  try {
    if (-not (Test-Path -LiteralPath $PlayitExe)) { return $false }
    if ((Get-Item -LiteralPath $PlayitExe).Length -ne $PlayitBoyut) { return $false }
    return ((Get-FileHash -LiteralPath $PlayitExe -Algorithm SHA256).Hash -eq $PlayitSha256)
  } catch { return $false }
}

function Parca-Temizle {
  try { Get-ChildItem -LiteralPath $PlayitKlasor -Filter '*.part' -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue } catch { }
}

# Dosyayı akış hâlinde indirir; ilerlemeyi kurulum.json'a yazar, iptal işaretini denetler.
# Dönen: 'tamam' ya da 'iptal'; ağ/dosya hatasında fırlatır.
function Internet-Indir([string]$adres, [string]$hedef, [long]$boyut) {
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }
  $istek = [Net.HttpWebRequest]([Net.WebRequest]::Create($adres))
  $istek.UserAgent = 'BedrockServerPanel/2.1'
  $istek.Timeout = 20000
  $istek.ReadWriteTimeout = 20000
  $yanit = $istek.GetResponse()
  try {
    $giris = $yanit.GetResponseStream()
    $cikis = New-Object System.IO.FileStream($hedef, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $tampon = New-Object byte[] 65536
      $toplam = [long]0
      $sonYuzde = -1
      $sonDenetim = Get-Date
      while (($n = $giris.Read($tampon, 0, $tampon.Length)) -gt 0) {
        $cikis.Write($tampon, 0, $n)
        $toplam += $n
        if ($toplam -gt ($boyut + 1MB)) { throw (Dil-Metni 'İndirilen dosya beklenenden büyük.' 'The downloaded file is larger than expected.') }
        if (((Get-Date) - $sonDenetim).TotalMilliseconds -ge 500) {
          $sonDenetim = Get-Date
          if (Test-Path -LiteralPath $InternetIptal) { return 'iptal' }
          $yuzde = [int][math]::Min(100, [math]::Floor(100 * $toplam / [math]::Max(1, $boyut)))
          if ($yuzde -ne $sonYuzde) { $sonYuzde = $yuzde; Kurulum-Yaz 'indir' 'calisiyor' ((Dil-Metni 'İndiriliyor… %{0}' 'Downloading… {0}%') -f $yuzde) $null $null }
        }
      }
    } finally { $cikis.Dispose(); $giris.Dispose() }
  } finally { $yanit.Close() }
  return 'tamam'
}

# ---------------------------------------------------------------- İşlemler

function Islem-Indir {
  Kurulum-Yaz 'indir' 'calisiyor' (Dil-Metni 'playit aracı denetleniyor…' 'Checking the playit agent…') $null $null
  if (Playit-Arac-Hazir) {
    Internet-Log (Dil-Metni 'Araç zaten hazır.' 'The agent is already in place.')
    Kurulum-Yaz 'indir' 'tamam' $null $null (Dil-Metni 'playit aracı zaten hazır.' 'The playit agent is already in place.')
    return 0
  }
  if (@(Playit-Surecleri).Count -gt 0) {
    Kurulum-Yaz 'indir' 'hata' $null $null (Dil-Metni 'İnternetten katılım açıkken araç değiştirilemez.' 'The agent cannot be replaced while online play is on.')
    return 1
  }
  $parca = $PlayitExe + '.part'
  try {
    if (-not (Test-Path -LiteralPath $PlayitKlasor)) { New-Item -ItemType Directory -Path $PlayitKlasor -Force | Out-Null }
    Parca-Temizle
    Kurulum-Yaz 'indir' 'calisiyor' (Dil-Metni 'İndiriliyor…' 'Downloading…') $null $null
    Internet-Log ((Dil-Metni 'playitd {0} indiriliyor.' 'Downloading playitd {0}.') -f $PlayitSurum)
    $r = Internet-Indir $PlayitAdres $parca $PlayitBoyut
    if ($r -eq 'iptal') {
      Parca-Temizle
      Remove-Item -LiteralPath $InternetIptal -Force -ErrorAction SilentlyContinue
      Internet-Log (Dil-Metni 'İndirme iptal edildi.' 'Download cancelled.')
      Kurulum-Yaz 'indir' 'iptal' $null $null (Dil-Metni 'İptal edildi.' 'Cancelled.')
      return 1
    }
    Kurulum-Yaz 'indir' 'calisiyor' (Dil-Metni 'Dosya doğrulanıyor…' 'Verifying the file…') $null $null
    $boy = (Get-Item -LiteralPath $parca).Length
    $ozet = (Get-FileHash -LiteralPath $parca -Algorithm SHA256).Hash
    if ($boy -ne $PlayitBoyut -or $ozet -ne $PlayitSha256) {
      Parca-Temizle
      Internet-Log ((Dil-Metni 'Doğrulama başarısız (boyut {0}, SHA-256 {1}).' 'Verification failed (size {0}, SHA-256 {1}).') -f $boy, $ozet)
      Kurulum-Yaz 'indir' 'hata' $null $null (Dil-Metni 'İndirilen dosya doğrulanamadı; güvenlik için kullanılmadı.' 'The downloaded file could not be verified; it was not used, for safety.')
      return 1
    }
    $imza = $null
    try { $imza = Get-AuthenticodeSignature -LiteralPath $parca } catch { }
    $konu = ''
    if ($imza -and $imza.SignerCertificate) { $konu = [string]$imza.SignerCertificate.Subject }
    if ($imza -and [string]$imza.Status -eq 'Valid' -and $konu -match ('(^|,\s*)' + [regex]::Escape($PlayitImzaci) + '\s*(,|$)')) {
      Internet-Log (Dil-Metni 'İmza geçerli (Developed Methods LLC).' 'Signature valid (Developed Methods LLC).')
    } else {
      $d = Dil-Metni 'bilinmiyor' 'unknown'
      if ($imza) { $d = [string]$imza.Status }
      # SHA-256, incelenen sürümün sabitlenmiş özetiyle aynı: dosya o sürümün ta kendisi.
      Internet-Log ((Dil-Metni 'İmza denetimi geçmedi (durum: {0}); SHA-256 sabitlenmiş değerle aynı olduğu için kabul edildi.' 'Signature check did not pass (status: {0}); accepted because the SHA-256 matches the pinned value.') -f $d)
    }
    if (@(Playit-Surecleri).Count -gt 0) {
      Parca-Temizle
      Kurulum-Yaz 'indir' 'hata' $null $null (Dil-Metni 'İnternetten katılım açıkken araç değiştirilemez.' 'The agent cannot be replaced while online play is on.')
      return 1
    }
    Move-Item -LiteralPath $parca -Destination $PlayitExe -Force
    Internet-Log (Dil-Metni 'Araç indirildi ve doğrulandı.' 'Agent downloaded and verified.')
    Kurulum-Yaz 'indir' 'tamam' $null $null ((Dil-Metni 'playit aracı indirildi ve doğrulandı (sürüm {0}).' 'The playit agent was downloaded and verified (version {0}).') -f $PlayitSurum)
    return 0
  } catch {
    Internet-Log ((Dil-Metni 'İndirme başarısız: ' 'Download failed: ') + $_.Exception.Message)
    Parca-Temizle
    Kurulum-Yaz 'indir' 'hata' $null $null (Dil-Metni 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.' 'Could not download the playit agent; check your internet connection and try again.')
    return 1
  }
}

# playit.gg hesabına bağlama: kullanıcı bağlantıyı kendi tarayıcısında açıp onaylar; program /claim/setup ve
# /claim/exchange ile anahtarı alır. Kod, bağlantı ve anahtar loglanmaz.
function Islem-Bagla([int]$aralikMs = 2000, [double]$sureDakika = 15) {
  if (-not (Test-Path -LiteralPath $PlayitExe)) { Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'Önce playit aracını indirin.' 'Download the playit agent first.'); return 1 }
  if (Test-Path -LiteralPath $PlayitToml) { Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'Bu bilgisayar zaten bir playit.gg hesabına bağlı. Önce bağlantıyı kaldırın.' 'This computer is already linked to a playit.gg account. Remove the link first.'); return 1 }
  $adimZiyaret = Dil-Metni "Bağlantıyı açın; playit.gg'ye giriş yapın ya da ücretsiz hesap oluşturun." 'Open the link; sign in to playit.gg or create a free account.'
  $adimOnay = Dil-Metni "playit.gg sayfasında 'Continue' ve ardından 'Add Agent' ile onaylayın." "On the playit.gg page, confirm with 'Continue' and then 'Add Agent'."
  # playit.gg "version" metnini en çok 30 karakter kabul ediyor; daha uzunu "validation" hatasıyla reddediliyor.
  $surum = [string]$PlayitProgramAdi
  if ($surum.Length -gt 30) { $surum = $surum.Substring(0, 30).TrimEnd() }
  $kod = Talep-Kodu
  $adim = $adimZiyaret
  Kurulum-Yaz 'bagla' 'calisiyor' $adim ('https://playit.gg/claim/' + $kod) $null
  $yazilanAdim = $adim
  Internet-Log (Dil-Metni 'Hesap bağlama başladı; tarayıcıda onay bekleniyor.' 'Account linking started; waiting for approval in the browser.')
  $bitis = (Get-Date).AddMinutes($sureDakika)
  $asama = 'setup'
  $sonSorun = $null
  $ardisikSorun = 0        # art arda ulaşılamayan / beklenmedik yanıtlar (3 olunca ekranda söylenir)
  $ulasildi = $false       # playit.gg en az bir kez anlamlı yanıt verdi mi
  $yenilendi = $false      # "Bağlantı yenilendi" notu, kullanıcı yeni bağlantıyı açana dek ekranda kalır
  $ardisikGecersiz = 0     # art arda InvalidCode (kod hep reddediliyorsa sonsuza dek yenilenmez)
  while ($true) {
    if (Test-Path -LiteralPath $InternetIptal) {
      Remove-Item -LiteralPath $InternetIptal -Force -ErrorAction SilentlyContinue
      Internet-Log (Dil-Metni 'Hesap bağlama iptal edildi.' 'Account linking cancelled.')
      Kurulum-Yaz 'bagla' 'iptal' $null $null (Dil-Metni 'İptal edildi.' 'Cancelled.')
      return 1
    }
    if ((Get-Date) -ge $bitis) {
      Internet-Log (Dil-Metni 'Hesap bağlama süresi doldu.' 'Account linking timed out.')
      if ($sonSorun -or -not $ulasildi) { Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyip yeniden deneyin." 'Could not reach playit.gg; check your internet connection and try again.') }
      else { Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'Süre doldu; yeniden deneyin.' 'Time ran out; try again.') }
      return 1
    }
    $sorun = $null
    if ($asama -eq 'setup') {
      $r = Playit-Api '/claim/setup' ([ordered]@{ code = $kod; agent_type = 'self-managed'; version = $surum }) $null
      $deger = [string]$r.Veri
      if ($r.Durum -eq 'success' -or $r.Durum -eq 'fail') { $ulasildi = $true }
      if ($r.Durum -eq 'success') {
        $ardisikGecersiz = 0
        if ($deger -eq 'WaitingForUserVisit') { if (-not $yenilendi) { $adim = $adimZiyaret } }
        elseif ($deger -eq 'WaitingForUser') { $adim = $adimOnay; $yenilendi = $false }
        elseif ($deger -eq 'UserAccepted') { $asama = 'exchange'; $yenilendi = $false; Internet-Log (Dil-Metni 'Onay verildi; anahtar alınıyor.' 'Approved; fetching the key.') }
        elseif ($deger -eq 'UserRejected') {
          Internet-Log (Dil-Metni 'playit.gg sayfasında onay verilmedi.' 'Approval was declined on the playit.gg page.')
          Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni "playit.gg'de onay verilmedi." 'Approval was declined on playit.gg.')
          return 1
        }
      } elseif ($r.Durum -eq 'fail' -and ($deger -eq 'InvalidCode' -or $deger -eq 'CodeExpired')) {
        if ($deger -eq 'InvalidCode') { $ardisikGecersiz++ } else { $ardisikGecersiz = 0 }
        if ($ardisikGecersiz -ge 3) {
          Internet-Log (Dil-Metni 'playit.gg bağlama kodunu art arda kabul etmedi (InvalidCode).' 'playit.gg rejected the link code several times in a row (InvalidCode).')
          Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'playit.gg bağlama kodunu kabul etmedi; yeniden deneyin.' 'playit.gg did not accept the link code; try again.')
          return 1
        }
        $kod = Talep-Kodu
        $yenilendi = $true
        $adim = Dil-Metni 'Bağlantı yenilendi; yeni bağlantıyı açın.' 'The link was renewed; open the new link.'
        Kurulum-Yaz 'bagla' 'calisiyor' $adim ('https://playit.gg/claim/' + $kod) $null
        $yazilanAdim = $adim
        Internet-Log ((Dil-Metni 'Bağlama kodu yenilendi ({0}).' 'Link code renewed ({0}).') -f $deger)
      } elseif ($r.Durum -eq 'fail' -or ($r.Durum -eq 'error' -and [string]$r.Veri.type -cne 'internal')) {
        # Kalıcı ret (ör. doğrulama hatası): beklemek düzeltmez; bağlantı ekranda bekliyormuş gibi kalmasın.
        Internet-Log ((Dil-Metni 'playit.gg bağlama isteğini reddetti ({0}).' 'playit.gg rejected the link request ({0}).') -f (Api-Sorun-Ozeti $r))
        Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'playit.gg bağlama isteğini kabul etmedi. Biraz sonra yeniden deneyin; düzelmezse uygulamanın güncel sürümünü kurun.' 'playit.gg did not accept the link request. Try again a little later; if that does not help, install the latest version of the app.')
        return 1
      } else {
        $sorun = 'setup ' + (Api-Sorun-Ozeti $r)
      }
    }
    if ($asama -eq 'exchange') {
      $r = Playit-Api '/claim/exchange' ([ordered]@{ code = $kod }) $null
      $deger = ''
      if ($r.Veri -is [string]) { $deger = [string]$r.Veri }
      if ($r.Durum -eq 'success' -or $r.Durum -eq 'fail') { $ulasildi = $true }
      if ($r.Durum -eq 'success') {
        $anahtar = $null
        if ($r.Veri -and $r.Veri -isnot [string]) { $anahtar = [string]$r.Veri.secret_key }
        if (-not (Anahtar-Gecerli $anahtar)) {
          Internet-Log (Dil-Metni 'playit.gg geçersiz biçimde bir anahtar döndürdü.' 'playit.gg returned a key in an invalid format.')
          Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'Onay tamamlanamadı; yeniden deneyin.' 'Approval could not be completed; try again.')
          return 1
        }
        Anahtar-Yaz $anahtar
        $ic = Internet-Durumu-Bos
        try {
          # En iyi çaba: ajan kimliği ve kendi tünelini oluşturma izni.
          $rd = Playit-Api '/v1/agents/rundata' @{} $anahtar
          if ($rd.Durum -eq 'success' -and $rd.Veri -and $rd.Veri -isnot [string]) {
            if ($rd.Veri.agent_id) { $ic.AgentId = [string]$rd.Veri.agent_id }
            if ($rd.Veri.permissions -and $rd.Veri.permissions.is_self_managed -eq $false) {
              $ic.WebSitesiGerekli = $true
              Internet-Log (Dil-Metni 'Bu ajan kendi tünelini oluşturamıyor; tünel playit.gg sitesinden oluşturulacak.' 'This agent cannot create its own tunnel; the tunnel will be created on the playit.gg website.')
            }
          }
        } catch { }
        try { Internet-Durumu-Yaz $ic } catch { Internet-Log ((Dil-Metni 'UYARI: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
        Internet-Log (Dil-Metni 'playit.gg hesabına bağlandı.' 'Linked to the playit.gg account.')
        Kurulum-Yaz 'bagla' 'tamam' $null $null (Dil-Metni "playit.gg hesabına bağlandı. Şimdi 'İnternetten katılım'ı açabilirsiniz; tünel, sunucu açıkken ilk seferde oluşturulur." "Linked to the playit.gg account. You can now turn on 'Online play'; the tunnel is created the first time the server is running.")
        return 0
      } elseif ($r.Durum -eq 'fail' -and ($deger -eq 'NotAccepted' -or $deger -eq 'NotSetup')) {
        # onay henüz işlenmedi: beklemeye devam
      } elseif ($r.Durum -eq 'fail' -or ($r.Durum -eq 'error' -and [string]$r.Veri.type -cne 'internal')) {
        Internet-Log ((Dil-Metni 'Anahtar alınamadı ({0}).' 'Could not get the key ({0}).') -f (Api-Sorun-Ozeti $r))
        Kurulum-Yaz 'bagla' 'hata' $null $null (Dil-Metni 'Onay tamamlanamadı; yeniden deneyin.' 'Approval could not be completed; try again.')
        return 1
      } else {
        $sorun = 'exchange ' + (Api-Sorun-Ozeti $r)
      }
    }
    if ($sorun -and $sorun -cne $sonSorun) { Internet-Log ((Dil-Metni 'playit.gg yanıtı beklenmedik ya da ulaşılamadı ({0}); yeniden deneniyor.' 'Unexpected or no response from playit.gg ({0}); retrying.') -f $sorun) }
    $sonSorun = $sorun
    if ($sorun) { $ardisikSorun++ } else { $ardisikSorun = 0 }
    # Art arda üç sorunlu yanıtta (yaklaşık 6 sn) ekranda söylenir; bağlantı kalır, bir yanıt gelince adım geri gelir.
    $gosterilen = $adim
    if ($ardisikSorun -ge 3) { $gosterilen = Dil-Metni "playit.gg'ye ulaşılamıyor; yeniden deneniyor…" 'Cannot reach playit.gg; retrying…' }
    if ($gosterilen -cne $yazilanAdim) {
      Kurulum-Yaz 'bagla' 'calisiyor' $gosterilen ('https://playit.gg/claim/' + $kod) $null
      $yazilanAdim = $gosterilen
    }
    Start-Sleep -Milliseconds $aralikMs
  }
}

function Islem-Sifirla {
  Kurulum-Yaz 'sifirla' 'calisiyor' (Dil-Metni 'Bağlantı kaldırılıyor…' 'Removing the link…') $null $null
  $n = Playit-Artiklari-Durdur 5000
  if ($n -gt 0) { Internet-Log ((Dil-Metni 'Çalışan playit aracı durduruldu ({0}).' 'Stopped the running playit agent ({0}).') -f $n) }
  if (@(Playit-Surecleri).Count -gt 0) {
    Kurulum-Yaz 'sifirla' 'hata' $null $null (Dil-Metni 'playit aracı kapatılamadı; biraz sonra yeniden deneyin.' 'Could not stop the playit agent; try again a little later.')
    return 1
  }
  try {
    foreach ($f in @($PlayitToml, $InternetDosya)) {
      if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
    }
    Get-ChildItem -LiteralPath $InternetVeri -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -like 'playit.toml.*' -or $_.Name -like 'playit.tmp-*' -or $_.Name -like 'internet.json.*.tmp' } |
      Remove-Item -Force -ErrorAction SilentlyContinue
  } catch {
    Internet-Log ((Dil-Metni 'Bağlantı dosyaları silinemedi: ' 'Could not delete the link files: ') + $_.Exception.Message)
    Kurulum-Yaz 'sifirla' 'hata' $null $null (Dil-Metni 'Bağlantı dosyaları silinemedi; biraz sonra yeniden deneyin.' 'Could not delete the link files; try again a little later.')
    return 1
  }
  Internet-Log (Dil-Metni 'Bağlantı kaldırıldı.' 'Link removed.')
  Kurulum-Yaz 'sifirla' 'tamam' $null $null (Dil-Metni 'Bağlantı kaldırıldı. Bu bilgisayarı playit.gg hesabınızdan da silmek için: playit.gg/account/agents' 'Link removed. To remove this computer from your playit.gg account as well, go to playit.gg/account/agents')
  return 0
}

# Tüneli bulur ya da oluşturur; sonucu internet.json'a yazar. Dönen çıkış kodu: 0 tünel kimliği biliniyor,
# 2 playit.gg reddetti (Reddedildi + RedMesaji), 1 başka sorun (RedMesaji; Reddedildi değişmez).
function Islem-Tunel {
  $d = Internet-Durumu
  $d.SonDeneme = (Get-Date).ToString('s')
  $sonuc = $null
  $on = Tasima-Denetle
  if ($on) { $sonuc = @{ Kod = 1; Mesaj = $on; WebSitesiGerekli = $false; Neden = 'transport' } }
  $anahtar = $null
  if (-not $sonuc) {
    $anahtar = Anahtar-Oku
    if (-not $anahtar) { $sonuc = @{ Kod = 1; Mesaj = (Internet-Metni 'kurulum'); WebSitesiGerekli = $false; Neden = (Dil-Metni 'anahtar yok' 'no key') } }
  }
  $agentId = $null
  if (-not $sonuc) {
    $pd = Playit-Durum
    if ($pd -and $pd.AgentId) { $agentId = [string]$pd.AgentId }
    if (-not $agentId) {
      $rd = Playit-Api '/v1/agents/rundata' @{} $anahtar
      if ($rd.Durum -eq 'success' -and $rd.Veri -and $rd.Veri -isnot [string]) {
        if ($rd.Veri.agent_id) { $agentId = [string]$rd.Veri.agent_id }
        if ($rd.Veri.permissions -and $rd.Veri.permissions.is_self_managed -eq $false) { $d.WebSitesiGerekli = $true }
      } elseif ($rd.Durum -ne 'success') {
        $sonuc = Api-Sonucu-Yorumla $rd
      }
    }
    if (-not $sonuc -and -not $agentId) { $sonuc = @{ Kod = 1; Mesaj = (Internet-Metni 'ag'); WebSitesiGerekli = $false; Neden = (Dil-Metni 'ajan kimliği yok' 'no agent id') } }
  }
  if (-not $sonuc) {
    $d.AgentId = $agentId
    $port = Sunucu-Portu
    Internet-Log ((Dil-Metni 'Tünel denetleniyor (yerel bağlantı noktası {0}).' 'Checking the tunnel (local port {0}).') -f $port)
    $r = Playit-Api '/v1/tunnels/list' @{} $anahtar
    if ($r.Durum -ne 'success') { $sonuc = Api-Sonucu-Yorumla $r }
    else {
      $tunelVeri = $null
      if ($r.Veri -and $r.Veri -isnot [string]) { $tunelVeri = $r.Veri.tunnels }
      $t = Tunel-Bul $tunelVeri $agentId $port
      if ($t) {
        $d.TunelId = [string]$t.id
        Internet-Log (Dil-Metni 'Mevcut tünel bulundu.' 'Found the existing tunnel.')
        $sonuc = @{ Kod = 0 }
      } else {
        Internet-Log (Dil-Metni 'Tünel yok; oluşturuluyor.' 'No tunnel yet; creating one.')
        $r = Playit-Api '/v1/tunnels/create' (Tunel-Govdesi $agentId $port $false) $anahtar
        if ($r.Durum -eq 'error' -and $r.Veri -and $r.Veri -isnot [string] -and [string]$r.Veri.type -eq 'validation') {
          Internet-Log (Dil-Metni 'Tünel isteğinin biçimi kabul edilmedi; eski biçimle bir kez yeniden deneniyor.' 'The tunnel request format was not accepted; retrying once with the old format.')
          $r = Playit-Api '/v1/tunnels/create' (Tunel-Govdesi $agentId $port $true) $anahtar
        }
        if ($r.Durum -eq 'success' -and $r.Veri -and $r.Veri -isnot [string] -and $r.Veri.id) {
          $d.TunelId = [string]$r.Veri.id
          Internet-Log (Dil-Metni 'Tünel oluşturuldu.' 'Tunnel created.')
          $sonuc = @{ Kod = 0 }
        } elseif ($r.Durum -eq 'success') {
          $sonuc = @{ Kod = 1; Mesaj = (Internet-Metni 'sunucuHata'); WebSitesiGerekli = $false; Neden = (Dil-Metni 'kimliksiz yanıt' 'response without an id') }
        } else {
          $sonuc = Api-Sonucu-Yorumla $r
        }
      }
    }
  }
  if ($sonuc.Kod -eq 0) {
    $d.Reddedildi = $null
    $d.RedMesaji = $null
  } else {
    $d.RedMesaji = $sonuc.Mesaj
    if ($sonuc.Kod -eq 2) {
      $d.Reddedildi = (Get-Date).ToString('s')
      $d.WebSitesiGerekli = [bool]$sonuc.WebSitesiGerekli
    }
    Internet-Log ((Dil-Metni 'Tünel hazırlanamadı ({0}).' 'Could not set up the tunnel ({0}).') -f [string]$sonuc.Neden)
  }
  try { Internet-Durumu-Yaz $d } catch { Internet-Log ((Dil-Metni 'UYARI: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
  return [int]$sonuc.Kod
}

# ---------------------------------------------------------------- Komut satırından çalıştırma
if ($MyInvocation.InvocationName -eq '.') { return }

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$InternetEtiketi = $null
foreach ($a in 'Indir', 'Bagla', 'Sifirla', 'Tunel') { if ($Islem -ieq $a) { $InternetEtiketi = $a } }
if (-not $InternetEtiketi) {
  [Console]::Error.WriteLine((Dil-Metni 'Kullanım: ' 'Usage: ') + 'internet.ps1 -Islem Indir|Bagla|Sifirla|Tunel')
  exit 1
}

if ($InternetEtiketi -eq 'Tunel') {
  # Sunucunun alt süreci. Bir kurulum işlemi sürerken (ör. bağlantı kaldırılıyor) hiçbir şey yapmadan çıkar.
  $mesgul = $false
  try {
    $m = $null
    if ([System.Threading.Mutex]::TryOpenExisting($InternetMutexAdi, [ref]$m)) { $m.Dispose(); $mesgul = $true }
  } catch [System.UnauthorizedAccessException] { $mesgul = $true } catch { }
  $cikis = 1
  if ($mesgul) {
    Internet-Log (Dil-Metni 'Başka bir internet işlemi sürüyor; tünel denetimi ertelendi.' 'Another online-play operation is running; the tunnel check was postponed.')
  } else {
    try { $cikis = Islem-Tunel } catch { Internet-Log ((Dil-Metni 'Beklenmedik hata: ' 'Unexpected error: ') + $_.Exception.Message); $cikis = 1 }
  }
  exit $cikis
}

$olusturuldu = $false
$mutex = New-Object System.Threading.Mutex($true, $InternetMutexAdi, [ref]$olusturuldu)
if (-not $olusturuldu) { $mutex.Dispose(); exit 3 }
$islemAdi = $InternetEtiketi.ToLowerInvariant()
$cikis = 1
try {
  Remove-Item -LiteralPath $InternetIptal -Force -ErrorAction SilentlyContinue   # önceki işlemden kalmış iptal işareti
  Internet-Log (Dil-Metni 'Başladı.' 'Started.')
  switch ($InternetEtiketi) {
    'Indir'   { $cikis = Islem-Indir }
    'Bagla'   { $cikis = Islem-Bagla }
    'Sifirla' { $cikis = Islem-Sifirla }
  }
  Internet-Log ((Dil-Metni 'Bitti (çıkış kodu {0}).' 'Finished (exit code {0}).') -f $cikis)
} catch {
  Internet-Log ((Dil-Metni 'Beklenmedik hata: ' 'Unexpected error: ') + $_.Exception.Message)
  Kurulum-Yaz $islemAdi 'hata' $null $null (Dil-Metni 'Beklenmedik bir hata oluştu; yeniden deneyin.' 'An unexpected error occurred; try again.')
  $cikis = 1
} finally {
  Remove-Item -LiteralPath $InternetIptal -Force -ErrorAction SilentlyContinue
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $cikis

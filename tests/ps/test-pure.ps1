# Pure functions and file writers of internet.ps1 / common.ps1 (scratch copy; no network, no processes).
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'saf'
. (Join-Path $sahteYon 'internet.ps1')

# ---- isolation of the scratch copy ----
Kontrol ($RootDir -eq $sahteKok) ('ortak copy in use: Kok=' + $RootDir)
Kontrol ($InternetDataDir -eq $veriYolu -and $PlayitToml -eq (Join-Path $veriYolu 'playit.toml')) ('InternetVeri is scratch: ' + $InternetDataDir)
Kontrol ($PlayitPipeName -eq $testBoru -and $InternetMutexName -eq $testMutex) 'test pipe and mutex names in use'
Kontrol ($PlayitApi -like 'http://127.0.0.1:*' -and $PlayitUrl -like 'http://127.0.0.1:*') 'API base and download URL point at a closed localhost port'
Kontrol (-not (Test-Path -LiteralPath $veriYolu)) 'loading common.ps1 + internet.ps1 created no data folder'
Kontrol ($PlayitExe -eq (Join-Path $sahteYon 'playit\playitd.exe') -and $InternetScript -eq (Join-Path $sahteYon 'internet.ps1')) 'PlayitExe / InternetBetik paths'
Kontrol ($InternetFile -eq (Join-Path $veriYolu 'internet.json') -and $SetupFile -eq (Join-Path $veriYolu 'setup.json') -and $InternetCancelFile -eq (Join-Path $veriYolu 'cancel') -and $PlayitLogFile -eq (Join-Path $veriYolu 'logs\playitd.log') -and $InternetLogFile -eq (Join-Path $veriYolu 'logs\internet.log')) 'data file paths'

# ---- constants of the LIVE common.ps1 (loaded in a child process so nothing leaks into this scope) ----
$canliKod = @'
. '__COMMON__'
$o = [ordered]@{ InternetVeri = $InternetDataDir; PlayitExe = $PlayitExe; Mutex = $InternetMutexName; Boru = $PlayitPipeName; Version = $PlayitVersion; Address = $PlayitUrl; Dimension = $PlayitSize; Sha = $PlayitSha256; Imzaci = $PlayitSigner; Program = $PlayitProgramName; Tunel = $PlayitTunnelName; Api = $PlayitApi; Port = $InternetPort; Kok = $RootDir }
$o | ConvertTo-Json -Compress
'@
$canliKod = $canliKod.Replace('__COMMON__', (Join-Path $Canli 'common.ps1').Replace("'", "''"))
$canliJson = & (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -Command $canliKod
$c = $canliJson | ConvertFrom-Json
$beklenenVeri = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'MinecraftServerPanel\playit'
Kontrol ($c.InternetVeri -eq $beklenenVeri) ('live InternetVeri = ' + $c.InternetVeri)
Kontrol ($c.PlayitExe -eq (Join-Path $Canli 'playit\playitd.exe')) ('live PlayitExe = ' + $c.PlayitExe)
Kontrol ($c.Mutex -ceq 'Local\MinecraftServerPanel.Internet') 'live mutex name'
Kontrol ($c.Boru -ceq ('minecraftserverpanel-playitd-' + [Environment]::UserName)) ('live pipe name = ' + $c.Boru)
Kontrol ($c.Version -ceq '2.1.0' -and $c.Dimension -eq 7868512 -and $c.Sha -ceq '0D41B44091894FA9F4648264BF6A5DD3E11D17BA2EBCB9EBF7F5F5E0D7613FD6') 'live pinned version/size/hash'
Kontrol ($c.Address -ceq 'https://github.com/playit-cloud/playit-agent/releases/download/v2.1.0/playitd-windows-x86_64-signed.exe') 'live download URL'
Kontrol ($c.Imzaci -ceq 'O=Developed Methods LLC' -and $c.Program -ceq 'Minecraft Server Panel 3.0' -and $c.Tunel -ceq 'Minecraft Bedrock' -and $c.Api -ceq 'https://api.playit.gg' -and $c.Port -eq 19132) 'live signer/program/tunnel name/api/port'
Kontrol ($c.Program.Length -le 30) ('live claim version text <= 30 chars (playit.gg limit): ' + $c.Program.Length)
if ($GercekVarmiydi) { Write-Host 'NOTE  real data folder existed before the tests; "loading created no real data folder" check skipped' }
else { Kontrol (-not (Test-Path -LiteralPath $GercekVeri)) 'loading the live common.ps1 did not create the real data folder' }

# ---- Playit-Boru-Adi ----
Kontrol ((Get-PlayitPipeName 'player1') -ceq 'minecraftserverpanel-playitd-player1') 'pipe name: plain user'
Kontrol ((Get-PlayitPipeName 'Ali Veli') -ceq 'minecraftserverpanel-playitd-Ali_Veli') 'pipe name: space -> _'
Kontrol ((Get-PlayitPipeName ('{0}{1}kr{2}.{3}z' -f [char]0x015E, [char]0x00FC, [char]0x00FC, [char]0x00D6)) -ceq 'minecraftserverpanel-playitd-__kr___z') 'pipe name: Turkish letters and dot -> _'
Kontrol ((Get-PlayitPipeName ('a' + [char]0xD83D + [char]0xDE00 + 'b')) -ceq 'minecraftserverpanel-playitd-a__b') 'pipe name: surrogate pair -> two _ (per UTF-16 unit)'
Kontrol ((Get-PlayitPipeName 'user@dom-1_X') -ceq 'minecraftserverpanel-playitd-user_dom_1_X') 'pipe name: @ - _ -> _'
Kontrol ((Get-PlayitPipeName '') -ceq 'minecraftserverpanel-playitd-') 'pipe name: empty user'

# ---- Adres-Ayikla ----
$adresler = @(
  @('abc-def.gl.joinmc.link:12345', 'abc-def.gl.joinmc.link'),
  @('shrimp-handcrafted.tun.ply.gg:19132', 'shrimp-handcrafted.tun.ply.gg'),
  @('abc.ply.gg', 'abc.ply.gg'),
  @('147.185.221.20:19132', '147.185.221.20'),
  @('147.185.221.20', '147.185.221.20'),
  @('[2001:db8::1]:19132', '2001:db8::1'),
  @('[2001:db8::1]', '2001:db8::1'),
  @('2001:db8::1', '2001:db8::1'),
  @('host:abc', 'host:abc'),
  @('  abc.ply.gg:5  ', 'abc.ply.gg'),
  @('a.b:1:2', 'a.b:1:2')
)
foreach ($a in $adresler) { $r = Get-PlayerAddress $a[0]; Kontrol ($r -ceq $a[1]) ('address "' + $a[0] + '" -> "' + $r + '"') }
Kontrol ($null -eq (Get-PlayerAddress '') -and $null -eq (Get-PlayerAddress '   ') -and $null -eq (Get-PlayerAddress $null)) 'address: empty/blank/null -> null'

# ---- Internet-Metni / Red-Mesaji (exact contract texts) ----
$T = @{
  dogrula  = "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın."
  sinirT   = "playit.gg hesabınızdaki tünel sınırı dolu. playit.gg/account/tunnels sayfasından kullanmadığınız tünelleri silip 'Yeniden dene'ye basın."
  premium  = 'playit.gg bu tünel için ücretli plan istiyor.'
  surum    = "playit.gg bu araç sürümünü henüz kabul etmedi; birkaç dakika sonra 'Yeniden dene'ye basın. Sorun sürerse panelin yeni sürümü gerekir."
  site     = "Tüneli playit.gg sitesinden oluşturun: açılan sayfada Minecraft Bedrock > 'Bedrock Dedicated Server' seçip yerel bağlantı noktasını 19132 yapın. Oluşunca adres burada kendiliğinden görünür."
  ag       = "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin."
  gecersiz = "playit bağlantısı artık geçerli değil (bu bilgisayar playit.gg hesabından silinmiş olabilir). Panelde 'Bağlantıyı kaldır', ardından 'playit.gg hesabına bağla' ile yeniden bağlayın."
  sinirA   = 'playit.gg hesabınızdaki ajan sınırı dolu. playit.gg/account/agents sayfasından kullanmadığınız kayıtları silin.'
  kurulum  = 'playit kurulumu tamamlanmamış; panelden tamamlayın.'
  tasima   = 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).'
}
Kontrol ((Get-InternetText 'network') -ceq $T.ag -and (Get-InternetText 'site') -ceq $T.site -and (Get-InternetText 'invalid') -ceq $T.gecersiz -and (Get-InternetText 'limit') -ceq $T.sinirA -and (Get-InternetText 'setup') -ceq $T.kurulum -and (Get-InternetText 'transport') -ceq $T.tasima) 'Internet-Metni texts equal the contract'
Kontrol ($null -eq (Get-InternetText 'yok')) 'Internet-Metni unknown key -> null'
$redler = @(
  @('RequiresVerifiedAccount', 'dogrula', $false),
  @('AccountTunnelLimitReached', 'sinirT', $false), @('AccountUnassignedTunnelLimitReached', 'sinirT', $false),
  @('RequiresPlayitPremium', 'premium', $true), @('RegionRequiresPlayitPremium', 'premium', $true), @('PublicPortRequiresPlayitPremium', 'premium', $true),
  @('AgentVersionTooOld', 'surum', $false), @('AgentVersionUnknown', 'surum', $false), @('InvalidTunnelConfig', 'surum', $false),
  @('AgentNotSelfManaged', 'site', $true), @('SelfManagedAgentCanOnlyAffectSelf', 'site', $true),
  @('AgentNotFound', 'site', $true), @('RegionNotSupported', 'site', $true), @('TunnelNameIsNotAscii', 'site', $true), @('AccountHasFlaggedTunnel', 'site', $true),
  @('InvalidAgentKey', 'gecersiz', $false), @('NoLongerValid', 'gecersiz', $false),
  @('requiresverifiedaccount', 'site', $true), @('', 'site', $true)
)
foreach ($r in $redler) {
  $m = Get-RejectionMessage $r[0]
  Kontrol ($m.Message -ceq $T[$r[1]] -and $m.WebsiteRequired -eq $r[2]) ('refusal ' + $r[0] + ' -> ' + $r[1] + ', WebSitesiGerekli=' + $r[2])
}

# ---- Api-Sonucu-Yorumla / Api-Sorun-Ozeti ----
$y = Resolve-ApiResult @{ Status = 'fail'; Data = 'RequiresVerifiedAccount'; Code = 400 }
Kontrol ($y.Code -eq 2 -and $y.Message -ceq $T.dogrula -and -not $y.WebsiteRequired -and $y.Reason -ceq 'fail RequiresVerifiedAccount (HTTP 400)') ('fail -> 2: ' + $y.Reason)
$y = Resolve-ApiResult @{ Status = 'fail'; Data = 'RegionRequiresPlayitPremium'; Code = 400 }
Kontrol ($y.Code -eq 2 -and $y.Message -ceq $T.premium -and $y.WebsiteRequired) 'fail premium -> 2 + WebSitesiGerekli'
$y = Resolve-ApiResult @{ Status = 'error'; Data = ('{"type":"auth","message":"AgentNotSelfManaged"}' | ConvertFrom-Json); Code = 401 }
Kontrol ($y.Code -eq 2 -and $y.Message -ceq $T.site -and $y.WebsiteRequired -and $y.Reason -ceq 'error auth AgentNotSelfManaged (HTTP 401)') ('error auth -> 2 site: ' + $y.Reason)
$y = Resolve-ApiResult @{ Status = 'error'; Data = ('{"type":"auth","message":"InvalidAgentKey"}' | ConvertFrom-Json); Code = 401 }
Kontrol ($y.Code -eq 2 -and $y.Message -ceq $T.gecersiz -and -not $y.WebsiteRequired) 'error auth InvalidAgentKey -> 2 gecersiz'
$y = Resolve-ApiResult @{ Status = 'error'; Data = ('{"type":"internal","message":"db down"}' | ConvertFrom-Json); Code = 500 }
Kontrol ($y.Code -eq 1 -and $y.Message -ceq 'playit.gg şu an isteği işleyemedi; biraz sonra yeniden denenecek.') 'error internal -> 1 sunucuHata'
$y = Resolve-ApiResult @{ Status = 'error'; Data = ('{"type":"validation","message":"missing field `protocol` at line 1 column 2"}' | ConvertFrom-Json); Code = 400 }
Kontrol ($y.Code -eq 2 -and $y.Message -ceq $T.site -and $y.Reason -ceq 'error validation (HTTP 400)') ('error validation -> 2 site; free-text message not in Neden: ' + $y.Reason)
$y = Resolve-ApiResult @{ Status = 'network'; Data = 'connection'; Code = 0 }
Kontrol ($y.Code -eq 1 -and $y.Message -ceq $T.ag -and $y.Reason -ceq 'network connection') ('no response -> 1 network text: ' + $y.Reason)
$y = Resolve-ApiResult @{ Status = 'network'; Data = 'TooManyRequests'; Code = 429 }
Kontrol ($y.Code -eq 1 -and $y.Message -ceq 'playit.gg şu an isteği işleyemedi; biraz sonra yeniden denenecek.' -and $y.Reason -ceq 'network TooManyRequests (HTTP 429)') ('429 -> 1 sunucuHata: ' + $y.Reason)
$y = Resolve-ApiResult @{ Status = 'network'; Data = 'HTTP 502'; Code = 502 }
Kontrol ($y.Code -eq 1 -and $y.Reason -ceq 'network HTTP 502 (HTTP 502)') ('502 -> 1: ' + $y.Reason)
$o = Get-ApiProblemSummary @{ Status = 'fail'; Data = '0123456789abcdef0123456789abcdef: secret!'; Code = 400 }
Kontrol ($o -ceq 'fail (HTTP 400)') ('Api-Sorun-Ozeti drops free text: ' + $o)
$o = Get-ApiProblemSummary @{ Status = 'error'; Data = ('{"type":"Auth Key","message":"Agent-Key abc123"}' | ConvertFrom-Json); Code = 0 }
Kontrol ($o -ceq 'error') ('Api-Sorun-Ozeti drops odd type/message: ' + $o)
$o = Get-ApiProblemSummary @{ Status = 'error'; Data = ('{"type":"validation","message":"Agent version must be at most 30 characters"}' | ConvertFrom-Json); Code = 400 }
Kontrol ($o -ceq 'error validation: Agent version must be at most 30 characters (HTTP 400)') ('Api-Sorun-Ozeti keeps a plain-word explanation: ' + $o)
foreach ($m in 'Invalid code 0123456789abcdef', 'Invalid code abcdefabcdefabcd', 'Agent-Key abc123', 'see https://playit.gg/claim/abc', 'code 12345 expired', 'trailing space ', ('word ' * 30).Trim()) {
  $o = Get-ApiProblemSummary @{ Status = 'error'; Data = (ConvertFrom-Json ('{"type":"validation","message":"' + $m + '"}')); Code = 400 }
  Kontrol ($o -ceq 'error validation (HTTP 400)') ('Api-Sorun-Ozeti drops message with codes, keys, links or long text: ' + $o)
}

# ---- Talep-Kodu ----
$kodlar = @(1..200 | ForEach-Object { New-ClaimCode })
Kontrol (@($kodlar | Where-Object { $_ -cnotmatch '^[0-9a-f]{16}$' }).Count -eq 0) ('claim codes are 16 lowercase hex, e.g. ' + $kodlar[0])
Kontrol (@($kodlar | Sort-Object -Unique).Count -eq 200) 'claim codes unique over 200 draws'

# ---- Anahtar-Yaz / Anahtar-Oku (exact bytes) ----
Kontrol (-not (Test-Path -LiteralPath $PlayitToml)) 'no playit.toml before'
Kontrol ($null -eq (Read-SecretKey)) 'Anahtar-Oku: missing file -> null'
Write-SecretKey 'a1B2c3d4'
$beklenen = '73 65 63 72 65 74 5F 6B 65 79 20 3D 20 22 61 31 42 32 63 33 64 34 22 0A'
$dokum = Bayt-Dokumu $PlayitToml
Kontrol ($dokum -ceq $beklenen) ('playit.toml bytes: ' + $dokum)
$gizli = -join (1..32 | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
Write-SecretKey $gizli
$b = [IO.File]::ReadAllBytes($PlayitToml)
$beklenenBayt = [Text.Encoding]::ASCII.GetBytes('secret_key = "' + $gizli + '"' + "`n")
Kontrol ($b.Length -eq 80 -and [Convert]::ToBase64String($b) -ceq [Convert]::ToBase64String($beklenenBayt)) ('64-hex key: exact 80 bytes, ends with ' + ('{0:X2}' -f $b[$b.Length - 1]))
Kontrol ($b[0] -eq 0x73 -and -not ($b -contains 0x0D) -and -not (Bom-Var $PlayitToml)) 'no BOM, no CR'
Kontrol (@(Get-ChildItem -LiteralPath $veriYolu -File | Where-Object { $_.Name -ne 'playit.toml' }).Count -eq 0) 'replace left no temp files'
Kontrol ((Read-SecretKey) -ceq $gizli) 'Anahtar-Oku returns the written key'
foreach ($kotu in @('', 'xyz', 'abc', "ab`n", 'ab cd', ('a' * 1026), $null)) {
  $atti = $false
  try { Write-SecretKey $kotu } catch { $atti = $true }
  Kontrol ($atti -and ((Read-SecretKey) -ceq $gizli)) ('invalid key "' + ([string]$kotu).Replace("`n", '\n').Substring(0, [math]::Min(8, ([string]$kotu).Length)) + '" throws, file unchanged')
}
$okumalar = @(
  @('secret_key="abcd"', 'abcd'), @("secret_key = `"ABCD12`"`r`n", 'ABCD12'), @("# yorum`nsecret_key = `"00ff`"`n", '00ff'),
  @('abcdef', 'abcdef'), @("abcdef`r`n", 'abcdef'), @('secret_key = "xyz"', $null), @('abc', $null), @('', $null)
)
foreach ($o in $okumalar) {
  [IO.File]::WriteAllText($PlayitToml, $o[0], (New-Object Text.UTF8Encoding($false)))
  $r = Read-SecretKey
  Kontrol ($r -ceq $o[1]) ('Anahtar-Oku "' + $o[0].Replace("`r", '\r').Replace("`n", '\n') + '" -> ' + $r)
}
[IO.File]::WriteAllText($PlayitToml, 'secret_key = "beef"', (New-Object Text.UTF8Encoding($true)))
Kontrol ((Read-SecretKey) -ceq 'beef') 'Anahtar-Oku tolerates a UTF-8 BOM'
Remove-Item -LiteralPath $PlayitToml -Force

# ---- Internet-Durumu / Internet-Durumu-Yaz / Kurulum-Yaz ----
$d = Read-InternetState
Kontrol ((@($d.Keys) -join ',') -ceq 'AgentId,TunnelId,LastAddress,LastAddressTime,Rejected,RejectionMessage,LastAttempt,WebsiteRequired' -and $null -eq $d.AgentId -and $d.WebsiteRequired -eq $false) 'Internet-Durumu defaults when the file is missing'
$d.AgentId = 'ag-1'; $d.TunnelId = 't-1'; $d.LastAddress = 'abc.ply.gg'; $d.LastAddressTime = '2026-12-06T10:00:00'; $d.RejectionMessage = "playit.gg'nin ğüşiöç"; $d.WebsiteRequired = $true
Write-InternetState $d
Kontrol (-not (Bom-Var $InternetFile)) 'internet.json has no BOM'
$j = [IO.File]::ReadAllText($InternetFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
Kontrol ((@($j.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') -ceq 'AgentId,TunnelId,LastAddress,LastAddressTime,Rejected,RejectionMessage,LastAttempt,WebsiteRequired') 'internet.json key order and names'
Kontrol ($j.WebsiteRequired -is [bool] -and $j.WebsiteRequired -and $null -eq $j.Rejected -and $j.RejectionMessage -ceq "playit.gg'nin ğüşiöç") 'internet.json types (bool, null, Turkish text)'
$d2 = Read-InternetState
Kontrol ($d2.AgentId -ceq 'ag-1' -and $d2.TunnelId -ceq 't-1' -and $d2.LastAddress -ceq 'abc.ply.gg' -and $d2.WebsiteRequired -eq $true -and $null -eq $d2.LastAttempt) 'Internet-Durumu round trip'
[IO.File]::WriteAllText($InternetFile, '{"AgentId":5,"TunnelId":"","WebsiteRequired":"evet","LastAddress":"x.y"', (New-Object Text.UTF8Encoding($false)))
$d3 = Read-InternetState
Kontrol ($null -eq $d3.LastAddress -and $d3.WebsiteRequired -eq $false) 'Internet-Durumu: corrupt JSON -> defaults'
[IO.File]::WriteAllText($InternetFile, '{"AgentId":5,"TunnelId":"","WebsiteRequired":"evet","LastAddress":"x.y"}', (New-Object Text.UTF8Encoding($false)))
$d3 = Read-InternetState
Kontrol ($null -eq $d3.AgentId -and $null -eq $d3.TunnelId -and $d3.WebsiteRequired -eq $false -and $d3.LastAddress -ceq 'x.y') 'Internet-Durumu: wrong types ignored'
Write-SetupProgress 'link' 'running' 'Adım ğ' 'https://playit.gg/claim/0011223344556677' ''
$k = [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
Kontrol ((@($k.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') -ceq 'Operation,Pid,Stage,Step,ClaimUrl,Message,Time') 'kurulum.json key order and names'
Kontrol ($k.Operation -ceq 'link' -and $k.Pid -eq $PID -and $k.Stage -ceq 'running' -and $k.Step -ceq 'Adım ğ' -and $k.ClaimUrl -ceq 'https://playit.gg/claim/0011223344556677' -and $null -eq $k.Message -and $k.Time -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$') 'kurulum.json values (empty -> null, ISO time)'
Kontrol (-not (Bom-Var $SetupFile)) 'kurulum.json has no BOM'
Write-SetupProgress 'link' 'done' $null $null 'Bitti.'
$k = [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
Kontrol ($null -eq $k.ClaimUrl -and $null -eq $k.Step -and $k.Message -ceq 'Bitti.') 'kurulum.json: Baglanti cleared'
Kontrol (@(Get-ChildItem -LiteralPath $veriYolu -File -Filter '*.tmp').Count -eq 0) 'no temp files left by JSON writes'
Write-InternetLog 'deneme satırı ğ'
$logMetni = [IO.File]::ReadAllText($InternetLogFile, [Text.Encoding]::UTF8)
Kontrol ($logMetni -match '^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d \[\] deneme satırı ğ\r\n$' -and -not (Bom-Var $InternetLogFile)) ('internet.log line format: ' + $logMetni.Trim())

# ---- Tasima-Denetle / Sunucu-Portu (scratch server.properties) ----
function Ayarlar-Yaz([string]$m) { [IO.File]::WriteAllText($PropertiesFile, $m, (New-Object Text.UTF8Encoding($false))) }
$tasimalar = @(
  @("transport=nethernet`r`n", $null), @("transport=raknet`r`n", $T.tasima), @("level-name=x`r`n", $null), @("#transport=raknet`r`ntransport=nethernet`r`n", $null),
  @("  transport = NetherNet  `r`n", $null), @("transport=`r`n", $null), @("transport=RakNet`n", $T.tasima)
)
foreach ($t in $tasimalar) { Ayarlar-Yaz $t[0]; $r = Test-Transport; Kontrol ($r -ceq $t[1]) ('transport preflight "' + $t[0].Trim() + '" -> ' + $(if ($r) { 'refused' } else { 'ok' })) }
Remove-Item -LiteralPath $PropertiesFile -Force
Kontrol ($null -eq (Test-Transport) -and (Get-ServerPort) -eq 19132) 'no server.properties -> ok, port 19132'
foreach ($pp in @(@('server-port=19132', 19132), @('server-port= 19140 ', 19140), @('server-port=abc', 19132), @('server-port=70000', 19132), @('server-port=0', 19132), @('x=1', 19132))) {
  Ayarlar-Yaz ($pp[0] + "`r`n"); Kontrol ((Get-ServerPort) -eq $pp[1]) ('Sunucu-Portu "' + $pp[0] + '" -> ' + $pp[1])
}

# ---- Tunel-Bul on /v1/tunnels/list samples ----
$list = @'
{"tunnels":[
 {"id":"t-geyser","tunnel_type":"nethernet","origin":{"type":"agent","details":{"agent_id":"AG-1","config_data":{"fields":[{"name":"local_port","value":"19132"}]}}}},
 {"id":"t-other","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"ag-2","config_data":{"fields":[{"name":"local_port","value":"19132"}]}}}},
 {"id":"t-19140","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"ag-1","config_data":{"fields":[{"name":"local_ip","value":"127.0.0.1"},{"name":"local_port","value":"19140"}]}}}},
 {"id":"t-19132","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"AG-1","config_data":{"fields":[{"name":"local_ip","value":"127.0.0.1"},{"name":"local_port","value":"19132"}]}}}},
 {"id":"t-managed","tunnel_type":"nethernet-with-signaling","origin":{"type":"managed","details":null}}
]}
'@ | ConvertFrom-Json
Kontrol ((Find-Tunnel $list.tunnels 'ag-1' 19132).id -ceq 't-19132') 'details shape: port match preferred, agent id case-insensitive'
Kontrol ((Find-Tunnel $list.tunnels 'ag-1' 19150).id -ceq 't-19140') 'no port match -> first tunnel of our agent'
Kontrol ($null -eq (Find-Tunnel $list.tunnels 'ag-3' 19132)) 'other agent only -> none'
Kontrol ((Find-Tunnel $list.tunnels 'ag-2' 19132).id -ceq 't-other') 'agent 2 -> its own tunnel'
Kontrol ($null -eq (Find-Tunnel @($list.tunnels[0]) 'AG-1' 19132)) 'wrong tunnel type (nethernet = Geyser) ignored'
$old = @'
{"tunnels":[{"id":"t-old","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","data":{"agent_id":"ag-1","local_ip":"127.0.0.1","local_port":19132}}},
            {"id":"t-cfg","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","data":{"agent_id":"ag-5","config":{"fields":[{"name":"local_port","value":"19140"}]}}}}]}
'@ | ConvertFrom-Json
Kontrol ((Find-Tunnel $old.tunnels 'ag-1' 19132).id -ceq 't-old') 'origin.data shape with numeric local_port'
Kontrol ((Get-TunnelLocalPort $old.tunnels[1]) -eq 19140 -and (Find-Tunnel $old.tunnels 'ag-5' 19140).id -ceq 't-cfg') 'origin.data.config.fields shape'
Kontrol ($null -eq (Find-Tunnel $null 'ag-1' 19132) -and $null -eq (Find-Tunnel @() 'ag-1' 19132) -and $null -eq (Find-Tunnel $list.tunnels '' 19132) -and $null -eq (Find-Tunnel @('x', $null) 'ag-1' 19132)) 'null/empty list, empty agent id, junk entries -> none'
$tek = '{"tunnels":{"id":"t-single","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"ag-1"}}}}' | ConvertFrom-Json
Kontrol ((Find-Tunnel $tek.tunnels 'ag-1' 19132).id -ceq 't-single') 'single object (not array), no local_port -> still ours'

# ---- Tunel-Sec / Bekleyen-Sec / Uyari-Sec on get_state samples ----
$st = @'
{"tunnels":[{"id":"T-A","display_address":"a.ply.gg:1","destination":"127.0.0.1:19140","is_disabled":false,"disabled_reason":null},
            {"id":"t-b","display_address":"b.ply.gg","destination":"127.0.0.1:19132","is_disabled":false,"disabled_reason":null}],
 "pending_tunnels":[{"id":"p-1","status_msg":"allocating"},{"id":"p-2","status_msg":"waiting"}],
 "notices":[{"priority":"Low","message":"low"},{"priority":"High","message":"yüksek"},{"priority":"Critical","message":"kritik"},{"priority":"Critical","message":"  "}]}
'@ | ConvertFrom-Json
Kontrol ((Select-Tunnel $st.tunnels 't-a' 19132).id -ceq 'T-A') 'Tunel-Sec: TunelId wins (case-insensitive) over destination'
Kontrol ((Select-Tunnel $st.tunnels $null 19132).id -ceq 't-b' -and (Select-Tunnel $st.tunnels 'zzz' 19140).id -ceq 'T-A') 'Tunel-Sec: destination fallback'
Kontrol ($null -eq (Select-Tunnel $st.tunnels $null 19150) -and $null -eq (Select-Tunnel @() 'x' 19132) -and $null -eq (Select-Tunnel $null $null 19132)) 'Tunel-Sec: none'
Kontrol ($null -eq (Select-PendingTunnel $st.pending_tunnels $null) -and $null -eq (Select-PendingTunnel $st.pending_tunnels '') -and (Select-PendingTunnel $st.pending_tunnels 'P-2').id -ceq 'p-2' -and $null -eq (Select-PendingTunnel $st.pending_tunnels 'p-9') -and $null -eq (Select-PendingTunnel @() $null)) 'Bekleyen-Sec: only the entry whose id is TunelId; unknown TunelId -> none (ps-24)'
Kontrol ((Select-PlayitNotice $st.notices) -ceq 'kritik' -and (Select-PlayitNotice @($st.notices[0], $st.notices[1])) -ceq 'yüksek' -and $null -eq (Select-PlayitNotice @($st.notices[0])) -and $null -eq (Select-PlayitNotice $null)) 'Uyari-Sec: Critical first, then High, Low ignored'

# ---- Tunel-Govdesi (exact JSON, as Playit-Api serializes it) ----
$yeni = ConvertTo-Json -InputObject (New-TunnelRequestBody 'ag-1' 19132 $false) -Depth 10 -Compress
Kontrol ($yeni -ceq '{"name":"Minecraft Bedrock","protocol":{"type":"tunnel-type","details":"nethernet-with-signaling"},"origin":{"type":"agent","data":{"agent_id":"ag-1","config":{"fields":[{"name":"local_ip","value":"127.0.0.1"},{"name":"local_port","value":"19132"},{"name":"route_udp_to_outgoing_ip4","value":"true"}]}}},"endpoint":{"type":"region","details":{"region":"global","port":null}},"enabled":true}') 'create body (website shape) exact'
$eskiG = ConvertTo-Json -InputObject (New-TunnelRequestBody 'ag-1' 19140 $true) -Depth 10 -Compress
Kontrol ($eskiG -ceq '{"ports":{"type":"tunnel-type","details":"nethernet-with-signaling"},"origin":{"type":"agent","data":{"agent_id":"ag-1","config":{"fields":[{"name":"local_ip","value":"127.0.0.1"},{"name":"local_port","value":"19140"},{"name":"route_udp_to_outgoing_ip4","value":"true"}]}}},"enabled":true,"alloc":{"type":"region","details":{"region":"global","port":null}},"name":"Minecraft Bedrock","firewall_id":null}') 'create body (old shape) exact, local_port from server-port'
$claim = ConvertTo-Json -InputObject ([ordered]@{ code = '0011223344556677'; agent_type = 'self-managed'; version = $PlayitProgramName }) -Depth 10 -Compress
Kontrol ($claim -ceq '{"code":"0011223344556677","agent_type":"self-managed","version":"Minecraft Server Panel 3.0"}') 'claim/setup body exact'

Sonuc-Yaz

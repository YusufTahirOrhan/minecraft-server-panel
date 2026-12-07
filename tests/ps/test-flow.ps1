# Flows of internet.ps1 (Islem-Tunel, Islem-Bagla, Islem-Indir, Islem-Sifirla) with stubbed Playit-Api / Playit-Durum.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'akis'
. (Join-Path $sahteYon 'internet.ps1')
. (Join-Path $PSScriptRoot 'helpers.ps1')
if ($InternetDataDir -ne $veriYolu) { throw 'scratch data folder not in use' }

$T = @{
  site     = "Tüneli playit.gg sitesinden oluşturun: açılan sayfada Minecraft Bedrock > 'Bedrock Dedicated Server' seçip yerel bağlantı noktasını 19132 yapın. Oluşunca adres burada kendiliğinden görünür."
  ag       = "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin."
  dogrula  = "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın."
  premium  = 'playit.gg bu tünel için ücretli plan istiyor.'
  gecersiz = "playit bağlantısı artık geçerli değil (bu bilgisayar playit.gg hesabından silinmiş olabilir). Panelde 'Bağlantıyı kaldır', ardından 'playit.gg hesabına bağla' ile yeniden bağlayın."
  kurulum  = 'playit kurulumu tamamlanmamış; panelden tamamlayın.'
  tasima   = 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).'
  sunucu   = 'playit.gg şu an isteği işleyemedi; biraz sonra yeniden denenecek.'
}

# ---- stubs ----
$script:cagrilar = New-Object System.Collections.Generic.List[object]
$script:yanitlar = @{}
function Invoke-PlayitApi([string]$path, $body, [string]$key) {
  if ($null -eq $body) { $text = '{}' } elseif ($body -is [string]) { $text = $body } else { $text = ConvertTo-Json -InputObject $body -Depth 10 -Compress }
  $kurulum = $null
  if (Test-Path -LiteralPath $SetupFile) { $kurulum = [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json }
  $script:cagrilar.Add(@{ Path = $path; Govde = $text; Anahtar = $key; Kurulum = $kurulum })
  $q = $script:yanitlar[$path]
  if ($q -and $q.Count -gt 0) { $r = $q.Dequeue(); if ($r -is [scriptblock]) { return (& $r) }; return $r }
  return @{ Status = 'network'; Data = 'connection'; Code = 0 }
}
function Yanit-Kur([string]$path, [object[]]$list) { $q = New-Object System.Collections.Queue; foreach ($x in $list) { $q.Enqueue($x) }; $script:yanitlar[$path] = $q }
function Basari($veri) { @{ Status = 'success'; Data = $veri; Code = 200 } }
function Ret([string]$enum) { @{ Status = 'fail'; Data = $enum; Code = 400 } }
function HataYaniti([string]$type, [string]$ileti, [int]$code = 400) { @{ Status = 'error'; Data = (ConvertFrom-Json ('{"type":"' + $type + '","message":"' + $ileti + '"}')); Code = $code } }
function J([string]$s) { ConvertFrom-Json -InputObject $s }
$script:playitState = $null
function Get-PlayitState { return $script:playitState }
function Sifirla-Ortam {
  $script:cagrilar.Clear(); $script:yanitlar = @{}; $script:playitState = $null
  foreach ($f in @($InternetFile, $SetupFile, $PlayitToml, $InternetCancelFile, $InternetLogFile)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
  [IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`n", (New-Object Text.UTF8Encoding($false)))
}
function Ic { Read-InternetState }
function Kurulum { [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json }
function LogMetni { if (Test-Path -LiteralPath $InternetLogFile) { [IO.File]::ReadAllText($InternetLogFile, [Text.Encoding]::UTF8) } else { '' } }
$gizli = -join (1..32 | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
$listeBizim = J '{"tunnels":[{"id":"t-1","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"ag-1","config_data":{"fields":[{"name":"local_port","value":"19132"}]}}}}]}'
$listeBos = J '{"tunnels":[]}'

# ================= Islem-Tunel =================
# a) existing tunnel found (agent id from IPC get_state)
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1'; Tunnels = @(); Pending = @(); Warnings = @() }
$inner = New-InternetState; $inner.Rejected = '2026-01-01T00:00:00'; $inner.RejectionMessage = 'eski'; Write-InternetState $inner
Yanit-Kur '/v1/tunnels/list' @((Basari $listeBizim))
$k = Invoke-TunnelOperation
$d = Ic
Kontrol (@($k).Count -eq 1 -and $k -is [int]) 'Islem-Tunel returns exactly one int (no stray pipeline output)'
Kontrol ($k -eq 0 -and $d.TunnelId -ceq 't-1' -and $d.AgentId -ceq 'ag-1' -and $null -eq $d.Rejected -and $null -eq $d.RejectionMessage -and $d.LastAttempt -match '^\d{4}-\d\d-\d\dT') 'Tunel: found -> 0, TunelId saved, old refusal cleared'
Kontrol ($script:cagrilar.Count -eq 1 -and $script:cagrilar[0].Path -ceq '/v1/tunnels/list' -and $script:cagrilar[0].Govde -ceq '{}' -and $script:cagrilar[0].Anahtar -ceq $gizli) 'Tunel: only tunnels/list called, with {} and the agent key'
# b) not found -> create (website body)
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
Yanit-Kur '/v1/tunnels/list' @((Basari $listeBos))
Yanit-Kur '/v1/tunnels/create' @((Basari (J '{"id":"t-new"}')))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 0 -and (Ic).TunnelId -ceq 't-new' -and $script:cagrilar.Count -eq 2 -and $script:cagrilar[1].Govde -ceq (ConvertTo-Json -InputObject (New-TunnelRequestBody 'ag-1' 19132 $false) -Depth 10 -Compress)) 'Tunel: created with the website body -> 0'
Kontrol ((LogMetni) -match 'Tünel yok; oluşturuluyor\.' -and (LogMetni) -match 'Tünel oluşturuldu\.') 'Tunel: create logged'
# c) validation error -> one retry with the old body
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
[IO.File]::WriteAllText($PropertiesFile, "server-port=19140`r`ntransport=nethernet`r`n", (New-Object Text.UTF8Encoding($false)))
Yanit-Kur '/v1/tunnels/list' @((Basari $listeBos))
Yanit-Kur '/v1/tunnels/create' @((HataYaniti 'validation' 'unknown field'), (Basari (J '{"id":"t-old"}')))
$k = Invoke-TunnelOperation
$olusturma = @($script:cagrilar | Where-Object { $_.Path -eq '/v1/tunnels/create' })
Kontrol ($k -eq 0 -and (Ic).TunnelId -ceq 't-old' -and $olusturma.Count -eq 2 -and $olusturma[0].Govde -like '{"name":*"local_port","value":"19140"*' -and $olusturma[1].Govde -like '{"ports":*"local_port","value":"19140"*') 'Tunel: validation error -> one retry with the old body; local_port 19140 from server.properties'
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
[IO.File]::WriteAllText($PropertiesFile, "server-port=19140`r`n", (New-Object Text.UTF8Encoding($false)))
Yanit-Kur '/v1/tunnels/list' @((Basari $listeBizim))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 0 -and (Ic).TunnelId -ceq 't-1' -and $script:cagrilar.Count -eq 1) 'Tunel: our tunnel with another local_port is reused (no duplicate created)'
# d) refusals
foreach ($c in @(
    @{ Name = 'RequiresVerifiedAccount'; Y = (Ret 'RequiresVerifiedAccount'); M = $T.dogrula; W = $false },
    @{ Name = 'RequiresPlayitPremium'; Y = (Ret 'RequiresPlayitPremium'); M = $T.premium; W = $true },
    @{ Name = 'auth AgentNotSelfManaged'; Y = (HataYaniti 'auth' 'AgentNotSelfManaged' 401); M = $T.site; W = $true })) {
  Sifirla-Ortam; Write-SecretKey $gizli
  $script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
  Yanit-Kur '/v1/tunnels/list' @((Basari $listeBos))
  Yanit-Kur '/v1/tunnels/create' @($c.Y)
  $k = Invoke-TunnelOperation
  $d = Ic
  Kontrol ($k -eq 2 -and $d.RejectionMessage -ceq $c.M -and $d.WebsiteRequired -eq $c.W -and $d.Rejected -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$' -and $null -eq $d.TunnelId) ('Tunel: refused ' + $c.Name + ' -> 2, Reddedildi + RedMesaji, WebSitesiGerekli=' + $c.W)
}
# e) network / server errors -> 1, Reddedildi untouched
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
$inner = New-InternetState; $inner.Rejected = '2026-01-01T00:00:00'; $inner.TunnelId = 't-9'; Write-InternetState $inner
$k = Invoke-TunnelOperation
$d = Ic
Kontrol ($k -eq 1 -and $d.RejectionMessage -ceq $T.ag -and $d.Rejected -ceq '2026-01-01T00:00:00' -and $d.TunnelId -ceq 't-9') 'Tunel: network error -> 1, RedMesaji network text, Reddedildi kept'
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
Yanit-Kur '/v1/tunnels/list' @((HataYaniti 'internal' 'x' 500))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 1 -and (Ic).RejectionMessage -ceq $T.sunucu -and $null -eq (Ic).Rejected) 'Tunel: error internal -> 1 sunucuHata'
Sifirla-Ortam; Write-SecretKey $gizli
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
Yanit-Kur '/v1/tunnels/list' @((Basari $listeBos))
Yanit-Kur '/v1/tunnels/create' @((Basari 'garip'))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 1 -and (Ic).RejectionMessage -ceq $T.sunucu) 'Tunel: success without id -> 1'
# f) preflight: transport, missing key -> no API calls
Sifirla-Ortam; Write-SecretKey $gizli
[IO.File]::WriteAllText($PropertiesFile, "transport=raknet`r`n", (New-Object Text.UTF8Encoding($false)))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 1 -and (Ic).RejectionMessage -ceq $T.tasima -and $script:cagrilar.Count -eq 0 -and $null -eq (Ic).Rejected) 'Tunel: transport=raknet -> 1, no API call'
Sifirla-Ortam
$k = Invoke-TunnelOperation
Kontrol ($k -eq 1 -and (Ic).RejectionMessage -ceq $T.kurulum -and $script:cagrilar.Count -eq 0) 'Tunel: no playit.toml -> 1 kurulum text, no API call'
# g) IPC unavailable -> rundata fallback
Sifirla-Ortam; Write-SecretKey $gizli
Yanit-Kur '/v1/agents/rundata' @((Basari (J '{"agent_id":"ag-7","permissions":{"is_self_managed":false}}')))
Yanit-Kur '/v1/tunnels/list' @((Basari $listeBos))
Yanit-Kur '/v1/tunnels/create' @((HataYaniti 'auth' 'AgentNotSelfManaged' 401))
$k = Invoke-TunnelOperation
$d = Ic
Kontrol ($k -eq 2 -and $d.AgentId -ceq 'ag-7' -and $d.WebsiteRequired -and $script:cagrilar[0].Path -ceq '/v1/agents/rundata' -and $script:cagrilar[0].Anahtar -ceq $gizli) 'Tunel: rundata fallback for agent id; not self-managed -> WebSitesiGerekli'
Sifirla-Ortam; Write-SecretKey $gizli
Yanit-Kur '/v1/agents/rundata' @((HataYaniti 'auth' 'InvalidAgentKey' 401))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 2 -and (Ic).RejectionMessage -ceq $T.gecersiz -and -not (Ic).WebsiteRequired) 'Tunel: revoked key on rundata -> 2 with the invalid-link text'
Sifirla-Ortam; Write-SecretKey $gizli
Yanit-Kur '/v1/agents/rundata' @((Basari (J '{"permissions":{"is_self_managed":true}}')))
$k = Invoke-TunnelOperation
Kontrol ($k -eq 1 -and (Ic).RejectionMessage -ceq $T.ag -and $script:cagrilar.Count -eq 1) 'Tunel: no agent id anywhere -> 1'
Kontrol ((LogMetni) -notmatch $gizli) 'Tunel: secret never in internet.log'

# ================= Islem-Bagla =================
New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
$ziyaret = "Bağlantıyı açın; playit.gg'ye giriş yapın ya da ücretsiz hesap oluşturun."
$onay = "playit.gg sayfasında 'Continue' ve ardından 'Add Agent' ile onaylayın."
$yenilendi = 'Bağlantı yenilendi; yeni bağlantıyı açın.'
$baglandi = "playit.gg hesabına bağlandı. Şimdi 'İnternetten katılım'ı açabilirsiniz; tünel, sunucu açıkken ilk seferde oluşturulur."

Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'WaitingForUserVisit'), (Ret 'CodeExpired'), @{ Status = 'network'; Data = 'connection'; Code = 0 }, @{ Status = 'network'; Data = 'connection'; Code = 0 }, (Basari 'WaitingForUser'), (Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((Ret 'NotAccepted'), (Basari (J ('{"secret_key":"' + $gizli + '"}'))))
Yanit-Kur '/v1/agents/rundata' @((Basari (J '{"agent_id":"ag-9","permissions":{"is_self_managed":true}}')))
$sw = [Diagnostics.Stopwatch]::StartNew()
$k = Invoke-LinkOperation 10 0.5
$sw.Stop()
$kur = @($script:cagrilar | Where-Object { $_.Path -eq '/claim/setup' })
$deg = @($script:cagrilar | Where-Object { $_.Path -eq '/claim/exchange' })
$kod1 = ($kur[0].Govde | ConvertFrom-Json).code
$kod2 = ($kur[2].Govde | ConvertFrom-Json).code
Kontrol (@($k).Count -eq 1 -and $k -is [int] -and $k -eq 0 -and $kur.Count -eq 6 -and $deg.Count -eq 2) ('Bagla: full flow -> exactly one int 0 (' + $sw.ElapsedMilliseconds + ' ms)')
Kontrol ($kod1 -cmatch '^[0-9a-f]{16}$' -and $kod2 -cmatch '^[0-9a-f]{16}$' -and $kod1 -cne $kod2 -and ($kur[1].Govde | ConvertFrom-Json).code -ceq $kod1 -and ($kur[5].Govde | ConvertFrom-Json).code -ceq $kod2) 'Bagla: CodeExpired -> new 16-hex code used afterwards'
Kontrol ($kur[0].Govde -ceq ('{"code":"' + $kod1 + '","agent_type":"self-managed","version":"Minecraft Server Panel 3.0"}') -and [string]::IsNullOrEmpty($kur[0].Anahtar)) 'Bagla: claim/setup body exact, no key'
Kontrol ($deg[0].Govde -ceq ('{"code":"' + $kod2 + '"}') -and [string]::IsNullOrEmpty($deg[0].Anahtar)) 'Bagla: claim/exchange body exact'
Kontrol ($kur[0].Kurulum.Stage -ceq 'running' -and $kur[0].Kurulum.Step -ceq $ziyaret -and $kur[0].Kurulum.ClaimUrl -ceq ('https://playit.gg/claim/' + $kod1) -and $kur[0].Kurulum.Operation -ceq 'link') 'Bagla: kurulum.json shows the claim URL and the first step'
Kontrol ($kur[2].Kurulum.Step -ceq $yenilendi -and $kur[2].Kurulum.ClaimUrl -ceq ('https://playit.gg/claim/' + $kod2)) 'Bagla: kurulum.json updated with the new URL after CodeExpired'
Kontrol ($kur[5].Kurulum.Step -ceq $onay) 'Bagla: WaitingForUser -> approve step shown'
$last = Kurulum
Kontrol ($last.Stage -ceq 'done' -and $null -eq $last.ClaimUrl -and $null -eq $last.Step -and $last.Message -ceq $baglandi) 'Bagla: final kurulum.json tamam, Baglanti null, exact message'
Kontrol ((Bayt-Dokumu $PlayitToml) -ceq (([Text.Encoding]::ASCII.GetBytes('secret_key = "' + $gizli + '"' + "`n") | ForEach-Object { $_.ToString('X2') }) -join ' ')) 'Bagla: playit.toml exact bytes'
$d = Ic
Kontrol ($d.AgentId -ceq 'ag-9' -and $null -eq $d.TunnelId -and $null -eq $d.LastAddress -and $null -eq $d.Rejected -and -not $d.WebsiteRequired) 'Bagla: internet.json reset with AgentId from rundata'
$rd = @($script:cagrilar | Where-Object { $_.Path -eq '/v1/agents/rundata' })
Kontrol ($rd.Count -eq 1 -and $rd[0].Anahtar -ceq $gizli -and $rd[0].Govde -ceq '{}') 'Bagla: rundata with Agent-Key'
$lm = LogMetni
Kontrol ($lm -notmatch $kod1 -and $lm -notmatch $kod2 -and $lm -notmatch $gizli -and $lm -notmatch 'claim/') 'Bagla: internet.log has no code, URL or secret'
Kontrol ($lm -match 'Bağlama kodu yenilendi \(CodeExpired\)\.' -and ([regex]::Matches($lm, 'yeniden deneniyor')).Count -eq 1 -and $lm -match 'Onay verildi; anahtar alınıyor\.' -and $lm -match 'playit\.gg hesabına bağlandı\.') 'Bagla: log lines (network problem logged once)'
Kontrol (-not ([IO.File]::ReadAllText($SetupFile)).Contains($gizli) -and -not ([IO.File]::ReadAllText($InternetFile)).Contains($gizli)) 'Bagla: secret not in kurulum.json / internet.json'

# prechecks
Sifirla-Ortam; Write-SecretKey $gizli
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'Bu bilgisayar zaten bir playit.gg hesabına bağlı. Önce bağlantıyı kaldırın.' -and $script:cagrilar.Count -eq 0) 'Bagla: already linked -> refused'
Sifirla-Ortam; Remove-Item -LiteralPath $PlayitExe -Force
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'Önce playit aracını indirin.' -and (Kurulum).Stage -ceq 'error' -and $script:cagrilar.Count -eq 0) 'Bagla: no playitd.exe -> refused'
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
# rejected / exchange failures / invalid key
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'WaitingForUser'), (Basari 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq "playit.gg'de onay verilmedi." -and $null -eq (Kurulum).ClaimUrl -and -not (Test-Path -LiteralPath $PlayitToml)) 'Bagla: UserRejected -> hata, Baglanti cleared'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((Ret 'CodeNotFound'))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'Onay tamamlanamadı; yeniden deneyin.' -and $null -eq (Kurulum).ClaimUrl) 'Bagla: exchange CodeNotFound -> hata'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((Basari (J '{"secret_key":"xyz"}')))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'Onay tamamlanamadı; yeniden deneyin.' -and -not (Test-Path -LiteralPath $PlayitToml) -and (LogMetni) -match 'geçersiz biçimde bir anahtar') 'Bagla: invalid key returned -> hata, nothing written'
# cancel
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'WaitingForUserVisit'), { [IO.File]::WriteAllText($InternetCancelFile, ''); Basari 'WaitingForUserVisit' }, (Basari 'UserAccepted'))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Stage -ceq 'cancel' -and (Kurulum).Message -ceq 'İptal edildi.' -and $null -eq (Kurulum).ClaimUrl -and -not (Test-Path -LiteralPath $InternetCancelFile) -and $script:cagrilar.Count -eq 2) 'Bagla: cancel marker -> iptal, marker deleted, Baglanti cleared'
# timeout (playit.gg answers, the user never approves)
Sifirla-Ortam
Yanit-Kur '/claim/setup' @(1..400 | ForEach-Object { Basari 'WaitingForUserVisit' })
$sw = [Diagnostics.Stopwatch]::StartNew()
$k = Invoke-LinkOperation 20 0.005
$sw.Stop()
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'Süre doldu; yeniden deneyin.' -and $null -eq (Kurulum).ClaimUrl -and $sw.ElapsedMilliseconds -lt 3000) ('Bagla: timeout -> hata (' + $sw.ElapsedMilliseconds + ' ms)')
# ps-11: playit.gg never reachable -> the timeout says so
Sifirla-Ortam
$k = Invoke-LinkOperation 20 0.005
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyip yeniden deneyin." -and $null -eq (Kurulum).ClaimUrl) 'ps-11: unreachable until the timeout -> network text instead of Süre doldu'
# ps-11: three problems in a row -> shown as a step; the link stays; the normal step returns with the next answer
$agYaniti = @{ Status = 'network'; Data = 'connection'; Code = 0 }
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'WaitingForUserVisit'), $agYaniti, $agYaniti, $agYaniti, (Basari 'WaitingForUserVisit'), (Basari 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
$kur = @($script:cagrilar | Where-Object { $_.Path -eq '/claim/setup' })
$ulasilamiyor = "playit.gg'ye ulaşılamıyor; yeniden deneniyor…"
Kontrol ($kur.Count -eq 6 -and $kur[3].Kurulum.Step -ceq $ziyaret -and $kur[4].Kurulum.Step -ceq $ulasilamiyor -and $kur[4].Kurulum.ClaimUrl -ceq $kur[0].Kurulum.ClaimUrl -and $kur[4].Kurulum.Stage -ceq 'running' -and $kur[5].Kurulum.Step -ceq $ziyaret) 'ps-11: 3 problems in a row -> step text, link kept; next answer restores the step'
# ps-11: exchange refused permanently (error that is not internal) -> hata at once; internal keeps polling
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((HataYaniti 'auth' 'AuthRequired' 401))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'Onay tamamlanamadı; yeniden deneyin.' -and @($script:cagrilar | Where-Object { $_.Path -eq '/claim/exchange' }).Count -eq 1) 'ps-11: exchange auth error -> hata at once'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((HataYaniti 'internal' 'x' 500), (Basari (J ('{"secret_key":"' + $gizli + '"}'))))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 0 -and (Kurulum).Stage -ceq 'done') 'ps-11: exchange internal error -> keeps polling, then linked'
# ps-22: the renewal notice stays until the user opens the new link
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Ret 'CodeExpired'), (Basari 'WaitingForUserVisit'), (Basari 'WaitingForUserVisit'), (Basari 'WaitingForUser'), (Basari 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
$kur = @($script:cagrilar | Where-Object { $_.Path -eq '/claim/setup' })
Kontrol ($kur.Count -eq 5 -and $kur[1].Kurulum.Step -ceq $yenilendi -and $kur[2].Kurulum.Step -ceq $yenilendi -and $kur[3].Kurulum.Step -ceq $yenilendi -and $kur[4].Kurulum.Step -ceq $onay) 'ps-22: renewal notice kept while WaitingForUserVisit; replaced once the user opened the link'
# ps-22: InvalidCode three times in a row -> stop instead of renewing for 15 minutes
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Ret 'InvalidCode'), (Ret 'InvalidCode'), (Ret 'InvalidCode'), (Basari 'UserAccepted'))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and $script:cagrilar.Count -eq 3 -and (Kurulum).Stage -ceq 'error' -and (Kurulum).Message -ceq 'playit.gg bağlama kodunu kabul etmedi; yeniden deneyin.' -and $null -eq (Kurulum).ClaimUrl) 'ps-22: 3 x InvalidCode -> hata, link cleared'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Ret 'InvalidCode'), (Ret 'InvalidCode'), (Basari 'WaitingForUserVisit'), (Ret 'InvalidCode'), (Ret 'InvalidCode'), (Basari 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and $script:cagrilar.Count -eq 6 -and (Kurulum).Message -ceq "playit.gg'de onay verilmedi.") 'ps-22: InvalidCode not in a row -> keeps renewing'
# not self-managed / rundata failure (never fatal)
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((Basari (J ('{"secret_key":"' + $gizli + '"}'))))
Yanit-Kur '/v1/agents/rundata' @((Basari (J '{"agent_id":"ag-3","permissions":{"is_self_managed":false}}')))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 0 -and (Ic).WebsiteRequired -and (Ic).AgentId -ceq 'ag-3') 'Bagla: not self-managed -> WebSitesiGerekli true'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((Basari (J ('{"secret_key":"' + $gizli + '"}'))))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 0 -and $null -eq (Ic).AgentId -and (Kurulum).Stage -ceq 'done') 'Bagla: rundata unreachable -> still linked'
# permanent refusal of /claim/setup -> stop at once (the link must not stay on screen); internal errors keep polling
$kalici = 'playit.gg bağlama isteğini kabul etmedi. Biraz sonra yeniden deneyin; düzelmezse uygulamanın güncel sürümünü kurun.'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((HataYaniti 'validation' 'Agent version must be at most 30 characters'))
$k = Invoke-LinkOperation 10 0.5
$last = Kurulum
Kontrol (@($k).Count -eq 1 -and $k -eq 1 -and $script:cagrilar.Count -eq 1 -and $last.Stage -ceq 'error' -and $last.Message -ceq $kalici -and $null -eq $last.ClaimUrl -and $null -eq $last.Step) 'Bagla: setup validation error -> hata at once, Baglanti cleared'
$lm = LogMetni
Kontrol ($lm -match 'reddetti \(error validation: Agent version must be at most 30 characters \(HTTP 400\)\)\.' -and $lm -notmatch 'yeniden deneniyor' -and $lm -notmatch 'claim/') 'Bagla: refusal reason logged, no retry line, no URL'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'WaitingForUserVisit'), (Ret 'VersionTextTooLong'))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq $kalici -and $null -eq (Kurulum).ClaimUrl -and $script:cagrilar.Count -eq 2 -and (LogMetni) -match 'reddetti \(fail VersionTextTooLong \(HTTP 400\)\)') 'Bagla: other setup fail value -> hata'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((HataYaniti 'auth' 'AuthRequired' 401))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq $kalici -and $script:cagrilar.Count -eq 1) 'Bagla: setup auth error -> hata'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((HataYaniti 'internal' 'x' 500), @{ Status = 'network'; Data = 'TooManyRequests'; Code = 429 }, @{ Status = 'network'; Data = 'HTTP 502'; Code = 502 }, (Basari 'UserAccepted'))
Yanit-Kur '/claim/exchange' @((Basari (J ('{"secret_key":"' + $gizli + '"}'))))
$k = Invoke-LinkOperation 10 0.5
Kontrol ($k -eq 0 -and (Kurulum).Stage -ceq 'done' -and @($script:cagrilar | Where-Object { $_.Path -eq '/claim/setup' }).Count -eq 4) 'Bagla: setup internal/429/502 -> keeps polling, then linked'
# version text ("Program" on playit.gg): ASCII, at most 30 characters; a longer one is cut to 30
Kontrol ($PlayitProgramName.Length -le 30 -and $PlayitProgramName -cmatch '^[ -~]+$') ('version text ASCII and <= 30 chars (' + $PlayitProgramName.Length + ')')
$eskiAd = $PlayitProgramName
$PlayitProgramName = 'MC Sunucu Paneli 2.0 (playitd 2.1.0) uzun ad'
Sifirla-Ortam
Yanit-Kur '/claim/setup' @((Basari 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
$v = [string]($script:cagrilar[0].Govde | ConvertFrom-Json).version
Kontrol ($k -eq 1 -and $v -ceq 'MC Sunucu Paneli 2.0 (playitd' -and $v.Length -le 30) ('longer version text cut to 30: ' + $v)
$PlayitProgramName = $eskiAd

# ================= Islem-Indir (fake loopback HTTP server) =================
Sifirla-Ortam
Remove-Item -LiteralPath $PlayitExe -Force
$gercek = @{ Address = $PlayitUrl; Dimension = $PlayitSize; Sha = $PlayitSha256 }
$veri = New-Object byte[] (300KB); (New-Object Random 7).NextBytes($veri)
$sha = New-Object System.Security.Cryptography.SHA256Managed
$PlayitSize = $veri.Length
$PlayitSha256 = (($sha.ComputeHash($veri) | ForEach-Object { $_.ToString('X2') }) -join '')
$h = Http-Sunucu-Baslat @(@{ Status = 'HTTP/1.1 200 OK'; Govde = $veri; Tur = 'application/octet-stream' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
$record = @(Http-Sunucu-Bitir $h)
Kontrol (@($k).Count -eq 1 -and $k -is [int] -and $k -eq 0 -and (Kurulum).Stage -ceq 'done' -and (Kurulum).Message -ceq 'playit aracı indirildi ve doğrulandı (sürüm 2.1.0).' -and (Kurulum).Operation -ceq 'download') 'Indir: download + verify -> tamam, exact message'
Kontrol ((Get-FileHash -LiteralPath $PlayitExe -Algorithm SHA256).Hash -eq $PlayitSha256 -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: playitd.exe in place, no .part left'
Kontrol ($record[0].Basliklar -match '^GET /playitd\.exe HTTP/1\.1' -and $record[0].Basliklar -match '(?m)^User-Agent: MinecraftServerPanel/3\.0\r$') 'Indir: GET with the User-Agent'
Kontrol ((LogMetni) -match 'İmza denetimi geçmedi \(durum: \w+\); SHA-256 sabitlenmiş değerle aynı olduğu için kabul edildi\.') 'Indir: unsigned file accepted only because the pinned hash matches (logged)'
$k = Invoke-DownloadOperation
Kontrol ($k -eq 0 -and (Kurulum).Message -ceq 'playit aracı zaten hazır.') 'Indir: already present with the pinned hash -> tamam without download'
Remove-Item -LiteralPath $PlayitExe -Force
$kotu = [byte[]]$veri.Clone(); $kotu[1000] = $kotu[1000] -bxor 0xFF
$h = Http-Sunucu-Baslat @(@{ Status = 'HTTP/1.1 200 OK'; Govde = $kotu; Tur = 'application/octet-stream' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
[void](Http-Sunucu-Bitir $h)
Kontrol ($k -eq 1 -and (Kurulum).Stage -ceq 'error' -and (Kurulum).Message -ceq 'İndirilen dosya doğrulanamadı; güvenlik için kullanılmadı.' -and -not (Test-Path -LiteralPath $PlayitExe) -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: hash mismatch -> hata, .part deleted, no exe'
$h = Http-Sunucu-Baslat @(@{ Status = 'HTTP/1.1 200 OK'; Govde = (New-Object byte[] ($veri.Length + 1MB + 70000)); Tur = 'application/octet-stream' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
[void](Http-Sunucu-Bitir $h)
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.' -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: oversized download aborted, .part deleted'
$h = Http-Sunucu-Baslat @(@{ Status = 'HTTP/1.1 404 Not Found'; Govde = 'yok'; Tur = 'text/plain' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
[void](Http-Sunucu-Bitir $h)
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.') 'Indir: HTTP 404 -> hata'
$PlayitUrl = 'http://127.0.0.1:' + $kapaliPort + '/yok.exe'
$k = Invoke-DownloadOperation
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.') 'Indir: unreachable -> hata'
# cancel during a slow download
$h = Http-Sunucu-Baslat @(@{ Status = 'HTTP/1.1 200 OK'; Govde = $veri; Tur = 'application/octet-stream'; ParcaMs = 120 })
$PlayitUrl = $h.Address + '/playitd.exe'
[IO.File]::WriteAllText($InternetCancelFile, '')
$sw = [Diagnostics.Stopwatch]::StartNew()
$k = Invoke-DownloadOperation
$sw.Stop()
Write-Host ('      (cancel returned after ' + $sw.ElapsedMilliseconds + ' ms)')
[void](Http-Sunucu-Bitir $h)
Kontrol ($k -eq 1 -and (Kurulum).Stage -ceq 'cancel' -and (Kurulum).Message -ceq 'İptal edildi.' -and -not (Test-Path -LiteralPath $InternetCancelFile) -and -not (Test-Path -LiteralPath $PlayitExe) -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: cancel marker -> iptal, nothing left'
# a running playitd of this install blocks replacing the tool
$orjSurecler = ${function:Get-PlayitProcesses}
function Get-PlayitProcesses { @([pscustomobject]@{ Id = 1 }) }
$k = Invoke-DownloadOperation
${function:Get-PlayitProcesses} = $orjSurecler
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'İnternetten katılım açıkken araç değiştirilemez.') 'Indir: refused while playitd of this install runs'
$PlayitUrl = $gercek.Address; $PlayitSize = $gercek.Dimension; $PlayitSha256 = $gercek.Sha

# ================= Islem-Sifirla =================
Sifirla-Ortam
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
Write-SecretKey $gizli
Write-InternetState (New-InternetState)
foreach ($n in 'playit.toml.1a2b3c4d.tmp', 'internet.json.1a2b3c4d.tmp', 'baska.txt') { [IO.File]::WriteAllText((Join-Path $veriYolu $n), 'x') }
$orjDurdur = ${function:Stop-PlayitLeftovers}
$script:durdurCagri = 0
function Stop-PlayitLeftovers([int]$waitMs = 5000) { $script:durdurCagri++; return 1 }
$k = Invoke-ResetOperation
Kontrol (@($k).Count -eq 1 -and $k -is [int] -and $k -eq 0 -and (Kurulum).Operation -ceq 'reset' -and (Kurulum).Stage -ceq 'done' -and (Kurulum).Message -ceq 'Bağlantı kaldırıldı. Bu bilgisayarı playit.gg hesabınızdan da silmek için: playit.gg/account/agents') 'Sifirla: tamam with exact message'
Kontrol (-not (Test-Path -LiteralPath $PlayitToml) -and -not (Test-Path -LiteralPath $InternetFile) -and -not (Test-Path -LiteralPath (Join-Path $veriYolu 'playit.toml.1a2b3c4d.tmp')) -and -not (Test-Path -LiteralPath (Join-Path $veriYolu 'internet.json.1a2b3c4d.tmp'))) 'Sifirla: key, internet.json and their temp files deleted'
Kontrol ((Test-Path -LiteralPath $PlayitExe) -and (Test-Path -LiteralPath (Join-Path $veriYolu 'baska.txt')) -and $script:durdurCagri -eq 1 -and (LogMetni) -match 'Çalışan playit aracı durduruldu \(1\)\.') 'Sifirla: playitd.exe and unrelated files kept; running playitd stopped first'
Write-SecretKey $gizli
function Get-PlayitProcesses { @([pscustomobject]@{ Id = 1 }) }
$k = Invoke-ResetOperation
${function:Get-PlayitProcesses} = $orjSurecler
${function:Stop-PlayitLeftovers} = $orjDurdur
Kontrol ($k -eq 1 -and (Kurulum).Message -ceq 'playit aracı kapatılamadı; biraz sonra yeniden deneyin.' -and (Test-Path -LiteralPath $PlayitToml)) 'Sifirla: playitd cannot be stopped -> hata, key kept'
Kontrol ((LogMetni) -notmatch $gizli) 'no secret in internet.log after all flows'

Sonuc-Yaz

# Flows of internet.ps1 (Islem-Tunel, Islem-Bagla, Islem-Indir, Islem-Sifirla) with stubbed Playit-Api / Playit-Durum.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'flow'
. (Join-Path $fakeApp 'internet.ps1')
. (Join-Path $PSScriptRoot 'helpers.ps1')
if ($InternetDataDir -ne $dataPath) { throw 'scratch data folder not in use' }

$T = @{
  site     = "Tüneli playit.gg sitesinden oluşturun: açılan sayfada Minecraft Bedrock > 'Bedrock Dedicated Server' seçip yerel bağlantı noktasını 19132 yapın. Oluşunca adres burada kendiliğinden görünür."
  ag       = "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin."
  verify  = "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın."
  premium  = 'playit.gg bu tünel için ücretli plan istiyor.'
  gecersiz = "playit bağlantısı artık geçerli değil (bu bilgisayar playit.gg hesabından silinmiş olabilir). Panelde 'Bağlantıyı kaldır', ardından 'playit.gg hesabına bağla' ile yeniden bağlayın."
  kurulum  = 'playit kurulumu tamamlanmamış; panelden tamamlayın.'
  tasima   = 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).'
  sunucu   = 'playit.gg şu an isteği işleyemedi; biraz sonra yeniden denenecek.'
}

# ---- stubs ----
$script:calls = New-Object System.Collections.Generic.List[object]
$script:replies = @{}
function Invoke-PlayitApi([string]$path, $body, [string]$key) {
  if ($null -eq $body) { $text = '{}' } elseif ($body -is [string]) { $text = $body } else { $text = ConvertTo-Json -InputObject $body -Depth 10 -Compress }
  $installation = $null
  if (Test-Path -LiteralPath $SetupFile) { $installation = [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json }
  $script:calls.Add(@{ Path = $path; Body = $text; AgentKey = $key; SetupState = $installation })
  $q = $script:replies[$path]
  if ($q -and $q.Count -gt 0) { $r = $q.Dequeue(); if ($r -is [scriptblock]) { return (& $r) }; return $r }
  return @{ Status = 'network'; Data = 'connection'; Code = 0 }
}
function Set-Replies([string]$path, [object[]]$list) { $q = New-Object System.Collections.Queue; foreach ($x in $list) { $q.Enqueue($x) }; $script:replies[$path] = $q }
function Get-SuccessReply($dataValue) { @{ Status = 'success'; Data = $dataValue; Code = 200 } }
function Get-FailReply([string]$enum) { @{ Status = 'fail'; Data = $enum; Code = 400 } }
function Get-ErrorReply([string]$type, [string]$message, [int]$code = 400) { @{ Status = 'error'; Data = (ConvertFrom-Json ('{"type":"' + $type + '","message":"' + $message + '"}')); Code = $code } }
function J([string]$s) { ConvertFrom-Json -InputObject $s }
$script:playitState = $null
function Get-PlayitState { return $script:playitState }
function Reset-Environment {
  $script:calls.Clear(); $script:replies = @{}; $script:playitState = $null
  foreach ($f in @($InternetFile, $SetupFile, $PlayitToml, $InternetCancelFile, $InternetLogFile)) { if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force } }
  [IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`n", (New-Object Text.UTF8Encoding($false)))
}
function Get-InnerState { Read-InternetState }
function Read-SetupJson { [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json }
function Get-LogText { if (Test-Path -LiteralPath $InternetLogFile) { [IO.File]::ReadAllText($InternetLogFile, [Text.Encoding]::UTF8) } else { '' } }
$secretValue = -join (1..32 | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
$listOurs = J '{"tunnels":[{"id":"t-1","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"ag-1","config_data":{"fields":[{"name":"local_port","value":"19132"}]}}}}]}'
$listEmpty = J '{"tunnels":[]}'

# ================= Islem-Tunel =================
# a) existing tunnel found (agent id from IPC get_state)
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1'; Tunnels = @(); Pending = @(); Warnings = @() }
$inner = New-InternetState; $inner.Rejected = '2026-01-01T00:00:00'; $inner.RejectionMessage = 'eski'; Write-InternetState $inner
Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listOurs))
$k = Invoke-TunnelOperation
$d = Get-InnerState
Check (@($k).Count -eq 1 -and $k -is [int]) 'Islem-Tunel returns exactly one int (no stray pipeline output)'
Check ($k -eq 0 -and $d.TunnelId -ceq 't-1' -and $d.AgentId -ceq 'ag-1' -and $null -eq $d.Rejected -and $null -eq $d.RejectionMessage -and $d.LastAttempt -match '^\d{4}-\d\d-\d\dT') 'Tunel: found -> 0, TunelId saved, old refusal cleared'
Check ($script:calls.Count -eq 1 -and $script:calls[0].Path -ceq '/v1/tunnels/list' -and $script:calls[0].Body -ceq '{}' -and $script:calls[0].AgentKey -ceq $secretValue) 'Tunel: only tunnels/list called, with {} and the agent key'
# b) not found -> create (website body)
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listEmpty))
Set-Replies '/v1/tunnels/create' @((Get-SuccessReply (J '{"id":"t-new"}')))
$k = Invoke-TunnelOperation
Check ($k -eq 0 -and (Get-InnerState).TunnelId -ceq 't-new' -and $script:calls.Count -eq 2 -and $script:calls[1].Body -ceq (ConvertTo-Json -InputObject (New-TunnelRequestBody 'ag-1' 19132 $false) -Depth 10 -Compress)) 'Tunel: created with the website body -> 0'
Check ((Get-LogText) -match 'Tünel yok; oluşturuluyor\.' -and (Get-LogText) -match 'Tünel oluşturuldu\.') 'Tunel: create logged'
# c) validation error -> one retry with the old body
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
[IO.File]::WriteAllText($PropertiesFile, "server-port=19140`r`ntransport=nethernet`r`n", (New-Object Text.UTF8Encoding($false)))
Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listEmpty))
Set-Replies '/v1/tunnels/create' @((Get-ErrorReply 'validation' 'unknown field'), (Get-SuccessReply (J '{"id":"t-old"}')))
$k = Invoke-TunnelOperation
$creation = @($script:calls | Where-Object { $_.Path -eq '/v1/tunnels/create' })
Check ($k -eq 0 -and (Get-InnerState).TunnelId -ceq 't-old' -and $creation.Count -eq 2 -and $creation[0].Body -like '{"name":*"local_port","value":"19140"*' -and $creation[1].Body -like '{"ports":*"local_port","value":"19140"*') 'Tunel: validation error -> one retry with the old body; local_port 19140 from server.properties'
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
[IO.File]::WriteAllText($PropertiesFile, "server-port=19140`r`n", (New-Object Text.UTF8Encoding($false)))
Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listOurs))
$k = Invoke-TunnelOperation
Check ($k -eq 0 -and (Get-InnerState).TunnelId -ceq 't-1' -and $script:calls.Count -eq 1) 'Tunel: our tunnel with another local_port is reused (no duplicate created)'
# d) refusals
foreach ($c in @(
    @{ Name = 'RequiresVerifiedAccount'; Y = (Get-FailReply 'RequiresVerifiedAccount'); M = $T.verify; W = $false },
    @{ Name = 'RequiresPlayitPremium'; Y = (Get-FailReply 'RequiresPlayitPremium'); M = $T.premium; W = $true },
    @{ Name = 'auth AgentNotSelfManaged'; Y = (Get-ErrorReply 'auth' 'AgentNotSelfManaged' 401); M = $T.site; W = $true })) {
  Reset-Environment; Write-SecretKey $secretValue
  $script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
  Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listEmpty))
  Set-Replies '/v1/tunnels/create' @($c.Y)
  $k = Invoke-TunnelOperation
  $d = Get-InnerState
  Check ($k -eq 2 -and $d.RejectionMessage -ceq $c.M -and $d.WebsiteRequired -eq $c.W -and $d.Rejected -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d$' -and $null -eq $d.TunnelId) ('Tunel: refused ' + $c.Name + ' -> 2, Reddedildi + RedMesaji, WebSitesiGerekli=' + $c.W)
}
# e) network / server errors -> 1, Reddedildi untouched
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
$inner = New-InternetState; $inner.Rejected = '2026-01-01T00:00:00'; $inner.TunnelId = 't-9'; Write-InternetState $inner
$k = Invoke-TunnelOperation
$d = Get-InnerState
Check ($k -eq 1 -and $d.RejectionMessage -ceq $T.ag -and $d.Rejected -ceq '2026-01-01T00:00:00' -and $d.TunnelId -ceq 't-9') 'Tunel: network error -> 1, RedMesaji network text, Reddedildi kept'
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
Set-Replies '/v1/tunnels/list' @((Get-ErrorReply 'internal' 'x' 500))
$k = Invoke-TunnelOperation
Check ($k -eq 1 -and (Get-InnerState).RejectionMessage -ceq $T.sunucu -and $null -eq (Get-InnerState).Rejected) 'Tunel: error internal -> 1 sunucuHata'
Reset-Environment; Write-SecretKey $secretValue
$script:playitState = @{ Status = 'running'; AgentId = 'ag-1' }
Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listEmpty))
Set-Replies '/v1/tunnels/create' @((Get-SuccessReply 'garip'))
$k = Invoke-TunnelOperation
Check ($k -eq 1 -and (Get-InnerState).RejectionMessage -ceq $T.sunucu) 'Tunel: success without id -> 1'
# f) preflight: transport, missing key -> no API calls
Reset-Environment; Write-SecretKey $secretValue
[IO.File]::WriteAllText($PropertiesFile, "transport=raknet`r`n", (New-Object Text.UTF8Encoding($false)))
$k = Invoke-TunnelOperation
Check ($k -eq 1 -and (Get-InnerState).RejectionMessage -ceq $T.tasima -and $script:calls.Count -eq 0 -and $null -eq (Get-InnerState).Rejected) 'Tunel: transport=raknet -> 1, no API call'
Reset-Environment
$k = Invoke-TunnelOperation
Check ($k -eq 1 -and (Get-InnerState).RejectionMessage -ceq $T.kurulum -and $script:calls.Count -eq 0) 'Tunel: no playit.toml -> 1 kurulum text, no API call'
# g) IPC unavailable -> rundata fallback
Reset-Environment; Write-SecretKey $secretValue
Set-Replies '/v1/agents/rundata' @((Get-SuccessReply (J '{"agent_id":"ag-7","permissions":{"is_self_managed":false}}')))
Set-Replies '/v1/tunnels/list' @((Get-SuccessReply $listEmpty))
Set-Replies '/v1/tunnels/create' @((Get-ErrorReply 'auth' 'AgentNotSelfManaged' 401))
$k = Invoke-TunnelOperation
$d = Get-InnerState
Check ($k -eq 2 -and $d.AgentId -ceq 'ag-7' -and $d.WebsiteRequired -and $script:calls[0].Path -ceq '/v1/agents/rundata' -and $script:calls[0].AgentKey -ceq $secretValue) 'Tunel: rundata fallback for agent id; not self-managed -> WebSitesiGerekli'
Reset-Environment; Write-SecretKey $secretValue
Set-Replies '/v1/agents/rundata' @((Get-ErrorReply 'auth' 'InvalidAgentKey' 401))
$k = Invoke-TunnelOperation
Check ($k -eq 2 -and (Get-InnerState).RejectionMessage -ceq $T.gecersiz -and -not (Get-InnerState).WebsiteRequired) 'Tunel: revoked key on rundata -> 2 with the invalid-link text'
Reset-Environment; Write-SecretKey $secretValue
Set-Replies '/v1/agents/rundata' @((Get-SuccessReply (J '{"permissions":{"is_self_managed":true}}')))
$k = Invoke-TunnelOperation
Check ($k -eq 1 -and (Get-InnerState).RejectionMessage -ceq $T.ag -and $script:calls.Count -eq 1) 'Tunel: no agent id anywhere -> 1'
Check ((Get-LogText) -notmatch $secretValue) 'Tunel: secret never in internet.log'

# ================= Islem-Bagla =================
New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
$visitText = "Bağlantıyı açın; playit.gg'ye giriş yapın ya da ücretsiz hesap oluşturun."
$confirmation = "playit.gg sayfasında 'Continue' ve ardından 'Add Agent' ile onaylayın."
$renewed = 'Bağlantı yenilendi; yeni bağlantıyı açın.'
$connected = "playit.gg hesabına bağlandı. Şimdi 'İnternetten katılım'ı açabilirsiniz; tünel, sunucu açıkken ilk seferde oluşturulur."

Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'WaitingForUserVisit'), (Get-FailReply 'CodeExpired'), @{ Status = 'network'; Data = 'connection'; Code = 0 }, @{ Status = 'network'; Data = 'connection'; Code = 0 }, (Get-SuccessReply 'WaitingForUser'), (Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-FailReply 'NotAccepted'), (Get-SuccessReply (J ('{"secret_key":"' + $secretValue + '"}'))))
Set-Replies '/v1/agents/rundata' @((Get-SuccessReply (J '{"agent_id":"ag-9","permissions":{"is_self_managed":true}}')))
$sw = [Diagnostics.Stopwatch]::StartNew()
$k = Invoke-LinkOperation 10 0.5
$sw.Stop()
$setupCalls = @($script:calls | Where-Object { $_.Path -eq '/claim/setup' })
$exchangeCalls = @($script:calls | Where-Object { $_.Path -eq '/claim/exchange' })
$code1 = ($setupCalls[0].Body | ConvertFrom-Json).code
$code2 = ($setupCalls[2].Body | ConvertFrom-Json).code
Check (@($k).Count -eq 1 -and $k -is [int] -and $k -eq 0 -and $setupCalls.Count -eq 6 -and $exchangeCalls.Count -eq 2) ('Bagla: full flow -> exactly one int 0 (' + $sw.ElapsedMilliseconds + ' ms)')
Check ($code1 -cmatch '^[0-9a-f]{16}$' -and $code2 -cmatch '^[0-9a-f]{16}$' -and $code1 -cne $code2 -and ($setupCalls[1].Body | ConvertFrom-Json).code -ceq $code1 -and ($setupCalls[5].Body | ConvertFrom-Json).code -ceq $code2) 'Bagla: CodeExpired -> new 16-hex code used afterwards'
Check ($setupCalls[0].Body -ceq ('{"code":"' + $code1 + '","agent_type":"self-managed","version":"Minecraft Server Panel 3.0"}') -and [string]::IsNullOrEmpty($setupCalls[0].AgentKey)) 'Bagla: claim/setup body exact, no key'
Check ($exchangeCalls[0].Body -ceq ('{"code":"' + $code2 + '"}') -and [string]::IsNullOrEmpty($exchangeCalls[0].AgentKey)) 'Bagla: claim/exchange body exact'
Check ($setupCalls[0].SetupState.Stage -ceq 'running' -and $setupCalls[0].SetupState.Step -ceq $visitText -and $setupCalls[0].SetupState.ClaimUrl -ceq ('https://playit.gg/claim/' + $code1) -and $setupCalls[0].SetupState.Operation -ceq 'link') 'Bagla: kurulum.json shows the claim URL and the first step'
Check ($setupCalls[2].SetupState.Step -ceq $renewed -and $setupCalls[2].SetupState.ClaimUrl -ceq ('https://playit.gg/claim/' + $code2)) 'Bagla: kurulum.json updated with the new URL after CodeExpired'
Check ($setupCalls[5].SetupState.Step -ceq $confirmation) 'Bagla: WaitingForUser -> approve step shown'
$last = Read-SetupJson
Check ($last.Stage -ceq 'done' -and $null -eq $last.ClaimUrl -and $null -eq $last.Step -and $last.Message -ceq $connected) 'Bagla: final kurulum.json tamam, Baglanti null, exact message'
Check ((Get-ByteDump $PlayitToml) -ceq (([Text.Encoding]::ASCII.GetBytes('secret_key = "' + $secretValue + '"' + "`n") | ForEach-Object { $_.ToString('X2') }) -join ' ')) 'Bagla: playit.toml exact bytes'
$d = Get-InnerState
Check ($d.AgentId -ceq 'ag-9' -and $null -eq $d.TunnelId -and $null -eq $d.LastAddress -and $null -eq $d.Rejected -and -not $d.WebsiteRequired) 'Bagla: internet.json reset with AgentId from rundata'
$rd = @($script:calls | Where-Object { $_.Path -eq '/v1/agents/rundata' })
Check ($rd.Count -eq 1 -and $rd[0].AgentKey -ceq $secretValue -and $rd[0].Body -ceq '{}') 'Bagla: rundata with Agent-Key'
$lm = Get-LogText
Check ($lm -notmatch $code1 -and $lm -notmatch $code2 -and $lm -notmatch $secretValue -and $lm -notmatch 'claim/') 'Bagla: internet.log has no code, URL or secret'
Check ($lm -match 'Bağlama kodu yenilendi \(CodeExpired\)\.' -and ([regex]::Matches($lm, 'yeniden deneniyor')).Count -eq 1 -and $lm -match 'Onay verildi; anahtar alınıyor\.' -and $lm -match 'playit\.gg hesabına bağlandı\.') 'Bagla: log lines (network problem logged once)'
Check (-not ([IO.File]::ReadAllText($SetupFile)).Contains($secretValue) -and -not ([IO.File]::ReadAllText($InternetFile)).Contains($secretValue)) 'Bagla: secret not in kurulum.json / internet.json'

# prechecks
Reset-Environment; Write-SecretKey $secretValue
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'Bu bilgisayar zaten bir playit.gg hesabına bağlı. Önce bağlantıyı kaldırın.' -and $script:calls.Count -eq 0) 'Bagla: already linked -> refused'
Reset-Environment; Remove-Item -LiteralPath $PlayitExe -Force
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'Önce playit aracını indirin.' -and (Read-SetupJson).Stage -ceq 'error' -and $script:calls.Count -eq 0) 'Bagla: no playitd.exe -> refused'
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
# rejected / exchange failures / invalid key
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'WaitingForUser'), (Get-SuccessReply 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq "playit.gg'de onay verilmedi." -and $null -eq (Read-SetupJson).ClaimUrl -and -not (Test-Path -LiteralPath $PlayitToml)) 'Bagla: UserRejected -> hata, Baglanti cleared'
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-FailReply 'CodeNotFound'))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'Onay tamamlanamadı; yeniden deneyin.' -and $null -eq (Read-SetupJson).ClaimUrl) 'Bagla: exchange CodeNotFound -> hata'
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-SuccessReply (J '{"secret_key":"xyz"}')))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'Onay tamamlanamadı; yeniden deneyin.' -and -not (Test-Path -LiteralPath $PlayitToml) -and (Get-LogText) -match 'geçersiz biçimde bir anahtar') 'Bagla: invalid key returned -> hata, nothing written'
# cancel
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'WaitingForUserVisit'), { [IO.File]::WriteAllText($InternetCancelFile, ''); Get-SuccessReply 'WaitingForUserVisit' }, (Get-SuccessReply 'UserAccepted'))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Stage -ceq 'cancel' -and (Read-SetupJson).Message -ceq 'İptal edildi.' -and $null -eq (Read-SetupJson).ClaimUrl -and -not (Test-Path -LiteralPath $InternetCancelFile) -and $script:calls.Count -eq 2) 'Bagla: cancel marker -> iptal, marker deleted, Baglanti cleared'
# timeout (playit.gg answers, the user never approves)
Reset-Environment
Set-Replies '/claim/setup' @(1..400 | ForEach-Object { Get-SuccessReply 'WaitingForUserVisit' })
$sw = [Diagnostics.Stopwatch]::StartNew()
$k = Invoke-LinkOperation 20 0.005
$sw.Stop()
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'Süre doldu; yeniden deneyin.' -and $null -eq (Read-SetupJson).ClaimUrl -and $sw.ElapsedMilliseconds -lt 3000) ('Bagla: timeout -> hata (' + $sw.ElapsedMilliseconds + ' ms)')
# ps-11: playit.gg never reachable -> the timeout says so
Reset-Environment
$k = Invoke-LinkOperation 20 0.005
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyip yeniden deneyin." -and $null -eq (Read-SetupJson).ClaimUrl) 'ps-11: unreachable until the timeout -> network text instead of Süre doldu'
# ps-11: three problems in a row -> shown as a step; the link stays; the normal step returns with the next answer
$netReply = @{ Status = 'network'; Data = 'connection'; Code = 0 }
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'WaitingForUserVisit'), $netReply, $netReply, $netReply, (Get-SuccessReply 'WaitingForUserVisit'), (Get-SuccessReply 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
$setupCalls = @($script:calls | Where-Object { $_.Path -eq '/claim/setup' })
$unreachable = "playit.gg'ye ulaşılamıyor; yeniden deneniyor…"
Check ($setupCalls.Count -eq 6 -and $setupCalls[3].SetupState.Step -ceq $visitText -and $setupCalls[4].SetupState.Step -ceq $unreachable -and $setupCalls[4].SetupState.ClaimUrl -ceq $setupCalls[0].SetupState.ClaimUrl -and $setupCalls[4].SetupState.Stage -ceq 'running' -and $setupCalls[5].SetupState.Step -ceq $visitText) 'ps-11: 3 problems in a row -> step text, link kept; next answer restores the step'
# ps-11: exchange refused permanently (error that is not internal) -> hata at once; internal keeps polling
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-ErrorReply 'auth' 'AuthRequired' 401))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'Onay tamamlanamadı; yeniden deneyin.' -and @($script:calls | Where-Object { $_.Path -eq '/claim/exchange' }).Count -eq 1) 'ps-11: exchange auth error -> hata at once'
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-ErrorReply 'internal' 'x' 500), (Get-SuccessReply (J ('{"secret_key":"' + $secretValue + '"}'))))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 0 -and (Read-SetupJson).Stage -ceq 'done') 'ps-11: exchange internal error -> keeps polling, then linked'
# ps-22: the renewal notice stays until the user opens the new link
Reset-Environment
Set-Replies '/claim/setup' @((Get-FailReply 'CodeExpired'), (Get-SuccessReply 'WaitingForUserVisit'), (Get-SuccessReply 'WaitingForUserVisit'), (Get-SuccessReply 'WaitingForUser'), (Get-SuccessReply 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
$setupCalls = @($script:calls | Where-Object { $_.Path -eq '/claim/setup' })
Check ($setupCalls.Count -eq 5 -and $setupCalls[1].SetupState.Step -ceq $renewed -and $setupCalls[2].SetupState.Step -ceq $renewed -and $setupCalls[3].SetupState.Step -ceq $renewed -and $setupCalls[4].SetupState.Step -ceq $confirmation) 'ps-22: renewal notice kept while WaitingForUserVisit; replaced once the user opened the link'
# ps-22: InvalidCode three times in a row -> stop instead of renewing for 15 minutes
Reset-Environment
Set-Replies '/claim/setup' @((Get-FailReply 'InvalidCode'), (Get-FailReply 'InvalidCode'), (Get-FailReply 'InvalidCode'), (Get-SuccessReply 'UserAccepted'))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and $script:calls.Count -eq 3 -and (Read-SetupJson).Stage -ceq 'error' -and (Read-SetupJson).Message -ceq 'playit.gg bağlama kodunu kabul etmedi; yeniden deneyin.' -and $null -eq (Read-SetupJson).ClaimUrl) 'ps-22: 3 x InvalidCode -> hata, link cleared'
Reset-Environment
Set-Replies '/claim/setup' @((Get-FailReply 'InvalidCode'), (Get-FailReply 'InvalidCode'), (Get-SuccessReply 'WaitingForUserVisit'), (Get-FailReply 'InvalidCode'), (Get-FailReply 'InvalidCode'), (Get-SuccessReply 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and $script:calls.Count -eq 6 -and (Read-SetupJson).Message -ceq "playit.gg'de onay verilmedi.") 'ps-22: InvalidCode not in a row -> keeps renewing'
# not self-managed / rundata failure (never fatal)
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-SuccessReply (J ('{"secret_key":"' + $secretValue + '"}'))))
Set-Replies '/v1/agents/rundata' @((Get-SuccessReply (J '{"agent_id":"ag-3","permissions":{"is_self_managed":false}}')))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 0 -and (Get-InnerState).WebsiteRequired -and (Get-InnerState).AgentId -ceq 'ag-3') 'Bagla: not self-managed -> WebSitesiGerekli true'
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-SuccessReply (J ('{"secret_key":"' + $secretValue + '"}'))))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 0 -and $null -eq (Get-InnerState).AgentId -and (Read-SetupJson).Stage -ceq 'done') 'Bagla: rundata unreachable -> still linked'
# permanent refusal of /claim/setup -> stop at once (the link must not stay on screen); internal errors keep polling
$persistent = 'playit.gg bağlama isteğini kabul etmedi. Biraz sonra yeniden deneyin; düzelmezse uygulamanın güncel sürümünü kurun.'
Reset-Environment
Set-Replies '/claim/setup' @((Get-ErrorReply 'validation' 'Agent version must be at most 30 characters'))
$k = Invoke-LinkOperation 10 0.5
$last = Read-SetupJson
Check (@($k).Count -eq 1 -and $k -eq 1 -and $script:calls.Count -eq 1 -and $last.Stage -ceq 'error' -and $last.Message -ceq $persistent -and $null -eq $last.ClaimUrl -and $null -eq $last.Step) 'Bagla: setup validation error -> hata at once, Baglanti cleared'
$lm = Get-LogText
Check ($lm -match 'reddetti \(error validation: Agent version must be at most 30 characters \(HTTP 400\)\)\.' -and $lm -notmatch 'yeniden deneniyor' -and $lm -notmatch 'claim/') 'Bagla: refusal reason logged, no retry line, no URL'
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'WaitingForUserVisit'), (Get-FailReply 'VersionTextTooLong'))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq $persistent -and $null -eq (Read-SetupJson).ClaimUrl -and $script:calls.Count -eq 2 -and (Get-LogText) -match 'reddetti \(fail VersionTextTooLong \(HTTP 400\)\)') 'Bagla: other setup fail value -> hata'
Reset-Environment
Set-Replies '/claim/setup' @((Get-ErrorReply 'auth' 'AuthRequired' 401))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq $persistent -and $script:calls.Count -eq 1) 'Bagla: setup auth error -> hata'
Reset-Environment
Set-Replies '/claim/setup' @((Get-ErrorReply 'internal' 'x' 500), @{ Status = 'network'; Data = 'TooManyRequests'; Code = 429 }, @{ Status = 'network'; Data = 'HTTP 502'; Code = 502 }, (Get-SuccessReply 'UserAccepted'))
Set-Replies '/claim/exchange' @((Get-SuccessReply (J ('{"secret_key":"' + $secretValue + '"}'))))
$k = Invoke-LinkOperation 10 0.5
Check ($k -eq 0 -and (Read-SetupJson).Stage -ceq 'done' -and @($script:calls | Where-Object { $_.Path -eq '/claim/setup' }).Count -eq 4) 'Bagla: setup internal/429/502 -> keeps polling, then linked'
# version text ("Program" on playit.gg): ASCII, at most 30 characters; a longer one is cut to 30
Check ($PlayitProgramName.Length -le 30 -and $PlayitProgramName -cmatch '^[ -~]+$') ('version text ASCII and <= 30 chars (' + $PlayitProgramName.Length + ')')
$oldName = $PlayitProgramName
$PlayitProgramName = 'MC Sunucu Paneli 2.0 (playitd 2.1.0) uzun ad'
Reset-Environment
Set-Replies '/claim/setup' @((Get-SuccessReply 'UserRejected'))
$k = Invoke-LinkOperation 10 0.5
$v = [string]($script:calls[0].Body | ConvertFrom-Json).version
Check ($k -eq 1 -and $v -ceq 'MC Sunucu Paneli 2.0 (playitd' -and $v.Length -le 30) ('longer version text cut to 30: ' + $v)
$PlayitProgramName = $oldName

# ================= Islem-Indir (fake loopback HTTP server) =================
Reset-Environment
Remove-Item -LiteralPath $PlayitExe -Force
$realOne = @{ Address = $PlayitUrl; Dimension = $PlayitSize; Sha = $PlayitSha256 }
$dataValue = New-Object byte[] (300KB); (New-Object Random 7).NextBytes($dataValue)
$sha = New-Object System.Security.Cryptography.SHA256Managed
$PlayitSize = $dataValue.Length
$PlayitSha256 = (($sha.ComputeHash($dataValue) | ForEach-Object { $_.ToString('X2') }) -join '')
$h = Start-HttpServer @(@{ Status = 'HTTP/1.1 200 OK'; Body = $dataValue; ContentType = 'application/octet-stream' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
$record = @(Stop-HttpServer $h)
Check (@($k).Count -eq 1 -and $k -is [int] -and $k -eq 0 -and (Read-SetupJson).Stage -ceq 'done' -and (Read-SetupJson).Message -ceq 'playit aracı indirildi ve doğrulandı (sürüm 2.1.0).' -and (Read-SetupJson).Operation -ceq 'download') 'Indir: download + verify -> tamam, exact message'
Check ((Get-FileHash -LiteralPath $PlayitExe -Algorithm SHA256).Hash -eq $PlayitSha256 -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: playitd.exe in place, no .part left'
Check ($record[0].Headers -match '^GET /playitd\.exe HTTP/1\.1' -and $record[0].Headers -match '(?m)^User-Agent: MinecraftServerPanel/3\.0\r$') 'Indir: GET with the User-Agent'
Check ((Get-LogText) -match 'İmza denetimi geçmedi \(durum: \w+\); SHA-256 sabitlenmiş değerle aynı olduğu için kabul edildi\.') 'Indir: unsigned file accepted only because the pinned hash matches (logged)'
$k = Invoke-DownloadOperation
Check ($k -eq 0 -and (Read-SetupJson).Message -ceq 'playit aracı zaten hazır.') 'Indir: already present with the pinned hash -> tamam without download'
Remove-Item -LiteralPath $PlayitExe -Force
$badOne = [byte[]]$dataValue.Clone(); $badOne[1000] = $badOne[1000] -bxor 0xFF
$h = Start-HttpServer @(@{ Status = 'HTTP/1.1 200 OK'; Body = $badOne; ContentType = 'application/octet-stream' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
[void](Stop-HttpServer $h)
Check ($k -eq 1 -and (Read-SetupJson).Stage -ceq 'error' -and (Read-SetupJson).Message -ceq 'İndirilen dosya doğrulanamadı; güvenlik için kullanılmadı.' -and -not (Test-Path -LiteralPath $PlayitExe) -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: hash mismatch -> hata, .part deleted, no exe'
$h = Start-HttpServer @(@{ Status = 'HTTP/1.1 200 OK'; Body = (New-Object byte[] ($dataValue.Length + 1MB + 70000)); ContentType = 'application/octet-stream' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
[void](Stop-HttpServer $h)
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.' -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: oversized download aborted, .part deleted'
$h = Start-HttpServer @(@{ Status = 'HTTP/1.1 404 Not Found'; Body = 'yok'; ContentType = 'text/plain' })
$PlayitUrl = $h.Address + '/playitd.exe'
$k = Invoke-DownloadOperation
[void](Stop-HttpServer $h)
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.') 'Indir: HTTP 404 -> hata'
$PlayitUrl = 'http://127.0.0.1:' + $closedPort + '/yok.exe'
$k = Invoke-DownloadOperation
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.') 'Indir: unreachable -> hata'
# cancel during a slow download
$h = Start-HttpServer @(@{ Status = 'HTTP/1.1 200 OK'; Body = $dataValue; ContentType = 'application/octet-stream'; ChunkMs = 120 })
$PlayitUrl = $h.Address + '/playitd.exe'
[IO.File]::WriteAllText($InternetCancelFile, '')
$sw = [Diagnostics.Stopwatch]::StartNew()
$k = Invoke-DownloadOperation
$sw.Stop()
Write-Host ('      (cancel returned after ' + $sw.ElapsedMilliseconds + ' ms)')
[void](Stop-HttpServer $h)
Check ($k -eq 1 -and (Read-SetupJson).Stage -ceq 'cancel' -and (Read-SetupJson).Message -ceq 'İptal edildi.' -and -not (Test-Path -LiteralPath $InternetCancelFile) -and -not (Test-Path -LiteralPath $PlayitExe) -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part').Count -eq 0) 'Indir: cancel marker -> iptal, nothing left'
# a running playitd of this install blocks replacing the tool
$origProcs = ${function:Get-PlayitProcesses}
function Get-PlayitProcesses { @([pscustomobject]@{ Id = 1 }) }
$k = Invoke-DownloadOperation
${function:Get-PlayitProcesses} = $origProcs
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'İnternetten katılım açıkken araç değiştirilemez.') 'Indir: refused while playitd of this install runs'
$PlayitUrl = $realOne.Address; $PlayitSize = $realOne.Dimension; $PlayitSha256 = $realOne.Sha

# ================= Islem-Sifirla =================
Reset-Environment
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
Write-SecretKey $secretValue
Write-InternetState (New-InternetState)
foreach ($n in 'playit.toml.1a2b3c4d.tmp', 'internet.json.1a2b3c4d.tmp', 'baska.txt') { [IO.File]::WriteAllText((Join-Path $dataPath $n), 'x') }
$origStop = ${function:Stop-PlayitLeftovers}
$script:stopCall = 0
function Stop-PlayitLeftovers([int]$waitMs = 5000) { $script:stopCall++; return 1 }
$k = Invoke-ResetOperation
Check (@($k).Count -eq 1 -and $k -is [int] -and $k -eq 0 -and (Read-SetupJson).Operation -ceq 'reset' -and (Read-SetupJson).Stage -ceq 'done' -and (Read-SetupJson).Message -ceq 'Bağlantı kaldırıldı. Bu bilgisayarı playit.gg hesabınızdan da silmek için: playit.gg/account/agents') 'Sifirla: tamam with exact message'
Check (-not (Test-Path -LiteralPath $PlayitToml) -and -not (Test-Path -LiteralPath $InternetFile) -and -not (Test-Path -LiteralPath (Join-Path $dataPath 'playit.toml.1a2b3c4d.tmp')) -and -not (Test-Path -LiteralPath (Join-Path $dataPath 'internet.json.1a2b3c4d.tmp'))) 'Sifirla: key, internet.json and their temp files deleted'
Check ((Test-Path -LiteralPath $PlayitExe) -and (Test-Path -LiteralPath (Join-Path $dataPath 'baska.txt')) -and $script:stopCall -eq 1 -and (Get-LogText) -match 'Çalışan playit aracı durduruldu \(1\)\.') 'Sifirla: playitd.exe and unrelated files kept; running playitd stopped first'
Write-SecretKey $secretValue
function Get-PlayitProcesses { @([pscustomobject]@{ Id = 1 }) }
$k = Invoke-ResetOperation
${function:Get-PlayitProcesses} = $origProcs
${function:Stop-PlayitLeftovers} = $origStop
Check ($k -eq 1 -and (Read-SetupJson).Message -ceq 'playit aracı kapatılamadı; biraz sonra yeniden deneyin.' -and (Test-Path -LiteralPath $PlayitToml)) 'Sifirla: playitd cannot be stopped -> hata, key kept'
Check ((Get-LogText) -notmatch $secretValue) 'no secret in internet.log after all flows'

Write-Outcome

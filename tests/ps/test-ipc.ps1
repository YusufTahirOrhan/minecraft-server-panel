# Playit-Ipc / Playit-Durum against a fake named-pipe server, Playit-Api against a fake loopback HTTP server.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'ipc'
. (Join-Path $sahteYon 'internet.ps1')
. (Join-Path $PSScriptRoot 'helpers.ps1')
if ($PlayitPipeName -ne $testBoru) { throw 'test pipe name not in use' }

function Sure([scriptblock]$b) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $r = $null; $errorRecord = $null
  try { $r = & $b } catch { $errorRecord = $_.Exception.Message }
  $sw.Stop()
  return @{ Sonuc = $r; Ms = $sw.ElapsedMilliseconds; Hata = $errorRecord }
}

$durumOrnek = '{"type":"state","data":{"state":"running","data":{"version":"2.1.0","tunnels":[{"id":"t-1","display_address":"abc.gl.joinmc.link:19132","destination":"127.0.0.1:19132","is_disabled":false,"disabled_reason":null}],"pending_tunnels":[{"id":"p-1","status_msg":"allocating"}],"notices":[{"priority":"High","message":"duyuru","resolve_link":null}],"account_status":"verified","agent_id":"ag-1","login_link":null,"start_time":0}}}'

# ---- A) normal hello + get_state; an event and a reply to another request come first ----
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; IstekOku = $true; Yanitlar = @('{"message_kind":"event","data":{"type":"state_changed"}}', (Yanit-Satiri '{"type":"state","data":{"state":"starting"}}' 7), (Yanit-Satiri $durumOrnek 1)) }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Hata -and $r.Sonuc.type -ceq 'state' -and $r.Sonuc.data.state -ceq 'running' -and @($r.Sonuc.data.data.tunnels).Count -eq 1) ('get_state -> running response (' + $r.Ms + ' ms)')
Kontrol ($s.Istek -ceq '{"ipc_version":3,"request_id":1,"request":{"type":"get_state"}}') ('request line exact: ' + $s.Istek)
Kontrol ($s.IstekHex.StartsWith('7B ') -and $s.IstekHex -notmatch '\b0D\b' -and $s.IstekHex -notmatch '^EF BB BF') 'request: first byte "{", no BOM, no CR (LF-terminated)'
Kontrol ($r.Ms -lt 1500) 'answered quickly'

# ---- B) wrong ipc_version -> null, no request sent ----
$t = Boru-Sunucu-Baslat @{ Merhaba = '{"message_kind":"hello","data":{"protocol":{"ipc_version":2}}}'; IstekOku = $true }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Sonuc -and $null -eq $r.Hata) 'ipc_version 2 -> null, no exception'
Kontrol ($s.Eof -and $s.Istek -ceq '') ('no request written after a wrong hello (server saw EOF): Eof=' + $s.Eof)

# ---- C) never answers (no hello) -> null within ~3 s ----
$t = Boru-Sunucu-Baslat @{ Tut = 3500 }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Sonuc -and $null -eq $r.Hata -and $r.Ms -ge 1500 -and $r.Ms -le 3300) ('silent server -> null after ' + $r.Ms + ' ms')

# ---- D) hello, then no response -> null within ~3 s ----
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; IstekOku = $true; Tut = 3500 }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Sonuc -and $r.Ms -le 3300 -and $s.Istek -ceq '{"ipc_version":3,"request_id":1,"request":{"type":"get_state"}}') ('hello then silence -> null after ' + $r.Ms + ' ms (request was sent)')

# ---- E) slow hello (1.5 s) then silence -> total cap ~3 s ----
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; Gecikme = 1500; IstekOku = $true; Tut = 3000 }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Sonuc -and $r.Ms -ge 2500 -and $r.Ms -le 3400) ('slow hello + silence -> null after ' + $r.Ms + ' ms (3 s total budget)')

# ---- F) no server -> null after the 1 s connect timeout ----
$r = Sure { Invoke-PlayitIpc 'get_state' }
Kontrol ($null -eq $r.Sonuc -and $null -eq $r.Hata -and $r.Ms -ge 900 -and $r.Ms -le 2000) ('no pipe -> null after ' + $r.Ms + ' ms')

# ---- G) stop ----
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; IstekOku = $true; Yanitlar = @((Yanit-Satiri '{"type":"stop","data":{"accepted":true,"message":"shutdown requested"}}' 1)) }
$r = Sure { Invoke-PlayitIpc 'stop' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($r.Sonuc.type -ceq 'stop' -and $r.Sonuc.data.accepted -eq $true -and $s.Istek -ceq '{"ipc_version":3,"request_id":1,"request":{"type":"stop"}}') ('stop request exact and accepted: ' + $s.Istek)

# ---- H) invalid request names never reach the pipe ----
$r = Sure { Invoke-PlayitIpc 'get-state' }
$r2 = Sure { Invoke-PlayitIpc 'x"}' }
Kontrol ($null -eq $r.Sonuc -and $null -eq $r2.Sonuc -and $r.Ms -lt 200 -and $r2.Ms -lt 200) 'invalid request type -> null without connecting'

# ---- I) hello then the server closes ----
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; Kapat = $true }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Sonuc -and $null -eq $r.Hata -and $r.Ms -lt 1500) ('server closes after hello -> null after ' + $r.Ms + ' ms')

# ---- J) response without request_id is accepted; K) garbage -> null ----
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; IstekOku = $true; Yanitlar = @((Yanit-Satiri '{"type":"state","data":{"state":"starting"}}' $null)) }
$r = Sure { Invoke-PlayitIpc 'get_state' }
[void](Boru-Sunucu-Bitir $t)
Kontrol ($r.Sonuc.data.state -ceq 'starting') 'response with request_id null accepted'
$t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; IstekOku = $true; Yanitlar = @('bu json degil') }
$r = Sure { Invoke-PlayitIpc 'get_state' }
[void](Boru-Sunucu-Bitir $t)
Kontrol ($null -eq $r.Sonuc -and $null -eq $r.Hata) 'garbage line -> null, no exception'
$t = Boru-Sunucu-Baslat @{ Merhaba = '{"message_kind":"response","data":{"ipc_version":3,"request_id":0,"response":{"type":"error","data":{"code":"access_denied","message":"no"}}}}'; IstekOku = $true }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Boru-Sunucu-Bitir $t
Kontrol ($null -eq $r.Sonuc -and $s.Istek -ceq '') 'access_denied frame instead of hello -> null, no request'

# ---- L) Playit-Durum summaries ----
function Durum-Dene([string]$yanit) {
  $t = Boru-Sunucu-Baslat @{ Merhaba = $merhabaV3; IstekOku = $true; Yanitlar = @((Yanit-Satiri $yanit 1)) }
  $d = Get-PlayitState
  [void](Boru-Sunucu-Bitir $t)
  return $d
}
$d = Durum-Dene $durumOrnek
Kontrol ($d.Status -ceq 'running' -and @($d.Tunnels).Count -eq 1 -and @($d.Pending).Count -eq 1 -and @($d.Warnings).Count -eq 1 -and $d.AgentId -ceq 'ag-1' -and $null -eq $d.Error) 'Playit-Durum running summary'
Kontrol ((Get-PlayerAddress $d.Tunnels[0].display_address) -ceq 'abc.gl.joinmc.link' -and (Select-Tunnel $d.Tunnels $null 19132).id -ceq 't-1') 'address from get_state'
$d = Durum-Dene '{"type":"state","data":{"state":"running","data":{"version":"2.1.0","tunnels":[],"pending_tunnels":[],"notices":[],"agent_id":null}}}'
Kontrol ($d.Status -ceq 'running' -and @($d.Tunnels).Count -eq 0 -and $null -eq $d.AgentId) 'running with empty lists'
$d = Durum-Dene '{"type":"state","data":{"state":"waiting_for_secret"}}'
Kontrol ($d.Status -ceq 'waiting_for_secret' -and $null -eq $d.Error) 'waiting_for_secret'
$d = Durum-Dene '{"type":"state","data":{"state":"has_invalid_secret","data":{"code":"invalid_secret","message":"Invalid secret file","retryable":false,"details":null}}}'
Kontrol ($d.Status -ceq 'has_invalid_secret' -and $d.Error.Code -ceq 'invalid_secret') 'has_invalid_secret with ServiceError'
$d = Durum-Dene '{"type":"state","data":{"state":"disabled_over_limit","data":{"code":"agent_disabled_over_limit","message":"over limit","retryable":true,"details":null}}}'
Kontrol ($d.Status -ceq 'disabled_over_limit' -and $d.Error.Code -ceq 'agent_disabled_over_limit') 'disabled_over_limit'
$d = Durum-Dene '{"type":"state","data":{"state":"error","data":{"code":"internal","message":"boom","retryable":true,"details":null}}}'
Kontrol ($d.Status -ceq 'error' -and $d.Error.Code -ceq 'internal') 'error state'
$d = Durum-Dene '{"type":"error","data":{"code":"invalid_request","message":"bad","retryable":false,"details":null}}'
Kontrol ($d.Status -ceq 'ipc_error' -and $d.Error.Code -ceq 'invalid_request') 'error response -> ipc_hata'
$d = Durum-Dene '{"type":"status","data":{}}'
Kontrol ($null -eq $d) 'unexpected response type -> null'

# ---- M) Playit-Api against a fake loopback HTTP server ----
$gercekApi = $PlayitApi
$yanitlar = @(
  @{ Status = 'HTTP/1.1 200 OK'; Govde = '{"status":"success","data":{"agent_id":"ag-1","permissions":{"is_self_managed":true}}}' },
  @{ Status = 'HTTP/1.1 400 Bad Request'; Govde = '{"status":"fail","data":"RequiresVerifiedAccount"}' },
  @{ Status = 'HTTP/1.1 401 Unauthorized'; Govde = '{"status":"error","data":{"type":"auth","message":"AgentNotSelfManaged"}}' },
  @{ Status = 'HTTP/1.1 500 Internal Server Error'; Govde = '{"status":"error","data":{"type":"internal","message":"x"}}' },
  @{ Status = 'HTTP/1.1 429 Too Many Requests'; Govde = 'slow down'; Tur = 'text/plain' },
  @{ Status = 'HTTP/1.1 502 Bad Gateway'; Govde = '<html>bad gateway</html>'; Tur = 'text/html' },
  @{ Status = 'HTTP/1.1 200 OK'; Govde = '{"foo":1}' },
  @{ Status = 'HTTP/1.1 301 Moved Permanently'; Govde = ''; Ek = "Location: http://127.0.0.1:1/baska`r`n" },
  @{ Status = 'HTTP/1.1 200 OK'; Govde = '{"status":"success","data":"WaitingForUserVisit"}' }
)
$h = Http-Sunucu-Baslat $yanitlar
$PlayitApi = $h.Address
$key = 'ab' * 32
$r1 = Invoke-PlayitApi '/v1/agents/rundata' @{} $key
$r2 = Invoke-PlayitApi '/v1/tunnels/create' (New-TunnelRequestBody 'ag-1' 19132 $false) $key
$r3 = Invoke-PlayitApi '/v1/tunnels/create' (New-TunnelRequestBody 'ag-1' 19132 $false) $key
$r4 = Invoke-PlayitApi '/v1/tunnels/list' @{} $key
$r5 = Invoke-PlayitApi '/v1/tunnels/list' @{} $key
$r6 = Invoke-PlayitApi '/v1/tunnels/list' @{} $key
$r7 = Invoke-PlayitApi '/v1/tunnels/list' $null $key
$r8 = Invoke-PlayitApi '/v1/tunnels/list' @{} $key
$r9 = Invoke-PlayitApi '/claim/setup' ([ordered]@{ code = '0011223344556677'; agent_type = 'self-managed'; version = $PlayitProgramName }) $null
$record = @(Http-Sunucu-Bitir $h)
$PlayitApi = $gercekApi
Kontrol ($r1.Status -ceq 'success' -and $r1.Data.agent_id -ceq 'ag-1' -and $r1.Code -eq 200) 'success envelope'
Kontrol ($r2.Status -ceq 'fail' -and $r2.Data -ceq 'RequiresVerifiedAccount' -and $r2.Code -eq 400) 'HTTP 400 fail envelope read from the error response'
Kontrol ($r3.Status -ceq 'error' -and $r3.Data.type -ceq 'auth' -and $r3.Data.message -ceq 'AgentNotSelfManaged' -and $r3.Code -eq 401) 'HTTP 401 error envelope'
Kontrol ($r4.Status -ceq 'error' -and $r4.Data.type -ceq 'internal' -and $r4.Code -eq 500) 'HTTP 500 error internal'
Kontrol ($r5.Status -ceq 'network' -and $r5.Data -ceq 'TooManyRequests' -and $r5.Code -eq 429) '429 -> ag TooManyRequests'
Kontrol ($r6.Status -ceq 'network' -and $r6.Data -ceq 'HTTP 502' -and $r6.Code -eq 502) '502 HTML -> ag'
Kontrol ($r7.Status -ceq 'network' -and $r7.Data -ceq 'HTTP 200') 'non-envelope JSON -> ag'
Kontrol ($r8.Status -ceq 'network' -and $r8.Code -eq 301 -and $record.Count -eq 9) 'redirect not followed'
Kontrol ($r9.Status -ceq 'success' -and $r9.Data -ceq 'WaitingForUserVisit') 'claim/setup success string data'
$k1 = $record[0].Basliklar
Kontrol ($k1 -match '^POST /v1/agents/rundata HTTP/1\.1\r\n') 'POST to the right path'
Kontrol ($k1 -match '(?m)^Content-Type: application/json\r$' -and $k1 -match '(?m)^Accept: application/json\r$' -and $k1 -match '(?m)^User-Agent: MinecraftServerPanel/3\.0\r$') 'Content-Type, Accept, User-Agent headers'
Kontrol ($k1 -match ('(?m)^Authorization: Agent-Key ' + $key + '\r$')) 'Authorization: Agent-Key <secret>'
Kontrol ($k1 -notmatch '(?mi)^Expect:') 'no Expect: 100-continue'
Kontrol ($record[0].Govde -ceq '{}' -and $record[6].Govde -ceq '{}') 'empty body {} for @{} and $null'
Kontrol ($record[1].Govde -ceq (ConvertTo-Json -InputObject (New-TunnelRequestBody 'ag-1' 19132 $false) -Depth 10 -Compress)) 'create body sent byte-exact'
Kontrol ($record[8].Basliklar -notmatch '(?mi)^Authorization:' -and $record[8].Govde -ceq '{"code":"0011223344556677","agent_type":"self-managed","version":"Minecraft Server Panel 3.0"}') 'claim/setup: no Authorization header, exact body'
$r = Sure { Invoke-PlayitApi '/v1/agents/rundata' @{} $key }
Kontrol ($r.Sonuc.Status -ceq 'network' -and $r.Sonuc.Data -ceq 'connection' -and $r.Sonuc.Code -eq 0 -and $null -eq $r.Hata -and $r.Ms -lt 5000) ('closed port -> ag/baglanti, no exception (' + $r.Ms + ' ms)')
$eskiApi = $PlayitApi; $PlayitApi = 'http://bu adres gecersiz'
$r = Sure { Invoke-PlayitApi '/x' @{} $null }
$PlayitApi = $eskiApi
Kontrol ($r.Sonuc.Status -ceq 'network' -and $null -eq $r.Hata) 'invalid URL -> ag, no exception'

Sonuc-Yaz

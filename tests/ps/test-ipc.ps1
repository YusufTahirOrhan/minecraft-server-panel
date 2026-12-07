# Playit-Ipc / Playit-Durum against a fake named-pipe server, Playit-Api against a fake loopback HTTP server.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'ipc'
. (Join-Path $fakeApp 'internet.ps1')
. (Join-Path $PSScriptRoot 'helpers.ps1')
if ($PlayitPipeName -ne $testPipe) { throw 'test pipe name not in use' }

function Sure([scriptblock]$b) {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $r = $null; $errorRecord = $null
  try { $r = & $b } catch { $errorRecord = $_.Exception.Message }
  $sw.Stop()
  return @{ Outcome = $r; Ms = $sw.ElapsedMilliseconds; ErrorText = $errorRecord }
}

$statusSample = '{"type":"state","data":{"state":"running","data":{"version":"2.1.0","tunnels":[{"id":"t-1","display_address":"abc.gl.joinmc.link:19132","destination":"127.0.0.1:19132","is_disabled":false,"disabled_reason":null}],"pending_tunnels":[{"id":"p-1","status_msg":"allocating"}],"notices":[{"priority":"High","message":"duyuru","resolve_link":null}],"account_status":"verified","agent_id":"ag-1","login_link":null,"start_time":0}}}'

# ---- A) normal hello + get_state; an event and a reply to another request come first ----
$t = Start-PipeServer @{ Hello = $helloV3; ReadRequest = $true; Replies = @('{"message_kind":"event","data":{"type":"state_changed"}}', (Get-ReplyLine '{"type":"state","data":{"state":"starting"}}' 7), (Get-ReplyLine $statusSample 1)) }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.ErrorText -and $r.Outcome.type -ceq 'state' -and $r.Outcome.data.state -ceq 'running' -and @($r.Outcome.data.data.tunnels).Count -eq 1) ('get_state -> running response (' + $r.Ms + ' ms)')
Check ($s.Request -ceq '{"ipc_version":3,"request_id":1,"request":{"type":"get_state"}}') ('request line exact: ' + $s.Request)
Check ($s.RequestHex.StartsWith('7B ') -and $s.RequestHex -notmatch '\b0D\b' -and $s.RequestHex -notmatch '^EF BB BF') 'request: first byte "{", no BOM, no CR (LF-terminated)'
Check ($r.Ms -lt 1500) 'answered quickly'

# ---- B) wrong ipc_version -> null, no request sent ----
$t = Start-PipeServer @{ Hello = '{"message_kind":"hello","data":{"protocol":{"ipc_version":2}}}'; ReadRequest = $true }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.Outcome -and $null -eq $r.ErrorText) 'ipc_version 2 -> null, no exception'
Check ($s.Eof -and $s.Request -ceq '') ('no request written after a wrong hello (server saw EOF): Eof=' + $s.Eof)

# ---- C) never answers (no hello) -> null within ~3 s ----
$t = Start-PipeServer @{ HoldMs = 3500 }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.Outcome -and $null -eq $r.ErrorText -and $r.Ms -ge 1500 -and $r.Ms -le 3300) ('silent server -> null after ' + $r.Ms + ' ms')

# ---- D) hello, then no response -> null within ~3 s ----
$t = Start-PipeServer @{ Hello = $helloV3; ReadRequest = $true; HoldMs = 3500 }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.Outcome -and $r.Ms -le 3300 -and $s.Request -ceq '{"ipc_version":3,"request_id":1,"request":{"type":"get_state"}}') ('hello then silence -> null after ' + $r.Ms + ' ms (request was sent)')

# ---- E) slow hello (1.5 s) then silence -> total cap ~3 s ----
$t = Start-PipeServer @{ Hello = $helloV3; Delay = 1500; ReadRequest = $true; HoldMs = 3000 }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.Outcome -and $r.Ms -ge 2500 -and $r.Ms -le 3400) ('slow hello + silence -> null after ' + $r.Ms + ' ms (3 s total budget)')

# ---- F) no server -> null after the 1 s connect timeout ----
$r = Sure { Invoke-PlayitIpc 'get_state' }
Check ($null -eq $r.Outcome -and $null -eq $r.ErrorText -and $r.Ms -ge 900 -and $r.Ms -le 2000) ('no pipe -> null after ' + $r.Ms + ' ms')

# ---- G) stop ----
$t = Start-PipeServer @{ Hello = $helloV3; ReadRequest = $true; Replies = @((Get-ReplyLine '{"type":"stop","data":{"accepted":true,"message":"shutdown requested"}}' 1)) }
$r = Sure { Invoke-PlayitIpc 'stop' }
$s = Stop-PipeServer $t
Check ($r.Outcome.type -ceq 'stop' -and $r.Outcome.data.accepted -eq $true -and $s.Request -ceq '{"ipc_version":3,"request_id":1,"request":{"type":"stop"}}') ('stop request exact and accepted: ' + $s.Request)

# ---- H) invalid request names never reach the pipe ----
$r = Sure { Invoke-PlayitIpc 'get-state' }
$r2 = Sure { Invoke-PlayitIpc 'x"}' }
Check ($null -eq $r.Outcome -and $null -eq $r2.Outcome -and $r.Ms -lt 200 -and $r2.Ms -lt 200) 'invalid request type -> null without connecting'

# ---- I) hello then the server closes ----
$t = Start-PipeServer @{ Hello = $helloV3; CloseAfterHello = $true }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.Outcome -and $null -eq $r.ErrorText -and $r.Ms -lt 1500) ('server closes after hello -> null after ' + $r.Ms + ' ms')

# ---- J) response without request_id is accepted; K) garbage -> null ----
$t = Start-PipeServer @{ Hello = $helloV3; ReadRequest = $true; Replies = @((Get-ReplyLine '{"type":"state","data":{"state":"starting"}}' $null)) }
$r = Sure { Invoke-PlayitIpc 'get_state' }
[void](Stop-PipeServer $t)
Check ($r.Outcome.data.state -ceq 'starting') 'response with request_id null accepted'
$t = Start-PipeServer @{ Hello = $helloV3; ReadRequest = $true; Replies = @('bu json degil') }
$r = Sure { Invoke-PlayitIpc 'get_state' }
[void](Stop-PipeServer $t)
Check ($null -eq $r.Outcome -and $null -eq $r.ErrorText) 'garbage line -> null, no exception'
$t = Start-PipeServer @{ Hello = '{"message_kind":"response","data":{"ipc_version":3,"request_id":0,"response":{"type":"error","data":{"code":"access_denied","message":"no"}}}}'; ReadRequest = $true }
$r = Sure { Invoke-PlayitIpc 'get_state' }
$s = Stop-PipeServer $t
Check ($null -eq $r.Outcome -and $s.Request -ceq '') 'access_denied frame instead of hello -> null, no request'

# ---- L) Playit-Durum summaries ----
function Test-StatusReply([string]$reply) {
  $t = Start-PipeServer @{ Hello = $helloV3; ReadRequest = $true; Replies = @((Get-ReplyLine $reply 1)) }
  $d = Get-PlayitState
  [void](Stop-PipeServer $t)
  return $d
}
$d = Test-StatusReply $statusSample
Check ($d.Status -ceq 'running' -and @($d.Tunnels).Count -eq 1 -and @($d.Pending).Count -eq 1 -and @($d.Warnings).Count -eq 1 -and $d.AgentId -ceq 'ag-1' -and $null -eq $d.Error) 'Playit-Durum running summary'
Check ((Get-PlayerAddress $d.Tunnels[0].display_address) -ceq 'abc.gl.joinmc.link' -and (Select-Tunnel $d.Tunnels $null 19132).id -ceq 't-1') 'address from get_state'
$d = Test-StatusReply '{"type":"state","data":{"state":"running","data":{"version":"2.1.0","tunnels":[],"pending_tunnels":[],"notices":[],"agent_id":null}}}'
Check ($d.Status -ceq 'running' -and @($d.Tunnels).Count -eq 0 -and $null -eq $d.AgentId) 'running with empty lists'
$d = Test-StatusReply '{"type":"state","data":{"state":"waiting_for_secret"}}'
Check ($d.Status -ceq 'waiting_for_secret' -and $null -eq $d.Error) 'waiting_for_secret'
$d = Test-StatusReply '{"type":"state","data":{"state":"has_invalid_secret","data":{"code":"invalid_secret","message":"Invalid secret file","retryable":false,"details":null}}}'
Check ($d.Status -ceq 'has_invalid_secret' -and $d.Error.Code -ceq 'invalid_secret') 'has_invalid_secret with ServiceError'
$d = Test-StatusReply '{"type":"state","data":{"state":"disabled_over_limit","data":{"code":"agent_disabled_over_limit","message":"over limit","retryable":true,"details":null}}}'
Check ($d.Status -ceq 'disabled_over_limit' -and $d.Error.Code -ceq 'agent_disabled_over_limit') 'disabled_over_limit'
$d = Test-StatusReply '{"type":"state","data":{"state":"error","data":{"code":"internal","message":"boom","retryable":true,"details":null}}}'
Check ($d.Status -ceq 'error' -and $d.Error.Code -ceq 'internal') 'error state'
$d = Test-StatusReply '{"type":"error","data":{"code":"invalid_request","message":"bad","retryable":false,"details":null}}'
Check ($d.Status -ceq 'ipc_error' -and $d.Error.Code -ceq 'invalid_request') 'error response -> ipc_hata'
$d = Test-StatusReply '{"type":"status","data":{}}'
Check ($null -eq $d) 'unexpected response type -> null'

# ---- M) Playit-Api against a fake loopback HTTP server ----
$realApi = $PlayitApi
$replies = @(
  @{ Status = 'HTTP/1.1 200 OK'; Body = '{"status":"success","data":{"agent_id":"ag-1","permissions":{"is_self_managed":true}}}' },
  @{ Status = 'HTTP/1.1 400 Bad Request'; Body = '{"status":"fail","data":"RequiresVerifiedAccount"}' },
  @{ Status = 'HTTP/1.1 401 Unauthorized'; Body = '{"status":"error","data":{"type":"auth","message":"AgentNotSelfManaged"}}' },
  @{ Status = 'HTTP/1.1 500 Internal Server Error'; Body = '{"status":"error","data":{"type":"internal","message":"x"}}' },
  @{ Status = 'HTTP/1.1 429 Too Many Requests'; Body = 'slow down'; ContentType = 'text/plain' },
  @{ Status = 'HTTP/1.1 502 Bad Gateway'; Body = '<html>bad gateway</html>'; ContentType = 'text/html' },
  @{ Status = 'HTTP/1.1 200 OK'; Body = '{"foo":1}' },
  @{ Status = 'HTTP/1.1 301 Moved Permanently'; Body = ''; ExtraHeaders = "Location: http://127.0.0.1:1/baska`r`n" },
  @{ Status = 'HTTP/1.1 200 OK'; Body = '{"status":"success","data":"WaitingForUserVisit"}' }
)
$h = Start-HttpServer $replies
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
$record = @(Stop-HttpServer $h)
$PlayitApi = $realApi
Check ($r1.Status -ceq 'success' -and $r1.Data.agent_id -ceq 'ag-1' -and $r1.Code -eq 200) 'success envelope'
Check ($r2.Status -ceq 'fail' -and $r2.Data -ceq 'RequiresVerifiedAccount' -and $r2.Code -eq 400) 'HTTP 400 fail envelope read from the error response'
Check ($r3.Status -ceq 'error' -and $r3.Data.type -ceq 'auth' -and $r3.Data.message -ceq 'AgentNotSelfManaged' -and $r3.Code -eq 401) 'HTTP 401 error envelope'
Check ($r4.Status -ceq 'error' -and $r4.Data.type -ceq 'internal' -and $r4.Code -eq 500) 'HTTP 500 error internal'
Check ($r5.Status -ceq 'network' -and $r5.Data -ceq 'TooManyRequests' -and $r5.Code -eq 429) '429 -> ag TooManyRequests'
Check ($r6.Status -ceq 'network' -and $r6.Data -ceq 'HTTP 502' -and $r6.Code -eq 502) '502 HTML -> ag'
Check ($r7.Status -ceq 'network' -and $r7.Data -ceq 'HTTP 200') 'non-envelope JSON -> ag'
Check ($r8.Status -ceq 'network' -and $r8.Code -eq 301 -and $record.Count -eq 9) 'redirect not followed'
Check ($r9.Status -ceq 'success' -and $r9.Data -ceq 'WaitingForUserVisit') 'claim/setup success string data'
$k1 = $record[0].Headers
Check ($k1 -match '^POST /v1/agents/rundata HTTP/1\.1\r\n') 'POST to the right path'
Check ($k1 -match '(?m)^Content-Type: application/json\r$' -and $k1 -match '(?m)^Accept: application/json\r$' -and $k1 -match '(?m)^User-Agent: MinecraftServerPanel/3\.0\r$') 'Content-Type, Accept, User-Agent headers'
Check ($k1 -match ('(?m)^Authorization: Agent-Key ' + $key + '\r$')) 'Authorization: Agent-Key <secret>'
Check ($k1 -notmatch '(?mi)^Expect:') 'no Expect: 100-continue'
Check ($record[0].Body -ceq '{}' -and $record[6].Body -ceq '{}') 'empty body {} for @{} and $null'
Check ($record[1].Body -ceq (ConvertTo-Json -InputObject (New-TunnelRequestBody 'ag-1' 19132 $false) -Depth 10 -Compress)) 'create body sent byte-exact'
Check ($record[8].Headers -notmatch '(?mi)^Authorization:' -and $record[8].Body -ceq '{"code":"0011223344556677","agent_type":"self-managed","version":"Minecraft Server Panel 3.0"}') 'claim/setup: no Authorization header, exact body'
$r = Sure { Invoke-PlayitApi '/v1/agents/rundata' @{} $key }
Check ($r.Outcome.Status -ceq 'network' -and $r.Outcome.Data -ceq 'connection' -and $r.Outcome.Code -eq 0 -and $null -eq $r.ErrorText -and $r.Ms -lt 5000) ('closed port -> ag/baglanti, no exception (' + $r.Ms + ' ms)')
$oldApi = $PlayitApi; $PlayitApi = 'http://bu adres gecersiz'
$r = Sure { Invoke-PlayitApi '/x' @{} $null }
$PlayitApi = $oldApi
Check ($r.Outcome.Status -ceq 'network' -and $null -eq $r.ErrorText) 'invalid URL -> ag, no exception'

Write-Outcome

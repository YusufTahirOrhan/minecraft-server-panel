# Online play (playit.gg) - helper functions and setup operations.
# Two uses:
#  1) server-host.ps1 and stop.ps1 load this file (dot-source): only functions are defined; loading does no
#     file, mutex, process or network work.
#  2) The panel runs it hidden (and the server, for the tunnel):
#       powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File internet.ps1 -Operation Download|Link|Reset|Tunnel
#     Download / Link / Reset write their progress to setup.json (read by the panel). Exit code: 0 done, 1 error or cancelled,
#     3 another internet operation is running (nothing is written).
#     Tunnel is started only by the server (server-host.ps1); it does not write setup.json, it writes its result to internet.json.
#     Exit code: 0 tunnel id known, 2 playit.gg rejected (RejectionMessage + Rejected), 1 other problem (network etc.).
# The secret agent key (playit.toml), the account link code and the link URL are never written to a log, a JSON file or a
# command line (the URL is only in setup.json's ClaimUrl field while linking is in progress).
param([string]$Operation)

if (-not (Get-Command -Name 'Get-ManagementSettings' -CommandType Function -ErrorAction SilentlyContinue)) {
  . (Join-Path $PSScriptRoot 'common.ps1')
}

# ---------------------------------------------------------------- Texts

# Texts shown to the user are in the current language (Get-LocalizedText, common.ps1); texts already written to files stay in the language they were written in.
function Get-InternetText([string]$name) {
  switch ($name) {
    'network'         { return (Get-LocalizedText "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin." "Could not reach playit.gg; check your internet connection.") }
    'site'       { return (Get-LocalizedText "Tüneli playit.gg sitesinden oluşturun: açılan sayfada Minecraft Bedrock > 'Bedrock Dedicated Server' seçip yerel bağlantı noktasını 19132 yapın. Oluşunca adres burada kendiliğinden görünür." "Create the tunnel on the playit.gg website: on the page that opens, choose Minecraft Bedrock > 'Bedrock Dedicated Server' and set the local port to 19132. Once it exists, the address shows up here automatically.") }
    'invalid'   { return (Get-LocalizedText "playit bağlantısı artık geçerli değil (bu bilgisayar playit.gg hesabından silinmiş olabilir). Panelde 'Bağlantıyı kaldır', ardından 'playit.gg hesabına bağla' ile yeniden bağlayın." "The playit link is no longer valid (this computer may have been removed from the playit.gg account). In the panel, press 'Unlink', then 'Link' to link it again.") }
    'setup'    { return (Get-LocalizedText 'playit kurulumu tamamlanmamış; panelden tamamlayın.' 'The playit setup is not finished; finish it in the panel.') }
    'transport'     { return (Get-LocalizedText 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).' 'Online play does not work with this server setting (server.properties: transport must be nethernet).') }
    'serverError' { return (Get-LocalizedText 'playit.gg şu an isteği işleyemedi; biraz sonra yeniden denenecek.' 'playit.gg could not handle the request right now; it will be retried shortly.') }
    'limit'      { return (Get-LocalizedText 'playit.gg hesabınızdaki ajan sınırı dolu. playit.gg/account/agents sayfasından kullanmadığınız kayıtları silin.' 'Your playit.gg account has reached its agent limit. Delete the ones you no longer use at playit.gg/account/agents.') }
  }
  return $null
}

# Turns playit.gg's tunnel rejections (TunnelCreateErrorV1 names or AuthError messages) into user text.
# Returns: @{ Message = <text in the current language>; WebsiteRequired = <must the tunnel be created on the playit.gg website> }
function Get-RejectionMessage([string]$code) {
  if ($code -ceq 'RequiresVerifiedAccount') {
    $m = Get-LocalizedText "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın." "Your playit.gg account's email address is not verified. Verify it with the link in the email playit.gg sent you, then press 'Try again'."; $s = $false
  } elseif (@('AccountTunnelLimitReached', 'AccountUnassignedTunnelLimitReached') -ccontains $code) {
    $m = Get-LocalizedText "playit.gg hesabınızdaki tünel sınırı dolu. playit.gg/account/tunnels sayfasından kullanmadığınız tünelleri silip 'Yeniden dene'ye basın." "Your playit.gg account has reached its tunnel limit. Delete the tunnels you no longer use at playit.gg/account/tunnels, then press 'Try again'."; $s = $false
  } elseif (@('RequiresPlayitPremium', 'RegionRequiresPlayitPremium', 'PublicPortRequiresPlayitPremium') -ccontains $code) {
    $m = Get-LocalizedText 'playit.gg bu tünel için ücretli plan istiyor.' 'playit.gg requires a paid plan for this tunnel.'; $s = $true
  } elseif (@('AgentVersionTooOld', 'AgentVersionUnknown', 'InvalidTunnelConfig') -ccontains $code) {
    $m = Get-LocalizedText "playit.gg bu araç sürümünü henüz kabul etmedi; birkaç dakika sonra 'Yeniden dene'ye basın. Sorun sürerse panelin yeni sürümü gerekir." "playit.gg does not accept this agent version yet; press 'Try again' in a few minutes. If the problem continues, a newer version of the panel is needed."; $s = $false
  } elseif (@('InvalidAgentKey', 'NoLongerValid') -ccontains $code) {
    $m = Get-InternetText 'invalid'; $s = $false
  } else {
    # AgentNotSelfManaged, SelfManagedAgentCanOnlyAffectSelf and all other rejections: the tunnel is created on the website.
    $m = Get-InternetText 'site'; $s = $true
  }
  return @{ Message = $m; WebsiteRequired = $s }
}

# Classifies a failed Invoke-PlayitApi result.
# Code 2 = playit.gg rejected (Rejected is written); Code 1 = temporary problem (network, 429, server error).
function Resolve-ApiResult($r) {
  $type = [string]$r.Status
  if ($type -eq 'fail') {
    $rejection = Get-RejectionMessage ([string]$r.Data)
    return @{ Code = 2; Message = $rejection.Message; WebsiteRequired = [bool]$rejection.WebsiteRequired; Reason = (Get-ApiProblemSummary $r) }
  }
  if ($type -eq 'error') {
    $errorType = ''; $ipcMessage = ''
    if ($r.Data -and $r.Data -isnot [string]) { $errorType = [string]$r.Data.type; $ipcMessage = [string]$r.Data.message }
    if ($errorType -eq 'internal') { return @{ Code = 1; Message = (Get-InternetText 'serverError'); WebsiteRequired = $false; Reason = 'internal' } }
    $rejection = Get-RejectionMessage $ipcMessage
    return @{ Code = 2; Message = $rejection.Message; WebsiteRequired = [bool]$rejection.WebsiteRequired; Reason = (Get-ApiProblemSummary $r) }
  }
  # No response at all is a network problem; a response that could not be read (429, 5xx, HTML) is a temporary playit.gg problem.
  if ([int]$r.Code -gt 0) { return @{ Code = 1; Message = (Get-InternetText 'serverError'); WebsiteRequired = $false; Reason = (Get-ApiProblemSummary $r) } }
  return @{ Code = 1; Message = (Get-InternetText 'network'); WebsiteRequired = $false; Reason = (Get-ApiProblemSummary $r) }
}

# Short summary of an Invoke-PlayitApi result that is safe to log: only the status, enum name / error type or HTTP code
# (the API's free texts and request contents never go into the log). Only exception: error descriptions made only of
# letter words and small numbers (e.g. "Agent version must be at most 30 characters"); a key, code or
# link does not fit this pattern.
function Get-ApiProblemSummary($r) {
  $s = [string]$r.Status
  if ($r.Data -is [string]) {
    if ([string]$r.Data -cmatch '^[A-Za-z][A-Za-z0-9 ]{0,60}$') { $s += ' ' + [string]$r.Data }
  } elseif ($r.Data) {
    $type = [string]$r.Data.type
    $ipcMessage = [string]$r.Data.message
    if ($type -cmatch '^[a-z-]{1,30}$') { $s += ' ' + $type }
    if ($ipcMessage -cmatch '^[A-Za-z]{1,60}$') { $s += ' ' + $ipcMessage }
    elseif ($ipcMessage.Length -le 120 -and $ipcMessage -cmatch '^[A-Za-z]+( ([A-Za-z]+|[0-9]{1,4}))+$' -and $ipcMessage -cnotmatch '[A-Fa-f]{10,}') { $s += ': ' + $ipcMessage }
  }
  if ([int]$r.Code -gt 0) { $s += ' (HTTP ' + [int]$r.Code + ')' }
  return $s
}

# ---------------------------------------------------------------- Files

function Write-InternetLog([string]$m) {
  try {
    if (-not (Test-Path -LiteralPath $InternetLogsDir)) { New-Item -ItemType Directory -Path $InternetLogsDir -Force | Out-Null }
    if ((Test-Path -LiteralPath $InternetLogFile) -and (Get-Item -LiteralPath $InternetLogFile).Length -gt 1MB) {
      Move-Item -LiteralPath $InternetLogFile -Destination ($InternetLogFile + '.1') -Force
    }
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' [' + [string]$OperationLabel + '] ' + $m + "`r`n"
    [IO.File]::AppendAllText($InternetLogFile, $line, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

# Puts the temp file in place of the target (in the same folder; atomically replacing the old one if present).
function Move-InternetFileReplace([string]$temp, [string]$target) {
  for ($i = 0; ; $i++) {
    try {
      # [NullString]::Value: PowerShell passes $null to a string parameter as ""; Replace needs a real null.
      if ([IO.File]::Exists($target)) { [IO.File]::Replace($temp, $target, [NullString]::Value) } else { [IO.File]::Move($temp, $target) }
      return
    } catch { if ($i -ge 9) { throw }; Start-Sleep -Milliseconds 100 }
  }
}

# Writes a JSON file atomically as UTF-8 (no BOM) (temp file + replace). Throws on error.
function Write-InternetJson([string]$path, $obj) {
  $folder = Split-Path -Parent $path
  if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
  $temp = $path + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  try {
    [IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $obj -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    Move-InternetFileReplace $temp $path
  } finally {
    if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
  }
}

function Read-InternetJson([string]$path) {
  if (-not (Test-Path -LiteralPath $path)) { return $null }
  for ($i = 0; $i -lt 5; $i++) {
    try {
      $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
      if ([string]::IsNullOrWhiteSpace($text)) { return $null }
      return (ConvertFrom-Json -InputObject $text)
    } catch { Start-Sleep -Milliseconds 50 }
  }
  return $null
}

function New-InternetState {
  [ordered]@{ AgentId = $null; TunnelId = $null; LastAddress = $null; LastAddressTime = $null; Rejected = $null; RejectionMessage = $null; LastAttempt = $null; WebsiteRequired = $false }
}

# internet.json (non-secret state). Defaults if the file is missing or broken; never throws.
function Read-InternetState {
  $d = New-InternetState
  try {
    $j = Read-InternetJson $InternetFile
    if ($j -is [Management.Automation.PSCustomObject]) {
      foreach ($k in @($d.Keys)) {
        $p = $j.PSObject.Properties[$k]
        if (-not $p -or $null -eq $p.Value) { continue }
        if ($k -eq 'WebsiteRequired') { if ($p.Value -is [bool]) { $d[$k] = [bool]$p.Value } }
        elseif ($p.Value -is [string] -and $p.Value.Length -gt 0) { $d[$k] = [string]$p.Value }
      }
    }
  } catch { }
  return $d
}

function Write-InternetState($d) { Write-InternetJson $InternetFile $d }

# setup.json: progress of the last setup operation. ClaimUrl (the account link address) is set only while linking.
# If it cannot be written the operation does not stop (it is only logged).
function Write-SetupProgress([string]$operation, [string]$stage, $step, $link, $message) {
  $k = [ordered]@{
    Operation    = $operation
    Pid      = $PID
    Stage    = $stage
    Step     = $(if ([string]::IsNullOrEmpty([string]$step)) { $null } else { [string]$step })
    ClaimUrl = $(if ([string]::IsNullOrEmpty([string]$link)) { $null } else { [string]$link })
    Message    = $(if ([string]::IsNullOrEmpty([string]$message)) { $null } else { [string]$message })
    Time    = (Get-Date).ToString('s')
  }
  try { Write-InternetJson $SetupFile $k } catch { Write-InternetLog ((Get-LocalizedText 'WARNING: setup.json yazılamadı: ' 'WARNING: could not write setup.json: ') + $_.Exception.Message) }
}

# ---------------------------------------------------------------- Secret key (playit.toml)

function Test-SecretKey($hex) {
  if ($hex -isnot [string]) { return $false }
  return ($hex.Length -ge 2 -and $hex.Length -le 1024 -and ($hex.Length % 2) -eq 0 -and $hex -cmatch '^[0-9a-fA-F]+$')
}

# Reads the key from playit.toml (TOML format or plain hex). $null if missing or invalid.
function Read-SecretKey {
  try {
    if (-not (Test-Path -LiteralPath $PlayitToml)) { return $null }
    $text = [IO.File]::ReadAllText($PlayitToml, [Text.Encoding]::UTF8).Trim()
    $hex = $null
    if ($text -cmatch '(?m)^\s*secret_key\s*=\s*"([0-9a-fA-F]+)"\s*$') { $hex = $Matches[1] }
    elseif (Test-SecretKey $text) { $hex = $text }
    if (Test-SecretKey $hex) { return $hex }
  } catch { }
  return $null
}

# Writes exactly these bytes: secret_key = "<hex>" + LF (ASCII, no BOM), via temp file + replace.
function Write-SecretKey([string]$hex) {
  if (-not (Test-SecretKey $hex)) { throw (Get-LocalizedText 'Geçersiz anahtar biçimi.' 'Invalid key format.') }
  if (-not (Test-Path -LiteralPath $InternetDataDir)) { New-Item -ItemType Directory -Path $InternetDataDir -Force | Out-Null }
  $temp = $PlayitToml + '.' + [Guid]::NewGuid().ToString('N').Substring(0, 8) + '.tmp'
  try {
    [IO.File]::WriteAllBytes($temp, [Text.Encoding]::ASCII.GetBytes('secret_key = "' + $hex + '"' + "`n"))
    Move-InternetFileReplace $temp $PlayitToml
  } finally {
    if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }
  }
}

# Account link code: 8 random bytes = 16 lowercase hex characters.
function New-ClaimCode {
  $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
  $b = New-Object byte[] 8
  try { $rng.GetBytes($b) } finally { $rng.Dispose() }
  return (-join ($b | ForEach-Object { $_.ToString('x2') }))
}

# ---------------------------------------------------------------- Server settings

# If transport in server.properties is anything other than nethernet, user text; $null if it fits.
function Test-Transport {
  $t = Read-ServerProperty 'transport'
  if ($null -ne $t -and $t.Trim().Length -gt 0 -and $t.Trim() -ine 'nethernet') { return (Get-InternetText 'transport') }
  return $null
}

function Get-ServerPort {
  $v = Read-ServerProperty 'server-port'
  $n = 0
  if ($v -and [int]::TryParse($v.Trim(), [ref]$n) -and $n -ge 1 -and $n -le 65535) { return $n }
  return 19132
}

# ---------------------------------------------------------------- Address and tunnel selection (no side effects)

# Server address players type: a trailing ":<number>" is dropped from display_address (the port is always 19132).
function Get-PlayerAddress($image) {
  if ([string]::IsNullOrWhiteSpace([string]$image)) { return $null }
  $a = ([string]$image).Trim()
  if ($a -match '^\[([^\]]+)\](:\d+)?$') { return $Matches[1] }   # [IPv6]:port -> IPv6
  if (($a.Split(':').Count - 1) -ge 2) { return $a }                 # IPv6 without brackets: as is
  return ($a -replace ':\d+$', '')
}

function Get-TunnelAgentId($t) {
  $o = $t.origin
  if (-not $o) { return $null }
  foreach ($inner in @($o.details, $o.data)) {
    if ($inner -and $inner -isnot [string] -and $inner.agent_id) { return [string]$inner.agent_id }
  }
  return $null
}

function Get-TunnelLocalPort($t) {
  $o = $t.origin
  if (-not $o) { return $null }
  foreach ($inner in @($o.details, $o.data)) {
    if (-not $inner -or $inner -is [string]) { continue }
    if ($null -ne $inner.local_port -and ([string]$inner.local_port) -match '^\d+$') { return [int]$inner.local_port }
    foreach ($setting in @($inner.config_data, $inner.config)) {
      if (-not $setting -or $setting -is [string]) { continue }
      foreach ($f in @($setting.fields)) {
        if ($f -and [string]$f.name -eq 'local_port' -and ([string]$f.value) -match '^\d+$') { return [int]$f.value }
      }
    }
  }
  return $null
}

# Picks ours from the tunnels in a /v1/tunnels/list response: type nethernet-with-signaling, origin agent is our agent;
# one whose local port equals the server's is preferred. $null if none.
function Find-Tunnel($tunnels, [string]$agentId, [int]$port) {
  if ([string]::IsNullOrEmpty($agentId)) { return $null }
  $candidate = $null
  foreach ($t in @($tunnels)) {
    if (-not $t -or $t -is [string]) { continue }
    if ([string]$t.tunnel_type -ne 'nethernet-with-signaling') { continue }
    $a = Get-TunnelAgentId $t
    if (-not $a -or $a -ine $agentId) { continue }
    if ((Get-TunnelLocalPort $t) -eq $port) { return $t }
    if (-not $candidate) { $candidate = $t }
  }
  return $candidate
}

# Picks ours from the get_state tunnels: first the one whose id is internet.json TunnelId, else the one targeting 127.0.0.1:<port>.
function Select-Tunnel($tunnels, $tunnelId, [int]$port) {
  $list = @($tunnels | Where-Object { $_ -and $_ -isnot [string] })
  if (-not [string]::IsNullOrEmpty([string]$tunnelId)) {
    foreach ($t in $list) { if ([string]$t.id -ieq [string]$tunnelId) { return $t } }
  }
  $target = '127.0.0.1:' + $port
  foreach ($t in $list) { if ([string]$t.destination -eq $target) { return $t } }
  return $null
}

# Picks ours from the pending tunnels: only the one whose id is internet.json TunnelId. If TunnelId is unknown,
# $null (another tunnel in the account does not count as ours; the tunnel subprocess checks the list and saves the id).
function Select-PendingTunnel($pendingList, $tunnelId) {
  if ([string]::IsNullOrEmpty([string]$tunnelId)) { return $null }
  foreach ($b in @($pendingList | Where-Object { $_ -and $_ -isnot [string] })) { if ([string]$b.id -ieq [string]$tunnelId) { return $b } }
  return $null
}

# First important playit notice to show (Critical first, then High); $null if none.
function Select-PlayitNotice($warnings) {
  foreach ($priority in 'Critical', 'High') {
    foreach ($u in @($warnings)) {
      if ($u -and $u -isnot [string] -and [string]$u.priority -eq $priority -and -not [string]::IsNullOrWhiteSpace([string]$u.message)) { return [string]$u.message }
    }
  }
  return $null
}

# /v1/tunnels/create body. The new format is the playit.gg website's own request; the old format is tried once only
# on a "validation" error.
function New-TunnelRequestBody([string]$agentId, [int]$port, [bool]$oldFormat) {
  $origin = [ordered]@{ type = 'agent'; data = [ordered]@{ agent_id = $agentId; config = [ordered]@{ fields = @(
          [ordered]@{ name = 'local_ip'; value = '127.0.0.1' },
          [ordered]@{ name = 'local_port'; value = [string]$port },
          [ordered]@{ name = 'route_udp_to_outgoing_ip4'; value = 'true' }) } } }
  if ($oldFormat) {
    return [ordered]@{
      ports       = [ordered]@{ type = 'tunnel-type'; details = 'nethernet-with-signaling' }
      origin      = $origin
      enabled     = $true
      alloc       = [ordered]@{ type = 'region'; details = [ordered]@{ region = 'global'; port = $null } }
      name        = $PlayitTunnelName
      firewall_id = $null
    }
  }
  return [ordered]@{
    name     = $PlayitTunnelName
    protocol = [ordered]@{ type = 'tunnel-type'; details = 'nethernet-with-signaling' }
    origin   = $origin
    endpoint = [ordered]@{ type = 'region'; details = [ordered]@{ region = 'global'; port = $null } }
    enabled  = $true
  }
}

# ---------------------------------------------------------------- playit.gg API

# POST (JSON) to api.playit.gg. Returns: @{ Status = 'success'|'fail'|'error'|'network'; Data = <data>; Code = <HTTP status code> }.
# Does not throw on HTTP or network errors ('network'; 429 is 'network' too). The body and the key are not logged.
function Invoke-PlayitApi([string]$path, $body, [string]$key) {
  $result = @{ Status = 'network'; Data = 'connection'; Code = 0 }
  try {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }
    if ($null -eq $body) { $text = '{}' }
    elseif ($body -is [string]) { $text = $body }
    else { $text = ConvertTo-Json -InputObject $body -Depth 10 -Compress }
    $bytes = (New-Object System.Text.UTF8Encoding($false)).GetBytes($text)
    $request = [Net.HttpWebRequest]([Net.WebRequest]::Create($PlayitApi + $path))
    $request.Method = 'POST'
    $request.ContentType = 'application/json'
    $request.Accept = 'application/json'
    $request.UserAgent = 'MinecraftServerPanel/3.0'
    $request.Timeout = 20000
    $request.ReadWriteTimeout = 20000
    $request.AllowAutoRedirect = $false
    try { $request.ServicePoint.Expect100Continue = $false } catch { }   # send the body without waiting
    if (-not [string]::IsNullOrEmpty($key)) { $request.Headers['Authorization'] = 'Agent-Key ' + $key }
    $request.ContentLength = $bytes.Length
    $stream = $request.GetRequestStream()
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
    $response = $null
    try { $response = $request.GetResponse() }
    catch {
      $ex = $_.Exception
      while ($ex -and $ex -isnot [Net.WebException]) { $ex = $ex.InnerException }
      if ($ex -and $ex.Response) { $response = $ex.Response } else { $result.Data = 'connection'; return $result }
    }
    $bodyText = ''
    try {
      $result.Code = [int]$response.StatusCode
      $reader = New-Object System.IO.StreamReader($response.GetResponseStream(), (New-Object System.Text.UTF8Encoding($false)))
      try { $bodyText = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $response.Close() }
    if ($result.Code -eq 429) { $result.Data = 'TooManyRequests'; return $result }
    $j = $null
    try { $j = ConvertFrom-Json -InputObject $bodyText } catch { }
    if ($j -is [Management.Automation.PSCustomObject] -and @('success', 'fail', 'error') -ccontains [string]$j.status) {
      $result.Status = [string]$j.status
      $result.Data = $j.data
    } else {
      $result.Data = 'HTTP ' + $result.Code
    }
    return $result
  } catch {
    return $result
  }
}

# ---------------------------------------------------------------- playitd IPC (named pipe, version 3)

function Read-IpcLine($reader, [datetime]$end) {
  $remaining = [int][math]::Min(2000, ($end - (Get-Date)).TotalMilliseconds)
  if ($remaining -le 0) { return $null }
  $task = $reader.ReadLineAsync()
  if (-not $task.Wait($remaining)) { return $null }
  $line = $task.Result
  if ([string]::IsNullOrWhiteSpace($line)) { return $null }
  return (ConvertFrom-Json -InputObject $line)
}

# A single IPC request (e.g. 'get_state', 'stop'): returns the response's data.response object, or $null.
# Time-limited (connect 1 s; hello + response at most 3 s in total, each line at most 2 s); never throws.
function Invoke-PlayitIpc([string]$type) {
  if ($type -cnotmatch '^[a-z_]{1,40}$') { return $null }
  $pipe = $null; $reader = $null; $writer = $null
  try {
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PlayitPipeName, [System.IO.Pipes.PipeDirection]::InOut, [System.IO.Pipes.PipeOptions]::Asynchronous)
    $pipe.Connect(1000)
    $encoding = New-Object System.Text.UTF8Encoding($false)   # a BOM would break the first request
    $reader = New-Object System.IO.StreamReader($pipe, $encoding, $false, 4096, $true)
    $writer = New-Object System.IO.StreamWriter($pipe, $encoding, 1024, $true)
    $writer.NewLine = "`n"
    $writer.AutoFlush = $true
    $end = (Get-Date).AddMilliseconds(3000)
    $hello = Read-IpcLine $reader $end
    if ($null -eq $hello -or [string]$hello.message_kind -ne 'hello') { return $null }
    $version = $null
    try { $version = [int]$hello.data.protocol.ipc_version } catch { }
    if ($version -ne 3) { return $null }
    $writer.WriteLine('{"ipc_version":3,"request_id":1,"request":{"type":"' + $type + '"}}')
    while ($true) {
      $m = Read-IpcLine $reader $end
      if ($null -eq $m) { return $null }
      if ([string]$m.message_kind -eq 'response' -and $m.data) {
        $identity = $m.data.request_id
        if ($null -eq $identity -or [string]$identity -eq '1') { return $m.data.response }
      }
    }
  } catch {
    return $null
  } finally {
    foreach ($n in @($reader, $writer, $pipe)) { if ($n) { try { $n.Dispose() } catch { } } }
  }
}

# get_state summary: @{ Status = <running|starting|waiting_for_secret|has_invalid_secret|disabled_over_limit|error|stopping|ipc_error>;
#   Tunnels = @(); Pending = @(); Warnings = @(); AgentId; Error = @{ Code; Message } | $null }. $null if unreachable.
function Get-PlayitState {
  $y = Invoke-PlayitIpc 'get_state'
  if ($null -eq $y) { return $null }
  $s = @{ Status = $null; Tunnels = @(); Pending = @(); Warnings = @(); AgentId = $null; Error = $null }
  if ([string]$y.type -eq 'error') {
    $s.Status = 'ipc_error'
    if ($y.data -and $y.data -isnot [string]) { $s.Error = @{ Code = [string]$y.data.code; Message = [string]$y.data.message } }
    return $s
  }
  if ([string]$y.type -ne 'state' -or -not $y.data -or $y.data -is [string]) { return $null }
  $s.Status = [string]$y.data.state
  $v = $y.data.data
  if ($v -and $v -isnot [string]) {
    if ($s.Status -eq 'running') {
      $s.Tunnels = @($v.tunnels | Where-Object { $_ })
      $s.Pending = @($v.pending_tunnels | Where-Object { $_ })
      $s.Warnings = @($v.notices | Where-Object { $_ })
      if ($v.agent_id) { $s.AgentId = [string]$v.agent_id }
    } elseif ($null -ne $v.code) {
      $s.Error = @{ Code = [string]$v.code; Message = [string]$v.message }
    }
  }
  return $s
}

# Is the playit pipe (per-user name) open in a playitd right now? Takes at most about 300 ms if there is no pipe.
# A busy or inaccessible pipe (e.g. one running as administrator) also counts as "exists". Never throws.
function Test-PlayitPipe {
  $pipe = $null
  try {
    $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', $PlayitPipeName, [System.IO.Pipes.PipeDirection]::InOut)
    $pipe.Connect(300)
    return $true
  } catch {
    $e = $_.Exception
    while ($e.InnerException -and ($e -is [System.Management.Automation.MethodInvocationException] -or $e -is [System.Management.Automation.RuntimeException])) { $e = $e.InnerException }
    return ($e -is [System.UnauthorizedAccessException] -or $e -is [System.IO.IOException])
  } finally {
    if ($pipe) { try { $pipe.Dispose() } catch { } }
  }
}

# Stops this installation's running playitd processes: IPC 'stop', wait at most $waitMs, then kill by path.
# If no process matches the path, checks the pipe: if a playitd left over from another folder holds it (a new one cannot start),
# it is also sent IPC 'stop' and we wait until the pipe closes. Returns: number of processes stopped (found). Never throws.
function Stop-PlayitLeftovers([int]$waitMs = 5000) {
  $list = @()
  try { $list = @(Get-PlayitProcesses) } catch { }
  if ($list.Count -eq 0) {
    try {
      if (-not (Test-PlayitPipe)) { return 0 }
      if ($null -eq (Invoke-PlayitIpc 'stop')) { return 0 }
      $end = (Get-Date).AddMilliseconds($waitMs)
      while ((Test-PlayitPipe) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 200 }
      return 1
    } catch { return 0 }
  }
  [void](Invoke-PlayitIpc 'stop')
  $end = (Get-Date).AddMilliseconds($waitMs)
  foreach ($s in $list) {
    try {
      $remaining = [int][math]::Max(0, ($end - (Get-Date)).TotalMilliseconds)
      if (-not $s.WaitForExit($remaining)) { $s.Kill(); [void]$s.WaitForExit(3000) }
    } catch { }
  }
  try { foreach ($s in @(Get-PlayitProcesses)) { try { $s.Kill(); [void]$s.WaitForExit(3000) } catch { } } } catch { }
  return $list.Count
}

# ---------------------------------------------------------------- Download

function Test-PlayitAgent {
  try {
    if (-not (Test-Path -LiteralPath $PlayitExe)) { return $false }
    if ((Get-Item -LiteralPath $PlayitExe).Length -ne $PlayitSize) { return $false }
    return ((Get-FileHash -LiteralPath $PlayitExe -Algorithm SHA256).Hash -eq $PlayitSha256)
  } catch { return $false }
}

function Remove-PartialDownloads {
  try { Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part' -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue } catch { }
}

# Downloads the file as a stream; writes progress to setup.json and checks the cancel marker.
# Returns: 'done' or 'cancel'; throws on network/file errors.
function Invoke-AgentDownload([string]$address, [string]$target, [long]$expectedSize) {
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 } catch { }
  $request = [Net.HttpWebRequest]([Net.WebRequest]::Create($address))
  $request.UserAgent = 'MinecraftServerPanel/3.0'
  $request.Timeout = 20000
  $request.ReadWriteTimeout = 20000
  $response = $request.GetResponse()
  try {
    $inStream = $response.GetResponseStream()
    $outStream = New-Object System.IO.FileStream($target, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $buffer = New-Object byte[] 65536
      $total = [long]0
      $lastPercent = -1
      $lastCheck = Get-Date
      while (($n = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
        $outStream.Write($buffer, 0, $n)
        $total += $n
        if ($total -gt ($expectedSize + 1MB)) { throw (Get-LocalizedText 'İndirilen dosya beklenenden büyük.' 'The downloaded file is larger than expected.') }
        if (((Get-Date) - $lastCheck).TotalMilliseconds -ge 500) {
          $lastCheck = Get-Date
          if (Test-Path -LiteralPath $InternetCancelFile) { return 'cancel' }
          $percent = [int][math]::Min(100, [math]::Floor(100 * $total / [math]::Max(1, $expectedSize)))
          if ($percent -ne $lastPercent) { $lastPercent = $percent; Write-SetupProgress 'download' 'running' ((Get-LocalizedText 'İndiriliyor… %{0}' 'Downloading… {0}%') -f $percent) $null $null }
        }
      }
    } finally { $outStream.Dispose(); $inStream.Dispose() }
  } finally { $response.Close() }
  return 'done'
}

# ---------------------------------------------------------------- Operations

function Invoke-DownloadOperation {
  Write-SetupProgress 'download' 'running' (Get-LocalizedText 'playit aracı denetleniyor…' 'Checking the playit agent…') $null $null
  if (Test-PlayitAgent) {
    Write-InternetLog (Get-LocalizedText 'Araç zaten hazır.' 'The agent is already in place.')
    Write-SetupProgress 'download' 'done' $null $null (Get-LocalizedText 'playit aracı zaten hazır.' 'The playit agent is already in place.')
    return 0
  }
  if (@(Get-PlayitProcesses).Count -gt 0) {
    Write-SetupProgress 'download' 'error' $null $null (Get-LocalizedText 'İnternetten katılım açıkken araç değiştirilemez.' 'The agent cannot be replaced while online play is on.')
    return 1
  }
  $part = $PlayitExe + '.part'
  try {
    if (-not (Test-Path -LiteralPath $PlayitDir)) { New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null }
    Remove-PartialDownloads
    Write-SetupProgress 'download' 'running' (Get-LocalizedText 'İndiriliyor…' 'Downloading…') $null $null
    Write-InternetLog ((Get-LocalizedText 'playitd {0} indiriliyor.' 'Downloading playitd {0}.') -f $PlayitVersion)
    $r = Invoke-AgentDownload $PlayitUrl $part $PlayitSize
    if ($r -eq 'cancel') {
      Remove-PartialDownloads
      Remove-Item -LiteralPath $InternetCancelFile -Force -ErrorAction SilentlyContinue
      Write-InternetLog (Get-LocalizedText 'İndirme iptal edildi.' 'Download cancelled.')
      Write-SetupProgress 'download' 'cancel' $null $null (Get-LocalizedText 'İptal edildi.' 'Cancelled.')
      return 1
    }
    Write-SetupProgress 'download' 'running' (Get-LocalizedText 'Dosya doğrulanıyor…' 'Verifying the file…') $null $null
    $size = (Get-Item -LiteralPath $part).Length
    $summary = (Get-FileHash -LiteralPath $part -Algorithm SHA256).Hash
    if ($size -ne $PlayitSize -or $summary -ne $PlayitSha256) {
      Remove-PartialDownloads
      Write-InternetLog ((Get-LocalizedText 'Doğrulama başarısız (boyut {0}, SHA-256 {1}).' 'Verification failed (size {0}, SHA-256 {1}).') -f $size, $summary)
      Write-SetupProgress 'download' 'error' $null $null (Get-LocalizedText 'İndirilen dosya doğrulanamadı; güvenlik için kullanılmadı.' 'The downloaded file could not be verified; it was not used, for safety.')
      return 1
    }
    $signature = $null
    try { $signature = Get-AuthenticodeSignature -LiteralPath $part } catch { }
    $subject = ''
    if ($signature -and $signature.SignerCertificate) { $subject = [string]$signature.SignerCertificate.Subject }
    if ($signature -and [string]$signature.Status -eq 'Valid' -and $subject -match ('(^|,\s*)' + [regex]::Escape($PlayitSigner) + '\s*(,|$)')) {
      Write-InternetLog (Get-LocalizedText 'İmza geçerli (Developed Methods LLC).' 'Signature valid (Developed Methods LLC).')
    } else {
      $d = Get-LocalizedText 'bilinmiyor' 'unknown'
      if ($signature) { $d = [string]$signature.Status }
      # The SHA-256 equals the pinned hash of the reviewed version: the file is exactly that version.
      Write-InternetLog ((Get-LocalizedText 'İmza denetimi geçmedi (durum: {0}); SHA-256 sabitlenmiş değerle aynı olduğu için kabul edildi.' 'Signature check did not pass (status: {0}); accepted because the SHA-256 matches the pinned value.') -f $d)
    }
    if (@(Get-PlayitProcesses).Count -gt 0) {
      Remove-PartialDownloads
      Write-SetupProgress 'download' 'error' $null $null (Get-LocalizedText 'İnternetten katılım açıkken araç değiştirilemez.' 'The agent cannot be replaced while online play is on.')
      return 1
    }
    Move-Item -LiteralPath $part -Destination $PlayitExe -Force
    Write-InternetLog (Get-LocalizedText 'Araç indirildi ve doğrulandı.' 'Agent downloaded and verified.')
    Write-SetupProgress 'download' 'done' $null $null ((Get-LocalizedText 'playit aracı indirildi ve doğrulandı (sürüm {0}).' 'The playit agent was downloaded and verified (version {0}).') -f $PlayitVersion)
    return 0
  } catch {
    Write-InternetLog ((Get-LocalizedText 'İndirme başarısız: ' 'Download failed: ') + $_.Exception.Message)
    Remove-PartialDownloads
    Write-SetupProgress 'download' 'error' $null $null (Get-LocalizedText 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.' 'Could not download the playit agent; check your internet connection and try again.')
    return 1
  }
}

# Link to a playit.gg account: the user opens the link in their own browser and approves; the program gets the key with
# /claim/setup and /claim/exchange. The code, the link and the key are not logged.
function Invoke-LinkOperation([int]$intervalMs = 2000, [double]$durationMinutes = 15) {
  if (-not (Test-Path -LiteralPath $PlayitExe)) { Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'Önce playit aracını indirin.' 'Download the playit agent first.'); return 1 }
  if (Test-Path -LiteralPath $PlayitToml) { Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'Bu bilgisayar zaten bir playit.gg hesabına bağlı. Önce bağlantıyı kaldırın.' 'This computer is already linked to a playit.gg account. Remove the link first.'); return 1 }
  $stepVisit = Get-LocalizedText "Bağlantıyı açın; playit.gg'ye giriş yapın ya da ücretsiz hesap oluşturun." 'Open the link; sign in to playit.gg or create a free account.'
  $stepConfirm = Get-LocalizedText "playit.gg sayfasında 'Continue' ve ardından 'Add Agent' ile onaylayın." "On the playit.gg page, confirm with 'Continue' and then 'Add Agent'."
  # playit.gg accepts a "version" text of at most 30 characters; a longer one is rejected with a "validation" error.
  $version = [string]$PlayitProgramName
  if ($version.Length -gt 30) { $version = $version.Substring(0, 30).TrimEnd() }
  $code = New-ClaimCode
  $step = $stepVisit
  Write-SetupProgress 'link' 'running' $step ('https://playit.gg/claim/' + $code) $null
  $writtenStep = $step
  Write-InternetLog (Get-LocalizedText 'Hesap bağlama başladı; tarayıcıda onay bekleniyor.' 'Account linking started; waiting for approval in the browser.')
  $end = (Get-Date).AddMinutes($durationMinutes)
  $stage = 'setup'
  $lastProblem = $null
  $consecutiveProblem = 0        # consecutive unreachable / unexpected responses (shown on screen at 3)
  $reached = $false       # did playit.gg give a meaningful response at least once
  $renewed = $false      # the "link renewed" note stays on screen until the user opens the new link
  $consecutiveInvalid = 0     # consecutive InvalidCode (if the code is always rejected it is not renewed forever)
  while ($true) {
    if (Test-Path -LiteralPath $InternetCancelFile) {
      Remove-Item -LiteralPath $InternetCancelFile -Force -ErrorAction SilentlyContinue
      Write-InternetLog (Get-LocalizedText 'Hesap bağlama iptal edildi.' 'Account linking cancelled.')
      Write-SetupProgress 'link' 'cancel' $null $null (Get-LocalizedText 'İptal edildi.' 'Cancelled.')
      return 1
    }
    if ((Get-Date) -ge $end) {
      Write-InternetLog (Get-LocalizedText 'Hesap bağlama süresi doldu.' 'Account linking timed out.')
      if ($lastProblem -or -not $reached) { Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyip yeniden deneyin." 'Could not reach playit.gg; check your internet connection and try again.') }
      else { Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'Süre doldu; yeniden deneyin.' 'Time ran out; try again.') }
      return 1
    }
    $problem = $null
    if ($stage -eq 'setup') {
      $r = Invoke-PlayitApi '/claim/setup' ([ordered]@{ code = $code; agent_type = 'self-managed'; version = $version }) $null
      $value = [string]$r.Data
      if ($r.Status -eq 'success' -or $r.Status -eq 'fail') { $reached = $true }
      if ($r.Status -eq 'success') {
        $consecutiveInvalid = 0
        if ($value -eq 'WaitingForUserVisit') { if (-not $renewed) { $step = $stepVisit } }
        elseif ($value -eq 'WaitingForUser') { $step = $stepConfirm; $renewed = $false }
        elseif ($value -eq 'UserAccepted') { $stage = 'exchange'; $renewed = $false; Write-InternetLog (Get-LocalizedText 'Onay verildi; anahtar alınıyor.' 'Approved; fetching the key.') }
        elseif ($value -eq 'UserRejected') {
          Write-InternetLog (Get-LocalizedText 'playit.gg sayfasında onay verilmedi.' 'Approval was declined on the playit.gg page.')
          Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText "playit.gg'de onay verilmedi." 'Approval was declined on playit.gg.')
          return 1
        }
      } elseif ($r.Status -eq 'fail' -and ($value -eq 'InvalidCode' -or $value -eq 'CodeExpired')) {
        if ($value -eq 'InvalidCode') { $consecutiveInvalid++ } else { $consecutiveInvalid = 0 }
        if ($consecutiveInvalid -ge 3) {
          Write-InternetLog (Get-LocalizedText 'playit.gg bağlama kodunu art arda kabul etmedi (InvalidCode).' 'playit.gg rejected the link code several times in a row (InvalidCode).')
          Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'playit.gg bağlama kodunu kabul etmedi; yeniden deneyin.' 'playit.gg did not accept the link code; try again.')
          return 1
        }
        $code = New-ClaimCode
        $renewed = $true
        $step = Get-LocalizedText 'Bağlantı yenilendi; yeni bağlantıyı açın.' 'The link was renewed; open the new link.'
        Write-SetupProgress 'link' 'running' $step ('https://playit.gg/claim/' + $code) $null
        $writtenStep = $step
        Write-InternetLog ((Get-LocalizedText 'Bağlama kodu yenilendi ({0}).' 'Link code renewed ({0}).') -f $value)
      } elseif ($r.Status -eq 'fail' -or ($r.Status -eq 'error' -and [string]$r.Data.type -cne 'internal')) {
        # Permanent rejection (e.g. a validation error): waiting will not fix it; do not leave the link on screen as if still waiting.
        Write-InternetLog ((Get-LocalizedText 'playit.gg bağlama isteğini reddetti ({0}).' 'playit.gg rejected the link request ({0}).') -f (Get-ApiProblemSummary $r))
        Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'playit.gg bağlama isteğini kabul etmedi. Biraz sonra yeniden deneyin; düzelmezse uygulamanın güncel sürümünü kurun.' 'playit.gg did not accept the link request. Try again a little later; if that does not help, install the latest version of the app.')
        return 1
      } else {
        $problem = 'setup ' + (Get-ApiProblemSummary $r)
      }
    }
    if ($stage -eq 'exchange') {
      $r = Invoke-PlayitApi '/claim/exchange' ([ordered]@{ code = $code }) $null
      $value = ''
      if ($r.Data -is [string]) { $value = [string]$r.Data }
      if ($r.Status -eq 'success' -or $r.Status -eq 'fail') { $reached = $true }
      if ($r.Status -eq 'success') {
        $key = $null
        if ($r.Data -and $r.Data -isnot [string]) { $key = [string]$r.Data.secret_key }
        if (-not (Test-SecretKey $key)) {
          Write-InternetLog (Get-LocalizedText 'playit.gg geçersiz biçimde bir anahtar döndürdü.' 'playit.gg returned a key in an invalid format.')
          Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'Onay tamamlanamadı; yeniden deneyin.' 'Approval could not be completed; try again.')
          return 1
        }
        Write-SecretKey $key
        $inner = New-InternetState
        try {
          # Best effort: agent id and permission to create its own tunnel.
          $rd = Invoke-PlayitApi '/v1/agents/rundata' @{} $key
          if ($rd.Status -eq 'success' -and $rd.Data -and $rd.Data -isnot [string]) {
            if ($rd.Data.agent_id) { $inner.AgentId = [string]$rd.Data.agent_id }
            if ($rd.Data.permissions -and $rd.Data.permissions.is_self_managed -eq $false) {
              $inner.WebsiteRequired = $true
              Write-InternetLog (Get-LocalizedText 'Bu ajan kendi tünelini oluşturamıyor; tünel playit.gg sitesinden oluşturulacak.' 'This agent cannot create its own tunnel; the tunnel will be created on the playit.gg website.')
            }
          }
        } catch { }
        try { Write-InternetState $inner } catch { Write-InternetLog ((Get-LocalizedText 'WARNING: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
        Write-InternetLog (Get-LocalizedText 'playit.gg hesabına bağlandı.' 'Linked to the playit.gg account.')
        Write-SetupProgress 'link' 'done' $null $null (Get-LocalizedText "playit.gg hesabına bağlandı. Şimdi 'İnternetten katılım'ı açabilirsiniz; tünel, sunucu açıkken ilk seferde oluşturulur." "Linked to the playit.gg account. You can now turn on 'Online play'; the tunnel is created the first time the server is running.")
        return 0
      } elseif ($r.Status -eq 'fail' -and ($value -eq 'NotAccepted' -or $value -eq 'NotSetup')) {
        # approval not processed yet: keep waiting
      } elseif ($r.Status -eq 'fail' -or ($r.Status -eq 'error' -and [string]$r.Data.type -cne 'internal')) {
        Write-InternetLog ((Get-LocalizedText 'Anahtar alınamadı ({0}).' 'Could not get the key ({0}).') -f (Get-ApiProblemSummary $r))
        Write-SetupProgress 'link' 'error' $null $null (Get-LocalizedText 'Onay tamamlanamadı; yeniden deneyin.' 'Approval could not be completed; try again.')
        return 1
      } else {
        $problem = 'exchange ' + (Get-ApiProblemSummary $r)
      }
    }
    if ($problem -and $problem -cne $lastProblem) { Write-InternetLog ((Get-LocalizedText 'playit.gg yanıtı beklenmedik ya da ulaşılamadı ({0}); yeniden deneniyor.' 'Unexpected or no response from playit.gg ({0}); retrying.') -f $problem) }
    $lastProblem = $problem
    if ($problem) { $consecutiveProblem++ } else { $consecutiveProblem = 0 }
    # After three problem responses in a row (about 6 s) it is shown on screen; the link stays, and the step comes back when a response arrives.
    $shown = $step
    if ($consecutiveProblem -ge 3) { $shown = Get-LocalizedText "playit.gg'ye ulaşılamıyor; yeniden deneniyor…" 'Cannot reach playit.gg; retrying…' }
    if ($shown -cne $writtenStep) {
      Write-SetupProgress 'link' 'running' $shown ('https://playit.gg/claim/' + $code) $null
      $writtenStep = $shown
    }
    Start-Sleep -Milliseconds $intervalMs
  }
}

function Invoke-ResetOperation {
  Write-SetupProgress 'reset' 'running' (Get-LocalizedText 'Bağlantı kaldırılıyor…' 'Removing the link…') $null $null
  $n = Stop-PlayitLeftovers 5000
  if ($n -gt 0) { Write-InternetLog ((Get-LocalizedText 'Çalışan playit aracı durduruldu ({0}).' 'Stopped the running playit agent ({0}).') -f $n) }
  if (@(Get-PlayitProcesses).Count -gt 0) {
    Write-SetupProgress 'reset' 'error' $null $null (Get-LocalizedText 'playit aracı kapatılamadı; biraz sonra yeniden deneyin.' 'Could not stop the playit agent; try again a little later.')
    return 1
  }
  try {
    foreach ($f in @($PlayitToml, $InternetFile)) {
      if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
    }
    Get-ChildItem -LiteralPath $InternetDataDir -File -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -like 'playit.toml.*' -or $_.Name -like 'playit.tmp-*' -or $_.Name -like 'internet.json.*.tmp' } |
      Remove-Item -Force -ErrorAction SilentlyContinue
  } catch {
    Write-InternetLog ((Get-LocalizedText 'Bağlantı dosyaları silinemedi: ' 'Could not delete the link files: ') + $_.Exception.Message)
    Write-SetupProgress 'reset' 'error' $null $null (Get-LocalizedText 'Bağlantı dosyaları silinemedi; biraz sonra yeniden deneyin.' 'Could not delete the link files; try again a little later.')
    return 1
  }
  Write-InternetLog (Get-LocalizedText 'Bağlantı kaldırıldı.' 'Link removed.')
  Write-SetupProgress 'reset' 'done' $null $null (Get-LocalizedText 'Bağlantı kaldırıldı. Bu bilgisayarı playit.gg hesabınızdan da silmek için: playit.gg/account/agents' 'Link removed. To remove this computer from your playit.gg account as well, go to playit.gg/account/agents')
  return 0
}

# Finds or creates the tunnel; writes the result to internet.json. Returned exit code: 0 tunnel id known,
# 2 playit.gg rejected (Rejected + RejectionMessage), 1 other problem (RejectionMessage; Rejected unchanged).
function Invoke-TunnelOperation {
  $d = Read-InternetState
  $d.LastAttempt = (Get-Date).ToString('s')
  $result = $null
  $transportProblem = Test-Transport
  if ($transportProblem) { $result = @{ Code = 1; Message = $transportProblem; WebsiteRequired = $false; Reason = 'transport' } }
  $key = $null
  if (-not $result) {
    $key = Read-SecretKey
    if (-not $key) { $result = @{ Code = 1; Message = (Get-InternetText 'setup'); WebsiteRequired = $false; Reason = (Get-LocalizedText 'anahtar yok' 'no key') } }
  }
  $agentId = $null
  if (-not $result) {
    $playitState = Get-PlayitState
    if ($playitState -and $playitState.AgentId) { $agentId = [string]$playitState.AgentId }
    if (-not $agentId) {
      $rd = Invoke-PlayitApi '/v1/agents/rundata' @{} $key
      if ($rd.Status -eq 'success' -and $rd.Data -and $rd.Data -isnot [string]) {
        if ($rd.Data.agent_id) { $agentId = [string]$rd.Data.agent_id }
        if ($rd.Data.permissions -and $rd.Data.permissions.is_self_managed -eq $false) { $d.WebsiteRequired = $true }
      } elseif ($rd.Status -ne 'success') {
        $result = Resolve-ApiResult $rd
      }
    }
    if (-not $result -and -not $agentId) { $result = @{ Code = 1; Message = (Get-InternetText 'network'); WebsiteRequired = $false; Reason = (Get-LocalizedText 'ajan kimliği yok' 'no agent id') } }
  }
  if (-not $result) {
    $d.AgentId = $agentId
    $port = Get-ServerPort
    Write-InternetLog ((Get-LocalizedText 'Tünel denetleniyor (yerel bağlantı noktası {0}).' 'Checking the tunnel (local port {0}).') -f $port)
    $r = Invoke-PlayitApi '/v1/tunnels/list' @{} $key
    if ($r.Status -ne 'success') { $result = Resolve-ApiResult $r }
    else {
      $tunnelData = $null
      if ($r.Data -and $r.Data -isnot [string]) { $tunnelData = $r.Data.tunnels }
      $t = Find-Tunnel $tunnelData $agentId $port
      if ($t) {
        $d.TunnelId = [string]$t.id
        Write-InternetLog (Get-LocalizedText 'Mevcut tünel bulundu.' 'Found the existing tunnel.')
        $result = @{ Code = 0 }
      } else {
        Write-InternetLog (Get-LocalizedText 'Tünel yok; oluşturuluyor.' 'No tunnel yet; creating one.')
        $r = Invoke-PlayitApi '/v1/tunnels/create' (New-TunnelRequestBody $agentId $port $false) $key
        if ($r.Status -eq 'error' -and $r.Data -and $r.Data -isnot [string] -and [string]$r.Data.type -eq 'validation') {
          Write-InternetLog (Get-LocalizedText 'Tünel isteğinin biçimi kabul edilmedi; eski biçimle bir kez yeniden deneniyor.' 'The tunnel request format was not accepted; retrying once with the old format.')
          $r = Invoke-PlayitApi '/v1/tunnels/create' (New-TunnelRequestBody $agentId $port $true) $key
        }
        if ($r.Status -eq 'success' -and $r.Data -and $r.Data -isnot [string] -and $r.Data.id) {
          $d.TunnelId = [string]$r.Data.id
          Write-InternetLog (Get-LocalizedText 'Tünel oluşturuldu.' 'Tunnel created.')
          $result = @{ Code = 0 }
        } elseif ($r.Status -eq 'success') {
          $result = @{ Code = 1; Message = (Get-InternetText 'serverError'); WebsiteRequired = $false; Reason = (Get-LocalizedText 'kimliksiz yanıt' 'response without an id') }
        } else {
          $result = Resolve-ApiResult $r
        }
      }
    }
  }
  if ($result.Code -eq 0) {
    $d.Rejected = $null
    $d.RejectionMessage = $null
  } else {
    $d.RejectionMessage = $result.Message
    if ($result.Code -eq 2) {
      $d.Rejected = (Get-Date).ToString('s')
      $d.WebsiteRequired = [bool]$result.WebsiteRequired
    }
    Write-InternetLog ((Get-LocalizedText 'Tünel hazırlanamadı ({0}).' 'Could not set up the tunnel ({0}).') -f [string]$result.Reason)
  }
  try { Write-InternetState $d } catch { Write-InternetLog ((Get-LocalizedText 'WARNING: internet.json yazılamadı: ' 'WARNING: could not write internet.json: ') + $_.Exception.Message) }
  return [int]$result.Code
}

# ---------------------------------------------------------------- Running from the command line
if ($MyInvocation.InvocationName -eq '.') { return }

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$OperationLabel = $null
foreach ($a in 'Download', 'Link', 'Reset', 'Tunnel') { if ($Operation -ieq $a) { $OperationLabel = $a } }
if (-not $OperationLabel) {
  [Console]::Error.WriteLine((Get-LocalizedText 'Kullanım: ' 'Usage: ') + 'internet.ps1 -Operation Download|Link|Reset|Tunnel')
  exit 1
}

if ($OperationLabel -eq 'Tunnel') {
  # Subprocess of the server. While a setup operation is running (e.g. the link is being removed) it exits without doing anything.
  $busy = $false
  try {
    $m = $null
    if ([System.Threading.Mutex]::TryOpenExisting($InternetMutexName, [ref]$m)) { $m.Dispose(); $busy = $true }
  } catch [System.UnauthorizedAccessException] { $busy = $true } catch { }
  $exitCode = 1
  if ($busy) {
    Write-InternetLog (Get-LocalizedText 'Başka bir internet işlemi sürüyor; tünel denetimi ertelendi.' 'Another online-play operation is running; the tunnel check was postponed.')
  } else {
    try { $exitCode = Invoke-TunnelOperation } catch { Write-InternetLog ((Get-LocalizedText 'Beklenmedik hata: ' 'Unexpected error: ') + $_.Exception.Message); $exitCode = 1 }
  }
  exit $exitCode
}

$created = $false
$mutex = New-Object System.Threading.Mutex($true, $InternetMutexName, [ref]$created)
if (-not $created) { $mutex.Dispose(); exit 3 }
$operationName = $OperationLabel.ToLowerInvariant()
$exitCode = 1
try {
  Remove-Item -LiteralPath $InternetCancelFile -Force -ErrorAction SilentlyContinue   # cancel marker left over from an earlier operation
  Write-InternetLog (Get-LocalizedText 'Başladı.' 'Started.')
  switch ($OperationLabel) {
    'Download'   { $exitCode = Invoke-DownloadOperation }
    'Link'   { $exitCode = Invoke-LinkOperation }
    'Reset' { $exitCode = Invoke-ResetOperation }
  }
  Write-InternetLog ((Get-LocalizedText 'Bitti (çıkış kodu {0}).' 'Finished (exit code {0}).') -f $exitCode)
} catch {
  Write-InternetLog ((Get-LocalizedText 'Beklenmedik hata: ' 'Unexpected error: ') + $_.Exception.Message)
  Write-SetupProgress $operationName 'error' $null $null (Get-LocalizedText 'Beklenmedik bir hata oluştu; yeniden deneyin.' 'An unexpected error occurred; try again.')
  $exitCode = 1
} finally {
  Remove-Item -LiteralPath $InternetCancelFile -Force -ErrorAction SilentlyContinue
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $exitCode

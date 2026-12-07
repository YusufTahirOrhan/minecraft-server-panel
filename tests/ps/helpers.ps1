# Test doubles shared by the test scripts (dot-source after setup-env.ps1):
#  - a fake playitd IPC server: NamedPipeServerStream in a background runspace, on the unique test pipe name;
#  - a fake HTTP server: TcpListener on 127.0.0.1 (ephemeral port) in a background runspace.
# Nothing here touches the network beyond the loopback interface.

$script:pipeServerCode = {
  param([string]$name, $hello, [int]$helloDelay, [bool]$readRequest, $replies, [int]$holdMs, $signal, [bool]$stopAfterHello)
  $outcome = @{ Connected = $false; RequestHex = $null; Request = $null; Eof = $false; ErrorText = $null }
  $srv = $null
  try {
    $srv = New-Object System.IO.Pipes.NamedPipeServerStream($name, [System.IO.Pipes.PipeDirection]::InOut, 1, [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous)
    $g = $srv.WaitForConnectionAsync()
    $signal.Ready = $true
    if (-not $g.Wait(6000)) { $outcome.ErrorText = 'baglanti yok'; return $outcome }
    $outcome.Connected = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if ($helloDelay -gt 0) { Start-Sleep -Milliseconds $helloDelay }
    if ($null -ne $hello) { $b = $utf8.GetBytes([string]$hello + "`n"); $srv.Write($b, 0, $b.Length); $srv.Flush() }
    if ($stopAfterHello) { return $outcome }
    if ($readRequest) {
      $ms = New-Object System.IO.MemoryStream
      $oneByte = New-Object byte[] 1
      $end = (Get-Date).AddMilliseconds(4000)
      while ($true) {
        $remaining = [int]($end - (Get-Date)).TotalMilliseconds
        if ($remaining -le 0) { $outcome.ErrorText = 'istek zaman asimi'; break }
        $o = $srv.ReadAsync($oneByte, 0, 1)
        if (-not $o.Wait($remaining)) { $outcome.ErrorText = 'istek zaman asimi'; break }
        if ($o.Result -eq 0) { $outcome.Eof = $true; break }
        if ($oneByte[0] -eq 10) { break }
        $ms.WriteByte($oneByte[0])
      }
      $arr = $ms.ToArray()
      $outcome.RequestHex = (($arr | ForEach-Object { $_.ToString('X2') }) -join ' ')
      $outcome.Request = $utf8.GetString($arr)
    }
    foreach ($y in @($replies)) {
      if ($null -eq $y) { continue }
      $b = $utf8.GetBytes([string]$y + "`n"); $srv.Write($b, 0, $b.Length); $srv.Flush()
    }
    if ($holdMs -gt 0) { Start-Sleep -Milliseconds $holdMs }
  } catch { $outcome.ErrorText = $_.Exception.Message }
  finally { if ($srv) { try { $srv.Dispose() } catch { } } }
  return $outcome
}

# $s: @{ Merhaba; Gecikme; IstekOku; Yanitlar; Tut; Kapat }
function Start-PipeServer([hashtable]$s) {
  $signal = [hashtable]::Synchronized(@{ Ready = $false })
  $ps = [powershell]::Create()
  [void]$ps.AddScript($script:pipeServerCode.ToString()).AddArgument($testPipe).AddArgument($s.Hello).AddArgument([int]$s.Delay).AddArgument([bool]$s.ReadRequest).AddArgument($s.Replies).AddArgument([int]$s.HoldMs).AddArgument($signal).AddArgument([bool]$s.CloseAfterHello)
  $h = $ps.BeginInvoke()
  $end = (Get-Date).AddSeconds(15)
  while (-not $signal.Ready -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 10 }
  if (-not $signal.Ready) { throw 'fake pipe server did not start' }
  return @{ Ps = $ps; H = $h }
}

function Stop-PipeServer($t) {
  $r = $t.Ps.EndInvoke($t.H)
  $t.Ps.Dispose()
  return $r[0]
}

$script:helloV3 = '{"message_kind":"hello","data":{"protocol":{"ipc_version":3,"min_supported_ipc_version":3},"daemon":{"version":"2.1.0"}}}'
function Get-ReplyLine([string]$replyJson, $requestId = 1) {
  $k = 'null'
  if ($null -ne $requestId) { $k = [string]$requestId }
  return ('{"message_kind":"response","data":{"ipc_version":3,"request_id":' + $k + ',"response":' + $replyJson + '}}')
}

$script:httpServerCode = {
  param($listener, $replies, $record)
  foreach ($y in @($replies)) {
    $c = $null
    try { $c = $listener.AcceptTcpClient() } catch { return }
    try {
      $c.ReceiveTimeout = 5000
      $ns = $c.GetStream()
      $headBytes = New-Object System.Collections.Generic.List[byte]
      $oneByte = New-Object byte[] 1
      while ($true) {
        $n = $ns.Read($oneByte, 0, 1)
        if ($n -le 0) { break }
        $headBytes.Add($oneByte[0])
        $m = $headBytes.Count
        if ($m -ge 4 -and $headBytes[$m - 4] -eq 13 -and $headBytes[$m - 3] -eq 10 -and $headBytes[$m - 2] -eq 13 -and $headBytes[$m - 1] -eq 10) { break }
      }
      $headings = [Text.Encoding]::ASCII.GetString($headBytes.ToArray())
      $lengthValue = 0
      if ($headings -match '(?im)^Content-Length:\s*(\d+)') { $lengthValue = [int]$Matches[1] }
      if ($headings -match '(?im)^Expect:\s*100-continue') { $d = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 100 Continue`r`n`r`n"); $ns.Write($d, 0, $d.Length) }
      $body = New-Object byte[] $lengthValue
      $readCount = 0
      while ($readCount -lt $lengthValue) { $n = $ns.Read($body, $readCount, $lengthValue - $readCount); if ($n -le 0) { break }; $readCount += $n }
      [void]$record.Add(@{ Headers = $headings; Body = [Text.Encoding]::UTF8.GetString($body, 0, $readCount); BodyBytes = $body })
      $gb = $y.Body
      if ($gb -is [string]) { $gb = [Text.Encoding]::UTF8.GetBytes($gb) }
      if ($null -eq $gb) { $gb = New-Object byte[] 0 }
      $type = 'application/json'
      if ($y.ContentType) { $type = $y.ContentType }
      $suffix = ''
      if ($y.ExtraHeaders) { $suffix = [string]$y.ExtraHeaders }
      $hb = [Text.Encoding]::ASCII.GetBytes($y.Status + "`r`nContent-Type: " + $type + "`r`nContent-Length: " + $gb.Length + "`r`n" + $suffix + "Connection: close`r`n`r`n")
      $ns.Write($hb, 0, $hb.Length)
      if ([int]$y.ChunkMs -gt 0) {
        $i = 0
        while ($i -lt $gb.Length) {
          $part = [math]::Min(16384, $gb.Length - $i)
          $ns.Write($gb, $i, $part); $ns.Flush(); $i += $part
          Start-Sleep -Milliseconds ([int]$y.ChunkMs)
        }
      } else { $ns.Write($gb, 0, $gb.Length) }
      $ns.Flush()
    } catch { [void]$record.Add(@{ ErrorText = $_.Exception.Message }) }
    finally { try { $c.Close() } catch { } }
  }
}

# $replies: array of @{ Status = 'HTTP/1.1 200 OK'; Body = <string|byte[]>; ContentType; ExtraHeaders; ChunkMs }
function Start-HttpServer($replies) {
  $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
  $l.Start()
  $record = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
  $ps = [powershell]::Create()
  [void]$ps.AddScript($script:httpServerCode.ToString()).AddArgument($l).AddArgument(@($replies)).AddArgument($record)
  $h = $ps.BeginInvoke()
  return @{ Ps = $ps; H = $h; L = $l; Records = $record; Address = ('http://127.0.0.1:' + $l.LocalEndpoint.Port) }
}

function Stop-HttpServer($t) {
  try { $t.L.Stop() } catch { }
  try { [void]$t.Ps.EndInvoke($t.H) } catch { }
  $t.Ps.Dispose()
  return @($t.Records)
}

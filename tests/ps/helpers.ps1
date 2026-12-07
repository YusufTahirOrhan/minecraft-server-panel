# Test doubles shared by the test scripts (dot-source after setup-env.ps1):
#  - a fake playitd IPC server: NamedPipeServerStream in a background runspace, on the unique test pipe name;
#  - a fake HTTP server: TcpListener on 127.0.0.1 (ephemeral port) in a background runspace.
# Nothing here touches the network beyond the loopback interface.

$script:boruSunucuKodu = {
  param([string]$name, $merhaba, [int]$merhabaGecikme, [bool]$istekOku, $yanitlar, [int]$tutMs, $sinyal, [bool]$merhabadanSonraKapat)
  $sonuc = @{ Baglandi = $false; IstekHex = $null; Istek = $null; Eof = $false; Hata = $null }
  $srv = $null
  try {
    $srv = New-Object System.IO.Pipes.NamedPipeServerStream($name, [System.IO.Pipes.PipeDirection]::InOut, 1, [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous)
    $g = $srv.WaitForConnectionAsync()
    $sinyal.Ready = $true
    if (-not $g.Wait(6000)) { $sonuc.Hata = 'baglanti yok'; return $sonuc }
    $sonuc.Baglandi = $true
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if ($merhabaGecikme -gt 0) { Start-Sleep -Milliseconds $merhabaGecikme }
    if ($null -ne $merhaba) { $b = $utf8.GetBytes([string]$merhaba + "`n"); $srv.Write($b, 0, $b.Length); $srv.Flush() }
    if ($merhabadanSonraKapat) { return $sonuc }
    if ($istekOku) {
      $ms = New-Object System.IO.MemoryStream
      $bir = New-Object byte[] 1
      $end = (Get-Date).AddMilliseconds(4000)
      while ($true) {
        $remaining = [int]($end - (Get-Date)).TotalMilliseconds
        if ($remaining -le 0) { $sonuc.Hata = 'istek zaman asimi'; break }
        $o = $srv.ReadAsync($bir, 0, 1)
        if (-not $o.Wait($remaining)) { $sonuc.Hata = 'istek zaman asimi'; break }
        if ($o.Result -eq 0) { $sonuc.Eof = $true; break }
        if ($bir[0] -eq 10) { break }
        $ms.WriteByte($bir[0])
      }
      $arr = $ms.ToArray()
      $sonuc.IstekHex = (($arr | ForEach-Object { $_.ToString('X2') }) -join ' ')
      $sonuc.Istek = $utf8.GetString($arr)
    }
    foreach ($y in @($yanitlar)) {
      if ($null -eq $y) { continue }
      $b = $utf8.GetBytes([string]$y + "`n"); $srv.Write($b, 0, $b.Length); $srv.Flush()
    }
    if ($tutMs -gt 0) { Start-Sleep -Milliseconds $tutMs }
  } catch { $sonuc.Hata = $_.Exception.Message }
  finally { if ($srv) { try { $srv.Dispose() } catch { } } }
  return $sonuc
}

# $s: @{ Merhaba; Gecikme; IstekOku; Yanitlar; Tut; Kapat }
function Boru-Sunucu-Baslat([hashtable]$s) {
  $sinyal = [hashtable]::Synchronized(@{ Ready = $false })
  $ps = [powershell]::Create()
  [void]$ps.AddScript($script:boruSunucuKodu.ToString()).AddArgument($testBoru).AddArgument($s.Merhaba).AddArgument([int]$s.Gecikme).AddArgument([bool]$s.IstekOku).AddArgument($s.Yanitlar).AddArgument([int]$s.Tut).AddArgument($sinyal).AddArgument([bool]$s.Kapat)
  $h = $ps.BeginInvoke()
  $end = (Get-Date).AddSeconds(15)
  while (-not $sinyal.Ready -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 10 }
  if (-not $sinyal.Ready) { throw 'fake pipe server did not start' }
  return @{ Ps = $ps; H = $h }
}

function Boru-Sunucu-Bitir($t) {
  $r = $t.Ps.EndInvoke($t.H)
  $t.Ps.Dispose()
  return $r[0]
}

$script:merhabaV3 = '{"message_kind":"hello","data":{"protocol":{"ipc_version":3,"min_supported_ipc_version":3},"daemon":{"version":"2.1.0"}}}'
function Yanit-Satiri([string]$yanitJson, $requestId = 1) {
  $k = 'null'
  if ($null -ne $requestId) { $k = [string]$requestId }
  return ('{"message_kind":"response","data":{"ipc_version":3,"request_id":' + $k + ',"response":' + $yanitJson + '}}')
}

$script:httpSunucuKodu = {
  param($dinleyici, $yanitlar, $record)
  foreach ($y in @($yanitlar)) {
    $c = $null
    try { $c = $dinleyici.AcceptTcpClient() } catch { return }
    try {
      $c.ReceiveTimeout = 5000
      $ns = $c.GetStream()
      $bas = New-Object System.Collections.Generic.List[byte]
      $bir = New-Object byte[] 1
      while ($true) {
        $n = $ns.Read($bir, 0, 1)
        if ($n -le 0) { break }
        $bas.Add($bir[0])
        $m = $bas.Count
        if ($m -ge 4 -and $bas[$m - 4] -eq 13 -and $bas[$m - 3] -eq 10 -and $bas[$m - 2] -eq 13 -and $bas[$m - 1] -eq 10) { break }
      }
      $basliklar = [Text.Encoding]::ASCII.GetString($bas.ToArray())
      $uzunluk = 0
      if ($basliklar -match '(?im)^Content-Length:\s*(\d+)') { $uzunluk = [int]$Matches[1] }
      if ($basliklar -match '(?im)^Expect:\s*100-continue') { $d = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 100 Continue`r`n`r`n"); $ns.Write($d, 0, $d.Length) }
      $body = New-Object byte[] $uzunluk
      $okunan = 0
      while ($okunan -lt $uzunluk) { $n = $ns.Read($body, $okunan, $uzunluk - $okunan); if ($n -le 0) { break }; $okunan += $n }
      [void]$record.Add(@{ Basliklar = $basliklar; Govde = [Text.Encoding]::UTF8.GetString($body, 0, $okunan); GovdeBayt = $body })
      $gb = $y.Govde
      if ($gb -is [string]) { $gb = [Text.Encoding]::UTF8.GetBytes($gb) }
      if ($null -eq $gb) { $gb = New-Object byte[] 0 }
      $type = 'application/json'
      if ($y.Tur) { $type = $y.Tur }
      $suffix = ''
      if ($y.Ek) { $suffix = [string]$y.Ek }
      $hb = [Text.Encoding]::ASCII.GetBytes($y.Status + "`r`nContent-Type: " + $type + "`r`nContent-Length: " + $gb.Length + "`r`n" + $suffix + "Connection: close`r`n`r`n")
      $ns.Write($hb, 0, $hb.Length)
      if ([int]$y.ParcaMs -gt 0) {
        $i = 0
        while ($i -lt $gb.Length) {
          $part = [math]::Min(16384, $gb.Length - $i)
          $ns.Write($gb, $i, $part); $ns.Flush(); $i += $part
          Start-Sleep -Milliseconds ([int]$y.ParcaMs)
        }
      } else { $ns.Write($gb, 0, $gb.Length) }
      $ns.Flush()
    } catch { [void]$record.Add(@{ Hata = $_.Exception.Message }) }
    finally { try { $c.Close() } catch { } }
  }
}

# $yanitlar: array of @{ Durum = 'HTTP/1.1 200 OK'; Govde = <string|byte[]>; Tur; Ek; ParcaMs }
function Http-Sunucu-Baslat($yanitlar) {
  $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
  $l.Start()
  $record = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
  $ps = [powershell]::Create()
  [void]$ps.AddScript($script:httpSunucuKodu.ToString()).AddArgument($l).AddArgument(@($yanitlar)).AddArgument($record)
  $h = $ps.BeginInvoke()
  return @{ Ps = $ps; H = $h; L = $l; Kayit = $record; Address = ('http://127.0.0.1:' + $l.LocalEndpoint.Port) }
}

function Http-Sunucu-Bitir($t) {
  try { $t.L.Stop() } catch { }
  try { [void]$t.Ps.EndInvoke($t.H) } catch { }
  $t.Ps.Dispose()
  return @($t.Kayit)
}

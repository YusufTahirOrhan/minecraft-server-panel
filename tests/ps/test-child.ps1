# internet.ps1 run as a real child process (scratch copy): command line, exit codes, mutex, iptal marker, dot-source safety.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'child'
. (Join-Path $fakeApp 'internet.ps1')
$SetupScript = Join-Path $fakeApp 'internet.ps1'

function Invoke-ChildScript([string]$argList, [int]$timeout = 90000) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $SetupScript + '" ' + $argList
  $psi.UseShellExecute = $false
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardOutput = $true
  $psi.CreateNoWindow = $true
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $p = [System.Diagnostics.Process]::Start($psi)
  $out = $p.StandardOutput.ReadToEndAsync()
  $err = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit($timeout)) { $p.Kill(); throw ('child timed out: ' + $argList) }
  $p.WaitForExit()
  $sw.Stop()
  return @{ Code = $p.ExitCode; StdOut = $out.Result; ErrorText = $err.Result; Ms = $sw.ElapsedMilliseconds }
}
function Mutex-Var { $m = $null; if ([Threading.Mutex]::TryOpenExisting($InternetMutexName, [ref]$m)) { $m.Dispose(); return $true }; return $false }
function Read-SetupJson { [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json }
function Get-LogText { if (Test-Path -LiteralPath $InternetLogFile) { [IO.File]::ReadAllText($InternetLogFile, [Text.Encoding]::UTF8) } else { '' } }

# ---- usage errors ----
$r = Invoke-ChildScript ''
Check ($r.Code -eq 1 -and $r.ErrorText -match 'Kullan.{1,2}m: internet\.ps1 -Operation Download\|Link\|Reset\|Tunnel' -and -not (Test-Path -LiteralPath $dataPath)) ('no -Islem -> exit 1 + usage on stderr, nothing created (' + $r.Ms + ' ms)')
$r = Invoke-ChildScript '-Operation None'
Check ($r.Code -eq 1 -and $r.ErrorText -match 'Kullan.{1,2}m:' -and -not (Test-Path -LiteralPath $dataPath)) 'unknown -Islem -> exit 1'

# ---- another setup operation holds the mutex ----
$newOne = $false
$m = New-Object System.Threading.Mutex($true, $InternetMutexName, [ref]$newOne)
$r1 = Invoke-ChildScript '-Operation Reset'
$r2 = Invoke-ChildScript '-Operation Download'
$r3 = Invoke-ChildScript '-Operation Tunnel'
$m.ReleaseMutex(); $m.Dispose()
Check ($newOne -and $r1.Code -eq 3 -and $r2.Code -eq 3 -and -not (Test-Path -LiteralPath $SetupFile)) 'mutex held -> Sifirla/Indir exit 3, kurulum.json not written'
Check ($r3.Code -eq 1 -and (Get-LogText) -match '\[Tunnel\] Başka bir internet işlemi sürüyor; tünel denetimi ertelendi\.' -and -not (Test-Path -LiteralPath $InternetFile)) 'mutex held -> Tunel exit 1, logged, internet.json not written'
Check (-not (Mutex-Var)) 'mutex free again'

# ---- Sifirla: stale iptal marker removed, files deleted, mutex released ----
New-Item -ItemType Directory -Path $dataPath -Force | Out-Null
[IO.File]::WriteAllText($InternetCancelFile, '')
Write-SecretKey ('cd' * 32)
Write-InternetState (New-InternetState)
$r = Invoke-ChildScript '-Operation Reset'
$k = Read-SetupJson
Check ($r.Code -eq 0 -and $k.Operation -ceq 'reset' -and $k.Stage -ceq 'done' -and $k.Pid -gt 0 -and $k.Pid -ne $PID) ('Sifirla -> exit 0, kurulum.json tamam from the child (' + $r.Ms + ' ms)')
Check (-not (Test-Path -LiteralPath $InternetCancelFile) -and -not (Test-Path -LiteralPath $PlayitToml) -and -not (Test-Path -LiteralPath $InternetFile) -and -not (Mutex-Var)) 'Sifirla: iptal marker, key and internet.json gone; mutex released'
Check ((Get-LogText) -match '\[Reset\] Başladı\.' -and (Get-LogText) -match '\[Reset\] Bitti \(çıkış kodu 0\)\.' -and $r.StdOut.Trim() -eq '') 'Sifirla: log tagged [Sifirla], nothing on stdout'

# ---- Tunel: preflights, never writes kurulum.json ----
$beforeInstall = [IO.File]::ReadAllText($SetupFile)
$r = Invoke-ChildScript '-Operation Tunnel'
$d = Read-InternetState
Check ($r.Code -eq 1 -and $d.RejectionMessage -ceq 'playit kurulumu tamamlanmamış; panelden tamamlayın.' -and $null -eq $d.Rejected -and $d.LastAttempt) 'Tunel without playit.toml -> exit 1, RedMesaji kurulum text'
Write-SecretKey ('cd' * 32)
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=raknet`r`n", (New-Object Text.UTF8Encoding($false)))
$r = Invoke-ChildScript '-Operation Tunnel'
Check ($r.Code -eq 1 -and (Read-InternetState).RejectionMessage -ceq 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).') 'Tunel with transport=raknet -> exit 1'
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`n", (New-Object Text.UTF8Encoding($false)))
$r = Invoke-ChildScript '-Operation Tunnel'
Check ($r.Code -eq 1 -and (Read-InternetState).RejectionMessage -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin.") ('Tunel: no playitd pipe, API unreachable (closed localhost port) -> exit 1 network text (' + $r.Ms + ' ms)')
Check ([IO.File]::ReadAllText($SetupFile) -ceq $beforeInstall) 'Tunel never touches kurulum.json'
Check ((Get-LogText) -notmatch ('cd' * 32)) 'secret not in internet.log'

# ---- Bagla / Indir from the command line ----
$r = Invoke-ChildScript '-Operation Link'
Check ($r.Code -eq 1 -and (Read-SetupJson).Operation -ceq 'link' -and (Read-SetupJson).Message -ceq 'Önce playit aracını indirin.') 'Bagla without playitd.exe -> exit 1'
$r = Invoke-ChildScript '-Operation download'
Check ($r.Code -eq 1 -and (Read-SetupJson).Operation -ceq 'download' -and (Read-SetupJson).Stage -ceq 'error' -and (Read-SetupJson).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.' -and -not (Test-Path -LiteralPath $PlayitExe) -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part' -ErrorAction SilentlyContinue).Count -eq 0) ('Indir (lowercase -Islem accepted) with the URL on a closed localhost port -> exit 1 (' + $r.Ms + ' ms)')
Check ((Get-LogText) -match '\[Download\] Başladı\.' -and -not (Mutex-Var)) 'Indir logged with its tag; mutex released'

# ---- Tunel exit codes 0 and 2 end to end: the copy's API base is pointed at a fake loopback HTTP server ----
. (Join-Path $PSScriptRoot 'helpers.ps1')
$commonPath = Join-Path $fakeApp 'common.ps1'
$commonText = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$apiLine = "'http://127.0.0.1:" + $closedPort + "'"
if (-not $commonText.Contains($apiLine)) { throw 'API line not found in the copy' }
$agent = '0a1b2c3d-1111-2222-3333-444455556666'
$rundata = '{"status":"success","data":{"agent_id":"' + $agent + '","permissions":{"is_self_managed":true}}}'
function Set-ApiAddress([string]$address) { [IO.File]::WriteAllText($commonPath, $commonText.Replace($apiLine, "'" + $address + "'"), (New-Object Text.UTF8Encoding($true))) }
Remove-Item -LiteralPath $InternetFile -Force -ErrorAction SilentlyContinue
$h = Start-HttpServer @(
  @{ Status = 'HTTP/1.1 200 OK'; Body = $rundata },
  @{ Status = 'HTTP/1.1 200 OK'; Body = ('{"status":"success","data":{"tunnels":[{"id":"t-9","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"' + $agent + '","config_data":{"fields":[{"name":"local_port","value":"19132"}]}}}}]}}') })
Set-ApiAddress $h.Address
$r = Invoke-ChildScript '-Operation Tunnel'
$record = @(Stop-HttpServer $h)
$d = Read-InternetState
Check ($r.Code -eq 0 -and $d.TunnelId -ceq 't-9' -and $d.AgentId -ceq $agent -and $null -eq $d.RejectionMessage -and $null -eq $d.Rejected) ('Tunel end to end: existing tunnel -> exit 0, TunelId saved (' + $r.Ms + ' ms)')
Check ($record.Count -eq 2 -and $record[0].Headers -match '^POST /v1/agents/rundata ' -and $record[1].Headers -match '^POST /v1/tunnels/list ' -and $record[1].Headers -match ('(?m)^Authorization: Agent-Key ' + ('cd' * 32) + '$')) 'Tunel end to end: rundata fallback then tunnels/list, with the Agent-Key header'
$h = Start-HttpServer @(
  @{ Status = 'HTTP/1.1 200 OK'; Body = $rundata },
  @{ Status = 'HTTP/1.1 200 OK'; Body = '{"status":"success","data":{"tunnels":[]}}' },
  @{ Status = 'HTTP/1.1 400 Bad Request'; Body = '{"status":"fail","data":"RequiresVerifiedAccount"}' })
Set-ApiAddress $h.Address
Remove-Item -LiteralPath $InternetFile -Force -ErrorAction SilentlyContinue
$r = Invoke-ChildScript '-Operation Tunnel'
$record = @(Stop-HttpServer $h)
$d = Read-InternetState
Check ($r.Code -eq 2 -and $d.Rejected -and $d.RejectionMessage -ceq "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın." -and $record.Count -eq 3 -and $record[2].Headers -match '^POST /v1/tunnels/create ') 'Tunel end to end: create refused -> exit 2, Reddedildi + RedMesaji'
Check ((Get-LogText) -notmatch ('cd' * 32)) 'secret not in internet.log (end to end)'
[IO.File]::WriteAllText($commonPath, $commonText, (New-Object Text.UTF8Encoding($true)))

# ---- dot-source safety in a fresh process ----
Remove-Item -LiteralPath $dataPath -Recurse -Force
$code = ". '" + $SetupScript + "' -Operation Reset; [bool](Get-Command Invoke-TunnelOperation -ErrorAction SilentlyContinue); Test-Path -LiteralPath '" + $dataPath + "'; `$m = `$null; [Threading.Mutex]::TryOpenExisting('" + $InternetMutexName + "', [ref]`$m)"
$outputText = @(& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -Command $code)
Check ($outputText.Count -eq 3 -and $outputText[0] -eq 'True' -and $outputText[1] -eq 'False' -and $outputText[2] -eq 'False') ('dot-sourcing (even with -Islem) only defines functions: ' + ($outputText -join ','))
Check (-not (Test-Path -LiteralPath $dataPath)) 'dot-sourcing created no files'

Write-Outcome

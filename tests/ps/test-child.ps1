# internet.ps1 run as a real child process (scratch copy): command line, exit codes, mutex, iptal marker, dot-source safety.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'cocuk'
. (Join-Path $sahteYon 'internet.ps1')
$betik = Join-Path $sahteYon 'internet.ps1'

function Cocuk([string]$argumanlar, [int]$zamanAsimi = 90000) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo((Join-Path $PSHOME 'powershell.exe'))
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $betik + '" ' + $argumanlar
  $psi.UseShellExecute = $false
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardOutput = $true
  $psi.CreateNoWindow = $true
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $p = [System.Diagnostics.Process]::Start($psi)
  $out = $p.StandardOutput.ReadToEndAsync()
  $err = $p.StandardError.ReadToEndAsync()
  if (-not $p.WaitForExit($zamanAsimi)) { $p.Kill(); throw ('child timed out: ' + $argumanlar) }
  $p.WaitForExit()
  $sw.Stop()
  return @{ Code = $p.ExitCode; Cikti = $out.Result; Hata = $err.Result; Ms = $sw.ElapsedMilliseconds }
}
function Mutex-Var { $m = $null; if ([Threading.Mutex]::TryOpenExisting($InternetMutexName, [ref]$m)) { $m.Dispose(); return $true }; return $false }
function Kurulum { [IO.File]::ReadAllText($SetupFile, [Text.Encoding]::UTF8) | ConvertFrom-Json }
function LogMetni { if (Test-Path -LiteralPath $InternetLogFile) { [IO.File]::ReadAllText($InternetLogFile, [Text.Encoding]::UTF8) } else { '' } }

# ---- usage errors ----
$r = Cocuk ''
Kontrol ($r.Code -eq 1 -and $r.Hata -match 'Kullan.{1,2}m: internet\.ps1 -Operation Download\|Link\|Reset\|Tunnel' -and -not (Test-Path -LiteralPath $veriYolu)) ('no -Islem -> exit 1 + usage on stderr, nothing created (' + $r.Ms + ' ms)')
$r = Cocuk '-Operation None'
Kontrol ($r.Code -eq 1 -and $r.Hata -match 'Kullan.{1,2}m:' -and -not (Test-Path -LiteralPath $veriYolu)) 'unknown -Islem -> exit 1'

# ---- another setup operation holds the mutex ----
$yeni = $false
$m = New-Object System.Threading.Mutex($true, $InternetMutexName, [ref]$yeni)
$r1 = Cocuk '-Operation Reset'
$r2 = Cocuk '-Operation Download'
$r3 = Cocuk '-Operation Tunnel'
$m.ReleaseMutex(); $m.Dispose()
Kontrol ($yeni -and $r1.Code -eq 3 -and $r2.Code -eq 3 -and -not (Test-Path -LiteralPath $SetupFile)) 'mutex held -> Sifirla/Indir exit 3, kurulum.json not written'
Kontrol ($r3.Code -eq 1 -and (LogMetni) -match '\[Tunnel\] Başka bir internet işlemi sürüyor; tünel denetimi ertelendi\.' -and -not (Test-Path -LiteralPath $InternetFile)) 'mutex held -> Tunel exit 1, logged, internet.json not written'
Kontrol (-not (Mutex-Var)) 'mutex free again'

# ---- Sifirla: stale iptal marker removed, files deleted, mutex released ----
New-Item -ItemType Directory -Path $veriYolu -Force | Out-Null
[IO.File]::WriteAllText($InternetCancelFile, '')
Write-SecretKey ('cd' * 32)
Write-InternetState (New-InternetState)
$r = Cocuk '-Operation Reset'
$k = Kurulum
Kontrol ($r.Code -eq 0 -and $k.Operation -ceq 'reset' -and $k.Stage -ceq 'done' -and $k.Pid -gt 0 -and $k.Pid -ne $PID) ('Sifirla -> exit 0, kurulum.json tamam from the child (' + $r.Ms + ' ms)')
Kontrol (-not (Test-Path -LiteralPath $InternetCancelFile) -and -not (Test-Path -LiteralPath $PlayitToml) -and -not (Test-Path -LiteralPath $InternetFile) -and -not (Mutex-Var)) 'Sifirla: iptal marker, key and internet.json gone; mutex released'
Kontrol ((LogMetni) -match '\[Reset\] Başladı\.' -and (LogMetni) -match '\[Reset\] Bitti \(çıkış kodu 0\)\.' -and $r.Cikti.Trim() -eq '') 'Sifirla: log tagged [Sifirla], nothing on stdout'

# ---- Tunel: preflights, never writes kurulum.json ----
$kurulumOnce = [IO.File]::ReadAllText($SetupFile)
$r = Cocuk '-Operation Tunnel'
$d = Read-InternetState
Kontrol ($r.Code -eq 1 -and $d.RejectionMessage -ceq 'playit kurulumu tamamlanmamış; panelden tamamlayın.' -and $null -eq $d.Rejected -and $d.LastAttempt) 'Tunel without playit.toml -> exit 1, RedMesaji kurulum text'
Write-SecretKey ('cd' * 32)
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=raknet`r`n", (New-Object Text.UTF8Encoding($false)))
$r = Cocuk '-Operation Tunnel'
Kontrol ($r.Code -eq 1 -and (Read-InternetState).RejectionMessage -ceq 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).') 'Tunel with transport=raknet -> exit 1'
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`n", (New-Object Text.UTF8Encoding($false)))
$r = Cocuk '-Operation Tunnel'
Kontrol ($r.Code -eq 1 -and (Read-InternetState).RejectionMessage -ceq "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin.") ('Tunel: no playitd pipe, API unreachable (closed localhost port) -> exit 1 network text (' + $r.Ms + ' ms)')
Kontrol ([IO.File]::ReadAllText($SetupFile) -ceq $kurulumOnce) 'Tunel never touches kurulum.json'
Kontrol ((LogMetni) -notmatch ('cd' * 32)) 'secret not in internet.log'

# ---- Bagla / Indir from the command line ----
$r = Cocuk '-Operation Link'
Kontrol ($r.Code -eq 1 -and (Kurulum).Operation -ceq 'link' -and (Kurulum).Message -ceq 'Önce playit aracını indirin.') 'Bagla without playitd.exe -> exit 1'
$r = Cocuk '-Operation download'
Kontrol ($r.Code -eq 1 -and (Kurulum).Operation -ceq 'download' -and (Kurulum).Stage -ceq 'error' -and (Kurulum).Message -ceq 'playit aracı indirilemedi; internet bağlantısını denetleyip yeniden deneyin.' -and -not (Test-Path -LiteralPath $PlayitExe) -and @(Get-ChildItem -LiteralPath $PlayitDir -Filter '*.part' -ErrorAction SilentlyContinue).Count -eq 0) ('Indir (lowercase -Islem accepted) with the URL on a closed localhost port -> exit 1 (' + $r.Ms + ' ms)')
Kontrol ((LogMetni) -match '\[Download\] Başladı\.' -and -not (Mutex-Var)) 'Indir logged with its tag; mutex released'

# ---- Tunel exit codes 0 and 2 end to end: the copy's API base is pointed at a fake loopback HTTP server ----
. (Join-Path $PSScriptRoot 'helpers.ps1')
$ortakYol = Join-Path $sahteYon 'common.ps1'
$ortakMetni = [IO.File]::ReadAllText($ortakYol, [Text.Encoding]::UTF8)
$apiSatiri = "'http://127.0.0.1:" + $kapaliPort + "'"
if (-not $ortakMetni.Contains($apiSatiri)) { throw 'API line not found in the copy' }
$ajan = '0a1b2c3d-1111-2222-3333-444455556666'
$rundata = '{"status":"success","data":{"agent_id":"' + $ajan + '","permissions":{"is_self_managed":true}}}'
function Api-Yonlendir([string]$address) { [IO.File]::WriteAllText($ortakYol, $ortakMetni.Replace($apiSatiri, "'" + $address + "'"), (New-Object Text.UTF8Encoding($true))) }
Remove-Item -LiteralPath $InternetFile -Force -ErrorAction SilentlyContinue
$h = Http-Sunucu-Baslat @(
  @{ Status = 'HTTP/1.1 200 OK'; Govde = $rundata },
  @{ Status = 'HTTP/1.1 200 OK'; Govde = ('{"status":"success","data":{"tunnels":[{"id":"t-9","tunnel_type":"nethernet-with-signaling","origin":{"type":"agent","details":{"agent_id":"' + $ajan + '","config_data":{"fields":[{"name":"local_port","value":"19132"}]}}}}]}}') })
Api-Yonlendir $h.Address
$r = Cocuk '-Operation Tunnel'
$record = @(Http-Sunucu-Bitir $h)
$d = Read-InternetState
Kontrol ($r.Code -eq 0 -and $d.TunnelId -ceq 't-9' -and $d.AgentId -ceq $ajan -and $null -eq $d.RejectionMessage -and $null -eq $d.Rejected) ('Tunel end to end: existing tunnel -> exit 0, TunelId saved (' + $r.Ms + ' ms)')
Kontrol ($record.Count -eq 2 -and $record[0].Basliklar -match '^POST /v1/agents/rundata ' -and $record[1].Basliklar -match '^POST /v1/tunnels/list ' -and $record[1].Basliklar -match ('(?m)^Authorization: Agent-Key ' + ('cd' * 32) + '$')) 'Tunel end to end: rundata fallback then tunnels/list, with the Agent-Key header'
$h = Http-Sunucu-Baslat @(
  @{ Status = 'HTTP/1.1 200 OK'; Govde = $rundata },
  @{ Status = 'HTTP/1.1 200 OK'; Govde = '{"status":"success","data":{"tunnels":[]}}' },
  @{ Status = 'HTTP/1.1 400 Bad Request'; Govde = '{"status":"fail","data":"RequiresVerifiedAccount"}' })
Api-Yonlendir $h.Address
Remove-Item -LiteralPath $InternetFile -Force -ErrorAction SilentlyContinue
$r = Cocuk '-Operation Tunnel'
$record = @(Http-Sunucu-Bitir $h)
$d = Read-InternetState
Kontrol ($r.Code -eq 2 -and $d.Rejected -and $d.RejectionMessage -ceq "playit.gg hesabınızın e-posta adresi doğrulanmamış. playit.gg'nin gönderdiği e-postadaki bağlantıyla doğrulayıp 'Yeniden dene'ye basın." -and $record.Count -eq 3 -and $record[2].Basliklar -match '^POST /v1/tunnels/create ') 'Tunel end to end: create refused -> exit 2, Reddedildi + RedMesaji'
Kontrol ((LogMetni) -notmatch ('cd' * 32)) 'secret not in internet.log (end to end)'
[IO.File]::WriteAllText($ortakYol, $ortakMetni, (New-Object Text.UTF8Encoding($true)))

# ---- dot-source safety in a fresh process ----
Remove-Item -LiteralPath $veriYolu -Recurse -Force
$code = ". '" + $betik + "' -Operation Reset; [bool](Get-Command Invoke-TunnelOperation -ErrorAction SilentlyContinue); Test-Path -LiteralPath '" + $veriYolu + "'; `$m = `$null; [Threading.Mutex]::TryOpenExisting('" + $InternetMutexName + "', [ref]`$m)"
$cikti = @(& (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -Command $code)
Kontrol ($cikti.Count -eq 3 -and $cikti[0] -eq 'True' -and $cikti[1] -eq 'False' -and $cikti[2] -eq 'False') ('dot-sourcing (even with -Islem) only defines functions: ' + ($cikti -join ','))
Kontrol (-not (Test-Path -LiteralPath $veriYolu)) 'dot-sourcing created no files'

Sonuc-Yaz

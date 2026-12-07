# Host (server-host.ps1, scratch copy) functions with stubbed process/IPC/durum I/O. The host itself never runs.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'host'
. (Join-Path $sahteYon 'internet.ps1')
if ($InternetDataDir -ne $veriYolu) { throw 'scratch data folder not in use' }

# Every function of the host, without its main code.
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $sahteYon 'server-host.ps1'), [ref]$t, [ref]$e)
Kontrol (@($e).Count -eq 0) 'host copy parses'
$fonksiyonlar = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)
foreach ($f in $fonksiyonlar) { . ([scriptblock]::Create($f.Extent.Text)) }
# The host's own top-level state initialization (assignments before the main try), evaluated as written.
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst]) {
    $sol = $s.Left.Extent.Text
    if ($sol -in '$created', '$mutex', '$ErrorActionPreference') { continue }
    . ([scriptblock]::Create($s.Extent.Text))
  }
}
Kontrol ($script:playitAgainCount -eq 0 -and $script:internetLastPoll -eq [datetime]::MinValue -and $script:tunnelForce -eq $false -and $null -eq $script:playit) 'host state initialized from its own assignments'
$script:internetLoaded = $true   # the host's try { . internet.ps1 } succeeded

# ---- stubs (process start, IPC, BDS stdin, durum.json) ----
$script:sira = New-Object System.Collections.Generic.List[string]
$script:hamlar = New-Object System.Collections.Generic.List[string]
$script:durumJsonlari = New-Object System.Collections.Generic.List[string]
$script:sahteNo = 100
function Sahte-Surec {
  $script:sahteNo++
  $o = [pscustomobject]@{ Id = $script:sahteNo; HasExited = $false; ExitCode = 0; Olduruldu = $false; Beklemeler = (New-Object System.Collections.Generic.List[int]); Atildi = $false; BeklemeHata = $false }
  $o | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param([int]$ms) if ($this.BeklemeHata) { throw 'bekleme hatasi' }; $this.Beklemeler.Add($ms); return [bool]$this.HasExited }
  $o | Add-Member -MemberType ScriptMethod -Name Kill -Value { $this.Olduruldu = $true; $this.HasExited = $true; $this.ExitCode = -1 }
  $o | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Atildi = $true }
  return $o
}
$script:gercekTunelBaslat = ${function:Start-TunnelProcess}
$script:gercekIcYaz = ${function:Write-InternetState}
function Start-PlayitProcess { if ($script:baslatHata) { throw $script:baslatHata }; $script:baslatSayisi++; $script:sonSahte = Sahte-Surec; $script:sira.Add('playit:basla'); return $script:sonSahte }
function Start-TunnelProcess { if ($script:tunelHata) { throw $script:tunelHata }; $script:tunelSayisi++; $script:sonTunel = Sahte-Surec; $script:sira.Add('tunel:basla'); return $script:sonTunel }
function Get-PlayitState { if ($script:pdHata) { throw $script:pdHata }; $script:sira.Add('ipc:get_state'); return $script:playitState }
function Invoke-PlayitIpc([string]$type) { $script:sira.Add('ipc:' + $type); if ($type -eq 'stop' -and $script:ipcStopKabul -and $script:sonSahte) { $script:sonSahte.HasExited = $true }; return $null }
function Stop-PlayitLeftovers([int]$waitMs = 5000) { $script:artikCagri++; return $script:artikSayisi }
function Send-ServerInputRaw([string]$command) { $script:hamlar.Add($command); $script:sira.Add('bds:' + $command) }
function Write-Status($d) {
  if ($script:durumYazHata) { throw 'disk dolu' }
  $script:durumYazma++
  $j = ConvertTo-Json -InputObject $d -Depth 5
  $script:durumJsonlari.Add($j)
  $script:sira.Add('durum:' + [string]$d.Internet.Status)
}
function Write-InternetState($d) { $script:icYazma++; & $script:gercekIcYaz $d }
function Get-LocalIPs { '192.168.1.10' }

function Mesajlar { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
function Mesaj-Sayisi([string]$m) { @(Mesajlar | Where-Object { $_ -ceq $m }).Count }
function Ib { $status.Internet }
$ajan = '0a1b2c3d-1111-2222-3333-444455556666'
function Pd([string]$d, $tunnels = @(), $bekleyen = @(), $warnings = @(), $agentId = $ajan) { @{ Status = $d; Tunnels = @($tunnels); Pending = @($bekleyen); Warnings = @($warnings); AgentId = $agentId; Error = $null } }
function Tunel([string]$id, [string]$address, [string]$target = '127.0.0.1:19132', [bool]$kapali = $false, $reason = $null) { [pscustomobject]@{ id = $id; display_address = $address; destination = $target; is_disabled = $kapali; disabled_reason = $reason } }
function Yokla { $errorRecord = $null; try { Invoke-InternetPoll $true } catch { $errorRecord = $_ }; if ($errorRecord) { Kontrol $false ('Internet-Yokla threw: ' + $errorRecord) } }
function Ic-Yaz([hashtable]$alanlar) { $inner = New-InternetState; foreach ($k in $alanlar.Keys) { $inner[$k] = $alanlar[$k] }; & $script:gercekIcYaz $inner }
function Yeni-Durum { [ordered]@{ HostPid = 1; ServerPid = 2; Status = 'starting'; Log = 'x'; Start = 'x'; Ready = $null; Version = '1'; World = 'd'; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 60; IdleSince = $null; Internet = (New-InternetStatus); PreviousPlan = $null; PreviousLidAc = $null } }
function Host-Sifirla([bool]$internetAcik) {
  $script:playit = $null; $script:playitStderr = $null; $script:playitError = $null; $script:playitStart = $null; $script:playitLastIpc = $null
  $script:playitAgainCount = 0; $script:playitAgainTime = $null; $script:internetLastPoll = [datetime]::MinValue; $script:internetAgentId = $null
  $script:lastAddress = $null; $script:tunnelProcess = $null; $script:tunnelStart = $null; $script:tunnelLastAttempt = $null; $script:tunnelForce = $false
  $script:writer = New-Object System.IO.StringWriter
  $script:sira.Clear(); $script:hamlar.Clear()
  $script:baslatSayisi = 0; $script:tunelSayisi = 0; $script:artikCagri = 0; $script:artikSayisi = 0; $script:durumYazma = 0; $script:icYazma = 0
  $script:sonSahte = $null; $script:sonTunel = $null; $script:ipcStopKabul = $true; $script:playitState = $null; $script:pdHata = $null; $script:baslatHata = $null; $script:tunelHata = $null; $script:durumYazHata = $false
  $script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $true; WelcomeText = $DefaultWelcome; InternetEnabled = $internetAcik; PhoneAccess = $false }
  $script:shutdown = $null
  $script:status = Yeni-Durum
  $script:playerDetails = [ordered]@{}
  $script:idleSince = $null
  if (Test-Path -LiteralPath $InternetFile) { Remove-Item -LiteralPath $InternetFile -Force }
}
$script:p = [pscustomobject]@{ HasExited = $false }
$script:shutdown = $null
$script:status = $null

# Install-like scratch files: playitd.exe (dummy), key, server.properties.
New-Item -ItemType Directory -Path $PlayitDir -Force | Out-Null
[IO.File]::WriteAllBytes($PlayitExe, [byte[]](1, 2, 3))
$gizli = -join (1..32 | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
Write-SecretKey $gizli
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`nlevel-name=Test`r`nallow-list=true`r`n", (New-Object Text.UTF8Encoding($false)))
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue

$T = @{
  kurulum  = 'playit kurulumu tamamlanmamış; panelden tamamlayın.'
  gecersiz = "playit bağlantısı artık geçerli değil (bu bilgisayar playit.gg hesabından silinmiş olabilir). Panelde 'Bağlantıyı kaldır', ardından 'playit.gg hesabına bağla' ile yeniden bağlayın."
  sinir    = 'playit.gg hesabınızdaki ajan sınırı dolu. playit.gg/account/agents sayfasından kullanmadığınız kayıtları silin.'
  premium  = 'playit.gg bu tünel için ücretli plan istiyor.'
  ag       = "playit.gg'ye ulaşılamadı; internet bağlantısını denetleyin."
  baglan   = "playit.gg'ye bağlanılıyor…"
  tasima   = 'Bu sunucu ayarıyla internetten katılım çalışmaz (server.properties: transport=nethernet olmalı).'
  izin     = "İnternetten katılım için önce 'İzinli oyuncular' listesini açın ve en az bir oyuncu ekleyin."
  site     = "Tüneli playit.gg sitesinden oluşturun: açılan sayfada Minecraft Bedrock > 'Bedrock Dedicated Server' seçip yerel bağlantı noktasını 19132 yapın. Oluşunca adres burada kendiliğinden görünür."
}
$hazir = '[2026-12-06 10:00:00:000 INFO] Server started.'

# ================= S1: InternetAcik = false -> nothing internet-related happens =================
Host-Sifirla $false
Receive-ServerLine $hazir
Kontrol ($status.Status -ceq 'running' -and $script:durumYazma -eq 1 -and (Ib).Status -ceq 'off' -and $script:baslatSayisi -eq 0 -and $script:artikCagri -eq 0) 'off: Server started -> one durum write, Internet kapali, playit not started'
Yokla; Yokla
Reset-InternetRetry
Kontrol (-not ($script:sira -contains 'ipc:get_state') -and $script:durumYazma -eq 1 -and @(Mesajlar | Where-Object { $_ -match 'playit|İnternet' }).Count -eq 0) 'off: polls and __INTERNET_YENIDEN__ do nothing, nothing logged'
$k = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $k; Step-ServerShutdown $k; Step-ServerShutdown $k
Kontrol ($k.Stage -ceq 'wait' -and $script:hamlar -contains 'stop' -and $script:durumYazma -eq 2 -and (Ib).Status -ceq 'off' -and -not ($script:sira -contains 'ipc:stop')) 'off: shutdown sends stop, no IPC, no extra durum write'

# ================= S2: on, setup incomplete =================
Host-Sifirla $true
Remove-Item -LiteralPath $PlayitToml -Force
Receive-ServerLine $hazir
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.kurulum -and $null -eq (Ib).Address -and (Ib).Port -eq 19132 -and $script:baslatSayisi -eq 0 -and $script:durumYazma -eq 2) 'setup missing -> Internet hata with the contract text'
Kontrol ((Mesaj-Sayisi ('İnternetten katılım başlatılamadı: ' + $T.kurulum)) -eq 1) 'setup missing logged once'
Yokla; Yokla; Yokla
Kontrol ($script:baslatSayisi -eq 0 -and $script:durumYazma -eq 2 -and (Mesaj-Sayisi ('İnternetten katılım başlatılamadı: ' + $T.kurulum)) -eq 1) 'polls do not retry or re-log while setup is missing'
Write-SecretKey $gizli
[IO.File]::WriteAllText($PropertiesFile, "transport=raknet`r`nallow-list=true`r`n", (New-Object Text.UTF8Encoding($false)))
Reset-InternetRetry
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.tasima -and $script:baslatSayisi -eq 0) 'transport preflight in the host -> hata, not started'
# ps-4: allow-list must be exactly 'true' in server.properties, otherwise playitd is not started
foreach ($al in @('allow-list=false', '', 'allow-list=True', 'allow-list=yes')) {
  [IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`n" + $al + "`r`n", (New-Object Text.UTF8Encoding($false)))
  Reset-InternetRetry
  Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.izin -and $script:baslatSayisi -eq 0) ("ps-4: '" + $al + "' -> hata with the allow-list text, playitd not started")
}
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`nlevel-name=Test`r`nallow-list=true`r`n", (New-Object Text.UTF8Encoding($false)))
Reset-InternetRetry
Kontrol ($script:baslatSayisi -eq 1 -and (Ib).Status -ceq 'connecting' -and (Mesaj-Sayisi 'İnternetten katılım yeniden deneniyor.') -eq 6) 'retry after setup completed -> started'

# ================= S3/S4: start, running, address =================
Host-Sifirla $true
Receive-ServerLine $hazir
Kontrol ($script:baslatSayisi -eq 1 -and $script:artikCagri -eq 1 -and $null -ne $script:playit -and (Ib).Status -ceq 'connecting' -and (Ib).Message -ceq $T.baglan -and $script:durumYazma -eq 2) 'Server started + on -> leftovers stopped, playitd started, baslatiliyor'
Kontrol ((Mesaj-Sayisi 'İnternetten katılım başlatılıyor (playit).') -eq 1 -and (Test-Path -LiteralPath $InternetLogsDir)) 'start logged; log folder created'
Kontrol (($script:sira -join ',') -ceq 'durum:off,playit:basla,durum:connecting') ('order: ' + ($script:sira -join ','))
$script:playitState = Pd 'starting'
Yokla
Kontrol ($script:durumYazma -eq 2 -and $script:internetAgentId -ceq $ajan) 'starting -> unchanged, no durum write'
$t1 = Tunel 't-1' 'abc.gl.joinmc.link:19132'
Ic-Yaz @{ AgentId = $ajan; TunnelId = 't-1' }
$script:playitState = Pd 'running' @($t1)
Yokla
Kontrol ((Ib).Status -ceq 'on' -and (Ib).Address -ceq 'abc.gl.joinmc.link' -and (Ib).Port -eq 19132 -and $null -eq (Ib).Message -and $null -eq (Ib).WebsiteLink -and $script:durumYazma -eq 3) 'running + tunnel -> acik, host without :port'
Kontrol ((Mesaj-Sayisi 'İnternetten katılım açık: abc.gl.joinmc.link (bağlantı noktası 19132).') -eq 1) 'address logged'
$inner = Read-InternetState
Kontrol ($script:icYazma -eq 1 -and $inner.LastAddress -ceq 'abc.gl.joinmc.link' -and $inner.LastAddressTime -match '^\d{4}-\d\d-\d\dT' -and $inner.TunnelId -ceq 't-1' -and $script:tunelSayisi -eq 0) 'internet.json SonAdres/SonAdresZamani written, TunelId kept, no child'
Yokla; Yokla
Kontrol ($script:durumYazma -eq 3 -and $script:icYazma -eq 1 -and (Mesaj-Sayisi 'İnternetten katılım açık: abc.gl.joinmc.link (bağlantı noktası 19132).') -eq 1) 'same state -> no durum write, no internet.json write, no new log'
$script:playitState = Pd 'running' @($t1) @() @([pscustomobject]@{ priority = 'Low'; message = 'az' }, [pscustomobject]@{ priority = 'High'; message = 'Bakım var' })
Yokla
Kontrol ((Ib).Status -ceq 'on' -and (Ib).Message -ceq 'Bakım var' -and $script:durumYazma -eq 4) 'High notice -> Mesaj'
$script:playitState = Pd 'running' @((Tunel 't-1' 'abc.gl.joinmc.link' '127.0.0.1:19140'))
Yokla
Kontrol ((Ib).Status -ceq 'on' -and (Ib).Message -ceq "Tünelin yerel bağlantı noktası (19140) sunucununkiyle (19132) aynı değil; playit.gg'de tüneli düzenleyin.") 'tunnel found by TunelId but other local port -> warning'
$script:playitState = Pd 'running' @((Tunel 'T-1' 'xyz.gl.joinmc.link:7'))
Yokla
Kontrol ((Ib).Address -ceq 'xyz.gl.joinmc.link' -and (Mesaj-Sayisi 'İnternetten katılım açık: xyz.gl.joinmc.link (bağlantı noktası 19132).') -eq 1 -and (Read-InternetState).LastAddress -ceq 'xyz.gl.joinmc.link' -and $script:icYazma -eq 2) 'address change -> logged once more, internet.json updated'
$script:playitState = Pd 'running' @((Tunel 't-1' 'xyz.gl.joinmc.link' '127.0.0.1:19132' $true 'Abuse'))
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'playit.gg tüneli devre dışı: Abuse' -and $null -eq (Ib).Address) 'disabled tunnel -> hata with reason'
$script:playitState = Pd 'running' @((Tunel 't-1' 'xyz.gl.joinmc.link' '127.0.0.1:19132' $true $null))
Yokla
Kontrol ((Ib).Message -ceq 'playit.gg tüneli devre dışı: neden bildirilmedi') 'disabled without reason'
$script:playitState = Pd 'running' @((Tunel 't-1' ''))
Yokla
Kontrol ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel hazırlanıyor…') 'tunnel without address yet -> baslatiliyor'

# ================= S5: pending / missing tunnel -> Tunel child =================
Remove-Item -LiteralPath $InternetFile -Force
Ic-Yaz @{ AgentId = $ajan; TunnelId = 'p-1' }
$script:playitState = Pd 'running' @() @([pscustomobject]@{ id = 'p-1'; status_msg = 'allocating' })
Yokla
Kontrol ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel hazırlanıyor: allocating' -and $script:tunelSayisi -eq 0) 'our pending tunnel (TunelId) -> status_msg, no child'
Remove-Item -LiteralPath $InternetFile -Force
$script:playitState = Pd 'running' @() @([pscustomobject]@{ id = 'p-9'; status_msg = 'allocating' })
Yokla
Kontrol ($script:tunelSayisi -eq 1 -and (Ib).Message -ceq 'Tünel oluşturuluyor…') 'ps-24: TunelId unknown + someone''s pending tunnel -> not ours, Tunel child started'
$script:playitState = Pd 'running'
Yokla
Kontrol ($script:tunelSayisi -eq 1 -and (Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel oluşturuluyor…' -and (Mesaj-Sayisi 'Tünel denetleniyor (playit.gg).') -eq 1) 'no tunnel -> Tunel child started'
Yokla; Yokla
Kontrol ($script:tunelSayisi -eq 1 -and (Ib).Message -ceq 'Tünel oluşturuluyor…') 'child running -> no second child'
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 0
Yokla
Kontrol ((Mesaj-Sayisi 'Tünel hazır; adres bekleniyor.') -eq 1 -and $null -eq $script:tunnelProcess -and $script:sonTunel.Atildi -and $script:tunelSayisi -eq 1 -and (Ib).Message -ceq 'Tünel hazırlanıyor…') 'child exit 0 -> waits for the address, no new child within 60 s'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Yokla
Kontrol ($script:tunelSayisi -eq 2) 'after 60 s -> next attempt'
Ic-Yaz @{ AgentId = $ajan; Rejected = (Get-Date).ToString('s'); RejectionMessage = $T.premium; LastAttempt = (Get-Date).ToString('s'); WebsiteRequired = $true }
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 2
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.premium -and (Ib).WebsiteLink -ceq ('https://playit.gg/account/setup/new-tunnel?agent_id=' + $ajan)) ('child exit 2 -> hata, RedMesaji, website link with agent_id: ' + (Ib).WebsiteLink)
$script:internetAgentId = $null
Kontrol ((Get-TunnelSiteLink @{ WebsiteRequired = $true; AgentId = 'x&y=1' }) -ceq 'https://playit.gg/account/setup/new-tunnel' -and $null -eq (Get-TunnelSiteLink @{ WebsiteRequired = $false; AgentId = $ajan }) -and (Get-TunnelSiteLink @{ WebsiteRequired = $true; AgentId = $ajan }) -ceq ('https://playit.gg/account/setup/new-tunnel?agent_id=' + $ajan)) 'website link: internet.json AgentId fallback; non-UUID id not put into the URL'
$script:internetAgentId = $ajan
Kontrol ((Mesaj-Sayisi ('Tünel oluşturulamadı: ' + $T.premium)) -eq 1) 'refusal logged'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Yokla; Yokla
Kontrol ($script:tunelSayisi -eq 2 -and (Ib).Status -ceq 'error' -and (Ib).WebsiteLink) 'within 30 min of the refusal -> no new attempt'
Reset-InternetRetry
Kontrol ($script:tunelSayisi -eq 3 -and (Ib).Status -ceq 'connecting' -and $null -eq (Ib).WebsiteLink -and -not $script:tunnelForce) '__INTERNET_YENIDEN__ -> immediate new attempt despite the refusal'
Ic-Yaz @{ AgentId = $ajan; RejectionMessage = 'eski kayıt'; LastAttempt = (Get-Date).AddHours(-1).ToString('s') }
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 1
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'Tünel hazırlanamadı; biraz sonra yeniden denenecek.' -and (Mesaj-Sayisi 'WARNING: tünel hazırlanamadı (çıkış kodu 1): Tünel hazırlanamadı; biraz sonra yeniden denenecek.') -eq 1) 'exit 1 with a stale internet.json -> generic message'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Yokla
Ic-Yaz @{ AgentId = $ajan; RejectionMessage = $T.ag; LastAttempt = (Get-Date).ToString('s') }
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 1
Yokla
Kontrol ($script:tunelSayisi -eq 4 -and (Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.ag -and $null -eq (Ib).WebsiteLink) 'exit 1 with this attempt''s RedMesaji -> that message, no link'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Yokla
$uzun = $script:sonTunel
$script:tunnelStart = (Get-Date).AddMinutes(-6)
Yokla
Kontrol ($script:tunelSayisi -eq 5 -and $uzun.Olduruldu -and $null -eq $script:tunnelProcess -and (Ib).Message -ceq $T.ag -and (Mesaj-Sayisi 'WARNING: tünel denetimi 5 dakikada bitmedi; durduruldu.') -eq 1) 'child running > 5 min -> killed, hata'
$script:playitState = Pd 'running' @((Tunel 'n-1' 'yeni.gl.joinmc.link:19132'))
Yokla
Kontrol ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel denetleniyor…' -and $script:tunelSayisi -eq 5) 'ps-23: destination-only match within 60 s of the last attempt -> not shown as acik, waits'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Ic-Yaz @{ AgentId = $ajan; Rejected = (Get-Date).ToString('s'); RejectionMessage = $T.premium; LastAttempt = (Get-Date).ToString('s') }
Yokla
Kontrol ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel denetleniyor…' -and $script:tunelSayisi -eq 6 -and $script:toVerifyTunnel -ceq 'n-1' -and (Mesaj-Sayisi 'Tünel türü denetleniyor (playit.gg).') -eq 1 -and $null -eq (Read-InternetState).TunnelId) 'ps-23: website tunnel (destination only) -> Tunel child verifies its type (30-min refusal wait skipped), TunelId not adopted'
Yokla
Kontrol ($script:tunelSayisi -eq 6 -and (Ib).Message -ceq 'Tünel denetleniyor…') 'ps-23: one verification child at a time'
Ic-Yaz @{ AgentId = $ajan; TunnelId = 'n-1'; LastAttempt = (Get-Date).ToString('s') }
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 0
Yokla
Kontrol ((Ib).Status -ceq 'on' -and (Ib).Address -ceq 'yeni.gl.joinmc.link' -and $null -eq (Ib).WebsiteLink -and (Mesaj-Sayisi 'Tünel doğrulandı.') -eq 1 -and $null -eq $script:toVerifyTunnel) 'ps-23: child saved the same id -> verified, acik'
# a website tunnel of another type: the child finds no nethernet tunnel with that id
Remove-Item -LiteralPath $InternetFile -Force
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
$script:playitState = Pd 'running' @((Tunel 'r-1' 'raknet.gl.joinmc.link:4567'))
Yokla
Kontrol ($script:tunelSayisi -eq 7 -and $script:toVerifyTunnel -ceq 'r-1') 'ps-23: other destination-only tunnel -> verification child'
Ic-Yaz @{ AgentId = $ajan; TunnelId = 'c-1'; LastAttempt = (Get-Date).ToString('s') }
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 0
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq ("playit.gg'deki tünel bu sunucuya uygun değil ya da doğrulanamadı. " + $T.site) -and (Ib).WebsiteLink -ceq ('https://playit.gg/account/setup/new-tunnel?agent_id=' + $ajan) -and $null -eq (Ib).Address -and $script:rejectedTunnels.Contains('r-1')) 'ps-23: child saved another id -> that tunnel rejected: hata + website link, never acik'
$script:playitState = Pd 'running' @((Tunel 'r-1' 'raknet.gl.joinmc.link:4567')) @([pscustomobject]@{ id = 'c-1'; status_msg = 'allocating' })
Yokla
Kontrol ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel hazırlanıyor: allocating') 'ps-23: our new tunnel still pending -> its status, not the rejected one'
$script:playitState = Pd 'running' @((Tunel 'r-1' 'raknet.gl.joinmc.link:4567'), (Tunel 'c-1' 'dogru.gl.joinmc.link:19132'))
Yokla
Kontrol ((Ib).Status -ceq 'on' -and (Ib).Address -ceq 'dogru.gl.joinmc.link') 'ps-23: our tunnel (TunelId) is used once it is up'
Remove-Item -LiteralPath $InternetFile -Force
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
$script:playitState = Pd 'running' @((Tunel 'r-2' 'x.gl.joinmc.link:1'))
Yokla
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 1
Yokla
Yokla
Kontrol ((Ib).Status -ceq 'error' -and $script:rejectedTunnels.Contains('r-2') -and $script:tunelSayisi -eq 8) 'ps-23: verification failed (exit 1) -> rejected, no new child'
Reset-InternetRetry
Kontrol ($script:rejectedTunnels.Count -eq 0 -and $script:tunelSayisi -eq 9 -and $script:toVerifyTunnel -ceq 'r-2') 'ps-23: Yeniden dene clears the rejected set and verifies again'
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 1
Yokla
Ic-Yaz @{ AgentId = $ajan; TunnelId = 'n-1'; LastAddress = 'yeni.gl.joinmc.link' }
$script:playitState = Pd 'running' @((Tunel 'n-1' 'yeni.gl.joinmc.link:19132'))
Yokla
Kontrol ((Ib).Status -ceq 'on') 'back to the verified tunnel'

# ================= S6: daemon states =================
$script:playitState = Pd 'waiting_for_secret'
$onceki = $script:sonSahte
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.gecersiz -and $null -eq $script:playit -and $script:sira -contains 'ipc:stop' -and $onceki.Atildi -and (Mesaj-Sayisi ('WARNING: ' + $T.gecersiz)) -eq 1 -and (Mesaj-Sayisi 'playit aracı kapatıldı.') -eq 1) 'waiting_for_secret (key revoked) -> playitd stopped, hata with the relink text'
$n = $script:baslatSayisi
Yokla; Yokla
Kontrol ($script:baslatSayisi -eq $n -and (Ib).Status -ceq 'error') 'not restarted after an invalid key'
Reset-InternetRetry
$script:playitState = Pd 'has_invalid_secret'
Yokla
Kontrol ($script:baslatSayisi -eq $n + 1 -and (Ib).Message -ceq $T.gecersiz -and $null -eq $script:playit) 'has_invalid_secret -> same handling'
Reset-InternetRetry
$script:sira.Clear()
$script:playitState = Pd 'disabled_over_limit'
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.sinir -and $null -ne $script:playit -and -not ($script:sira -contains 'ipc:stop')) 'disabled_over_limit -> hata, playitd keeps retrying'
$script:playitState = Pd 'error'
Yokla
Kontrol ((Ib).Message -ceq "playit.gg'ye bağlanılamadı; playit aracı kendiliğinden yeniden deniyor. İnternet bağlantısını denetleyin.") 'error state -> hata'
$script:playitState = Pd 'ipc_error'
Yokla
Kontrol ((Ib).Message -ceq 'playit aracı beklenmedik bir yanıt verdi.') 'IPC error reply -> hata'
$script:playitState = Pd 'stopping'
Yokla
Kontrol ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq $T.baglan) 'stopping/other -> baslatiliyor'

# ================= S7: IPC unreachable =================
$script:playitState = $null
Yokla
Kontrol ((Ib).Status -ceq 'connecting') 'IPC null shortly after the last answer -> unchanged'
$script:playitLastIpc = (Get-Date).AddSeconds(-61)
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'playit aracına bağlanılamadı.') 'IPC unreachable for 60 s -> hata'
$script:playitState = Pd 'running' @((Tunel 'n-1' 'yeni.gl.joinmc.link:19132'))
Yokla
Kontrol ((Ib).Status -ceq 'on') 'IPC back -> acik again'
Stop-Internet
Reset-InternetRetry
$script:playitState = $null
Yokla
Kontrol ((Ib).Status -ceq 'connecting') 'fresh start, IPC not up yet -> baslatiliyor'
$script:playitStart = (Get-Date).AddSeconds(-61)
Yokla
Kontrol ((Ib).Message -ceq 'playit aracına bağlanılamadı.') 'no IPC answer within 60 s of the start -> hata'

# ================= S8: unexpected exit, restarts (max 3, 30 s apart) =================
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
Stop-Internet
$script:playitAgainCount = 0
Start-Internet
$baslangicSayisi = $script:baslatSayisi
$script:playitState = Pd 'running'
$script:tunnelLastAttempt = $null
Yokla
$cocuk = $script:sonTunel
for ($i = 1; $i -le 3; $i++) {
  $script:sonSahte.HasExited = $true; $script:sonSahte.ExitCode = 5
  Yokla
  $ok = ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'playit aracı beklenmedik şekilde kapandı (çıkış kodu 5).' -and $null -eq $script:playit -and $null -ne $script:playitAgainTime)
  Yokla
  $ok = $ok -and ($script:baslatSayisi -eq $baslangicSayisi + $i - 1)
  $script:playitAgainTime = (Get-Date).AddSeconds(-1)
  Yokla
  $ok = $ok -and ($script:baslatSayisi -eq $baslangicSayisi + $i) -and ((Mesaj-Sayisi ('playit aracı yeniden başlatılıyor (' + $i + '/3).')) -eq 1)
  Kontrol $ok ('unexpected exit #' + $i + ' -> hata, restart after 30 s (' + $i + '/3)')
}
Kontrol ($cocuk.Olduruldu) 'tunnel child killed when playitd exits'
$script:sonSahte.HasExited = $true; $script:sonSahte.ExitCode = 5
Yokla
$script:playitAgainTime = $null
Yokla; Yokla
Kontrol ($script:baslatSayisi -eq $baslangicSayisi + 3 -and (Mesaj-Sayisi 'playit aracı 30 saniye sonra yeniden başlatılacak.') -eq 3 -and (Ib).Status -ceq 'error') '4th exit -> no more restarts'
Kontrol ((Mesaj-Sayisi 'WARNING: playit aracı beklenmedik şekilde kapandı (çıkış kodu 5).') -eq 4) 'each exit logged'
Reset-InternetRetry
Kontrol ($script:baslatSayisi -eq $baslangicSayisi + 4 -and $script:playitAgainCount -eq 0) '__INTERNET_YENIDEN__ resets the restart budget and starts'

# ================= S9: settings toggle (yonetim-ayarlari.json) =================
Host-Sifirla $true
$status.Status = 'running'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":false}')
Update-ManagementSettings
Kontrol ((Mesaj-Sayisi 'İnternetten katılım kapatıldı.') -eq 1 -and (Ib).Status -ceq 'off' -and -not $script:settings.InternetEnabled) 'true -> false while not running -> kapali + log'
Yokla
Kontrol (-not ($script:sira -contains 'ipc:get_state') -and $script:baslatSayisi -eq 0) 'off -> no polling'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
$script:playitAgainCount = 2
Update-ManagementSettings
Kontrol ((Mesaj-Sayisi 'İnternetten katılım açıldı.') -eq 1 -and $script:baslatSayisi -eq 1 -and (Ib).Status -ceq 'connecting' -and $script:playitAgainCount -eq 0) 'false -> true while calisiyor -> started, restart budget reset'
Update-ManagementSettings
Kontrol ($script:baslatSayisi -eq 1 -and (Mesaj-Sayisi 'İnternetten katılım açıldı.') -eq 1) 'unchanged setting -> nothing'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":false}')
Update-ManagementSettings
Kontrol ($script:sira -contains 'ipc:stop' -and $null -eq $script:playit -and (Ib).Status -ceq 'off' -and (Mesaj-Sayisi 'İnternetten katılım kapatıldı.') -eq 2 -and (Mesaj-Sayisi 'playit aracı kapatıldı.') -eq 1) 'true -> false while running -> IPC stop, kapali'
$status.Status = 'starting'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
Update-ManagementSettings
Kontrol ($script:baslatSayisi -eq 1) 'turned on before the server is ready -> waits'
Receive-ServerLine $hazir
Kontrol ($script:baslatSayisi -eq 2 -and (Ib).Status -ceq 'connecting') '... and starts on Server started'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= S10: shutdown order (playit before BDS stop) =================
Host-Sifirla $true
Receive-ServerLine $hazir
$script:playitState = Pd 'running'
Yokla
$cocuk = $script:sonTunel
$script:sira.Clear()
$script:shutdown = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $shutdown
Yokla
Reset-InternetRetry
Sync-InternetSetting
Kontrol (-not ($script:sira -contains 'ipc:get_state') -and $script:baslatSayisi -eq 1) 'during shutdown: no polling, no retry, no start'
Step-ServerShutdown $shutdown
Kontrol ($shutdown.Stage -ceq 'stop' -and $shutdown.InternetStopped -and -not ($script:hamlar -contains 'stop')) 'ps-14: playit stopped first; BDS stop waits for the next pass'
Step-ServerShutdown $shutdown
$siraDizi = @($script:sira)
$iStop = [array]::IndexOf($siraDizi, 'ipc:stop'); $iBds = [array]::IndexOf($siraDizi, 'bds:stop'); $iKapali = [array]::IndexOf($siraDizi, 'durum:off')
Kontrol ($iStop -ge 0 -and $iBds -gt $iStop -and $iKapali -gt $iStop -and $iKapali -lt $iBds -and $shutdown.Stage -ceq 'wait') ('IPC stop and Internet kapali before BDS stop: ' + ($siraDizi -join ','))
$m = Mesajlar
Kontrol ([array]::IndexOf($m, 'playit aracı kapatıldı.') -ge 0 -and [array]::IndexOf($m, 'playit aracı kapatıldı.') -lt [array]::IndexOf($m, "'stop' gönderildi; dünya kaydediliyor.") -and $cocuk.Olduruldu -and $null -eq $script:playit) 'log order; tunnel child killed'
Host-Sifirla $true
Receive-ServerLine $hazir
$script:ipcStopKabul = $false
$s = $script:sonSahte
Stop-Internet
Kontrol ($s.Olduruldu -and ($s.Beklemeler -join ',') -ceq '10000,5000' -and $s.Atildi -and (Ib).Status -ceq 'off') 'IPC stop ignored -> 10 s wait, then killed'
Stop-Internet
Kontrol ((Ib).Status -ceq 'off' -and (Mesaj-Sayisi 'playit aracı kapatıldı.') -eq 1) 'Internet-Durdur is idempotent'

# ================= S11: failures stay inside the internet code =================
Host-Sifirla $true
Receive-ServerLine $hazir
$script:pdHata = 'IPC patladı'
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'İnternetten katılımda beklenmedik bir sorun oluştu. Ayrıntı sunucu logunda.' -and (Mesaj-Sayisi 'ERROR (internetten katılım): IPC patladı') -eq 1) 'exception in polling -> caught, hata + log'
$script:pdHata = $null
Stop-Internet
$script:baslatHata = 'Sistem belirtilen dosyayı bulamıyor'
Reset-InternetRetry
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'İnternetten katılım başlatılamadı. Ayrıntı sunucu logunda.' -and (Mesaj-Sayisi 'ERROR: internetten katılım başlatılamadı: Sistem belirtilen dosyayı bulamıyor') -eq 1 -and $null -eq $script:playit) 'exception while starting playitd -> caught, hata + log'
$script:baslatHata = $null
Reset-InternetRetry
$script:playitState = Pd 'running'
$script:tunelHata = 'powershell yok'
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Mesaj-Sayisi 'ERROR (internetten katılım): powershell yok') -eq 1) 'exception while starting the Tunel child -> caught'
$script:tunelHata = $null
$script:durumYazHata = $true
$atti = $false
try { Set-InternetStatus 'on' 'x.y' } catch { $atti = $true }
$script:durumYazHata = $false
Kontrol (-not $atti -and (Mesaj-Sayisi 'WARNING: status.json yazılamadı: disk dolu') -eq 1) 'status.json write failure -> warning only'
$script:ipcStopKabul = $false
$script:sonSahte.BeklemeHata = $true
$script:shutdown = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $shutdown
$atti = $false
try { Step-ServerShutdown $shutdown; Step-ServerShutdown $shutdown } catch { $atti = $true }
Kontrol (-not $atti -and $script:hamlar -contains 'stop' -and (Ib).Status -ceq 'off' -and @(Mesajlar | Where-Object { $_ -like 'WARNING: playit aracı kapatılırken sorun:*' }).Count -eq 1 -and $null -eq $script:playit) 'failure while stopping playitd -> warning, BDS stop still sent'
$script:shutdown = $null
# Even if Internet-Durdur itself threw, BDS 'stop' is sent; the 120 s save timer starts after the playit shutdown.
Host-Sifirla $true
Receive-ServerLine $hazir
$gercekDurdur = ${function:Stop-Internet}
function Stop-Internet { Start-Sleep -Milliseconds 400; throw 'beklenmedik' }
$script:shutdown = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $script:shutdown
$asama1 = $script:shutdown.Stage
$once = Get-Date
$atti = $false
try { Step-ServerShutdown $script:shutdown; Step-ServerShutdown $script:shutdown } catch { $atti = $true }
${function:Stop-Internet} = $gercekDurdur
Kontrol ($asama1 -ceq 'stop' -and -not $atti -and $script:hamlar[$script:hamlar.Count - 1] -ceq 'stop' -and $script:shutdown.Stage -ceq 'wait' -and ($script:shutdown.StopTime - $once).TotalMilliseconds -ge 350) ('Internet-Durdur throwing -> BDS stop still sent; StopZamani after playit shutdown (' + [int]($script:shutdown.StopTime - $once).TotalMilliseconds + ' ms)')
$script:shutdown = $null
Stop-Internet

# ================= S12: real helpers (start info, Tunel child, stderr drain) =================
$psi = Get-PlayitStartInfo
$beklenenArg = '--secret-path "' + $PlayitToml + '" --socket-path \\.\pipe\' + $testBoru + ' --log-path "' + $PlayitLogFile + '"'
Kontrol ($psi.FileName -ceq $PlayitExe -and $psi.Arguments -ceq $beklenenArg) ('playitd arguments: ' + $psi.Arguments)
Kontrol ($psi.WorkingDirectory -ceq $InternetDataDir -and -not $psi.UseShellExecute -and $psi.CreateNoWindow -and $psi.RedirectStandardInput -and $psi.RedirectStandardError -and -not $psi.RedirectStandardOutput) 'playitd start info: hidden, stdin+stderr redirected, working dir = data folder'
Kontrol ($psi.EnvironmentVariables['API_BASE'] -ceq 'https://api.playit.gg' -and $psi.StandardErrorEncoding.WebName -eq 'utf-8' -and $psi.StandardErrorEncoding.GetPreamble().Length -eq 0) 'API_BASE pinned; stderr decoded as UTF-8'
Kontrol (-not $psi.Arguments.Contains($gizli)) 'secret not on the playitd command line'
Remove-Item -LiteralPath $PlayitToml -Force
Remove-Item -LiteralPath $InternetFile -Force -ErrorAction SilentlyContinue
$tc = & $script:gercekTunelBaslat
$bitti = $tc.WaitForExit(60000)
$tk = $null; if ($bitti) { $tk = $tc.ExitCode }
Kontrol ($bitti -and $tk -eq 1 -and (Read-InternetState).RejectionMessage -ceq $T.kurulum) ('real Tunel child (hidden powershell, scratch copy) -> exit ' + $tk + ', wrote internet.json')
Kontrol ($tc.StartInfo.Arguments -ceq ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $InternetScript + '" -Operation Tunnel') -and $tc.StartInfo.CreateNoWindow) 'Tunel child command line'
$tc.Dispose()
Write-SecretKey $gizli
Host-Sifirla $true
$ms = New-Object System.IO.MemoryStream (, [Text.Encoding]::UTF8.GetBytes("ilk satır`nikinci`n"))
$script:playitStderr = New-Object System.IO.StreamReader($ms)
$script:playitError = $script:playitStderr.ReadLineAsync()
Read-PlayitStderr 500
$lines = @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ })
Kontrol (($lines -join '|') -ceq '[playit] ilk satır|[playit] ikinci' -and $null -eq $script:playitError) 'stderr lines -> host log with [playit] prefix; EOF ends draining'
$srv = New-Object System.IO.Pipes.AnonymousPipeServerStream([System.IO.Pipes.PipeDirection]::Out)
$cli = New-Object System.IO.Pipes.AnonymousPipeClientStream([System.IO.Pipes.PipeDirection]::In, $srv.ClientSafePipeHandle)
$script:playitStderr = New-Object System.IO.StreamReader($cli)
$script:playitError = $script:playitStderr.ReadLineAsync()
$sw = [Diagnostics.Stopwatch]::StartNew(); Read-PlayitStderr; $sw.Stop()
Kontrol ($sw.ElapsedMilliseconds -lt 200 -and $null -ne $script:playitError) ('no stderr data -> returns at once (' + $sw.ElapsedMilliseconds + ' ms)')
$b = [Text.Encoding]::UTF8.GetBytes("geç gelen`n"); $srv.Write($b, 0, $b.Length); $srv.Flush()
Read-PlayitStderr 1000
Kontrol (($script:writer.ToString()) -match '\[playit\] geç gelen') 'late stderr line drained'
$srv.Dispose(); Read-PlayitStderr 1000; $cli.Dispose()

# ================= S13: durum.json shape and secret hygiene =================
$j = $script:durumJsonlari[$script:durumJsonlari.Count - 1] | ConvertFrom-Json
Kontrol ((@($j.Internet.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') -ceq 'Status,Address,Port,Message,WebsiteLink' -and $j.Internet.Port -eq 19132) 'durum.json Internet keys and Port'
$all = ($script:durumJsonlari -join "`n")
$icMetni = ''; if (Test-Path -LiteralPath $InternetFile) { $icMetni = [IO.File]::ReadAllText($InternetFile) }
Kontrol ($script:durumJsonlari.Count -gt 50 -and -not $all.Contains($gizli) -and -not $icMetni.Contains($gizli)) ('secret never in durum.json snapshots (' + $script:durumJsonlari.Count + ') / internet.json')

# ================= S14: existing behavior unchanged (old host tests, InternetAcik = false) =================
Host-Sifirla $false
$script:settings = Get-ManagementSettings
$script:history = [ordered]@{}
$script:listResult = $null
$script:matched.Clear()
Kontrol ((Get-SpawnedPlayer '[2026-12-06 01:00:00:000 INFO] Player Spawned: Steve xuid: 2535412345678901, pfid: 3f2a') -ceq 'Steve') 'old: spawn line -> Steve'
$k = Get-WelcomeCommand 'Steve' 3 $script:settings
Kontrol ($k -ceq 'tellraw "Steve" {"rawtext":[{"text":"\u00a7eHo\u015f geldin Steve! \u015eu an sunucuda 3 ki\u015fi var."}]}') 'old: default welcome command'
$now = Get-Date
Kontrol ((Test-AutoShutdownDue 60 $now.AddMinutes(-61) 0 'running' $now) -and -not (Test-AutoShutdownDue 60 $now.AddMinutes(-59) 0 'running' $now) -and -not (Test-AutoShutdownDue 0 $now.AddMinutes(-600) 0 'running' $now)) 'old: auto-shutdown decision'
$script:durumYazma = 0
Receive-ServerLine $hazir
Kontrol ($status.Status -eq 'running' -and $null -ne $script:idleSince -and $script:durumYazma -eq 1 -and $script:baslatSayisi -eq 0) 'old: ready -> one durum write, BosBaslangic set'
Receive-ServerLine '[2026-12-06 01:00:01:000 INFO] Player connected: Steve, xuid: 111'
$script:hamlar.Clear()
Receive-ServerLine '[2026-12-06 01:00:02:000 INFO] Player Spawned: Steve xuid: 111, pfid: abc'
Kontrol ($script:hamlar.Count -eq 1 -and $script:hamlar[0] -like 'tellraw "Steve" *sunucuda 1 ki\u015fi*' -and (Mesaj-Sayisi 'Hoş geldin mesajı gönderildi: Steve') -eq 1) 'old: welcome sent once'
Receive-ServerLine '[2026-12-06 01:00:03:000 INFO] Player Spawned: Steve xuid: 111, pfid: abc'
Kontrol ($script:hamlar.Count -eq 1) 'old: no second welcome'
$script:durumYazma = 0
Receive-ServerLine 'Player disconnected: Steve, xuid: 111, pfid: abc'
Kontrol ($null -ne $script:idleSince -and $script:durumYazma -eq 1) 'old: last player left -> BosBaslangic set and written'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoShutdownMinutes":90,"WelcomeEnabled":false}')
$script:durumYazma = 0
Update-ManagementSettings
Kontrol ($script:durumYazma -eq 1 -and $status.AutoShutdownMinutes -eq 90 -and (Mesaj-Sayisi 'Hoş geldin mesajı kapatıldı.') -eq 1 -and (Mesaj-Sayisi 'Otomatik kapanma ayarı değişti. Kimse bağlı değilken 90 dakika sonra sunucu otomatik kapanır.') -eq 1) 'old: settings change -> one durum write + logs'
Update-ManagementSettings
Kontrol ($script:durumYazma -eq 1 -and (Mesaj-Sayisi 'İnternetten katılım kapatıldı.') -eq 0) 'old: reload unchanged -> no write, no internet log'
$script:idleSince = (Get-Date).AddMinutes(-91)
$script:hamlar.Clear()
$kk = $null
if (Test-AutoShutdownDue ([int]$script:settings.AutoShutdownMinutes) $script:idleSince $playerDetails.Count ([string]$status.Status) (Get-Date)) { $kk = Start-ServerShutdown $false $true }
Kontrol ($kk -and $kk.Automatic -and $status.Status -eq 'stopping' -and $script:hamlar[0] -eq 'list') 'old: idle 91 min -> automatic shutdown, list sent'
$script:listResult = 1
Step-ServerShutdown $kk
Kontrol ($kk.Stage -eq 'cancel' -and $status.Status -eq 'running' -and (Mesaj-Sayisi 'Otomatik kapanış iptal edildi: oyuncu bağlandı.') -eq 1) 'old: someone joined -> cancelled'
$kk = Start-ServerShutdown $false
$script:listResult = 2
Step-ServerShutdown $kk
Kontrol ($kk.Stage -eq 'countdown' -and (Mesaj-Sayisi 'Kapatma isteği alındı.') -eq 1) 'old: manual + players -> countdown'
$kk.End = (Get-Date).AddSeconds(-1)
$script:hamlar.Clear()
Step-ServerShutdown $kk
Kontrol ($kk.Stage -eq 'stop' -and @($script:hamlar | Where-Object { $_ -like 'tellraw @a*' }).Count -ge 1) 'old: countdown end -> announcement, stop stage'
Step-ServerShutdown $kk; Step-ServerShutdown $kk
Kontrol ($kk.Stage -eq 'wait' -and $script:hamlar[$script:hamlar.Count - 1] -eq 'stop' -and (Mesaj-Sayisi "'stop' gönderildi; dünya kaydediliyor.") -eq 1) 'old: stop sent'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= S15: fixes of this round =================
Host-Sifirla $true
Receive-ServerLine $hazir
Ic-Yaz @{ AgentId = $ajan; TunnelId = 'n-1' }
$script:playitState = Pd 'running' @((Tunel 'n-1' 'yeni.gl.joinmc.link:19132'))
Yokla
Kontrol ((Ib).Status -ceq 'on') 'S15 setup: acik'
# ps-3: any tunnel on the agent that forwards to the panel port stops playitd
$panelYonlenen = 0
foreach ($target in @('127.0.0.1:19150', 'localhost:19150', '[::1]:19150', '192.168.1.10 (http: 19150, https: 443)')) {
  $script:sira.Clear()
  $script:playitState = Pd 'running' @((Tunel 'n-1' 'yeni.gl.joinmc.link:19132'), (Tunel 'w-1' 'web.gl.at.ply.gg:5555' $target))
  Yokla
  $ok = ((Ib).Status -ceq 'error' -and (Ib).Message -like '*yönetim paneline (bağlantı noktası 19150)*playit.gg/account/tunnels*' -and $null -eq $script:playit -and $script:sira -contains 'ipc:stop')
  $n = $script:baslatSayisi
  Yokla; Yokla
  Kontrol ($ok -and $script:baslatSayisi -eq $n -and (Ib).Status -ceq 'error') ('ps-3: tunnel to ' + $target + ' -> playitd stopped, hata, not restarted by polls')
  Reset-InternetRetry
}
Kontrol ((Mesaj-Sayisi 'WARNING: playit.gg hesabındaki bir tünel yönetim paneline yönlendiriyor; playit aracı durduruldu.') -eq 4) 'ps-3: logged each time'
$script:playitState = Pd 'running' @((Tunel 'n-1' 'yeni.gl.joinmc.link:19132'), (Tunel 'w-2' 'web.gl.at.ply.gg:5555' '127.0.0.1:191500'), (Tunel 'w-3' 'web2.gl.at.ply.gg:5555' '10.19.150.1:80'))
Yokla
Kontrol ((Ib).Status -ceq 'on' -and $null -ne $script:playit) 'ps-3: other ports that only contain the digits 19150 are not matched'

# ps-5: "Server started." while a shutdown requested during loading is running
Host-Sifirla $true
$script:shutdown = Start-ServerShutdown $false
$yazma = $script:durumYazma
Receive-ServerLine $hazir
Kontrol ($status.Status -ceq 'stopping' -and $script:baslatSayisi -eq 0 -and $null -eq $script:idleSince -and $script:durumYazma -eq $yazma -and (Mesaj-Sayisi 'Sunucu hazır oldu ama kapanış sürüyor; internetten katılım başlatılmadı.') -eq 1) 'ps-5: ready during shutdown -> stays kapaniyor, playitd not started, nothing written'
$script:shutdown = $null

# ps-14: a player who joins while playit is being stopped cancels the automatic shutdown before 'stop' is sent
Host-Sifirla $true
Receive-ServerLine $hazir
$script:shutdown = Start-ServerShutdown $false $true
$script:listResult = 0
Step-ServerShutdown $script:shutdown
Kontrol ($script:shutdown.Stage -ceq 'stop') 'ps-14: nobody online -> stop stage'
Step-ServerShutdown $script:shutdown
Kontrol ($null -eq $script:playit -and -not ($script:hamlar -contains 'stop') -and $script:shutdown.Stage -ceq 'stop') 'ps-14: first pass stops playit only'
Receive-ServerLine '[2026-12-06 10:00:05:000 INFO] Player connected: Alex, xuid: 222'
Step-ServerShutdown $script:shutdown
Kontrol ($script:shutdown.Stage -ceq 'cancel' -and -not ($script:hamlar -contains 'stop') -and $status.Status -ceq 'running' -and (Mesaj-Sayisi 'Otomatik kapanış iptal edildi: oyuncu bağlandı.') -eq 1) 'ps-14: player joined meanwhile -> cancelled, stop never sent'
$script:shutdown = $null
$n = $script:baslatSayisi
Yokla
Kontrol ($script:baslatSayisi -eq $n + 1 -and $null -ne $script:playit) 'ps-14: after the cancel the poll starts playitd again'

# ps-15: 'Bağlantıyı kaldır' turns InternetAcik off, then stops playitd -> not a crash
Host-Sifirla $true
Receive-ServerLine $hazir
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":false}')
$script:sonSahte.HasExited = $true; $script:sonSahte.ExitCode = 0
Yokla
Kontrol ((Ib).Status -ceq 'off' -and $null -eq $script:playit -and $null -eq $script:playitAgainTime -and @(Mesajlar | Where-Object { $_ -like 'WARNING: playit aracı beklenmedik*' }).Count -eq 0 -and (Mesaj-Sayisi 'İnternetten katılım kapatıldı.') -eq 1) 'ps-15: exit after InternetAcik=false -> kapali, no warning, no restart'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
Host-Sifirla $true
Receive-ServerLine $hazir
$script:sonSahte.HasExited = $true; $script:sonSahte.ExitCode = 3
Yokla
Kontrol ((Ib).Status -ceq 'error' -and $null -ne $script:playitAgainTime -and (Mesaj-Sayisi 'WARNING: playit aracı beklenmedik şekilde kapandı (çıkış kodu 3).') -eq 1) 'ps-15: real crash (InternetAcik still true) -> warning and restart as before'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ps-20: Yeniden dene clears an old refusal so a transient error does not restore the 30-minute block
Host-Sifirla $true
Receive-ServerLine $hazir
Ic-Yaz @{ AgentId = $ajan; Rejected = (Get-Date).ToString('s'); RejectionMessage = $T.premium; LastAttempt = (Get-Date).ToString('s') }
$script:playitState = Pd 'running'
Yokla
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.premium -and $script:tunelSayisi -eq 0) 'ps-20: refusal < 30 min -> hata, no child'
Reset-InternetRetry
Kontrol ($null -eq (Read-InternetState).Rejected -and $script:tunelSayisi -eq 1) 'ps-20: Yeniden dene -> Reddedildi cleared in internet.json, child started'
$inner = Read-InternetState; $inner.RejectionMessage = $T.ag; $inner.LastAttempt = (Get-Date).ToString('s'); & $script:gercekIcYaz $inner   # like Islem-Tunel exit 1: Reddedildi kept as found
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 1
Yokla
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Yokla
Kontrol ($script:tunelSayisi -eq 2) 'ps-20: after a transient error the next attempt comes after 60 s (no 30-minute block)'
$script:sonTunel.HasExited = $true; $script:sonTunel.ExitCode = 1
Ic-Yaz @{ AgentId = $ajan; Rejected = '2026-01-01T00:00:00'; RejectionMessage = 'x'; LastAttempt = (Get-Date).ToString('s') }
$script:tunnelProcess = Sahte-Surec
Reset-InternetRetry
Kontrol ((Read-InternetState).Rejected -ceq '2026-01-01T00:00:00') 'ps-20: a running child owns internet.json -> not touched'
$script:tunnelProcess = $null

# ps-19 (host side): the per-user pipe is still held by a playitd from another folder -> specific hata, not started
Host-Sifirla $true
$orjBoru = ${function:Test-PlayitPipe}
function Test-PlayitPipe { $true }
Receive-ServerLine $hazir
Kontrol ((Ib).Status -ceq 'error' -and (Ib).Message -ceq "Başka bir kurulumdan kalan playit aracı çalışıyor; bilgisayarı yeniden başlatın ya da Görev Yöneticisi'nden playitd'yi kapatın." -and $script:baslatSayisi -eq 0 -and $script:artikCagri -eq 1) 'ps-19: pipe still held after the cleanup -> hata, playitd not started'
${function:Test-PlayitPipe} = $orjBoru

# ps-9: the stop backup is skipped when BDS exited before it was ready and nobody asked it to stop (finally block text)
$sonlu = ($ast.FindAll({ param($n) $n -is [Management.Automation.Language.TryStatementAst] }, $false) | Where-Object { $_.Finally -and $_.Finally.Extent.Text -match 'New-Backup' } | Select-Object -First 1)
$ft = $sonlu.Finally.Extent.Text
$iGuc = $ft.IndexOf('Restore-PowerSettings'); $iInt = $ft.IndexOf('Stop-Internet'); $iYedek = $ft.IndexOf('New-Backup')
Kontrol ($iGuc -gt 0 -and $iGuc -lt $iInt -and $iInt -lt $iYedek) 'ps-8: finally restores power before stopping playit and before the backup'
Kontrol ($ft -match 'elseif \(\$serverStarted -and -not \$readyBecame -and -not \$shutdown\)' -and $ft -match 'Write-FileAtomic \$LastShutdownFile') 'ps-9 / ps-13: unready crash skips the backup; son-kapanis.json written via temp file + replace'

Kontrol (-not ($script:writer.ToString()).Contains($gizli)) 'secret never in the host log'
Sonuc-Yaz

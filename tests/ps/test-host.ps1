# Host (server-host.ps1, scratch copy) functions with stubbed process/IPC/durum I/O. The host itself never runs.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'host'
. (Join-Path $fakeApp 'internet.ps1')
if ($InternetDataDir -ne $dataPath) { throw 'scratch data folder not in use' }

# Every function of the host, without its main code.
$e = $null; $t = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $fakeApp 'server-host.ps1'), [ref]$t, [ref]$e)
Check (@($e).Count -eq 0) 'host copy parses'
$functionAsts = $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)
foreach ($f in $functionAsts) { . ([scriptblock]::Create($f.Extent.Text)) }
# The host's own top-level state initialization (assignments before the main try), evaluated as written.
foreach ($s in $ast.EndBlock.Statements) {
  if ($s -is [Management.Automation.Language.AssignmentStatementAst]) {
    $leftSide = $s.Left.Extent.Text
    if ($leftSide -in '$created', '$mutex', '$ErrorActionPreference') { continue }
    . ([scriptblock]::Create($s.Extent.Text))
  }
}
Check ($script:playitAgainCount -eq 0 -and $script:internetLastPoll -eq [datetime]::MinValue -and $script:tunnelForce -eq $false -and $null -eq $script:playit) 'host state initialized from its own assignments'
$script:internetLoaded = $true   # the host's try { . internet.ps1 } succeeded

# ---- stubs (process start, IPC, BDS stdin, durum.json) ----
$script:orderValue = New-Object System.Collections.Generic.List[string]
$script:rawItems = New-Object System.Collections.Generic.List[string]
$script:statusJsons = New-Object System.Collections.Generic.List[string]
$script:fakeNum = 100
function New-FakeProcess {
  $script:fakeNum++
  $o = [pscustomobject]@{ Id = $script:fakeNum; HasExited = $false; ExitCode = 0; Killed = $false; Waits = (New-Object System.Collections.Generic.List[int]); Disposed = $false; WaitFails = $false }
  $o | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { param([int]$ms) if ($this.WaitFails) { throw 'bekleme hatasi' }; $this.Waits.Add($ms); return [bool]$this.HasExited }
  $o | Add-Member -MemberType ScriptMethod -Name Kill -Value { $this.Killed = $true; $this.HasExited = $true; $this.ExitCode = -1 }
  $o | Add-Member -MemberType ScriptMethod -Name Dispose -Value { $this.Disposed = $true }
  return $o
}
$script:realTunnelStart = ${function:Start-TunnelProcess}
$script:realInnerWrite = ${function:Write-InternetState}
function Start-PlayitProcess { if ($script:startError) { throw $script:startError }; $script:launchCount++; $script:lastFake = New-FakeProcess; $script:orderValue.Add('playit:basla'); return $script:lastFake }
function Start-TunnelProcess { if ($script:tunnelError) { throw $script:tunnelError }; $script:tunnelCount++; $script:lastTunnel = New-FakeProcess; $script:orderValue.Add('tunel:basla'); return $script:lastTunnel }
function Get-PlayitState { if ($script:pdError) { throw $script:pdError }; $script:orderValue.Add('ipc:get_state'); return $script:playitState }
function Invoke-PlayitIpc([string]$type) { $script:orderValue.Add('ipc:' + $type); if ($type -eq 'stop' -and $script:ipcStopAccepted -and $script:lastFake) { $script:lastFake.HasExited = $true }; return $null }
function Stop-PlayitLeftovers([int]$waitMs = 5000) { $script:extraCall++; return $script:extraCount }
function Send-ServerInputRaw([string]$command) { $script:rawItems.Add($command); $script:orderValue.Add('bds:' + $command) }
function Write-Status($d) {
  if ($script:statusWriteError) { throw 'disk dolu' }
  $script:statusWriting++
  $j = ConvertTo-Json -InputObject $d -Depth 5
  $script:statusJsons.Add($j)
  $script:orderValue.Add('durum:' + [string]$d.Internet.Status)
}
function Write-InternetState($d) { $script:innerWrite++; & $script:realInnerWrite $d }
function Get-LocalIPs { '192.168.1.10' }

function Get-Messages { @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ } | ForEach-Object { $_ -replace '^\[Manager \d{4}-\d\d-\d\d \d\d:\d\d:\d\d\] ', '' }) }
function Get-MessageCount([string]$m) { @(Get-Messages | Where-Object { $_ -ceq $m }).Count }
function Ib { $status.Internet }
$agent = '0a1b2c3d-1111-2222-3333-444455556666'
function Get-PlayitdState([string]$d, $tunnels = @(), $pendingOne = @(), $warnings = @(), $agentId = $agent) { @{ Status = $d; Tunnels = @($tunnels); Pending = @($pendingOne); Warnings = @($warnings); AgentId = $agentId; Error = $null } }
function New-Tunnel([string]$id, [string]$address, [string]$target = '127.0.0.1:19132', [bool]$isOff = $false, $reason = $null) { [pscustomobject]@{ id = $id; display_address = $address; destination = $target; is_disabled = $isOff; disabled_reason = $reason } }
function Invoke-Poll { $errorRecord = $null; try { Invoke-InternetPoll $true } catch { $errorRecord = $_ }; if ($errorRecord) { Check $false ('Internet-Yokla threw: ' + $errorRecord) } }
function Write-InnerState([hashtable]$fields) { $inner = New-InternetState; foreach ($k in $fields.Keys) { $inner[$k] = $fields[$k] }; & $script:realInnerWrite $inner }
function New-StatusSample { [ordered]@{ HostPid = 1; ServerPid = 2; Status = 'starting'; Log = 'x'; Start = 'x'; Ready = $null; Version = '1'; World = 'd'; Players = @(); PlayerDetails = @(); AutoShutdownMinutes = 60; IdleSince = $null; Internet = (New-InternetStatus); PreviousPlan = $null; PreviousLidAc = $null } }
function Reset-HostState([bool]$internetOn) {
  $script:playit = $null; $script:playitStderr = $null; $script:playitError = $null; $script:playitStart = $null; $script:playitLastIpc = $null
  $script:playitAgainCount = 0; $script:playitAgainTime = $null; $script:internetLastPoll = [datetime]::MinValue; $script:internetAgentId = $null
  $script:lastAddress = $null; $script:tunnelProcess = $null; $script:tunnelStart = $null; $script:tunnelLastAttempt = $null; $script:tunnelForce = $false
  $script:writer = New-Object System.IO.StringWriter
  $script:orderValue.Clear(); $script:rawItems.Clear()
  $script:launchCount = 0; $script:tunnelCount = 0; $script:extraCall = 0; $script:extraCount = 0; $script:statusWriting = 0; $script:innerWrite = 0
  $script:lastFake = $null; $script:lastTunnel = $null; $script:ipcStopAccepted = $true; $script:playitState = $null; $script:pdError = $null; $script:startError = $null; $script:tunnelError = $null; $script:statusWriteError = $false
  $script:settings = @{ AutoShutdownMinutes = 60; WelcomeEnabled = $true; WelcomeText = $DefaultWelcome; InternetEnabled = $internetOn; PhoneAccess = $false }
  $script:shutdown = $null
  $script:status = New-StatusSample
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
$secretValue = -join (1..32 | ForEach-Object { '{0:x2}' -f (Get-Random -Minimum 0 -Maximum 256) })
Write-SecretKey $secretValue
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
$ready = '[2026-12-06 10:00:00:000 INFO] Server started.'

# ================= S1: InternetAcik = false -> nothing internet-related happens =================
Reset-HostState $false
Receive-ServerLine $ready
Check ($status.Status -ceq 'running' -and $script:statusWriting -eq 1 -and (Ib).Status -ceq 'off' -and $script:launchCount -eq 0 -and $script:extraCall -eq 0) 'off: Server started -> one durum write, Internet kapali, playit not started'
Invoke-Poll; Invoke-Poll
Reset-InternetRetry
Check (-not ($script:orderValue -contains 'ipc:get_state') -and $script:statusWriting -eq 1 -and @(Get-Messages | Where-Object { $_ -match 'playit|İnternet' }).Count -eq 0) 'off: polls and __INTERNET_YENIDEN__ do nothing, nothing logged'
$k = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $k; Step-ServerShutdown $k; Step-ServerShutdown $k
Check ($k.Stage -ceq 'wait' -and $script:rawItems -contains 'stop' -and $script:statusWriting -eq 2 -and (Ib).Status -ceq 'off' -and -not ($script:orderValue -contains 'ipc:stop')) 'off: shutdown sends stop, no IPC, no extra durum write'

# ================= S2: on, setup incomplete =================
Reset-HostState $true
Remove-Item -LiteralPath $PlayitToml -Force
Receive-ServerLine $ready
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.kurulum -and $null -eq (Ib).Address -and (Ib).Port -eq 19132 -and $script:launchCount -eq 0 -and $script:statusWriting -eq 2) 'setup missing -> Internet hata with the contract text'
Check ((Get-MessageCount ('İnternetten katılım başlatılamadı: ' + $T.kurulum)) -eq 1) 'setup missing logged once'
Invoke-Poll; Invoke-Poll; Invoke-Poll
Check ($script:launchCount -eq 0 -and $script:statusWriting -eq 2 -and (Get-MessageCount ('İnternetten katılım başlatılamadı: ' + $T.kurulum)) -eq 1) 'polls do not retry or re-log while setup is missing'
Write-SecretKey $secretValue
[IO.File]::WriteAllText($PropertiesFile, "transport=raknet`r`nallow-list=true`r`n", (New-Object Text.UTF8Encoding($false)))
Reset-InternetRetry
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.tasima -and $script:launchCount -eq 0) 'transport preflight in the host -> hata, not started'
# ps-4: allow-list must be exactly 'true' in server.properties, otherwise playitd is not started
foreach ($al in @('allow-list=false', '', 'allow-list=True', 'allow-list=yes')) {
  [IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`n" + $al + "`r`n", (New-Object Text.UTF8Encoding($false)))
  Reset-InternetRetry
  Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.izin -and $script:launchCount -eq 0) ("ps-4: '" + $al + "' -> hata with the allow-list text, playitd not started")
}
[IO.File]::WriteAllText($PropertiesFile, "server-port=19132`r`ntransport=nethernet`r`nlevel-name=Test`r`nallow-list=true`r`n", (New-Object Text.UTF8Encoding($false)))
Reset-InternetRetry
Check ($script:launchCount -eq 1 -and (Ib).Status -ceq 'connecting' -and (Get-MessageCount 'İnternetten katılım yeniden deneniyor.') -eq 6) 'retry after setup completed -> started'

# ================= S3/S4: start, running, address =================
Reset-HostState $true
Receive-ServerLine $ready
Check ($script:launchCount -eq 1 -and $script:extraCall -eq 1 -and $null -ne $script:playit -and (Ib).Status -ceq 'connecting' -and (Ib).Message -ceq $T.baglan -and $script:statusWriting -eq 2) 'Server started + on -> leftovers stopped, playitd started, baslatiliyor'
Check ((Get-MessageCount 'İnternetten katılım başlatılıyor (playit).') -eq 1 -and (Test-Path -LiteralPath $InternetLogsDir)) 'start logged; log folder created'
Check (($script:orderValue -join ',') -ceq 'durum:off,playit:basla,durum:connecting') ('order: ' + ($script:orderValue -join ','))
$script:playitState = Get-PlayitdState 'starting'
Invoke-Poll
Check ($script:statusWriting -eq 2 -and $script:internetAgentId -ceq $agent) 'starting -> unchanged, no durum write'
$t1 = New-Tunnel 't-1' 'abc.gl.joinmc.link:19132'
Write-InnerState @{ AgentId = $agent; TunnelId = 't-1' }
$script:playitState = Get-PlayitdState 'running' @($t1)
Invoke-Poll
Check ((Ib).Status -ceq 'on' -and (Ib).Address -ceq 'abc.gl.joinmc.link' -and (Ib).Port -eq 19132 -and $null -eq (Ib).Message -and $null -eq (Ib).WebsiteLink -and $script:statusWriting -eq 3) 'running + tunnel -> acik, host without :port'
Check ((Get-MessageCount 'İnternetten katılım açık: abc.gl.joinmc.link (bağlantı noktası 19132).') -eq 1) 'address logged'
$inner = Read-InternetState
Check ($script:innerWrite -eq 1 -and $inner.LastAddress -ceq 'abc.gl.joinmc.link' -and $inner.LastAddressTime -match '^\d{4}-\d\d-\d\dT' -and $inner.TunnelId -ceq 't-1' -and $script:tunnelCount -eq 0) 'internet.json SonAdres/SonAdresZamani written, TunelId kept, no child'
Invoke-Poll; Invoke-Poll
Check ($script:statusWriting -eq 3 -and $script:innerWrite -eq 1 -and (Get-MessageCount 'İnternetten katılım açık: abc.gl.joinmc.link (bağlantı noktası 19132).') -eq 1) 'same state -> no durum write, no internet.json write, no new log'
$script:playitState = Get-PlayitdState 'running' @($t1) @() @([pscustomobject]@{ priority = 'Low'; message = 'az' }, [pscustomobject]@{ priority = 'High'; message = 'Bakım var' })
Invoke-Poll
Check ((Ib).Status -ceq 'on' -and (Ib).Message -ceq 'Bakım var' -and $script:statusWriting -eq 4) 'High notice -> Mesaj'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 't-1' 'abc.gl.joinmc.link' '127.0.0.1:19140'))
Invoke-Poll
Check ((Ib).Status -ceq 'on' -and (Ib).Message -ceq "Tünelin yerel bağlantı noktası (19140) sunucununkiyle (19132) aynı değil; playit.gg'de tüneli düzenleyin.") 'tunnel found by TunelId but other local port -> warning'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'T-1' 'xyz.gl.joinmc.link:7'))
Invoke-Poll
Check ((Ib).Address -ceq 'xyz.gl.joinmc.link' -and (Get-MessageCount 'İnternetten katılım açık: xyz.gl.joinmc.link (bağlantı noktası 19132).') -eq 1 -and (Read-InternetState).LastAddress -ceq 'xyz.gl.joinmc.link' -and $script:innerWrite -eq 2) 'address change -> logged once more, internet.json updated'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 't-1' 'xyz.gl.joinmc.link' '127.0.0.1:19132' $true 'Abuse'))
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'playit.gg tüneli devre dışı: Abuse' -and $null -eq (Ib).Address) 'disabled tunnel -> hata with reason'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 't-1' 'xyz.gl.joinmc.link' '127.0.0.1:19132' $true $null))
Invoke-Poll
Check ((Ib).Message -ceq 'playit.gg tüneli devre dışı: neden bildirilmedi') 'disabled without reason'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 't-1' ''))
Invoke-Poll
Check ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel hazırlanıyor…') 'tunnel without address yet -> baslatiliyor'

# ================= S5: pending / missing tunnel -> Tunel child =================
Remove-Item -LiteralPath $InternetFile -Force
Write-InnerState @{ AgentId = $agent; TunnelId = 'p-1' }
$script:playitState = Get-PlayitdState 'running' @() @([pscustomobject]@{ id = 'p-1'; status_msg = 'allocating' })
Invoke-Poll
Check ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel hazırlanıyor: allocating' -and $script:tunnelCount -eq 0) 'our pending tunnel (TunelId) -> status_msg, no child'
Remove-Item -LiteralPath $InternetFile -Force
$script:playitState = Get-PlayitdState 'running' @() @([pscustomobject]@{ id = 'p-9'; status_msg = 'allocating' })
Invoke-Poll
Check ($script:tunnelCount -eq 1 -and (Ib).Message -ceq 'Tünel oluşturuluyor…') 'ps-24: TunelId unknown + someone''s pending tunnel -> not ours, Tunel child started'
$script:playitState = Get-PlayitdState 'running'
Invoke-Poll
Check ($script:tunnelCount -eq 1 -and (Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel oluşturuluyor…' -and (Get-MessageCount 'Tünel denetleniyor (playit.gg).') -eq 1) 'no tunnel -> Tunel child started'
Invoke-Poll; Invoke-Poll
Check ($script:tunnelCount -eq 1 -and (Ib).Message -ceq 'Tünel oluşturuluyor…') 'child running -> no second child'
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 0
Invoke-Poll
Check ((Get-MessageCount 'Tünel hazır; adres bekleniyor.') -eq 1 -and $null -eq $script:tunnelProcess -and $script:lastTunnel.Disposed -and $script:tunnelCount -eq 1 -and (Ib).Message -ceq 'Tünel hazırlanıyor…') 'child exit 0 -> waits for the address, no new child within 60 s'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Invoke-Poll
Check ($script:tunnelCount -eq 2) 'after 60 s -> next attempt'
Write-InnerState @{ AgentId = $agent; Rejected = (Get-Date).ToString('s'); RejectionMessage = $T.premium; LastAttempt = (Get-Date).ToString('s'); WebsiteRequired = $true }
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 2
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.premium -and (Ib).WebsiteLink -ceq ('https://playit.gg/account/setup/new-tunnel?agent_id=' + $agent)) ('child exit 2 -> hata, RedMesaji, website link with agent_id: ' + (Ib).WebsiteLink)
$script:internetAgentId = $null
Check ((Get-TunnelSiteLink @{ WebsiteRequired = $true; AgentId = 'x&y=1' }) -ceq 'https://playit.gg/account/setup/new-tunnel' -and $null -eq (Get-TunnelSiteLink @{ WebsiteRequired = $false; AgentId = $agent }) -and (Get-TunnelSiteLink @{ WebsiteRequired = $true; AgentId = $agent }) -ceq ('https://playit.gg/account/setup/new-tunnel?agent_id=' + $agent)) 'website link: internet.json AgentId fallback; non-UUID id not put into the URL'
$script:internetAgentId = $agent
Check ((Get-MessageCount ('Tünel oluşturulamadı: ' + $T.premium)) -eq 1) 'refusal logged'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Invoke-Poll; Invoke-Poll
Check ($script:tunnelCount -eq 2 -and (Ib).Status -ceq 'error' -and (Ib).WebsiteLink) 'within 30 min of the refusal -> no new attempt'
Reset-InternetRetry
Check ($script:tunnelCount -eq 3 -and (Ib).Status -ceq 'connecting' -and $null -eq (Ib).WebsiteLink -and -not $script:tunnelForce) '__INTERNET_YENIDEN__ -> immediate new attempt despite the refusal'
Write-InnerState @{ AgentId = $agent; RejectionMessage = 'eski kayıt'; LastAttempt = (Get-Date).AddHours(-1).ToString('s') }
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 1
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'Tünel hazırlanamadı; biraz sonra yeniden denenecek.' -and (Get-MessageCount 'WARNING: tünel hazırlanamadı (çıkış kodu 1): Tünel hazırlanamadı; biraz sonra yeniden denenecek.') -eq 1) 'exit 1 with a stale internet.json -> generic message'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Invoke-Poll
Write-InnerState @{ AgentId = $agent; RejectionMessage = $T.ag; LastAttempt = (Get-Date).ToString('s') }
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 1
Invoke-Poll
Check ($script:tunnelCount -eq 4 -and (Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.ag -and $null -eq (Ib).WebsiteLink) 'exit 1 with this attempt''s RedMesaji -> that message, no link'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Invoke-Poll
$longText = $script:lastTunnel
$script:tunnelStart = (Get-Date).AddMinutes(-6)
Invoke-Poll
Check ($script:tunnelCount -eq 5 -and $longText.Killed -and $null -eq $script:tunnelProcess -and (Ib).Message -ceq $T.ag -and (Get-MessageCount 'WARNING: tünel denetimi 5 dakikada bitmedi; durduruldu.') -eq 1) 'child running > 5 min -> killed, hata'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'n-1' 'yeni.gl.joinmc.link:19132'))
Invoke-Poll
Check ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel denetleniyor…' -and $script:tunnelCount -eq 5) 'ps-23: destination-only match within 60 s of the last attempt -> not shown as acik, waits'
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Write-InnerState @{ AgentId = $agent; Rejected = (Get-Date).ToString('s'); RejectionMessage = $T.premium; LastAttempt = (Get-Date).ToString('s') }
Invoke-Poll
Check ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel denetleniyor…' -and $script:tunnelCount -eq 6 -and $script:toVerifyTunnel -ceq 'n-1' -and (Get-MessageCount 'Tünel türü denetleniyor (playit.gg).') -eq 1 -and $null -eq (Read-InternetState).TunnelId) 'ps-23: website tunnel (destination only) -> Tunel child verifies its type (30-min refusal wait skipped), TunelId not adopted'
Invoke-Poll
Check ($script:tunnelCount -eq 6 -and (Ib).Message -ceq 'Tünel denetleniyor…') 'ps-23: one verification child at a time'
Write-InnerState @{ AgentId = $agent; TunnelId = 'n-1'; LastAttempt = (Get-Date).ToString('s') }
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 0
Invoke-Poll
Check ((Ib).Status -ceq 'on' -and (Ib).Address -ceq 'yeni.gl.joinmc.link' -and $null -eq (Ib).WebsiteLink -and (Get-MessageCount 'Tünel doğrulandı.') -eq 1 -and $null -eq $script:toVerifyTunnel) 'ps-23: child saved the same id -> verified, acik'
# a website tunnel of another type: the child finds no nethernet tunnel with that id
Remove-Item -LiteralPath $InternetFile -Force
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'r-1' 'raknet.gl.joinmc.link:4567'))
Invoke-Poll
Check ($script:tunnelCount -eq 7 -and $script:toVerifyTunnel -ceq 'r-1') 'ps-23: other destination-only tunnel -> verification child'
Write-InnerState @{ AgentId = $agent; TunnelId = 'c-1'; LastAttempt = (Get-Date).ToString('s') }
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 0
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq ("playit.gg'deki tünel bu sunucuya uygun değil ya da doğrulanamadı. " + $T.site) -and (Ib).WebsiteLink -ceq ('https://playit.gg/account/setup/new-tunnel?agent_id=' + $agent) -and $null -eq (Ib).Address -and $script:rejectedTunnels.Contains('r-1')) 'ps-23: child saved another id -> that tunnel rejected: hata + website link, never acik'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'r-1' 'raknet.gl.joinmc.link:4567')) @([pscustomobject]@{ id = 'c-1'; status_msg = 'allocating' })
Invoke-Poll
Check ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq 'Tünel hazırlanıyor: allocating') 'ps-23: our new tunnel still pending -> its status, not the rejected one'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'r-1' 'raknet.gl.joinmc.link:4567'), (New-Tunnel 'c-1' 'dogru.gl.joinmc.link:19132'))
Invoke-Poll
Check ((Ib).Status -ceq 'on' -and (Ib).Address -ceq 'dogru.gl.joinmc.link') 'ps-23: our tunnel (TunelId) is used once it is up'
Remove-Item -LiteralPath $InternetFile -Force
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'r-2' 'x.gl.joinmc.link:1'))
Invoke-Poll
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 1
Invoke-Poll
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and $script:rejectedTunnels.Contains('r-2') -and $script:tunnelCount -eq 8) 'ps-23: verification failed (exit 1) -> rejected, no new child'
Reset-InternetRetry
Check ($script:rejectedTunnels.Count -eq 0 -and $script:tunnelCount -eq 9 -and $script:toVerifyTunnel -ceq 'r-2') 'ps-23: Yeniden dene clears the rejected set and verifies again'
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 1
Invoke-Poll
Write-InnerState @{ AgentId = $agent; TunnelId = 'n-1'; LastAddress = 'yeni.gl.joinmc.link' }
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'n-1' 'yeni.gl.joinmc.link:19132'))
Invoke-Poll
Check ((Ib).Status -ceq 'on') 'back to the verified tunnel'

# ================= S6: daemon states =================
$script:playitState = Get-PlayitdState 'waiting_for_secret'
$previous = $script:lastFake
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.gecersiz -and $null -eq $script:playit -and $script:orderValue -contains 'ipc:stop' -and $previous.Disposed -and (Get-MessageCount ('WARNING: ' + $T.gecersiz)) -eq 1 -and (Get-MessageCount 'playit aracı kapatıldı.') -eq 1) 'waiting_for_secret (key revoked) -> playitd stopped, hata with the relink text'
$n = $script:launchCount
Invoke-Poll; Invoke-Poll
Check ($script:launchCount -eq $n -and (Ib).Status -ceq 'error') 'not restarted after an invalid key'
Reset-InternetRetry
$script:playitState = Get-PlayitdState 'has_invalid_secret'
Invoke-Poll
Check ($script:launchCount -eq $n + 1 -and (Ib).Message -ceq $T.gecersiz -and $null -eq $script:playit) 'has_invalid_secret -> same handling'
Reset-InternetRetry
$script:orderValue.Clear()
$script:playitState = Get-PlayitdState 'disabled_over_limit'
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.sinir -and $null -ne $script:playit -and -not ($script:orderValue -contains 'ipc:stop')) 'disabled_over_limit -> hata, playitd keeps retrying'
$script:playitState = Get-PlayitdState 'error'
Invoke-Poll
Check ((Ib).Message -ceq "playit.gg'ye bağlanılamadı; playit aracı kendiliğinden yeniden deniyor. İnternet bağlantısını denetleyin.") 'error state -> hata'
$script:playitState = Get-PlayitdState 'ipc_error'
Invoke-Poll
Check ((Ib).Message -ceq 'playit aracı beklenmedik bir yanıt verdi.') 'IPC error reply -> hata'
$script:playitState = Get-PlayitdState 'stopping'
Invoke-Poll
Check ((Ib).Status -ceq 'connecting' -and (Ib).Message -ceq $T.baglan) 'stopping/other -> baslatiliyor'

# ================= S7: IPC unreachable =================
$script:playitState = $null
Invoke-Poll
Check ((Ib).Status -ceq 'connecting') 'IPC null shortly after the last answer -> unchanged'
$script:playitLastIpc = (Get-Date).AddSeconds(-61)
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'playit aracına bağlanılamadı.') 'IPC unreachable for 60 s -> hata'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'n-1' 'yeni.gl.joinmc.link:19132'))
Invoke-Poll
Check ((Ib).Status -ceq 'on') 'IPC back -> acik again'
Stop-Internet
Reset-InternetRetry
$script:playitState = $null
Invoke-Poll
Check ((Ib).Status -ceq 'connecting') 'fresh start, IPC not up yet -> baslatiliyor'
$script:playitStart = (Get-Date).AddSeconds(-61)
Invoke-Poll
Check ((Ib).Message -ceq 'playit aracına bağlanılamadı.') 'no IPC answer within 60 s of the start -> hata'

# ================= S8: unexpected exit, restarts (max 3, 30 s apart) =================
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
Stop-Internet
$script:playitAgainCount = 0
Start-Internet
$startupCount = $script:launchCount
$script:playitState = Get-PlayitdState 'running'
$script:tunnelLastAttempt = $null
Invoke-Poll
$childProc = $script:lastTunnel
for ($i = 1; $i -le 3; $i++) {
  $script:lastFake.HasExited = $true; $script:lastFake.ExitCode = 5
  Invoke-Poll
  $ok = ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'playit aracı beklenmedik şekilde kapandı (çıkış kodu 5).' -and $null -eq $script:playit -and $null -ne $script:playitAgainTime)
  Invoke-Poll
  $ok = $ok -and ($script:launchCount -eq $startupCount + $i - 1)
  $script:playitAgainTime = (Get-Date).AddSeconds(-1)
  Invoke-Poll
  $ok = $ok -and ($script:launchCount -eq $startupCount + $i) -and ((Get-MessageCount ('playit aracı yeniden başlatılıyor (' + $i + '/3).')) -eq 1)
  Check $ok ('unexpected exit #' + $i + ' -> hata, restart after 30 s (' + $i + '/3)')
}
Check ($childProc.Killed) 'tunnel child killed when playitd exits'
$script:lastFake.HasExited = $true; $script:lastFake.ExitCode = 5
Invoke-Poll
$script:playitAgainTime = $null
Invoke-Poll; Invoke-Poll
Check ($script:launchCount -eq $startupCount + 3 -and (Get-MessageCount 'playit aracı 30 saniye sonra yeniden başlatılacak.') -eq 3 -and (Ib).Status -ceq 'error') '4th exit -> no more restarts'
Check ((Get-MessageCount 'WARNING: playit aracı beklenmedik şekilde kapandı (çıkış kodu 5).') -eq 4) 'each exit logged'
Reset-InternetRetry
Check ($script:launchCount -eq $startupCount + 4 -and $script:playitAgainCount -eq 0) '__INTERNET_YENIDEN__ resets the restart budget and starts'

# ================= S9: settings toggle (yonetim-ayarlari.json) =================
Reset-HostState $true
$status.Status = 'running'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":false}')
Update-ManagementSettings
Check ((Get-MessageCount 'İnternetten katılım kapatıldı.') -eq 1 -and (Ib).Status -ceq 'off' -and -not $script:settings.InternetEnabled) 'true -> false while not running -> kapali + log'
Invoke-Poll
Check (-not ($script:orderValue -contains 'ipc:get_state') -and $script:launchCount -eq 0) 'off -> no polling'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
$script:playitAgainCount = 2
Update-ManagementSettings
Check ((Get-MessageCount 'İnternetten katılım açıldı.') -eq 1 -and $script:launchCount -eq 1 -and (Ib).Status -ceq 'connecting' -and $script:playitAgainCount -eq 0) 'false -> true while calisiyor -> started, restart budget reset'
Update-ManagementSettings
Check ($script:launchCount -eq 1 -and (Get-MessageCount 'İnternetten katılım açıldı.') -eq 1) 'unchanged setting -> nothing'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":false}')
Update-ManagementSettings
Check ($script:orderValue -contains 'ipc:stop' -and $null -eq $script:playit -and (Ib).Status -ceq 'off' -and (Get-MessageCount 'İnternetten katılım kapatıldı.') -eq 2 -and (Get-MessageCount 'playit aracı kapatıldı.') -eq 1) 'true -> false while running -> IPC stop, kapali'
$status.Status = 'starting'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
Update-ManagementSettings
Check ($script:launchCount -eq 1) 'turned on before the server is ready -> waits'
Receive-ServerLine $ready
Check ($script:launchCount -eq 2 -and (Ib).Status -ceq 'connecting') '... and starts on Server started'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= S10: shutdown order (playit before BDS stop) =================
Reset-HostState $true
Receive-ServerLine $ready
$script:playitState = Get-PlayitdState 'running'
Invoke-Poll
$childProc = $script:lastTunnel
$script:orderValue.Clear()
$script:shutdown = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $shutdown
Invoke-Poll
Reset-InternetRetry
Sync-InternetSetting
Check (-not ($script:orderValue -contains 'ipc:get_state') -and $script:launchCount -eq 1) 'during shutdown: no polling, no retry, no start'
Step-ServerShutdown $shutdown
Check ($shutdown.Stage -ceq 'stop' -and $shutdown.InternetStopped -and -not ($script:rawItems -contains 'stop')) 'ps-14: playit stopped first; BDS stop waits for the next pass'
Step-ServerShutdown $shutdown
$orderArray = @($script:orderValue)
$iStop = [array]::IndexOf($orderArray, 'ipc:stop'); $iBds = [array]::IndexOf($orderArray, 'bds:stop'); $iOff = [array]::IndexOf($orderArray, 'durum:off')
Check ($iStop -ge 0 -and $iBds -gt $iStop -and $iOff -gt $iStop -and $iOff -lt $iBds -and $shutdown.Stage -ceq 'wait') ('IPC stop and Internet kapali before BDS stop: ' + ($orderArray -join ','))
$m = Get-Messages
Check ([array]::IndexOf($m, 'playit aracı kapatıldı.') -ge 0 -and [array]::IndexOf($m, 'playit aracı kapatıldı.') -lt [array]::IndexOf($m, "'stop' gönderildi; dünya kaydediliyor.") -and $childProc.Killed -and $null -eq $script:playit) 'log order; tunnel child killed'
Reset-HostState $true
Receive-ServerLine $ready
$script:ipcStopAccepted = $false
$s = $script:lastFake
Stop-Internet
Check ($s.Killed -and ($s.Waits -join ',') -ceq '10000,5000' -and $s.Disposed -and (Ib).Status -ceq 'off') 'IPC stop ignored -> 10 s wait, then killed'
Stop-Internet
Check ((Ib).Status -ceq 'off' -and (Get-MessageCount 'playit aracı kapatıldı.') -eq 1) 'Internet-Durdur is idempotent'

# ================= S11: failures stay inside the internet code =================
Reset-HostState $true
Receive-ServerLine $ready
$script:pdError = 'IPC patladı'
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'İnternetten katılımda beklenmedik bir sorun oluştu. Ayrıntı sunucu logunda.' -and (Get-MessageCount 'ERROR (internetten katılım): IPC patladı') -eq 1) 'exception in polling -> caught, hata + log'
$script:pdError = $null
Stop-Internet
$script:startError = 'Sistem belirtilen dosyayı bulamıyor'
Reset-InternetRetry
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq 'İnternetten katılım başlatılamadı. Ayrıntı sunucu logunda.' -and (Get-MessageCount 'ERROR: internetten katılım başlatılamadı: Sistem belirtilen dosyayı bulamıyor') -eq 1 -and $null -eq $script:playit) 'exception while starting playitd -> caught, hata + log'
$script:startError = $null
Reset-InternetRetry
$script:playitState = Get-PlayitdState 'running'
$script:tunnelError = 'powershell yok'
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Get-MessageCount 'ERROR (internetten katılım): powershell yok') -eq 1) 'exception while starting the Tunel child -> caught'
$script:tunnelError = $null
$script:statusWriteError = $true
$wasThrown = $false
try { Set-InternetStatus 'on' 'x.y' } catch { $wasThrown = $true }
$script:statusWriteError = $false
Check (-not $wasThrown -and (Get-MessageCount 'WARNING: status.json yazılamadı: disk dolu') -eq 1) 'status.json write failure -> warning only'
$script:ipcStopAccepted = $false
$script:lastFake.WaitFails = $true
$script:shutdown = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $shutdown
$wasThrown = $false
try { Step-ServerShutdown $shutdown; Step-ServerShutdown $shutdown } catch { $wasThrown = $true }
Check (-not $wasThrown -and $script:rawItems -contains 'stop' -and (Ib).Status -ceq 'off' -and @(Get-Messages | Where-Object { $_ -like 'WARNING: playit aracı kapatılırken sorun:*' }).Count -eq 1 -and $null -eq $script:playit) 'failure while stopping playitd -> warning, BDS stop still sent'
$script:shutdown = $null
# Even if Internet-Durdur itself threw, BDS 'stop' is sent; the 120 s save timer starts after the playit shutdown.
Reset-HostState $true
Receive-ServerLine $ready
$realStop = ${function:Stop-Internet}
function Stop-Internet { Start-Sleep -Milliseconds 400; throw 'beklenmedik' }
$script:shutdown = Start-ServerShutdown $false
$script:listResult = 0
Step-ServerShutdown $script:shutdown
$stage1 = $script:shutdown.Stage
$earlier = Get-Date
$wasThrown = $false
try { Step-ServerShutdown $script:shutdown; Step-ServerShutdown $script:shutdown } catch { $wasThrown = $true }
${function:Stop-Internet} = $realStop
Check ($stage1 -ceq 'stop' -and -not $wasThrown -and $script:rawItems[$script:rawItems.Count - 1] -ceq 'stop' -and $script:shutdown.Stage -ceq 'wait' -and ($script:shutdown.StopTime - $earlier).TotalMilliseconds -ge 350) ('Internet-Durdur throwing -> BDS stop still sent; StopZamani after playit shutdown (' + [int]($script:shutdown.StopTime - $earlier).TotalMilliseconds + ' ms)')
$script:shutdown = $null
Stop-Internet

# ================= S12: real helpers (start info, Tunel child, stderr drain) =================
$psi = Get-PlayitStartInfo
$expectedArg = '--secret-path "' + $PlayitToml + '" --socket-path \\.\pipe\' + $testPipe + ' --log-path "' + $PlayitLogFile + '"'
Check ($psi.FileName -ceq $PlayitExe -and $psi.Arguments -ceq $expectedArg) ('playitd arguments: ' + $psi.Arguments)
Check ($psi.WorkingDirectory -ceq $InternetDataDir -and -not $psi.UseShellExecute -and $psi.CreateNoWindow -and $psi.RedirectStandardInput -and $psi.RedirectStandardError -and -not $psi.RedirectStandardOutput) 'playitd start info: hidden, stdin+stderr redirected, working dir = data folder'
Check ($psi.EnvironmentVariables['API_BASE'] -ceq 'https://api.playit.gg' -and $psi.StandardErrorEncoding.WebName -eq 'utf-8' -and $psi.StandardErrorEncoding.GetPreamble().Length -eq 0) 'API_BASE pinned; stderr decoded as UTF-8'
Check (-not $psi.Arguments.Contains($secretValue)) 'secret not on the playitd command line'
Remove-Item -LiteralPath $PlayitToml -Force
Remove-Item -LiteralPath $InternetFile -Force -ErrorAction SilentlyContinue
$tc = & $script:realTunnelStart
$finished = $tc.WaitForExit(60000)
$tk = $null; if ($finished) { $tk = $tc.ExitCode }
Check ($finished -and $tk -eq 1 -and (Read-InternetState).RejectionMessage -ceq $T.kurulum) ('real Tunel child (hidden powershell, scratch copy) -> exit ' + $tk + ', wrote internet.json')
Check ($tc.StartInfo.Arguments -ceq ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $InternetScript + '" -Operation Tunnel') -and $tc.StartInfo.CreateNoWindow) 'Tunel child command line'
$tc.Dispose()
Write-SecretKey $secretValue
Reset-HostState $true
$ms = New-Object System.IO.MemoryStream (, [Text.Encoding]::UTF8.GetBytes("ilk satır`nikinci`n"))
$script:playitStderr = New-Object System.IO.StreamReader($ms)
$script:playitError = $script:playitStderr.ReadLineAsync()
Read-PlayitStderr 500
$lines = @($script:writer.ToString() -split "`r?`n" | Where-Object { $_ })
Check (($lines -join '|') -ceq '[playit] ilk satır|[playit] ikinci' -and $null -eq $script:playitError) 'stderr lines -> host log with [playit] prefix; EOF ends draining'
$srv = New-Object System.IO.Pipes.AnonymousPipeServerStream([System.IO.Pipes.PipeDirection]::Out)
$cli = New-Object System.IO.Pipes.AnonymousPipeClientStream([System.IO.Pipes.PipeDirection]::In, $srv.ClientSafePipeHandle)
$script:playitStderr = New-Object System.IO.StreamReader($cli)
$script:playitError = $script:playitStderr.ReadLineAsync()
$sw = [Diagnostics.Stopwatch]::StartNew(); Read-PlayitStderr; $sw.Stop()
Check ($sw.ElapsedMilliseconds -lt 200 -and $null -ne $script:playitError) ('no stderr data -> returns at once (' + $sw.ElapsedMilliseconds + ' ms)')
$b = [Text.Encoding]::UTF8.GetBytes("geç gelen`n"); $srv.Write($b, 0, $b.Length); $srv.Flush()
Read-PlayitStderr 1000
Check (($script:writer.ToString()) -match '\[playit\] geç gelen') 'late stderr line drained'
$srv.Dispose(); Read-PlayitStderr 1000; $cli.Dispose()

# ================= S13: durum.json shape and secret hygiene =================
$j = $script:statusJsons[$script:statusJsons.Count - 1] | ConvertFrom-Json
Check ((@($j.Internet.PSObject.Properties | ForEach-Object { $_.Name }) -join ',') -ceq 'Status,Address,Port,Message,WebsiteLink' -and $j.Internet.Port -eq 19132) 'durum.json Internet keys and Port'
$all = ($script:statusJsons -join "`n")
$innerText = ''; if (Test-Path -LiteralPath $InternetFile) { $innerText = [IO.File]::ReadAllText($InternetFile) }
Check ($script:statusJsons.Count -gt 50 -and -not $all.Contains($secretValue) -and -not $innerText.Contains($secretValue)) ('secret never in durum.json snapshots (' + $script:statusJsons.Count + ') / internet.json')

# ================= S14: existing behavior unchanged (old host tests, InternetAcik = false) =================
Reset-HostState $false
$script:settings = Get-ManagementSettings
$script:history = [ordered]@{}
$script:listResult = $null
$script:matched.Clear()
Check ((Get-SpawnedPlayer '[2026-12-06 01:00:00:000 INFO] Player Spawned: Steve xuid: 2535412345678901, pfid: 3f2a') -ceq 'Steve') 'old: spawn line -> Steve'
$k = Get-WelcomeCommand 'Steve' 3 $script:settings
Check ($k -ceq 'tellraw "Steve" {"rawtext":[{"text":"\u00a7eHo\u015f geldin Steve! \u015eu an sunucuda 3 ki\u015fi var."}]}') 'old: default welcome command'
$now = Get-Date
Check ((Test-AutoShutdownDue 60 $now.AddMinutes(-61) 0 'running' $now) -and -not (Test-AutoShutdownDue 60 $now.AddMinutes(-59) 0 'running' $now) -and -not (Test-AutoShutdownDue 0 $now.AddMinutes(-600) 0 'running' $now)) 'old: auto-shutdown decision'
$script:statusWriting = 0
Receive-ServerLine $ready
Check ($status.Status -eq 'running' -and $null -ne $script:idleSince -and $script:statusWriting -eq 1 -and $script:launchCount -eq 0) 'old: ready -> one durum write, BosBaslangic set'
Receive-ServerLine '[2026-12-06 01:00:01:000 INFO] Player connected: Steve, xuid: 111'
$script:rawItems.Clear()
Receive-ServerLine '[2026-12-06 01:00:02:000 INFO] Player Spawned: Steve xuid: 111, pfid: abc'
Check ($script:rawItems.Count -eq 1 -and $script:rawItems[0] -like 'tellraw "Steve" *sunucuda 1 ki\u015fi*' -and (Get-MessageCount 'Hoş geldin mesajı gönderildi: Steve') -eq 1) 'old: welcome sent once'
Receive-ServerLine '[2026-12-06 01:00:03:000 INFO] Player Spawned: Steve xuid: 111, pfid: abc'
Check ($script:rawItems.Count -eq 1) 'old: no second welcome'
$script:statusWriting = 0
Receive-ServerLine 'Player disconnected: Steve, xuid: 111, pfid: abc'
Check ($null -ne $script:idleSince -and $script:statusWriting -eq 1) 'old: last player left -> BosBaslangic set and written'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"AutoShutdownMinutes":90,"WelcomeEnabled":false}')
$script:statusWriting = 0
Update-ManagementSettings
Check ($script:statusWriting -eq 1 -and $status.AutoShutdownMinutes -eq 90 -and (Get-MessageCount 'Hoş geldin mesajı kapatıldı.') -eq 1 -and (Get-MessageCount 'Otomatik kapanma ayarı değişti. Kimse bağlı değilken 90 dakika sonra sunucu otomatik kapanır.') -eq 1) 'old: settings change -> one durum write + logs'
Update-ManagementSettings
Check ($script:statusWriting -eq 1 -and (Get-MessageCount 'İnternetten katılım kapatıldı.') -eq 0) 'old: reload unchanged -> no write, no internet log'
$script:idleSince = (Get-Date).AddMinutes(-91)
$script:rawItems.Clear()
$kk = $null
if (Test-AutoShutdownDue ([int]$script:settings.AutoShutdownMinutes) $script:idleSince $playerDetails.Count ([string]$status.Status) (Get-Date)) { $kk = Start-ServerShutdown $false $true }
Check ($kk -and $kk.Automatic -and $status.Status -eq 'stopping' -and $script:rawItems[0] -eq 'list') 'old: idle 91 min -> automatic shutdown, list sent'
$script:listResult = 1
Step-ServerShutdown $kk
Check ($kk.Stage -eq 'cancel' -and $status.Status -eq 'running' -and (Get-MessageCount 'Otomatik kapanış iptal edildi: oyuncu bağlandı.') -eq 1) 'old: someone joined -> cancelled'
$kk = Start-ServerShutdown $false
$script:listResult = 2
Step-ServerShutdown $kk
Check ($kk.Stage -eq 'countdown' -and (Get-MessageCount 'Kapatma isteği alındı.') -eq 1) 'old: manual + players -> countdown'
$kk.End = (Get-Date).AddSeconds(-1)
$script:rawItems.Clear()
Step-ServerShutdown $kk
Check ($kk.Stage -eq 'stop' -and @($script:rawItems | Where-Object { $_ -like 'tellraw @a*' }).Count -ge 1) 'old: countdown end -> announcement, stop stage'
Step-ServerShutdown $kk; Step-ServerShutdown $kk
Check ($kk.Stage -eq 'wait' -and $script:rawItems[$script:rawItems.Count - 1] -eq 'stop' -and (Get-MessageCount "'stop' gönderildi; dünya kaydediliyor.") -eq 1) 'old: stop sent'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ================= S15: fixes of this round =================
Reset-HostState $true
Receive-ServerLine $ready
Write-InnerState @{ AgentId = $agent; TunnelId = 'n-1' }
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'n-1' 'yeni.gl.joinmc.link:19132'))
Invoke-Poll
Check ((Ib).Status -ceq 'on') 'S15 setup: acik'
# ps-3: any tunnel on the agent that forwards to the panel port stops playitd
$panelRedirected = 0
foreach ($target in @('127.0.0.1:19150', 'localhost:19150', '[::1]:19150', '192.168.1.10 (http: 19150, https: 443)')) {
  $script:orderValue.Clear()
  $script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'n-1' 'yeni.gl.joinmc.link:19132'), (New-Tunnel 'w-1' 'web.gl.at.ply.gg:5555' $target))
  Invoke-Poll
  $ok = ((Ib).Status -ceq 'error' -and (Ib).Message -like '*yönetim paneline (bağlantı noktası 19150)*playit.gg/account/tunnels*' -and $null -eq $script:playit -and $script:orderValue -contains 'ipc:stop')
  $n = $script:launchCount
  Invoke-Poll; Invoke-Poll
  Check ($ok -and $script:launchCount -eq $n -and (Ib).Status -ceq 'error') ('ps-3: tunnel to ' + $target + ' -> playitd stopped, hata, not restarted by polls')
  Reset-InternetRetry
}
Check ((Get-MessageCount 'WARNING: playit.gg hesabındaki bir tünel yönetim paneline yönlendiriyor; playit aracı durduruldu.') -eq 4) 'ps-3: logged each time'
$script:playitState = Get-PlayitdState 'running' @((New-Tunnel 'n-1' 'yeni.gl.joinmc.link:19132'), (New-Tunnel 'w-2' 'web.gl.at.ply.gg:5555' '127.0.0.1:191500'), (New-Tunnel 'w-3' 'web2.gl.at.ply.gg:5555' '10.19.150.1:80'))
Invoke-Poll
Check ((Ib).Status -ceq 'on' -and $null -ne $script:playit) 'ps-3: other ports that only contain the digits 19150 are not matched'

# ps-5: "Server started." while a shutdown requested during loading is running
Reset-HostState $true
$script:shutdown = Start-ServerShutdown $false
$writing = $script:statusWriting
Receive-ServerLine $ready
Check ($status.Status -ceq 'stopping' -and $script:launchCount -eq 0 -and $null -eq $script:idleSince -and $script:statusWriting -eq $writing -and (Get-MessageCount 'Sunucu hazır oldu ama kapanış sürüyor; internetten katılım başlatılmadı.') -eq 1) 'ps-5: ready during shutdown -> stays kapaniyor, playitd not started, nothing written'
$script:shutdown = $null

# ps-14: a player who joins while playit is being stopped cancels the automatic shutdown before 'stop' is sent
Reset-HostState $true
Receive-ServerLine $ready
$script:shutdown = Start-ServerShutdown $false $true
$script:listResult = 0
Step-ServerShutdown $script:shutdown
Check ($script:shutdown.Stage -ceq 'stop') 'ps-14: nobody online -> stop stage'
Step-ServerShutdown $script:shutdown
Check ($null -eq $script:playit -and -not ($script:rawItems -contains 'stop') -and $script:shutdown.Stage -ceq 'stop') 'ps-14: first pass stops playit only'
Receive-ServerLine '[2026-12-06 10:00:05:000 INFO] Player connected: Alex, xuid: 222'
Step-ServerShutdown $script:shutdown
Check ($script:shutdown.Stage -ceq 'cancel' -and -not ($script:rawItems -contains 'stop') -and $status.Status -ceq 'running' -and (Get-MessageCount 'Otomatik kapanış iptal edildi: oyuncu bağlandı.') -eq 1) 'ps-14: player joined meanwhile -> cancelled, stop never sent'
$script:shutdown = $null
$n = $script:launchCount
Invoke-Poll
Check ($script:launchCount -eq $n + 1 -and $null -ne $script:playit) 'ps-14: after the cancel the poll starts playitd again'

# ps-15: 'Bağlantıyı kaldır' turns InternetAcik off, then stops playitd -> not a crash
Reset-HostState $true
Receive-ServerLine $ready
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":false}')
$script:lastFake.HasExited = $true; $script:lastFake.ExitCode = 0
Invoke-Poll
Check ((Ib).Status -ceq 'off' -and $null -eq $script:playit -and $null -eq $script:playitAgainTime -and @(Get-Messages | Where-Object { $_ -like 'WARNING: playit aracı beklenmedik*' }).Count -eq 0 -and (Get-MessageCount 'İnternetten katılım kapatıldı.') -eq 1) 'ps-15: exit after InternetAcik=false -> kapali, no warning, no restart'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"InternetEnabled":true}')
Reset-HostState $true
Receive-ServerLine $ready
$script:lastFake.HasExited = $true; $script:lastFake.ExitCode = 3
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and $null -ne $script:playitAgainTime -and (Get-MessageCount 'WARNING: playit aracı beklenmedik şekilde kapandı (çıkış kodu 3).') -eq 1) 'ps-15: real crash (InternetAcik still true) -> warning and restart as before'
Remove-Item -LiteralPath $ManagementSettingsFile -Force

# ps-20: Yeniden dene clears an old refusal so a transient error does not restore the 30-minute block
Reset-HostState $true
Receive-ServerLine $ready
Write-InnerState @{ AgentId = $agent; Rejected = (Get-Date).ToString('s'); RejectionMessage = $T.premium; LastAttempt = (Get-Date).ToString('s') }
$script:playitState = Get-PlayitdState 'running'
Invoke-Poll
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq $T.premium -and $script:tunnelCount -eq 0) 'ps-20: refusal < 30 min -> hata, no child'
Reset-InternetRetry
Check ($null -eq (Read-InternetState).Rejected -and $script:tunnelCount -eq 1) 'ps-20: Yeniden dene -> Reddedildi cleared in internet.json, child started'
$inner = Read-InternetState; $inner.RejectionMessage = $T.ag; $inner.LastAttempt = (Get-Date).ToString('s'); & $script:realInnerWrite $inner   # like Islem-Tunel exit 1: Reddedildi kept as found
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 1
Invoke-Poll
$script:tunnelLastAttempt = (Get-Date).AddSeconds(-61)
Invoke-Poll
Check ($script:tunnelCount -eq 2) 'ps-20: after a transient error the next attempt comes after 60 s (no 30-minute block)'
$script:lastTunnel.HasExited = $true; $script:lastTunnel.ExitCode = 1
Write-InnerState @{ AgentId = $agent; Rejected = '2026-01-01T00:00:00'; RejectionMessage = 'x'; LastAttempt = (Get-Date).ToString('s') }
$script:tunnelProcess = New-FakeProcess
Reset-InternetRetry
Check ((Read-InternetState).Rejected -ceq '2026-01-01T00:00:00') 'ps-20: a running child owns internet.json -> not touched'
$script:tunnelProcess = $null

# ps-19 (host side): the per-user pipe is still held by a playitd from another folder -> specific hata, not started
Reset-HostState $true
$origPipe = ${function:Test-PlayitPipe}
function Test-PlayitPipe { $true }
Receive-ServerLine $ready
Check ((Ib).Status -ceq 'error' -and (Ib).Message -ceq "Başka bir kurulumdan kalan playit aracı çalışıyor; bilgisayarı yeniden başlatın ya da Görev Yöneticisi'nden playitd'yi kapatın." -and $script:launchCount -eq 0 -and $script:extraCall -eq 1) 'ps-19: pipe still held after the cleanup -> hata, playitd not started'
${function:Test-PlayitPipe} = $origPipe

# ps-9: the stop backup is skipped when BDS exited before it was ready and nobody asked it to stop (finally block text)
$tryFinally = ($ast.FindAll({ param($n) $n -is [Management.Automation.Language.TryStatementAst] }, $false) | Where-Object { $_.Finally -and $_.Finally.Extent.Text -match 'New-Backup' } | Select-Object -First 1)
$ft = $tryFinally.Finally.Extent.Text
$iPower = $ft.IndexOf('Restore-PowerSettings'); $iInt = $ft.IndexOf('Stop-Internet'); $iBak = $ft.IndexOf('New-Backup')
Check ($iPower -gt 0 -and $iPower -lt $iInt -and $iInt -lt $iBak) 'ps-8: finally restores power before stopping playit and before the backup'
Check ($ft -match 'elseif \(\$serverStarted -and -not \$readyBecame -and -not \$shutdown\)' -and $ft -match 'Write-FileAtomic \$LastShutdownFile') 'ps-9 / ps-13: unready crash skips the backup; son-kapanis.json written via temp file + replace'

Check (-not ($script:writer.ToString()).Contains($secretValue)) 'secret never in the host log'
Write-Outcome

# Shared test setup (dot-source from a test script): builds a fake install in the scratch work folder whose common.ps1 copy points
# every internet path at scratch, uses unique test pipe/mutex names and a CLOSED localhost port as API base and as
# download URL, so nothing can reach the real %LOCALAPPDATA%\MinecraftServerPanel, the network, or live data.
param([string]$TestName = 'test')
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
$S = Get-TestWorkDir 'ps'
$Canli = Join-Path $RepoRoot 'app'   # app folder of this repository (never the live install)
if ($Canli -like '*mcserver*') { throw 'refusing to use the live install' }
$GercekVeri = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'MinecraftServerPanel'
$GercekVarmiydi = Test-Path -LiteralPath $GercekVeri

$calisma = Join-Path $S ('work\' + $TestName)
if (Test-Path -LiteralPath $calisma) { Remove-Item -LiteralPath $calisma -Recurse -Force }
$sahteKok = Join-Path $calisma 'fake'
$sahteYon = Join-Path $sahteKok 'app'
$veriYolu = Join-Path $calisma 'data'
New-Item -ItemType Directory -Path $sahteYon -Force | Out-Null
foreach ($f in 'common.ps1', 'internet.ps1', 'server-host.ps1', 'stop.ps1', 'start.ps1', 'update.ps1', 'restore.ps1') { Copy-Item -LiteralPath (Join-Path $Canli $f) -Destination (Join-Path $sahteYon $f) }

# a port that is closed right now (bind to 0, read the port, release it)
$l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0); $l.Start(); $kapaliPort = $l.LocalEndpoint.Port; $l.Stop()
$testBoru = 'msp-test-pipe-' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
$testMutex = 'Local\MSP-Test-Internet-' + [Guid]::NewGuid().ToString('N').Substring(0, 12)

$ortakYol = Join-Path $sahteYon 'common.ps1'
$metin = [IO.File]::ReadAllText($ortakYol, [Text.Encoding]::UTF8)
$degisim = [ordered]@{
  "`$InternetDataDir      = [IO.Path]::Combine(`$LocalAppData, 'MinecraftServerPanel', 'playit')   # %LOCALAPPDATA%\MinecraftServerPanel\playit" = "`$InternetDataDir      = '$veriYolu'   # TEST"
  "`$InternetMutexName  = 'Local\MinecraftServerPanel.Internet'" = "`$InternetMutexName  = '$testMutex'"
  "`$PlayitPipeName     = Get-PlayitPipeName ([Environment]::UserName)" = "`$PlayitPipeName     = '$testBoru'"
  "`$PlayitUrl       = 'https://github.com/playit-cloud/playit-agent/releases/download/v2.1.0/playitd-windows-x86_64-signed.exe'" = "`$PlayitUrl       = 'http://127.0.0.1:$kapaliPort/none.exe'"
  "`$PlayitApi         = 'https://api.playit.gg'" = "`$PlayitApi         = 'http://127.0.0.1:$kapaliPort'"
}
foreach ($k in $degisim.Keys) {
  if (-not $metin.Contains($k)) { throw "patch anchor not found in common.ps1 copy: $k" }
  $metin = $metin.Replace($k, $degisim[$k])
}
foreach ($yasak in 'MinecraftServerPanel''', 'Local\MinecraftServerPanel.Internet''', 'api.playit.gg''', 'github.com/') {
  if ($metin.Contains($yasak)) { throw "patched common.ps1 copy still contains $yasak" }
}
[IO.File]::WriteAllText($ortakYol, $metin, (New-Object System.Text.UTF8Encoding($true)))

[void][IO.Directory]::CreateDirectory((Join-Path $sahteKok 'bedrock'))   # v3.0 layout: the Bedrock server lives in <root>\bedrock
[IO.File]::WriteAllText((Join-Path $sahteKok 'bedrock\server.properties'), "server-name=Test`r`nserver-port=19132`r`nserver-portv6=19133`r`nserver-udp-ports=19132`r`ntransport=nethernet`r`nlevel-name=Test`r`nallow-list=true`r`n", (New-Object System.Text.UTF8Encoding($false)))

$script:testPassCount = 0; $script:testFailCount = 0
function Kontrol([bool]$kosul, [string]$ad) {
  if ($kosul) { $script:testPassCount++; Write-Host ('PASS  ' + $ad) } else { $script:testFailCount++; Write-Host ('FAIL  ' + $ad) -ForegroundColor Red }
}
function Bayt-Dokumu([string]$yol) { (([IO.File]::ReadAllBytes($yol)) | ForEach-Object { $_.ToString('X2') }) -join ' ' }
function Bom-Var([string]$yol) { $b = [IO.File]::ReadAllBytes($yol); return ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) }
function Sonuc-Yaz {
  Write-Host ''
  if ($GercekVarmiydi) { Write-Host "NOTE  real data folder already existed before the tests; creation check skipped" }
  elseif (Test-Path -LiteralPath $GercekVeri) { $script:testFailCount++; Write-Host "FAIL  real data folder was created: $GercekVeri" -ForegroundColor Red }
  else { $script:testPassCount++; Write-Host 'PASS  real %LOCALAPPDATA%\MinecraftServerPanel was never created' }
  Write-Host ('RESULT: ' + $script:testPassCount + ' passed, ' + $script:testFailCount + ' failed')
}

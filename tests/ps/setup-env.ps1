# Shared test setup (dot-source from a test script): builds a fake install in the scratch work folder whose common.ps1 copy points
# every internet path at scratch, uses unique test pipe/mutex names and a CLOSED localhost port as API base and as
# download URL, so nothing can reach the real %LOCALAPPDATA%\MinecraftServerPanel, the network, or live data.
param([string]$TestName = 'test')
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
$S = Get-TestWorkDir 'ps'
$Live = Join-Path $RepoRoot 'app'   # app folder of this repository (never the live install)
if ($Live -like '*mcserver*') { throw 'refusing to use the live install' }
$RealData = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'MinecraftServerPanel'
$RealExisted = Test-Path -LiteralPath $RealData

$work = Join-Path $S ('work\' + $TestName)
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
$fakeRoot = Join-Path $work 'fake'
$fakeApp = Join-Path $fakeRoot 'app'
$dataPath = Join-Path $work 'data'
New-Item -ItemType Directory -Path $fakeApp -Force | Out-Null
foreach ($f in 'common.ps1', 'internet.ps1', 'server-host.ps1', 'stop.ps1', 'start.ps1', 'update.ps1', 'auto-update.ps1', 'restore.ps1', 'java.ps1', 'live-backup.ps1') { Copy-Item -LiteralPath (Join-Path $Live $f) -Destination (Join-Path $fakeApp $f) }

# a port that is closed right now (bind to 0, read the port, release it)
$l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0); $l.Start(); $closedPort = $l.LocalEndpoint.Port; $l.Stop()
$testPipe = 'msp-test-pipe-' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
$testMutex = 'Local\MSP-Test-Internet-' + [Guid]::NewGuid().ToString('N').Substring(0, 12)

$commonPath = Join-Path $fakeApp 'common.ps1'
$textValue = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$change = [ordered]@{
  "`$InternetDataDir      = [IO.Path]::Combine(`$LocalAppData, 'MinecraftServerPanel', 'playit')   # %LOCALAPPDATA%\MinecraftServerPanel\playit" = "`$InternetDataDir      = '$dataPath'   # TEST"
  "`$InternetMutexName  = 'Local\MinecraftServerPanel.Internet'" = "`$InternetMutexName  = '$testMutex'"
  "`$PlayitPipeName     = Get-PlayitPipeName ([Environment]::UserName)" = "`$PlayitPipeName     = '$testPipe'"
  "`$PlayitUrl       = 'https://github.com/playit-cloud/playit-agent/releases/download/v2.1.0/playitd-windows-x86_64-signed.exe'" = "`$PlayitUrl       = 'http://127.0.0.1:$closedPort/none.exe'"
  "`$PlayitApi         = 'https://api.playit.gg'" = "`$PlayitApi         = 'http://127.0.0.1:$closedPort'"
  "`$CloudDataDir      = [IO.Path]::Combine(`$LocalAppData, 'MinecraftServerPanel', 'cloud')" = "`$CloudDataDir      = '$work\cloud-data'   # TEST"
  "function Start-CloudWorker {" = "function Start-CloudWorker { [IO.File]::AppendAllText('$work\cloud-worker-calls.txt', ('start ' + `$CloudDataDir + [Environment]::NewLine)); return `$true }`r`nfunction Start-CloudWorkerReal {"
}
foreach ($k in $change.Keys) {
  if (-not $textValue.Contains($k)) { throw "patch anchor not found in common.ps1 copy: $k" }
  $textValue = $textValue.Replace($k, $change[$k])
}
foreach ($forbidden in 'MinecraftServerPanel''', 'Local\MinecraftServerPanel.Internet''', 'api.playit.gg''', 'github.com/') {
  if ($textValue.Contains($forbidden)) { throw "patched common.ps1 copy still contains $forbidden" }
}
[IO.File]::WriteAllText($commonPath, $textValue, (New-Object System.Text.UTF8Encoding($true)))

[void][IO.Directory]::CreateDirectory((Join-Path $fakeRoot 'bedrock'))   # v3.0 layout: the Bedrock server lives in <root>\bedrock
[IO.File]::WriteAllText((Join-Path $fakeRoot 'bedrock\server.properties'), "server-name=Test`r`nserver-port=19132`r`nserver-portv6=19133`r`nserver-udp-ports=19132`r`ntransport=nethernet`r`nlevel-name=Test`r`nallow-list=true`r`n", (New-Object System.Text.UTF8Encoding($false)))

# Keys of management-settings.json that Get-ManagementSettings returns: the panel's ManagementKeys (ServerPanel.cs) minus the
# keys only the panel uses. Tests compare against this list, so a new setting needs no test edits, and a key added to only one
# of the two sides fails.
$PanelOnlySettingKeys = @('PinHash', 'World3DPackPath')
$mk = [regex]::Match([IO.File]::ReadAllText((Join-Path $Live 'src\ServerPanel.cs'), [Text.Encoding]::UTF8), 'static readonly string\[\] ManagementKeys = \{([^}]*)\}')
if (-not $mk.Success) { throw 'ManagementKeys not found in ServerPanel.cs' }
$ExpectedSettingKeys = @([regex]::Matches($mk.Groups[1].Value, '"([A-Za-z0-9]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $PanelOnlySettingKeys -notcontains $_ } | Sort-Object)
if ($ExpectedSettingKeys.Count -lt 10) { throw 'ManagementKeys in ServerPanel.cs could not be read' }
function Test-SettingKeys($a) { return ((@($a.Keys | ForEach-Object { [string]$_ } | Sort-Object) -join ',') -ceq ($ExpectedSettingKeys -join ',')) }

$script:testPassCount = 0; $script:testFailCount = 0
function Check([bool]$cond, [string]$itemName) {
  if ($cond) { $script:testPassCount++; Write-Host ('PASS  ' + $itemName) } else { $script:testFailCount++; Write-Host ('FAIL  ' + $itemName) -ForegroundColor Red }
}
function Get-ByteDump([string]$pathValue) { (([IO.File]::ReadAllBytes($pathValue)) | ForEach-Object { $_.ToString('X2') }) -join ' ' }
function Bom-Var([string]$pathValue) { $b = [IO.File]::ReadAllBytes($pathValue); return ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) }
function Write-Outcome {
  Write-Host ''
  if ($RealExisted) { Write-Host "NOTE  real data folder already existed before the tests; creation check skipped" }
  elseif (Test-Path -LiteralPath $RealData) { $script:testFailCount++; Write-Host "FAIL  real data folder was created: $RealData" -ForegroundColor Red }
  else { $script:testPassCount++; Write-Host 'PASS  real %LOCALAPPDATA%\MinecraftServerPanel was never created' }
  Write-Host ('RESULT: ' + $script:testPassCount + ' passed, ' + $script:testFailCount + ' failed')
}

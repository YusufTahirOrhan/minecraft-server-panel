# java-update.ps1 run for real in a scratch install against a LOOPBACK fake of the PaperMC and Adoptium APIs (tests\ps\helpers.ps1
# Start-HttpServer) with a FAKE java.exe (tests\ps\fake-java.cs) inside a test runtime ZIP: first install (EULA required),
# up to date, new build + backup, SHA-256 mismatch, failed smoke test (rollback), newest old-* kept, upgrade with a new runtime,
# -Check, refused while the server runs or another update runs. The Bedrock folder must stay untouched. No network, no real Java.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'java-update'
. (Join-Path $PSScriptRoot 'helpers.ps1')
trap { Write-Host ('FAIL  unexpected error: ' + $_ + ' ' + $_.InvocationInfo.PositionMessage) -ForegroundColor Red; [Environment]::Exit(1) }   # the loopback fake would keep the process alive
$commonText = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$tag = [Guid]::NewGuid().ToString('N').Substring(0, 10)
$commonText = [regex]::Replace($commonText, "'Local\\MinecraftServerPanel\.(Host|Update|Restore|Panel|AutoUpdate)'", { param($m) "'Local\MSP-Test-" + $tag + '.' + $m.Groups[1].Value + "'" })
[IO.File]::WriteAllText($commonPath, $commonText, (New-Object Text.UTF8Encoding($true)))
. $commonPath
. (Join-Path $fakeApp 'java.ps1')
Check ($HostMutexName -like 'Local\MSP-Test-*' -and $UpdateMutexName -like 'Local\MSP-Test-*' -and $MaintenanceMutexName -like 'Local\MSP-Test-*') 'scratch common.ps1 uses unique test mutex names'
Use-Edition 'java'
$utf8n = New-Object Text.UTF8Encoding($false)
$PsExe = Join-Path $PSHOME 'powershell.exe'
$updateScript = Join-Path $fakeApp 'java-update.ps1'
$updateOriginal = [IO.File]::ReadAllText((Join-Path $Live 'java-update.ps1'), [Text.Encoding]::UTF8)
$updateJson = Join-Path $fakeApp 'update.json'
[IO.File]::WriteAllText($ManagementSettingsFile, '{"ServerEdition":"java","Language":"en"}', $utf8n)
Copy-Item -LiteralPath (Join-Path $Live 'VERSION') -Destination (Join-Path $fakeApp 'VERSION')
$appVersion = ([IO.File]::ReadAllText((Join-Path $Live 'VERSION'))).Trim()

# java-update.ps1 copy whose API addresses and allowed download addresses point at the loopback fake ($addr: 'http://127.0.0.1:<port>').
function Set-UpdateAddress([string]$addr) {
  $t = $updateOriginal
  $change = [ordered]@{
    "'https://fill.papermc.io/v3/projects/paper'" = "'" + $addr + "/v3/projects/paper'"
    "'https://api.adoptium.net/v3'" = "'" + $addr + "/adoptium/v3'"
    "'^https://fill-data\.papermc\.io/'" = "'^http://127\.0\.0\.1:[0-9]+/paper-data/'"
    "'^https://github\.com/adoptium/'" = "'^http://127\.0\.0\.1:[0-9]+/adoptium-dl/'"
    "'https://download.geysermc.org/v2/projects'" = "'" + $addr + "/geyser/v2/projects'"
    "'^https://download\.geysermc\.org/'" = "'^http://127\.0\.0\.1:[0-9]+/geyser/'"
  }
  foreach ($k in $change.Keys) {
    if (-not $t.Contains($k)) { throw "patch anchor not found in java-update.ps1: $k" }
    $t = $t.Replace($k, $change[$k])
  }
  if ($t.Contains("'https://")) { throw 'patched java-update.ps1 still contains an https address' }
  [IO.File]::WriteAllText($updateScript, $t, (New-Object Text.UTF8Encoding($true)))
}
$l0 = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0); $l0.Start(); $deadPort = $l0.LocalEndpoint.Port; $l0.Stop()
Set-UpdateAddress ('http://127.0.0.1:' + $deadPort)

function Invoke-JavaUpdate([string]$extra = '') {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($PsExe)
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $updateScript + '" -Panel ' + $extra
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $fakeApp
  $p = [System.Diagnostics.Process]::Start($psi)
  try {
    if (-not $p.WaitForExit(240000)) { try { $p.Kill() } catch { }; return -99 }
    $p.WaitForExit()
    return $p.ExitCode
  } finally { $p.Dispose() }
}
function Read-UpdateJson { try { return ([IO.File]::ReadAllText($updateJson, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null } }
function Get-Sha([byte[]]$b) { $h = [Security.Cryptography.SHA256]::Create(); try { return (-join ($h.ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) } finally { $h.Dispose() } }
function Get-Listing([string]$d) { (@(Get-ChildItem -LiteralPath $d -Recurse -Force | Sort-Object FullName | ForEach-Object { if ($_.PSIsContainer) { $_.FullName + '|folder' } else { $_.FullName + '|' + $_.Length + '|' + $_.LastWriteTimeUtc.Ticks } }) -join "`n") }   # file times only (a folder's time changes when a temporary file in it is deleted)
function Get-RequestPaths($records) { @($records | ForEach-Object { if ($_.Headers -match '^GET (\S+) ') { $Matches[1] } else { '?' } }) }
function Get-JsonText($o) { ConvertTo-Json -InputObject $o -Depth 8 -Compress }
function Get-LatestUpdateLog { $f = Get-ChildItem -LiteralPath $LogsDir -Filter 'update_*.log' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1; if ($f) { return [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) } else { return '' } }
function Clear-UpdateLogs { Get-ChildItem -LiteralPath $LogsDir -Filter 'update_*.log' -ErrorAction SilentlyContinue | Remove-Item -Force }
function Test-NoTemps { -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\runtime-new')) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\runtime.zip.part')) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\paper-new.jar')) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\paper-new.json')) }

# ---- fixtures: fake java.exe in runtime ZIPs, fake paper.jar files ----
$fixtures = Join-Path $work 'fixtures'
$fakeExe = Join-Path $fixtures 'java.exe'
[void][IO.Directory]::CreateDirectory($fixtures)
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'fake-java.cs'))) -OutputAssembly $fakeExe -OutputType ConsoleApplication -ReferencedAssemblies System.Core
Add-Type -AssemblyName System.IO.Compression.FileSystem
function New-RuntimeZip([string]$top, [string]$javaVersion) {
  $d = Join-Path $fixtures ('rt-' + $top)
  [void][IO.Directory]::CreateDirectory((Join-Path $d ($top + '\bin')))
  Copy-Item -LiteralPath $fakeExe -Destination (Join-Path $d ($top + '\bin\java.exe'))
  [IO.File]::WriteAllText((Join-Path $d ($top + '\release')), 'JAVA_VERSION="' + $javaVersion + '"' + "`r`nIMPLEMENTOR=`"test`"`r`n", $utf8n)
  $z = Join-Path $fixtures ($top + '.zip')
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $d $top), $z, [IO.Compression.CompressionLevel]::Optimal, $true)
  return [IO.File]::ReadAllBytes($z)
}
$zip25 = New-RuntimeZip 'jdk-25.0.1+8-jre' '25.0.1'
$zip29 = New-RuntimeZip 'jdk-29+1-jre' '29'
function New-Jar([int]$n) { $b = New-Object byte[] (5000 + $n); $b[0] = 0x50; $b[1] = 0x4B; $b[2] = 3; $b[3] = 4; for ($i = 4; $i -lt $b.Length; $i++) { $b[$i] = [byte](($i * 7 + $n) % 251) }; return ,$b }
$jars = @{}
foreach ($n in 270, 273, 274, 280, 290, 291, 292, 5, 6) { $jars[$n] = New-Jar $n }

$record = Join-Path $work 'fake-java-record.txt'
$env:FAKE_JAVA_LOG = $record
$env:FAKE_JAVA_PATCH = ''
function Read-RecordShared { $fs = New-Object IO.FileStream($record, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]'ReadWrite, Delete'); try { return (New-Object IO.StreamReader($fs)).ReadToEnd() } finally { $fs.Dispose() } }
# The fake server appends to the record while the test reads it: share the file and retry while it is busy.
function Get-RecordText { for ($i = 0; $i -lt 50; $i++) { if (-not [IO.File]::Exists($record)) { return '' }; try { return (Read-RecordShared) } catch { Start-Sleep -Milliseconds 20 } }; if ([IO.File]::Exists($record)) { return (Read-RecordShared) } else { return '' } }

# Bedrock files that must not change
[IO.File]::WriteAllBytes((Join-Path $BedrockDir 'bedrock_server.exe'), [byte[]](1))
[void][IO.Directory]::CreateDirectory((Join-Path $BedrockDir 'worlds\Test'))
[IO.File]::WriteAllBytes((Join-Path $BedrockDir 'worlds\Test\level.dat'), [byte[]](9, 9))
$bedrockBefore = Get-Listing $BedrockDir

# ---- fake API documents ----
function Get-ProjectJson { Get-JsonText ([ordered]@{ project = @{ id = 'paper'; name = 'Paper' }; versions = [ordered]@{ '27.1' = @('27.1', '27.1-rc-2'); '26.3' = @('26.3.1', '26.3'); '1.21' = @('1.21.11', '1.21.5-pre1') } }) }
function Get-VersionJson([string]$v, [string]$support, [int]$java) { Get-JsonText ([ordered]@{ version = [ordered]@{ id = $v; support = @{ status = $support }; java = [ordered]@{ version = @{ minimum = $java }; flags = @{ recommended = @('-XX:+UseG1GC', '-XX:+ParallelRefProcEnabled', '-XX:G1HeapRegionSize=8M', '-Dusing.aikars.flags=x', '-XX:+Bad&flag') } } }; builds = @() }) }
function Get-BuildsJson([string]$addr, $list) {
  $a = @()
  foreach ($x in $list) {
    $sha = Get-Sha $jars[$x.Id]
    if ($x.WrongSha) { $sha = Get-Sha ([byte[]](1, 2, 3)) }
    $a += [ordered]@{ id = $x.Id; time = '2026-11-01T10:00:00Z'; channel = $x.Channel; commits = @(); downloads = @{ 'server:default' = [ordered]@{ name = ('paper-' + $x.Id + '.jar'); checksums = @{ sha256 = $sha }; size = $jars[$x.Id].Length; url = ($addr + '/paper-data/paper-' + $x.Id + '.jar') } } }
  }
  return (Get-JsonText @($a))
}
function Get-ReleasesJson { Get-JsonText ([ordered]@{ available_lts_releases = @(8, 11, 17, 21, 25, 29); most_recent_lts = 29 }) }
function Get-AssetsJson([string]$addr, [string]$name, [byte[]]$zip) { Get-JsonText @([ordered]@{ release_name = $name; binary = @{ package = [ordered]@{ name = ($name + '.zip'); link = ($addr + '/adoptium-dl/' + $name + '.zip'); checksum = (Get-Sha $zip); size = $zip.Length } } }) }
function New-Reply { @{ Status = 'HTTP/1.1 200 OK'; Body = '' } }
function Start-Fake([int]$count) { $r = @(); for ($i = 0; $i -lt $count; $i++) { $r += New-Reply }; $srv = Start-HttpServer $r; Set-UpdateAddress $srv.Address; return @{ Srv = $srv; Replies = $r; Addr = $srv.Address } }

# ================= A: first install refused without the EULA =================
$code = Invoke-JavaUpdate '-FirstInstall'
$u = Read-UpdateJson
Check ($code -eq 1 -and $u.Status -ceq 'error' -and [string]$u.Message -like '*EULA*' -and $u.Edition -ceq 'java') ('first install without eula.txt is refused: ' + $u.Message)
Check (-not (Test-Path -LiteralPath $PaperJar) -and -not (Test-Path -LiteralPath $JavaRuntimeDir) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update'))) 'nothing was installed or created in java\'

# ================= B: first install =================
[void][IO.Directory]::CreateDirectory($JavaDir)
Write-JavaEula (Join-Path $JavaDir 'eula.txt')
$f = Start-Fake 10
$f.Replies[9].Status = 'HTTP/1.1 404 Not Found'
$a = $f.Addr
$f.Replies[0].Body = Get-ProjectJson
$f.Replies[1].Body = Get-VersionJson '27.1' 'SUPPORTED' 25
$f.Replies[2].Body = Get-BuildsJson $a @(@{ Id = 290; Channel = 'ALPHA' })
$f.Replies[3].Body = Get-VersionJson '26.3.1' 'UNSUPPORTED' 25
$f.Replies[4].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[5].Body = Get-BuildsJson $a @(@{ Id = 270; Channel = 'STABLE' }, @{ Id = 273; Channel = 'STABLE' }, @{ Id = 274; Channel = 'BETA' })
$f.Replies[6].Body = Get-ReleasesJson
$f.Replies[7].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$f.Replies[8].Body = $zip25; $f.Replies[8].ContentType = 'application/zip'
$code = Invoke-JavaUpdate '-FirstInstall'
$recs = Stop-HttpServer $f.Srv
$paths = Get-RequestPaths $recs
$u = Read-UpdateJson
Check ((Get-JsonText $paths) -ceq (Get-JsonText @('/v3/projects/paper', '/v3/projects/paper/versions/27.1', '/v3/projects/paper/versions/27.1/builds', '/v3/projects/paper/versions/26.3.1', '/v3/projects/paper/versions/26.3', '/v3/projects/paper/versions/26.3/builds', '/adoptium/v3/info/available_releases', '/adoptium/v3/assets/latest/25/hotspot?architecture=x64&image_type=jre&os=windows&vendor=eclipse', '/adoptium-dl/jdk-25.0.1+8.zip', '/paper-data/paper-273.jar'))) ('requests: newest version without a stable build and the unsupported one skipped, Java 25 runtime: ' + ($paths -join ' '))
Check ($code -eq 1 -and $u.Status -ceq 'error') ('the Paper download fails (404) -> error: ' + $u.Message)
Check (-not (Test-Path -LiteralPath $PaperJar) -and -not (Test-Path -LiteralPath $JavaRuntimeDir) -and -not (Test-Path -LiteralPath $PaperInfoFile) -and (Test-NoTemps)) 'failed first install leaves no paper.jar, runtime, paper.json or temporary files'
$ua = @($recs | Where-Object { $_.Headers -match ('(?im)^User-Agent: MinecraftServerPanel/' + [regex]::Escape($appVersion) + ' \(\+https://github\.com/') }).Count
Check ($ua -eq $recs.Count -and $recs.Count -gt 0) ('every request names the software, its version and a contact address in the User-Agent: ' + ((@($recs)[0].Headers -split "`r`n" | Where-Object { $_ -like 'User-Agent:*' }) -join ''))

$f = Start-Fake 10
$a = $f.Addr
$f.Replies[0].Body = Get-ProjectJson
$f.Replies[1].Body = Get-VersionJson '27.1' 'SUPPORTED' 25
$f.Replies[2].Body = Get-BuildsJson $a @(@{ Id = 290; Channel = 'ALPHA' })
$f.Replies[3].Body = Get-VersionJson '26.3.1' 'UNSUPPORTED' 25
$f.Replies[4].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[5].Body = Get-BuildsJson $a @(@{ Id = 270; Channel = 'STABLE' }, @{ Id = 273; Channel = 'STABLE' }, @{ Id = 274; Channel = 'BETA' })
$f.Replies[6].Body = Get-ReleasesJson
$f.Replies[7].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$f.Replies[8].Body = $zip25; $f.Replies[8].ContentType = 'application/zip'
$f.Replies[9].Body = $jars[273]; $f.Replies[9].ContentType = 'application/java-archive'
$code = Invoke-JavaUpdate '-FirstInstall'
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 0 -and $u.Status -ceq 'done' -and $u.Percent -eq 100 -and $u.New -ceq 'Paper 26.3 #273') ('first install done: ' + $u.Message)
Check ((Get-RequestPaths $recs)[9] -ceq '/paper-data/paper-273.jar') 'newest STABLE build downloaded (273, not the BETA 274)'
Check ((Get-Sha ([IO.File]::ReadAllBytes($PaperJar))) -ceq (Get-Sha $jars[273])) 'paper.jar is the downloaded build'
$pi = Read-PaperInfo
Check ($pi.MinecraftVersion -ceq '26.3' -and [int]$pi.Build -eq 273 -and [int]$pi.JavaMajor -eq 25 -and $pi.Runtime -ceq 'jdk-25.0.1+8' -and $pi.Sha256 -ceq (Get-Sha $jars[273])) ('paper.json: ' + (Get-JsonText $pi))
Check ((Get-JsonText @($pi.Flags)) -ceq (Get-JsonText @('-XX:+UseG1GC', '-XX:+ParallelRefProcEnabled', '-XX:G1HeapRegionSize=8M'))) ('only valid -XX flags kept: ' + (Get-JsonText @($pi.Flags)))
Check ((Test-Path -LiteralPath $JavaExe) -and ([IO.File]::ReadAllText((Join-Path $JavaRuntimeDir 'release'))).Contains('JAVA_VERSION="25.0.1"')) 'runtime extracted to java\runtime (bin\java.exe and release)'
$props = [IO.File]::ReadAllText($PropertiesFile)
Check ($props.Contains('white-list=true') -and $props.Contains('server-port=25565') -and $props.Contains('enable-rcon=false')) 'default server.properties written'
Check ([IO.File]::ReadAllText((Join-Path $JavaDir 'plugins\bStats\config.yml')).Contains('enabled: false')) 'bStats turned off'
Check ((Test-Path -LiteralPath $JavaWorldsDir) -and (Test-Path -LiteralPath $JavaBackupsDir)) 'java\worlds and java\backups created'
Check ((Test-NoTemps) -and @(Get-ChildItem -LiteralPath (Join-Path $JavaDir 'update') -Directory -Filter 'old-*').Count -eq 0) 'no temporary files and no old-* folder after a first install'
$r = Get-RecordText
Check ($r.Contains('ARGS=-Dpaperclip.patchonly=true -jar paper.jar') -and $r.Contains('CWD=' + $JavaDir)) 'smoke test ran the new runtime with -Dpaperclip.patchonly=true in java\'
Check ((Get-LatestUpdateLog).Contains('The Java server was installed: Paper 26.3 #273 (jdk-25.0.1+8).')) 'update log written'

# ================= C: second first install refused =================
$code = Invoke-JavaUpdate '-FirstInstall'
Check ($code -eq 1 -and [string](Read-UpdateJson).Message -like '*already installed*') 'a second -FirstInstall is refused'

# ================= D: up to date =================
$jarTime = [IO.File]::GetLastWriteTimeUtc($PaperJar).Ticks
$f = Start-Fake 4
$a = $f.Addr
$f.Replies[0].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[1].Body = Get-BuildsJson $a @(@{ Id = 273; Channel = 'STABLE' }, @{ Id = 280; Channel = 'ALPHA' })
$f.Replies[2].Body = Get-ReleasesJson
$f.Replies[3].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$code = Invoke-JavaUpdate
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 0 -and $u.Status -ceq 'upToDate' -and $recs.Count -eq 4 -and $null -eq $u.Auto) ('up to date: ' + $u.Message)
Check ([IO.File]::GetLastWriteTimeUtc($PaperJar).Ticks -eq $jarTime) 'paper.jar not touched when up to date'

# ================= E: new build of the same version (runtime kept, backup made) =================
[void][IO.Directory]::CreateDirectory((Join-Path $JavaWorldsDir 'world'))
[IO.File]::WriteAllBytes((Join-Path $JavaWorldsDir 'world\level.dat'), [byte[]](1, 2, 3))
$runtimeTime = [IO.Directory]::GetCreationTimeUtc($JavaRuntimeDir).Ticks
[IO.File]::Delete($record)
$f = Start-Fake 5
$a = $f.Addr
$f.Replies[0].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[1].Body = Get-BuildsJson $a @(@{ Id = 273; Channel = 'STABLE' }, @{ Id = 280; Channel = 'STABLE' })
$f.Replies[2].Body = Get-ReleasesJson
$f.Replies[3].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$f.Replies[4].Body = $jars[280]
$code = Invoke-JavaUpdate '-Auto'
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 0 -and $u.Status -ceq 'done' -and $u.Auto -eq $true -and $u.Old -ceq 'Paper 26.3 #273' -and $u.New -ceq 'Paper 26.3 #280') ('update to the new build: ' + $u.Message)
Check ((Get-Sha ([IO.File]::ReadAllBytes($PaperJar))) -ceq (Get-Sha $jars[280]) -and [int](Read-PaperInfo).Build -eq 280 -and (Read-PaperInfo).Runtime -ceq 'jdk-25.0.1+8') 'paper.jar and paper.json are build 280'
Check ([IO.Directory]::GetCreationTimeUtc($JavaRuntimeDir).Ticks -eq $runtimeTime -and @(Get-RequestPaths $recs | Where-Object { $_ -like '/adoptium-dl/*' }).Count -eq 0) 'the runtime was not downloaded again'
$old273 = Join-Path $JavaDir 'update\old-26.3-273'
Check ((Get-Sha ([IO.File]::ReadAllBytes((Join-Path $old273 'paper.jar')))) -ceq (Get-Sha $jars[273]) -and (Test-Path -LiteralPath (Join-Path $old273 'paper.json'))) 'old paper.jar and paper.json kept in java\update\old-26.3-273'
$zips = @(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter '*.zip')
Check ($zips.Count -eq 1) ('backup made before the update in java\backups: ' + (($zips | ForEach-Object Name) -join ', '))
Check ((Get-RecordText).Contains('ARGS=-Dpaperclip.patchonly=true -jar paper.jar') -and (Test-NoTemps)) 'smoke test ran; no temporary files left'

# ================= F: SHA-256 mismatch =================
$before = Get-Listing $JavaDir
$f = Start-Fake 5
$a = $f.Addr
$f.Replies[0].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[1].Body = Get-BuildsJson $a @(@{ Id = 290; Channel = 'STABLE'; WrongSha = $true })
$f.Replies[2].Body = Get-ReleasesJson
$f.Replies[3].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$f.Replies[4].Body = $jars[290]
$code = Invoke-JavaUpdate
[void](Stop-HttpServer $f.Srv)
$u = Read-UpdateJson
Check ($code -eq 1 -and $u.Status -ceq 'error' -and [string]$u.Message -like '*SHA-256*') ('SHA-256 mismatch -> error: ' + $u.Message)
Check ((Get-Listing $JavaDir) -ceq $before) 'SHA-256 mismatch: nothing in java\ changed (no backup, no move, temporary file deleted)'

# ================= G: failed smoke test -> rollback =================
$env:FAKE_JAVA_PATCH = 'fail'
$f = Start-Fake 5
$a = $f.Addr
$f.Replies[0].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[1].Body = Get-BuildsJson $a @(@{ Id = 291; Channel = 'STABLE' })
$f.Replies[2].Body = Get-ReleasesJson
$f.Replies[3].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$f.Replies[4].Body = $jars[291]
$code = Invoke-JavaUpdate
[void](Stop-HttpServer $f.Srv)
$env:FAKE_JAVA_PATCH = ''
$u = Read-UpdateJson
Check ($code -eq 1 -and $u.Status -ceq 'error' -and [string]$u.Message -like '*old version was left in place*' -and [string]$u.Message -like '*exit code 3*') ('failed smoke test -> rolled back: ' + $u.Message)
Check ((Get-Sha ([IO.File]::ReadAllBytes($PaperJar))) -ceq (Get-Sha $jars[280]) -and [int](Read-PaperInfo).Build -eq 280) 'paper.jar and paper.json are build 280 again'
Check (-not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\old-26.3-280')) -and (Test-Path -LiteralPath $old273) -and (Test-NoTemps)) 'empty old-26.3-280 removed, old-26.3-273 kept, no temporary files'
Check (@(Get-ChildItem -LiteralPath $JavaBackupsDir -Filter '*.zip').Count -eq 2) 'a backup was made before the failed attempt'

# ================= H: refused while the server runs / while another update runs =================
$f = Start-Fake 1
$hold = New-Object System.Threading.Mutex($true, $HostMutexName)
try { $code = Invoke-JavaUpdate } finally { $hold.ReleaseMutex(); $hold.Dispose() }
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 1 -and [string]$u.Message -like '*Stop the server first*' -and $recs.Count -eq 0) ('refused while the server host runs, before any request: ' + $u.Message)
$hold = New-Object System.Threading.Mutex($true, $UpdateMutexName)
try { $code = Invoke-JavaUpdate } finally { $hold.ReleaseMutex(); $hold.Dispose() }
Check ($code -eq 1 -and [string](Read-UpdateJson).Message -like '*Stop the server first*') 'refused while another update holds the update lock (update.json not overwritten)'
Check ((Get-Sha ([IO.File]::ReadAllBytes($PaperJar))) -ceq (Get-Sha $jars[280])) 'paper.jar unchanged by the refused runs'

# ================= I: next update keeps only the newest old-* folder =================
$f = Start-Fake 5
$a = $f.Addr
$f.Replies[0].Body = Get-VersionJson '26.3' 'SUPPORTED' 25
$f.Replies[1].Body = Get-BuildsJson $a @(@{ Id = 292; Channel = 'STABLE' })
$f.Replies[2].Body = Get-ReleasesJson
$f.Replies[3].Body = Get-AssetsJson $a 'jdk-25.0.1+8' $zip25
$f.Replies[4].Body = $jars[292]
$code = Invoke-JavaUpdate
[void](Stop-HttpServer $f.Srv)
$olds = @(Get-ChildItem -LiteralPath (Join-Path $JavaDir 'update') -Directory -Filter 'old-*' | ForEach-Object Name)
Check ($code -eq 0 -and [int](Read-PaperInfo).Build -eq 292 -and (Get-JsonText $olds) -ceq (Get-JsonText @('old-26.3-280'))) ('only the newest old-* folder kept: ' + ($olds -join ', '))

# ================= J: -Upgrade to a newer Minecraft version that needs a newer Java =================
$f = Start-Fake 7
$a = $f.Addr
$f.Replies[0].Body = Get-ProjectJson
$f.Replies[1].Body = Get-VersionJson '27.1' 'SUPPORTED' 26
$f.Replies[2].Body = Get-BuildsJson $a @(@{ Id = 5; Channel = 'STABLE' })
$f.Replies[3].Body = Get-ReleasesJson
$f.Replies[4].Body = Get-AssetsJson $a 'jdk-29+1' $zip29
$f.Replies[5].Body = $zip29
$f.Replies[6].Body = $jars[5]
$code = Invoke-JavaUpdate '-Upgrade'
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
$pi = Read-PaperInfo
Check ($code -eq 0 -and $u.Status -ceq 'done' -and $pi.MinecraftVersion -ceq '27.1' -and [int]$pi.Build -eq 5 -and [int]$pi.JavaMajor -eq 29 -and $pi.Runtime -ceq 'jdk-29+1') ('upgrade to 27.1 with Java 29: ' + $u.Message)
Check ((Get-RequestPaths $recs)[4] -like '/adoptium/v3/assets/latest/29/*' -and [IO.File]::ReadAllText((Join-Path $JavaRuntimeDir 'release')).Contains('JAVA_VERSION="29"')) 'smallest LTS >= 26 (29) downloaded and installed'
$old292 = Join-Path $JavaDir 'update\old-26.3-292'
Check ([IO.File]::ReadAllText((Join-Path $old292 'runtime\release')).Contains('JAVA_VERSION="25.0.1"') -and (Test-Path -LiteralPath (Join-Path $old292 'paper.jar')) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\old-26.3-280'))) 'old runtime and jar kept in old-26.3-292 (older old-* deleted)'
Check ((Get-LatestUpdateLog).Contains('WARNING: moving to Minecraft 27.1')) 'the log warns that the world cannot go back'

# ================= K: -Check =================
$updTime = [IO.File]::GetLastWriteTimeUtc($updateJson).Ticks
$f = Start-Fake 4
$a = $f.Addr
$f.Replies[0].Body = Get-BuildsJson $a @(@{ Id = 5; Channel = 'STABLE' }, @{ Id = 6; Channel = 'STABLE' })
$f.Replies[1].Body = Get-ProjectJson
$f.Replies[2].Body = Get-VersionJson '27.1' 'SUPPORTED' 26
$f.Replies[3].Body = Get-BuildsJson $a @(@{ Id = 5; Channel = 'STABLE' }, @{ Id = 6; Channel = 'STABLE' })
$code = Invoke-JavaUpdate '-Check'
[void](Stop-HttpServer $f.Srv)
$vj = $null
try { $vj = [IO.File]::ReadAllText((Join-Path $fakeApp 'versions-java.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { }
Check ($code -eq 0 -and $vj.Installed -ceq '27.1' -and $vj.InstalledBuild -eq 5 -and $vj.LatestBuild -eq 6 -and $vj.LatestMinecraft -ceq '27.1' -and $vj.LatestMinecraftBuild -eq 6 -and $null -eq $vj.Error) ('-Check writes versions-java.json: ' + (Get-JsonText $vj))
Check ([IO.File]::GetLastWriteTimeUtc($updateJson).Ticks -eq $updTime -and [int](Read-PaperInfo).Build -eq 5) '-Check changes nothing else (update.json, paper.json)'
$code = Invoke-JavaUpdate '-Check'
$vj = [IO.File]::ReadAllText((Join-Path $fakeApp 'versions-java.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
Check ($code -eq 1 -and [string]$vj.Error -ne '') '-Check without a reachable API: error written, exit code 1'

# ================= L: -Geyser (Bedrock players through Geyser + Floodgate; fake GeyserMC download API) =================
$plugins = Join-Path $JavaDir 'plugins'
$disabledDir = Join-Path $JavaDir 'plugins-disabled'
$geyserJar = Join-Path $plugins 'Geyser-Spigot.jar'
$floodJar = Join-Path $plugins 'floodgate-spigot.jar'
function New-PluginJar([int]$n) { $b = New-Object byte[] (3000 + $n); $b[0] = 0x50; $b[1] = 0x4B; for ($i = 2; $i -lt $b.Length; $i++) { $b[$i] = [byte](($i * 13 + $n) % 253) }; return ,$b }
$gJar = @{ 1325 = (New-PluginJar 1); 1330 = (New-PluginJar 2) }
$fJar = @{ 141 = (New-PluginJar 3); 142 = (New-PluginJar 4) }
function Get-GeyserJson([string]$project, [string]$version, [int]$build, [byte[]]$jar, [switch]$WrongSha) {
  $sha = Get-Sha $jar
  if ($WrongSha) { $sha = Get-Sha ([byte[]](7, 7)) }
  $fileName = $(if ($project -ceq 'geyser') { 'Geyser-Spigot.jar' } else { 'floodgate-spigot.jar' })
  Get-JsonText ([ordered]@{ project_id = $project; project_name = $project; version = $version; build = $build; time = '2026-12-08T04:28:39.226Z'; channel = 'default'; promoted = $false; changes = @(); downloads = [ordered]@{ bungeecord = @{ name = 'x.jar'; sha256 = (Get-Sha ([byte[]](1))) }; spigot = [ordered]@{ name = $fileName; sha256 = $sha } } })
}
function Get-GeyserSettings { try { return ([IO.File]::ReadAllText($ManagementSettingsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null } }
$geyserConfig = Join-Path $plugins 'Geyser-Spigot\config.yml'

# L1: install both (newest builds), Geyser's config written, setting on
$f = Start-Fake 4
$f.Replies[0].Body = Get-GeyserJson 'geyser' '2.12.1' 1325 $gJar[1325]
$f.Replies[1].Body = Get-GeyserJson 'floodgate' '2.2.5' 141 $fJar[141]
$f.Replies[2].Body = $gJar[1325]; $f.Replies[2].ContentType = 'application/java-archive'
$f.Replies[3].Body = $fJar[141]; $f.Replies[3].ContentType = 'application/java-archive'
$javaBefore = Get-Listing (Join-Path $JavaDir 'worlds')
$code = Invoke-JavaUpdate '-Geyser'
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 0 -and $u.Status -ceq 'done' -and $u.Kind -ceq 'geyser' -and $u.Edition -ceq 'java' -and [string]$u.New -ceq 'Geyser 2.12.1 #1325, Floodgate 2.2.5 #141' -and [string]$u.Message -like '*port 19132*') ('Geyser installed: ' + $u.Message)
Check ((Get-JsonText (Get-RequestPaths $recs)) -ceq (Get-JsonText @('/geyser/v2/projects/geyser/versions/latest/builds/latest', '/geyser/v2/projects/floodgate/versions/latest/builds/latest', '/geyser/v2/projects/geyser/versions/2.12.1/builds/1325/downloads/spigot', '/geyser/v2/projects/floodgate/versions/2.2.5/builds/141/downloads/spigot'))) ('requests: latest build of both, then the Spigot downloads of exactly those builds: ' + ((Get-RequestPaths $recs) -join ' '))
Check (@($recs | Where-Object { $_.Headers -match '(?im)^User-Agent: MinecraftServerPanel/' }).Count -eq 4) 'GeyserMC requests name the software in the User-Agent'
Check ((Get-Sha ([IO.File]::ReadAllBytes($geyserJar))) -ceq (Get-Sha $gJar[1325]) -and (Get-Sha ([IO.File]::ReadAllBytes($floodJar))) -ceq (Get-Sha $fJar[141])) 'plugins\Geyser-Spigot.jar and plugins\floodgate-spigot.jar are the verified downloads'
$cfg = [IO.File]::ReadAllText($geyserConfig)
Check ($cfg.Contains("bedrock:`r`n  port: 19132`r`n") -and $cfg.Contains("java:`r`n  auth-type: floodgate`r`n") -and -not [IO.File]::Exists($geyserConfig + '.tmp')) ('Geyser config.yml seeded (port 19132, auth-type floodgate): ' + $cfg)
$gi = Read-GeyserInfo (Join-Path $JavaDir 'geyser.json')
Check ($gi.Geyser.Version -ceq '2.12.1' -and [int]$gi.Geyser.Build -eq 1325 -and $gi.Floodgate.Build -eq 141 -and $gi.Geyser.Sha256 -ceq (Get-Sha $gJar[1325])) ('java\geyser.json records the builds: ' + (Get-JsonText $gi))
Check ((Get-GeyserSettings).JavaGeyserEnabled -eq $true -and (Get-GeyserSettings).ServerEdition -ceq 'java' -and (Get-ManagementSettings).JavaGeyserEnabled -eq $true) 'JavaGeyserEnabled set on success; other settings kept'
Check ((Test-NoTemps) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\Geyser-Spigot.jar.part')) -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\old-geyser'))) 'no temporary files; nothing to keep as old copies'
Check ((Get-Listing (Join-Path $JavaDir 'worlds')) -ceq $javaBefore -and (Test-GeyserInstalled $JavaDir)) 'worlds untouched; Test-GeyserInstalled true'

# L2: up to date -> only the two API requests, nothing changes; an existing config.yml is never overwritten
[IO.File]::WriteAllText($geyserConfig, "# mine`r`nbedrock:`r`n  port: 19140`r`n", $utf8n)
$before = Get-Listing $plugins
$f = Start-Fake 2
$f.Replies[0].Body = Get-GeyserJson 'geyser' '2.12.1' 1325 $gJar[1325]
$f.Replies[1].Body = Get-GeyserJson 'floodgate' '2.2.5' 141 $fJar[141]
$code = Invoke-JavaUpdate '-Geyser'
$recs = Stop-HttpServer $f.Srv
Check ($code -eq 0 -and $recs.Count -eq 2 -and (Get-Listing $plugins) -ceq $before -and [IO.File]::ReadAllText($geyserConfig).Contains('19140')) 'up to date: no download, plugins and the user''s config.yml unchanged'

# L3: turned off (the panel moves both jars to java\plugins-disabled) and on again: the same builds are reused (no download)
[void][IO.Directory]::CreateDirectory($disabledDir)
Move-Item -LiteralPath $geyserJar -Destination (Join-Path $disabledDir 'Geyser-Spigot.jar')
Move-Item -LiteralPath $floodJar -Destination (Join-Path $disabledDir 'floodgate-spigot.jar')
Write-ManagementSetting @{ JavaGeyserEnabled = $false } | Out-Null
$f = Start-Fake 2
$f.Replies[0].Body = Get-GeyserJson 'geyser' '2.12.1' 1325 $gJar[1325]
$f.Replies[1].Body = Get-GeyserJson 'floodgate' '2.2.5' 141 $fJar[141]
$code = Invoke-JavaUpdate '-Geyser'
$recs = Stop-HttpServer $f.Srv
Check ($code -eq 0 -and $recs.Count -eq 2 -and (Test-GeyserInstalled $JavaDir) -and @(Get-ChildItem -LiteralPath $disabledDir -File).Count -eq 0 -and (Get-GeyserSettings).JavaGeyserEnabled -eq $true) 'on again: the turned-off copies are moved back, nothing downloaded, setting on'
Check ((Get-LatestUpdateLog).Contains('the turned-off copy was turned back on')) 'log: copies turned back on'

# L4: off again, then a newer Geyser build exists: Geyser downloaded, Floodgate reused; the old Geyser kept in java\update\old-geyser
Move-Item -LiteralPath $geyserJar -Destination (Join-Path $disabledDir 'Geyser-Spigot.jar')
Move-Item -LiteralPath $floodJar -Destination (Join-Path $disabledDir 'floodgate-spigot.jar')
$f = Start-Fake 3
$f.Replies[0].Body = Get-GeyserJson 'geyser' '2.12.2' 1330 $gJar[1330]
$f.Replies[1].Body = Get-GeyserJson 'floodgate' '2.2.5' 141 $fJar[141]
$f.Replies[2].Body = $gJar[1330]
$code = Invoke-JavaUpdate '-Geyser'
$recs = Stop-HttpServer $f.Srv
Check ($code -eq 0 -and (Get-RequestPaths $recs)[2] -ceq '/geyser/v2/projects/geyser/versions/2.12.2/builds/1330/downloads/spigot' -and $recs.Count -eq 3) 'newer Geyser build: only Geyser downloaded'
Check ((Get-Sha ([IO.File]::ReadAllBytes($geyserJar))) -ceq (Get-Sha $gJar[1330]) -and (Get-Sha ([IO.File]::ReadAllBytes($floodJar))) -ceq (Get-Sha $fJar[141]) -and @(Get-ChildItem -LiteralPath $disabledDir -File).Count -eq 0) 'new Geyser active, Floodgate turned back on'
Check ((Get-Sha ([IO.File]::ReadAllBytes((Join-Path $JavaDir 'update\old-geyser\Geyser-Spigot.jar')))) -ceq (Get-Sha $gJar[1325])) 'the old Geyser jar was kept (java\update\old-geyser), not deleted'
Check ([int](Read-GeyserInfo (Join-Path $JavaDir 'geyser.json')).Geyser.Build -eq 1330) 'geyser.json: Geyser 1330'

# L5: SHA-256 mismatch: nothing in java\plugins changes, the setting stays as it was
Write-ManagementSetting @{ JavaGeyserEnabled = $false } | Out-Null
$before = Get-Listing $plugins
$f = Start-Fake 3
$f.Replies[0].Body = Get-GeyserJson 'geyser' '2.13.0' 1400 $gJar[1325] -WrongSha
$f.Replies[1].Body = Get-GeyserJson 'floodgate' '2.2.5' 141 $fJar[141]
$f.Replies[2].Body = $gJar[1325]
$code = Invoke-JavaUpdate '-Geyser'
[void](Stop-HttpServer $f.Srv)
$u = Read-UpdateJson
Check ($code -eq 1 -and $u.Status -ceq 'error' -and [string]$u.Message -like '*SHA-256*' -and $u.Kind -ceq 'geyser') ('SHA-256 mismatch -> error: ' + $u.Message)
Check ((Get-Listing $plugins) -ceq $before -and (Get-GeyserSettings).JavaGeyserEnabled -eq $false -and -not (Test-Path -LiteralPath (Join-Path $JavaDir 'update\Geyser-Spigot.jar.part'))) 'mismatch: plugins unchanged, setting not turned on, no temporary file'

# L6: GeyserMC unreachable: the copies on disk are used (with a note); without any copy it fails and changes nothing
Move-Item -LiteralPath $geyserJar -Destination (Join-Path $disabledDir 'Geyser-Spigot.jar')
Move-Item -LiteralPath $floodJar -Destination (Join-Path $disabledDir 'floodgate-spigot.jar')
Set-UpdateAddress ('http://127.0.0.1:' + $deadPort)
$code = Invoke-JavaUpdate '-Geyser'
$u = Read-UpdateJson
Check ($code -eq 0 -and (Test-GeyserInstalled $JavaDir) -and [string]$u.Message -like '*could not be reached*' -and (Get-GeyserSettings).JavaGeyserEnabled -eq $true) ('offline: earlier copies turned back on: ' + $u.Message)
Remove-Item -LiteralPath $geyserJar -Force
Write-ManagementSetting @{ JavaGeyserEnabled = $false } | Out-Null
$before = Get-Listing $plugins
$code = Invoke-JavaUpdate '-Geyser'
$u = Read-UpdateJson
Check ($code -eq 1 -and [string]$u.Message -like '*no earlier copy of Geyser*' -and (Get-Listing $plugins) -ceq $before -and (Get-GeyserSettings).JavaGeyserEnabled -eq $false) ('offline without a copy: refused, nothing moved: ' + $u.Message)

# L7: refused while the server host runs (before any request) and while Java is not installed
$f = Start-Fake 1
$hold = New-Object System.Threading.Mutex($true, $HostMutexName)
try { $code = Invoke-JavaUpdate '-Geyser' } finally { $hold.ReleaseMutex(); $hold.Dispose() }
$recs = Stop-HttpServer $f.Srv
Check ($code -eq 1 -and [string](Read-UpdateJson).Message -like '*Stop the server first*' -and $recs.Count -eq 0) '-Geyser refused while the server runs'
Move-Item -LiteralPath $PaperJar -Destination ($PaperJar + '.away')
$code = Invoke-JavaUpdate '-Geyser'
Move-Item -LiteralPath ($PaperJar + '.away') -Destination $PaperJar
Check ($code -eq 1 -and [string](Read-UpdateJson).Message -like '*not installed*') '-Geyser refused while the Java server is not installed'

# ================= M: automatic updates (auto-update.ps1): -Check reports GeyserUpdate, -Geyser -Auto only refreshes =================
[IO.File]::WriteAllBytes($geyserJar, $gJar[1330])
[IO.File]::WriteAllBytes($floodJar, $fJar[141])
Write-ManagementSetting @{ JavaGeyserEnabled = $true } | Out-Null
function Start-CheckFake([int]$floodBuild) {
  $x = Start-Fake 6
  $x.Replies[0].Body = Get-BuildsJson $x.Addr @(@{ Id = 5; Channel = 'STABLE' })
  $x.Replies[1].Body = Get-ProjectJson
  $x.Replies[2].Body = Get-VersionJson '27.1' 'SUPPORTED' 26
  $x.Replies[3].Body = Get-BuildsJson $x.Addr @(@{ Id = 5; Channel = 'STABLE' })
  $x.Replies[4].Body = Get-GeyserJson 'geyser' '2.12.2' 1330 $gJar[1330]
  $x.Replies[5].Body = Get-GeyserJson 'floodgate' '2.2.5' $floodBuild $fJar[$floodBuild]
  return $x
}
$f = Start-CheckFake 141
$code = Invoke-JavaUpdate '-Check'
$recs = Stop-HttpServer $f.Srv
$vj = [IO.File]::ReadAllText((Join-Path $fakeApp 'versions-java.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
Check ($code -eq 0 -and $vj.GeyserUpdate -eq $false -and $recs.Count -eq 6) ('-Check with Geyser on and the active jars current: GeyserUpdate false: ' + (Get-JsonText $vj))
$f = Start-CheckFake 142
$code = Invoke-JavaUpdate '-Check'
[void](Stop-HttpServer $f.Srv)
$vj = [IO.File]::ReadAllText((Join-Path $fakeApp 'versions-java.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
Check ($code -eq 0 -and $vj.GeyserUpdate -eq $true -and $vj.LatestBuild -eq 5) '-Check: a newer Floodgate -> GeyserUpdate true (the Paper result unchanged)'
$f = Start-Fake 3
$f.Replies[0].Body = Get-GeyserJson 'geyser' '2.12.2' 1330 $gJar[1330]
$f.Replies[1].Body = Get-GeyserJson 'floodgate' '2.2.5' 142 $fJar[142]
$f.Replies[2].Body = $fJar[142]
$code = Invoke-JavaUpdate '-Geyser -Auto'
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 0 -and $u.Status -ceq 'done' -and $u.Auto -eq $true -and [string]$u.Message -like '*updated automatically*' -and (Get-Sha ([IO.File]::ReadAllBytes($floodJar))) -ceq (Get-Sha $fJar[142])) ('-Geyser -Auto refreshes the active plugins: ' + $u.Message)
Write-ManagementSetting @{ JavaGeyserEnabled = $false } | Out-Null
$before = Get-Listing $plugins
$f = Start-Fake 1
$code = Invoke-JavaUpdate '-Geyser -Auto'
$recs = Stop-HttpServer $f.Srv
$u = Read-UpdateJson
Check ($code -eq 1 -and [string]$u.Message -like '*Geyser is not on*' -and $recs.Count -eq 0 -and (Get-Listing $plugins) -ceq $before -and (Get-GeyserSettings).JavaGeyserEnabled -eq $false) ('-Geyser -Auto never turns Geyser on: ' + $u.Message)
$f = Start-Fake 1
$code = Invoke-JavaUpdate '-Check'
$recs = Stop-HttpServer $f.Srv
$vj = [IO.File]::ReadAllText((Join-Path $fakeApp 'versions-java.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
Check ($null -eq $vj.GeyserUpdate -and @(Get-RequestPaths $recs | Where-Object { $_ -like '/geyser/*' }).Count -eq 0) '-Check with Geyser off: GeyserMC not asked, GeyserUpdate null'

$bedrockAfter = Get-Listing $BedrockDir
Check ($bedrockAfter -ceq $bedrockBefore) ('bedrock\ was never touched' + $(if ($bedrockAfter -cne $bedrockBefore) { ': ' + $bedrockBefore + ' => ' + $bedrockAfter }))
Get-Process -Name 'java' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($work, [StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force -ErrorAction SilentlyContinue
$env:FAKE_JAVA_LOG = $null
$env:FAKE_JAVA_PATCH = $null
Write-Outcome
if ($script:testFailCount -gt 0) { exit 1 }

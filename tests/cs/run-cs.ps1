# Builds ServerPanel.exe from a COPY of the repo's app folder (never in place) inside the test work folder,
# then runs Probe.exe against k1\app\ServerPanel.exe and ProbeFeatures.exe against k2\app\ServerPanel.exe,
# ProbeMinimap.exe (app\src\Minimap.cs compiled with LevelDbFixture.cs; synthetic worlds only) and ProbeWorld3D.exe
# (app\src\World3D.cs + Minimap.cs; synthetic packs and worlds only).
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
$t = $PSScriptRoot
$w = Get-TestWorkDir 'cs'
$src = Join-Path $RepoRoot 'app'
$b = Join-Path $w 'build'
if (Test-Path -LiteralPath $b) { Remove-Item -LiteralPath $b -Recurse -Force }
[void](New-Item -ItemType Directory -Path $b)
Copy-Item -LiteralPath $src -Destination (Join-Path $b 'app') -Recurse
foreach ($lang in 'tr', 'en') {
  & (Join-Path $PSHOME 'powershell.exe') -NoProfile -ExecutionPolicy Bypass -File (Join-Path $b 'app\src\build.ps1') -Language $lang
  if ($LASTEXITCODE -ne 0) { throw "build.ps1 -Language $lang failed: $LASTEXITCODE" }
}
$k = Join-Path $w 'k1\app'
if (Test-Path -LiteralPath (Join-Path $w 'k1')) { Remove-Item -LiteralPath (Join-Path $w 'k1') -Recurse -Force }
[void](New-Item -ItemType Directory -Path $k)
Copy-Item -LiteralPath (Join-Path $b 'app\ServerPanel.exe') -Destination $k
# The exe's version comes from app\VERSION (build.ps1 writes it into the version attributes).
$want = ([IO.File]::ReadAllText((Join-Path $src 'VERSION'))).Trim()
$got = (Get-Item -LiteralPath (Join-Path $b 'app\ServerPanel.exe')).VersionInfo
Write-Host ('VERSION ' + $want + ' / ProductVersion ' + $got.ProductVersion + ' / FileVersion ' + $got.FileVersion)
if ($got.ProductVersion -ne $want -or $got.FileVersion -ne ($want + '.0')) { throw 'exe version does not match app\VERSION' }
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo ('/out:' + (Join-Path $w 'Probe.exe')) /r:System.Web.Extensions.dll (Join-Path $t 'Probe.cs')
if ($LASTEXITCODE -ne 0) { throw 'probe compile failed' }
& (Join-Path $w 'Probe.exe') (Join-Path $k 'ServerPanel.exe')
$first = $LASTEXITCODE
# Post-3.0 features (second backup folder, .mcworld import/export, packs, update notice): own fake install k2 (+ k2-work for scratch files).
$k2 = Join-Path $w 'k2\app'
foreach ($d in (Join-Path $w 'k2'), (Join-Path $w 'k2-work')) { if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force } }
[void](New-Item -ItemType Directory -Path $k2)
Copy-Item -LiteralPath (Join-Path $b 'app\ServerPanel.exe') -Destination $k2
Copy-Item -LiteralPath (Join-Path $b 'app\panel') -Destination $k2 -Recurse   # the page (index.html: map card)
& $csc /nologo ('/out:' + (Join-Path $w 'ProbeFeatures.exe')) /r:System.Web.Extensions.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll (Join-Path $src 'src\MutexNames.cs') (Join-Path $t 'ProbeFeatures.cs') (Join-Path $t 'ProbeAppUpdate.cs') (Join-Path $t 'ProbeStatsApi.cs') (Join-Path $t 'ProbeCrashRestart.cs') (Join-Path $t 'ProbeLiveBackup.cs') (Join-Path $t 'ProbeMinimapApi.cs') (Join-Path $t 'ProbeWorld3DApi.cs') (Join-Path $t 'ProbeJava.cs') (Join-Path $t 'ProbeCloudFake.cs') (Join-Path $t 'ProbeDiagnosticsApi.cs') (Join-Path $t 'LevelDbFixture.cs')
if ($LASTEXITCODE -ne 0) { throw 'feature probe compile failed' }
& (Join-Path $w 'ProbeFeatures.exe') (Join-Path $k2 'ServerPanel.exe')
$second = $LASTEXITCODE
# Minimap reader/renderer (app\src\Minimap.cs; Java worlds: app\src\JavaMap.cs): compiled directly with the synthetic LevelDB and
# region-file fixtures; writes only below minimap-work.
& $csc /nologo /optimize+ ('/out:' + (Join-Path $w 'ProbeMinimap.exe')) /r:System.Drawing.dll (Join-Path $src 'src\MutexNames.cs') (Join-Path $src 'src\Minimap.cs') (Join-Path $src 'src\JavaMap.cs') (Join-Path $t 'LevelDbFixture.cs') (Join-Path $t 'JavaRegionFixture.cs') (Join-Path $t 'ProbeMinimap.cs') (Join-Path $t 'ProbeJavaMap.cs')
if ($LASTEXITCODE -ne 0) { throw 'minimap probe compile failed' }
& (Join-Path $w 'ProbeMinimap.exe') (Join-Path $w 'minimap-work')
$third = $LASTEXITCODE
# 3D view (app\src\World3D.cs with Minimap.cs): synthetic packs and worlds only; writes only below world3d-work.
& $csc /nologo /optimize+ ('/out:' + (Join-Path $w 'ProbeWorld3D.exe')) /r:System.Drawing.dll /r:System.IO.Compression.dll (Join-Path $src 'src\MutexNames.cs') (Join-Path $src 'src\Minimap.cs') (Join-Path $src 'src\JavaMap.cs') (Join-Path $src 'src\World3D.cs') (Join-Path $t 'LevelDbFixture.cs') (Join-Path $t 'JavaRegionFixture.cs') (Join-Path $t 'ProbeWorld3D.cs') (Join-Path $t 'ProbeWorld3DModels.cs') (Join-Path $t 'ProbeWorld3DArea.cs') (Join-Path $t 'ProbeWorld3DJava.cs')
if ($LASTEXITCODE -ne 0) { throw 'world3d probe compile failed' }
& (Join-Path $w 'ProbeWorld3D.exe') (Join-Path $w 'world3d-work')
$fourth = $LASTEXITCODE
# Sync folder detection (app\src\BackupFolders.cs) with a fake environment: no registry, drive or file of this computer is read.
& $csc /nologo ('/out:' + (Join-Path $w 'ProbeBackupFolders.exe')) /r:System.Web.Extensions.dll (Join-Path $src 'src\BackupFolders.cs') (Join-Path $t 'ProbeBackupFolders.cs')
if ($LASTEXITCODE -ne 0) { throw 'backup folders probe compile failed' }
& (Join-Path $w 'ProbeBackupFolders.exe')
$fifth = $LASTEXITCODE

# Player statistics (app\src\Stats.cs): synthetic sessions and a fixed clock only.
& $csc /nologo ('/out:' + (Join-Path $w 'ProbeStats.exe')) /r:System.Web.Extensions.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll (Join-Path $src 'src\Stats.cs') (Join-Path $t 'ProbeStats.cs')
if ($LASTEXITCODE -ne 0) { throw 'stats probe compile failed' }
& (Join-Path $w 'ProbeStats.exe')
$seventh = $LASTEXITCODE

# Cloud upload worker (app\src\Cloud.cs and the provider files): fake providers on loopback only; never a real Google or Microsoft
# address. Writes only below cloud-work.
$cloudSources = @(@(Get-ChildItem -LiteralPath (Join-Path $src 'src') -File -Filter 'Cloud*.cs' | Sort-Object Name | ForEach-Object { $_.FullName }) + (Join-Path $src 'src\MutexNames.cs'))
$cloudProbes = @(Get-ChildItem -LiteralPath $t -File -Filter 'ProbeCloud*.cs' | Sort-Object Name | ForEach-Object { $_.FullName })
& $csc /nologo ('/out:' + (Join-Path $w 'ProbeCloud.exe')) /r:System.Web.Extensions.dll /r:System.Security.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll $cloudSources $cloudProbes
if ($LASTEXITCODE -ne 0) { throw 'cloud probe compile failed' }
& (Join-Path $w 'ProbeCloud.exe') (Join-Path $w 'cloud-work')
$sixth = $LASTEXITCODE
# Connection check parts (app\src\Diagnostics.cs): port table decoding, check output parser, disk thresholds, items; reads nothing of this computer.
& $csc /nologo ('/out:' + (Join-Path $w 'ProbeDiagnostics.exe')) /r:System.Web.Extensions.dll (Join-Path $src 'src\Diagnostics.cs') (Join-Path $t 'ProbeDiagnostics.cs')
if ($LASTEXITCODE -ne 0) { throw 'diagnostics probe compile failed' }
& (Join-Path $w 'ProbeDiagnostics.exe')
$eighth = $LASTEXITCODE
Write-Host ('PROBES: Probe exit ' + $first + ', ProbeFeatures exit ' + $second + ', ProbeMinimap exit ' + $third + ', ProbeWorld3D exit ' + $fourth + ', ProbeBackupFolders exit ' + $fifth + ', ProbeCloud exit ' + $sixth + ', ProbeStats exit ' + $seventh + ', ProbeDiagnostics exit ' + $eighth)
if ($first -ne 0) { exit $first }
if ($second -ne 0) { exit $second }
if ($third -ne 0) { exit $third }
if ($fourth -ne 0) { exit $fourth }
if ($fifth -ne 0) { exit $fifth }
if ($sixth -ne 0) { exit $sixth }
if ($seventh -ne 0) { exit $seventh }
exit $eighth
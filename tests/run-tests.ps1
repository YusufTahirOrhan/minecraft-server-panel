# Runs the test suites, each in its own Windows PowerShell 5.1 process, and prints one summary line per suite.
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1 [-Suite ps,setup,...] [-NoLiveCheck]
# Suites: build (compile ServerPanel.exe from a copy of app\), ps, setup, migration, cs (C# probes), ui (node), release.
# Everything the tests write goes below the test work folder (see test-paths.ps1), never into the repository.
# The full output of each suite is kept in <work folder>\out\<suite>.txt.
# Local extra: if C:\mcserver exists (a real installation on this computer), its app and _yonetim folders are LISTED
# (names, sizes, times; read only) before and after the run, and a difference fails the run. Skipped on CI or with -NoLiveCheck.
# Exit code: 0 = everything passed, 1 = something failed.
param(
  [ValidateSet('build', 'ps', 'setup', 'migration', 'cs', 'ui', 'release')]
  [string[]]$Suite = @('build', 'ps', 'setup', 'migration', 'cs', 'ui', 'release'),
  [switch]$NoLiveCheck
)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
. (Join-Path $PSScriptRoot 'test-paths.ps1')
$env:MSP_TEST_WORK = $TestWorkRoot   # child processes use the same work folder
# Own mutex names for this run: the app appends '.<value>' to every mutex name when MSP_TEST_MUTEX_SUFFIX holds 1-16 characters
# [A-Za-z0-9-] (app\src\MutexNames.cs, Get-MutexNameSuffix in common.ps1 / setup.ps1 / migrate.ps1). Every test process and every
# panel, worker or script they start inherits it, so the tests never take or see the locks of a real install running on this
# computer. A real install never has the variable. (CI runs this script too, so it gets the same isolation.)
$env:MSP_TEST_MUTEX_SUFFIX = 'test-' + $PID
Write-Host ('mutex names: suffix .' + $env:MSP_TEST_MUTEX_SUFFIX)
$PsExe = Join-Path $PSHOME 'powershell.exe'
$OutDir = Get-TestWorkDir 'out'
[void][IO.Directory]::CreateDirectory($OutDir)
Write-Host ('repository:  ' + $RepoRoot)
Write-Host ('work folder: ' + $TestWorkRoot)
Write-Host ('CI:          ' + $IsCI)

function Get-LiveListing {
  $lines = foreach ($d in 'C:\mcserver\app', 'C:\mcserver\_yonetim') {
    if ([IO.Directory]::Exists($d)) {
      Get-ChildItem -LiteralPath $d -Recurse -Force -File -ErrorAction SilentlyContinue | Sort-Object FullName |
        ForEach-Object { '{0}|{1}|{2}' -f $_.FullName, $_.Length, $_.LastWriteTimeUtc.Ticks }
    } else { 'MISSING ' + $d }
  }
  ($lines -join "`n")
}
$liveCheck = $false
if ($IsCI) { Write-Host 'SKIP  live-install guard: running on CI' }
elseif ($NoLiveCheck) { Write-Host 'SKIP  live-install guard: -NoLiveCheck' }
elseif (-not [IO.Directory]::Exists('C:\mcserver')) { Write-Host 'SKIP  live-install guard: C:\mcserver does not exist' }
else { $liveCheck = $true; $liveBefore = Get-LiveListing; Write-Host 'live-install guard: C:\mcserver listed (read only)' }

function Invoke-Child([string]$name, [string]$exe, [string[]]$arguments) {
  $out = Join-Path $OutDir ($name + '.txt')
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { $lines = @(& $exe @arguments 2>&1 | ForEach-Object { [string]$_ }); $code = $LASTEXITCODE }
  finally { $ErrorActionPreference = $old }
  $sw.Stop()
  [IO.File]::WriteAllLines($out, [string[]]$lines, (New-Object Text.UTF8Encoding($false)))
  [pscustomobject]@{ Lines = $lines; Code = $code; Seconds = $sw.Elapsed.TotalSeconds; Out = $out }
}
function Invoke-Ps([string]$name, [string]$script) {
  Invoke-Child $name $PsExe @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $TestsDir $script))
}
# Totals from "RESULT: <n> passed, <m> failed" (or "TOTAL: ..." / "RESULT good=<n> bad=<m>") lines.
function Get-Totals($lines, [string]$pattern) {
  $p = 0; $f = 0; $n = 0
  foreach ($l in $lines) { if ($l -match $pattern) { $p += [int]$Matches[1]; $f += [int]$Matches[2]; $n++ } }
  [pscustomobject]@{ Passed = $p; Failed = $f; Count = $n }
}

$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$name, [bool]$ok, [string]$summary, $r) {
  $results.Add([pscustomobject]@{ Suite = $name; Ok = $ok; Summary = $summary })
  Write-Host ('{0,-10} {1,-5} {2}  ({3:N0} s, {4})' -f $name, $(if ($ok) { 'OK' } else { 'FAIL' }), $summary, $r.Seconds, $r.Out)
  if (-not $ok) { foreach ($l in @($r.Lines | Where-Object { $_ -like 'FAIL*' -or $_ -like 'ERROR*' -or $_ -like 'BAD*' -or $_ -like 'NO SUMMARY*' } | Select-Object -First 40)) { Write-Host ('    ' + $l) } }
}

foreach ($s in $Suite) {
  switch ($s) {
    'build' {
      # Compile both languages from a copy of app\ (the repository stays untouched) and check the version attributes.
      $b = Get-TestWorkDir 'build'
      if ([IO.Directory]::Exists($b)) { [IO.Directory]::Delete($b, $true) }
      [void][IO.Directory]::CreateDirectory($b)
      Copy-Item -LiteralPath (Join-Path $RepoRoot 'app') -Destination (Join-Path $b 'app') -Recurse
      $script = @"
`$ErrorActionPreference = 'Stop'
foreach (`$lang in 'tr', 'en') {
  & '$PsExe' -NoProfile -NonInteractive -ExecutionPolicy Bypass -File '$(Join-Path $b 'app\src\build.ps1')' -Language `$lang
  if (`$LASTEXITCODE -ne 0) { Write-Output ('FAIL  build.ps1 -Language ' + `$lang + ': exit ' + `$LASTEXITCODE); exit 1 }
  `$v = (Get-Item -LiteralPath '$(Join-Path $b 'app\ServerPanel.exe')').VersionInfo
  `$want = ([IO.File]::ReadAllText('$(Join-Path $b 'app\VERSION')')).Trim()
  if (`$v.ProductVersion -ne `$want) { Write-Output ('FAIL  ' + `$lang + ': ProductVersion ' + `$v.ProductVersion + ' <> VERSION ' + `$want); exit 1 }
  Write-Output ('PASS  build ' + `$lang + ': ServerPanel.exe ' + `$v.ProductVersion)
}
"@
      $sf = Join-Path $b 'build-both.ps1'
      [IO.File]::WriteAllText($sf, $script, (New-Object Text.UTF8Encoding($true)))
      $r = Invoke-Child 'build' $PsExe @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $sf)
      $ok = $r.Code -eq 0 -and @($r.Lines | Where-Object { $_ -like 'PASS  build *' }).Count -eq 2
      Add-Result 'build' $ok $(if ($ok) { 'tr + en compiled' } else { 'build failed (exit ' + $r.Code + ')' }) $r
    }
    'ps' {
      $r = Invoke-Ps 'ps' 'ps\run-all.ps1'
      $t = Get-Totals $r.Lines '^TOTAL: (\d+) passed, (\d+) failed'
      $ok = $r.Code -eq 0 -and $t.Count -eq 1 -and $t.Failed -eq 0 -and $t.Passed -gt 0
      Add-Result 'ps' $ok ('{0} passed, {1} failed' -f $t.Passed, $t.Failed) $r
    }
    { $_ -in 'setup', 'migration', 'release' } {
      $script = @{ setup = 'setup\test-setup.ps1'; migration = 'migration\test-migration.ps1'; release = 'release\test-release.ps1' }[$s]
      $r = Invoke-Ps $s $script
      $t = Get-Totals $r.Lines '^RESULT: (\d+) passed, (\d+) failed'
      $ok = $r.Code -eq 0 -and $t.Count -eq 1 -and $t.Failed -eq 0 -and $t.Passed -gt 0
      Add-Result $s $ok ('{0} passed, {1} failed' -f $t.Passed, $t.Failed) $r
    }
    'cs' {
      $r = Invoke-Ps 'cs' 'cs\run-cs.ps1'
      $t = Get-Totals $r.Lines '^RESULT good=(\d+) bad=(\d+)'
      $ok = $r.Code -eq 0 -and $t.Count -eq 8 -and $t.Failed -eq 0   # Probe, ProbeFeatures, ProbeMinimap, ProbeWorld3D, ProbeBackupFolders, ProbeCloud, ProbeStats, ProbeDiagnostics
      $each = (@($r.Lines | Where-Object { $_ -match '^RESULT good=' }) -join ' / ')
      Add-Result 'cs' $ok ('{0} passed, {1} failed ({2})' -f $t.Passed, $t.Failed, $each) $r
    }
    'ui' {
      $node = Get-Command node -ErrorAction SilentlyContinue
      if (-not $node) {
        $results.Add([pscustomobject]@{ Suite = 'ui'; Ok = $false; Summary = 'node not found' }); Write-Host 'ui         FAIL  node not found'
      } else {
        $r = Invoke-Child 'ui' $node.Source @((Join-Path $TestsDir 'ui\check-ui.js'), (Join-Path $RepoRoot 'app\panel'))
        $ok = $r.Code -eq 0 -and @($r.Lines | Where-Object { $_ -eq 'ALL CHECKS PASSED' }).Count -eq 1
        # 3D view mesher (world3d-mesh.js) with synthetic areas
        $m = Invoke-Child 'ui-mesh' $node.Source @((Join-Path $TestsDir 'ui\test-mesh.js'), (Join-Path $RepoRoot 'app\panel'))
        $mok = $m.Code -eq 0 -and @($m.Lines | Where-Object { $_ -eq 'ALL MESH TESTS PASSED' }).Count -eq 1
        $mline = [string](@($m.Lines | Where-Object { $_ -like 'MESH RESULT *' }) | Select-Object -Last 1)
        # map view logic of world3d.js (zoom threshold, sections for a view, memory budget, 2D ground)
        $v = Invoke-Child 'ui-view' $node.Source @((Join-Path $TestsDir 'ui\test-view.js'), (Join-Path $RepoRoot 'app\panel'))
        $vok = $v.Code -eq 0 -and @($v.Lines | Where-Object { $_ -eq 'ALL VIEW TESTS PASSED' }).Count -eq 1
        $vline = [string](@($v.Lines | Where-Object { $_ -like 'VIEW RESULT *' }) | Select-Object -Last 1)
        # QR encoder of panel.js (qrMatrix, versions 1-10) read back by an independent reader; the "Add to Minecraft" link
        $q = Invoke-Child 'ui-qr' $node.Source @((Join-Path $TestsDir 'ui\test-qr.js'), (Join-Path $RepoRoot 'app\panel'))
        $qok = $q.Code -eq 0 -and @($q.Lines | Where-Object { $_ -eq 'ALL QR TESTS PASSED' }).Count -eq 1
        $qline = [string](@($q.Lines | Where-Object { $_ -like 'QR RESULT *' }) | Select-Object -Last 1)
        # colour themes: theme.js against a stand-in browser, the theme blocks of panel.css
        $th = Invoke-Child 'ui-theme' $node.Source @((Join-Path $TestsDir 'ui\test-theme.js'), (Join-Path $RepoRoot 'app\panel'))
        $thok = $th.Code -eq 0 -and @($th.Lines | Where-Object { $_ -eq 'ALL THEME TESTS PASSED' }).Count -eq 1
        $thline = [string](@($th.Lines | Where-Object { $_ -like 'THEME RESULT *' }) | Select-Object -Last 1)
        $r.Lines = @($r.Lines) + @($m.Lines) + @($v.Lines) + @($q.Lines) + @($th.Lines)
        $all = $ok -and $mok -and $vok -and $qok -and $thok
        Add-Result 'ui' $all $(if ($all) { 'all checks passed; ' + $mline + '; ' + $vline + '; ' + $qline + '; ' + $thline } elseif (-not $ok) { [string]($r.Lines | Select-Object -Last 1) } elseif (-not $mok) { 'mesh tests failed: ' + $mline } elseif (-not $vok) { 'view tests failed: ' + $vline } elseif (-not $qok) { 'QR tests failed: ' + $qline } else { 'theme tests failed: ' + $thline }) $r
      }
    }
  }
}

if ($liveCheck) {
  $same = (Get-LiveListing) -ceq $liveBefore
  $results.Add([pscustomobject]@{ Suite = 'live'; Ok = $same; Summary = '' })
  Write-Host ('live-install guard: C:\mcserver ' + $(if ($same) { 'unchanged' } else { 'CHANGED' }))
}
$failed = @($results | Where-Object { -not $_.Ok })
Write-Host ('OVERALL: ' + $(if ($failed.Count) { 'FAILED (' + (($failed | ForEach-Object { $_.Suite }) -join ', ') + ')' } else { 'all passed' }))
if ($failed.Count) { exit 1 }
exit 0
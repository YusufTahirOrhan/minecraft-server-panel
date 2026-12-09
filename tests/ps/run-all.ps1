# Runs every test script in its own powershell.exe 5.1 process and prints a summary.
$ErrorActionPreference = 'Stop'
$s = $PSScriptRoot
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
Write-Host ('PowerShell ' + $PSVersionTable.PSVersion + ' / ' + (Join-Path $PSHOME 'powershell.exe'))
Write-Host '--- live files: parse + BOM'
$liveScripts = @('common.ps1', 'internet.ps1', 'server-host.ps1', 'stop.ps1', 'start.ps1', 'update.ps1', 'auto-update.ps1', 'restore.ps1', 'migrate.ps1', 'uninstall.ps1', 'java.ps1', 'java-update.ps1', 'live-backup.ps1', 'app-update.ps1')
foreach ($f in $liveScripts) {
  $path = Join-Path (Join-Path $RepoRoot 'app') $f
  $t = $null; $e = $null
  [void][Management.Automation.Language.Parser]::ParseFile($path, [ref]$t, [ref]$e)
  $b = [IO.File]::ReadAllBytes($path)
  $bom = $b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF
  $crlf = 0; for ($i = 1; $i -lt $b.Length; $i++) { if ($b[$i] -eq 10 -and $b[$i - 1] -eq 13) { $crlf++ } }
  Write-Host ('{0,-16} parse errors={1} BOM={2} CRLF={3} bytes={4}' -f $f, @($e).Count, $bom, $crlf, $b.Length)
}
$totalElapsed = 0; $totalRemaining = 0
# Every app\*.ps1 must be in the list above (a new script would otherwise skip the parse, BOM and CRLF check).
foreach ($x in @(Get-ChildItem -LiteralPath (Join-Path $RepoRoot 'app') -Filter '*.ps1' -File | ForEach-Object { $_.Name })) {
  if ($liveScripts -notcontains $x) { $totalRemaining++; Write-Host ('FAIL  app\' + $x + ' is missing from the parse list in run-all.ps1') -ForegroundColor Red }
}
foreach ($test in 'test-pure.ps1', 'test-ipc.ps1', 'test-flow.ps1', 'test-child.ps1', 'test-host.ps1', 'test-host-notloaded.ps1', 'test-fake-playitd.ps1', 'test-power.ps1', 'test-session-job.ps1', 'test-maintenance.ps1', 'test-language.ps1', 'test-schedule.ps1', 'test-uninstall.ps1', 'test-second-backup.ps1', 'test-app-update.ps1', 'test-minimap-host.ps1', 'test-java-pure.ps1', 'test-host-java.ps1', 'test-java-update.ps1', 'test-mutex-names.ps1', 'test-auto-update.ps1', 'test-idle-restart.ps1', 'test-app-self-update.ps1', 'test-stats.ps1', 'test-crash-restart.ps1', 'test-live-backup-worker.ps1', 'test-live-backup-host.ps1') {
  $sw = [Diagnostics.Stopwatch]::StartNew()
  # A child's stderr line must not abort the whole run ($ErrorActionPreference = 'Stop' turns it into an error).
  $ErrorActionPreference = 'Continue'
  $outputText = & (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $s $test) 2>&1 | ForEach-Object { [string]$_ }
  $ErrorActionPreference = 'Stop'
  $sw.Stop()
  $outcome = @($outputText | Where-Object { $_ -match '^RESULT: (\d+) passed, (\d+) failed' })
  $leftovers = @($outputText | Where-Object { $_ -like 'FAIL *' -or ($_ -notlike 'PASS *' -and $_ -match 'Exception|error') })
  if ($outcome.Count -eq 1 -and $outcome[0] -match '^RESULT: (\d+) passed, (\d+) failed') { $totalElapsed += [int]$Matches[1]; $totalRemaining += [int]$Matches[2]; $summary = $outcome[0] }
  else { $totalRemaining++; $summary = 'NO SUMMARY (script failed)' }
  Write-Host ('{0,-26} {1}  ({2:N1} s)' -f $test, $summary, $sw.Elapsed.TotalSeconds)
  foreach ($k in $leftovers) { Write-Host ('    ' + $k) -ForegroundColor Red }
}
Write-Host ('TOTAL: ' + $totalElapsed + ' passed, ' + $totalRemaining + ' failed')
$realOne = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'MinecraftServerPanel'
Write-Host ('real %LOCALAPPDATA%\MinecraftServerPanel exists: ' + (Test-Path -LiteralPath $realOne))
Write-Host ('leftover playitd processes: ' + @(Get-Process -Name 'playitd' -ErrorAction SilentlyContinue).Count)

# app\app-update.ps1 ("Update now": installs a downloaded release over this install) in a scratch install. The release is a
# folder in app\app-update\x_<id> with a STUB setup.ps1 (same parameters as the real one) that records how it was started
# (arguments, MSP_APP_UPDATER_PID, its parent process, the AppUpdate lock, and the real setup.ps1 Test-StartedByAppUpdate
# function evaluated in that process) and then copies files the way the control file says. ServerPanel.exe is a stub built here
# (it only writes a marker file when started). Cases: success, setup failing (exit 1, files restored, added files removed),
# setup "succeeding" without a new exe, busy (server / update / restore running: nothing done), a second updater (exit 3),
# a release folder outside app\app-update (refused, never deleted). Worlds, backups and settings are checked byte for byte.
# Also the guards of the other scripts (Test-AppUpdateRunning). No network; the real setup.ps1 is only read.
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'app-self-update'
$commonText = [IO.File]::ReadAllText($commonPath, [Text.Encoding]::UTF8)
$tag = [Guid]::NewGuid().ToString('N').Substring(0, 10)
$commonText = [regex]::Replace($commonText, "'Local\\MinecraftServerPanel\.(Host|Update|Restore|Panel|AutoUpdate|AppUpdate)'", { param($m) "'Local\MSP-Test-" + $tag + '.' + $m.Groups[1].Value + "'" })
[IO.File]::WriteAllText($commonPath, $commonText, (New-Object Text.UTF8Encoding($true)))
Copy-Item -LiteralPath (Join-Path $Live 'app-update.ps1') -Destination (Join-Path $fakeApp 'app-update.ps1')
. $commonPath
Check ($AppUpdateMutexName -like 'Local\MSP-Test-*.AppUpdate*' -and $HostMutexName -like 'Local\MSP-Test-*' -and $UpdateMutexName -like 'Local\MSP-Test-*' -and $MaintenanceMutexName -like 'Local\MSP-Test-*') 'scratch common.ps1 uses unique test mutex names (AppUpdate included)'
$utf8n = New-Object Text.UTF8Encoding($false)
$utf8b = New-Object Text.UTF8Encoding($true)
$PsExe = Join-Path $PSHOME 'powershell.exe'
$Csc = [IO.Path]::Combine($env:WINDIR, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
$updater = Join-Path $fakeApp 'app-update.ps1'
$workDir = Join-Path $fakeApp 'app-update'
$resultFile = Join-Path $fakeApp 'app-update-result.json'
$marker = Join-Path $work 'panel-started.txt'

# ---- stub ServerPanel.exe builds: the "old" (1.0.0) and the "new" (9.9.9) version; started, it only writes the marker
function New-StubExe([string]$version, [string]$out) {
  $src = Join-Path $work ('stub-' + $version + '.cs')
  [IO.File]::WriteAllText($src, '[assembly: System.Reflection.AssemblyInformationalVersion("' + $version + '")] class P { static void Main(string[] a) { System.IO.File.WriteAllText(@"' + $marker + '", string.Join(" ", a)); } }', $utf8n)
  & $Csc /nologo /target:winexe ('/out:' + $out) $src | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'stub exe did not compile' }
}
$oldExe = Join-Path $work 'old\ServerPanel.exe'; $newExe = Join-Path $work 'new\ServerPanel.exe'
foreach ($d in @('old', 'new')) { [void][IO.Directory]::CreateDirectory((Join-Path $work $d)) }
New-StubExe '1.0.0' $oldExe
New-StubExe '9.9.9' $newExe
Check ([Diagnostics.FileVersionInfo]::GetVersionInfo($newExe).ProductVersion -ceq '9.9.9') 'stub exe carries its ProductVersion'

# ---- the real setup.ps1's Test-StartedByAppUpdate (evaluated inside the stub setup process)
$setupPath = Join-Path $RepoRoot 'setup.ps1'
$tk = $null; $pe = $null
$setupAst = [Management.Automation.Language.Parser]::ParseFile($setupPath, [ref]$tk, [ref]$pe)
$startedFn = @($setupAst.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Test-StartedByAppUpdate' }, $false))
Check ($startedFn.Count -eq 1) 'setup.ps1 defines Test-StartedByAppUpdate'
$stubSetup = @'
param([string]$Language, [string]$Folder, [switch]$Silent, [switch]$AcceptEula, [switch]$SkipServerDownload, [switch]$SkipFirewall, [switch]$SkipShortcuts)
$ErrorActionPreference = 'Stop'
__FUNCTION__
$c = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'control.json') -Raw | ConvertFrom-Json
$m = $null
$held = [Threading.Mutex]::TryOpenExisting($c.Mutex, [ref]$m)
if ($m) { $m.Dispose() }
$parent = [int](Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $PID)).ParentProcessId
$rec = [ordered]@{ Args = @($args); Bound = (($PSBoundParameters.GetEnumerator() | Sort-Object Key | ForEach-Object { $_.Key + '=' + $_.Value }) -join ';'); UpdaterPid = [string]$env:MSP_APP_UPDATER_PID; Parent = $parent; Held = $held; Started = (Test-StartedByAppUpdate) }
[IO.File]::WriteAllText($c.Record, ($rec | ConvertTo-Json -Compress))
$app = Join-Path $Folder 'app'
if ($c.Mode -ne 'nothing') {
  [IO.File]::WriteAllText((Join-Path $app 'VERSION'), "9.9.9`r`n")
  [IO.File]::WriteAllText((Join-Path $app 'stop.ps1'), '# replaced by the release')
  [IO.File]::WriteAllText((Join-Path $app 'panel\new.js'), '// added by the release')
  [IO.File]::WriteAllText((Join-Path $app 'added.ps1'), '# added by the release')
  [IO.File]::WriteAllText((Join-Path $Folder 'Uninstall.cmd'), 'new uninstall')
}
if ($c.Mode -eq 'ok') { Copy-Item -LiteralPath $c.NewExe -Destination (Join-Path $app 'ServerPanel.exe') -Force }
Write-Host 'stub setup done'
if ($c.Mode -eq 'fail') { Write-Host 'ERROR: the panel does not build'; exit 1 }
exit 0
'@
$stubSetup = $stubSetup.Replace('__FUNCTION__', $startedFn[0].Extent.Text)

# ---- the scratch install: app files, a world, a backup, settings
[IO.File]::WriteAllText((Join-Path $fakeApp 'VERSION'), "1.0.0`r`n", $utf8n)
[void][IO.Directory]::CreateDirectory((Join-Path $fakeApp 'panel')); [void][IO.Directory]::CreateDirectory((Join-Path $fakeApp 'src'))
[IO.File]::WriteAllText((Join-Path $fakeApp 'panel\index.html'), '<!doctype html>old', $utf8n)
[IO.File]::WriteAllText((Join-Path $fakeApp 'src\ServerPanel.cs'), '// old', $utf8n)
[IO.File]::WriteAllText((Join-Path $fakeApp 'src\build.ps1'), '# old', $utf8n)
[IO.File]::WriteAllText((Join-Path $fakeRoot 'Uninstall.cmd'), 'old uninstall', $utf8n)
[IO.File]::WriteAllText($ManagementSettingsFile, '{"Language":"tr","PhoneAccess":false}', $utf8n)
[void][IO.Directory]::CreateDirectory((Join-Path $fakeRoot 'bedrock\worlds\W\db'))
[IO.File]::WriteAllText((Join-Path $fakeRoot 'bedrock\worlds\W\level.dat'), 'world data', $utf8n)
[void][IO.Directory]::CreateDirectory((Join-Path $fakeRoot 'bedrock\backups'))
[IO.File]::WriteAllText((Join-Path $fakeRoot 'bedrock\backups\backup_2027-01-01_10-00-00.zip'), 'backup data', $utf8n)
function Get-Tree([string[]]$folders) {
  (@(foreach ($d in $folders) { if ([IO.Directory]::Exists($d)) { Get-ChildItem -LiteralPath $d -Recurse -File | Sort-Object FullName | ForEach-Object { $_.FullName.Substring($fakeRoot.Length) + '=' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } } }) -join '|')
}
$dataFolders = @((Join-Path $fakeRoot 'bedrock'))
function Get-AppState { (Get-Tree @($fakeApp)) -replace '\|?\\app\\(app-update|logs)\\[^|]*', '' -replace '\|?\\app\\app-update-result\.json=[^|]*', '' }
function Reset-Install {
  Copy-Item -LiteralPath $oldExe -Destination (Join-Path $fakeApp 'ServerPanel.exe') -Force
  Copy-Item -LiteralPath (Join-Path $Live 'stop.ps1') -Destination (Join-Path $fakeApp 'stop.ps1') -Force
  [IO.File]::WriteAllText((Join-Path $fakeApp 'VERSION'), "1.0.0`r`n", $utf8n)
  [IO.File]::WriteAllText((Join-Path $fakeRoot 'Uninstall.cmd'), 'old uninstall', $utf8n)
  foreach ($f in @('panel\new.js', 'added.ps1', 'app-update-result.json')) { Remove-Item -LiteralPath (Join-Path $fakeApp $f) -Force -ErrorAction SilentlyContinue }
  foreach ($f in @($marker)) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
  if ([IO.Directory]::Exists($workDir)) { Remove-Item -LiteralPath $workDir -Recurse -Force }
}
# A release folder app\app-update\x_<name> with the stub setup and app\VERSION 9.9.9.
function New-Release([string]$mode, [string]$parent = $workDir) {
  $r = Join-Path $parent ('x_' + [Guid]::NewGuid().ToString('N'))
  [void][IO.Directory]::CreateDirectory((Join-Path $r 'app'))
  [IO.File]::WriteAllText((Join-Path $r 'setup.ps1'), $stubSetup, $utf8b)
  [IO.File]::WriteAllText((Join-Path $r 'app\VERSION'), "9.9.9`r`n", $utf8n)
  $c = [ordered]@{ Mode = $mode; Mutex = $AppUpdateMutexName; Record = (Join-Path $work 'setup-record.json'); NewExe = $newExe }
  [IO.File]::WriteAllText((Join-Path $r 'control.json'), ($c | ConvertTo-Json), $utf8n)
  Remove-Item -LiteralPath $c.Record -Force -ErrorAction SilentlyContinue
  return $r
}
function Invoke-Updater([string]$source, [string]$extra = '') {
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  $a = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $updater, '-SourceFolder', $source, '-ToVersion', '9.9.9', '-FromVersion', '1.0.0', '-PanelProcessId', '0')
  if ($extra) { $a += $extra }
  $p = Start-Process -FilePath $PsExe -ArgumentList ($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -PassThru -WindowStyle Hidden -WorkingDirectory $env:SystemRoot
  $null = $p.Handle   # keeps the exit code readable
  $ErrorActionPreference = $old
  if (-not $p.WaitForExit(120000)) { try { $p.Kill() } catch { }; return @{ Code = -99; Pid = $p.Id } }
  return @{ Code = $p.ExitCode; Pid = $p.Id }
}
function Read-Result { try { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($resultFile, [Text.Encoding]::UTF8))) } catch { return $null } }
function Read-SetupRecord { $f = Join-Path $work 'setup-record.json'; if ([IO.File]::Exists($f)) { return (ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($f))) } return $null }
function Wait-Marker { $end = (Get-Date).AddSeconds(15); while ((Get-Date) -lt $end -and -not [IO.File]::Exists($marker)) { Start-Sleep -Milliseconds 200 }; [IO.File]::Exists($marker) }
function Get-NewestLog { @(Get-ChildItem -LiteralPath $LogsDir -Filter 'app-update_*.log' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)[0] }

# ================= success
Reset-Install
$dataBefore = Get-Tree $dataFolders
$settingsBefore = [IO.File]::ReadAllText($ManagementSettingsFile)
$release = New-Release 'ok'
$r = Invoke-Updater $release
$res = Read-Result
$rec = Read-SetupRecord
Check ($r.Code -eq 0 -and $res.ok -eq $true -and $res.from -ceq '1.0.0' -and $res.to -ceq '9.9.9' -and $res.reason -ceq '' -and $res.log -like 'app-update_*.log') ('success: exit 0, result ok 1.0.0 -> 9.9.9 (exit ' + $r.Code + ')')
Check ($null -ne $rec -and $rec.Bound -ceq ('Folder=' + $fakeRoot + ';Language=tr;Silent=True;SkipFirewall=True;SkipServerDownload=True;SkipShortcuts=True') -and @($rec.Args).Count -eq 0) ('success: setup run with -Folder <root> -Language tr -Silent -SkipServerDownload -SkipFirewall -SkipShortcuts only (' + $(if ($rec) { $rec.Bound }) + ')')
Check ($null -ne $rec -and $rec.Held -eq $true -and [string]$rec.UpdaterPid -ceq [string]$r.Pid -and $rec.Parent -eq $r.Pid -and $rec.Started -eq $true) 'success: setup ran while the AppUpdate lock was held; MSP_APP_UPDATER_PID = its parent (the updater); the real Test-StartedByAppUpdate accepts it'
Check ((Get-AppVersion) -ceq '9.9.9' -and [Diagnostics.FileVersionInfo]::GetVersionInfo($PanelExe).ProductVersion -ceq '9.9.9' -and [IO.File]::Exists((Join-Path $fakeApp 'panel\new.js'))) 'success: the new files stay'
Check ((Get-Tree $dataFolders) -ceq $dataBefore -and [IO.File]::ReadAllText($ManagementSettingsFile) -ceq $settingsBefore) 'success: worlds, backups and settings untouched'
Check (-not [IO.Directory]::Exists($release) -and @(Get-ChildItem -LiteralPath $workDir -Directory -ErrorAction SilentlyContinue).Count -eq 0) 'success: release folder and rollback copy removed'
Check ((Wait-Marker) -and [IO.File]::ReadAllText($marker) -ceq '--no-browser') 'success: the panel is started again with --no-browser'
$log = Get-NewestLog
$logText = if ($log) { [IO.File]::ReadAllText($log.FullName) } else { '' }
Check ($logText.Contains('Panel update 1.0.0 -> 9.9.9') -and $logText.Contains('setup: stub setup done') -and $logText.Contains('setup.ps1 exit code: 0') -and $logText.Contains('Updated to 9.9.9.')) 'success: the log has the setup output and the outcome'
Check (-not (Test-AppUpdateRunning)) 'success: lock released'
Check ($null -eq [Environment]::GetEnvironmentVariable('MSP_APP_UPDATER_PID')) 'the test process never had MSP_APP_UPDATER_PID'

# ================= setup fails: everything put back
Reset-Install
$appBefore = Get-AppState
$release = New-Release 'fail'
$r = Invoke-Updater $release '-NoPanelStart'
$res = Read-Result
Check ($r.Code -eq 1 -and $res.ok -eq $false -and $res.reason.Contains('(çıkış kodu 1)') -and $res.to -ceq '9.9.9') ('setup exit 1: exit 1, result failed with the exit code (' + $(if ($res) { $res.reason }) + ')')
Check ((Get-AppState) -ceq $appBefore) 'setup exit 1: every app file is back byte for byte (VERSION, stop.ps1, exe), added files removed'
Check (-not [IO.File]::Exists((Join-Path $fakeApp 'panel\new.js')) -and -not [IO.File]::Exists((Join-Path $fakeApp 'added.ps1')) -and [IO.File]::ReadAllText((Join-Path $fakeRoot 'Uninstall.cmd')) -ceq 'old uninstall') 'setup exit 1: panel\new.js and added.ps1 removed; Uninstall.cmd restored'
Check ((Get-Tree $dataFolders) -ceq $dataBefore) 'setup exit 1: worlds and backups untouched'
Check (@(Get-ChildItem -LiteralPath $workDir -Directory -ErrorAction SilentlyContinue).Count -eq 0) 'setup exit 1: release folder and rollback copy removed'
Check (-not [IO.File]::Exists($marker)) '-NoPanelStart: the panel is not started'
$logText = [IO.File]::ReadAllText((Get-NewestLog).FullName)
Check ($logText.Contains('setup: ERROR: the panel does not build') -and $logText.Contains('Previous version restored.')) 'setup exit 1: the log has the error and the restore'

# ================= setup exits 0 but the exe was not rebuilt
Reset-Install
$release = New-Release 'noexe'
$r = Invoke-Updater $release '-NoPanelStart'
$res = Read-Result
Check ($r.Code -eq 1 -and $res.ok -eq $false -and $res.reason.Contains('ServerPanel.exe') -and (Get-AppVersion) -ceq '1.0.0' -and (Get-AppState) -ceq $appBefore) 'exit 0 without a new exe: failed, previous version back'

# ================= busy: nothing is done
foreach ($case in @(@('server running', $HostMutexName, 'çalışıyor'), @('update running', $UpdateMutexName, 'güncelleniyor'), @('auto-update running', $AutoUpdateMutexName, 'güncelleniyor'), @('restore running', $MaintenanceMutexName, 'geri yükleniyor'), @('online play setup', $InternetMutexName, 'İnternetten katılım'))) {
  Reset-Install
  $release = New-Release 'ok'
  $held = New-Object System.Threading.Mutex($true, $case[1])
  try { $r = Invoke-Updater $release '-NoPanelStart' } finally { $held.ReleaseMutex(); $held.Dispose() }
  $res = Read-Result
  Check ($r.Code -eq 1 -and $res.ok -eq $false -and $res.reason.Contains($case[2]) -and $null -eq (Read-SetupRecord) -and (Get-AppState) -ceq $appBefore -and -not [IO.Directory]::Exists($release)) ('busy (' + $case[0] + '): refused, setup not run, nothing changed, release folder removed')
}

# ================= a second updater
Reset-Install
$release = New-Release 'ok'
$held = New-Object System.Threading.Mutex($true, $AppUpdateMutexName)
try {
  Check (Test-AppUpdateRunning) 'Test-AppUpdateRunning: true while the lock is held'
  $r = Invoke-Updater $release '-NoPanelStart'
} finally { $held.ReleaseMutex(); $held.Dispose() }
Check ($r.Code -eq 3 -and $null -eq (Read-Result) -and $null -eq (Read-SetupRecord) -and [IO.Directory]::Exists($release) -and (Get-AppState) -ceq $appBefore) 'lock already held: exit 3, nothing written or deleted'
Check (-not (Test-AppUpdateRunning)) 'Test-AppUpdateRunning: false after release'

# ================= release folder outside app\app-update
Reset-Install
$outside = New-Release 'ok' (Join-Path $work 'elsewhere')
$r = Invoke-Updater $outside '-NoPanelStart'
$res = Read-Result
Check ($r.Code -eq 1 -and $res.ok -eq $false -and $null -eq (Read-SetupRecord) -and [IO.Directory]::Exists($outside) -and (Get-AppState) -ceq $appBefore) 'release folder outside app\app-update: refused, setup not run, the folder is not deleted'
$release = New-Release 'ok'
[IO.File]::WriteAllText((Join-Path $release 'app\VERSION'), "9.9.8`r`n", $utf8n)
$r = Invoke-Updater $release '-NoPanelStart'
Check ($r.Code -eq 1 -and (Read-Result).ok -eq $false -and $null -eq (Read-SetupRecord)) 'release whose app\VERSION is not -ToVersion: refused'

# ================= the other scripts refuse while the panel updates (text checks; the C# probe and test-setup cover their sides)
foreach ($s in @('start.ps1', 'server-host.ps1', 'update.ps1', 'java-update.ps1', 'restore.ps1', 'auto-update.ps1', 'uninstall.ps1')) {
  $text = [IO.File]::ReadAllText((Join-Path $Live $s), [Text.Encoding]::UTF8)
  Check ($text.Contains('Test-AppUpdateRunning')) ($s + ' checks Test-AppUpdateRunning')
}
Check (([regex]::Matches([IO.File]::ReadAllText((Join-Path $Live 'auto-update.ps1'), [Text.Encoding]::UTF8), 'Test-AppUpdateRunning')).Count -eq 2) 'auto-update.ps1: both the update and the start step check it'
$setupText = [IO.File]::ReadAllText($setupPath, [Text.Encoding]::UTF8)
Check ($setupText.Contains("'java-update.ps1', 'app-update.ps1',") -and $setupText.Contains('(Test-Mutex $AppUpdateMutexName) -and -not (Test-StartedByAppUpdate)')) 'setup.ps1: app-update.ps1 is a required file; Assert-NotRunning refuses the AppUpdate lock unless started by the updater'

Reset-Install
Write-Outcome

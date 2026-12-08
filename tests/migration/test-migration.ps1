# Tests for the one-time 2.x -> 3.0 migration (app\migrate.ps1 and its use in setup.ps1).
# Fake 2.x installations are built in the scratch work folder from the 2.1 code (_yonetim of the 2.1 commit, from git history; its own ortak.ps1 writes
# the settings, status and backups in a child powershell.exe, see make-v2.ps1). Each has its own fake %LOCALAPPDATA%,
# desktop and Startup folder.
# SAFETY: nothing outside this scratch folder is written. setup.ps1 is dot-sourced (it only defines its functions); then
#  - $script:MigrationLocalAppData, Get-DesktopFolder and Get-StartupFolder point at scratch folders,
#  - Get-NetFirewallRule / Get-NetFirewallApplicationFilter read an in-memory rule list; New-/Remove-NetFirewallRule,
#    Set-NetConnectionProfile, Get-NetConnectionProfile and Start-Process throw if they are ever called in this process,
#  - Invoke-FirewallScript (the UAC step) is replaced by a mock; the generated elevated script itself is run (section F)
#    in a child powershell.exe with all firewall cmdlets replaced by functions working on a JSON file,
#  - Test-Mutex / Test-MigrationMutex look at a test list (the real 2.x mutex names are never created or opened here),
#  - Assert-Environment, Select-InstallFolder, Test-Administrator, Start-PanelProcess are mocked; Copy-AppFiles is the
#    real one, followed by a fake build.ps1 (and, in section H, a copy of update.ps1 with the download replaced).
# The only processes started are powershell.exe (make-v2.ps1, fake build.ps1, update.ps1 copy, section F) and copies of
# probe\sleeper.exe (a do-nothing program) named bedrock_server.exe / playitd.exe / SunucuPaneli.exe in scratch folders.
# The real install (C:\mcserver), the real %LOCALAPPDATA%\MCSunucuPaneli, the desktop and the Startup folder are only
# listed (names, sizes, times; no file is opened) before and after, and must be unchanged.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')   # $RepoRoot (code under test), $TestWorkRoot (scratch, outside the repository)
$S = Get-TestWorkDir 'migration'
$Work0 = $RepoRoot
$V21 = [IO.Path]::Combine((Get-HistoryTree $HistoryV21), '_yonetim')
# probe\sleeper.exe: built here from probe\sleeper.cs (a do-nothing program, FileVersion 1.21.0.1).
[void][IO.Directory]::CreateDirectory([IO.Path]::Combine($S, 'probe'))
& ([IO.Path]::Combine($env:WINDIR, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')) /nologo /target:winexe ('/out:' + [IO.Path]::Combine($S, 'probe\sleeper.exe')) ([IO.Path]::Combine($PSScriptRoot, 'probe\sleeper.cs')) | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'probe\sleeper.cs did not compile' }
$SetupScript = [IO.Path]::Combine($Work0, 'setup.ps1')
$Builder = [IO.Path]::Combine($PSScriptRoot, 'make-v2.ps1')
$Sleeper = [IO.Path]::Combine($S, 'probe\sleeper.exe')
$W = [IO.Path]::Combine($S, 'work')
$PsExe0 = [IO.Path]::Combine($PSHOME, 'powershell.exe')
foreach ($f in @($SetupScript, $Builder, $Sleeper, [IO.Path]::Combine($V21, 'ortak.ps1'), [IO.Path]::Combine($Work0, 'app\migrate.ps1'))) { if (-not [IO.File]::Exists($f)) { throw ('missing input: ' + $f) } }
function Test-ScratchPath([string]$p) { $p -and [IO.Path]::GetFullPath($p).StartsWith($W + '\', [StringComparison]::OrdinalIgnoreCase) }
Set-Location -LiteralPath $S

$script:elapsed = 0; $script:restLeft = 0
function Check([bool]$cond, [string]$itemName, [string]$detailText) {
  if ($cond) { $script:elapsed++; Write-Host ('PASS  ' + $itemName) }
  else { $script:restLeft++; Write-Host ('FAIL  ' + $itemName + $(if ($detailText) { '  >> ' + $detailText } else { '' })) -ForegroundColor Red }
}

# ------------------------------------------------------------------ live guards (listing only)
$RealLad = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
function Get-Listing([string]$dir, [string]$filter, [bool]$recurse) {
  if (-not [IO.Directory]::Exists($dir)) { return ('MISSING ' + $dir) }
  $opt = [IO.SearchOption]::TopDirectoryOnly; if ($recurse) { $opt = [IO.SearchOption]::AllDirectories }
  $l = New-Object System.Collections.Generic.List[string]
  try {
    foreach ($f in [IO.Directory]::GetFiles($dir, $filter, $opt)) { $i = New-Object IO.FileInfo($f); $l.Add($f + '|' + $i.Length + '|' + $i.LastWriteTimeUtc.Ticks) }
    foreach ($d in [IO.Directory]::GetDirectories($dir, '*', $opt)) { $l.Add($d + '\') }
  } catch { $l.Add('ERROR ' + $_.Exception.GetType().Name) }
  $a = $l.ToArray(); [Array]::Sort($a, [StringComparer]::Ordinal); return ($a -join "`n")
}
function Get-LiveState {
  [ordered]@{
    'LOCALAPPDATA\MCSunucuPaneli (recursive listing)' = (Get-Listing ([IO.Path]::Combine($RealLad, 'MCSunucuPaneli')) '*' $true)
    'LOCALAPPDATA\MinecraftServerPanel'                 = (Get-Listing ([IO.Path]::Combine($RealLad, 'MinecraftServerPanel')) '*' $true)
    'C:\mcserver (top level)'                         = (Get-Listing 'C:\mcserver' '*' $false)
    'C:\mcserver\_yonetim (top level)'                = (Get-Listing 'C:\mcserver\_yonetim' '*' $false)
    'Desktop *.lnk'                                   = (Get-Listing ([Environment]::GetFolderPath('Desktop')) '*.lnk' $false)
    'Startup *.lnk'                                   = (Get-Listing ([Environment]::GetFolderPath('Startup')) '*.lnk' $false)
  }
}
$LiveBefore = Get-LiveState
# C:\mcserver top-level folders change their times when the real server runs; only the names are compared for folders.

# ------------------------------------------------------------------ scratch folder
if ([IO.Directory]::Exists($W)) {
  foreach ($p in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $pp = $null; try { $pp = $_.Path } catch { }; $pp -and (Test-ScratchPath $pp) })) { try { $p.Kill(); [void]$p.WaitForExit(5000) } catch { } }
  [IO.Directory]::Delete($W, $true)
}
[void][IO.Directory]::CreateDirectory($W)

# ------------------------------------------------------------------ setup.ps1 + mocks
. $SetupScript
Remove-Variable -Name Language -Scope Script -Force -ErrorAction SilentlyContinue
$script:Language = $null
$DefaultFolder = [IO.Path]::Combine($W, 'no-default-folder')
$script:SetupLanguage = 'tr'
Check ($null -ne (Get-Command New-MigrationPlan -CommandType Function -ErrorAction SilentlyContinue) -and $MigrationScript -eq [IO.Path]::Combine($Work0, 'app\migrate.ps1')) '0 setup.ps1 dot-sources app\migrate.ps1 from the downloaded app folder'
$t = $null; $e = $null
[void][Management.Automation.Language.Parser]::ParseFile([IO.Path]::Combine($Work0, 'app\migrate.ps1'), [ref]$t, [ref]$e)
$mb = [IO.File]::ReadAllBytes([IO.Path]::Combine($Work0, 'app\migrate.ps1'))
$mt = [Text.Encoding]::UTF8.GetString($mb)
Check (@($e).Count -eq 0 -and $mb[0] -eq 0xEF -and $mb[1] -eq 0xBB -and $mb[2] -eq 0xBF -and -not [regex]::IsMatch($mt, '[^\r]\n')) '0 migrate.ps1: parses with 0 errors, UTF-8 BOM, CRLF only'
Check ($RequiredFiles -contains 'migrate.ps1') '0 setup.ps1 lists migrate.ps1 in $RequiredFiles'

$script:LiveLadPath = $script:MigrationLocalAppData
Check ($script:LiveLadPath -eq $RealLad) '0 by default the migration uses the real %LOCALAPPDATA% (only the tests redirect it)'
$script:MigrationLocalAppData = [IO.Path]::Combine($W, 'lad-unused')
function Assert-ScratchLad { if (-not (Test-ScratchPath $script:MigrationLocalAppData)) { throw ('SAFETY: MigrationLocalAppData ' + $script:MigrationLocalAppData) } }

$script:fakeMutexes = New-Object System.Collections.Generic.HashSet[string]
function Test-Mutex([string]$name) { $script:fakeMutexes.Contains($name) }
function Test-MigrationMutex([string]$name) { $script:fakeMutexes.Contains($name) }
$script:tDesktop = $null; $script:tStartup = $null; $script:tRoot = $null
function Get-DesktopFolder { if (-not (Test-ScratchPath $script:tDesktop)) { throw 'SAFETY: desktop' }; $script:tDesktop }
function Get-StartupFolder { if (-not (Test-ScratchPath $script:tStartup)) { throw 'SAFETY: startup' }; $script:tStartup }
function Assert-Environment { }
function Select-InstallFolder { if (-not (Test-ScratchPath $script:tRoot)) { throw ('SAFETY: ' + $script:tRoot) }; Assert-ScratchLad; return $script:tRoot }
$script:admin = $false
function Test-Administrator { $script:admin }
$script:panelStarts = New-Object System.Collections.Generic.List[string]
function Start-PanelProcess([string]$panelExe, [string]$management, [string]$arguments) { $script:panelStarts.Add($panelExe + '|' + $arguments) }
function Start-Process { throw 'SAFETY: Start-Process called in the test process' }
function New-NetFirewallRule { throw 'SAFETY: New-NetFirewallRule' }
function Remove-NetFirewallRule { throw 'SAFETY: Remove-NetFirewallRule' }
function Set-NetConnectionProfile { throw 'SAFETY: Set-NetConnectionProfile' }
function Get-NetConnectionProfile { throw 'SAFETY: Get-NetConnectionProfile' }
function Get-PublicNetworks { @() }
# Firewall: in-memory rules { Group; Program; Name }.
$script:fwRules = New-Object System.Collections.Generic.List[object]
function Get-NetFirewallRule {
  [CmdletBinding()] param([string]$Group, [Parameter(ValueFromPipeline = $true)]$InputObject)
  process { if ($null -ne $InputObject) { return $InputObject.Rule }; @($script:fwRules | Where-Object { $_.Group -ceq $Group }) }
}
function Get-NetFirewallApplicationFilter {
  [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject, [string]$Program)
  process {
    if ($null -ne $InputObject) { return [pscustomobject]@{ Program = $InputObject.Program } }
    if (-not $Program) { throw 'MOCK: unexpected call' }
    $want = [Management.Automation.WildcardPattern]::Unescape($Program)
    foreach ($r in @($script:fwRules | Where-Object { [string]::Equals([string]$_.Program, $want, [StringComparison]::OrdinalIgnoreCase) })) { [pscustomobject]@{ Program = $r.Program; Rule = $r } }
  }
}
$script:fwDone = @{}
function Get-FirewallState([string]$program, $rules) { if ($script:fwDone[$program]) { return 'done' }; return 'missing' }
$script:uacAccepted = $true
$script:uacCalls = New-Object System.Collections.Generic.List[object]
function Invoke-FirewallScript($targets, [int[]]$interfaces, [string[]]$legacyPrograms, [string[]]$legacyAnyGroup) {
  $script:uacCalls.Add([pscustomobject]@{ Targets = @(@($targets) | ForEach-Object { $_.Program }); Legacy = @($legacyPrograms | Where-Object { $_ }); AnyGroup = @($legacyAnyGroup | Where-Object { $_ }) })
  if (-not $script:uacAccepted) { return [pscustomobject]@{ Started = $false; Code = $null; Messages = @(); Error = 'The operation was canceled by the user. (mock)' } }
  foreach ($lp in @($legacyPrograms | Where-Object { $_ })) {
    foreach ($r in @($script:fwRules | Where-Object { $_.Group -ceq $MigrationLegacyFirewallGroup -and [string]::Equals($_.Program, $lp, [StringComparison]::OrdinalIgnoreCase) })) { [void]$script:fwRules.Remove($r) }
    if (@($legacyAnyGroup | Where-Object { [string]::Equals($_, $lp, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
      foreach ($r in @($script:fwRules | Where-Object { [string]::Equals($_.Program, $lp, [StringComparison]::OrdinalIgnoreCase) })) { [void]$script:fwRules.Remove($r) }
    }
  }
  foreach ($h in @($targets)) { $script:fwDone[$h.Program] = $true; $script:fwRules.Add([pscustomobject]@{ Group = $FirewallGroup; Program = $h.Program; Name = $h.Name }) }
  return [pscustomobject]@{ Started = $true; Code = 0; Messages = @('rules (mock)'); Error = $null }
}
# Real file copy, then a fake build.ps1 (writes a placeholder ServerPanel.exe; the real build is tested by the cs suite).
$RealCopy = ${function:Copy-AppFiles}
$script:updateCopy = $null
function Copy-AppFiles([string]$targetManagement, [string[]]$list) {
  if (-not (Test-ScratchPath $targetManagement)) { throw ('SAFETY: ' + $targetManagement) }
  & $RealCopy $targetManagement $list
  $fake = '$e = [IO.Path]::Combine([IO.Path]::GetDirectoryName($PSScriptRoot), ''ServerPanel.exe'')' + "`r`n" + '[IO.File]::WriteAllText($e, ''fake panel'')' + "`r`n" + 'exit 0' + "`r`n"
  [IO.File]::WriteAllText([IO.Path]::Combine($targetManagement, 'src\build.ps1'), $fake, (New-Object Text.UTF8Encoding($true)))
  if ($script:updateCopy) { [IO.File]::WriteAllText([IO.Path]::Combine($targetManagement, 'update.ps1'), $script:updateCopy, (New-Object Text.UTF8Encoding($true))) }
}
# Console prompts: answers from a queue (empty = Enter); every prompt is recorded.
$script:replies = New-Object System.Collections.Generic.Queue[string]
$script:promptList = New-Object System.Collections.Generic.List[string]
function Read-Host([string]$Prompt) { $script:promptList.Add($Prompt); if ($script:replies.Count -gt 0) { return $script:replies.Dequeue() }; return '' }
function Invoke-Captured([scriptblock]$sb) {
  $script:runError = $null
  $recordList = @(& { try { & $sb } catch { $script:runError = $_.Exception } } 6>&1)
  $infoRecords = @($recordList | Where-Object { $_ -is [System.Management.Automation.InformationRecord] })
  [pscustomobject]@{ Returned = @($recordList | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] }); Printed = (@($infoRecords | ForEach-Object { [string]$_.MessageData }) -join "`n"); Hata = $script:runError }
}

# ------------------------------------------------------------------ helpers
$u8 = New-Object Text.UTF8Encoding($false)
$rnd = New-Object Random 7
function Write-Random([string]$path, [int]$size) {
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
  $b = New-Object byte[] $size; $rnd.NextBytes($b); [IO.File]::WriteAllBytes($path, $b)
}
function Write-Text([string]$path, [string]$text) {
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
  [IO.File]::WriteAllText($path, $text, $u8)
}
function Get-Sha([string]$p) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); try { [BitConverter]::ToString($sha.ComputeHash($fs)).Replace('-', '') } finally { $fs.Dispose() } } finally { $sha.Dispose() }
}
# rel -> "len|sha|attributes" for every file, rel\ -> 'DIR' for every folder.
function Get-Tree([string]$dir) {
  $h = New-Object 'System.Collections.Generic.SortedDictionary[string,string]' ([StringComparer]::Ordinal)
  if (-not [IO.Directory]::Exists($dir)) { return $h }
  foreach ($d in [IO.Directory]::GetDirectories($dir, '*', [IO.SearchOption]::AllDirectories)) { $h[$d.Substring($dir.Length + 1) + '\'] = 'DIR' }
  foreach ($f in [IO.Directory]::GetFiles($dir, '*', [IO.SearchOption]::AllDirectories)) {
    $i = New-Object IO.FileInfo($f)
    $h[$f.Substring($dir.Length + 1)] = [string]$i.Length + '|' + (Get-Sha $f) + '|' + [string]([int]$i.Attributes -band 0x1)
  }
  return $h
}
function Get-State($inst) { [pscustomobject]@{ Root = (Get-Tree $inst.Root); Lad = (Get-Tree $inst.Lad); Desktop = (Get-Tree $inst.Desktop); Startup = (Get-Tree $inst.Startup) } }
function Compare-Tree($a, $b) {
  $d = New-Object System.Collections.Generic.List[string]
  foreach ($k in $a.Keys) { if (-not $b.ContainsKey($k)) { $d.Add('missing ' + $k) } elseif ($a[$k] -cne $b[$k]) { $d.Add('changed ' + $k) } }
  foreach ($k in $b.Keys) { if (-not $a.ContainsKey($k)) { $d.Add('extra ' + $k) } }
  return (@($d | Select-Object -First 8) -join '; ')
}
function Compare-State($a, $b) {
  $r = @()
  foreach ($n in 'Root', 'Lad', 'Desktop', 'Startup') { $x = Compare-Tree $a.$n $b.$n; if ($x) { $r += ($n + ': ' + $x) } }
  return ($r -join ' || ')
}
function Stop-Sleepers {
  foreach ($p in @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $pp = $null; try { $pp = $_.Path } catch { }; $pp -and (Test-ScratchPath $pp) })) { try { $p.Kill(); [void]$p.WaitForExit(5000) } catch { } }
}
function Start-Sleeper([string]$asPath) {
  if (-not (Test-ScratchPath $asPath)) { throw 'SAFETY: sleeper' }
  [IO.File]::Copy($Sleeper, $asPath, $true)
  $psi = New-Object Diagnostics.ProcessStartInfo($asPath); $psi.UseShellExecute = $false; $psi.WorkingDirectory = [IO.Path]::GetDirectoryName($asPath)
  $p = [Diagnostics.Process]::Start($psi)
  for ($i = 0; $i -lt 50 -and @(Get-Process -Id $p.Id -ErrorAction SilentlyContinue).Count -eq 0; $i++) { Start-Sleep -Milliseconds 50 }
  return $p
}
# Ends the sleeper started by Start-Sleeper and waits until its image file is left alone, so the next setup run's
# pre-flight check (it opens every file exclusively) cannot see it "in use by another program".
# Why the wait is needed: shortly after a program exits, Windows services open its .exe to inventory it (seen:
# "Connected User Experiences and Telemetry" (DiagTrack) ~0.6 s and "Inventory and Compatibility Appraisal"
# (InventorySvc) ~2.6 s after the exit, in about 1 of 3 runs). They open it by path, so a file put back at the same
# path (-restoreBytes) is hit as well. Steps: the process with this PID is killed and must exit (10 s); leftover
# processes running from the same path are killed too; the file is restored if asked; then the file must open
# exclusively, at least 5 s after the exit and with no failed exclusive open in the last 2 s (bounded: 30 s).
function Stop-Sleeper($p, [byte[]]$restoreBytes = $null) {
  if (-not $p) { return }
  $exe = $p.StartInfo.FileName
  $procId = $p.Id
  try { if (-not $p.HasExited) { $p.Kill() } } catch [InvalidOperationException] { } catch [ComponentModel.Win32Exception] { }   # it exited meanwhile
  if (-not $p.WaitForExit(10000)) { throw ('Stop-Sleeper: the fake program (PID ' + $procId + ') did not exit within 10 s: ' + $exe) }
  $exited = [Diagnostics.Stopwatch]::StartNew()
  foreach ($q in @(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($exe)) -ErrorAction SilentlyContinue)) {
    $qp = $null; try { $qp = $q.Path } catch { }
    if ($qp -and [string]::Equals($qp, $exe, [StringComparison]::OrdinalIgnoreCase)) {
      try { $q.Kill() } catch { }
      if (-not $q.WaitForExit(10000)) { throw ('Stop-Sleeper: a leftover process (PID ' + $q.Id + ') running ' + $exe + ' did not exit within 10 s') }
      $exited.Restart()
    }
  }
  if ($null -ne $restoreBytes) {
    $err = $null
    for ($i = 0; $i -lt 200; $i++) { try { [IO.File]::WriteAllBytes($exe, $restoreBytes); $err = $null; break } catch { $err = $_.Exception; Start-Sleep -Milliseconds 50 } }
    if ($err) { throw ('Stop-Sleeper: could not restore ' + $exe + ' within 10 s: ' + $err.Message) }
  }
  if (-not [IO.File]::Exists($exe)) { return }   # setup moved it away (e.g. the 2.x panel during a migration)
  $quiet = [Diagnostics.Stopwatch]::StartNew(); $last = ''
  while ($exited.ElapsedMilliseconds -lt 5000 -or $quiet.ElapsedMilliseconds -lt 2000) {
    if ($exited.ElapsedMilliseconds -gt 30000) { throw ('Stop-Sleeper: ' + $exe + ' was still opened by another program 30 s after the fake program ended (last error: ' + $last + ')') }
    try { $fs = [IO.File]::Open($exe, 'Open', 'Read', 'None'); $fs.Dispose() } catch { $last = $_.Exception.Message; $quiet.Restart() }
    Start-Sleep -Milliseconds 25
  }
}
function New-Lnk([string]$path, [string]$target, [string]$arguments, [string]$workDir) {
  $sh = New-Object -ComObject WScript.Shell
  # Saved under an ASCII name, then copied: WScript.Shell writes the name in the system ANSI code page ("ş" -> "s" on an English Windows).
  $tmp = [IO.Path]::Combine([IO.Path]::GetDirectoryName($path), 'tmp-lnk.lnk')
  try { $l = $sh.CreateShortcut($tmp); $l.TargetPath = $target; $l.Arguments = $arguments; if ($workDir) { $l.WorkingDirectory = $workDir }; $l.Save(); [IO.File]::Copy($tmp, $path, $true) }
  finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) }; [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
}
# Read by the Unicode name (Shell.Application); a missing file gives empty values.
function Read-Lnk([string]$path) {
  $app = New-Object -ComObject Shell.Application
  try {
    $item = $null; if ([IO.File]::Exists($path)) { $item = $app.NameSpace([IO.Path]::GetDirectoryName($path)).ParseName([IO.Path]::GetFileName($path)) }
    if (-not $item) { return [pscustomobject]@{ Target = ''; Arg = ''; Dir = '' } }
    $k = $item.GetLink
    return [pscustomobject]@{ Target = [string]$k.Path; Arg = [string]$k.Arguments; Dir = [string]$k.WorkingDirectory }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($app) }
}
Add-Type -AssemblyName System.Web.Extensions
$Ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
function Read-Json([string]$p) { $Ser.DeserializeObject([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)) }
# Canonical text of a parsed JSON value (keys sorted ordinally, numbers as invariant strings).
function Canon($v) {
  if ($null -eq $v) { return 'null' }
  if ($v -is [System.Collections.IDictionary]) {
    $keys = @($v.Keys | ForEach-Object { [string]$_ }); [Array]::Sort($keys, [StringComparer]::Ordinal)
    return '{' + ((@($keys | ForEach-Object { '"' + $_ + '":' + (Canon $v[$_]) })) -join ',') + '}'
  }
  if ($v -is [string]) { return '"' + $v + '"' }
  if ($v -is [bool]) { if ($v) { return 'true' } else { return 'false' } }
  if ($v -is [System.Collections.IEnumerable]) { return '[' + ((@($v | ForEach-Object { Canon $_ })) -join ',') + ']' }
  return ([IConvertible]$v).ToString([Globalization.CultureInfo]::InvariantCulture)
}

# ------------------------------------------------------------------ fake 2.x installations
$Pin = 'pbkdf2$120000$c2FsdHNhbHQrLz0=$aGFzaGhhc2grLz09'
$Toml = 'secret_key = "' + ('ab12' * 16) + '"' + "`n" + '# playit agent secret (fake)' + "`n"
# A fake 2.x installation in $W\<name> with %LOCALAPPDATA% $W\<name>-lad, desktop and Startup folders next to it.
function New-V2([string]$name, [bool]$phone = $true, [string]$language = 'tr', [bool]$shortcuts = $true, [bool]$lad = $true) {
  $root = [IO.Path]::Combine($W, $name)
  if (-not (Test-ScratchPath $root)) { throw 'SAFETY: fixture' }
  $inst = [pscustomobject]@{ Root = $root; Lad = ($root + '-lad'); Desktop = ($root + '-desktop'); Startup = ($root + '-startup'); Name = $name }
  foreach ($d in @($inst.Root, $inst.Lad, $inst.Desktop, $inst.Startup)) { [void][IO.Directory]::CreateDirectory($d) }
  # 2.1 app code (as installed by the 2.1 setup) + its runtime folders
  $y = [IO.Path]::Combine($root, '_yonetim')
  foreach ($f in [IO.Directory]::GetFiles($V21, '*', [IO.SearchOption]::AllDirectories)) {
    $to = $y + $f.Substring($V21.Length); [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to)); [IO.File]::Copy($f, $to)
  }
  Write-Text ([IO.Path]::Combine($y, 'SunucuPaneli.exe')) 'MZ fake 2.x panel'
  Write-Random ([IO.Path]::Combine($y, 'playit\playitd.exe')) 20000
  Write-Random ([IO.Path]::Combine($y, 'guncelleme\kurulum-oncesi_20261101-120000\bedrock_server.exe')) 3000
  Write-Text ([IO.Path]::Combine($y, 'guncelleme\eski-1.20.0.1\release-notes.txt')) 'eski sürüm notları'
  Write-Text ([IO.Path]::Combine($y, 'guncelleme\eski-1.20.0.1\behavior_packs\vanilla\manifest.json')) '{"eski":true}'
  Write-Text ([IO.Path]::Combine($y, 'guncelleme\yeni-1.21.0.1\artik.txt')) 'yarım kalan açma'
  Write-Text ([IO.Path]::Combine($y, 'geri-yukleme\onceki-Bedrock level-2026-11-20_10-00-00\level.dat')) 'önceki dünya'
  Write-Text ([IO.Path]::Combine($y, 'geri-yukleme\kurtarilan-Bedrock level-2026-11-21_10-00-00\level.dat')) 'kurtarılan dünya'
  Write-Text ([IO.Path]::Combine($y, 'geri-yukleme\0f8fad5b-d9cb-469f-a165-70867728950e\KORUNUYOR.txt')) 'korunuyor'
  Write-Text ([IO.Path]::Combine($y, 'geri-yukleme\0f8fad5b-d9cb-469f-a165-70867728950e\worlds\Bedrock level\level.dat')) 'geçici kopya'
  Write-Text ([IO.Path]::Combine($y, 'geri-yukleme\7c9e6679-7425-40de-944b-e07fc1f90ae7\level.dat')) 'işaretsiz geçici klasör'
  # Bedrock Dedicated Server at the root (the probe stands in for bedrock_server.exe: it has a FileVersion)
  [IO.File]::Copy($Sleeper, [IO.Path]::Combine($root, 'bedrock_server.exe'))
  Write-Text ([IO.Path]::Combine($root, 'bedrock_server_how_to.html')) '<html>how to</html>'
  Write-Text ([IO.Path]::Combine($root, 'release-notes.txt')) 'notes'
  Write-Text ([IO.Path]::Combine($root, 'server.properties')) ("server-name=Benim Sunucum`r`nlevel-name=Bedrock level`r`nonline-mode=true`r`n")
  Write-Text ([IO.Path]::Combine($root, 'allowlist.json')) '[{"name":"Ayşe","xuid":"2535400000000001"}]'
  Write-Text ([IO.Path]::Combine($root, 'permissions.json')) '[{"permission":"operator","xuid":"2535400000000001"}]'
  Write-Text ([IO.Path]::Combine($root, 'profanity_filter.wlist')) 'x'
  Write-Text ([IO.Path]::Combine($root, 'packetlimitconfig.json')) '{}'
  Write-Text ([IO.Path]::Combine($root, 'Dedicated_Server.txt')) 'bds extra txt'
  Write-Random ([IO.Path]::Combine($root, 'worlds\Bedrock level\db\000005.ldb')) 300000
  Write-Text ([IO.Path]::Combine($root, 'worlds\Bedrock level\db\CURRENT')) 'MANIFEST-000004'
  Write-Random ([IO.Path]::Combine($root, 'worlds\Bedrock level\level.dat')) 3000
  Write-Text ([IO.Path]::Combine($root, 'worlds\Bedrock level\levelname.txt')) 'Bedrock level'
  Write-Random ([IO.Path]::Combine($root, 'worlds\İkinci Dünya [eski]\level.dat')) 2000
  Write-Text ([IO.Path]::Combine($root, 'behavior_packs\vanilla\manifest.json')) '{}'
  Write-Text ([IO.Path]::Combine($root, 'resource_packs\vanilla\manifest.json')) '{}'
  Write-Text ([IO.Path]::Combine($root, 'config\default\permissions.json')) '{"permissions":[]}'
  Write-Text ([IO.Path]::Combine($root, 'definitions\attachables\x.json')) '{}'
  # the user's own things at the root
  Write-Text ([IO.Path]::Combine($root, 'notlarim.docx')) 'kullanıcı dosyası'
  Write-Text ([IO.Path]::Combine($root, 'benim klasörüm\a.txt')) 'kullanıcı klasörü'
  Write-Text ([IO.Path]::Combine($root, 'README.md')) '# readme'
  # runtime data written by the 2.1 code
  $o = @(& $PsExe0 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $Builder -Root $root -Phone ([int]$phone) -Pin $Pin -Language $language 2>&1)
  if ($LASTEXITCODE -ne 0 -or -not (($o -join ' ') -like 'OK *')) { throw ('make-v2.ps1 failed: ' + ($o -join ' | ')) }
  # %LOCALAPPDATA%\MCSunucuPaneli (online play)
  if ($lad) {
    $pl = [IO.Path]::Combine($inst.Lad, 'MCSunucuPaneli\playit')
    Write-Text ([IO.Path]::Combine($pl, 'playit.toml')) $Toml
    Write-Text ([IO.Path]::Combine($pl, 'internet.json')) '{"AgentId":"agent-1","TunelId":"tun-1","SonAdres":"ornek.joinmc.link:12345","SonAdresZamani":"2026-12-01T10:00:00","Reddedildi":false,"RedMesaji":null,"SonDeneme":"2026-12-01T09:00:00","WebSitesiGerekli":false,"Bilinmeyen":"kalsın"}'
    Write-Text ([IO.Path]::Combine($pl, 'kurulum.json')) '{"Islem":"bagla","Pid":123,"Asama":"tamam","Adim":"Bağlandı","Baglanti":"https://playit.gg/claim/abc","Mesaj":"Hazır.","Zaman":"2026-12-01T10:00:00"}'
    Write-Text ([IO.Path]::Combine($pl, 'iptal')) ''
    Write-Text ([IO.Path]::Combine($pl, 'loglar\playitd.log')) 'playitd log'
    Write-Text ([IO.Path]::Combine($pl, 'loglar\internet.log')) 'internet log'
  }
  if ($shortcuts) {
    New-Lnk ([IO.Path]::Combine($inst.Desktop, 'Sunucu Paneli.lnk')) ([IO.Path]::Combine($y, 'SunucuPaneli.exe')) '' $y
    New-Lnk ([IO.Path]::Combine($inst.Desktop, 'Sunucuyu Başlat.lnk')) $PsExe ('-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($y, 'baslat.ps1') + '"') $y
    New-Lnk ([IO.Path]::Combine($inst.Desktop, 'Sunucuyu Kapat.lnk')) $PsExe ('-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($y, 'kapat.ps1') + '"') $y
    New-Lnk ([IO.Path]::Combine($inst.Desktop, 'Başka program.lnk')) ([IO.Path]::Combine($env:SystemRoot, 'notepad.exe')) '' ''
    New-Lnk ([IO.Path]::Combine($inst.Startup, 'Sunucu Paneli (telefon).lnk')) ([IO.Path]::Combine($y, 'SunucuPaneli.exe')) '--tarayici-yok' $y
  }
  return $inst
}
function Use-Inst($inst) {
  $script:tRoot = $inst.Root; $script:tDesktop = $inst.Desktop; $script:tStartup = $inst.Startup
  $script:MigrationLocalAppData = $inst.Lad; Assert-ScratchLad
}
function Reset-Run([bool]$silent = $false, [string]$lang = 'tr') {
  $script:replies.Clear(); $script:promptList.Clear(); $script:warnings.Clear(); $script:uacCalls.Clear(); $script:panelStarts.Clear()
  $script:Silent = $silent; $script:AcceptEula = $false; $script:SkipServerDownload = $true; $script:SkipFirewall = $false; $script:SkipShortcuts = $false
  $script:SetupLanguage = $lang; $script:LanguageChosen = $true; $script:uacAccepted = $true; $script:fwDone = @{}; $script:admin = $false
  $script:MigrationStepHook = $null; $script:fakeMutexes.Clear(); $script:updateCopy = $null
}
# The 2.x firewall rules of an installation (2.x group, 2.x program paths) plus rules that must never be touched.
function Add-LegacyRules($inst) {
  $script:fwRules.Clear()
  # early 2.x installers: the server rules have no group
  foreach ($n in 'Minecraft Bedrock Sunucusu (genel aglarda engelli)', 'Minecraft Bedrock Sunucusu (UDP 19132-19133, 7551)', 'Minecraft Bedrock Sunucusu (TCP 19132)') {
    $script:fwRules.Add([pscustomobject]@{ Group = ''; Program = [IO.Path]::Combine($inst.Root, 'bedrock_server.exe'); Name = $n })
  }
  foreach ($n in 'Sunucu Paneli (telefondan erişim, TCP 19150)', 'Sunucu Paneli (genel ağlarda engelli)') {
    $script:fwRules.Add([pscustomobject]@{ Group = $MigrationLegacyFirewallGroup; Program = [IO.Path]::Combine($inst.Root, '_yonetim\SunucuPaneli.exe'); Name = $n })
  }
  $script:fwRules.Add([pscustomobject]@{ Group = $MigrationLegacyFirewallGroup; Program = ($inst.Root + '2\bedrock_server.exe'); Name = 'other install (same prefix)' })
  $script:fwRules.Add([pscustomobject]@{ Group = $MigrationLegacyFirewallGroup; Program = 'D:\baska\bedrock_server.exe'; Name = 'other install' })
  $script:fwRules.Add([pscustomobject]@{ Group = 'Başka grup'; Program = [IO.Path]::Combine($inst.Root, 'bedrock_server.exe'); Name = 'user rule (old path)' })
  # rules of other programs / paths: never touched, whatever their group
  $script:fwRules.Add([pscustomobject]@{ Group = ''; Program = 'D:\baska\bedrock_server.exe'; Name = 'ungrouped other install' })
  $script:fwRules.Add([pscustomobject]@{ Group = ''; Program = ($inst.Root + '2\bedrock_server.exe'); Name = 'ungrouped same prefix' })
  $script:fwRules.Add([pscustomobject]@{ Group = ''; Program = [IO.Path]::Combine($inst.Root, '_yonetim\baska.exe'); Name = 'ungrouped other program' })
  $script:fwRules.Add([pscustomobject]@{ Group = 'Başka grup'; Program = [IO.Path]::Combine($inst.Root, 'bedrock\bedrock_server.exe'); Name = 'user rule (new path)' })
}

# Where every 2.x file must be after the migration (independent of migrate.ps1's code). $rel: path under the root.
$ConvertedJson = @('yonetim-ayarlari.json', 'durum.json', 'son-kapanis.json', 'oyuncular.json', 'konumlar.json', 'dunya-ayarlari.json', 'surumler.json', 'guncelleme.json', 'oturumlar.json')
$BdsTop = @('bedrock_server.exe', 'bedrock_server_how_to.html', 'release-notes.txt', 'server.properties', 'allowlist.json', 'permissions.json',
            'profanity_filter.wlist', 'packetlimitconfig.json', 'Dedicated_Server.txt', 'worlds', 'behavior_packs', 'resource_packs', 'config', 'definitions')
function Map-Root([string]$rel) {
  $parts = $rel.Split('\')
  if ($parts[0] -ceq '_yonetim') {
    $rest = $rel.Substring(9)
    $p = $rest.Split('\')
    if ($p[0] -ceq 'loglar' -and $p.Count -eq 2) {
      $n = $p[1]
      foreach ($x in @(@('sunucu_', 'server_'), @('guncelleme_', 'update_'), @('geri-yukleme_', 'restore_'))) { if ($n.StartsWith($x[0]) -and $n.EndsWith('.log')) { $n = $x[1] + $n.Substring($x[0].Length) } }
      return ('app\logs\' + $n)
    }
    if ($p[0] -ceq 'playit') { return ('app\' + $rest) }
    if ($p.Count -eq 1 -and $ConvertedJson -ccontains $p[0]) { return ('app\migration\v2-data\' + $p[0]) }
    if ($rest -ceq 'host-hata.txt') { return 'app\host-error.txt' }
    if ($rest -ceq 'panel-hata.log') { return 'app\panel-error.log' }
    if ($p[0] -ceq 'guncelleme' -and $p.Count -gt 2) {
      if ($p[1].StartsWith('kurulum-oncesi_')) { return ('app\update\pre-setup_' + $p[1].Substring(15) + '\' + (($p | Select-Object -Skip 2) -join '\')) }
      if ($p[1].StartsWith('eski-')) { return ('app\update\old-' + $p[1].Substring(5) + '\' + (($p | Select-Object -Skip 2) -join '\')) }
    }
    if ($p[0] -ceq 'geri-yukleme' -and $p.Count -gt 2) {
      $tail = (($p | Select-Object -Skip 2) -join '\')
      if ($p[1].StartsWith('onceki-')) { return ('app\restore\previous-' + $p[1].Substring(7) + '\' + $tail) }
      if ($p[1].StartsWith('kurtarilan-')) { return ('app\restore\recovered-' + $p[1].Substring(11) + '\' + $tail) }
      if ($p[1] -ceq '0f8fad5b-d9cb-469f-a165-70867728950e') { if ($tail -ceq 'KORUNUYOR.txt') { $tail = 'KEEP.txt' }; return ('app\restore\' + $p[1] + '\' + $tail) }
    }
    return ('app\migration\v2-app\' + $rest)
  }
  if ($parts[0] -ceq 'yedekler') {
    $n = $rel.Substring(9)
    if ($n.StartsWith('yedek_')) { $n = 'backup_' + $n.Substring(6) }
    return ('bedrock\backups\' + $n)
  }
  if ($BdsTop -ccontains $parts[0]) { return ('bedrock\' + $rel) }
  return $rel
}
function Map-Lad([string]$rel) {
  $p = $rel.Split('\')
  if ($p[0] -cne 'MCSunucuPaneli') { return $rel }
  $rest = $rel.Substring(15)
  if ($rest -ceq 'playit\internet.json') { return 'MinecraftServerPanel\migration-v2\internet.json' }
  if ($rest -ceq 'playit\kurulum.json') { return 'MinecraftServerPanel\migration-v2\kurulum.json' }
  if ($rest -ceq 'playit\iptal') { return 'MinecraftServerPanel\playit\cancel' }
  if ($rest.StartsWith('playit\loglar\')) { return ('MinecraftServerPanel\playit\logs\' + $rest.Substring(14)) }
  return ('MinecraftServerPanel\' + $rest)
}
$NewRootFiles = @('app\management-settings.json', 'app\status.json', 'app\last-shutdown.json', 'app\players.json', 'app\positions.json',
                  'app\world-settings.json', 'app\versions.json', 'app\update.json', 'app\migration\journal.json')
$NewLadFiles = @('MinecraftServerPanel\playit\internet.json', 'MinecraftServerPanel\playit\setup.json')
# Every file of the 2.x state is at its mapped place with the same bytes; nothing else exists (apart from $NewRootFiles,
# $NewLadFiles and, if given, files matching $extra). Returns '' or the differences.
function Test-Mapped($before, $after, [string]$extra) {
  $d = New-Object System.Collections.Generic.List[string]
  $exp = @{}
  foreach ($k in $before.Root.Keys) { if ($before.Root[$k] -ne 'DIR') { $m = Map-Root $k; $exp[$m] = $true; if (-not $after.Root.ContainsKey($m)) { $d.Add('missing ' + $m) } elseif ($after.Root[$m] -cne $before.Root[$k]) { $d.Add('changed ' + $m) } } }
  foreach ($k in $before.Lad.Keys) { if ($before.Lad[$k] -ne 'DIR') { $m = Map-Lad $k; $exp['LAD:' + $m] = $true; if (-not $after.Lad.ContainsKey($m)) { $d.Add('missing LAD ' + $m) } elseif ($after.Lad[$m] -cne $before.Lad[$k]) { $d.Add('changed LAD ' + $m) } } }
  foreach ($n in $NewRootFiles) { $exp[$n] = $true; if (-not $after.Root.ContainsKey($n)) { $d.Add('not written ' + $n) } }
  if ($before.Lad.Count -gt 0) { foreach ($n in $NewLadFiles) { $exp['LAD:' + $n] = $true; if (-not $after.Lad.ContainsKey($n)) { $d.Add('not written LAD ' + $n) } } }
  foreach ($k in $after.Root.Keys) { if ($after.Root[$k] -ne 'DIR' -and -not $exp.ContainsKey($k) -and -not ($extra -and $k -match $extra)) { $d.Add('unexpected ' + $k) } }
  foreach ($k in $after.Lad.Keys) { if ($after.Lad[$k] -ne 'DIR' -and -not $exp.ContainsKey('LAD:' + $k)) { $d.Add('unexpected LAD ' + $k) } }
  return (@($d | Select-Object -First 10) -join '; ')
}
# 2.x keys that must not appear in any converted file (keys shared by both versions such as Pid, Log, Port, X are not listed).
$OldKeys = @('OtoKapanmaDakika', 'HosgeldinAcik', 'HosgeldinMetni', 'InternetAcik', 'TelefonErisimi', 'Dil', 'GucPlaniDegistir', 'PinOzet', 'SunucuPid', 'Durum',
             'Baslangic', 'Hazir', 'Surum', 'Dunya', 'Oyuncular', 'OyuncuDetay', 'BosBaslangic', 'OncekiPlan', 'OncekiKapakAC', 'KapakPlani', 'Adres', 'Mesaj',
             'WebSitesiBaglantisi', 'Ad', 'Giris', 'Zaman', 'CikisKodu', 'Zorla', 'Otomatik', 'Yedek', 'YedekMB', 'YedekSayisi', 'SilinenYedekler', 'Guc', 'Hatalar',
             'IlkGiris', 'SonGiris', 'SonCikis', 'ToplamDakika', 'OturumSayisi', 'Boyut', 'Yon', 'mod', 'zorluk', 'sonKontrol', 'kararli', 'onizleme', 'gecmis',
             'surum', 'tur', 'ilkGorulme', 'Asama', 'Yuzde', 'Eski', 'Yeni', 'Bitis', 'TunelId', 'SonAdres', 'SonAdresZamani', 'Reddedildi', 'RedMesaji',
             'SonDeneme', 'WebSitesiGerekli', 'Islem', 'Adim', 'Baglanti')
function Get-AllKeys($v) {
  if ($v -is [System.Collections.IDictionary]) { foreach ($k in $v.Keys) { [string]$k; Get-AllKeys $v[$k] } }
  elseif ($v -is [System.Collections.IEnumerable] -and $v -isnot [string]) { foreach ($x in $v) { Get-AllKeys $x } }
}
# Checks of the converted JSON files (expected values written by hand from the 2.x fixture). $prefix: test name prefix.
function Test-Converted($inst, [string]$prefix, [bool]$phone = $true, [string]$language = 'tr', [bool]$settingsOnly = $false) {
  $app = [IO.Path]::Combine($inst.Root, 'app')
  $ms = Read-Json ([IO.Path]::Combine($app, 'management-settings.json'))
  $msOld = Read-Json ([IO.Path]::Combine($app, 'migration\v2-data\yonetim-ayarlari.json'))
  Check ($ms['PinHash'] -is [string] -and [Convert]::ToBase64String($u8.GetBytes($ms['PinHash'])) -ceq [Convert]::ToBase64String($u8.GetBytes($Pin)) -and $msOld['PinOzet'] -ceq $Pin) ($prefix + ': PinHash is byte-identical to the 2.x PinOzet') ([string]$ms['PinHash'])
  $expMs = '{"AutoShutdownMinutes":90,"ChangePowerPlan":true,"GelecekAyar":5,"InternetEnabled":false,"Language":"' + $language + '","PhoneAccess":' + $(if ($phone) { 'true' } else { 'false' }) + ',"PinHash":"' + $Pin + '","WelcomeEnabled":true,"WelcomeText":"Hoş geldin {ad}! <b>\"Çok\" güzel</b> & ''tırnak'' {sayi}"}'
  $expMs = (Canon ($Ser.DeserializeObject($expMs)))
  Check ((Canon $ms) -ceq $expMs) ($prefix + ': management-settings.json = 2.x settings with 3.0 keys (values, unknown key and welcome text kept)') (Canon $ms)
  if ($settingsOnly) { return }
  $st = Read-Json ([IO.Path]::Combine($app, 'status.json'))
  Check ($st['PreviousPlan'] -ceq '381b4222-f694-41f0-9685-ff5bb260df2e' -and [int]$st['PreviousLidAc'] -eq 1 -and $st['LidPlan'] -ceq '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c' -and $st['Status'] -ceq 'off') ($prefix + ': status.json keeps the power crash-recovery fields (PreviousPlan, PreviousLidAc, LidPlan) and Status=off') (Canon $st)
  Check ($st['Log'] -ceq [IO.Path]::Combine($app, 'logs\server_2026-12-01_10-00-00.log') -and [IO.File]::Exists($st['Log'])) ($prefix + ': status.json Log points to the renamed log file') ([string]$st['Log'])
  Check ((Canon $st['Internet']) -ceq '{"Address":null,"Message":null,"Port":19132,"Status":"off","WebsiteLink":null}' -and (Canon $st['PlayerDetails']) -ceq '[{"Joined":"2026-12-01T10:05:00","Name":"Ayşe"},{"Joined":"2026-12-01T10:06:00","Name":"Can"}]' -and $st['World'] -ceq 'Bedrock level' -and [int]$st['AutoShutdownMinutes'] -eq 90) ($prefix + ': status.json Internet / PlayerDetails / World converted') (Canon $st)
  $ls = Read-Json ([IO.Path]::Combine($app, 'last-shutdown.json'))
  $bk = [string]$ls['Backup']
  Check ($bk.StartsWith([IO.Path]::Combine($inst.Root, 'bedrock\backups\backup_')) -and [IO.File]::Exists($bk) -and (Canon $ls['DeletedBackups']) -ceq '["backup_2025-01-01_00-00-00.zip","backup_2025-01-02_00-00-00.zip"]' -and [int]$ls['BackupCount'] -eq 2 -and $ls['Automatic'] -eq $true -and (Canon $ls['Power']) -ceq '["Güç planı geri yüklendi."]') ($prefix + ': last-shutdown.json Backup path / DeletedBackups names follow the renamed backups') (Canon $ls)
  Check ((Canon (Read-Json ([IO.Path]::Combine($app, 'players.json')))) -ceq '[{"FirstJoin":"2026-11-01T10:00:00","LastJoin":"2026-12-01T10:05:00","LastLeave":"2026-12-01T11:00:00","Name":"Ayşe","SessionCount":7,"TotalMinutes":320,"Xuid":"2535400000000001"},{"FirstJoin":"2026-11-02T10:00:00","LastJoin":"2026-12-01T10:06:00","LastLeave":null,"Name":"Can","SessionCount":1,"TotalMinutes":15,"Xuid":"2535400000000002"}]') ($prefix + ': players.json converted (all records)')
  Check ((Canon (Read-Json ([IO.Path]::Combine($app, 'positions.json')))) -ceq '{"Players":[{"Dimension":"overworld","Name":"Ayşe","X":1.5,"Y":64,"Yaw":90.25,"Z":-3}],"Time":"2026-12-01T10:30:00"}') ($prefix + ': positions.json converted')
  Check ((Canon (Read-Json ([IO.Path]::Combine($app, 'world-settings.json')))) -ceq '{"Bedrock level":{"difficulty":"easy","mode":"survival"},"İkinci Dünya":{"difficulty":"peaceful","mode":"creative"}}') ($prefix + ': world-settings.json converted (world names unchanged)')
  Check ((Canon (Read-Json ([IO.Path]::Combine($app, 'versions.json')))) -ceq '{"history":[{"firstSeen":"2026-11-01","type":"stable","version":"1.21.0.1"},{"firstSeen":"2026-11-15","type":"preview","version":"1.21.10.20"}],"lastCheck":"2026-12-01T09:00:00","preview":"1.21.10.20","stable":"1.21.0.1"}') ($prefix + ': versions.json converted (type values stable/preview)')
  Check ((Canon (Read-Json ([IO.Path]::Combine($app, 'update.json')))) -ceq '{"End":"2026-11-30T08:03:00","Message":"Sunucu güncellendi.","New":"1.21.0.1","Old":"1.20.0.1","Percent":100,"Pid":4242,"Stage":"Bitti","Start":"2026-11-30T08:00:00","Status":"done"}') ($prefix + ': update.json converted (Status done)')
  Check (-not [IO.File]::Exists([IO.Path]::Combine($app, 'sessions.json')) -and [IO.File]::Exists([IO.Path]::Combine($app, 'migration\v2-data\oturumlar.json'))) ($prefix + ': oturumlar.json not migrated (kept in v2-data), no sessions.json')
  $pl = [IO.Path]::Combine($inst.Lad, 'MinecraftServerPanel\playit')
  if ([IO.Directory]::Exists($pl)) {
    Check ((Canon (Read-Json ([IO.Path]::Combine($pl, 'internet.json')))) -ceq '{"AgentId":"agent-1","Bilinmeyen":"kalsın","LastAddress":"ornek.joinmc.link:12345","LastAddressTime":"2026-12-01T10:00:00","LastAttempt":"2026-12-01T09:00:00","Rejected":false,"RejectionMessage":null,"TunnelId":"tun-1","WebsiteRequired":false}') ($prefix + ': LOCALAPPDATA internet.json converted in place')
    Check ((Canon (Read-Json ([IO.Path]::Combine($pl, 'setup.json')))) -ceq '{"ClaimUrl":"https://playit.gg/claim/abc","Message":"Hazır.","Operation":"link","Pid":123,"Stage":"done","Step":"Bağlandı","Time":"2026-12-01T10:00:00"}' -and -not [IO.File]::Exists([IO.Path]::Combine($pl, 'kurulum.json'))) ($prefix + ': LOCALAPPDATA kurulum.json -> setup.json (Operation link, Stage done)')
    Check ([IO.File]::ReadAllText([IO.Path]::Combine($pl, 'playit.toml')) -ceq $Toml -and [IO.File]::Exists([IO.Path]::Combine($pl, 'cancel')) -and -not [IO.File]::Exists([IO.Path]::Combine($pl, 'iptal')) -and [IO.File]::Exists([IO.Path]::Combine($pl, 'logs\playitd.log')) -and -not [IO.Directory]::Exists([IO.Path]::Combine($pl, 'loglar'))) ($prefix + ': playit.toml byte-identical; iptal -> cancel, loglar -> logs')
    Check (-not [IO.Directory]::Exists([IO.Path]::Combine($inst.Lad, 'MCSunucuPaneli'))) ($prefix + ': %LOCALAPPDATA%\MCSunucuPaneli moved to MinecraftServerPanel')
  }
  $left = New-Object System.Collections.Generic.List[string]
  foreach ($f in @('management-settings.json', 'status.json', 'last-shutdown.json', 'players.json', 'positions.json', 'world-settings.json', 'versions.json', 'update.json')) {
    foreach ($k in @(Get-AllKeys (Read-Json ([IO.Path]::Combine($app, $f))))) { if ($OldKeys -ccontains $k -and -not ($f -eq 'world-settings.json' -and $k -ceq 'İkinci Dünya')) { $left.Add($f + ':' + $k) } }
  }
  if ([IO.Directory]::Exists($pl)) { foreach ($f in 'internet.json', 'setup.json') { foreach ($k in @(Get-AllKeys (Read-Json ([IO.Path]::Combine($pl, $f))))) { if ($OldKeys -ccontains $k) { $left.Add($f + ':' + $k) } } } }
  Check ($left.Count -eq 0) ($prefix + ': no 2.x key is left in any converted file') ($left -join ', ')
}

$script:failures = 0
try {
# ================================================================== A. normal migration (migrate.ps1 directly)
$a = New-V2 'a'
Use-Inst $a; Reset-Run
Check ((Get-MigrationState $a.Root) -eq 'needed' -and (Test-Installation $a.Root)) 'A state of a 2.x installation: needed; Test-Installation recognizes it'
$before = Get-State $a
$plan = New-MigrationPlan $a.Root
Check ($plan.Problems.Count -eq 0) 'A plan: no problems' ($plan.Problems -join ' | ')
Check (((@($plan.Left) | Sort-Object) -join ',') -ceq 'benim klasörüm,notlarim.docx') 'A plan: unknown root items are left in place and reported' (@($plan.Left) -join ',')
Check ($plan.PhoneAccess -eq $true -and @($plan.Notes | Where-Object { $_ -like 'Telefon oturumları taşınmadı*' }).Count -eq 1) 'A plan: 2.x phone access read; note about phone sessions' ($plan.Notes -join ' | ')
$planTr = $plan.SummaryTr -join "`n"
Check ($planTr -like '*Minecraft sunucusu, dünyalar ve sunucu ayarları (14 öğe)*' -and $planTr -like '*Yedekler (2 yedek; yedek_* adları backup_* olur)*' -and $planTr -like '*Eski uygulama dosyaları (2.x; silinmedi*' -and $planTr -like '*İnternet paylaşımı verileri (playit anahtarı dahil, değiştirilmeden)*' -and $planTr -like '*Yerinde bırakılanlar*') 'A plan summary (tr) lists server files, backups, old app, online play data and the items left in place' $planTr
$planEn = $plan.SummaryEn -join "`n"
Check ($plan.SummaryEn.Count -eq $plan.SummaryTr.Count -and $planEn -like '*Minecraft server, worlds and server settings (14 items)*' -and $planEn -like '*Backups (2 backups; yedek_* names become backup_*)*' -and $planEn.Replace('benim klasörüm', '') -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'A plan summary (en): same lines in English' ((@([regex]::Matches($planEn.Replace('benim klasörüm', ''), '.{0,20}[çğıöşüÇĞİÖŞÜ].{0,5}')) | ForEach-Object { $_.Value }) -join ' | ')
$moves = @($plan.Ops | Where-Object { $_['Op'] -eq 'move' })
Check (@($moves | Where-Object { -not [string]::Equals([IO.Path]::GetPathRoot([string]$_['From']), [IO.Path]::GetPathRoot([string]$_['To']), [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0 -and @($plan.Ops | Where-Object { @('mkdir', 'move', 'write') -notcontains $_['Op'] }).Count -eq 0) 'A plan: only mkdir / same-volume move / write steps (no copy, no delete)'
$r = Invoke-Migration $plan
$after = Get-State $a
$diff = Test-Mapped $before $after
Check (-not $diff) 'A every 2.x file is at its 3.0 place with identical bytes (worlds, backups, logs, playit, old app, LOCALAPPDATA); nothing else was added or lost' $diff
Check (-not $after.Root.ContainsKey('_yonetim\') -and -not $after.Root.ContainsKey('yedekler\') -and -not $after.Root.ContainsKey('bedrock_server.exe') -and -not $after.Root.ContainsKey('java\') -and $after.Root.ContainsKey('bedrock\worlds\İkinci Dünya [eski]\level.dat')) 'A no _yonetim, yedekler or root bedrock_server.exe left; java\ not created'
Check ($after.Root.ContainsKey('notlarim.docx') -and $after.Root.ContainsKey('benim klasörüm\a.txt') -and $after.Root.ContainsKey('README.md')) 'A user files at the root stay where they were'
Check (@($after.Root.Keys | Where-Object { $_ -like 'bedrock\backups\backup_*.zip' }).Count -eq 2 -and @($after.Root.Keys | Where-Object { $_ -like 'bedrock\backups\yedek_*' }).Count -eq 0 -and $after.Root.ContainsKey('bedrock\backups\backup_2026-01-01_00-00-00.zip.tmp')) 'A backups: yedek_*.zip -> backup_*.zip (unfinished .tmp renamed too, nothing deleted)'
Check ($after.Root.ContainsKey('app\migration\v2-app\ortak.ps1') -and $after.Root.ContainsKey('app\migration\v2-app\SunucuPaneli.exe') -and $after.Root.ContainsKey('app\migration\v2-app\kaynak\derle.ps1') -and $after.Root.ContainsKey('app\migration\v2-app\geri-yukleme\7c9e6679-7425-40de-944b-e07fc1f90ae7\level.dat')) 'A old 2.x app kept in app\migration\v2-app (scripts, exe, sources, unmarked temp folder)'
Check ($after.Root.ContainsKey('app\restore\0f8fad5b-d9cb-469f-a165-70867728950e\KEEP.txt') -and $after.Root.ContainsKey('app\update\pre-setup_20261101-120000\bedrock_server.exe') -and $after.Root.ContainsKey('app\update\old-1.20.0.1\release-notes.txt') -and $after.Root.ContainsKey('app\restore\previous-Bedrock level-2026-11-20_10-00-00\level.dat')) 'A update\ and restore\ folders renamed (pre-setup_, old-, previous-, recovered-, KORUNUYOR.txt -> KEEP.txt)'
Test-Converted $a 'A'
$jr = Read-Json ([IO.Path]::Combine($a.Root, 'app\migration\journal.json'))
Check ($jr['State'] -ceq 'done' -and @($jr['Ops'] | Where-Object { -not $_['Done'] }).Count -eq 0 -and @($jr['Ops'] | Where-Object { $_['Op'] -eq 'write' -and $null -ne $_['Content'] }).Count -eq 0) 'A journal: state done, every step done, converted contents (PIN hash) not kept in it'
Check (-not ([IO.File]::ReadAllText([IO.Path]::Combine($a.Root, 'app\migration\journal.json')).Contains('secret_key'))) 'A journal never contains the playit secret'
Check ((Get-MigrationState $a.Root) -eq 'done' -and $r.PhoneAccess -eq $true -and $r.Summary.Count -eq $plan.SummaryTr.Count) 'A state afterwards: done; result has the summary and the phone-access flag'
Check (-not (Test-LegacyLayout $a.Root)) 'A Test-LegacyLayout is false after the migration'
# idempotent: a second run finds nothing to do and changes nothing
$st2 = Get-State $a
$o = Invoke-Captured { Confirm-Migration $a.Root }
Check ($null -eq $o.Hata -and @($o.Returned | Where-Object { $null -ne $_ }).Count -eq 0 -and -not $o.Printed -and $script:promptList.Count -eq 0 -and -not (Compare-State $st2 (Get-State $a))) 'A already migrated: Confirm-Migration does nothing (no prompt, no change)' $o.Printed

# ================================================================== B. whole setup, Turkish, interactive, phone on, UAC accepted
$b = New-V2 'b'
Use-Inst $b; Reset-Run
Add-LegacyRules $b
$beforeB = Get-State $b
$descBefore = $beforeB.Desktop['Başka program.lnk']
$script:replies.Enqueue(''); $script:replies.Enqueue(''); $script:replies.Enqueue(''); $script:replies.Enqueue('h')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata) 'B Invoke-Setup on a 2.x installation completes' $(if ($o.Hata) { $o.Hata.Message } else { '' })
Check ($script:promptList.Count -eq 5 -and $script:promptList[0] -ceq '  Yeni klasör düzenine taşınsın mı? (E/h)' -and $script:promptList[1] -ceq '  Devam edilsin mi? (E/h)' -and $script:promptList[2] -like '*Enter*' -and $script:promptList[3] -ceq '  Panel şimdi açılsın mı? (E/h)' -and $script:promptList[4] -like '*Pencereyi kapatmak*') 'B asks "Yeni klasör düzenine taşınsın mı? (E/h)" before "Devam edilsin mi?"' ($script:promptList -join ' | ')
Check ($o.Printed -like '*Bu klasördeki kurulum 2.x sürümüne ait. 3.0 sürümünde klasör düzeni değişti*' -and $o.Printed -like '*güncelleme 2.x -> 3.0 (yeni klasör düzenine taşıma; dünyalar, yedekler ve ayarlar korunur)*' -and $o.Printed -like '*Klasör düzeni taşındı ve doğrulandı.*') 'B shows the plan, the operation line and "Klasör düzeni taşındı ve doğrulandı."'
Check ($o.Printed -like '*Yeni klasör düzenine taşınanlar (2.x -> 3.0):*' -and $o.Printed -like '*Eski uygulama dosyaları silinmedi (*app\migration\v2-app)*' -and $o.Printed -like '*güncelleme 2.x -> 3.0 (yeni klasör düzeni; dünyalar, yedekler ve ayarlar korundu)*') 'B final summary lists what was moved and where the old app is'
$afterB = Get-State $b
$diff = Test-Mapped $beforeB $afterB '^(?:Uninstall\.cmd$|app\\(?!migration\\|logs\\|playit\\|update\\|restore\\|management-settings|status|last-shutdown|players|positions|world-settings|versions|update\.json|host-error|panel-error))'
Check (-not $diff -and $afterB.Root.ContainsKey('Uninstall.cmd')) 'B every 2.x file kept at its 3.0 place (only the 3.0 app files and Uninstall.cmd were added)' $diff
Test-Converted $b 'B'
Check ([IO.File]::Exists([IO.Path]::Combine($b.Root, 'app\common.ps1')) -and [IO.File]::Exists([IO.Path]::Combine($b.Root, 'app\migrate.ps1')) -and [IO.File]::ReadAllText([IO.Path]::Combine($b.Root, 'app\ServerPanel.exe')) -ceq 'fake panel') 'B 3.0 app files copied and the panel built after the migration'
Check ($script:uacCalls.Count -eq 1 -and (@($script:uacCalls[0].Legacy) -join '|') -ceq ([IO.Path]::Combine($b.Root, '_yonetim\SunucuPaneli.exe') + '|' + [IO.Path]::Combine($b.Root, 'bedrock_server.exe')) -and (@($script:uacCalls[0].AnyGroup) -join '|') -ceq ([IO.Path]::Combine($b.Root, 'bedrock_server.exe') + '|' + [IO.Path]::Combine($b.Root, '_yonetim\SunucuPaneli.exe')) -and (@($script:uacCalls[0].Targets) -join '|') -ceq ([IO.Path]::Combine($b.Root, 'bedrock\bedrock_server.exe') + '|' + [IO.Path]::Combine($b.Root, 'app\ServerPanel.exe'))) 'B firewall: ONE elevation deletes this install''s 2.x rules and adds the 3.0 server + panel rules' (($script:uacCalls | ForEach-Object { ($_.Legacy -join '+') + ' / ' + ($_.Targets -join '+') }) -join ' || ')
$legacyLeftB = @($script:fwRules | Where-Object { $_.Group -cne $FirewallGroup } | ForEach-Object { $_.Name })
Check (($legacyLeftB -join '|') -ceq 'other install (same prefix)|other install|ungrouped other install|ungrouped same prefix|ungrouped other program|user rule (new path)') 'B firewall: rules of other installs, other programs and other paths are kept (2.x group, no group, other group)' ($legacyLeftB -join '|')
Check (@($script:fwRules | Where-Object { [string]::Equals($_.Program, [IO.Path]::Combine($b.Root, 'bedrock_server.exe'), [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) 'B firewall: the ungrouped early-2.x server rules (and a rule in another group) for <root>\bedrock_server.exe were found and deleted' ''
Check ($o.Printed -like '*bu kurulumun 2.x programları için kalan eski kuralları silmek (SunucuPaneli.exe, bedrock_server.exe; "Minecraft Sunucu Paneli" grubunda ya da grupsuz)*' -and $o.Printed -like '*eski program yolları: SunucuPaneli.exe, bedrock_server.exe*' -and $o.Printed -like '*2.x sürümünden kalan eski kurallar silindi.*' -and @($script:warnings | Where-Object { $_ -like '*yerel ağdaki (LAN) oyuncular*' }).Count -eq 0) 'B the UAC explanation names the 2.x rules that are deleted; deletion verified; no LAN warning' ($script:warnings -join ' | ')
$lnk = Read-Lnk ([IO.Path]::Combine($b.Desktop, 'Sunucu Paneli.lnk'))
$lnkS = Read-Lnk ([IO.Path]::Combine($b.Desktop, 'Sunucuyu Başlat.lnk'))
$lnkK = Read-Lnk ([IO.Path]::Combine($b.Desktop, 'Sunucuyu Kapat.lnk'))
Check ($lnk.Target -eq [IO.Path]::Combine($b.Root, 'app\ServerPanel.exe') -and $lnkS.Arg -like ('*-File "' + [IO.Path]::Combine($b.Root, 'app\start.ps1') + '"') -and $lnkK.Arg -like ('*-File "' + [IO.Path]::Combine($b.Root, 'app\stop.ps1') + '"')) 'B desktop shortcuts that pointed to _yonetim now point to app\ServerPanel.exe, start.ps1, stop.ps1' ($lnk.Target + ' / ' + $lnkS.Arg + ' / ' + $lnkK.Arg)
Check (@($afterB.Desktop.Keys).Count -eq 4 -and $afterB.Desktop['Başka program.lnk'] -ceq $descBefore) 'B no duplicate shortcuts; an unrelated shortcut is untouched' ((@($afterB.Desktop.Keys)) -join ', ')
$st = Read-Lnk ([IO.Path]::Combine($b.Startup, 'Minecraft Server Panel (phone).lnk'))
Check ($st.Target -eq [IO.Path]::Combine($b.Root, 'app\ServerPanel.exe') -and $st.Arg -ceq '--no-browser' -and -not [IO.File]::Exists([IO.Path]::Combine($b.Startup, 'Sunucu Paneli (telefon).lnk')) -and $o.Printed -like '*Windows açılış kısayolu yenisiyle değiştirildi: Minecraft Server Panel (phone).lnk*') 'B Startup shortcut replaced (phone access on): ServerPanel.exe --no-browser' ($st.Target + ' ' + $st.Arg)
Check ($script:panelStarts.Count -eq 1 -and $script:panelStarts[0] -ceq ([IO.Path]::Combine($b.Root, 'app\ServerPanel.exe') + '|--no-browser')) 'B phone access on, "h" to opening the panel: started in the background' ($script:panelStarts -join ' | ')
# second setup run: no migration again, data unchanged
$stB = Get-State $b
Reset-Run; $script:fwDone[[IO.Path]::Combine($b.Root, 'bedrock\bedrock_server.exe')] = $true; $script:fwDone[[IO.Path]::Combine($b.Root, 'app\ServerPanel.exe')] = $true
$script:replies.Enqueue(''); $script:replies.Enqueue('h')
$o = Invoke-Captured { Invoke-Setup }
$stB2 = Get-State $b
$dd = New-Object System.Collections.Generic.List[string]
foreach ($k in $stB.Root.Keys) { if ($k -notlike 'app\*' -or $k -like 'app\migration\*' -or $k -like 'app\*.json') { if (-not $stB2.Root.ContainsKey($k) -or ($stB2.Root[$k] -cne $stB.Root[$k] -and $k -notlike 'app\logs\*')) { $dd.Add($k) } } }
Check ($null -eq $o.Hata -and $o.Printed -notlike '*2.x*' -and $script:promptList[0] -ceq '  Devam edilsin mi? (E/h)' -and $dd.Count -eq 0 -and -not (Compare-Tree $stB.Lad $stB2.Lad)) 'B setup again on the migrated install: normal update, no migration text, worlds / backups / data / journal unchanged' ((@($dd) -join ', ') + ' ' + $(if ($o.Hata) { $o.Hata.Message }))

# ================================================================== C. UAC declined
$c = New-V2 'c'
Use-Inst $c; Reset-Run
Add-LegacyRules $c
$script:uacAccepted = $false
$script:replies.Enqueue(''); $script:replies.Enqueue(''); $script:replies.Enqueue(''); $script:replies.Enqueue('h')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $o.Printed -like '*Klasör düzeni taşındı ve doğrulandı.*') 'C UAC declined: the migration still finishes' $(if ($o.Hata) { $o.Hata.Message })
$ms = Read-Json ([IO.Path]::Combine($c.Root, 'app\management-settings.json'))
Check ($ms['PhoneAccess'] -eq $false -and $ms['PinHash'] -ceq $Pin -and $ms['Language'] -ceq 'tr' -and $ms['ChangePowerPlan'] -eq $true) 'C phone access turned off; PIN hash, language and power setting kept' (Canon $ms)
Check (@($script:warnings | Where-Object { $_ -like 'Yönetici izni verilmediği için telefondan erişim kapatıldı*PIN aynı kalır.' }).Count -eq 1 -and @($script:warnings | Where-Object { $_ -like 'Yönetici izni verilmedi; güvenlik duvarı ayarlanmadı*' }).Count -eq 1) 'C warnings: firewall not set up, phone access turned off (with the reason)' ($script:warnings -join ' | ')
Check ($script:fwRules.Count -eq 12 -and $o.Printed -match 'Güvenlik duvarı +: \n?yapılmadı') 'C nothing changed in the firewall; summary says "yapılmadı"' ([string]$script:fwRules.Count)
Check (@($script:warnings | Where-Object { $_ -ceq 'Güvenlik duvarında sunucu için izin kuralı yok: yerel ağdaki (LAN) oyuncular, kurulum güvenlik duvarı adımıyla yeniden çalıştırılana (ve Windows izin penceresinde "Evet" denene) kadar sunucuya bağlanamaz.' }).Count -eq 1) 'C UAC declined: clear warning that LAN players cannot connect until setup is run again with the firewall step' ($script:warnings -join ' | ')
Check (-not [IO.File]::Exists([IO.Path]::Combine($c.Startup, 'Minecraft Server Panel (phone).lnk')) -and -not [IO.File]::Exists([IO.Path]::Combine($c.Startup, 'Sunucu Paneli (telefon).lnk')) -and $script:panelStarts.Count -eq 0) 'C old Startup shortcut removed, no new one (phone access off); panel not started in the background'
Test-Converted $c 'C' $false 'tr' $true
# -SkipFirewall on the migrated install: the same LAN warning (English), unless suitable rules already exist (read-only check)
Reset-Run $false 'en'; $script:SkipFirewall = $true
$script:replies.Enqueue(''); $script:replies.Enqueue('n'); $script:replies.Enqueue('')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $script:uacCalls.Count -eq 0 -and @($script:warnings | Where-Object { $_ -ceq 'There is no firewall allow rule for the server: players on the local network (LAN) cannot connect until setup is run again with the firewall step (and "Yes" is clicked in the Windows permission prompt).' }).Count -eq 1) 'C -SkipFirewall: no prompt; clear English warning that LAN players cannot connect until setup is run again with the firewall step' (($script:warnings -join ' | ') + $(if ($o.Hata) { ' ' + $o.Hata.Message }))
Reset-Run; $script:SkipFirewall = $true; $script:fwDone[[IO.Path]::Combine($c.Root, 'bedrock\bedrock_server.exe')] = $true
$script:replies.Enqueue(''); $script:replies.Enqueue('h'); $script:replies.Enqueue('')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and @($script:warnings | Where-Object { $_ -like '*yerel ağdaki (LAN) oyuncular*' }).Count -eq 0) 'C -SkipFirewall with the 3.0 server rules already in place: no LAN warning' (($script:warnings -join ' | ') + $(if ($o.Hata) { ' ' + $o.Hata.Message }))

# ================================================================== D. -Silent, English
$d = New-V2 'd' $true 'en'
Use-Inst $d; Reset-Run $true 'en'
Add-LegacyRules $d
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $script:promptList.Count -eq 0) 'D -Silent: migration without any prompt' (($script:promptList -join ' | ') + $(if ($o.Hata) { $o.Hata.Message }))
Check ($o.Printed -like '*The installation in this folder is version 2.x. Version 3.0 uses a new folder layout*' -and $o.Printed -like '*Moving the installation to the new folder layout (2.x -> 3.0)...*' -and $o.Printed -like '*The folder layout was moved and verified.*' -and $o.Printed -like '*Moved to the new folder layout (2.x -> 3.0):*' -and $o.Printed -like '*Minecraft server, worlds and server settings (14 items)*' -and $o.Printed -like '*The old app files were not deleted (*') 'D English texts (plan, progress, summary)'
$trWords = @('taşın', 'klasör', 'Yedekler', 'Kayıtlar', 'silinmedi', 'İnternet paylaşımı', 'Eski uygulama', 'Yerinde bırakılan', 'Telefon oturumları')
$printedD = $o.Printed.Replace('benim klasörüm', '')
Check (@($trWords | Where-Object { $printedD.Contains($_) }).Count -eq 0) 'D no Turkish migration text in the English run' (@($trWords | Where-Object { $printedD.Contains($_) }) -join ', ')
Test-Converted $d 'D' $true 'en'
Check ($script:panelStarts.Count -eq 1 -and $script:panelStarts[0] -like '*|--no-browser') 'D -Silent with phone access: panel started in the background'

# ================================================================== E. refusals: running 2.x processes, declined, pre-flight problems (nothing changed)
$e0 = New-V2 'e'
Use-Inst $e0
$pristineE = Get-State $e0
function Test-Refusal([string]$itemName, [scriptblock]$prepare, [scriptblock]$cleanup, [string]$expect, [bool]$cancel = $false) {
  Reset-Run
  $script:fwRules.Clear()
  $x = $null
  try { $x = & $prepare; $o = Invoke-Captured { Invoke-Setup } } finally { if ($cleanup) { & $cleanup $x } }
  $typeOk = $o.Hata -is [System.ApplicationException]; if ($cancel) { $typeOk = $o.Hata -is [System.OperationCanceledException] }
  $diff = Compare-State $pristineE (Get-State $e0)
  Check ($typeOk -and $o.Hata.Message -like $expect -and -not $diff) ('E ' + $itemName + ': refused, nothing changed') ($(if ($o.Hata) { $o.Hata.GetType().Name + ': ' + $o.Hata.Message } else { 'no error' }) + ' ' + $diff)
}
# the root bedrock_server.exe of the fixture is the sleeper: run it in place
Test-Refusal 'running 2.x server (bedrock_server.exe process at the root)' { Start-Sleeper ([IO.Path]::Combine($e0.Root, 'bedrock_server.exe')) } { param($p) Stop-Sleeper $p } '*Minecraft sunucusu (2.x) çalışıyor. Önce masaüstündeki "Sunucuyu Kapat"*'
Test-Refusal 'running 2.x host (mutex Local\MCBedrockSunucuHost)' { [void]$script:fakeMutexes.Add('Local\MCBedrockSunucuHost' + $MigrationMutexSuffix) } $null '*Minecraft sunucusu ya da bakım işlemi (güncelleme, geri yükleme) şu anda çalışıyor*'
Test-Refusal 'running 2.x update (mutex)' { [void]$script:fakeMutexes.Add('Local\MCBedrockSunucuGuncelleme' + $MigrationMutexSuffix) } $null '*şu anda çalışıyor*'
Test-Refusal 'running 2.x restore (mutex)' { [void]$script:fakeMutexes.Add('Local\MCBedrockSunucuBakim' + $MigrationMutexSuffix) } $null '*şu anda çalışıyor*'
Test-Refusal 'running 2.x online-play task (mutex Local\MCBedrockSunucuInternet)' { [void]$script:fakeMutexes.Add('Local\MCBedrockSunucuInternet' + $MigrationMutexSuffix) } $null '*İnternet paylaşımı (playit) çalışıyor*'
$gj = [IO.Path]::Combine($e0.Root, '_yonetim\guncelleme.json')
$gjBytes = [IO.File]::ReadAllBytes($gj)
$gjTime = [IO.File]::GetLastWriteTimeUtc($gj)
Test-Refusal 'running 2.x update (guncelleme.json Durum=calisiyor with a live Pid)' { [IO.File]::WriteAllText($gj, ('{"Durum":"calisiyor","Pid":' + $PID + '}')) } { [IO.File]::WriteAllBytes($gj, $gjBytes); [IO.File]::SetLastWriteTimeUtc($gj, $gjTime) } '*Minecraft sunucusu (2.x) şu anda güncelleniyor*'
# playitd.exe must run from _yonetim\playit\playitd.exe itself: the fixture's exe is swapped for the sleeper, then restored
$pdx = [IO.Path]::Combine($e0.Root, '_yonetim\playit\playitd.exe')
$pdxBytes = [IO.File]::ReadAllBytes($pdx)
Test-Refusal 'running 2.x playitd.exe (_yonetim\playit\playitd.exe)' { Start-Sleeper $pdx } { param($p) Stop-Sleeper $p $pdxBytes } '*İnternet paylaşımı (playit) çalışıyor*'
Check (-not (Compare-State $pristineE (Get-State $e0))) 'E fixture restored after the process tests'
Test-Refusal 'declined at "Yeni klasör düzenine taşınsın mı?"' { $script:replies.Enqueue('h') } $null 'Taşıma yapılmadı; hiçbir değişiklik yapılmadı. Kurulum 2.x haliyle çalışmaya devam eder.' $true
Test-Refusal 'declined at "Devam edilsin mi?"' { $script:replies.Enqueue(''); $script:replies.Enqueue('h') } $null 'Kurulum yapılmadı; hiçbir değişiklik yapılmadı.' $true
$ro = [IO.Path]::Combine($e0.Root, 'worlds\Bedrock level\level.dat')
Test-Refusal 'read-only world file' { [IO.File]::SetAttributes($ro, 'ReadOnly') } { [IO.File]::SetAttributes($ro, 'Normal') } ('*Salt okunur dosyalar var (taşıma güvenle yapılamaz): ' + $ro + '*')
$pristineE = Get-State $e0
$lk = [IO.Path]::Combine($e0.Root, 'worlds\Bedrock level\db\000005.ldb')
Test-Refusal 'locked file (open by another program)' { [IO.File]::Open($lk, 'Open', 'Read', 'Read') } { param($fs) $fs.Dispose() } ('*Başka bir program tarafından kullanılan dosyalar var: ' + $lk + '*')
$lt = [IO.Path]::Combine($e0.Lad, 'MCSunucuPaneli\playit\loglar\playitd.log')
Test-Refusal 'locked file in %LOCALAPPDATA%' { [IO.File]::Open($lt, 'Open', 'Read', 'None') } { param($fs) $fs.Dispose() } '*Başka bir program tarafından kullanılan dosyalar var*playitd.log*'
$RealFree = ${function:Get-MigrationFreeSpace}
Test-Refusal 'not enough free space' { Set-Item -Path function:script:Get-MigrationFreeSpace -Value { param([string]$path) 1000 } } { Set-Item -Path function:script:Get-MigrationFreeSpace -Value $RealFree } '*Sürücüde yeterli boş alan yok*'
Test-Refusal 'path too long after the move' { $script:MigrationPathLimit = $e0.Root.Length + 40 } { $script:MigrationPathLimit = 259 } '*Taşındıktan sonra bazı dosya yolları çok uzun olur*'
Test-Refusal 'target already exists (bedrock\worlds)' { [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($e0.Root, 'bedrock\worlds')) } { [IO.Directory]::Delete([IO.Path]::Combine($e0.Root, 'bedrock'), $true) } '*Hedef zaten var, üzerine yazılmaz: *bedrock\worlds*'
$pristineE = Get-State $e0
Test-Refusal 'both _yonetim and a 3.0 app folder' { Write-Text ([IO.Path]::Combine($e0.Root, 'app\common.ps1')) '#' } { [IO.Directory]::Delete([IO.Path]::Combine($e0.Root, 'app'), $true) } '*Klasörde hem 2.x (*_yonetim) hem de 3.0 (*app) uygulama klasörü var*'
$pristineE = Get-State $e0
Test-Refusal 'cloud-only (OneDrive placeholder) file' { [IO.File]::SetAttributes($ro, ([IO.FileAttributes]::Offline -bor [IO.FileAttributes]::Archive)) } { [IO.File]::SetAttributes($ro, 'Archive') } '*Bazı dosyalar yalnızca bulutta (OneDrive)*'
$pristineE = Get-State $e0
Test-Refusal 'corrupt journal' { Write-Text ([IO.Path]::Combine($e0.Root, 'app\migration\journal.json')) '{bozuk' } { [IO.Directory]::Delete([IO.Path]::Combine($e0.Root, 'app'), $true) } '*Yarıda kalmış bir klasör taşımasının kaydı okunamadı*Hiçbir şey değiştirilmedi*'
Check (-not (Compare-State $pristineE (Get-State $e0)) -and (Get-MigrationState $e0.Root) -eq 'needed') 'E after all refusals the 2.x installation is exactly as before'
# A running 2.x panel is not a reason to refuse: setup closes it (it is stateless) and migrates.
$e2 = New-V2 'e2' $false 'tr' $false
Use-Inst $e2; Reset-Run $true
$pp = [IO.Path]::Combine($e2.Root, '_yonetim\SunucuPaneli.exe'); $ppBytes = [IO.File]::ReadAllBytes($pp)
$panelProc = Start-Sleeper $pp
$o = Invoke-Captured { Invoke-Setup }
Stop-Sleeper $panelProc
Check ($null -eq $o.Hata -and $panelProc.HasExited -and $o.Printed -like '*Açık olan 2.x paneli kapatıldı (sunucuyu etkilemez).*' -and [IO.File]::Exists([IO.Path]::Combine($e2.Root, 'app\migration\v2-app\SunucuPaneli.exe'))) 'E running 2.x panel: closed by setup, migration done' $(if ($o.Hata) { $o.Hata.Message })

# ================================================================== G. failure at every step -> rollback to the exact 2.x state
$g = New-V2 'g'
Use-Inst $g; Reset-Run
$pristineG = Get-State $g
$n = (New-MigrationPlan $g.Root).Ops.Count
Check ($n -gt 30) ('G the plan has ' + $n + ' steps')
$bad = New-Object System.Collections.Generic.List[string]
$okCount = 0
for ($k = 0; $k -lt $n; $k++) {
  foreach ($when in 'before', 'after') {
    $plan = New-MigrationPlan $g.Root
    $script:failOp = $plan.Ops[$k]; $script:failWhen = $when
    $script:MigrationStepHook = { param($op, $w) if ([object]::ReferenceEquals($op, $script:failOp) -and $w -eq $script:failWhen) { throw 'INJECTED FAILURE' } }
    $err = $null
    try { [void](Invoke-Migration $plan) } catch { $err = $_.Exception }
    $script:MigrationStepHook = $null
    $diff = Compare-State $pristineG (Get-State $g)
    if (-not ($err -is [System.ApplicationException] -and $err.Message -like '*INJECTED FAILURE*Yapılan her şey geri alındı; kurulum 2.x haliyle duruyor ve hiçbir şey silinmedi.' -and -not $diff)) {
      $bad.Add(('step ' + $k + ' ' + $when + ' (' + (Get-MigrationOpText $plan.Ops[$k]) + '): ' + $(if ($err) { $err.Message } else { 'no error' }) + ' ' + $diff))
      # restore the fixture for the next steps
      foreach ($dd in @($g.Root, $g.Lad)) { if ([IO.Directory]::Exists($dd)) { [IO.Directory]::Delete($dd, $true) } }
      $g = New-V2 'g'; Use-Inst $g; $pristineG = Get-State $g
    } else { $okCount++ }
  }
}
Check ($bad.Count -eq 0) ('G a failure injected before and after each of the ' + $n + ' steps (' + $okCount + ' runs): ApplicationException, everything undone, root + LOCALAPPDATA byte-identical to the 2.x state') (@($bad | Select-Object -First 3) -join ' || ')
# a real failure (not the hook): a world file locked after the plan was made
$plan = New-MigrationPlan $g.Root
$fs = [IO.File]::Open([IO.Path]::Combine($g.Root, 'worlds\Bedrock level\level.dat'), 'Open', 'Read', 'None')
$err = $null
try { [void](Invoke-Migration $plan) } catch { $err = $_.Exception } finally { $fs.Dispose() }
Check ($err -is [System.ApplicationException] -and -not (Compare-State $pristineG (Get-State $g))) 'G a world file locked during the migration: move fails, everything undone, byte-identical 2.x state' $(if ($err) { $err.Message })
# the same through setup: error message, nothing changed
Reset-Run $true
$fs = [IO.File]::Open([IO.Path]::Combine($g.Root, 'worlds\Bedrock level\level.dat'), 'Open', 'Read', 'None')
try { $o = Invoke-Captured { Invoke-Setup } } finally { $fs.Dispose() }
Check ($o.Hata -is [System.ApplicationException] -and $o.Hata.Message -like '*Başka bir program tarafından kullanılan dosyalar var*' -and -not (Compare-State $pristineG (Get-State $g))) 'G setup with a locked world file: refused before anything is moved' $(if ($o.Hata) { $o.Hata.Message })

# ================================================================== I. interruption, then resume or rollback
$iRef = $null
$ii = New-V2 'i'
Use-Inst $ii; Reset-Run
$pristineI = Get-State $ii
$nI = (New-MigrationPlan $ii.Root).Ops.Count
function Invoke-Crash([int]$k, [string]$when) {
  $plan = New-MigrationPlan $ii.Root
  if ($plan.Problems.Count -gt 0) { throw ('plan problems: ' + ($plan.Problems -join ' ')) }
  $script:failOp = $plan.Ops[$k]; $script:failWhen = $when
  $script:MigrationStepHook = { param($op, $w) if ([object]::ReferenceEquals($op, $script:failOp) -and $w -eq $script:failWhen) { throw 'POWER CUT' } }
  $j = New-MigrationJournal $plan
  try { Invoke-MigrationSteps $j $plan.Paths.Journal; throw 'no crash' } catch { if ($_.Exception.Message -notlike '*POWER CUT*') { throw } } finally { $script:MigrationStepHook = $null }
  return $plan
}
$secretK = -1; $writeK = -1; $ladWriteK = -1
$pl0 = New-MigrationPlan $ii.Root
for ($k = 0; $k -lt $pl0.Ops.Count; $k++) {
  if ($pl0.Ops[$k]['Secret'] -and $secretK -lt 0) { $secretK = $k }
  if ($pl0.Ops[$k]['Op'] -eq 'write' -and $writeK -lt 0) { $writeK = $k }
  if ($pl0.Ops[$k]['Op'] -eq 'move' -and [string]$pl0.Ops[$k]['From'] -like '*MinecraftServerPanel\playit\internet.json') { $ladWriteK = $k }
}
Check ($secretK -gt 0 -and $writeK -gt 0 -and $ladWriteK -gt 0) ('I plan has a secret (LOCALAPPDATA) move at ' + $secretK + ', a write at ' + $writeK + ', the in-place internet.json step at ' + $ladWriteK)
$points = @(@(0, 'before'), @(0, 'after'), @(1, 'after'), @(2, 'before'), @(2, 'after'), @([int]($nI / 2), 'after'), @($writeK, 'before'), @($writeK, 'after'), @($secretK, 'before'), @($secretK, 'after'), @($ladWriteK, 'before'), @($ladWriteK, 'after'), @(($nI - 1), 'before'), @(($nI - 1), 'after'))
$resumeBad = New-Object System.Collections.Generic.List[string]; $undoBad = New-Object System.Collections.Generic.List[string]
foreach ($pt in $points) {
  # rollback after an interruption
  [void](Invoke-Crash $pt[0] $pt[1])
  $state = Get-MigrationState $ii.Root
  $err = $null
  try { if ($state -eq 'interrupted') { Undo-Migration $ii.Root } } catch { $err = $_.Exception.Message }
  $diff = Compare-State $pristineI (Get-State $ii)
  # a crash before the journal exists leaves at most empty app\ / app\migration folders: setup plans again (state needed)
  if ($state -ne 'interrupted') {
    $planAgain = New-MigrationPlan $ii.Root
    if ($state -ne 'needed' -or $planAgain.Problems.Count -gt 0) { $undoBad.Add('step ' + $pt[0] + ' ' + $pt[1] + ': state ' + $state + ' ' + ($planAgain.Problems -join ' ')) }
    foreach ($dd in @([IO.Path]::Combine($ii.Root, 'app\migration'), [IO.Path]::Combine($ii.Root, 'app'))) { if ([IO.Directory]::Exists($dd) -and @([IO.Directory]::GetFileSystemEntries($dd)).Count -eq 0) { [IO.Directory]::Delete($dd) } }
    $diff = Compare-State $pristineI (Get-State $ii)
  }
  if ($err -or $diff) { $undoBad.Add('step ' + $pt[0] + ' ' + $pt[1] + ' (' + $state + '): ' + $err + ' ' + $diff) }
  # resume after an interruption
  [void](Invoke-Crash $pt[0] $pt[1])
  $state = Get-MigrationState $ii.Root
  $err = $null
  try { if ($state -eq 'interrupted') { [void](Resume-Migration $ii.Root) } else { [void](Invoke-Migration (New-MigrationPlan $ii.Root)) } } catch { $err = $_.Exception.Message }
  $diff = Test-Mapped $pristineI (Get-State $ii)
  if ($err -or $diff -or (Get-MigrationState $ii.Root) -ne 'done') { $resumeBad.Add('step ' + $pt[0] + ' ' + $pt[1] + ' (' + $state + '): ' + $err + ' ' + $diff) }
  # back to 2.x for the next point
  foreach ($dd in @($ii.Root, $ii.Lad)) { if ([IO.Directory]::Exists($dd)) { [IO.Directory]::Delete($dd, $true) } }
  $ii = New-V2 'i' $true 'tr' $false; Use-Inst $ii; $pristineI = Get-State $ii
}
Check ($undoBad.Count -eq 0) ('I interrupted at ' + $points.Count + ' points (incl. the playit folder move and the in-place internet.json step), then undone: byte-identical 2.x state') (@($undoBad | Select-Object -First 3) -join ' || ')
Check ($resumeBad.Count -eq 0) ('I interrupted at ' + $points.Count + ' points, then resumed: same result as an uninterrupted migration (every file at its place, identical bytes)') (@($resumeBad | Select-Object -First 3) -join ' || ')
# through setup: interactive "D" (Enter) resumes, "G" undoes, "İ" cancels, -Silent resumes
$mid = [int]($nI / 2)
[void](Invoke-Crash $mid 'after')
Reset-Run
$script:replies.Enqueue('z'); $script:replies.Enqueue('İ')
$stI = Get-State $ii
$o = Invoke-Captured { Invoke-Setup }
Check ($o.Hata -is [System.OperationCanceledException] -and $o.Hata.Message -ceq 'Kurulum yapılmadı; yarıda kalan taşıma olduğu gibi bırakıldı.' -and $script:promptList[0] -ceq '  D = devam et (taşımayı tamamla), G = geri al (2.x haline döndür), İ = iptal [D]' -and $o.Printed -like ('*Bu klasörde yarıda kalmış bir klasör taşıması var (2.x -> 3.0; başlangıç *, ' + $mid + '/' + $nI + ' adım yapıldı).*') -and $o.Printed -like '*Lütfen D, G ya da İ yazın.*' -and -not (Compare-State $stI (Get-State $ii))) 'I setup on an interrupted migration: asks D/G/İ (bad answer repeated), İ cancels without changes' (($script:promptList -join ' | ') + ' ' + $(if ($o.Hata) { $o.Hata.Message }))
Reset-Run
$script:replies.Enqueue('g')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $o.Printed -like '*Taşıma geri alındı: kurulum 2.x haliyle duruyor, hiçbir şey silinmedi.*' -and -not (Compare-State $pristineI (Get-State $ii)) -and (Get-MigrationState $ii.Root) -eq 'needed') 'I "G": setup undoes the interrupted migration and stops; byte-identical 2.x state' $(if ($o.Hata) { $o.Hata.Message })
[void](Invoke-Crash $mid 'before')
Reset-Run
$script:fwDone[[IO.Path]::Combine($ii.Root, 'bedrock\bedrock_server.exe')] = $true; $script:fwDone[[IO.Path]::Combine($ii.Root, 'app\ServerPanel.exe')] = $true
$script:replies.Enqueue(''); $script:replies.Enqueue(''); $script:replies.Enqueue('h')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $o.Printed -like '*Klasör düzeni taşındı ve doğrulandı.*' -and $o.Printed -like '*Yeni klasör düzenine taşınanlar (2.x -> 3.0):*' -and (Get-MigrationState $ii.Root) -eq 'done') 'I Enter ("D"): setup finishes the interrupted migration and the update' $(if ($o.Hata) { $o.Hata.Message })
Test-Converted $ii 'I resumed through setup'
foreach ($dd in @($ii.Root, $ii.Lad)) { if ([IO.Directory]::Exists($dd)) { [IO.Directory]::Delete($dd, $true) } }
$ii = New-V2 'i' $true 'en' $false; Use-Inst $ii
[void](Invoke-Crash $mid 'after')
Reset-Run $true 'en'
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $script:promptList.Count -eq 0 -and $o.Printed -like '*This folder has an interrupted folder move (2.x -> 3.0; started *' -and $o.Printed -like '*Silent setup: the move will be finished from where it stopped.*' -and (Get-MigrationState $ii.Root) -eq 'done') 'I -Silent (English): the interrupted migration is finished without a prompt' $(if ($o.Hata) { $o.Hata.Message })
# interactive English prompt text
foreach ($dd in @($ii.Root, $ii.Lad)) { if ([IO.Directory]::Exists($dd)) { [IO.Directory]::Delete($dd, $true) } }
$ii = New-V2 'i' $true 'en' $false; Use-Inst $ii
[void](Invoke-Crash 3 'after')
Reset-Run $false 'en'
$script:replies.Enqueue('u')
$o = Invoke-Captured { Invoke-Setup }
Check ($null -eq $o.Hata -and $script:promptList[0] -ceq '  C = continue (finish the move), U = undo (back to 2.x), X = cancel [C]' -and $o.Printed -like '*The move was undone: the installation is as it was (2.x) and nothing was deleted.*' -and (Get-MigrationState $ii.Root) -eq 'needed') 'I English: C/U/X prompt, "u" undoes' (($script:promptList -join ' | ') + $(if ($o.Hata) { $o.Hata.Message }))
# rollback that cannot finish: the journal stays (rollbackFailed), setup offers it again later
Reset-Run
[void](Invoke-Crash $mid 'after')
$jp = [IO.Path]::Combine($ii.Root, 'app\migration\journal.json')
$jj = Read-Json $jp
$doneMove = @($jj['Ops'] | Where-Object { $_['Done'] -and $_['Op'] -eq 'move' -and -not $_['Secret'] })[-1]
$blocker = [string]$doneMove['From']
Write-Text $blocker 'engel'   # the source place is taken again: that step cannot be moved back
$err = $null
try { Undo-Migration $ii.Root } catch { $err = $_.Exception }
$jj = Read-Json $jp
Check ($err -is [System.ApplicationException] -and $err.Message -like 'Geri alma tamamlanamadı: *both the source and the target exist*Hiçbir şey silinmedi*' -and $jj['State'] -ceq 'rollbackFailed' -and (Get-MigrationState $ii.Root) -eq 'interrupted') 'I a rollback that cannot finish keeps the journal (rollbackFailed) and reports the step; state stays interrupted' $(if ($err) { $err.Message })
[IO.File]::Delete($blocker)
$err = $null
try { Undo-Migration $ii.Root } catch { $err = $_.Exception }
Check ($null -eq $err -and (Get-MigrationState $ii.Root) -eq 'needed' -and -not (Test-Path -LiteralPath ([IO.Path]::Combine($ii.Root, 'app')))) 'I after the cause is removed the rollback finishes (2.x state, app\ removed)' $(if ($err) { $err.Message })

# ================================================================== F. the generated elevated firewall script (run unelevated with mocked cmdlets)
$fdir = [IO.Path]::Combine($W, 'fw'); [void][IO.Directory]::CreateDirectory($fdir)
$fstate = [IO.Path]::Combine($fdir, 'rules.json')
$froot = 'C:\Oyun [MC]\sunucu'
$initial = @(
  @{ Group = 'Minecraft Sunucu Paneli'; Program = ($froot + '\bedrock_server.exe'); Name = 'eski sunucu 1' },
  @{ Group = 'Minecraft Sunucu Paneli'; Program = ($froot + '\bedrock_server.exe'); Name = 'eski sunucu 2' },
  @{ Group = ''; Program = ($froot + '\bedrock_server.exe'); Name = 'Minecraft Bedrock Sunucusu (genel aglarda engelli)' },
  @{ Group = ''; Program = ($froot + '\bedrock_server.exe'); Name = 'Minecraft Bedrock Sunucusu (UDP 19132-19133, 7551)' },
  @{ Group = ''; Program = ($froot + '\BEDROCK_SERVER.exe'); Name = 'Minecraft Bedrock Sunucusu (TCP 19132)' },
  @{ Group = 'Minecraft Sunucu Paneli'; Program = ($froot + '\_yonetim\SunucuPaneli.exe'); Name = 'eski panel' },
  @{ Group = 'Minecraft Sunucu Paneli'; Program = 'D:\baska\bedrock_server.exe'; Name = 'başka kurulum' },
  @{ Group = ''; Program = 'D:\baska\bedrock_server.exe'; Name = 'başka kurulum grupsuz' },
  @{ Group = ''; Program = ($froot + '2\bedrock_server.exe'); Name = 'önek tuzağı grupsuz' },
  @{ Group = ''; Program = ($froot + '\_yonetim\baska.exe'); Name = 'başka program grupsuz' },
  @{ Group = 'Minecraft Server Panel'; Program = ($froot + '\bedrock\bedrock_server.exe'); Name = 'old v3 rule' },
  @{ Group = 'Başka'; Program = ($froot + '\bedrock_server.exe'); Name = 'kullanıcı kuralı (eski yol)' },
  @{ Group = 'Başka'; Program = ($froot + '\bedrock\bedrock_server.exe'); Name = 'kullanıcı kuralı (yeni yol)' })
[IO.File]::WriteAllText($fstate, $Ser.Serialize($initial), $u8)
$prelude = @'
$ErrorActionPreference = 'Stop'
$script:MockStateFile = '@@STATE@@'
Add-Type -AssemblyName System.Web.Extensions
$script:ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
function Load { @($script:ser.DeserializeObject([IO.File]::ReadAllText($script:MockStateFile, [Text.Encoding]::UTF8))) }
function Save($r) { [IO.File]::WriteAllText($script:MockStateFile, $script:ser.Serialize(@(@($r) | ForEach-Object { $_.psobject.BaseObject })), (New-Object Text.UTF8Encoding($false))) }
function Get-NetFirewallRule { [CmdletBinding()] param([string]$Group, [Parameter(ValueFromPipeline = $true)]$AssociatedNetFirewallApplicationFilter)
  process {
    if ($null -ne $AssociatedNetFirewallApplicationFilter) { $f = $AssociatedNetFirewallApplicationFilter; return [pscustomobject]@{ Group = $f.Group; Program = $f.Program; Name = $f.Name } }
    @(Load) | Where-Object { $_['Group'] -ceq $Group } | ForEach-Object { [pscustomobject]@{ Group = $_['Group']; Program = $_['Program']; Name = $_['Name'] } }
  } }
function Get-NetFirewallApplicationFilter { [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject, [string]$Program)
  process {
    if ($null -ne $InputObject) { return [pscustomobject]@{ Program = $InputObject.Program } }
    $want = [Management.Automation.WildcardPattern]::Unescape($Program)
    @(Load) | Where-Object { [string]::Equals([string]$_['Program'], $want, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { [pscustomobject]@{ Group = $_['Group']; Program = $_['Program']; Name = $_['Name'] } }
  } }
function Remove-NetFirewallRule { [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject) process { $r = @(Load | Where-Object { -not ($_['Group'] -ceq $InputObject.Group -and $_['Program'] -ceq $InputObject.Program -and $_['Name'] -ceq $InputObject.Name) }); Save $r } }
function New-NetFirewallRule { [CmdletBinding()] param($DisplayName, $Group, $Description, $Direction, $Action, $Profile, $Program, $Protocol, $LocalPort, $RemoteAddress) $r = @(Load); $r += @{ Group = $Group; Program = $Program; Name = $DisplayName; Action = $Action; Profile = $Profile; Protocol = $Protocol; LocalPort = $LocalPort; RemoteAddress = $RemoteAddress }; Save $r; [pscustomobject]@{} }
function Set-NetConnectionProfile { throw 'not expected' }
'@
$tgt = @(
  @{ Type = 'server'; Program = ($froot + '\bedrock\bedrock_server.exe'); Rules = $ServerRules; Description = 'Minecraft Bedrock sunucusu'; Name = 'Minecraft sunucusu' },
  @{ Type = 'panel'; Program = ($froot + '\app\ServerPanel.exe'); Rules = $PanelRules; Description = 'Sunucu Paneli (telefondan erişim)'; Name = 'Panel' })
$fres = [IO.Path]::Combine($fdir, 'result.txt')
$script:SetupLanguage = 'tr'
$fscript = Get-FirewallScript $tgt @() $fres @(($froot + '\bedrock_server.exe'), ($froot + '\_yonetim\SunucuPaneli.exe')) (Get-LegacyExactPrograms $froot)
$fps = [IO.Path]::Combine($fdir, 'elevated.ps1')
[IO.File]::WriteAllText($fps, ($prelude.Replace('@@STATE@@', $fstate) + "`r`n" + $fscript), (New-Object Text.UTF8Encoding($true)))
$fo = @(& $PsExe0 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $fps 2>&1)
$fcode = $LASTEXITCODE
$rules = @($Ser.DeserializeObject([IO.File]::ReadAllText($fstate, [Text.Encoding]::UTF8)))
$msgs = @([IO.File]::ReadAllLines($fres))
$legacyLeft = @($rules | Where-Object { $_['Group'] -ceq 'Minecraft Sunucu Paneli' } | ForEach-Object { $_['Name'] })
Check ($fcode -eq 0 -and ($legacyLeft -join '|') -ceq 'başka kurulum') 'F elevated script: deletes only this install''s rules in the 2.x group (by program path; [ ] in the path)' (($legacyLeft -join '|') + ' code ' + $fcode + ' ' + ($fo -join ' '))
$ungroupedLeft = @($rules | Where-Object { $_['Group'] -ceq '' } | ForEach-Object { $_['Name'] })
Check (($ungroupedLeft -join '|') -ceq 'başka kurulum grupsuz|önek tuzağı grupsuz|başka program grupsuz') 'F elevated script: the ungrouped early-2.x server rules of this install are deleted (any case); ungrouped rules of other paths/programs kept' ($ungroupedLeft -join '|')
$oldPathLeft = @($rules | Where-Object { [string]::Equals([string]$_['Program'], ($froot + '\bedrock_server.exe'), [StringComparison]::OrdinalIgnoreCase) -or [string]::Equals([string]$_['Program'], ($froot + '\_yonetim\SunucuPaneli.exe'), [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { $_['Name'] })
Check ($oldPathLeft.Count -eq 0) 'F elevated script: no rule (any group) is left for <root>\bedrock_server.exe or <root>\_yonetim\SunucuPaneli.exe' ($oldPathLeft -join '|')
$newServer = @($rules | Where-Object { $_['Group'] -ceq 'Minecraft Server Panel' -and $_['Program'] -ceq ($froot + '\bedrock\bedrock_server.exe') })
$sumNew = (@($newServer | ForEach-Object { $_['Action'] + ' ' + (@($_['Profile']) -join ',') + ' ' + $_['Protocol'] + ' ' + (@($_['LocalPort']) -join ',') + ' ' + (@($_['RemoteAddress']) -join ',') }) | Sort-Object) -join ' | '
$sumWant = (@($ServerRules | ForEach-Object { $_.Action + ' ' + $_.Profile + ' ' + $(if ($_.Protocol -ne 'Any') { $_.Protocol + ' ' + ($_.Ports -join ',') } else { ' ' }) + ' ' + $(if ($_.Remote -ne 'Any') { $_.Remote } else { '' }) }) | Sort-Object) -join ' | '
Check ($sumNew -ceq $sumWant -and $sumNew -like '*Allow Private UDP 19132,19133,7551 LocalSubnet*' -and $sumNew -like '*Allow Private TCP 19132 LocalSubnet*' -and $sumNew -like '*Block Domain,Public*') 'F elevated script: 3.0 server rules for bedrock\bedrock_server.exe in the same prompt (allow UDP/TCP from the local network on private, block on public)' ($sumNew + ' <> ' + $sumWant)
$newRules = @($rules | Where-Object { $_['Group'] -ceq 'Minecraft Server Panel' })
Check ($newRules.Count -eq (@($ServerRules).Count + @($PanelRules).Count) -and @($newRules | Where-Object { $_['Name'] -ceq 'old v3 rule' }).Count -eq 0 -and (@($rules | Where-Object { $_['Group'] -ceq 'Başka' } | ForEach-Object { $_['Name'] }) -join '|') -ceq 'kullanıcı kuralı (yeni yol)') 'F elevated script: 3.0 rules recreated for bedrock\bedrock_server.exe and app\ServerPanel.exe; other groups untouched' (($newRules | ForEach-Object { $_['Name'] + '@' + $_['Program'] }) -join ' | ')
Check (($msgs -join '|') -ceq 'removed bedrock_server.exe|removed SunucuPaneli.exe|rules bedrock_server.exe|rules ServerPanel.exe') 'F result markers: removed x2, rules x2' ($msgs -join '|')
Check (-not $fscript.Contains($froot) -and -not $fscript.Contains('Minecraft Sunucu Paneli')) 'F paths and group names are embedded as Base64 only (no quoting problems)'
# Get-LegacyFirewallPrograms on the in-memory rules (prefix trap: <root>2\...)
$script:fwRules.Clear()
foreach ($x in @(@('Minecraft Sunucu Paneli', 'C:\MC\sunucu\bedrock_server.exe'), @('Minecraft Sunucu Paneli', 'C:\MC\SUNUCU\_yonetim\SunucuPaneli.exe'), @('Minecraft Sunucu Paneli', 'C:\MC\sunucu\bedrock_server.exe'),
                 @('Minecraft Sunucu Paneli', 'C:\MC\sunucu2\bedrock_server.exe'), @('Minecraft Sunucu Paneli', '%SystemDrive%\MC\sunucu\x.exe'), @('Minecraft Server Panel', 'C:\MC\sunucu\bedrock\bedrock_server.exe'))) {
  $script:fwRules.Add([pscustomobject]@{ Group = $x[0]; Program = $x[1]; Name = 'r' })
}
$lp = @(Get-LegacyFirewallPrograms 'C:\MC\sunucu')
Check (($lp -join '|') -ceq ('C:\MC\sunucu\bedrock_server.exe|C:\MC\SUNUCU\_yonetim\SunucuPaneli.exe|' + [Environment]::ExpandEnvironmentVariables('%SystemDrive%') + '\MC\sunucu\x.exe')) 'F Get-LegacyFirewallPrograms: this install''s programs in the 2.x group (case-insensitive, env vars expanded, no duplicates, not <root>2)' ($lp -join '|')
$script:fwRules.Clear()
Check (@(Get-LegacyFirewallPrograms 'C:\MC\sunucu').Count -eq 0) 'F Get-LegacyFirewallPrograms with no rules: empty (not one empty element)'
# early 2.x installers: server rules without a group; only the exact 2.x paths of this install count in any group
foreach ($x in @(@('', 'C:\MC\sunucu\bedrock_server.exe'), @('', 'C:\MC\Sunucu\BEDROCK_SERVER.EXE'), @('Başka', 'C:\MC\sunucu\_yonetim\SunucuPaneli.exe'),
                 @('', 'C:\MC\sunucu2\bedrock_server.exe'), @('', 'C:\MC\sunucu\bedrock\bedrock_server.exe'), @('', 'C:\MC\sunucu\_yonetim\baska.exe'), @('', 'D:\baska\bedrock_server.exe'))) {
  $script:fwRules.Add([pscustomobject]@{ Group = $x[0]; Program = $x[1]; Name = 'r' })
}
$lp = @(Get-LegacyFirewallPrograms 'C:\MC\sunucu')
Check (($lp -join '|') -ceq 'C:\MC\sunucu\bedrock_server.exe|C:\MC\sunucu\_yonetim\SunucuPaneli.exe') 'F Get-LegacyFirewallPrograms: ungrouped (or other-group) rules for exactly <root>\bedrock_server.exe / <root>\_yonetim\SunucuPaneli.exe are found; other paths and programs are not' ($lp -join '|')
$script:fwRules.Clear()
$script:fwRules.Add([pscustomobject]@{ Group = ''; Program = 'C:\Oyun [MC]\sunucu\bedrock_server.exe'; Name = 'r' })
$script:fwRules.Add([pscustomobject]@{ Group = ''; Program = 'C:\Oyun [MC]\sunucu2\bedrock_server.exe'; Name = 'r' })
$lp = @(Get-LegacyFirewallPrograms 'C:\Oyun [MC]\sunucu')
Check (($lp -join '|') -ceq 'C:\Oyun [MC]\sunucu\bedrock_server.exe') 'F Get-LegacyFirewallPrograms: ungrouped rule found with [ ] in the path (wildcard-escaped lookup)' ($lp -join '|')
$script:fwRules.Clear()

# ================================================================== H. fresh 3.0 install: bedrock\ layout, no java\
$hroot = [IO.Path]::Combine($W, 'h yeni')
$hinst = [pscustomobject]@{ Root = $hroot; Lad = ($hroot + '-lad'); Desktop = ($hroot + '-desktop'); Startup = ($hroot + '-startup') }
foreach ($dd in @($hinst.Lad, $hinst.Desktop, $hinst.Startup)) { [void][IO.Directory]::CreateDirectory($dd) }
# BDS package (local zip): the probe stands in for bedrock_server.exe (FileVersion 1.21.0.1)
$pkgDir = [IO.Path]::Combine($W, 'h-pkg'); [void][IO.Directory]::CreateDirectory($pkgDir)
[IO.File]::Copy($Sleeper, [IO.Path]::Combine($pkgDir, 'bedrock_server.exe'))
Write-Text ([IO.Path]::Combine($pkgDir, 'server.properties')) "server-name=Dedicated Server`r`nlevel-name=Bedrock level`r`n"
Write-Text ([IO.Path]::Combine($pkgDir, 'allowlist.json')) '[]'
Write-Text ([IO.Path]::Combine($pkgDir, 'permissions.json')) '[]'
Write-Text ([IO.Path]::Combine($pkgDir, 'release-notes.txt')) 'notes'
Write-Text ([IO.Path]::Combine($pkgDir, 'behavior_packs\vanilla\manifest.json')) '{}'
Write-Text ([IO.Path]::Combine($pkgDir, 'config\default\permissions.json')) '{}'
$pkgZip = [IO.Path]::Combine($W, 'h-bedrock-server.zip')
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($pkgDir, $pkgZip)
# update.ps1 with the network and the signature check replaced (inserted right before its main block)
$upd = [IO.File]::ReadAllText([IO.Path]::Combine($Work0, 'app\update.ps1'), [Text.Encoding]::UTF8)
$cut = $upd.IndexOf("`r`n`$exitCode = 0`r`n")
$stubs = "`r`n# --- test stubs (migration suite): no network, no signature check`r`n" +
  'function Invoke-RestMethod { [pscustomobject]@{ result = [pscustomobject]@{ links = @([pscustomobject]@{ downloadType = ''serverBedrockWindows''; downloadUrl = ''https://www.minecraft.net/bedrockdedicatedserver/bin-win/bedrock-server-1.21.0.1.zip'' }) } } }' + "`r`n" +
  'function Invoke-FileDownload([string]$url, [string]$target) { [IO.File]::Copy(''' + $pkgZip + ''', $target, $true) }' + "`r`n" +
  'function Get-AuthenticodeSignature { [pscustomobject]@{ Status = ''Valid''; SignerCertificate = [pscustomobject]@{ Subject = ''CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'' } } }' + "`r`n"
Check ($cut -gt 0) 'H update.ps1 main block found (test stubs inserted before it)'
Use-Inst $hinst; Reset-Run $true
$script:SkipServerDownload = $false; $script:AcceptEula = $true; $script:SkipShortcuts = $true
$script:updateCopy = $upd.Substring(0, $cut) + $stubs + $upd.Substring($cut)
$o = Invoke-Captured { Invoke-Setup }
$top = @(if ([IO.Directory]::Exists($hroot)) { [IO.Directory]::GetFileSystemEntries($hroot) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object })
$cmdSame = [IO.File]::Exists([IO.Path]::Combine($hroot, 'Uninstall.cmd')) -and ([Convert]::ToBase64String([IO.File]::ReadAllBytes([IO.Path]::Combine($hroot, 'Uninstall.cmd'))) -ceq [Convert]::ToBase64String([IO.File]::ReadAllBytes([IO.Path]::Combine($Work0, 'Uninstall.cmd'))))
Check ($null -eq $o.Hata -and ($top -join ',') -ceq 'app,bedrock,Uninstall.cmd' -and $cmdSame -and [IO.File]::Exists([IO.Path]::Combine($hroot, 'app\uninstall.ps1'))) 'H fresh install: the folder holds only app\, bedrock\ and Uninstall.cmd (byte-identical to the repo; app\uninstall.ps1 copied) (no java\, nothing else at the root)' (($top -join ',') + ' ' + $(if ($o.Hata) { $o.Hata.Message }) + ' ' + ($o.Printed.Substring([Math]::Max(0, $o.Printed.Length - 600))))
Check ([IO.File]::Exists([IO.Path]::Combine($hroot, 'bedrock\bedrock_server.exe')) -and [IO.File]::Exists([IO.Path]::Combine($hroot, 'bedrock\behavior_packs\vanilla\manifest.json')) -and (Get-ServerProperty ([IO.Path]::Combine($hroot, 'bedrock\server.properties')) 'server-name') -ceq (Get-DefaultServerName)) 'H server files extracted into bedrock\; the server name was written to bedrock\server.properties' ([string](Get-ServerProperty ([IO.Path]::Combine($hroot, 'bedrock\server.properties')) 'server-name'))
Check ($o.Printed -like '*Minecraft sunucusu kuruldu (sürüm 1.21.0.1).*' -and $o.Printed -notlike '*2.x*' -and (Get-MigrationState $hroot) -eq 'none' -and -not [IO.Directory]::Exists([IO.Path]::Combine($hroot, 'app\migration'))) 'H no migration on a fresh install (no 2.x text, no app\migration)'
$uj = Read-Json ([IO.Path]::Combine($hroot, 'app\update.json'))
Check ($uj['Status'] -ceq 'done' -and @([IO.Directory]::GetFiles([IO.Path]::Combine($hroot, 'app\logs'), 'update_*.log')).Count -eq 1) 'H update.json Status done; log in app\logs\update_*.log'
$ms = Read-Json ([IO.Path]::Combine($hroot, 'app\management-settings.json'))
Check ((Canon $ms) -ceq '{"AutoShutdownMinutes":120,"ChangePowerPlan":false,"Language":"tr"}') 'H fresh install settings: Language from setup, ChangePowerPlan false, AutoShutdownMinutes 120 (new-install default)' (Canon $ms)

# ================================================================== J. idle auto-shutdown default: a 2.x install that never stored it keeps 60
# J1: 2.x settings file without OtoKapanmaDakika; J2: no 2.x settings file at all. Both are migrated with -Silent.
foreach ($variant in @('J1', 'J2')) {
  $j = New-V2 ($variant.ToLowerInvariant()) $false 'tr' $false $false
  $oldSettings = [IO.Path]::Combine($j.Root, '_yonetim\yonetim-ayarlari.json')
  if ($variant -eq 'J1') {
    $raw = ConvertFrom-Json ([IO.File]::ReadAllText($oldSettings, [Text.Encoding]::UTF8))
    $raw.PSObject.Properties.Remove('OtoKapanmaDakika')
    Write-Text $oldSettings (ConvertTo-Json $raw -Compress)
  } else { [IO.File]::Delete($oldSettings) }
  Use-Inst $j; Reset-Run $true 'tr'
  $o = Invoke-Captured { Invoke-Setup }
  $msPath = [IO.Path]::Combine($j.Root, 'app\management-settings.json')
  $ms = $null; if ([IO.File]::Exists($msPath)) { $ms = Read-Json $msPath }
  $eff = & { param($c) . $c; (Get-ManagementSettings).AutoShutdownMinutes } ([IO.Path]::Combine($j.Root, 'app\common.ps1'))
  Check ($null -eq $o.Hata -and $null -ne $script:migrationResult -and ($null -eq $ms -or -not $ms.ContainsKey('AutoShutdownMinutes')) -and $eff -eq 60) ($variant + ' migrated 2.x install that never stored the auto-shutdown time: key not written, effective value stays 60') ((Canon $ms) + ' eff=' + $eff + $(if ($o.Hata) { ' ' + $o.Hata.Message }))
}

} catch {
  $script:failures++
  Write-Host ('FAIL  unexpected error: ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')') -ForegroundColor Red
  $script:restLeft++
} finally {
  $script:MigrationStepHook = $null
  Stop-Sleepers
}

# ------------------------------------------------------------------ Z. live guards
$LiveAfter = Get-LiveState
foreach ($k in $LiveBefore.Keys) {
  $x = $LiveBefore[$k]; $y = $LiveAfter[$k]
  Check ($x -ceq $y) ('Z live ' + $k + ' unchanged (listing only)')
}
Check (@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $pp = $null; try { $pp = $_.Path } catch { }; $pp -and (Test-ScratchPath $pp) }).Count -eq 0) 'Z no probe process from this scratch folder is still running'
Write-Host ''
Write-Host ('RESULT: ' + $script:elapsed + ' passed, ' + $script:restLeft + ' failed')
if ($script:restLeft -gt 0) { exit 1 }
exit 0

# Tests for app\uninstall.ps1 and Uninstall.cmd (feature "Uninstall script").
# Fake installations are built in this scratch folder (work\uninstall\...). uninstall.ps1 is dot-sourced from each fake
# install (it then only defines its functions); everything that could touch the system is mocked:
#  - the desktop, Startup and %LOCALAPPDATA%\MinecraftServerPanel folders are scratch folders (Get-DesktopFolder, ...),
#  - the running checks (mutexes, processes) read a test table,
#  - Get-NetFirewallApplicationFilter / Get-NetFirewallRule read an in-memory rule list; Invoke-FirewallRemoval (the UAC
#    step) is a mock; Start-Process, New-/Remove-NetFirewallRule throw if they are ever called in this process,
#  - the generated elevated script is run (section F) in a child powershell.exe where every firewall cmdlet is a
#    function working on a JSON file,
#  - section E runs Uninstall.cmd end to end on a fake install whose uninstall.ps1 / common.ps1 copies have the folder
#    functions, the firewall read and the mutex names replaced by scratch values (text patches checked below).
# Shortcuts are real .lnk files, but only in scratch folders. Nothing outside this scratch folder is written.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
$S = Get-TestWorkDir 'ps'
$Src = $RepoRoot
$W = [IO.Path]::Combine($S, 'work\uninstall')
if ([IO.Directory]::Exists($W)) { [IO.Directory]::Delete($W, $true) }
[void][IO.Directory]::CreateDirectory($W)
function Test-ScratchPath([string]$p) { $p -and [IO.Path]::GetFullPath($p).StartsWith($W + '\', [StringComparison]::OrdinalIgnoreCase) }
$RealLad = [IO.Path]::Combine([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData), 'MinecraftServerPanel')
$RealLadBefore = [IO.Directory]::Exists($RealLad)
function Lnk-Listing([string]$d) { if (-not [IO.Directory]::Exists($d)) { return 'MISSING' }; (@([IO.Directory]::GetFiles($d, '*.lnk') | ForEach-Object { $i = New-Object IO.FileInfo($_); $_ + '|' + $i.Length + '|' + $i.LastWriteTimeUtc.Ticks }) | Sort-Object) -join "`n" }
$RealDesktopBefore = Lnk-Listing ([Environment]::GetFolderPath('Desktop'))
$RealStartupBefore = Lnk-Listing ([Environment]::GetFolderPath('Startup'))

$script:elapsed = 0; $script:restLeft = 0
function Check([bool]$cond, [string]$itemName, [string]$detailText) {
  if ($cond) { $script:elapsed++; Write-Host ('PASS  ' + $itemName) }
  else { $script:restLeft++; Write-Host ('FAIL  ' + $itemName + $(if ($detailText) { '  >> ' + $detailText } else { '' })) -ForegroundColor Red }
}
$u8 = New-Object Text.UTF8Encoding($false)
function Write-Text([string]$p, [string]$t) { [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($p)); [IO.File]::WriteAllText($p, $t, $u8) }

# ------------------------------------------------------------------ 0. static checks
$U = [IO.Path]::Combine($Src, 'app\uninstall.ps1')
$C = [IO.Path]::Combine($Src, 'Uninstall.cmd')
$t = $null; $e = $null
[void][Management.Automation.Language.Parser]::ParseFile($U, [ref]$t, [ref]$e)
Check (@($e).Count -eq 0) '0 uninstall.ps1 parses with 0 errors'
$b = [IO.File]::ReadAllBytes($U)
$txt = [IO.File]::ReadAllText($U, [Text.Encoding]::UTF8)
Check ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF -and -not [regex]::IsMatch($txt, '[^\r]\n')) '0 uninstall.ps1: UTF-8 BOM, CRLF only'
$code = @(($txt -split "`r`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
Check ([regex]::Matches($code, 'Start-Process\s').Count -eq 1 -and $code.Contains('-Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -PassThru')) '0 one Start-Process (the elevated firewall step), with -WorkingDirectory $env:SystemRoot'
$codeNoText = [regex]::Replace($code, "'(?:[^']|'')*'", "''")   # without string literals (the manual fallback command is only shown as text)
Check (-not [regex]::IsMatch($codeNoText, '(?i)Stop-Process|\.Kill\(|Remove-NetFirewallRule -Group|Get-NetFirewallRule -Group') -and [regex]::Matches($code, 'Remove-NetFirewallRule -Group').Count -ge 2) '0 nothing is stopped; rules are never removed by group (only by id after a program check)'
$cb = [IO.File]::ReadAllBytes($C)
$ct = [Text.Encoding]::ASCII.GetString($cb)
Check (@($cb | Where-Object { $_ -gt 127 }).Count -eq 0 -and -not [regex]::IsMatch($ct, '[^\r]\n') -and $ct.Contains('-File "%~dp0app\uninstall.ps1" -FromCmd %*') -and $ct.Contains('cd /d "%TEMP%"') -and $ct.Contains('(goto) 2>nul & del "%~f0"')) 'Uninstall.cmd: ASCII, CRLF, runs app\uninstall.ps1 -FromCmd from %TEMP%, removes itself only after the app is gone'

# ------------------------------------------------------------------ fixtures
$Pin = 'pbkdf2$1$QQ==$QQ=='
# A fake 3.x installation with worlds, backups, java\, data folder, desktop and Startup shortcuts.
function New-Install([string]$name, [string]$language = 'tr') {
  $root = [IO.Path]::Combine($W, $name)
  if (-not (Test-ScratchPath $root)) { throw 'SAFETY: fixture' }
  $i = [pscustomobject]@{ Root = $root; App = [IO.Path]::Combine($root, 'app'); Desktop = ($root + '-desktop'); Startup = ($root + '-startup'); Lad = ($root + '-lad') }
  foreach ($d in @($i.App, $i.Desktop, $i.Startup, $i.Lad)) { [void][IO.Directory]::CreateDirectory($d) }
  foreach ($f in @('common.ps1', 'uninstall.ps1', 'server-host.ps1', 'start.ps1', 'stop.ps1')) { [IO.File]::Copy([IO.Path]::Combine($Src, 'app\' + $f), [IO.Path]::Combine($i.App, $f)) }
  [IO.File]::Copy($C, [IO.Path]::Combine($root, 'Uninstall.cmd'))
  Write-Text ([IO.Path]::Combine($i.App, 'management-settings.json')) ('{"Language":"' + $language + '","PhoneAccess":true,"PinHash":"' + $Pin + '"}')
  Write-Text ([IO.Path]::Combine($i.App, 'ServerPanel.exe')) 'MZ fake panel'
  Write-Text ([IO.Path]::Combine($i.App, 'logs\server_2026-12-01_10-00-00.log')) 'log'
  Write-Text ([IO.Path]::Combine($i.App, 'players.json')) '[]'
  Write-Text ([IO.Path]::Combine($i.App, 'playit\playitd.exe')) 'MZ fake playitd'
Write-Text ([IO.Path]::Combine($i.App, 'minimap\640ab2bae07b\snapshot\CURRENT')) 'MANIFEST-000002'   # world map cache
  Write-Text ([IO.Path]::Combine($root, 'bedrock\bedrock_server.exe')) 'MZ fake bds'
  Write-Text ([IO.Path]::Combine($root, 'bedrock\server.properties')) "level-name=Bedrock level`r`n"
  Write-Text ([IO.Path]::Combine($root, 'bedrock\worlds\Bedrock level\level.dat')) 'world 1'
  Write-Text ([IO.Path]::Combine($root, 'bedrock\worlds\İkinci Dünya\db\000001.ldb')) 'world 2'
  Write-Text ([IO.Path]::Combine($root, 'bedrock\backups\backup_2026-12-01_10-00-00.zip')) 'zip'
  Write-Text ([IO.Path]::Combine($root, 'java\notes.txt')) 'java reserved'
  Write-Text ([IO.Path]::Combine($root, 'benim notum.txt')) 'user file at the root'
  Write-Text ([IO.Path]::Combine($i.Lad, 'MinecraftServerPanel\playit\playit.toml')) 'secret_key = "x"'
  Write-Text ([IO.Path]::Combine($i.Lad, 'Other App\keep.txt')) 'other app'
  $ps = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
  $sh = New-Object -ComObject WScript.Shell
  try {
    # Saved under an ASCII name, then copied: WScript.Shell writes the name in the system ANSI code page.
    $mk = { param($p, $target, $arg) if (-not (Test-ScratchPath $p)) { throw 'SAFETY: lnk' }; $tmp = [IO.Path]::Combine([IO.Path]::GetDirectoryName($p), 'tmp-lnk.lnk'); $l = $sh.CreateShortcut($tmp); $l.TargetPath = $target; $l.Arguments = $arg; $l.Save(); [IO.File]::Copy($tmp, $p, $true); [IO.File]::Delete($tmp) }
    & $mk ([IO.Path]::Combine($i.Desktop, 'Sunucu Paneli.lnk')) ([IO.Path]::Combine($i.App, 'ServerPanel.exe')) ''
    & $mk ([IO.Path]::Combine($i.Desktop, 'Sunucuyu Başlat.lnk')) $ps ('-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($i.App, 'start.ps1') + '"')
    & $mk ([IO.Path]::Combine($i.Desktop, 'renamed stop Ж.lnk')) $ps ('-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($i.App, 'stop.ps1') + '"')
    & $mk ([IO.Path]::Combine($i.Desktop, 'Notepad.lnk')) ([IO.Path]::Combine($env:SystemRoot, 'notepad.exe')) ''
    & $mk ([IO.Path]::Combine($i.Desktop, 'Other install.lnk')) ($root + '2\app\ServerPanel.exe') ''
    & $mk ([IO.Path]::Combine($i.Desktop, 'Other script.lnk')) $ps ('-File "' + $root + '2\app\start.ps1"')
    & $mk ([IO.Path]::Combine($i.Startup, 'Minecraft Server Panel (phone).lnk')) ([IO.Path]::Combine($i.App, 'ServerPanel.exe')) '--no-browser'
    & $mk ([IO.Path]::Combine($i.Startup, 'Something else.lnk')) ([IO.Path]::Combine($env:SystemRoot, 'notepad.exe')) ''
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
  return $i
}
function Tree([string]$d) {
  if (-not [IO.Directory]::Exists($d)) { return 'MISSING' }
  (@([IO.Directory]::GetFiles($d, '*', [IO.SearchOption]::AllDirectories) | ForEach-Object { $_.Substring($d.Length) + '|' + [Convert]::ToBase64String([IO.File]::ReadAllBytes($_)) }) | Sort-Object) -join "`n"
}
function Names([string]$d) { @([IO.Directory]::GetFiles($d) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object) -join ',' }

# In-memory firewall: rules with Name (id), DisplayName, Group, Program.
$script:fw = New-Object System.Collections.Generic.List[object]
function Fill-Rules($i) {
  $script:fw.Clear()
  $add = { param($id, $group, $program) $script:fw.Add([pscustomobject]@{ Name = $id; DisplayName = ('Rule ' + $id); Group = $group; Program = $program }) }
  & $add 'own-server' 'Minecraft Server Panel' ([IO.Path]::Combine($i.Root, 'bedrock\bedrock_server.exe'))
  & $add 'own-panel' 'Minecraft Server Panel' ([IO.Path]::Combine($i.App, 'ServerPanel.exe'))
  & $add 'legacy-panel' 'Minecraft Sunucu Paneli' ([IO.Path]::Combine($i.Root, '_yonetim\SunucuPaneli.exe'))
  & $add 'nogroup-server' '' ([IO.Path]::Combine($i.Root, 'bedrock\bedrock_server.exe'))
  & $add 'user-group' 'My rules' ([IO.Path]::Combine($i.Root, 'bedrock\bedrock_server.exe'))
  & $add 'other-prefix' 'Minecraft Server Panel' ($i.Root + '2\bedrock\bedrock_server.exe')
  & $add 'other-drive' 'Minecraft Server Panel' 'D:\games\bedrock\bedrock_server.exe'
  & $add 'any' '' 'Any'
}
$OwnIds = 'legacy-panel,nogroup-server,own-panel,own-server'

# Loads uninstall.ps1 of a fake install (functions only) and applies every mock. Must run at script level (dot-source).
$script:running = @{}
$script:answers = New-Object System.Collections.Generic.Queue[string]
$script:prompts = New-Object System.Collections.Generic.List[string]
$script:fwCalls = New-Object System.Collections.Generic.List[object]
$script:uacAccept = $true
$script:inst = $null
function Apply-Mocks {
  Set-Item -Path function:script:Get-DesktopFolder -Value { $script:inst.Desktop }
  Set-Item -Path function:script:Get-StartupFolder -Value { $script:inst.Startup }
  Set-Item -Path function:script:Get-DataFolder -Value { [IO.Path]::Combine($script:inst.Lad, 'MinecraftServerPanel') }
  Set-Item -Path function:script:Test-HostRunning -Value { [bool]$script:running.host }
  Set-Item -Path function:script:Get-ServerProcesses -Value { if ($script:running.server) { @(1) } else { @() } }
  Set-Item -Path function:script:Test-UpdateRunning -Value { [bool]$script:running.update }
  Set-Item -Path function:script:Test-AutoUpdateRunning -Value { [bool]$script:running.autoUpdate }
  Set-Item -Path function:script:Test-MaintenanceRunning -Value { [bool]$script:running.restore }
  Set-Item -Path function:script:Test-AppUpdateRunning -Value { [bool]$script:running.appUpdate }
  Set-Item -Path function:script:Test-InternetSetupRunning -Value { [bool]$script:running.internet }
  Set-Item -Path function:script:Get-PlayitProcesses -Value { if ($script:running.playitd) { @(1) } else { @() } }
  Set-Item -Path function:script:Test-PanelRunning -Value { [bool]$script:running.panelMutex }
  Set-Item -Path function:script:Get-InstallProcesses -Value { param([string]$name, [string]$path) if ($script:running.panelProcess -and $name -eq 'ServerPanel' -and $path -ieq [IO.Path]::Combine($script:inst.App, 'ServerPanel.exe')) { @(1) } else { @() } }
  Set-Item -Path function:script:Invoke-FirewallRemoval -Value {
    param($rules, [string]$root)
    $script:fwCalls.Add([pscustomobject]@{ Ids = ((@($rules | ForEach-Object { $_.Id }) | Sort-Object) -join ','); Root = $root })
    if (-not $script:uacAccept) { return @{ Started = $false; Removed = @(); Errors = @(); Error = 'The operation was canceled by the user. (mock)' } }
    $ids = @($rules | ForEach-Object { $_.Id })
    foreach ($id in $ids) { $x = @($script:fw | Where-Object { $_.Name -eq $id }); foreach ($y in $x) { [void]$script:fw.Remove($y) } }
    return @{ Started = $true; Removed = $ids; Errors = @(); Error = $null }
  }
}
function Read-Host([string]$Prompt) {
  $script:prompts.Add($Prompt)
  if ($script:answers.Count -gt 0) { return $script:answers.Dequeue() }
  return ''
}
function Get-NetFirewallApplicationFilter {
  [CmdletBinding()] param([string]$Program)
  foreach ($r in $script:fw) { [pscustomobject]@{ Program = $r.Program; RuleId = $r.Name } }
}
function Get-NetFirewallRule {
  [CmdletBinding()] param([Parameter(ValueFromPipeline = $true)]$InputObject, [string]$Name, [string]$Group)
  process { if ($InputObject) { $script:fw | Where-Object { $_.Name -eq $InputObject.RuleId } } }
}
function Start-Process { throw 'SAFETY: Start-Process called in the test process' }
function Remove-NetFirewallRule { throw 'SAFETY: Remove-NetFirewallRule called in the test process' }
function New-NetFirewallRule { throw 'SAFETY: New-NetFirewallRule called in the test process' }

function Run([scriptblock]$sb) {
  $rec = @(& $sb 6>&1)
  $info = @($rec | Where-Object { $_ -is [System.Management.Automation.InformationRecord] })
  [pscustomobject]@{ Ret = @($rec | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] }); Out = (@($info | ForEach-Object { [string]$_.MessageData }) -join "`n") }
}
function Reset-Run { $script:running = @{}; $script:answers.Clear(); $script:prompts.Clear(); $script:fwCalls.Clear(); $script:uacAccept = $true; $script:Silent = $false; $script:RemoveWorlds = $false; $script:FromCmd = $false }

# Snapshot of everything a refused / cancelled run must leave alone.
function Snap($i) { (Tree $i.Root) + '##' + (Names $i.Desktop) + '##' + (Names $i.Startup) + '##' + (Tree $i.Lad) + '##' + (($script:fw | ForEach-Object { $_.Name }) -join ',') }

# ------------------------------------------------------------------ A. refusals (something is running) and bad option combinations
$i = New-Install 'a'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Check ((Get-DataFolder) -eq [IO.Path]::Combine($i.Lad, 'MinecraftServerPanel') -and (Test-ScratchPath (Get-DesktopFolder)) -and (Test-ScratchPath (Get-StartupFolder))) 'A mocks in place: desktop, Startup and data folders are scratch folders'
Check ($RootDir -eq $i.Root -and $AppDir -eq $i.App) 'A dot-sourced from the fake install: root and app folder are the fake ones'
Fill-Rules $i
$before = Snap $i
foreach ($k in @('host', 'server', 'update', 'autoUpdate', 'restore', 'appUpdate', 'internet', 'playitd', 'panelMutex', 'panelProcess')) {
  Reset-Run; $Silent = $true; $script:running[$k] = $true
  $r = Run { Invoke-Uninstall }
  Check ($r.Ret[-1] -eq 1 -and (Snap $i) -eq $before -and $script:fwCalls.Count -eq 0 -and $r.Out.Contains('Kaldırma yapılmadı; hiçbir şey değiştirilmedi ve hiçbir şey durdurulmadı:')) ('A running ' + $k + ': refused (exit 1), nothing changed, no firewall step') $r.Out
}
Reset-Run; $Silent = $true; $script:running.panelProcess = $true; $script:running.server = $true
$r = Run { Invoke-Uninstall }
Check ($r.Out.Contains('Minecraft sunucusu çalışıyor') -and $r.Out.Contains('Sunucu Paneli açık') -and $r.Out.Contains('ServerPanel.exe')) 'A every blocking reason is listed, with what to do'
Reset-Run; $Silent = $true; $RemoveWorlds = $true
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 1 -and (Snap $i) -eq $before -and $r.Out.Contains('-Silent ile birlikte kullanılamaz')) 'A -Silent -RemoveWorlds: refused, nothing changed'
# cancelled at the first question (empty answer = No), also with an unknown answer first
Reset-Run; $script:answers.Enqueue('belki'); $script:answers.Enqueue('')
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 1 -and (Snap $i) -eq $before -and $script:prompts.Count -eq 2 -and $script:prompts[0] -ceq '  Kaldırılsın mı? (e/H)' -and $r.Out.Contains('İptal edildi; hiçbir şey değiştirilmedi.')) 'A interactive: unknown answer asked again, empty answer cancels; nothing changed' (($script:prompts -join ' | ') + ' || ' + $r.Out)
Check ($r.Out.Contains('Korunacaklar (silinmez):') -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'bedrock\worlds')) -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'bedrock\backups')) -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'java'))) 'A the plan names what is kept: bedrock\worlds, bedrock\backups, java\'
Check ($r.Out.Contains('bu kurulumun 4 güvenlik duvarı kuralı') -and $r.Out.Contains('renamed stop Ж, Sunucu Paneli, Sunucuyu Başlat, Minecraft Server Panel (phone)') -and $r.Out.Contains([IO.Path]::Combine($i.Lad, 'MinecraftServerPanel'))) 'A the plan lists 4 firewall rules, the 4 shortcuts of this install (even a renamed one) and the data folder' $r.Out

# ------------------------------------------------------------------ R. which rules and shortcuts belong to the install
$rules = @(Get-InstallFirewallRules $i.Root)
Check (((@($rules | ForEach-Object { $_.Id }) | Sort-Object) -join ',') -ceq $OwnIds) 'R firewall: own group, 2.x group and ungrouped rules of programs inside the install; not another group, not root2 (same prefix), not another drive' ((@($rules | ForEach-Object { $_.Id }) | Sort-Object) -join ',')
# Java Edition server rules (java\runtime\bin\java.exe, the panel's "Java Server - ..." rules) belong to the install too.
$script:fw.Add([pscustomobject]@{ Name = 'own-java'; DisplayName = 'Java Server - local network (TCP 25565)'; Group = 'Minecraft Server Panel'; Program = [IO.Path]::Combine($i.Root, 'java\runtime\bin\java.exe') })
$script:fw.Add([pscustomobject]@{ Name = 'other-java'; DisplayName = 'Java Server - local network (TCP 25565)'; Group = 'Minecraft Server Panel'; Program = ($i.Root + '2\java\runtime\bin\java.exe') })
# Bedrock players through Geyser: the same program, the same group (UDP and TCP 19132).
$script:fw.Add([pscustomobject]@{ Name = 'own-geyser-udp'; DisplayName = 'Java Server - Bedrock players via Geyser (UDP 19132)'; Group = 'Minecraft Server Panel'; Program = [IO.Path]::Combine($i.Root, 'java\runtime\bin\java.exe') })
$script:fw.Add([pscustomobject]@{ Name = 'own-geyser-tcp'; DisplayName = 'Java Server - Bedrock players via Geyser (TCP 19132)'; Group = 'Minecraft Server Panel'; Program = [IO.Path]::Combine($i.Root, 'java\runtime\bin\java.exe') })
$rulesJava = @(Get-InstallFirewallRules $i.Root)
Check (((@($rulesJava | ForEach-Object { $_.Id }) | Sort-Object) -join ',') -ceq ((@(($OwnIds + ',own-java,own-geyser-udp,own-geyser-tcp') -split ',') | Sort-Object) -join ',')) 'R firewall: the Java server''s rules (java\runtime\bin\java.exe inside the install, Geyser''s UDP/TCP 19132 too) are removed too; not another install''s' ((@($rulesJava | ForEach-Object { $_.Id }) | Sort-Object) -join ',')
Fill-Rules $i
$sc = @(Get-InstallShortcuts $i.Desktop $i.Root) | ForEach-Object { [IO.Path]::GetFileName($_) } | Sort-Object
Check ((@($sc) -join ',') -ceq 'renamed stop Ж.lnk,Sunucu Paneli.lnk,Sunucuyu Başlat.lnk') 'R desktop shortcuts matched by target (exe inside the install, or powershell -File with a script inside it); notepad, root2 exe and root2 script are not' (@($sc) -join ',')
Check ((Test-ShortcutBelongs @{ Target = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'; Arg = ('-File ' + $i.App + '\start.ps1') } $i.Root) -and -not (Test-ShortcutBelongs @{ Target = 'C:\Windows\notepad.exe'; Arg = ('"' + $i.App + '\start.ps1"') } $i.Root) -and -not (Test-ShortcutBelongs $null $i.Root)) 'R unquoted -File path matches; another program with an install path as argument does not'
Check ((Test-PathUnder ($i.Root + '\app') $i.Root) -and -not (Test-PathUnder ($i.Root + '2\app') $i.Root) -and (Test-PathUnder $i.Root ($i.Root + '\'))) 'R Test-PathUnder: inside / same prefix / trailing backslash'
$thrown = $null
try { Remove-Path ($i.Root + '2') @($i.Root) } catch { $thrown = $_.Exception.Message }
$thrown2 = $null
try { Remove-Path $i.Root @($i.Root) } catch { $thrown2 = $_.Exception.Message }
Check ($thrown -like 'SAFETY*' -and $thrown2 -like 'SAFETY*') 'R Remove-Path refuses a path outside the allowed folder and the folder itself'

# ------------------------------------------------------------------ B. default uninstall (-Silent, English): worlds and backups kept
$i = New-Install 'b' 'en'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Fill-Rules $i
$bedrockBefore = Tree ([IO.Path]::Combine($i.Root, 'bedrock'))
$javaBefore = Tree ([IO.Path]::Combine($i.Root, 'java'))
Reset-Run; $Silent = $true
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and $script:prompts.Count -eq 0) 'B -Silent: exit 0, no question' $r.Out
Check ($script:fwCalls.Count -eq 1 -and $script:fwCalls[0].Ids -ceq $OwnIds -and $script:fwCalls[0].Root -eq $i.Root) 'B one elevated firewall step, with exactly this install''s rules' (($script:fwCalls | ForEach-Object { $_.Ids }) -join ' / ')
Check (((@($script:fw | ForEach-Object { $_.Name }) | Sort-Object) -join ',') -ceq 'any,other-drive,other-prefix,user-group') 'B other rules are still there'
Check ((Names $i.Desktop) -ceq 'Notepad.lnk,Other install.lnk,Other script.lnk' -and (Names $i.Startup) -ceq 'Something else.lnk') 'B this install''s desktop and Startup shortcuts removed; others kept'
Check (-not [IO.Directory]::Exists([IO.Path]::Combine($i.Lad, 'MinecraftServerPanel')) -and [IO.File]::Exists([IO.Path]::Combine($i.Lad, 'Other App\keep.txt'))) 'B %LOCALAPPDATA%\MinecraftServerPanel removed; other app data kept'
Check (-not [IO.Directory]::Exists($i.App) -and -not [IO.File]::Exists([IO.Path]::Combine($i.Root, 'Uninstall.cmd'))) 'B app\ (with the map cache app\minimap) and Uninstall.cmd removed'
Check ((Tree ([IO.Path]::Combine($i.Root, 'bedrock'))) -ceq $bedrockBefore -and (Tree ([IO.Path]::Combine($i.Root, 'java'))) -ceq $javaBefore -and [IO.File]::Exists([IO.Path]::Combine($i.Root, 'benim notum.txt'))) 'B bedrock\ (server, worlds, backups) and java\ byte for byte unchanged; the user''s own file at the root kept'
Check ($r.Out.Contains('Uninstall complete.') -and $r.Out.Contains('Kept:') -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'bedrock') + ' (Minecraft server, worlds and backups)') -and $r.Out.Contains('Removed:') -and $r.Out.Contains('4 firewall rules')) 'B English summary: removed and kept lists' $r.Out
Check ($r.Out -cnotmatch '[çğıöşüÇĞİÖŞÜ]' -or ($r.Out -replace 'Sunucuyu Başlat|İkinci Dünya', '') -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'B no Turkish text in the English run (names of shortcuts and worlds aside)'
Check ($r.Out.Contains('Things to check:') -eq $false) 'B no warnings'

# ------------------------------------------------------------------ C. -FromCmd: Uninstall.cmd is left for itself to remove; UAC declined
$i = New-Install 'c'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Fill-Rules $i
Reset-Run; $Silent = $true; $FromCmd = $true; $script:uacAccept = $false
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and [IO.File]::Exists([IO.Path]::Combine($i.Root, 'Uninstall.cmd')) -and -not [IO.Directory]::Exists($i.App)) 'C -FromCmd: app\ removed, Uninstall.cmd left (it removes itself)'
Check ($script:fwCalls.Count -eq 1 -and $script:fw.Count -eq 8 -and $r.Out.Contains('Yönetici izni verilmedi; güvenlik duvarı kuralları silinmedi') -and $r.Out.Contains("Remove-NetFirewallRule -Group 'Minecraft Server Panel'")) 'C UAC declined: rules unchanged, warning with the manual command; the rest is still removed' $r.Out
# no rules at all: no prompt
$i = New-Install 'c2'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
$script:fw.Clear()
Reset-Run; $Silent = $true
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and $script:fwCalls.Count -eq 0 -and $r.Out.Contains('güvenlik duvarı kuralı yok')) 'C no rules of this install: no administrator prompt'

# ------------------------------------------------------------------ G. cloud sign-ins: signed out before the data folder goes
$i = New-Install 'g'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
$cloud = [IO.Path]::Combine($i.Lad, 'MinecraftServerPanel\cloud')
Check ($null -eq (Invoke-CloudSignOutAll $i.App $cloud)) 'G no sign-in: nothing to do, the panel program is not started'
Write-Text ([IO.Path]::Combine($cloud, 'google.token')) 'x'
$real = Invoke-CloudSignOutAll $i.App $cloud
Check ($real -and -not $real.Done -and $real.Error) 'G the panel program cannot run (a fake exe here): not done, with the reason' $(if ($real) { $real.Error })
$script:cloudCalls = New-Object System.Collections.Generic.List[string]
$script:cloudResult = @{ Done = $true; Error = $null }
Set-Item -Path function:script:Invoke-CloudSignOutAll -Value {
  param([string]$app, [string]$cloudDir)
  $script:cloudCalls.Add($app + '|' + $cloudDir + '|' + [IO.File]::Exists([IO.Path]::Combine($cloudDir, 'google.token')) + '|' + [IO.File]::Exists([IO.Path]::Combine($app, 'ServerPanel.exe')))
  return $script:cloudResult
}
Reset-Run; $Silent = $true
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and $script:cloudCalls.Count -eq 1 -and $script:cloudCalls[0] -ceq ($i.App + '|' + $cloud + '|True|True') -and -not [IO.Directory]::Exists($cloud)) 'G signed in: sign-out first (token and panel program still there), then the data folder is removed' (($script:cloudCalls -join ' / ') + ' || ' + $r.Out)
Check ($r.Out.Contains('stay in the cloud') -or $r.Out.Contains('bulutta kalır')) 'G the plan and the summary say uploaded backups stay in the cloud' $r.Out
$i = New-Install 'g2'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Set-Item -Path function:script:Invoke-CloudSignOutAll -Value { param([string]$app, [string]$cloudDir) $script:cloudCalls.Add('g2'); return @{ Done = $false; Error = 'timeout' } }
Write-Text ([IO.Path]::Combine($i.Lad, 'MinecraftServerPanel\cloud\onedrive.token')) 'x'
Reset-Run; $Silent = $true
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and $r.Out.Contains('account.live.com/consent/Manage') -and $r.Out.Contains('timeout') -and -not [IO.Directory]::Exists([IO.Path]::Combine($i.Lad, 'MinecraftServerPanel'))) 'G sign-out failed: a warning with where to remove the access; the rest is still removed' $r.Out

# ------------------------------------------------------------------ D. -RemoveWorlds (interactive)
# D1: yes, then any answer but the word -> worlds kept
$i = New-Install 'd1'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Fill-Rules $i
$bedrockBefore = Tree ([IO.Path]::Combine($i.Root, 'bedrock'))
Reset-Run; $RemoveWorlds = $true; $script:answers.Enqueue('e'); $script:answers.Enqueue('evet')
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and $script:prompts.Count -eq 2 -and $script:prompts[1] -ceq '  Dünyaları ve yedekleri de silmek için "sil" yazın (başka her yanıt onları korur)') 'D1 second, explicit question asked' ($script:prompts -join ' | ')
Check ($r.Out.Contains('DİKKAT: şu klasörler KALICI olarak silinecek (geri alınamaz):') -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'bedrock\worlds') + ' (dünyalar)') -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'bedrock\backups') + ' (yedekler)') -and $r.Out.Contains([IO.Path]::Combine($i.Root, 'java'))) 'D1 the second question names bedrock\worlds, bedrock\backups, bedrock\ and java\' $r.Out
Check ((Tree ([IO.Path]::Combine($i.Root, 'bedrock'))) -ceq $bedrockBefore -and [IO.Directory]::Exists([IO.Path]::Combine($i.Root, 'java')) -and -not [IO.Directory]::Exists($i.App) -and $r.Out.Contains('Dünyalar ve yedekler korunacak.') -and $r.Out.Contains('Korunanlar:')) 'D1 "evet" is not the word: worlds, backups and java\ kept, the rest uninstalled, summary says kept'
# D2: English, yes + "DELETE" -> bedrock\ and java\ removed, root folder and the user's file stay
$i = New-Install 'd2' 'en'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Fill-Rules $i
Reset-Run; $RemoveWorlds = $true; $script:answers.Enqueue('y'); $script:answers.Enqueue(' DELETE ')
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 0 -and -not [IO.Directory]::Exists([IO.Path]::Combine($i.Root, 'bedrock')) -and -not [IO.Directory]::Exists([IO.Path]::Combine($i.Root, 'java')) -and -not [IO.Directory]::Exists($i.App) -and [IO.File]::Exists([IO.Path]::Combine($i.Root, 'benim notum.txt'))) 'D2 confirmed with the word: bedrock\ and java\ removed too; the user''s own file at the root kept'
Check ($r.Out.Contains('   - ' + [IO.Path]::Combine($i.Root, 'bedrock')) -and $r.Out.Contains('   - ' + [IO.Path]::Combine($i.Root, 'java')) -and -not $r.Out.Contains('Kept:')) 'D2 summary lists bedrock\ and java\ as removed' $r.Out
# D3: declined at the first question with -RemoveWorlds: nothing changed, second question never asked
$i = New-Install 'd3'
$script:inst = $i
. ([IO.Path]::Combine($i.App, 'uninstall.ps1'))
Apply-Mocks
Fill-Rules $i
$before = Snap $i
Reset-Run; $RemoveWorlds = $true; $script:answers.Enqueue('h'); $script:answers.Enqueue('sil')
$r = Run { Invoke-Uninstall }
Check ($r.Ret[-1] -eq 1 -and $script:prompts.Count -eq 1 -and (Snap $i) -eq $before) 'D3 "no" to the first question: the world question is never asked, nothing changed'

# ------------------------------------------------------------------ F. the generated elevated script (child powershell.exe, mocked cmdlets on a JSON file)
$i = New-Install 'f'
$fwFile = [IO.Path]::Combine($W, 'f-rules.json')
$ruleList = @(
  @{ Name = 'own'; Group = 'Minecraft Server Panel'; Program = [IO.Path]::Combine($i.Root, 'bedrock\bedrock_server.exe') },
  @{ Name = 'legacy'; Group = 'Minecraft Sunucu Paneli'; Program = [IO.Path]::Combine($i.Root, 'app\ServerPanel.exe') },
  @{ Name = 'none'; Group = ''; Program = '%MSP_TEST_FW_ROOT%\bedrock\bedrock_server.exe' },   # set below; the child inherits it
  @{ Name = 'moved'; Group = 'Minecraft Server Panel'; Program = ($i.Root + '2\bedrock\bedrock_server.exe') },
  @{ Name = 'regrouped'; Group = 'My rules'; Program = [IO.Path]::Combine($i.Root, 'bedrock\bedrock_server.exe') },
  @{ Name = 'untouched'; Group = 'Minecraft Server Panel'; Program = 'D:\x\bedrock_server.exe' }
)
Write-Text $fwFile (ConvertTo-Json @($ruleList) -Depth 3)
$resultFile = [IO.Path]::Combine($W, 'f-result.txt')
$scriptText = Get-FirewallRemovalScript @('own', 'legacy', 'none', 'moved', 'regrouped', 'missing') $i.Root $resultFile
$mocks = @'
$ErrorActionPreference = 'Stop'
$fwFile = '<FW>'
function Load { ConvertFrom-Json ([IO.File]::ReadAllText($fwFile)) | ForEach-Object { $_ } }   # PS 5.1 emits a JSON array as one object
function Get-NetFirewallRule { param([string]$Name, $ErrorAction) @(Load | Where-Object { $_.Name -eq $Name }) }
function Get-NetFirewallApplicationFilter { param([Parameter(ValueFromPipeline = $true)]$r) process { [pscustomobject]@{ Program = $r.Program } } }
function Remove-NetFirewallRule { param([Parameter(ValueFromPipeline = $true)]$r) process { $l = @(Load | Where-Object { $_.Name -ne $r.Name }); [IO.File]::WriteAllText($fwFile, (ConvertTo-Json @($l) -Depth 3)) } }
function New-NetFirewallRule { throw 'not allowed' }
function Set-NetConnectionProfile { throw 'not allowed' }
'@
$child = [IO.Path]::Combine($W, 'f-child.ps1')
[IO.File]::WriteAllText($child, ($mocks.Replace('<FW>', $fwFile) + "`r`n" + $scriptText), (New-Object Text.UTF8Encoding($true)))
$env:MSP_TEST_FW_ROOT = $i.Root   # not %SystemDrive%: on CI the work folder is on another drive
$out = & (Join-Path $PSHOME 'powershell.exe') -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $child 2>&1
Remove-Item Env:MSP_TEST_FW_ROOT
$code = $LASTEXITCODE
$left = (@(ConvertFrom-Json ([IO.File]::ReadAllText($fwFile)) | ForEach-Object { $_.Name }) | Sort-Object) -join ','
$res = @(); if ([IO.File]::Exists($resultFile)) { $res = @([IO.File]::ReadAllLines($resultFile)) }
Check ($code -eq 0 -and $left -ceq 'moved,regrouped,untouched' -and ($res -join ',') -ceq 'removed own,removed legacy,removed none') 'F elevated script: removes only the listed rules whose program is (still) inside the install and whose group is the app''s, the 2.x one or none (env vars expanded); a missing id is skipped' ($left + ' || ' + ($res -join ',') + ' || ' + ($out -join ' '))
Check (-not $scriptText.Contains($i.Root) -and $scriptText.Contains('FromBase64String')) 'F paths are embedded as Base64 (no quoting problems)'

# ------------------------------------------------------------------ E. end to end: Uninstall.cmd -Silent on a fake install (patched copies)
$i = New-Install 'e kurulum'
$um = 'Local\MSP-Test-Uninstall-' + [Guid]::NewGuid().ToString('N').Substring(0, 10)
$cp = [IO.Path]::Combine($i.App, 'common.ps1')
$ct2 = [IO.File]::ReadAllText($cp, [Text.Encoding]::UTF8)
$patches = [ordered]@{
  "'Local\MinecraftServerPanel.Host'" = "'$um.Host'"; "'Local\MinecraftServerPanel.Update'" = "'$um.Update'"; "'Local\MinecraftServerPanel.Restore'" = "'$um.Restore'"
  "'Local\MinecraftServerPanel.Panel'" = "'$um.Panel'"; "'Local\MinecraftServerPanel.Internet'" = "'$um.Internet'"
}
foreach ($k in $patches.Keys) { if (-not $ct2.Contains($k)) { throw ('patch anchor missing in common.ps1: ' + $k) }; $ct2 = $ct2.Replace($k, $patches[$k]) }
[IO.File]::WriteAllText($cp, $ct2, (New-Object Text.UTF8Encoding($true)))
$up = [IO.Path]::Combine($i.App, 'uninstall.ps1')
$ut = [IO.File]::ReadAllText($up, [Text.Encoding]::UTF8)
$upatches = [ordered]@{
  "function Get-DesktopFolder { [Environment]::GetFolderPath('Desktop') }" = ("function Get-DesktopFolder { '" + $i.Desktop + "' }")
  "function Get-StartupFolder { [Environment]::GetFolderPath('Startup') }" = ("function Get-StartupFolder { '" + $i.Startup + "' }")
  "function Get-DataFolder { [IO.Path]::Combine(`$LocalAppData, `$DataFolderName) }" = ("function Get-DataFolder { '" + [IO.Path]::Combine($i.Lad, 'MinecraftServerPanel') + "' }")
  "function Get-InstallFirewallRules([string]`$root) {" = "function Get-InstallFirewallRules([string]`$root) { return , @()`r`n"
}
foreach ($k in $upatches.Keys) { if (-not $ut.Contains($k)) { throw ('patch anchor missing in uninstall.ps1: ' + $k) }; $ut = $ut.Replace($k, $upatches[$k]) }
if ($ut.Contains("GetFolderPath('Desktop')") -or $ut.Contains("GetFolderPath('Startup')") -or $ut.Contains('Combine($LocalAppData')) { throw 'SAFETY: patched uninstall.ps1 still points at real folders' }
[IO.File]::WriteAllText($up, $ut, (New-Object Text.UTF8Encoding($true)))
$bedrockBefore = Tree ([IO.Path]::Combine($i.Root, 'bedrock'))
$cmdOut = & cmd.exe /c ('"' + [IO.Path]::Combine($i.Root, 'Uninstall.cmd') + '" -Silent') 2>&1
Check (-not [IO.Directory]::Exists($i.App) -and -not [IO.File]::Exists([IO.Path]::Combine($i.Root, 'Uninstall.cmd'))) 'E Uninstall.cmd: the running script removed its own app\ folder, then Uninstall.cmd removed itself' (($cmdOut | ForEach-Object { [string]$_ }) -join ' | ')
Check ((Tree ([IO.Path]::Combine($i.Root, 'bedrock'))) -ceq $bedrockBefore -and [IO.Directory]::Exists([IO.Path]::Combine($i.Root, 'java')) -and (Names $i.Desktop) -ceq 'Notepad.lnk,Other install.lnk,Other script.lnk' -and -not [IO.Directory]::Exists([IO.Path]::Combine($i.Lad, 'MinecraftServerPanel'))) 'E end to end: shortcuts and data removed, bedrock\ and java\ kept'
Check (-not (($cmdOut | ForEach-Object { [string]$_ }) -join ' ').Contains('cannot be found')) 'E no "batch file cannot be found" message'
# Uninstall.cmd without app\uninstall.ps1: message, nothing else
$cmdOut2 = 'x' | & cmd.exe /c ('"' + [IO.Path]::Combine($W, 'c\Uninstall.cmd') + '"') 2>&1
Check ((($cmdOut2 | ForEach-Object { [string]$_ }) -join ' ').Contains('not found') -and [IO.File]::Exists([IO.Path]::Combine($W, 'c\Uninstall.cmd'))) 'E Uninstall.cmd in a folder without app\uninstall.ps1: explains and keeps itself'

# ------------------------------------------------------------------ Z. live guards
Check ([IO.Directory]::Exists($RealLad) -eq $RealLadBefore) 'Z real %LOCALAPPDATA%\MinecraftServerPanel untouched'
Check ((Lnk-Listing ([Environment]::GetFolderPath('Desktop'))) -ceq $RealDesktopBefore -and (Lnk-Listing ([Environment]::GetFolderPath('Startup'))) -ceq $RealStartupBefore) 'Z real Desktop and Startup *.lnk unchanged (listing only)'
Write-Host ''
Write-Host ('RESULT: ' + $script:elapsed + ' passed, ' + $script:restLeft + ' failed')

# Tests for setup.ps1 (Minecraft Server Panel, v3 rename: kurulum.ps1 -> setup.ps1, _yonetim -> app, ...).
# Ported from the 2.1 setup tests (2.1 baseline: 298 tests). Every assertion of the original is
# kept; names (functions, variables, parameters, files, folders, JSON keys, internal values, shortcut / firewall names)
# follow the v3 rename map and the code as it is now. Extra checks: old parameter names as [Alias()] (decision 7),
# fixed English firewall rule names (decision 2), and section Q compares the Turkish output with BOTH the 2.1 installer
# (git HEAD, v21\kurulum.ps1, no filter) and the 2.0 one (orijinal\kurulum.ps1, with the original 2.1 filter); the only
# differences allowed there are the renamed file / folder / script / option / group / flag names listed in $QRenames.
# The real installer is dot-sourced (it then only defines its functions). Everything that could change the system is
# mocked: no install runs, no UAC prompt, no firewall rule or network profile change, no desktop shortcut (section N uses
# fake .lnk files in this scratch folder), no URL is opened, no live process is started or stopped. The only processes
# started are copies of probe\ServerPanel.exe (a 3-second logger, no network), powershell.exe running fake build.ps1
# files / a scratch copy of the real build.ps1, and (section P) setup.ps1 itself with -Folder (or its alias -Klasor)
# pointing at a refused [ ] folder, which stops in step 1.
# SAFETY: the installer's default folder ($DefaultFolder, C:\mcserver) is replaced by a scratch path right after
# dot-sourcing (also in every child scope that dot-sources an installer: $DefaultFolder and the 2.x $VarsayilanKlasor),
# and every mocked step that writes refuses a target outside this scratch folder.
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
# Paths (tests\test-paths.ps1): the code under test is this repository; everything is written below the scratch work folder
# $S (outside the repository). The 2.0 and 2.1 installers come from git history; the pre-ku-r1 installer is a fixture file.
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
$S = Get-TestWorkDir 'setup'
$Work0 = $RepoRoot
$HistV20 = Get-HistoryTree $HistoryV20Review
$HistV21 = Get-HistoryTree $HistoryV21
# probe\ServerPanel.exe: built here from probe\Probe.cs (a 3-second logger, no network).
[void][IO.Directory]::CreateDirectory([IO.Path]::Combine($S, 'probe'))
& ([IO.Path]::Combine($env:WINDIR, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')) /nologo /target:winexe /r:System.Windows.Forms.dll ('/out:' + [IO.Path]::Combine($S, 'probe\ServerPanel.exe')) ([IO.Path]::Combine($PSScriptRoot, 'probe\Probe.cs')) | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'probe\Probe.cs did not compile' }
$SetupScript = [IO.Path]::Combine($Work0, 'setup.ps1')
$QRepo = $Work0
$OriginalScript = [IO.Path]::Combine($HistV20, 'kurulum.ps1')   # kurulum.ps1 2.0 (+ review fixes, git history), for section Q0
$V21Script = [IO.Path]::Combine($HistV21, 'kurulum.ps1')             # kurulum.ps1 2.1 (git history), for section Q
$V21Common = [IO.Path]::Combine($HistV21, '_yonetim\ortak.ps1')      # ortak.ps1 2.1 (git history), the 2.1 settings writer
$Common = [IO.Path]::Combine($Work0, 'app\common.ps1')
$CmdPath = [IO.Path]::Combine($Work0, 'Setup.cmd')
$BeforeScript = [IO.Path]::Combine($PSScriptRoot, 'fixtures\before-r1\kurulum.ps1')     # kurulum.ps1 before round ku-r1 (control runs only; 2.x names; not in git history)
$ReadmeTr = [IO.Path]::Combine($Work0, 'README.tr.md')     # Turkish README (the earlier checks)
$ReadmeEn = [IO.Path]::Combine($Work0, 'README.md')
$Probe = [IO.Path]::Combine($S, 'probe\ServerPanel.exe')
$work = [IO.Path]::Combine($S, 'work')
foreach ($f in @($SetupScript, $OriginalScript, $V21Script, $V21Common, $Common, $CmdPath, $BeforeScript, $ReadmeTr, $ReadmeEn, $Probe)) { if (-not [IO.File]::Exists($f)) { throw ('missing input: ' + $f) } }
if (-not $work.StartsWith($S + '\')) { throw 'SAFETY: work folder' }
Set-Location -LiteralPath $S
if ([IO.Directory]::Exists($work)) { [IO.Directory]::Delete($work, $true) }
[void][IO.Directory]::CreateDirectory($work)

$script:elapsed = 0; $script:restLeft = 0
function Check([bool]$cond, [string]$itemName, [string]$detailText) {
  if ($cond) { $script:elapsed++; Write-Host ('PASS  ' + $itemName) }
  else { $script:restLeft++; Write-Host ('FAIL  ' + $itemName + $(if ($detailText) { '  >> ' + $detailText } else { '' })) -ForegroundColor Red }
}

# ------------------------------------------------------------------ 0. static checks
$t = $null; $e = $null
[void][Management.Automation.Language.Parser]::ParseFile($SetupScript, [ref]$t, [ref]$e)
Check (@($e).Count -eq 0) '0 setup.ps1 parses with 0 errors (PowerShell 5.1)' (($e | ForEach-Object { $_.Message }) -join '; ')
$b = [IO.File]::ReadAllBytes($SetupScript)
Check ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) '0 setup.ps1 keeps its UTF-8 BOM'
$textValue = [IO.File]::ReadAllText($SetupScript, [Text.Encoding]::UTF8)
Check (-not [regex]::IsMatch($textValue, '[^\r]\n')) '0 setup.ps1 has CRLF line endings only'
# Code lines only (comments mention Start-Process too).
$codeText = @(($textValue -split "`r`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
$spCount = [regex]::Matches($codeText, 'Start-Process\s').Count
$wdValues = @([regex]::Matches($codeText, '-WorkingDirectory\s+([^\s;)]+)') | ForEach-Object { $_.Groups[1].Value })
Check ($spCount -eq 3 -and $wdValues.Count -eq 3 -and @($wdValues | Where-Object { $_ -ne '$env:SystemRoot' }).Count -eq 0) '0 every Start-Process (3) passes -WorkingDirectory $env:SystemRoot; none uses the install folder (ku-3, ku-r1)' ('Start-Process: ' + $spCount + ', -WorkingDirectory: ' + ($wdValues -join ', '))
Check ($codeText.Contains('try { Start-Process $EulaUrl -WorkingDirectory $env:SystemRoot; Start-Process $PrivacyUrl -WorkingDirectory $env:SystemRoot }') -and
         $codeText.Contains('$p = Start-Process -FilePath $PsExe -ArgumentList @(''-NoProfile'', ''-NonInteractive'', ''-ExecutionPolicy'', ''Bypass'', ''-EncodedCommand'', $encoded) -Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -PassThru')) '0 the two call sites still start exactly the same targets (EULA/privacy URLs; elevated powershell.exe -EncodedCommand) (ku-r1)'
Check ($textValue.Contains('Read-YesNo (Get-SetupText ''Bu ağ "Özel" yapılsın mı?'' ''Switch this network to "Private"?'') $false)')) '0 Public->Private question defaults to No in both languages (ku-6)'
# Decision 7: the 2.x parameter names are accepted as aliases (checked here on the parsed script; section P runs them).
$parameterList = (Get-Command -Name $SetupScript).Parameters
$aliasTable = [ordered]@{ Language = 'Dil'; Folder = 'Klasor'; Silent = 'Sessiz'; AcceptEula = 'EulaKabul'; SkipServerDownload = 'SunucuIndirme'; SkipFirewall = 'GuvenlikDuvariAtla'; SkipShortcuts = 'KisayolAtla' }
$aliasMissing = @($aliasTable.Keys | Where-Object { -not $parameterList.ContainsKey($_) -or @($parameterList[$_].Aliases) -notcontains $aliasTable[$_] } | ForEach-Object { $_ + '/' + $aliasTable[$_] })
Check ($aliasMissing.Count -eq 0) '0 decision 7: every 2.x parameter name is an [Alias()] of its new parameter (-Dil, -Klasor, -Sessiz, -EulaKabul, -SunucuIndirme, -GuvenlikDuvariAtla, -KisayolAtla)' ($aliasMissing -join ', ')
$switchList = @('Silent', 'AcceptEula', 'SkipServerDownload', 'SkipFirewall', 'SkipShortcuts')
Check (@($switchList | Where-Object { $parameterList[$_].ParameterType -ne [System.Management.Automation.SwitchParameter] }).Count -eq 0 -and $parameterList['Language'].ParameterType -eq [string] -and $parameterList['Folder'].ParameterType -eq [string]) '0 parameter types unchanged (5 switches, -Language and -Folder strings)'

. $SetupScript
Check ($null -ne (Get-Command Start-PanelProcess -CommandType Function -ErrorAction SilentlyContinue)) '0 dot-sourcing only defines the functions'
$fileList = Get-AppFileList
$versionFile = ([IO.File]::ReadAllText([IO.Path]::Combine($Work0, 'app\VERSION'))).Trim()
$BannerVersion = $versionFile -replace '\.[0-9]+$', ''    # X.Y shown in the setup banner (the checks below use it instead of a fixed number)
Check ($versionFile -cmatch '^[0-9]+\.[0-9]+\.[0-9]+$' -and $Version -ceq ($versionFile -replace '\.[0-9]+$', '') -and $BannerVersion -ceq $Version -and $LayoutVersion -ceq '3.0') '0 setup.ps1 banner version = X.Y of app\VERSION; the 2.x migration texts keep the layout version 3.0' ($Version + ' / ' + $versionFile)
Check ($RequiredFiles -ccontains 'VERSION' -and $fileList -ccontains 'VERSION' -and @($fileList | Where-Object { $_ -like '*.json' -or $_ -like '*.exe' }).Count -eq 0) '0 app\VERSION is a required file and is in the copied app file list (no runtime data)' ($fileList -join ', ')
$RealSelectFolder = ${function:Select-InstallFolder}    # section E mocks it; section K restores the real one
$RealShortcuts = ${function:New-Shortcuts}; $RealFw = ${function:Invoke-FirewallStep}; $RealEula = ${function:Confirm-Eula}
# 3.0 migration hooks: %LOCALAPPDATA%, the desktop and the Startup folder are scratch folders for the whole run, and the
# 2.x firewall rules of an installation come from $script:oldRules (root -> program paths) instead of Get-NetFirewallRule.
$TestLad = [IO.Path]::Combine($work, 'localappdata'); $TestDesktop = [IO.Path]::Combine($work, 'masaustu'); $TestStart = [IO.Path]::Combine($work, 'baslangic')
foreach ($k in @($TestLad, $TestDesktop, $TestStart)) { [void][IO.Directory]::CreateDirectory($k) }
$script:MigrationLocalAppData = $TestLad
function Get-DesktopFolder { $TestDesktop }
function Get-StartupFolder { $TestStart }
$script:oldRules = @{}
function Get-LegacyFirewallPrograms([string]$root) { @($script:oldRules[$root] | Where-Object { $_ }) }
# -Language carries [ValidateSet('tr','en')] after dot-sourcing; replace it with a plain variable so tests can set and clear it.
Remove-Variable -Name Language -Scope Script -Force -ErrorAction SilentlyContinue
$script:Language = $null
# SAFETY: a code path that falls back to the default install folder (e.g. -Silent without -Folder with the real
# Select-InstallFolder) must never reach a real install: the default is a scratch path for the whole run.
$SafeDefault = [IO.Path]::Combine($work, 'varsayilan-klasor-yok')
$DefaultFolder = $SafeDefault
function Test-ScratchPath([string]$pathValue) { $pathValue -and [IO.Path]::GetFullPath($pathValue).StartsWith($S + '\', [StringComparison]::OrdinalIgnoreCase) }
if (-not (Test-ScratchPath $DefaultFolder)) { throw 'SAFETY: default folder is not in the scratch folder' }

# Runs a scriptblock and separates its pipeline output from its Write-Host lines (information stream).
function Invoke-Captured([scriptblock]$sb) {
  $recordList = @(& $sb 6>&1)
  $returned = @($recordList | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
  $infoRecords = @($recordList | Where-Object { $_ -is [System.Management.Automation.InformationRecord] })
  $printed = @($infoRecords | ForEach-Object { [string]$_.MessageData }) -join "`n"
  return [pscustomobject]@{ Returned = $returned; Printed = $printed; Records = $infoRecords }
}
function Get-LineColor($r, [string]$parca) {
  foreach ($k in $r.Records) { if (([string]$k.MessageData).Contains($parca)) { return [string]$k.MessageData.ForegroundColor } }
  return $null
}

# Console prompts: answers come from a queue (empty answer = Enter); every prompt text is recorded.
$script:replies = New-Object System.Collections.Generic.Queue[string]
$script:promptList = New-Object System.Collections.Generic.List[string]
function Read-Host([string]$Prompt) {
  $script:promptList.Add($Prompt)
  if ($script:replies.Count -gt 0) { $v = $script:replies.Dequeue(); if ($v -eq '<NULL>') { return $null }; return $v }
  return ''
}
# The elevated step is always mocked: records what it would do, never starts a process.
$script:uacCallLog = New-Object System.Collections.Generic.List[object]
$script:uacAccepted = $true
$script:fwStatus = @{}
$script:commonNets = @()
function Invoke-FirewallScript($targets, [int[]]$interfaces, [string[]]$legacyPrograms, [string[]]$legacyAnyGroup) {
  $script:uacCallLog.Add([pscustomobject]@{ TargetNames = @(@($targets) | ForEach-Object { $_.Name }); Interfaces = @($interfaces); Eski = @($legacyPrograms | Where-Object { $_ }); Ungrouped = @($legacyAnyGroup | Where-Object { $_ }) })
  if (-not $script:uacAccepted) {
    return [pscustomobject]@{ Started = $false; Code = $null; Messages = @(); Error = 'The operation was canceled by the user. (taklit)' }
  }
  foreach ($h in @($targets)) { $script:fwStatus[$h.Program] = 'done' }
  if (@($interfaces).Count -gt 0) { $script:commonNets = @() }
  if (@($legacyPrograms | Where-Object { $_ }).Count -gt 0 -and -not $script:oldStays) { foreach ($k in @($script:oldRules.Keys)) { $script:oldRules[$k] = @() } }
  return [pscustomobject]@{ Started = $true; Code = 0; Messages = @('rules (taklit)'); Error = $null }
}

# ------------------------------------------------------------------ C. firewall step with mocked firewall state
function Get-FirewallState([string]$program, $rules) {
  $d = $script:fwStatus[$program]
  if ($d -eq 'ERROR') { throw 'okuma hatası (taklit)' }
  if (-not $d) { return 'missing' }
  return $d
}
function Get-PublicNetworks { @($script:commonNets) }
$cafe = [pscustomobject]@{ Name = 'KafeWiFi'; InterfaceAlias = 'Wi-Fi'; InterfaceIndex = 17; NetworkCategory = 'Public' }

# Fake installation. Layout 'yeni' = v3 (app\common.ps1, app\management-settings.json), 'eski' = 2.x (_yonetim\ortak.ps1,
# _yonetim\yonetim-ayarlari.json), 'ikisi' = both (only for section Q, where the 2.x and the v3 installer read the same folder).
function New-InstallFolder([string]$itemName, [bool]$updateInfo, [bool]$phoneOn, [string]$layout = 'yeni') {
  $kok = [IO.Path]::Combine($work, $itemName)
  if (-not (Test-ScratchPath $kok)) { throw 'SAFETY: fixture' }
  if ($layout -ne 'eski') {
    $appFolder = [IO.Path]::Combine($kok, 'app')
    [void][IO.Directory]::CreateDirectory($appFolder)
    if ($updateInfo) { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'common.ps1'), '# sahte', (New-Object Text.UTF8Encoding($true))) }
    if ($phoneOn) { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'management-settings.json'), '{"PhoneAccess":true,"PinHash":"pbkdf2$1$QQ==$QQ=="}') }
    else { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'management-settings.json'), '{"PhoneAccess":false,"PinHash":null}') }
  }
  if ($layout -ne 'yeni') {
    $appFolder = [IO.Path]::Combine($kok, '_yonetim')
    [void][IO.Directory]::CreateDirectory($appFolder)
    if ($updateInfo) { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'ortak.ps1'), '# sahte', (New-Object Text.UTF8Encoding($true))) }
    if ($phoneOn) { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'yonetim-ayarlari.json'), '{"TelefonErisimi":true,"PinOzet":"pbkdf2$1$QQ==$QQ=="}') }
    else { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'yonetim-ayarlari.json'), '{"TelefonErisimi":false,"PinOzet":null}') }
  }
  # The server sits in bedrock\ in 3.0 and at the root in 2.x ('ikisi': both).
  if ($updateInfo -and $layout -ne 'eski') { [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($kok, 'bedrock')); [IO.File]::WriteAllText([IO.Path]::Combine($kok, 'bedrock\bedrock_server.exe'), 'sahte') }
  if ($updateInfo -and $layout -ne 'yeni') { [IO.File]::WriteAllText([IO.Path]::Combine($kok, 'bedrock_server.exe'), 'sahte') }
  return $kok
}
$currentOne = New-InstallFolder 'guncel' $true $false
$withPhone = New-InstallFolder 'telefonlu' $true $true
$newOne = [IO.Path]::Combine($work, 'yeni')    # does not exist yet: fresh install, no settings file
function Get-BdsPath([string]$k) { [IO.Path]::Combine($k, 'bedrock\bedrock_server.exe') }
function Get-PanelPath([string]$k) { [IO.Path]::Combine($k, 'app\ServerPanel.exe') }

function Sifirla {
  $script:warnings.Clear(); $script:uacCallLog.Clear(); $script:promptList.Clear(); $script:replies.Clear()
  $script:uacAccepted = $true; $script:commonNets = @(); $script:fwStatus = @{}
  $script:Silent = $false; $script:SkipFirewall = $false
  $script:serverRulesOk = $null
  $script:oldRules = @{}; $script:oldStays = $false
}
function Get-UacText { ($script:uacCallLog | ForEach-Object { ($_.TargetNames -join '+') + '/' + ($_.Interfaces -join ',') }) -join ' | ' }

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'equivalent'
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($script:uacCallLog.Count -eq 0 -and $r.Returned.Count -eq 1 -and $r.Returned[0] -eq 'ready' -and $script:warnings.Count -eq 0) 'C1 update, phone off, server rules equivalent, panel rules missing: no UAC, ready, no warning' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Check ($script:serverRulesOk -eq $true) 'C1 server rules flagged as present'
Check ($r.Printed -like '*Panel: kurallar şimdi gerekmiyor*' -and $r.Printed -notlike '*Panelin telefondan açılabilmesi için*') 'C1 panel deferral line instead of "kural eklenmesi gerekiyor"'

Sifirla
$r = Invoke-Captured { Invoke-FirewallStep $newOne }
Check ((Get-UacText) -eq 'Minecraft sunucusu+Panel/') 'C2 fresh install: ONE UAC prompt covering server and panel rules (§11.5)' (Get-UacText)
Check ($r.Returned.Count -eq 1 -and $r.Returned[0] -eq 'ready' -and $script:serverRulesOk -eq $true) 'C2 fresh install accepted: ready, server rules present' ($r.Returned -join ',')

Sifirla
$script:uacAccepted = $false
$r = Invoke-Captured { Invoke-FirewallStep $newOne }
Check ((Get-UacText) -eq 'Minecraft sunucusu+Panel/' -and $r.Returned[0] -eq 'notDone' -and $script:serverRulesOk -eq $false) 'C3 fresh install declined: notDone, server rules flagged missing (first-start advice stays)' ((Get-UacText) + ' / ' + ($r.Returned -join ','))

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'missing'
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ((Get-UacText) -eq 'Minecraft sunucusu+Panel/' -and $r.Returned[0] -eq 'ready') 'C4 update, phone off, server rules missing: panel rules ride along on the same prompt' (Get-UacText)

Sifirla
$script:fwStatus[(Get-BdsPath $withPhone)] = 'equivalent'
$script:uacAccepted = $false
$r = Invoke-Captured { Invoke-FirewallStep $withPhone }
Check ((Get-UacText) -eq 'Panel/') 'C5 update, phone access ON (app\management-settings.json PhoneAccess), panel rules missing: panel is required, UAC for panel only' (Get-UacText)
Check ($r.Returned[0] -eq 'notDone' -and $script:serverRulesOk -eq $true) 'C5 declined: notDone, but server rules still flagged present (no misleading first-start advice)' ($r.Returned -join ',')

Sifirla
$script:fwStatus[(Get-BdsPath $withPhone)] = 'done'; $script:fwStatus[(Get-PanelPath $withPhone)] = 'done'
$r = Invoke-Captured { Invoke-FirewallStep $withPhone }
Check ($script:uacCallLog.Count -eq 0 -and $r.Returned[0] -eq 'ready' -and $r.Printed -notlike '*şimdi gerekmiyor*') 'C6 everything present: ready, no UAC, no deferral line'

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'done'
$script:commonNets = @($cafe)
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
$question = @($script:promptList | Where-Object { $_ -like '*"Özel" yapılsın mı?*' })
Check ($question.Count -eq 1 -and $question[0].EndsWith('(e/H)')) 'C7 Public network: question shows (e/H) (ku-6)' ($script:promptList -join ' | ')
Check ($script:uacCallLog.Count -eq 0 -and $r.Returned[0] -eq 'partial') 'C7 Enter keeps the network Public: no UAC, partial (ku-6)' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Check (@($script:warnings | Where-Object { $_ -like 'Ağ profili Ortak bırakıldı*' }).Count -eq 1) 'C7 warning "Ağ profili Ortak bırakıldı" recorded'
Check ((Get-LineColor $r 'Kafe, okul, otel') -eq 'Yellow') 'C7 "Kafe, okul, otel" caution printed in yellow' (Get-LineColor $r 'Kafe, okul, otel')
Check ($script:serverRulesOk -eq $true) 'C7 server rules flagged present (no first-start advice for partial)'

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'done'
$script:commonNets = @($cafe)
$script:replies.Enqueue('e')
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ((Get-UacText) -eq 'Panel/17' -and $r.Returned[0] -eq 'ready') 'C8 answer e: profile change, panel rules ride along on that prompt, ready' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
$uacDescription = $r.Printed
Check ($uacDescription -like '*panel için 2 gelen kuralı*' -and $uacDescription -like '*ağ profilini "Özel" yapmak*') 'C8 UAC explanation lists both parts'

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'done'
$script:commonNets = @($cafe)
$script:replies.Enqueue('E')
$script:uacAccepted = $false
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($r.Returned[0] -eq 'notDone' -and $script:serverRulesOk -eq $true) 'C9 answer E then UAC declined: notDone, server rules still flagged present' ($r.Returned -join ',')

Sifirla
$script:Silent = $true
$script:fwStatus[(Get-BdsPath $currentOne)] = 'done'
$script:commonNets = @($cafe)
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($script:promptList.Count -eq 0 -and $script:uacCallLog.Count -eq 0 -and $r.Returned[0] -eq 'partial') 'C10 -Silent on Public: no question, no UAC, partial (unchanged)' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Check (@($script:warnings | Where-Object { $_ -like 'Sessiz kurulumda ağ profili değiştirilmez*' }).Count -eq 1) 'C10 -Silent warning recorded'

Sifirla
$script:commonNets = @($cafe)
$script:replies.Enqueue('evet')
$r = Invoke-Captured { Invoke-FirewallStep $newOne }
Check ((Get-UacText) -eq 'Minecraft sunucusu+Panel/17' -and $r.Returned[0] -eq 'ready') 'C11 fresh install on Public + evet: one prompt for server, panel and profile' (Get-UacText)

Sifirla
$script:SkipFirewall = $true
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($r.Returned[0] -eq 'skipped' -and $script:serverRulesOk -eq $false -and $script:uacCallLog.Count -eq 0) 'C12 -SkipFirewall: skipped, nothing done'

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'ERROR'
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($r.Returned[0] -eq 'unchecked' -and $script:serverRulesOk -eq $false -and $script:uacCallLog.Count -eq 0) 'C13 rules cannot be read: unchecked, server rules flagged unknown'

# 3.0: 2.x rules of this installation (old group, _yonetim / root program paths) are deleted on the same prompt.
$oldPrograms = @([IO.Path]::Combine($currentOne, 'bedrock_server.exe'), [IO.Path]::Combine($currentOne, '_yonetim\SunucuPaneli.exe'))
Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'missing'
$script:oldRules[$currentOne] = $oldPrograms
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ((Get-UacText) -eq 'Minecraft sunucusu+Panel/' -and ($script:uacCallLog[0].Eski -join '|') -eq ($oldPrograms -join '|') -and ($script:uacCallLog[0].Ungrouped -join '|') -ceq ($oldPrograms -join '|') -and $r.Returned[0] -eq 'ready') 'C14 2.x rules + new server rules missing: ONE prompt adds the new rules (panel rides along) and deletes the 2.x ones' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Check ($r.Printed -like '*bu kurulumun 2.x programları için kalan eski kuralları silmek (bedrock_server.exe, SunucuPaneli.exe; "Minecraft Sunucu Paneli" grubunda ya da grupsuz)*' -and $r.Printed -like '*2.x sürümünden kalan eski kurallar silindi.*') 'C14 the prompt explanation lists the deletion; removal verified afterwards' $r.Printed

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'equivalent'
$script:oldRules[$currentOne] = $oldPrograms
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ((Get-UacText) -eq 'Panel/' -and $script:uacCallLog[0].Eski.Count -eq 2 -and $r.Returned[0] -eq 'ready' -and $r.Printed -notlike '*şimdi gerekmiyor*') 'C15 only 2.x rules to delete (new server rules present, phone off): one prompt, panel rules ride along' ((Get-UacText) + ' / ' + ($r.Returned -join ','))

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'equivalent'
$script:oldRules[$currentOne] = $oldPrograms
$script:oldStays = $true
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($r.Returned[0] -eq 'partial' -and $r.Printed -like '*Bazı eski (2.x) güvenlik duvarı kuralları silinemedi*') 'C16 2.x rules still there after the prompt: partial with a warning' ($r.Returned -join ',')

Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'equivalent'
$script:oldRules[$currentOne] = $oldPrograms
$script:uacAccepted = $false
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($r.Returned[0] -eq 'notDone' -and $script:uacCallLog.Count -eq 1) 'C17 2.x rules, UAC declined: notDone' ($r.Returned -join ',')

# Java Edition server (installed from the panel): its rules are part of the same single prompt, only if java.exe exists.
$withJava = New-InstallFolder 'javali' $true $false
[void][IO.Directory]::CreateDirectory([IO.Path]::Combine($withJava, 'java\runtime\bin'))
[IO.File]::WriteAllText([IO.Path]::Combine($withJava, 'java\runtime\bin\java.exe'), 'sahte')
function Get-JavaPath([string]$k) { [IO.Path]::Combine($k, 'java\runtime\bin\java.exe') }
Sifirla
$script:fwStatus[(Get-BdsPath $currentOne)] = 'done'
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($script:uacCallLog.Count -eq 0 -and $r.Returned[0] -eq 'ready' -and $r.Printed -notlike '*Java*') 'C18 no java\runtime\bin\java.exe: no Java rules, nothing about Java' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Sifirla
$script:fwStatus[(Get-BdsPath $withJava)] = 'done'
$r = Invoke-Captured { Invoke-FirewallStep $withJava }
Check ((Get-UacText) -eq 'Java sunucusu+Panel/' -and $r.Returned[0] -eq 'ready' -and $script:serverRulesOk -eq $true) 'C19 Java installed, its rules missing: ONE prompt for the Java rules (panel rides along), ready' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Check ($r.Printed -like '*Java Edition oyuncularının sunucuya bağlanabilmesi için*' -and $r.Printed -like '*Java sunucusu için 4 gelen kuralı*' -and $r.Printed -like '*Java sunucusu: güvenlik duvarı kuralları eklendi.*') 'C19 the prompt explanation names the Java rules; added afterwards' $r.Printed
Sifirla
$script:fwStatus[(Get-BdsPath $withJava)] = 'done'; $script:fwStatus[(Get-JavaPath $withJava)] = 'done'
$r = Invoke-Captured { Invoke-FirewallStep $withJava }
Check ($script:uacCallLog.Count -eq 0 -and $r.Returned[0] -eq 'ready' -and $r.Printed -like '*Java sunucusu: kurallar hazır*') 'C20 Java rules in place: no prompt, ready' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Sifirla
$script:fwStatus[(Get-BdsPath $withJava)] = 'missing'
$script:uacAccepted = $false
$r = Invoke-Captured { Invoke-FirewallStep $withJava }
Check ((Get-UacText) -eq 'Minecraft sunucusu+Java sunucusu+Panel/' -and $r.Returned[0] -eq 'notDone' -and $script:serverRulesOk -eq $false) 'C21 Bedrock and Java rules missing, declined: one prompt for both, notDone, Bedrock rules flagged missing' ((Get-UacText) + ' / ' + ($r.Returned -join ','))
Sifirla
$script:fwStatus[(Get-BdsPath $withJava)] = 'equivalent'
$script:uacAccepted = $false
$r = Invoke-Captured { Invoke-FirewallStep $withJava }
Check ($r.Returned[0] -eq 'notDone' -and $script:serverRulesOk -eq $true) 'C22 only Java rules missing, declined: notDone, the Bedrock rules still count as present (Java rules do not set it)' ($r.Returned -join ',')


# ------------------------------------------------------------------ D. panel launch with [ ] in the folder (ku-3)
function New-Probe([string]$itemName) {
  $kok = [IO.Path]::Combine($work, $itemName)
  $appFolder = [IO.Path]::Combine($kok, 'app')
  [void][IO.Directory]::CreateDirectory($appFolder)
  $exe = [IO.Path]::Combine($appFolder, 'ServerPanel.exe')
  [IO.File]::Copy($Probe, $exe, $true)
  return @{ RootPath = $kok; Yon = $appFolder; Exe = $exe; Log = [IO.Path]::Combine($appFolder, 'probe-log.txt') }
}
function Wait-Log($h, [int]$ms) {
  $finish = (Get-Date).AddMilliseconds($ms)
  while ((Get-Date) -lt $finish) {
    if ([IO.File]::Exists($h.Log)) { Start-Sleep -Milliseconds 300; return @([IO.File]::ReadAllLines($h.Log) | Where-Object { $_ }) }
    Start-Sleep -Milliseconds 100
  }
  return @()
}
function Stop-Probe($h) {
  $finish = (Get-Date).AddSeconds(10)
  while (@(Get-ProcessesByPath 'ServerPanel' $h.Exe).Count -gt 0 -and (Get-Date) -lt $finish) { Start-Sleep -Milliseconds 200 }
}

foreach ($itemName in 'MC Sunucu', 'MC [Sunucu]', 'MC Sunucu]', 'MC [Sunucu') {
  $h = New-Probe $itemName
  Set-Location -LiteralPath $h.Yon       # current location with brackets too (Start-Process globbed it)
  $script:warnings.Clear()
  $r = Invoke-Captured { Start-PanelInBackground $h.Exe $h.Yon }
  $satirlar = @(Wait-Log $h 8000)
  Check ($satirlar.Count -eq 1 -and $satirlar[0] -eq ('CWD=' + $h.Yon + '|ARGS=--no-browser|')) ('D Start-PanelInBackground starts the panel in "' + $itemName + '" with --no-browser and the literal working folder') (($satirlar -join ' / ') + ' ' + ($script:warnings -join ' / '))
  Check ($r.Printed -like '*arka planda yeniden başlatıldı*' -and $script:warnings.Count -eq 0) ('D "' + $itemName + '": success message, no warning') ($script:warnings -join ' / ')
  $r = Invoke-Captured { Start-PanelInBackground $h.Exe $h.Yon }
  Start-Sleep -Milliseconds 700
  Check (@([IO.File]::ReadAllLines($h.Log) | Where-Object { $_ }).Count -eq 1) ('D "' + $itemName + '": not started twice while the panel runs')
  Stop-Probe $h
  [IO.File]::Delete($h.Log)
  $errorText = $null
  try { Start-PanelProcess $h.Exe $h.Yon '' } catch { $errorText = $_.Exception.Message }
  $satirlar = @(Wait-Log $h 8000)
  Check ($null -eq $errorText -and $satirlar.Count -eq 1 -and $satirlar[0] -eq ('CWD=' + $h.Yon + '|ARGS=|')) ('D Start-PanelProcess (Panel şimdi açılsın mı? path) works in "' + $itemName + '"') ([string]$errorText + ' ' + ($satirlar -join ' / '))
  Stop-Probe $h
  Set-Location -LiteralPath $S
}
# Control: the old call really failed for a matched [ ] folder (so the D tests are meaningful).
$h = New-Probe 'eski MC [Sunucu]'
[IO.File]::Delete($h.Log) 2>$null
$oldOne = 'başladı'
try { Start-Process -FilePath $h.Exe -ArgumentList '--no-browser' -WorkingDirectory $h.Yon } catch { $oldOne = 'hata' }
Start-Sleep -Milliseconds 1500
Check ($oldOne -eq 'hata' -and -not [IO.File]::Exists($h.Log)) 'D control: the old Start-Process -WorkingDirectory call fails for "eski MC [Sunucu]"' $oldOne
Stop-Probe $h

# ------------------------------------------------------------------ E. whole Invoke-Setup with mocked side effects (ku-1, ku-3, first-start advice)
$script:admin = $false
$script:fwResult = 'ready'; $script:fwServer = $true
$script:shortcutError = $false
$script:shortcutCall = 0
$script:targetFolder = $null
function Assert-Environment { }
function Select-InstallFolder { if (-not (Test-ScratchPath $script:targetFolder)) { throw ('SAFETY: target outside the scratch folder: ' + $script:targetFolder) }; return $script:targetFolder }
function Assert-NotRunning([string]$target) { }
function Stop-Panel([string]$panelExe) { return $false }
function Get-AppFileList { , @() }
function Copy-AppFiles([string]$targetManagement, [string[]]$list) { }
function Confirm-Eula { throw 'TEST: Confirm-Eula must not be called' }
function New-Shortcuts([string]$Folder, [string]$target) { $script:shortcutCall++; if ($script:shortcutError) { throw 'kısayol hatası (taklit)' } }
function Test-Administrator { return $script:admin }
function Invoke-FirewallStep([string]$target) { $script:serverRulesOk = $script:fwServer; return $script:fwResult }
function Get-LocalIPs { , @('192.0.2.10') }
Check ((${function:New-Shortcuts}).ToString() -like '*taklit*' -and (${function:Stop-Panel}).ToString() -notlike '*Kill*') 'E mocks are active (no real shortcuts, no process kills)'

# A fake install whose build.ps1 "builds" the panel by copying the probe. Layout 'yeni' (v3, default) or 'eski' (2.x, for section Q).
function New-FakeInstall([string]$itemName, [bool]$phoneOn, [string]$layout = 'yeni', [string]$commonSource = $Common) {
  $kok = New-InstallFolder $itemName $true $phoneOn $layout
  if ($layout -eq 'eski') { $appName = '_yonetim'; $srcName = 'kaynak'; $scriptName = 'derle.ps1'; $exeName = 'SunucuPaneli.exe'; $commonName = 'ortak.ps1' }
  else { $appName = 'app'; $srcName = 'src'; $scriptName = 'build.ps1'; $exeName = 'ServerPanel.exe'; $commonName = 'common.ps1' }
  $appFolder = [IO.Path]::Combine($kok, $appName)
  $srcDir = [IO.Path]::Combine($appFolder, $srcName)
  [void][IO.Directory]::CreateDirectory($srcDir)
  $d = '$e = [IO.Path]::Combine([IO.Path]::GetDirectoryName($PSScriptRoot), ''' + $exeName + ''')' + "`r`n" +
       '[IO.File]::Copy(''' + $Probe + ''', $e, $true)' + "`r`n" + '[IO.File]::SetLastWriteTime($e, (Get-Date))' + "`r`n" + 'exit 0' + "`r`n"
  [IO.File]::WriteAllText([IO.Path]::Combine($srcDir, $scriptName), $d, (New-Object Text.UTF8Encoding($true)))
  [IO.File]::Copy($commonSource, [IO.Path]::Combine($appFolder, $commonName), $true)   # the real settings writer
  return @{ RootPath = $kok; Yon = $appFolder; Exe = [IO.Path]::Combine($appFolder, $exeName); Log = [IO.Path]::Combine($appFolder, 'probe-log.txt') }
}
function Invoke-SetupRun([hashtable]$k) {
  Sifirla
  $script:Silent = [bool]$k.Quiet; $script:SkipShortcuts = [bool]$k.KisayolAtla; $script:SkipServerDownload = $true; $script:AcceptEula = $false
  $script:admin = [bool]$k.Admin; $script:fwResult = $k.Fw; $script:fwServer = [bool]$k.FwServer; $script:shortcutError = [bool]$k.ShortcutFails
  foreach ($y in @($k.Replies)) { if ($null -ne $y) { $script:replies.Enqueue($y) } }
  $script:targetFolder = $k.H.RootPath
  $errorText = $null
  $r = Invoke-Captured { try { Invoke-Setup } catch { $errorText = $_.Exception.Message; Write-Host ('KURULUM HATASI: ' + $errorText) } }
  $satirlar = @(Wait-Log $k.H 2500)
  return [pscustomobject]@{ Printed = $r.Printed; Probe = $satirlar; Prompts = @($script:promptList); Uyarilar = @($script:warnings) }
}
$installError = '*KURULUM HATASI*'

$h = New-FakeInstall 'E1 MC [Sunucu]' $false
Set-Location -LiteralPath $h.Yon
$o = Invoke-SetupRun @{ H = $h; Admin = $false; Fw = 'ready'; FwServer = $true }
Set-Location -LiteralPath $S
Check ($o.Printed -notlike $installError -and $o.Prompts -contains '  Panel şimdi açılsın mı? (E/h)') 'E1 normal user, Enter: asked "Panel şimdi açılsın mı?"' (($o.Prompts -join ' | ') + ' ' + $o.Printed.Substring([Math]::Max(0, $o.Printed.Length - 300)))
Check ($o.Probe.Count -eq 1 -and $o.Probe[0] -eq ('CWD=' + $h.Yon + '|ARGS=|')) 'E1 panel opened from a [ ] install folder, literal working folder (ku-3)' ($o.Probe -join ' / ')
Check ($o.Printed -notlike '*buradan açılmadı*' -and $o.Printed -notlike '*İlk başlatmada Windows güvenlik duvarı*') 'E1 no elevation note, no first-start advice when server rules exist'
Stop-Probe $h

$h = New-FakeInstall 'E2' $false
$o = Invoke-SetupRun @{ H = $h; Admin = $true; Fw = 'ready'; FwServer = $true }
Check ($o.Probe.Count -eq 0) 'E2 elevated installer, Enter at every prompt: panel NOT started (ku-1)' ($o.Probe -join ' / ')
Check ($o.Prompts -notcontains '  Panel şimdi açılsın mı? (E/h)' -and $o.Prompts[-1] -eq '  Pencereyi kapatmak için Enter''a basın') 'E2 no "Panel şimdi açılsın mı?" question; window waits for Enter' ($o.Prompts -join ' | ')
Check ($o.Printed -like '*Kurulum yönetici olarak çalıştığı için panel buradan açılmadı. Paneli masaüstündeki "Sunucu Paneli" kısayoluyla açın.*') 'E2 tells the user to open the panel with the desktop shortcut'
Check (@($o.Uyarilar | Where-Object { $_ -like 'Telefondan erişim açık*' }).Count -eq 0) 'E2 no phone warning when phone access is off' ($o.Uyarilar -join ' / ')

$h = New-FakeInstall 'E3' $false
$o = Invoke-SetupRun @{ H = $h; Admin = $true; Fw = 'ready'; FwServer = $true; KisayolAtla = $true }
Check ($o.Probe.Count -eq 0 -and $o.Printed -like ('*Paneli ' + $h.Exe + ' dosyasına çift tıklayarak açın.*')) 'E3 elevated + -SkipShortcuts: points to ServerPanel.exe instead of the shortcut'

$h = New-FakeInstall 'E4' $false
$o = Invoke-SetupRun @{ H = $h; Admin = $true; Fw = 'ready'; FwServer = $true; ShortcutFails = $true }
Check ($o.Probe.Count -eq 0 -and $o.Printed -like ('*Paneli ' + $h.Exe + ' dosyasına çift tıklayarak açın.*')) 'E4 elevated + shortcut creation failed: points to ServerPanel.exe'

$h = New-FakeInstall 'E5' $true
$o = Invoke-SetupRun @{ H = $h; Admin = $true; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Probe.Count -eq 0) 'E5 elevated + -Silent + phone access on: panel NOT started in the background (ku-1)' ($o.Probe -join ' / ')
Check (@($o.Uyarilar | Where-Object { $_ -like 'Telefondan erişim açık; telefonların panele bağlanabilmesi için*' }).Count -eq 1 -and $o.Prompts.Count -eq 0) 'E5 warns that the panel must be opened once for phones; no prompts in -Silent' (($o.Uyarilar -join ' / ') + ' | ' + ($o.Prompts -join ' | '))

$h = New-FakeInstall 'E6' $false
$o = Invoke-SetupRun @{ H = $h; Admin = $true; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Probe.Count -eq 0 -and $o.Printed -notlike '*buradan açılmadı*' -and $o.Prompts.Count -eq 0) 'E6 elevated + -Silent + phone access off: nothing started, nothing extra printed (as before)'

$h = New-FakeInstall 'E7 [telefon]' $true
$o = Invoke-SetupRun @{ H = $h; Admin = $false; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Probe.Count -eq 1 -and $o.Probe[0] -eq ('CWD=' + $h.Yon + '|ARGS=--no-browser|')) 'E7 normal user + -Silent + phone access on: panel restarted in the background from a [ ] folder' ($o.Probe -join ' / ')
Stop-Probe $h

$h = New-FakeInstall 'E8' $true
$o = Invoke-SetupRun @{ H = $h; Admin = $false; Fw = 'ready'; FwServer = $true; Replies = @('', 'h') }
Check ($o.Probe.Count -eq 1 -and $o.Probe[0] -eq ('CWD=' + $h.Yon + '|ARGS=--no-browser|') -and $o.Prompts[-1] -eq '  Pencereyi kapatmak için Enter''a basın') 'E8 normal user answers h, phone access on: background panel started, window waits' (($o.Probe -join ' / ') + ' | ' + ($o.Prompts -join ' | '))
Stop-Probe $h

$advice = '*İlk başlatmada Windows güvenlik duvarı sorarsa*'
foreach ($d in @(
    @{ Fw = 'ready'; FwServer = $true; Beklenen = $false },
    @{ Fw = 'partial'; FwServer = $true; Beklenen = $false },
    @{ Fw = 'notDone'; FwServer = $true; Beklenen = $false },
    @{ Fw = 'partial'; FwServer = $false; Beklenen = $true },
    @{ Fw = 'notDone'; FwServer = $false; Beklenen = $true },
    @{ Fw = 'unchecked'; FwServer = $false; Beklenen = $true },
    @{ Fw = 'skipped'; FwServer = $false; Beklenen = $false })) {
  $h = New-FakeInstall ('E9 ' + $d.Fw + ' ' + $d.FwServer) $false
  $o = Invoke-SetupRun @{ H = $h; Admin = $false; Fw = $d.Fw; FwServer = $d.FwServer; Quiet = $true }
  Check (($o.Printed -like $advice) -eq $d.Beklenen -and $o.Printed -notlike $installError) ('E9 first-start firewall advice for ' + $d.Fw + ' / server rules ' + $d.FwServer + ': ' + $d.Beklenen)
}

# ------------------------------------------------------------------ H. ku-r1: EULA links and the elevated firewall step vs. the current location
# Each run happens in a child scope that dot-sources an installer again (setup.ps1, or the pre-fix 2.x kurulum.ps1 as a
# control, which still has the 2.x function names), so the REAL Confirm-Eula, Invoke-FirewallScript and
# Invoke-FirewallStep run. Start-Process is mocked: it records the call and starts the probe instead of the real target
# (never a URL, never powershell.exe; -Verb Open instead of RunAs), passing -WorkingDirectory exactly as the installer
# did, so the real cmdlet's current-location handling is exercised.
# Locations: a normal folder, a matched [..], an unmatched [ and a lone ] (repro: matched [..] and unmatched [ failed).
$script:hProbeNum = 0
function New-ProbeRun {
  $script:hProbeNum++
  $kl = [IO.Path]::Combine($work, 'probe-h\' + $script:hProbeNum)
  [void][IO.Directory]::CreateDirectory($kl)
  $exe = [IO.Path]::Combine($kl, 'ServerPanel.exe')
  [IO.File]::Copy($Probe, $exe, $true)
  return $exe
}
function Read-ProbeLog([string]$exe, [int]$ms) {
  $log = [IO.Path]::Combine([IO.Path]::GetDirectoryName($exe), 'probe-log.txt')
  $finish = (Get-Date).AddMilliseconds($ms)
  while ((Get-Date) -lt $finish) {
    if ([IO.File]::Exists($log)) { Start-Sleep -Milliseconds 200; return @([IO.File]::ReadAllLines($log) | Where-Object { $_ }) }
    Start-Sleep -Milliseconds 100
  }
  return @()
}
$script:hRecord = New-Object System.Collections.Generic.List[object]
$script:hReply = New-Object System.Collections.Generic.Queue[string]
$script:hElevated = $false
$HScenario = {
  param([string]$SetupScript, [bool]$oldNames, [string]$konum, [string]$scenario)
  . $SetupScript
  $DefaultFolder = $SafeDefault; $VarsayilanKlasor = $SafeDefault
  function Read-Host([string]$Prompt) { if ($script:hReply.Count -gt 0) { return $script:hReply.Dequeue() }; return '' }
  function Start-Process {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$FilePath, [Parameter(Position = 1)][string[]]$ArgumentList, [string]$Verb,
          [string]$WindowStyle, [switch]$PassThru, [string]$WorkingDirectory)
    $exe = New-ProbeRun
    $script:hRecord.Add([pscustomobject]@{ FilePath = $FilePath; ArgumentList = @($ArgumentList); Verb = $Verb; WindowStyle = $WindowStyle
                                         PassThru = [bool]$PassThru; WorkingDirectory = $WorkingDirectory
                                         WdVerildi = $PSBoundParameters.ContainsKey('WorkingDirectory'); Probe = $exe })
    $sp = @{ FilePath = $exe }
    if ($PSBoundParameters.ContainsKey('WorkingDirectory')) { $sp.WorkingDirectory = $WorkingDirectory }
    if ($Verb) { $sp.Verb = 'Open' }
    if ($WindowStyle) { $sp.WindowStyle = $WindowStyle }
    if ($PassThru) { $sp.PassThru = $true }
    $outcome = Microsoft.PowerShell.Management\Start-Process @sp
    if ($Verb -eq 'RunAs') { $script:hElevated = $true }
    $outcome
  }
  # v3 names and (for the 2.x control script) the 2.x names with the 2.x internal values.
  function Get-FirewallState([string]$program, $rules) { if ($script:hElevated) { return 'done' }; return 'missing' }
  function Get-PublicNetworks { @() }
  function GD-Durum([string]$program, $ruleSet) { if ($script:hElevated) { return 'tamam' }; return 'eksik' }
  function Ortak-Aglar { @() }
  function Get-LegacyFirewallPrograms([string]$root) { @() }
  $script:MigrationLocalAppData = $TestLad
  function Get-DesktopFolder { $TestDesktop }
  function Get-StartupFolder { $TestStart }
  $script:hRecord.Clear(); $script:hReply.Clear(); $script:hElevated = $false
  $outcomeObject = [pscustomobject]@{ Returned = @(); Printed = ''; Uyarilar = @(); Records = @(); Fw = $null }
  Set-Location -LiteralPath $konum
  try {
    $recordList = @()
    if ($scenario -eq 'eula') {
      $script:hReply.Enqueue('a'); $script:hReply.Enqueue('e')
      if ($oldNames) { $recordList = @(& { try { Eula-Onayla; 'DONUS:kabul' } catch { 'DONUS:' + $_.Exception.GetType().Name } } 6>&1) }
      else { $recordList = @(& { try { Confirm-Eula; 'DONUS:kabul' } catch { 'DONUS:' + $_.Exception.GetType().Name } } 6>&1) }
    } elseif ($scenario -eq 'gd') {
      if ($oldNames) {
        $g = GD-Uygula @(@{ Program = 'C:\yok\bedrock_server.exe'; Kurallar = $IstenenKurallar; Aciklama = 'test'; Ad = 'Minecraft sunucusu' }) @()
        $outcomeObject.Fw = [pscustomobject]@{ Basladi = $g.Basladi; Kod = $g.Kod; Hata = $g.Hata }
      } else {
        $g = Invoke-FirewallScript @(@{ Program = 'C:\yok\bedrock_server.exe'; Rules = $ServerRules; Description = 'test'; Name = 'Minecraft sunucusu' }) @()
        $outcomeObject.Fw = [pscustomobject]@{ Basladi = $g.Started; Kod = $g.Code; Hata = $g.Error }
      }
    } else {
      if ($oldNames) { $recordList = @(Guvenlik-Duvari-Adimi ([IO.Path]::Combine($work, 'h-yeni-kurulum')) 6>&1) }
      else { $recordList = @(Invoke-FirewallStep ([IO.Path]::Combine($work, 'h-yeni-kurulum')) 6>&1) }
    }
    $outcomeObject.Returned = @($recordList | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
    $outcomeObject.Printed = (@($recordList | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData }) -join "`n")
    if ($oldNames) { $outcomeObject.Uyarilar = $script:uyarilar.ToArray() } else { $outcomeObject.Uyarilar = $script:warnings.ToArray() }
    $outcomeObject.Records = $script:hRecord.ToArray()     # @(List[object]) here hits a PS 5.1 'Argument types do not match' bug
  } finally { Set-Location -LiteralPath $S }
  return $outcomeObject
}
function Invoke-HScenario([string]$SetupScript, [bool]$oldNames, [string]$itemName, [string]$scenario) {
  $konum = [IO.Path]::Combine($work, $itemName)
  [void][IO.Directory]::CreateDirectory($konum)
  return @(& $HScenario $SetupScript $oldNames $konum $scenario)[-1]
}
function Test-SameText([string]$a, [string]$b) { [string]::Equals($a, $b, [StringComparison]::OrdinalIgnoreCase) }
$systemCwd = 'CWD=' + $env:SystemRoot + '|'

foreach ($itemName in @('H normal', 'H MC [Sunucu]', 'H MC [Sunucu', 'H MC Sunucu]')) {
  $o = Invoke-HScenario $SetupScript $false $itemName 'eula'
  $k = @($o.Records)
  Check ($k.Count -eq 2 -and $k[0].FilePath -eq $EulaUrl -and $k[1].FilePath -eq $PrivacyUrl -and
           @($k | Where-Object { -not (Test-SameText $_.WorkingDirectory $env:SystemRoot) }).Count -eq 0 -and
           -not $o.Printed.Contains('Tarayıcı açılamadı') -and $o.Printed.Contains('Sözleşmeler kabul edildi.') -and @($o.Returned) -contains 'DONUS:kabul') ('H "' + $itemName + '": answer A opens both links (same URLs) with -WorkingDirectory $env:SystemRoot, no "Tarayıcı açılamadı", then E accepts (ku-r1)') ((($k | ForEach-Object { $_.FilePath + ' wd=' + $_.WorkingDirectory }) -join ' ; ') + ' || ' + $o.Printed)
  $cwdList = @($k | ForEach-Object { @(Read-ProbeLog $_.Probe 6000) -join '' })
  Check ($cwdList.Count -eq 2 -and @($cwdList | Where-Object { -not $_.StartsWith($systemCwd, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) ('H "' + $itemName + '": the replayed link calls really started (in ' + $env:SystemRoot + ')') ($cwdList -join ' / ')

  $o = Invoke-HScenario $SetupScript $false $itemName 'gd'
  $k = @($o.Records)
  Check ($o.Fw.Basladi -eq $true -and $o.Fw.Kod -eq 0 -and $null -eq $o.Fw.Hata) ('H "' + $itemName + '": Invoke-FirewallScript starts the elevated step (Started, exit 0) (ku-r1)') ('Started=' + $o.Fw.Basladi + ' Code=' + $o.Fw.Kod + ' Error=' + $o.Fw.Hata)
  $encodedB64 = $null
  if ($k.Count -eq 1 -and $k[0].ArgumentList.Count -eq 6) { try { $encodedB64 = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($k[0].ArgumentList[5])) } catch { } }
  Check ($k.Count -eq 1 -and $k[0].FilePath -eq $PsExe -and $k[0].Verb -eq 'RunAs' -and $k[0].WindowStyle -eq 'Hidden' -and $k[0].PassThru -and
           (($k[0].ArgumentList[0..4]) -join ' ') -eq '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand' -and
           $encodedB64 -and $encodedB64.Contains('New-NetFirewallRule') -and (Test-SameText $k[0].WorkingDirectory $env:SystemRoot) -and
           ((@(Read-ProbeLog $k[0].Probe 6000) -join '').StartsWith($systemCwd, [StringComparison]::OrdinalIgnoreCase))) ('H "' + $itemName + '": same elevated call (powershell.exe -EncodedCommand, RunAs, Hidden, PassThru) + -WorkingDirectory $env:SystemRoot') (($k | ForEach-Object { $_.FilePath + ' ' + $_.Verb + ' ' + $_.WindowStyle + ' wd=' + $_.WorkingDirectory }) -join ' ; ')

  $o = Invoke-HScenario $SetupScript $false $itemName 'adim'
  Check (@($o.Returned).Count -eq 1 -and $o.Returned[0] -eq 'ready' -and @($o.Uyarilar | Where-Object { $_ -like 'Yönetici izni verilmedi*' }).Count -eq 0) ('H "' + $itemName + '": firewall step from this location: ready, no misleading "Yönetici izni verilmedi" (ku-r1)') ((@($o.Returned) -join ',') + ' / ' + (@($o.Uyarilar) -join ' / '))
}
# Controls: the pre-fix installer (2.x names) fails from the same locations (so the H tests are meaningful).
foreach ($itemName in @('H MC [Sunucu]', 'H MC [Sunucu')) {
  $o = Invoke-HScenario $BeforeScript $true $itemName 'eula'
  Check ($o.Printed.Contains('Tarayıcı açılamadı') -and @($o.Records).Count -eq 1 -and -not $o.Records[0].WdVerildi) ('H control "' + $itemName + '": pre-fix A answer printed "Tarayıcı açılamadı"') $o.Printed
  $o = Invoke-HScenario $BeforeScript $true $itemName 'gd'
  Check ($o.Fw.Basladi -eq $false -and $o.Fw.Hata) ('H control "' + $itemName + '": pre-fix GD-Uygula failed before any prompt (' + $o.Fw.Hata + ')')
  $o = Invoke-HScenario $BeforeScript $true $itemName 'adim'
  Check ($o.Returned[0] -eq 'yapılmadı' -and @($o.Uyarilar | Where-Object { $_ -like 'Yönetici izni verilmedi; güvenlik duvarı ayarlanmadı*' }).Count -eq 1) ('H control "' + $itemName + '": pre-fix firewall step said "Yönetici izni verilmedi" without asking') ((@($o.Returned) -join ',') + ' / ' + (@($o.Uyarilar) -join ' / '))
}

# ------------------------------------------------------------------ FW. decision 2: fixed English firewall rule names, group "Minecraft Server Panel"
function B64([string]$s) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
$fwNames = @('Bedrock Server - local network (UDP 19132, 19133, 7551)', 'Bedrock Server - local network (TCP 19132)', 'Bedrock Server - blocked on public and domain networks',
             'Server Panel (phone access, TCP 19150)', 'Server Panel (blocked on public networks)')
$fwTargets = @(@{ Program = 'C:\yok\bedrock_server.exe'; Rules = $ServerRules; Description = 'D1' }, @{ Program = 'C:\yok\app\ServerPanel.exe'; Rules = $PanelRules; Description = 'D2' })
foreach ($dl in @('tr', 'en')) {
  $script:SetupLanguage = $dl
  $fwB = Get-FirewallScript $fwTargets @() 'C:\yok\sonuc.txt'
  $fwMissing = @($fwNames | Where-Object { -not $fwB.Contains("FromBase64String('" + (B64 $_) + "')") })
  $suffixText = $(if ($dl -eq 'en') { ' (added by Setup.cmd)' } else { ' (Setup.cmd ekledi)' })
  Check ($FirewallGroup -ceq 'Minecraft Server Panel' -and $fwMissing.Count -eq 0 -and $fwB.Contains("FromBase64String('" + (B64 'Minecraft Server Panel') + "')") -and
           $fwB.Contains("FromBase64String('" + (B64 ('D2: C:\yok\app\ServerPanel.exe' + $suffixText)) + "')")) ('FW setup in ' + $dl + ': the elevated script uses the fixed English rule names, group "Minecraft Server Panel", localized description') ($fwMissing -join ', ')
}
$script:SetupLanguage = 'tr'
$cs = [IO.File]::ReadAllText([IO.Path]::Combine($Work0, 'app\src\ServerPanel.cs'), [Text.Encoding]::UTF8)
Check ($cs.Contains('const string FirewallGroup = "Minecraft Server Panel";') -and $cs.Contains('PsQuote("Server Panel (phone access, TCP " + Port + ")")') -and $cs.Contains('PsQuote("Server Panel (blocked on public networks)")') -and
         $PanelRules[0].Name -ceq 'Server Panel (phone access, TCP 19150)' -and $PanelRules[1].Name -ceq 'Server Panel (blocked on public networks)') 'FW setup.ps1 $PanelRules names and group match ServerPanel.cs (the panel recreates the same rules)'
Check ($cs.Contains('PsQuote("Java Server - local network (TCP " + JavaPort + ")")') -and $cs.Contains('PsQuote("Java Server - blocked on public and domain networks")') -and $cs.Contains('internal const int JavaPort = 25565;') -and
         $JavaRules[0].Name -ceq 'Java Server - local network (TCP 25565)' -and $JavaRules[1].Name -ceq 'Java Server - blocked on public and domain networks' -and
         $JavaRules[0].Protocol -ceq 'TCP' -and ($JavaRules[0].Ports -join ',') -ceq '25565' -and $JavaRules[0].Profile -ceq 'Private' -and $JavaRules[0].Remote -ceq 'LocalSubnet' -and
         $JavaRules[1].Action -ceq 'Block' -and $JavaRules[1].Profile -ceq 'Domain,Public' -and $JavaRules[1].ProfileMask -eq 5) 'FW setup.ps1 $JavaRules (TCP 25565 Private LocalSubnet; block Domain+Public) match ServerPanel.cs (the panel creates the same rules)'
$fwJ = Get-FirewallScript @(@{ Program = 'C:\yok\java\runtime\bin\java.exe'; Rules = $JavaRules; Description = 'DJ' }) @() 'C:\yok\sonuc.txt'
Check ($fwJ.Contains("FromBase64String('" + (B64 'Java Server - local network (TCP 25565)') + "')") -and $fwJ.Contains(' -Protocol TCP -LocalPort 25565 -RemoteAddress LocalSubnet') -and
         $fwJ.Contains('-Action Block -Profile Domain,Public -Program $program | Out-Null') -and $fwJ -notmatch 'UDP') 'FW the elevated script for java.exe: TCP 25565 from the local subnet only, blocked on Domain+Public, no UDP'
Check ($cs.Contains('PsQuote("Java Server - Bedrock players via Geyser (" + protocol + " " + GeyserPort + ")")') -and $cs.Contains('const int GeyserPort = 19132;') -and $GeyserRules.Count -eq 2 -and
         $GeyserRules[0].Name -ceq 'Java Server - Bedrock players via Geyser (UDP 19132)' -and $GeyserRules[1].Name -ceq 'Java Server - Bedrock players via Geyser (TCP 19132)' -and
         $GeyserRules[0].Protocol -ceq 'UDP' -and $GeyserRules[1].Protocol -ceq 'TCP' -and (@($GeyserRules | Where-Object { ($_.Ports -join ',') -ceq '19132' -and $_.Action -ceq 'Allow' -and $_.Profile -ceq 'Private' -and $_.ProfileMask -eq 2 -and $_.Remote -ceq 'LocalSubnet' })).Count -eq 2) 'FW setup.ps1 $GeyserRules (UDP and TCP 19132, Private, LocalSubnet) match ServerPanel.cs'
$fwG = Get-FirewallScript @(@{ Program = 'C:\yok\java\runtime\bin\java.exe'; Rules = ($JavaRules + $GeyserRules); Description = 'DJ' }) @() 'C:\yok\sonuc.txt'
Check ($fwG.Contains("FromBase64String('" + (B64 'Java Server - Bedrock players via Geyser (UDP 19132)') + "')") -and $fwG.Contains("FromBase64String('" + (B64 'Java Server - Bedrock players via Geyser (TCP 19132)') + "')") -and
         $fwG.Contains(' -Protocol UDP -LocalPort 19132 -RemoteAddress LocalSubnet') -and $fwG.Contains(' -Protocol TCP -LocalPort 19132 -RemoteAddress LocalSubnet') -and
         $fwG.Contains('-Action Block -Profile Domain,Public -Program $program | Out-Null') -and $fwG -notmatch 'LocalPort 19133') 'FW the Java target with Geyser: UDP and TCP 19132 from the local subnet only, still blocked on Domain+Public'
$setupText = [IO.File]::ReadAllText([IO.Path]::Combine($Work0, 'setup.ps1'), [Text.Encoding]::UTF8)
Check ($setupText.Contains("Rules = (`$JavaRules + `$GeyserRules)")) 'FW setup.ps1: the Java target creates the Geyser rules in the same prompt'
# The connection check's fix (ServerPanel.cs BedrockRuleCreateScript) creates the Bedrock rules again: the same names and values as $ServerRules.
Check ($ServerRules.Count -eq 3 -and
         $cs.Contains('PsQuote("Bedrock Server - local network (UDP 19132, 19133, 7551)")') -and $ServerRules[0].Name -ceq 'Bedrock Server - local network (UDP 19132, 19133, 7551)' -and
         $cs.Contains(' -Direction Inbound -Action Allow -Profile Private -Program $program -Protocol UDP -LocalPort 19132,19133,7551 -RemoteAddress LocalSubnet | Out-Null') -and
         $ServerRules[0].Action -ceq 'Allow' -and $ServerRules[0].Protocol -ceq 'UDP' -and ($ServerRules[0].Ports -join ',') -ceq '19132,19133,7551' -and $ServerRules[0].Profile -ceq 'Private' -and $ServerRules[0].Remote -ceq 'LocalSubnet' -and
         $cs.Contains('PsQuote("Bedrock Server - local network (TCP 19132)")') -and $ServerRules[1].Name -ceq 'Bedrock Server - local network (TCP 19132)' -and
         $ServerRules[1].Action -ceq 'Allow' -and $ServerRules[1].Protocol -ceq 'TCP' -and ($ServerRules[1].Ports -join ',') -ceq '19132' -and $ServerRules[1].Profile -ceq 'Private' -and $ServerRules[1].Remote -ceq 'LocalSubnet' -and
         $cs.Contains('PsQuote("Bedrock Server - blocked on public and domain networks"), 19132)') -and $ServerRules[2].Name -ceq 'Bedrock Server - blocked on public and domain networks' -and
         $ServerRules[2].Action -ceq 'Block' -and $ServerRules[2].Protocol -ceq 'Any' -and $ServerRules[2].Profile -ceq 'Domain,Public' -and $ServerRules[2].ProfileMask -eq 5) 'FW setup.ps1 $ServerRules (UDP 19132,19133,7551 and TCP 19132 Private LocalSubnet; block Domain+Public) match ServerPanel.cs BedrockRuleCreateScript (the connection fix creates the same rules)'
$diagCs = [IO.File]::ReadAllText([IO.Path]::Combine($Work0, 'app\src\Diagnostics.cs'), [Text.Encoding]::UTF8)
Check ($diagCs.Contains('bool privateLan = Same(p[1], "Allow") && p[3] == "2" && Same(p[6], "LocalSubnet");') -and $diagCs.Contains('Same(p[4], "UDP") && SamePorts(p[5], "19132,19133,7551")') -and
         $diagCs.Contains('Same(p[4], "TCP") && p[5] == "19132"') -and $diagCs.Contains('Same(p[1], "Block") && p[3] == "5" && Same(p[4], "Any")')) 'FW the connection check (Diagnostics.cs IsBedrockRuleSetOk) expects exactly the $ServerRules values'

# ------------------------------------------------------------------ K. ku-r2: install folders whose path contains [ or ]
$KK = [IO.Path]::Combine($work, 'K')
[void][IO.Directory]::CreateDirectory($KK)
function Get-KPath([string]$itemName) { [IO.Path]::Combine($KK, $itemName) }
$overallLast = 'Köşeli parantez içermeyen bir klasör seçin (örn. ' + $DefaultFolder + ').'
$updateHint = 'Bu kurulumu güncellemek için: sunucuyu kapatın; panelde Telefondan erişim açıksa kapatın; panel penceresini kapatıp panelin kendiliğinden kapanması için yaklaşık 10 dakika bekleyin (ya da Görev Yöneticisi > Ayrıntılar sekmesinde ServerPanel.exe''yi sonlandırın); sonra klasörü köşeli parantez içermeyen bir adla yeniden adlandırın ve kurulumu o klasörle yeniden çalıştırın.'
function Get-BracketMessage([string]$pathValue) { 'Klasör yolunda köşeli parantez ([ ya da ]) olamaz: ' + $pathValue + '. Windows PowerShell bu karakterleri joker karakter sayar;' }

# K1 Get-InstallFolderProblem (the single check every path goes through)
foreach ($v in @('MC [Sunucu]', 'MC [Sunucu', 'MC Sunucu]', 'MC ]Sunucu[', 'MC []', '[Oyunlar]\mcserver')) {
  $pathValue = Get-KPath $v
  $n = Get-InstallFolderProblem $pathValue
  Check ($n -and $n.StartsWith((Get-BracketMessage $pathValue)) -and $n.EndsWith($overallLast) -and -not $n.Contains('güncellemek')) ('K1 Get-InstallFolderProblem refuses "' + $v + '", names [ and ] and the path') $n
}
$installed = New-InstallFolder 'K\Kurulu [eski]' $true $false 'ikisi'   # 2.x and 3.0 markers: both installers (section Q) see an installation
$n = Get-InstallFolderProblem $installed
Check ($n -and $n.StartsWith((Get-BracketMessage $installed)) -and $n.EndsWith($updateHint)) 'K1 existing install in a [ ] folder: refused with the rename-to-update hint' $n
$normalInstalled = New-InstallFolder 'K\Kurulu normal' $true $false
[IO.Directory]::CreateDirectory((Get-KPath 'MC `Sunucu')) | Out-Null
Check ($null -eq (Get-InstallFolderProblem (Get-KPath 'yeni normal')) -and $null -eq (Get-InstallFolderProblem $normalInstalled) -and $null -eq (Get-InstallFolderProblem (Get-KPath 'MC `Sunucu')) -and $null -eq (Get-InstallFolderProblem (Get-KPath 'MC (Sunucu) {2}'))) 'K1 control: normal new folder, normal existing install, backtick, ( ) and { } are still accepted'
Check ((Get-InstallFolderProblem '\\sunucu\pay\[x]') -eq 'Ağ klasörüne (\\...) kurulum yapılamaz; bu bilgisayardaki bir klasörü seçin.' -and (Get-InstallFolderProblem 'C:\Program Files\[x]').StartsWith('Klasör yolunda köşeli parantez')) 'K1 order: UNC message first; otherwise the bracket rule comes before the other folder checks'

# K2 -Folder (also relative, quoted, and update mode)
${function:Select-InstallFolder} = $RealSelectFolder
function Invoke-SelectFolder {
  $errorText = $null; $returned = $null
  $r = Invoke-Captured { try { $script:kReturn = Select-InstallFolder } catch [System.ApplicationException] { $script:kError = $_.Exception.Message } catch { $script:kError = 'BEKLENMEYEN ' + $_.Exception.GetType().Name + ': ' + $_.Exception.Message } }
  return $r
}
foreach ($v in @('MC [Sunucu]', 'MC [Sunucu', 'MC Sunucu]')) {
  Sifirla; $script:kReturn = $null; $script:kError = $null
  $script:Folder = Get-KPath $v
  $r = Invoke-SelectFolder
  Check ($null -eq $script:kReturn -and $script:kError -and $script:kError.StartsWith((Get-BracketMessage (Get-KPath $v))) -and $script:promptList.Count -eq 0) ('K2 -Folder "' + $v + '": installer stops with the bracket message') ([string]$script:kError + ' / ' + [string]$script:kReturn)
}
Sifirla; $script:kReturn = $null; $script:kError = $null
Set-Location -LiteralPath $KK
$script:Folder = '"MC [Sunucu"'          # relative and quoted, as typed on the command line
$r = Invoke-SelectFolder
Set-Location -LiteralPath $S
Check ($script:kError -and $script:kError.StartsWith((Get-BracketMessage (Get-KPath 'MC [Sunucu')))) 'K2 -Folder relative + quoted: resolved, then refused with the full path' ([string]$script:kError)
Sifirla; $script:kReturn = $null; $script:kError = $null
$script:Folder = $installed
$r = Invoke-SelectFolder
Check ($script:kError -and $script:kError.EndsWith($updateHint)) 'K2 -Folder = existing [ ] install (update mode): refused with the rename hint' ([string]$script:kError)
Sifirla; $script:kReturn = $null; $script:kError = $null
$script:Folder = Get-KPath 'yeni normal'
$r = Invoke-SelectFolder
Check ($script:kReturn -eq (Get-KPath 'yeni normal') -and $null -eq $script:kError) 'K2 control: -Folder without brackets is accepted as before' ([string]$script:kError)
Sifirla; $script:kReturn = $null; $script:kError = $null
$script:Folder = $normalInstalled
$r = Invoke-SelectFolder
Check ($script:kReturn -eq $normalInstalled -and $null -eq $script:kError) 'K2 control: -Folder = existing install without brackets (update) is accepted as before' ([string]$script:kError)

# K3 folder picker and typed input (update mode included)
$script:Folder = ''
$script:window = New-Object System.Collections.Generic.Queue[string]
$script:windowError = $false
$script:windowCall = 0
function Show-FolderDialog([string]$start) {
  $script:windowCall++
  if ($script:windowError) { throw 'pencere açılamadı (taklit)' }
  if ($script:window.Count -gt 0) { return $script:window.Dequeue() }
  return $null
}
$nonEmpty = Get-KPath 'Dolu [klasor]'
[void][IO.Directory]::CreateDirectory($nonEmpty); [IO.File]::WriteAllText([IO.Path]::Combine($nonEmpty, 'not.txt'), 'x')
$upperFull = Get-KPath '[Oyunlar]'
[void][IO.Directory]::CreateDirectory($upperFull); [IO.File]::WriteAllText([IO.Path]::Combine($upperFull, 'not.txt'), 'x')
foreach ($p in @(
    @{ Ad = 'new [ ] folder'; Choice = (Get-KPath 'Yeni [Sunucu]'); Hint = $false },
    @{ Ad = 'non-empty [ ] folder (not turned into ...\mcserver)'; Choice = $nonEmpty; Hint = $false },
    @{ Ad = 'non-empty parent with [ ] (its mcserver child would have them too)'; Choice = $upperFull; Hint = $false },
    @{ Ad = 'existing install in a [ ] folder (update mode)'; Choice = $installed; Hint = $true })) {
  Sifirla; $script:kReturn = $null; $script:kError = $null; $script:window.Clear(); $script:windowError = $false; $script:windowCall = 0
  $script:window.Enqueue($p.Choice); $script:window.Enqueue((Get-KPath 'secilen normal'))
  $r = Invoke-SelectFolder
  $redLines = @($r.Records | Where-Object { [string]$_.MessageData.ForegroundColor -eq 'Red' } | ForEach-Object { ([string]$_.MessageData).Trim() })
  $expectedValue = (Get-BracketMessage $p.Choice)
  Check ($script:kReturn -eq (Get-KPath 'secilen normal') -and $script:windowCall -eq 2 -and $redLines.Count -eq 1 -and $redLines[0].StartsWith($expectedValue) -and
           ($redLines[0].EndsWith($updateHint) -eq $p.Hint) -and $r.Printed.Contains('Lütfen başka bir klasör seçin.') -and -not $r.Printed.Contains('kurulum şu klasöre yapılacak')) ('K3 picker, ' + $p.Ad + ': refused in red, picker reopened, next valid choice used') (($redLines -join ' / ') + ' || ' + [string]$script:kReturn + ' ' + [string]$script:kError)
}
Sifirla; $script:kReturn = $null; $script:kError = $null; $script:window.Clear(); $script:windowError = $true; $script:windowCall = 0
$script:replies.Enqueue('"' + (Get-KPath 'Yazilan [1') + '"'); $script:replies.Enqueue((Get-KPath 'yazilan normal'))
$r = Invoke-SelectFolder
$redLines = @($r.Records | Where-Object { [string]$_.MessageData.ForegroundColor -eq 'Red' } | ForEach-Object { ([string]$_.MessageData).Trim() })
Check ($script:kReturn -eq (Get-KPath 'yazilan normal') -and $script:promptList.Count -eq 2 -and $redLines.Count -eq 1 -and $redLines[0].StartsWith((Get-BracketMessage (Get-KPath 'Yazilan [1')))) 'K3 typed input (picker unavailable): a typed [ path is refused, the next typed folder is used' (($redLines -join ' / ') + ' || ' + ($script:promptList -join ' | ') + ' || ' + [string]$script:kError)
Sifirla; $script:kReturn = $null; $script:kError = $null; $script:window.Clear(); $script:windowError = $false
for ($i = 0; $i -lt 10; $i++) { $script:window.Enqueue((Get-KPath 'Hep [ayni]')) }
$r = Invoke-SelectFolder
Check ($null -eq $script:kReturn -and $script:kError -eq 'Geçerli bir kurulum klasörü seçilmedi.') 'K3 picker keeps returning a [ ] folder: gives up after 10 tries with the existing message' ([string]$script:kError)

# K4 -Silent without -Folder still uses the default folder (C:\mcserver; here a scratch stand-in, read-only check)
Sifirla; $script:kReturn = $null; $script:kError = $null
$oldDefault = $DefaultFolder
$script:DefaultFolder = Get-KPath 'varsayilan'
$script:Silent = $true
$r = Invoke-SelectFolder
$script:DefaultFolder = $oldDefault; $script:Silent = $false
Check ($script:kReturn -eq (Get-KPath 'varsayilan') -and $null -eq $script:kError) 'K4 -Silent default folder path unchanged' ([string]$script:kError)
if (-not (Test-ScratchPath $DefaultFolder)) { throw 'SAFETY: default folder restored to a non-scratch path' }

# K5 whole Invoke-Setup: the refusal happens in step 1, before anything is copied, built or changed
function Assert-Environment { }
$script:copyCall = 0; $script:runCall = 0; $script:otherCall = 0
function Assert-NotRunning([string]$target) { $script:runCall++ }
function Stop-Panel([string]$panelExe) { $script:otherCall++; return $false }
function Get-AppFileList { , @() }
function Copy-AppFiles([string]$targetManagement, [string[]]$list) { $script:copyCall++ }
function Confirm-Eula { $script:otherCall++; throw 'TEST: Confirm-Eula must not be called' }
function New-Shortcuts([string]$Folder, [string]$target) { $script:otherCall++ }
function Invoke-FirewallStep([string]$target) { $script:otherCall++; return 'skipped' }
function Test-Administrator { return $false }
foreach ($p in @(@{ Ad = 'fresh install into "K5 MC [Sunucu]"'; Yol = (New-FakeInstall 'K\K5 bos' $false).RootPath.Replace('K5 bos', 'K5 MC [Sunucu]'); Hint = $false },
                 @{ Ad = 'update of an existing install in "K5 eski [kurulum]"'; Yol = (New-FakeInstall 'K\K5 eski [kurulum]' $false).RootPath; Hint = $true })) {
  Sifirla; $script:copyCall = 0; $script:runCall = 0; $script:otherCall = 0; $script:kError = $null
  $script:Folder = $p.Yol; $script:Silent = $true; $script:SkipServerDownload = $true
  $errorText = $null
  $r = Invoke-Captured { try { Invoke-Setup } catch [System.ApplicationException] { $script:kError = $_.Exception.Message } catch { $script:kError = 'BEKLENMEYEN ' + $_.Exception.Message } }
  $exeVar = [IO.File]::Exists([IO.Path]::Combine($p.Yol, 'app\ServerPanel.exe'))
  Check ($script:kError -and $script:kError.StartsWith((Get-BracketMessage $p.Yol)) -and ($script:kError.EndsWith($updateHint) -eq $p.Hint) -and
           $r.Printed.Contains('[1/8]') -and -not $r.Printed.Contains('[2/8]') -and $script:copyCall -eq 0 -and $script:runCall -eq 0 -and $script:otherCall -eq 0 -and -not $exeVar) ('K5 Invoke-Setup, ' + $p.Ad + ': stops in step 1, nothing copied, built or started') ([string]$script:kError + ' | copy=' + $script:copyCall + ' other=' + $script:otherCall + ' exe=' + $exeVar)
}
$script:Folder = ''; $script:Silent = $false

# ------------------------------------------------------------------ F. README (ku-5, ku-6, ku-r2)
$readmeText = [IO.File]::ReadAllText($ReadmeTr, [Text.Encoding]::UTF8)
$removalSection = $readmeText.Substring($readmeText.IndexOf('## Kaldırma'), $readmeText.IndexOf('## Sorun giderme') - $readmeText.IndexOf('## Kaldırma'))
Check ($removalSection -like '*yaklaşık*10 dakika*kendiliğinden kapanır*' -and $removalSection -like '*Görev Yöneticisi*Ayrıntılar*ServerPanel.exe*Görevi sonlandır*') 'F README uninstall: explains the 10-minute exit and Task Manager (ku-5)'
Check ($removalSection -like '*kullanımda olduğunu söylerse panel henüz kapanmamıştır*') 'F README uninstall: explains the "file in use" message (ku-5)'
Check ($readmeText -like '*yalnızca kendi ev ağınızda **E** yazarak kabul edin*') 'F README install step: Public->Private only with E (ku-6)'
$step3 = $readmeText.Substring($readmeText.IndexOf('4. Kurulum klasörünü seçin.'), $readmeText.IndexOf('5. Minecraft lisansını') - $readmeText.IndexOf('4. Kurulum klasörünü seçin.'))
Check ($step3.Contains('Yolunda köşeli parantez (`[` ya da `]`) bulunan klasörler de kabul edilmez')) 'F README.tr install step 4 (where the folder is chosen) states the [ ] rule (ku-r2)' $step3
$rb = [IO.File]::ReadAllBytes($ReadmeTr)
Check (-not ($rb[0] -eq 0xEF -and $rb[1] -eq 0xBB) -and -not [regex]::IsMatch($readmeText, '[^\r]\n')) 'F README encoding unchanged (no BOM, CRLF)'

# ------------------------------------------------------------------ L. language helper, default and prompt (contract F)
function Get-UICulture { if ($script:uiError) { throw 'kultur yok (taklit)' }; [pscustomobject]@{ TwoLetterISOLanguageName = $script:uiLang } }
$script:uiError = $false
foreach ($v in @(@{ Ui = 'tr'; B = 'tr' }, @{ Ui = 'TR'; B = 'tr' }, @{ Ui = 'en'; B = 'en' }, @{ Ui = 'de'; B = 'en' }, @{ Ui = ''; B = 'en' })) {
  $script:uiLang = $v.Ui
  Check ((Get-DefaultLanguage) -ceq $v.B) ('L1 Get-DefaultLanguage: UI culture "' + $v.Ui + '" -> ' + $v.B) (Get-DefaultLanguage)
}
$script:uiError = $true
Check ((Get-DefaultLanguage) -ceq 'en') 'L1 Get-DefaultLanguage: Get-UICulture failing -> en'
$script:uiError = $false

function Test-LanguageChoice([string]$param, [string]$ui, [bool]$sessiz, [object[]]$reply) {
  Sifirla
  $script:Language = $param; $script:uiLang = $ui; $script:Silent = $sessiz
  $script:SetupLanguage = 'xx'; $script:LanguageChosen = $null
  foreach ($y in @($reply)) { if ($null -ne $y) { $script:replies.Enqueue($y) } }
  $r = Invoke-Captured { Select-SetupLanguage }
  $o = [pscustomobject]@{ Dil = $script:SetupLanguage; Chosen = $script:LanguageChosen; Prompts = @($script:promptList); Printed = $r.Printed; Remaining = $script:replies.Count }
  $script:Language = ''; $script:Silent = $false
  return $o
}
$o = Test-LanguageChoice 'en' 'tr' $false @()
Check ($o.Dil -ceq 'en' -and $o.Chosen -eq $true -and $o.Prompts.Count -eq 0 -and $o.Printed -eq '') 'L2 -Language en: English, no question even on a Turkish Windows'
$o = Test-LanguageChoice 'tr' 'en' $true @()
Check ($o.Dil -ceq 'tr' -and $o.Chosen -eq $true -and $o.Prompts.Count -eq 0) 'L2 -Language tr -Silent: Turkish, no question'
$o = Test-LanguageChoice 'EN' 'tr' $false @()
Check ($o.Dil -ceq 'en') 'L2 -Language EN (any case, ValidateSet is case-insensitive) is normalised to en' $o.Dil
$o = Test-LanguageChoice '' 'tr' $true @()
Check ($o.Dil -ceq 'tr' -and $o.Chosen -eq $false -and $o.Prompts.Count -eq 0 -and $o.Printed -eq '') 'L2 -Silent without -Language on Turkish Windows: tr without asking (not counted as an explicit choice)'
$o = Test-LanguageChoice '' 'fr' $true @()
Check ($o.Dil -ceq 'en' -and $o.Chosen -eq $false -and $o.Prompts.Count -eq 0) 'L2 -Silent without -Language on non-Turkish Windows: en without asking'
$o = Test-LanguageChoice '' 'tr' $false @('')
Check ($o.Dil -ceq 'tr' -and $o.Chosen -eq $true -and $o.Prompts.Count -eq 1 -and $o.Prompts[0] -eq '  Seçiminiz / Your choice [1]') 'L3 prompt on Turkish Windows suggests [1]; Enter -> tr (explicit choice)' ($o.Prompts -join ' | ')
Check ($o.Printed.Contains('Kurulum dili / Setup language') -and $o.Printed.Contains('1 = Türkçe') -and $o.Printed.Contains('2 = English')) 'L3 prompt is bilingual and lists both languages' $o.Printed
$o = Test-LanguageChoice '' 'en' $false @('')
Check ($o.Dil -ceq 'en' -and $o.Prompts[0] -eq '  Seçiminiz / Your choice [2]') 'L3 prompt on English Windows suggests [2]; Enter -> en' ($o.Prompts -join ' | ')
$o = Test-LanguageChoice '' 'de' $false @('')
Check ($o.Dil -ceq 'en' -and $o.Prompts[0].EndsWith('[2]')) 'L3 prompt on German Windows suggests English'
$o = Test-LanguageChoice '' 'tr' $false @('2')
Check ($o.Dil -ceq 'en' -and $o.Chosen) 'L3 answer 2 -> en'
$o = Test-LanguageChoice '' 'en' $false @(' 1 ')
Check ($o.Dil -ceq 'tr' -and $o.Chosen) 'L3 answer " 1 " -> tr'
foreach ($c in @('TR', 'Türkçe', 'turkce', 'Turkish')) { $o = Test-LanguageChoice '' 'en' $false @($c); Check ($o.Dil -ceq 'tr') ('L3 answer "' + $c + '" -> tr') $o.Dil }
foreach ($c in @('EN', 'English', 'İngilizce', 'ingilizce')) { $o = Test-LanguageChoice '' 'tr' $false @($c); Check ($o.Dil -ceq 'en') ('L3 answer "' + $c + '" -> en') $o.Dil }
$o = Test-LanguageChoice '' 'tr' $false @('x', '3', '2')
Check ($o.Dil -ceq 'en' -and $o.Prompts.Count -eq 3 -and ([regex]::Matches($o.Printed, '1 ya da 2 yazın. / Please type 1 or 2.')).Count -eq 2) 'L3 invalid answers are asked again with a bilingual hint' ($o.Prompts.Count.ToString() + ' ' + $o.Printed)
$o = Test-LanguageChoice '' 'tr' $false @('<NULL>')
Check ($o.Dil -ceq 'tr' -and $o.Chosen -eq $false) 'L3 no input (EOF) -> suggested language, not counted as an explicit choice'
$o = Test-LanguageChoice '' 'en' $false @('x', 'x', 'x', 'x', 'x', 'x', 'x', 'x', 'x', 'x', '1')
Check ($o.Dil -ceq 'en' -and $o.Chosen -eq $false -and $o.Prompts.Count -eq 10 -and $o.Remaining -eq 1) 'L3 ten invalid answers -> gives up with the suggested language'
$script:SetupLanguage = 'tr'
Check ((Get-SetupText 'a' 'b') -ceq 'a' -and (Get-ShortcutName 'start') -ceq 'Sunucuyu Başlat') 'L4 Get-SetupText / Get-ShortcutName in tr'
$script:SetupLanguage = 'en'
Check ((Get-SetupText 'a' 'b') -ceq 'b' -and (Get-ShortcutName 'start') -ceq 'Start Server' -and (Get-ShortcutName 'panel') -ceq 'Server Panel' -and (Get-ShortcutName 'stop') -ceq 'Stop Server') 'L4 Get-SetupText / Get-ShortcutName in en'
Check ((Get-ShortcutName 'panel' 'tr') -ceq 'Sunucu Paneli' -and (Get-ShortcutName 'stop' 'tr') -ceq 'Sunucuyu Kapat') 'L4 Get-ShortcutName with an explicit language'

# English texts in the interactive parts (the real functions; earlier sections mocked some of them)
${function:Invoke-FirewallStep} = $RealFw
${function:Confirm-Eula} = $RealEula
$script:spCall = 0
function Start-Process { $script:spCall++ }
Sifirla; $script:SetupLanguage = 'en'
$script:fwStatus[(Get-BdsPath $currentOne)] = 'done'
$script:commonNets = @($cafe)
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
$question = @($script:promptList | Where-Object { $_ -eq '  Switch this network to "Private"? (y/N)' })
Check ($question.Count -eq 1 -and $r.Returned[0] -eq 'partial' -and $script:uacCallLog.Count -eq 0) 'L5 en: Public network question "(y/N)", Enter keeps Public, internal result unchanged' ($script:promptList -join ' | ')
Check ((Get-LineColor $r 'Do not do this on public networks') -eq 'Yellow' -and @($script:warnings | Where-Object { $_ -like 'The network profile was left as Public*' }).Count -eq 1 -and $r.Printed -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'L5 en: caution in yellow, English warning, no Turkish letters in the output' $r.Printed
Sifirla; $script:SetupLanguage = 'en'
$script:commonNets = @($cafe); $script:replies.Enqueue('y')
$r = Invoke-Captured { Invoke-FirewallStep $newOne }
Check ((Get-UacText) -eq 'Minecraft server+Panel/17' -and $r.Returned[0] -eq 'ready' -and $r.Printed.Contains('  - 3 inbound rules for the Minecraft server in the "Minecraft Server Panel" group') -and $r.Printed.Contains('  - 2 inbound rules for the panel in the') -and $r.Printed.Contains('setting the network profile to "Private"') -and $script:promptList[-1] -eq '  Press Enter when you are ready') 'L5 en: answer y -> one UAC prompt; explanation in English (group "Minecraft Server Panel")' ((Get-UacText) + ' || ' + $r.Printed)
Check ($r.Printed.Contains('Minecraft server: firewall rules added.') -and $r.Printed.Contains('Network profile set to "Private".') -and $r.Printed -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'L5 en: results in English'
Sifirla; $script:SetupLanguage = 'en'
$script:fwStatus[(Get-BdsPath $currentOne)] = 'equivalent'
$r = Invoke-Captured { Invoke-FirewallStep $currentOne }
Check ($r.Printed -like '*Minecraft server: suitable firewall rules already exist*' -and $r.Printed -like '*Panel: no rules needed now*Phone access*') 'L5 en: equivalent rules + panel deferral in English' $r.Printed
Check ((Get-FirewallResultText 'ready') -eq 'ready' -and (Get-FirewallResultText 'partial') -eq 'partly done' -and (Get-FirewallResultText 'notDone') -eq 'not done' -and (Get-FirewallResultText 'skipped') -eq 'skipped' -and (Get-FirewallResultText 'unchecked') -eq 'could not be checked') 'L5 en: firewall result names translated for the summary'
$script:SetupLanguage = 'tr'
Check ((Get-FirewallResultText 'ready') -eq 'hazır' -and (Get-FirewallResultText 'unchecked') -eq 'denetlenemedi' -and (Get-FirewallResultText 'partial') -eq 'kısmen' -and (Get-FirewallResultText 'notDone') -eq 'yapılmadı' -and (Get-FirewallResultText 'skipped') -eq 'atlandı') 'L5 tr: firewall result names shown as in 2.1 (hazır, kısmen, yapılmadı, atlandı, denetlenemedi)'
$script:SetupLanguage = 'en'
$n = Get-InstallFolderProblem (Get-KPath 'MC [Sunucu]')
Check ($n.StartsWith('The folder path cannot contain square brackets ([ or ]): ' + (Get-KPath 'MC [Sunucu]') + '.') -and $n.EndsWith('Choose a folder without square brackets (e.g. ' + $DefaultFolder + ').')) 'L6 en: bracket refusal in English' $n
$n = Get-InstallFolderProblem $installed
Check ($n.EndsWith('then rename the folder to a name without square brackets and run setup again with that folder.')) 'L6 en: rename-to-update hint in English' $n
Check ((Get-InstallFolderProblem '\\sunucu\pay\x') -eq 'Cannot install to a network folder (\\...); choose a folder on this computer.' -and (Get-InstallFolderProblem 'C:\Windows\x').StartsWith('Cannot install to the Program Files or Windows folders')) 'L6 en: other folder refusals in English'
Check ((Get-ServerNameProblem 'a;b') -eq 'The server name cannot contain ;' -and (Get-DefaultServerName) -eq 'Minecraft Server') 'L6 en: server name check and default name in English'
$script:SetupLanguage = 'tr'
Check ((Get-DefaultServerName) -eq 'Minecraft Sunucusu' -and (Get-ServerNameProblem 'a;b') -eq 'Sunucu adında ; kullanılamaz.') 'L6 tr: default server name and check unchanged'
# EULA in English: O opens, A is not "accept"
Sifirla; $script:SetupLanguage = 'en'
$script:replies.Enqueue('a'); $script:replies.Enqueue('n')
$outcome = $null
$r = Invoke-Captured { try { Confirm-Eula; $script:eula = 'kabul' } catch { $script:eula = $_.Exception.GetType().Name + ':' + $_.Exception.Message } }
Check ($script:eula -eq 'OperationCanceledException:The Minecraft license was not accepted; nothing was changed.' -and $r.Printed.Contains('Please type Y, N or O.') -and $script:promptList[0] -eq '  Do you accept? (Y = yes, N = no, O = open the agreements in your browser)') 'L7 en EULA: "a" is not accepted as yes (asks again), n cancels' ([string]$script:eula + ' || ' + $r.Printed)
Check ($r.Printed.Contains('Minecraft End User License Agreement (EULA): ' + $EulaUrl) -and $r.Printed.Contains('Microsoft Privacy Statement:                 ' + $PrivacyUrl)) 'L7 en EULA: both links listed, aligned'
Sifirla; $script:SetupLanguage = 'en'; $script:replies.Enqueue('yes')
$r = Invoke-Captured { try { Confirm-Eula; $script:eula = 'kabul' } catch { $script:eula = $_.Exception.Message } }
Check ($script:eula -eq 'kabul' -and $r.Printed.Contains('Agreements accepted.')) 'L7 en EULA: yes accepts'
Check ($script:spCall -eq 0) 'L7 no browser was opened'
Remove-Item -Path function:Start-Process
$script:SetupLanguage = 'tr'

# ------------------------------------------------------------------ M. panel settings written by setup (contract F, B)
$MM = [IO.Path]::Combine($work, 'M')
function New-MInstall([string]$itemName, $json, [bool]$realCommon) {
  $appFolder = [IO.Path]::Combine($MM, $itemName + '\app')
  [void][IO.Directory]::CreateDirectory($appFolder)
  if ($realCommon) { [IO.File]::Copy($Common, [IO.Path]::Combine($appFolder, 'common.ps1'), $true) }
  else { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'common.ps1'), '# sahte', (New-Object Text.UTF8Encoding($true))) }
  if ($null -ne $json) { [IO.File]::WriteAllText([IO.Path]::Combine($appFolder, 'management-settings.json'), $json, (New-Object Text.UTF8Encoding($false))) }
  return $appFolder
}
function Read-ManagementJson([string]$appFolder) {
  $y = [IO.Path]::Combine($appFolder, 'management-settings.json')
  if (-not [IO.File]::Exists($y)) { return $null }
  try { ConvertFrom-Json ([IO.File]::ReadAllText($y, [Text.Encoding]::UTF8)) } catch { 'JSON DEGIL' }
}
# What common.ps1 itself (the scripts' reader) makes of the file.
function Read-MCommon([string]$appFolder) {
  & { param($b) . $b; Get-ManagementSettings } ([IO.Path]::Combine($appFolder, 'common.ps1'))
}
function Invoke-MScenario([string]$appFolder, [bool]$previous, [string]$dil, [bool]$selected) {
  Sifirla; $script:SetupLanguage = $dil; $script:LanguageChosen = $selected
  $r = Invoke-Captured { Invoke-SettingsStep $appFolder $previous }
  return [pscustomobject]@{ Printed = $r.Printed; Uyarilar = @($script:warnings); Json = (Read-ManagementJson $appFolder); PanelLang = $script:panelLanguage }
}
function Test-Property($j, [string]$itemName) { $null -ne $j -and $null -ne $j.PSObject.Properties[$itemName] }

# M1 pure decision table
$script:SetupLanguage = 'en'; $script:LanguageChosen = $false
$y = Get-SettingsToWrite @{} $false
# Feature "idle auto-shutdown default 2 hours": a new install also gets AutoShutdownMinutes = 120 (int).
Check ((@($y.Keys) -join ',') -eq 'Language,ChangePowerPlan,AutoShutdownMinutes' -and $y['Language'] -ceq 'en' -and $y['ChangePowerPlan'] -is [bool] -and -not $y['ChangePowerPlan'] -and $y['AutoShutdownMinutes'] -is [int] -and $y['AutoShutdownMinutes'] -eq 120) 'M1 new install: Language = setup language, ChangePowerPlan = false (even when the language was not chosen explicitly), AutoShutdownMinutes = 120'
$y = Get-SettingsToWrite @{ Language = 'tr'; PhoneAccess = $true } $false
Check ($y['Language'] -ceq 'en' -and $y['ChangePowerPlan'] -eq $false -and $y['AutoShutdownMinutes'] -eq 120) 'M1 new install (no earlier app) overrides a leftover settings file'
$y = Get-SettingsToWrite @{} $false $true
Check ((@($y.Keys) -join ',') -eq 'Language,ChangePowerPlan') 'M1 migrated 2.x install without a settings file: AutoShutdownMinutes not written (missing key keeps the old 60-minute default)'
$y = Get-SettingsToWrite @{ AutoShutdownMinutes = 90 } $false $true
Check (-not $y.Contains('AutoShutdownMinutes')) 'M1 migrated install: a stored AutoShutdownMinutes is never overwritten'
$y = Get-SettingsToWrite @{ Language = 'tr'; ChangePowerPlan = $false } $true $true
Check ($y.Count -eq 0) 'M1 migrated install with settings (update path): nothing written, AutoShutdownMinutes missing stays missing'
$y = Get-SettingsToWrite @{} $true
Check ((@($y.Keys) -join ',') -eq 'ChangePowerPlan' -and $y['ChangePowerPlan'] -eq $true) 'M1 update, nothing set, language not chosen explicitly: only ChangePowerPlan = true'
$script:LanguageChosen = $true
$y = Get-SettingsToWrite @{ AutoShutdownMinutes = 60 } $true
Check ((@($y.Keys) -join ',') -eq 'Language,ChangePowerPlan' -and $y['Language'] -ceq 'en' -and $y['ChangePowerPlan'] -eq $true) 'M1 update, pre-2.1 file, language chosen: Language = setup language, ChangePowerPlan = true'
$y = Get-SettingsToWrite @{ Language = 'tr'; ChangePowerPlan = $false } $true
Check ($y.Count -eq 0) 'M1 update, both present: nothing written (existing Language and ChangePowerPlan=false kept)'
$y = Get-SettingsToWrite @{ Language = 'tr'; ChangePowerPlan = $null } $true
Check ($y.Count -eq 0) 'M1 update, ChangePowerPlan present but null: not touched (only a missing key is filled)'
$y = Get-SettingsToWrite @{ ChangePowerPlan = $false } $true
Check ((@($y.Keys) -join ',') -eq 'Language') 'M1 update, ChangePowerPlan=false present: kept; missing Language filled with the chosen language'

# M2 Invoke-SettingsStep with the real common.ps1 of the working copy
$appFolder = New-MInstall 'M2 yeni en' $null $true
$o = Invoke-MScenario $appFolder $false 'en' $true
Check ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -is [bool] -and $o.Json.ChangePowerPlan -eq $false -and $o.PanelLang -eq 'en') 'M2 new install, en: file created with Language=en, ChangePowerPlan=false' (($o.Uyarilar -join ' / ') + ' ' + ($o.Json | ConvertTo-Json -Compress))
Check ($o.Printed.Contains('Panel language: English') -and $o.Printed.Contains('Power plan: not changed') -and $o.Printed -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'M2 new install, en: English confirmation lines' $o.Printed
$ok = Read-MCommon $appFolder
Check ($ok.Language -ceq 'en' -and $ok.ChangePowerPlan -eq $false) 'M2 common.ps1 Get-ManagementSettings reads back Language=en, ChangePowerPlan=false' ($ok | Out-String)
Check ($o.Json.AutoShutdownMinutes -is [int] -and $o.Json.AutoShutdownMinutes -eq 120 -and $ok.AutoShutdownMinutes -eq 120) 'M2 new install: AutoShutdownMinutes = 120 in the file and read back by common.ps1' ($o.Json | ConvertTo-Json -Compress)
$appFolder = New-MInstall 'M2 tasinan ayarsiz' $null $true
Sifirla; $script:SetupLanguage = 'tr'; $script:LanguageChosen = $true
[void](Invoke-Captured { Invoke-SettingsStep $appFolder $false $true })
$j = Read-ManagementJson $appFolder; $ok = Read-MCommon $appFolder
Check ($null -ne $j -and $null -eq $j.PSObject.Properties['AutoShutdownMinutes'] -and $ok.AutoShutdownMinutes -eq 60 -and $j.Language -ceq 'tr') 'M2 migrated 2.x install without settings: key not written, effective value stays 60' ($j | ConvertTo-Json -Compress)
$appFolder = New-MInstall 'M2 yeni tr' $null $true
$o = Invoke-MScenario $appFolder $false 'tr' $false
Check ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $false -and $o.Printed.Contains('Panel dili: Türkçe') -and $o.Printed.Contains('Güç planı: değiştirilmez')) 'M2 new install, tr (silent default): Language=tr, ChangePowerPlan=false, Turkish lines' $o.Printed
$pin = '{"PhoneAccess":true,"PinHash":"pbkdf2$1$QQ==$QQ==","AutoShutdownMinutes":90,"WelcomeText":"Selam {ad}"}'
$appFolder = New-MInstall 'M3 eski' $pin $true
$o = Invoke-MScenario $appFolder $true 'en' $true
Check ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $true -and $o.Json.PhoneAccess -eq $true -and $o.Json.PinHash -eq 'pbkdf2$1$QQ==$QQ==' -and $o.Json.AutoShutdownMinutes -eq 90 -and $o.Json.WelcomeText -eq 'Selam {ad}') 'M3 update of a pre-2.1 install, en chosen: Language=en and ChangePowerPlan=true added; PIN, phone access and other keys kept' ($o.Json | ConvertTo-Json -Compress)
Check ($o.Printed.Contains('Power plan: switches to High Performance')) 'M3 tells that the power plan option stays on' $o.Printed
$appFolder = New-MInstall 'M3 eski sessiz' $pin $true
$o = Invoke-MScenario $appFolder $true 'en' $false
Check ($o.Uyarilar.Count -eq 0 -and -not (Test-Property $o.Json 'Language') -and $o.Json.ChangePowerPlan -eq $true -and $o.PanelLang -eq 'tr' -and $o.Printed.Contains('Panel language left unchanged: Türkçe')) 'M3 silent update without -Language: Language not written (stays Turkish), ChangePowerPlan=true' (($o.Json | ConvertTo-Json -Compress) + ' || ' + $o.Printed)
$appFolder = New-MInstall 'M4 yeni surum' '{"Language":"tr","ChangePowerPlan":false,"PinHash":null}' $true
$earlier = [IO.File]::ReadAllBytes([IO.Path]::Combine($appFolder, 'management-settings.json'))
$o = Invoke-MScenario $appFolder $true 'en' $true
$afterward = [IO.File]::ReadAllBytes([IO.Path]::Combine($appFolder, 'management-settings.json'))
Check ($o.Uyarilar.Count -eq 0 -and ([Convert]::ToBase64String($earlier) -eq [Convert]::ToBase64String($afterward)) -and $o.PanelLang -eq 'tr' -and $o.Printed.Contains('Panel language left unchanged: Türkçe') -and $o.Printed.Contains('Power plan: not changed')) 'M4 update of a 2.1 install (Language=tr, power off), setup in en: file untouched, existing choices kept' $o.Printed
$appFolder = New-MInstall 'M4 en acik' '{"Language":"en","ChangePowerPlan":true}' $true
$o = Invoke-MScenario $appFolder $true 'tr' $true
Check ($o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $true -and $o.Printed.Contains('Panel dili değiştirilmedi: English')) 'M4 update of an English install with setup in tr: Language=en kept, power on kept' $o.Printed
$appFolder = New-MInstall 'M5 dosya yok' $null $true
$o = Invoke-MScenario $appFolder $true 'tr' $true
Check ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $true) 'M5 update of an install that never saved settings: file created with Language and ChangePowerPlan=true' ($o.Json | ConvertTo-Json -Compress)
Check ($null -eq $o.Json.PSObject.Properties['AutoShutdownMinutes'] -and (Read-MCommon $appFolder).AutoShutdownMinutes -eq 60) 'M5 update without a stored AutoShutdownMinutes: not written, effective value stays 60 (old default)' ($o.Json | ConvertTo-Json -Compress)
foreach ($theValue in @(0, 30, 60, 240)) {
  $appFolder = New-MInstall ('M5 sure ' + $theValue) ('{"Language":"tr","ChangePowerPlan":false,"AutoShutdownMinutes":' + $theValue + '}') $true
  $earlier = [IO.File]::ReadAllBytes([IO.Path]::Combine($appFolder, 'management-settings.json'))
  $o = Invoke-MScenario $appFolder $true 'en' $true
  $afterward = [IO.File]::ReadAllBytes([IO.Path]::Combine($appFolder, 'management-settings.json'))
  Check ([Convert]::ToBase64String($earlier) -eq [Convert]::ToBase64String($afterward) -and (Read-MCommon $appFolder).AutoShutdownMinutes -eq $theValue) ('M5 update keeps a stored AutoShutdownMinutes = ' + $theValue + ' (file untouched)')
}
$appFolder = New-MInstall 'M6 bozuk' '[1,2]' $true
$o = Invoke-MScenario $appFolder $false 'en' $true
Check ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].StartsWith('Could not write the panel settings (language, power plan): ') -and [IO.File]::ReadAllText([IO.Path]::Combine($appFolder, 'management-settings.json')) -eq '[1,2]' -and $null -eq $o.PanelLang) 'M6 settings file is a JSON array: warning, file left as it was' ($o.Uyarilar -join ' / ')
$appFolder = New-MInstall 'M6 metin' 'bozuk {' $true
$o = Invoke-MScenario $appFolder $true 'tr' $true
Check ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].StartsWith('Panel ayarları (dil, güç planı) yazılamadı: ') -and [IO.File]::ReadAllText([IO.Path]::Combine($appFolder, 'management-settings.json')) -eq 'bozuk {') 'M6 settings file is not JSON: Turkish warning, file left as it was' ($o.Uyarilar -join ' / ')
$appFolder = New-MInstall 'M7 eski ortak' $null $false
$o = Invoke-MScenario $appFolder $false 'en' $true
Check ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].Contains('Write-ManagementSetting was not found in common.ps1') -and $null -eq $o.Json) 'M7 common.ps1 without the settings writer: warning only, nothing written' ($o.Uyarilar -join ' / ')

# ------------------------------------------------------------------ N. desktop shortcuts across languages (mocked .lnk files)
# Read-Shortcut / Write-Shortcut are replaced by fakes that store the target and arguments as JSON in a *.lnk file inside
# this scratch folder: no real shortcut is created and the real desktop is never touched.
${function:New-Shortcuts} = $RealShortcuts
$script:written = New-Object System.Collections.Generic.List[string]
function Read-Shortcut($sh, [string]$path) {
  $j = ConvertFrom-Json ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
  if (-not $j.Target) { throw 'sahte kısayol değil' }
  return @{ Target = [string]$j.Target; Arg = [string]$j.Arg }
}
function Write-Shortcut($sh, [string]$path, $t) {
  if (-not (Test-ScratchPath $path)) { throw ('SAFETY: shortcut outside the scratch folder: ' + $path) }
  $script:written.Add([IO.Path]::GetFileName($path))
  $j = [ordered]@{ Target = $t.Target; Arg = $t.Arg; Folder = $t.Folder; Icon = $t.Icon; Description = $t.Description }
  [IO.File]::WriteAllText($path, (ConvertTo-Json $j -Compress), (New-Object Text.UTF8Encoding($false)))
}
$NK = [IO.Path]::Combine($work, 'N')
$NSetup = [IO.Path]::Combine($NK, 'kurulum\mcserver')       # install folder (only its path is used)
$NApp = [IO.Path]::Combine($NSetup, 'app')
function New-FakeLnk([string]$klasor, [string]$itemName, [string]$targetPath, [string]$arg) {
  [IO.File]::WriteAllText([IO.Path]::Combine($klasor, $itemName + '.lnk'), (ConvertTo-Json ([ordered]@{ Target = $targetPath; Arg = $arg }) -Compress), (New-Object Text.UTF8Encoding($false)))
}
function New-DesktopFolder([string]$itemName) { $k = [IO.Path]::Combine($NK, $itemName); if ([IO.Directory]::Exists($k)) { [IO.Directory]::Delete($k, $true) }; [void][IO.Directory]::CreateDirectory($k); return $k }
function Sort-Ordinal($a) { $x = [string[]]@($a | ForEach-Object { $_ } | Where-Object { $null -ne $_ }); [Array]::Sort($x, [StringComparer]::Ordinal); return ($x -join ', ') }
function Get-LnkNames([string]$k) { Sort-Ordinal @([IO.Directory]::GetFiles($k) | ForEach-Object { [IO.Path]::GetFileName($_) }) }
function Lnk([string]$k, [string]$itemName) { ConvertFrom-Json ([IO.File]::ReadAllText([IO.Path]::Combine($k, $itemName + '.lnk'), [Text.Encoding]::UTF8)) }
$argStart = '-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($NApp, 'start.ps1') + '"'
$argStop = '-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($NApp, 'stop.ps1') + '"'
$panelTarget = [IO.Path]::Combine($NApp, 'ServerPanel.exe')
function New-TrShortcuts([string]$k) {
  New-FakeLnk $k 'Sunucu Paneli' $panelTarget ''
  New-FakeLnk $k 'Sunucuyu Başlat' $PsExe $argStart
  New-FakeLnk $k 'Sunucuyu Kapat' $PsExe $argStop
}
function Invoke-NScenario([string]$k, [string]$dil, [string]$panelDili) {
  Sifirla; $script:written.Clear(); $script:SetupLanguage = $dil
  # Section M leaves $script:panelLanguage set; unless a test gives one, the panel language is unknown (falls back to $dil).
  if ($panelDili) { $script:panelLanguage = $panelDili } else { $script:panelLanguage = $null }
  $script:nReturn = $null
  $r = Invoke-Captured { $script:nReturn = @(New-Shortcuts $k $NSetup) }   # as Invoke-Setup does
  return [pscustomobject]@{ RemovedNames = (Sort-Ordinal $script:nReturn); Written = @($script:written); Uyarilar = @($script:warnings); Printed = $r.Printed }
}
Check ((${function:Write-Shortcut}).ToString() -like '*WriteAllText*' -and (${function:Read-Shortcut}).ToString() -notlike '*CreateShortcut*') 'N mocks are active (fake .lnk files only)'

$k = New-DesktopFolder 'N1 bos'
$o = Invoke-NScenario $k 'tr'
$p = Lnk $k 'Sunucu Paneli'; $b = Lnk $k 'Sunucuyu Başlat'; $c = Lnk $k 'Sunucuyu Kapat'
Check ((Get-LnkNames $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.RemovedNames -eq '') 'N1 empty desktop, tr: three Turkish shortcuts' (Get-LnkNames $k)
Check ($p.Target -eq $panelTarget -and $p.Arg -eq '' -and $b.Target -eq $PsExe -and $b.Arg -eq $argStart -and $c.Arg -eq $argStop -and $b.Folder -eq $NApp -and $b.Icon -like '*shell32.dll,137' -and $c.Icon -like '*shell32.dll,27' -and $p.Icon -eq ($panelTarget + ',0')) 'N1 targets (app\ServerPanel.exe, app\start.ps1, app\stop.ps1), arguments, working folder and icons as in 2.x'
Check ($b.Description -eq 'Minecraft sunucusunu başlatır ve konsolunu gösterir.') 'N1 Turkish description unchanged'

$k = New-DesktopFolder 'N2 tr-en'
New-TrShortcuts $k
$o = Invoke-NScenario $k 'en'
Check ((Get-LnkNames $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk' -and $o.RemovedNames -eq 'Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat' -and $o.Uyarilar.Count -eq 0) 'N2 update tr -> en: English shortcuts replace the Turkish ones (no duplicates)' ((Get-LnkNames $k) + ' | removed: ' + $o.RemovedNames)
Check ((Lnk $k 'Start Server').Arg -eq $argStart -and (Lnk $k 'Start Server').Description -eq 'Starts the Minecraft server and shows its console.') 'N2 English shortcut has the same target/arguments and an English description'

$k = New-DesktopFolder 'N3 en-tr'
New-FakeLnk $k 'Server Panel' $panelTarget ''
New-FakeLnk $k 'Start Server' $PsExe $argStart
New-FakeLnk $k 'Stop Server' $PsExe $argStop
$o = Invoke-NScenario $k 'tr'
Check ((Get-LnkNames $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.RemovedNames -eq 'Server Panel, Start Server, Stop Server') 'N3 update en -> tr: Turkish shortcuts replace the English ones' (Get-LnkNames $k)

$k = New-DesktopFolder 'N4 ayni dil'
New-TrShortcuts $k
$o = Invoke-NScenario $k 'tr'
Check ((Get-LnkNames $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.RemovedNames -eq '' -and $o.Written.Count -eq 3) 'N4 update in the same language: shortcuts rewritten in place, nothing removed'

$k = New-DesktopFolder 'N5 yeniden adlandirilmis'
New-FakeLnk $k 'Minecraft Aç' $PsExe $argStart
New-FakeLnk $k 'Sunucu Paneli' $panelTarget ''
$o = Invoke-NScenario $k 'en'
Check ((Get-LnkNames $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk' -and $o.RemovedNames -eq 'Minecraft Aç, Sunucu Paneli') 'N5 a renamed shortcut of this install is found by target + arguments and replaced' ((Get-LnkNames $k) + ' | ' + $o.RemovedNames)

$k = New-DesktopFolder 'N6 bicim'
New-FakeLnk $k 'Sunucuyu Başlat' ($PsExe.ToUpperInvariant()) ('  -noprofile   -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($NApp, 'START.ps1') + '" ')
New-FakeLnk $k 'Sunucu Paneli' ($panelTarget.ToLowerInvariant()) ''
$o = Invoke-NScenario $k 'en'
Check ($o.RemovedNames -eq 'Sunucu Paneli, Sunucuyu Başlat') 'N6 matching ignores letter case and extra spaces in target and arguments' $o.RemovedNames

$k = New-DesktopFolder 'N7 baskalari'
$otherOne = [IO.Path]::Combine($NK, 'baska kurulum\app')
New-FakeLnk $k 'Sunucu Paneli' ([IO.Path]::Combine($otherOne, 'ServerPanel.exe')) ''
New-FakeLnk $k 'Sunucuyu Başlat' $PsExe ('-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($otherOne, 'start.ps1') + '"')
New-FakeLnk $k 'Not Defteri' 'C:\Windows\notepad.exe' ''
New-FakeLnk $k 'pwsh baslat' 'C:\Program Files\PowerShell\7\pwsh.exe' $argStart
New-FakeLnk $k 'Panel parametreli' $panelTarget '--no-browser'
[IO.File]::WriteAllText([IO.Path]::Combine($k, 'bozuk.lnk'), 'bu bir kısayol değil')
[IO.File]::WriteAllText([IO.Path]::Combine($k, 'not.txt'), 'x')
$o = Invoke-NScenario $k 'en'
Check ((Get-LnkNames $k) -eq 'Not Defteri.lnk, Panel parametreli.lnk, Server Panel.lnk, Start Server.lnk, Stop Server.lnk, Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, bozuk.lnk, not.txt, pwsh baslat.lnk' -and $o.RemovedNames -eq '' -and $o.Uyarilar.Count -eq 0) 'N7 another install''s shortcuts, other programs, other arguments and unreadable files are left alone' (Get-LnkNames $k)
Check ((Lnk $k 'Sunucu Paneli').Target -eq [IO.Path]::Combine($otherOne, 'ServerPanel.exe')) 'N7 the other install''s "Sunucu Paneli" still points to the other install'
$o = Invoke-NScenario $k 'tr'
Check ((Lnk $k 'Sunucu Paneli').Target -eq $panelTarget -and $o.RemovedNames -eq 'Server Panel, Start Server, Stop Server') 'N7 setup in tr overwrites a same-named shortcut as 2.x did, and removes this install''s English ones' $o.RemovedNames

$k = New-DesktopFolder 'N8 salt okunur'
New-TrShortcuts $k
$ro = [IO.Path]::Combine($k, 'Sunucuyu Kapat.lnk')
[IO.File]::SetAttributes($ro, [IO.FileAttributes]::ReadOnly)
$o = Invoke-NScenario $k 'en'
[IO.File]::SetAttributes($ro, [IO.FileAttributes]::Normal)
Check ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].StartsWith('Could not remove an old shortcut: ' + $ro) -and $o.RemovedNames -eq 'Sunucu Paneli, Sunucuyu Başlat' -and (Get-LnkNames $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk, Sunucuyu Kapat.lnk') 'N8 an old shortcut that cannot be deleted: warning, the rest still done' (($o.Uyarilar -join ' / ') + ' | ' + (Get-LnkNames $k))

# N9-N11 (review round 4): the names follow the panel's language (what the panel and the scripts call the shortcuts),
# not the setup language; the setup language is only the fallback when the panel language is unknown.
$k = New-DesktopFolder 'N9 panel tr kurulum en'
New-TrShortcuts $k
$o = Invoke-NScenario $k 'en' 'tr'
Check ((Get-LnkNames $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.RemovedNames -eq '' -and $o.Written.Count -eq 3) 'N9 English setup, Turkish panel: Turkish shortcuts kept (rewritten in place), none removed' ((Get-LnkNames $k) + ' | removed: ' + $o.RemovedNames)
$k = New-DesktopFolder 'N10 panel en kurulum tr'
New-TrShortcuts $k
$o = Invoke-NScenario $k 'tr' 'en'
Check ((Get-LnkNames $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk' -and $o.RemovedNames -eq 'Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') 'N10 Turkish setup, English panel: English shortcuts replace the Turkish ones' ((Get-LnkNames $k) + ' | removed: ' + $o.RemovedNames)
$script:panelLanguage = 'tr'; $script:SetupLanguage = 'en'
$n1 = (@('panel', 'start', 'stop') | ForEach-Object { Get-ShortcutName $_ }) -join ', '
$n2 = Get-ShortcutName 'stop' 'en'
$script:panelLanguage = $null
$n3 = (@('panel', 'start', 'stop') | ForEach-Object { Get-ShortcutName $_ }) -join ', '
Check ($n1 -eq 'Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat' -and $n2 -eq 'Stop Server' -and $n3 -eq 'Server Panel, Start Server, Stop Server') 'N11 Get-ShortcutName: panel language first, an explicit language wins, setup language when the panel language is unknown' ($n1 + ' | ' + $n2 + ' | ' + $n3)

# ------------------------------------------------------------------ E (new). whole Invoke-Setup with settings and languages
function Assert-Environment { }
# Section K restored the real Select-InstallFolder; mock it again (guarded).
function Select-InstallFolder { if (-not (Test-ScratchPath $script:targetFolder)) { throw ('SAFETY: target outside the scratch folder: ' + $script:targetFolder) }; return $script:targetFolder }
function Assert-NotRunning([string]$target) { }
function Stop-Panel([string]$panelExe) { return $false }
function Get-AppFileList { , @() }
function Confirm-Eula { throw 'TEST: Confirm-Eula must not be called' }
function Test-Administrator { return $script:admin }
function Invoke-FirewallStep([string]$target) { $script:serverRulesOk = $script:fwServer; return $script:fwResult }
# Write-SummaryLine writes the label with -NoNewline: the value is the next record (joined with a newline by Calistir).
function Get-SummaryValue([string]$printed, [string]$label) { $m = [regex]::Match($printed, '(?m)^  ' + [regex]::Escape($label) + ' *: \n([^\n]*)'); if ($m.Success) { return $m.Groups[1].Value }; return $null }
function Copy-Common([string]$kok) { [IO.File]::Copy($Common, [IO.Path]::Combine($kok, 'app\common.ps1'), $true) }
function New-Shortcuts([string]$Folder, [string]$target) { $script:shortcutCall++; if ($script:shortcutError) { throw 'kısayol hatası (taklit)' }; $script:shortcutRemoved }
$script:shortcutRemoved = @()
function Start-PanelProcess([string]$panelExe, [string]$management, [string]$arguments) { $script:panelLaunch.Add($arguments) }
$script:panelLaunch = New-Object System.Collections.Generic.List[string]
# Fresh install: a mocked copy step puts the real common.ps1 and a fake build.ps1 into the target (no other file).
function Copy-AppFiles([string]$targetManagement, [string[]]$list) {
  if (-not (Test-ScratchPath $targetManagement)) { throw ('SAFETY: copy target outside the scratch folder: ' + $targetManagement) }
  [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($targetManagement, 'src'))
  [IO.File]::Copy($Common, [IO.Path]::Combine($targetManagement, 'common.ps1'), $true)
  # The fake build.ps1 records the arguments setup passed (no param block: they arrive in $args).
  $d = '$e = [IO.Path]::Combine([IO.Path]::GetDirectoryName($PSScriptRoot), ''ServerPanel.exe'')' + "`r`n" + '[IO.File]::WriteAllText($e, ''sahte'')' + "`r`n" +
       '[IO.File]::WriteAllText([IO.Path]::Combine($PSScriptRoot, ''build-args.txt''), ($args -join '' ''))' + "`r`n" + 'exit 0' + "`r`n"
  [IO.File]::WriteAllText([IO.Path]::Combine($targetManagement, 'src\build.ps1'), $d, (New-Object Text.UTF8Encoding($true)))
}
function Invoke-SetupRun2([hashtable]$k) {
  $script:panelLaunch.Clear()
  $script:SetupLanguage = $k.Dil; $script:LanguageChosen = [bool]$k.Chosen
  $script:shortcutRemoved = @($k.RemovedNames)
  $o = Invoke-SetupRun $k
  $j = Read-ManagementJson ([IO.Path]::Combine($k.H.RootPath, 'app'))
  $o | Add-Member -NotePropertyName Json -NotePropertyValue $j
  $o | Add-Member -NotePropertyName Launches -NotePropertyValue @($script:panelLaunch)
  $da = [IO.Path]::Combine($k.H.RootPath, 'app\src\build-args.txt')
  $dv = $null; if ([IO.File]::Exists($da)) { $dv = [IO.File]::ReadAllText($da).Trim(); [IO.File]::Delete($da) }
  $o | Add-Member -NotePropertyName BuildArg -NotePropertyValue $dv
  return $o
}
$turkish = '[çğıöşüÇĞİÖŞÜ]'
$newRoot = [IO.Path]::Combine($work, 'E10 fresh')
$o = Invoke-SetupRun2 @{ H = @{ RootPath = $newRoot; Log = [IO.Path]::Combine($newRoot, 'yok.txt') }; Dil = 'en'; Chosen = $true; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Printed -notlike $installError -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $false) 'E10 fresh install in English: Language=en, ChangePowerPlan=false written' ($o.Printed.Substring([Math]::Max(0, $o.Printed.Length - 600)))
Check ($o.Printed.Contains(('=== Minecraft Server Panel ' + $BannerVersion + ': setup ===')) -and $o.Printed.Contains('[1/8] Install folder') -and $o.Printed.Contains('A new installation will be made.') -and $o.Printed.Contains('[8/8] Done') -and $o.Printed.Contains('Setup complete.') -and (Get-SummaryValue $o.Printed 'Panel language') -eq 'English' -and $o.Printed.Contains('Start the server with the "Start Server" shortcut')) 'E10 English banner, steps, summary and hints'
$desktopPath = [Environment]::GetFolderPath('Desktop')
$satirlar = @($o.Printed -split "`n" | Where-Object { $_ -cmatch $turkish -and -not $_.Contains($desktopPath) })
Check ($satirlar.Count -eq 0) 'E10 no Turkish letters anywhere in the English run' ($satirlar -join ' || ')
Check ((Get-SummaryValue $o.Printed 'Firewall') -eq 'ready' -and (Get-SummaryValue $o.Printed 'Shortcuts') -eq 'on the desktop: Server Panel, Start Server, Stop Server' -and (Get-SummaryValue $o.Printed 'Action') -eq 'new installation') 'E10 summary values translated (firewall result, shortcut names)'
Check ($o.BuildArg -ceq '-Language en') 'E10 build.ps1 is called with -Language en (build lines in English)' ([string]$o.BuildArg)

$newRoot = [IO.Path]::Combine($work, 'E11 taze tr')
$o = Invoke-SetupRun2 @{ H = @{ RootPath = $newRoot; Log = [IO.Path]::Combine($newRoot, 'yok.txt') }; Dil = 'tr'; Chosen = $false; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Printed -notlike $installError -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $false -and $o.Printed.Contains(('=== Minecraft Server Panel ' + $BannerVersion + ' (Sunucu Paneli): kurulum ===')) -and $o.Printed.Contains('Kurulum tamamlandı.') -and (Get-SummaryValue $o.Printed 'Panel dili') -eq 'Türkçe' -and (Get-SummaryValue $o.Printed 'Kısayollar') -eq 'masaüstünde: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') 'E11 fresh silent install in Turkish: Language=tr, ChangePowerPlan=false, Turkish output'
Check ($o.BuildArg -ceq '-Language tr') 'E11 build.ps1 is called with -Language tr' ([string]$o.BuildArg)

$h = New-FakeInstall 'E12 eski 2.0' $false
Copy-Common $h.RootPath
$o = Invoke-SetupRun2 @{ H = $h; Dil = 'tr'; Chosen = $false; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Printed -notlike $installError -and $o.Json.ChangePowerPlan -eq $true -and -not (Test-Property $o.Json 'Language') -and $o.Json.PhoneAccess -eq $false -and (Test-Property $o.Json 'PinHash')) 'E12 silent update of a pre-2.1 install: ChangePowerPlan=true added, Language not written, other keys kept' ($o.Json | ConvertTo-Json -Compress)
Check ($o.Printed.Contains('GÜNCELLEME yapılacak') -and $o.Printed.Contains('Güç planı: sunucu açılınca Yüksek Performans''a geçilir')) 'E12 Turkish update output mentions the kept power-plan behaviour'
Stop-Probe $h

$h = New-FakeInstall 'E13 eski en' $false
Copy-Common $h.RootPath
$o = Invoke-SetupRun2 @{ H = $h; Dil = 'en'; Chosen = $true; Fw = 'ready'; FwServer = $true; Replies = @('', 'n'); RemovedNames = @('Sunucu Paneli', 'Sunucuyu Başlat', 'Sunucuyu Kapat') }
Check ($o.Printed -notlike $installError -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $true) 'E13 interactive update of a pre-2.1 install in English: Language=en and ChangePowerPlan=true' ($o.Json | ConvertTo-Json -Compress)
Check (($o.Prompts -join ' | ') -eq (@('  Continue? (Y/n)', '  Open the panel now? (Y/n)', '  Press Enter to close this window') -join ' | ')) 'E13 English prompts in the right order' ($o.Prompts -join ' | ')
Check ($o.Printed.Contains('Old shortcuts replaced: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') -and $o.Launches.Count -eq 0) 'E13 replaced Turkish shortcuts are reported; panel not opened after answering n' (($o.Launches -join ',') + ' || ' + $o.Printed.Substring([Math]::Max(0, $o.Printed.Length - 1500)))
Stop-Probe $h

$h = New-FakeInstall 'E14 yonetici en' $true
Copy-Common $h.RootPath
$o = Invoke-SetupRun2 @{ H = $h; Dil = 'en'; Chosen = $true; Admin = $true; Fw = 'ready'; FwServer = $true }
Check ($o.Launches.Count -eq 0 -and $o.Printed.Contains('Setup is running as administrator, so the panel was not opened from here. Open the panel with the "Server Panel" shortcut on the desktop.') -and @($o.Uyarilar | Where-Object { $_ -like 'Phone access is on; open the panel this way once*' }).Count -eq 1) 'E14 elevated English run: panel not started (ku-1), English shortcut name in the hint' ($o.Printed.Substring([Math]::Max(0, $o.Printed.Length - 500)))
$h = New-FakeInstall 'E15 telefon en' $true
Copy-Common $h.RootPath
$o = Invoke-SetupRun2 @{ H = $h; Dil = 'en'; Chosen = $true; Fw = 'notDone'; FwServer = $false; Quiet = $true }
Check (($o.Launches -join ',') -eq '--no-browser' -and $o.Printed.Contains('Phone access is on, so the panel was restarted in the background.') -and $o.Printed.Contains('If Windows Firewall asks on the first start') -and (Get-SummaryValue $o.Printed 'Firewall') -eq 'not done') 'E15 silent English update with phone access: background restart (--no-browser), first-start advice, translated result'

# E16/E17 (review round 4): in update mode the shortcut names follow the panel's (kept) language, not the setup language.
$h = New-FakeInstall 'E16 eski 2.0 sessiz en' $false
Copy-Common $h.RootPath
$o = Invoke-SetupRun2 @{ H = $h; Dil = 'en'; Chosen = $false; Fw = 'ready'; FwServer = $true; Quiet = $true }
Check ($o.Printed -notlike $installError -and -not (Test-Property $o.Json 'Language') -and $o.Json.ChangePowerPlan -eq $true -and $o.Printed.Contains('Panel language left unchanged: Türkçe')) 'E16 silent update of a Turkish pre-2.1 install on English Windows: Language not written, panel stays Turkish, output English' ($o.Json | ConvertTo-Json -Compress)
Check ((Get-SummaryValue $o.Printed 'Shortcuts') -eq 'on the desktop: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat' -and $o.Printed.Contains('Start the server with the "Sunucuyu Başlat" shortcut')) 'E16 shortcuts keep the Turkish names the Turkish panel and scripts refer to' ((Get-SummaryValue $o.Printed 'Shortcuts') + ' || ' + $o.Printed.Substring([Math]::Max(0, $o.Printed.Length - 600)))
Check ($o.BuildArg -ceq '-Language en') 'E16 build lines follow the setup language (-Language en)' ([string]$o.BuildArg)
Stop-Probe $h

$h = New-FakeInstall 'E17 dil tr secim en' $false
Copy-Common $h.RootPath
[IO.File]::WriteAllText([IO.Path]::Combine($h.Yon, 'management-settings.json'), '{"PhoneAccess":false,"PinHash":null,"Language":"tr","ChangePowerPlan":false}')
$o = Invoke-SetupRun2 @{ H = $h; Dil = 'en'; Chosen = $true; Fw = 'ready'; FwServer = $true; Replies = @('', 'n') }
Check ($o.Printed -notlike $installError -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $false -and $o.Printed.Contains('Panel language left unchanged: Türkçe')) 'E17 Language=tr install, English chosen at the prompt: Language=tr and ChangePowerPlan=false kept' ($o.Json | ConvertTo-Json -Compress)
$lastSummary = $o.Printed.Substring($o.Printed.LastIndexOf('Setup complete.'))   # the final summary, not the one shown before 'Continue?'
Check ((Get-SummaryValue $lastSummary 'Shortcuts') -eq 'on the desktop: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') 'E17 shortcuts named in the panel language (Turkish), not the setup language' (Get-SummaryValue $lastSummary 'Shortcuts')
Stop-Probe $h
$script:panelLanguage = $null

# ------------------------------------------------------------------ DL. build.ps1 -Language (review round 4; real build.ps1 copy, tiny C# source, scratch only)
$DlSource = [IO.Path]::Combine($Work0, 'app\src\build.ps1')
$dlt = $null; $dle = $null
[void][Management.Automation.Language.Parser]::ParseFile($DlSource, [ref]$dlt, [ref]$dle)
$dlb = [IO.File]::ReadAllBytes($DlSource); $dlm = [IO.File]::ReadAllText($DlSource, [Text.Encoding]::UTF8)
Check (@($dle).Count -eq 0 -and $dlb[0] -eq 0xEF -and $dlb[1] -eq 0xBB -and $dlb[2] -eq 0xBF -and -not [regex]::IsMatch($dlm, '[^\r]\n')) 'DL build.ps1 parses, UTF-8 BOM, CRLF'
Check ([IO.File]::ReadAllText($SetupScript, [Text.Encoding]::UTF8).Contains('& $PsExe -NoProfile -ExecutionPolicy Bypass -File $build -Language $script:SetupLanguage')) 'DL setup.ps1 passes the setup language to build.ps1'
$DL = [IO.Path]::Combine($work, 'DL')
function New-DownloadFixture([string]$itemName, [string]$cs, [string]$surum = '3.0.0') {
  $srcDir = [IO.Path]::Combine($DL, $itemName + '\app\src')
  if (-not (Test-ScratchPath $srcDir)) { throw 'SAFETY: DL' }
  [void][IO.Directory]::CreateDirectory($srcDir)
  [IO.File]::Copy($DlSource, [IO.Path]::Combine($srcDir, 'build.ps1'), $true)
  [IO.File]::WriteAllText([IO.Path]::Combine($srcDir, 'ServerPanel.cs'), $cs)
  if ($surum -ne '-') { [IO.File]::WriteAllText([IO.Path]::Combine($DL, $itemName + '\app\VERSION'), $surum) }   # app\VERSION: the app's version (build.ps1 needs it)
  return [IO.Path]::Combine($srcDir, 'build.ps1')
}
function Invoke-DownloadScript([string]$SetupScript, [string[]]$a) {
  $ErrorActionPreference = 'Continue'
  $c = & $px -NoProfile -ExecutionPolicy Bypass -File $SetupScript @a 2>&1 | ForEach-Object { [string]$_ } | Out-String
  return [pscustomobject]@{ Kod = $LASTEXITCODE; Printed = $c }
}
$px = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$goodCs = 'class P { static void Main() { } }'
$badCs = 'class P { static void Main() { int x = ; } }'
$b1 = New-DownloadFixture 'iyi' $goodCs
$o = Invoke-DownloadScript $b1 @('-Language', 'en')
Check ($o.Kod -eq 0 -and $o.Printed.Contains('Built: ') -and $o.Printed.Contains('Phone icons: ') -and $o.Printed -cnotmatch '[çğıöşüÇĞİÖŞÜ]|Derlendi|Telefon simgeleri') 'DL build.ps1 -Language en: English build lines' $o.Printed
$o = Invoke-DownloadScript $b1 @('-Language', 'tr')
Check ($o.Kod -eq 0 -and $o.Printed.Contains('Derlendi: ') -and $o.Printed.Contains('Telefon simgeleri: ') -and -not $o.Printed.Contains('Built:')) 'DL build.ps1 -Language tr: Turkish build lines' $o.Printed
$o = Invoke-DownloadScript $b1 @()
Check ($o.Kod -eq 0 -and $o.Printed.Contains('Derlendi: ') -and $o.Printed.Contains('Telefon simgeleri: ')) 'DL build.ps1 without -Language (manual run): Turkish, as before' $o.Printed
Check ($o.Printed.Contains([IO.Path]::Combine($DL, 'iyi\app\ServerPanel.exe')) -and [IO.File]::Exists([IO.Path]::Combine($DL, 'iyi\app\ServerPanel.exe')) -and [IO.File]::Exists([IO.Path]::Combine($DL, 'iyi\app\panel\icon-180.png'))) 'DL build.ps1 writes app\ServerPanel.exe and app\panel\icon-*.png (renamed outputs)' $o.Printed
$b2 = New-DownloadFixture 'kotu' $badCs
$o = Invoke-DownloadScript $b2 @('-Language', 'en')
Check ($o.Kod -ne 0 -and $o.Printed.Contains('Build failed (exit code ') -and -not $o.Printed.Contains('Derleme')) 'DL build.ps1 -Language en: compile error reported in English, non-zero exit' $o.Printed
$o = Invoke-DownloadScript $b2 @('-Language', 'tr')
Check ($o.Kod -ne 0 -and $o.Printed -match 'Derleme ba\S+ \(\S+ kodu \d') 'DL build.ps1 -Language tr: compile error reported in Turkish' $o.Printed
$o = Invoke-DownloadScript $b1 @('-Language', 'de')
Check ($o.Kod -ne 0 -and -not $o.Printed.Contains('Built') -and -not $o.Printed.Contains('Derlendi')) 'DL build.ps1 -Language de is rejected' $o.Printed
# app\VERSION (update notice feature): the version goes into the exe's version attributes; a missing or invalid file stops the build.
$dlv = (Get-Item -LiteralPath ([IO.Path]::Combine($DL, 'iyi\app\ServerPanel.exe'))).VersionInfo
Check ($dlv.ProductVersion -ceq '3.0.0' -and $dlv.FileVersion -ceq '3.0.0.0') 'DL build.ps1 compiles app\VERSION into the exe (ProductVersion 3.0.0, FileVersion 3.0.0.0)' ($dlv.ProductVersion + ' / ' + $dlv.FileVersion)
$b3 = New-DownloadFixture 'surumsuz' $goodCs '-'
$o = Invoke-DownloadScript $b3 @('-Language', 'en')
Check ($o.Kod -ne 0 -and $o.Printed.Contains('app\VERSION is missing or not in the form X.Y.Z') -and -not [IO.File]::Exists([IO.Path]::Combine($DL, 'surumsuz\app\ServerPanel.exe'))) 'DL build.ps1 -Language en: missing app\VERSION stops the build (English)' $o.Printed
$o = Invoke-DownloadScript $b3 @('-Language', 'tr')
Check ($o.Kod -ne 0 -and $o.Printed.Contains('app\VERSION eksik ya da X.Y.Z bi')) 'DL build.ps1 -Language tr: missing app\VERSION stops the build (Turkish)' $o.Printed
foreach ($kv in @('3.0', 'v3.0.0', '3.0.0.0', '3.0.0-beta', '')) {
  $b4 = New-DownloadFixture 'gecersiz' $goodCs $kv
  $o = Invoke-DownloadScript $b4 @('-Language', 'en')
  Check ($o.Kod -ne 0 -and $o.Printed.Contains('app\VERSION is missing or not in the form X.Y.Z')) ('DL build.ps1: invalid app\VERSION "' + $kv + '" stops the build') $o.Printed
}
$tmpLeft = @([IO.Directory]::GetFiles([IO.Path]::GetTempPath(), 'ServerPanel-version-*.cs'))
Check ($tmpLeft.Count -eq 0) 'DL build.ps1 leaves no temporary version source behind' ($tmpLeft -join ', ')

# ------------------------------------------------------------------ P. the real entry point (separate process; stops in step 1)
$px = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$PK = [IO.Path]::Combine($work, 'P')
[void][IO.Directory]::CreateDirectory($PK)
function New-ProcessMock([string[]]$a) {
  # SAFETY: every run names a scratch folder (-Folder or its alias -Klasor) so the default C:\mcserver is never used.
  $fi = [Array]::FindIndex($a, [Predicate[string]]{ param($x) $x -eq '-Folder' -or $x -eq '-Klasor' })
  if ($fi -lt 0 -or -not (Test-ScratchPath $a[$fi + 1])) { throw ('SAFETY: P run without a scratch -Folder: ' + ($a -join ' ')) }
  $ErrorActionPreference = 'Continue'   # the child's stderr lines (P3) must not stop the harness
  $outputText = & $px -NoProfile -ExecutionPolicy Bypass -File $SetupScript @a 2>&1 | ForEach-Object { [string]$_ } | Out-String
  return [pscustomobject]@{ Kod = $LASTEXITCODE; Printed = $outputText }
}
$bracketDir = [IO.Path]::Combine($PK, 'MC [x]')
$o = New-ProcessMock @('-Language', 'en', '-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts', '-Folder', $bracketDir)
Check ($o.Kod -eq 1 -and $o.Printed.Contains(('=== Minecraft Server Panel ' + $BannerVersion + ': setup ===')) -and $o.Printed.Contains('[1/8] Install folder') -and $o.Printed.Contains('ERROR: The folder path cannot contain square brackets') -and -not $o.Printed.Contains('[2/8]') -and -not [IO.Directory]::Exists($bracketDir)) 'P1 setup.ps1 -Language en: English run, refused in step 1, exit 1, nothing created' $o.Printed
$o = New-ProcessMock @('-Language', 'tr', '-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts', '-Folder', $bracketDir)
Check ($o.Kod -eq 1 -and $o.Printed.Contains(('Minecraft Server Panel ' + $BannerVersion + ' (Sunucu Paneli)')) -and $o.Printed.Contains('[1/8] Kurulum klas') -and $o.Printed.Contains('HATA: Klas') -and -not $o.Printed.Contains('[2/8]')) 'P2 setup.ps1 -Language tr: Turkish run, refused in step 1' $o.Printed
$o = New-ProcessMock @('-Language', 'de', '-Silent', '-Folder', $bracketDir)
Check ($o.Kod -ne 0 -and $o.Printed -match 'Language' -and -not $o.Printed.Contains('[1/8]')) 'P3 -Language de is rejected before anything runs' $o.Printed
$script:uiError = $false
$expectedValue = 'tr'; try { if ([string](Microsoft.PowerShell.Utility\Get-UICulture).TwoLetterISOLanguageName -ine 'tr') { $expectedValue = 'en' } } catch { $expectedValue = 'en' }
$o = New-ProcessMock @('-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts', '-Folder', $bracketDir)
$banner = if ($expectedValue -eq 'en') { ('=== Minecraft Server Panel ' + $BannerVersion + ': setup ===') } else { '(Sunucu Paneli): kurulum ===' }
Check ($o.Kod -eq 1 -and $o.Printed.Contains($banner) -and -not $o.Printed.Contains('Setup language')) ('P4 -Silent without -Language: no question, Windows display language used (' + $expectedValue + ')') $o.Printed
# Decision 7: the same runs with the 2.x parameter names (the original P1-P4 used exactly these).
$o = New-ProcessMock @('-Dil', 'en', '-Sessiz', '-SunucuIndirme', '-GuvenlikDuvariAtla', '-KisayolAtla', '-Klasor', $bracketDir)
Check ($o.Kod -eq 1 -and $o.Printed.Contains(('=== Minecraft Server Panel ' + $BannerVersion + ': setup ===')) -and $o.Printed.Contains('[1/8] Install folder') -and $o.Printed.Contains('ERROR: The folder path cannot contain square brackets') -and -not $o.Printed.Contains('[2/8]') -and -not $o.Printed.Contains('Setup language') -and -not [IO.Directory]::Exists($bracketDir)) 'P5 aliases -Dil en -Sessiz -SunucuIndirme -GuvenlikDuvariAtla -KisayolAtla -Klasor: same as P1' $o.Printed
$o = New-ProcessMock @('-Dil', 'tr', '-Sessiz', '-SunucuIndirme', '-GuvenlikDuvariAtla', '-KisayolAtla', '-Klasor', $bracketDir)
Check ($o.Kod -eq 1 -and $o.Printed.Contains(('Minecraft Server Panel ' + $BannerVersion + ' (Sunucu Paneli)')) -and $o.Printed.Contains('[1/8] Kurulum klas') -and $o.Printed.Contains('HATA: Klas') -and -not $o.Printed.Contains('[2/8]')) 'P6 aliases with -Dil tr: same as P2' $o.Printed
$o = New-ProcessMock @('-Dil', 'de', '-Sessiz', '-Klasor', $bracketDir)
Check ($o.Kod -ne 0 -and $o.Printed -match 'Dil|Language' -and -not $o.Printed.Contains('[1/8]')) 'P7 alias -Dil de is rejected by the same ValidateSet before anything runs' $o.Printed
$o = New-ProcessMock @('-Sessiz', '-SunucuIndirme', '-GuvenlikDuvariAtla', '-KisayolAtla', '-EulaKabul', '-Klasor', $bracketDir)
Check ($o.Kod -eq 1 -and $o.Printed.Contains($banner) -and -not $o.Printed.Contains('Setup language') -and -not $o.Printed.Contains('[2/8]')) ('P8 aliases incl. -EulaKabul, -Sessiz without -Dil: no question, Windows display language (' + $expectedValue + ')') $o.Printed

# ------------------------------------------------------------------ Q. Turkish output identical to the 2.1 (and 2.0) installer
# The old kurulum.ps1 and the new setup.ps1 are dot-sourced in separate child scopes with the same mocks (each mock is
# defined under its 2.x and its v3 name; internal values are given in each version's own vocabulary); the colour + text
# of every Write-Host line, the prompts, the warnings and the return values must be identical in Turkish. The OLD lines
# get exactly these renames before the comparison (and nothing else):
$QRenames = @(
  @('(?<=^H\[Green\]=== )Bedrock Server Panel 2\.1(?= \(Sunucu Paneli\): kurulum ===$)', ('Minecraft Server Panel ' + $BannerVersion)),  # product name and version in the banner
  @('MCSunucuPaneli', 'MinecraftServerPanel'),            # %LOCALAPPDATA% folder
  @('Minecraft Sunucu Paneli', 'Minecraft Server Panel'), # firewall rule group (decision 2)
  @('SunucuPaneli', 'ServerPanel'),                     # panel exe / process name
  @('_yonetim', 'app'),
  @('Kurulum\.cmd', 'Setup.cmd'), @('kurulum\.ps1', 'setup.ps1'), @('guncelle\.ps1', 'update.ps1'), @('derle\.ps1', 'build.ps1'),
  @('ortak\.ps1', 'common.ps1'), @('baslat\.ps1', 'start.ps1'), @('kapat\.ps1', 'stop.ps1'), @('geri-yukle\.ps1', 'restore.ps1'),
  @('sunucu-host\.ps1', 'server-host.ps1'), @('yonetim-ayarlari\.json', 'management-settings.json'),
  @('\\kaynak\\', '\src\'), @('\\loglar\b', '\logs'), @('\\yedekler\b', '\backups'),
  @('Yonetim-Ayari-Yaz', 'Write-ManagementSetting'), @('(?<![\w-])Ayar-Yaz\b', 'Write-ServerProperty'),
  @('--tarayici-yok', '--no-browser'),
  @('(?<![\w-])-IlkKurulum\b', '-FirstInstall'), @('(?<![\w-])-GuvenlikDuvariAtla\b', '-SkipFirewall'), @('(?<![\w-])-KisayolAtla\b', '-SkipShortcuts'),
  @('(?<![\w-])-SunucuIndirme\b', '-SkipServerDownload'), @('(?<![\w-])-EulaKabul\b', '-AcceptEula'), @('(?<![\w-])-Sessiz\b', '-Silent'),
  @('(?<![\w-])-Klasor\b', '-Folder'), @('(?<![\w-])-Dil\b', '-Language')
)
# Return values (D: lines) that are internal values renamed in v3 (the Turkish words are still shown via Get-FirewallResultText).
$QValues = @{ 'D:hazır' = 'D:ready'; 'D:kısmen' = 'D:partial'; 'D:yapılmadı' = 'D:notDone'; 'D:atlandı' = 'D:skipped'; 'D:denetlenemedi' = 'D:unchecked' }
$script:qUsed = @{}
function Convert-QLine([string]$s) {
  if ($QValues.ContainsKey($s)) { $script:qUsed[$s] = $true; return $QValues[$s] }
  foreach ($p in $QRenames) { if ([regex]::IsMatch($s, $p[0])) { $script:qUsed[$p[0]] = $true; $s = [regex]::Replace($s, $p[0], $p[1].Replace('$', '$$')) } }
  return $s
}
$QScenario = {
  param([string]$SetupScript, [bool]$isNew, [scriptblock]$prepareBlock, [scriptblock]$runBlock)
  . $SetupScript
  $DefaultFolder = $SafeDefault; $VarsayilanKlasor = $SafeDefault
  $RepoDir = $QRepo; $SourceDir = [IO.Path]::Combine($QRepo, 'app'); $Depo = $QRepo; $Kaynak = [IO.Path]::Combine($QRepo, 'app')
  $script:KurulumDili = 'tr'; $script:SetupLanguage = 'tr'
  $script:MigrationLocalAppData = $TestLad
  function Get-DesktopFolder { $TestDesktop }
  function Get-StartupFolder { $TestStart }
  function Get-LegacyFirewallPrograms([string]$root) { @() }
  $script:replies.Clear(); $script:promptList.Clear()
  $script:qIsNew = $isNew
  function Read-Host([string]$Prompt) { $script:promptList.Add($Prompt); if ($script:replies.Count -gt 0) { return $script:replies.Dequeue() }; return '' }
  . $prepareBlock
  $recordList = @(& { try { & $runBlock } catch { 'ATILDI:' + $_.Exception.GetType().Name + ':' + $_.Exception.Message } } 6>&1)
  $lineText = New-Object System.Collections.Generic.List[string]; $buffer = $null
  foreach ($k in $recordList) {
    if ($k -is [System.Management.Automation.InformationRecord]) {
      $parca = '[' + [string]$k.MessageData.ForegroundColor + ']' + [string]$k.MessageData
      if ($null -ne $buffer) { $buffer += $parca } else { $buffer = 'H' + $parca }
      if (-not $k.MessageData.NoNewLine) { $lineText.Add($buffer); $buffer = $null }
    } else {
      if ($null -ne $buffer) { $lineText.Add($buffer); $buffer = $null }
      $lineText.Add('D:' + [string]$k)
    }
  }
  if ($null -ne $buffer) { $lineText.Add($buffer) }
  if ($isNew) { $uy = $script:warnings.ToArray() } else { $uy = $script:uyarilar.ToArray() }
  [pscustomobject]@{ OutputLines = $lineText.ToArray(); Prompts = @($script:promptList); Uyarilar = $uy }
}
function Compare-QRun([string]$itemName, [string]$oldScript, [string]$oldName, [scriptblock]$prepareBlock, [scriptblock]$runOld, [scriptblock]$runNew) {
  $oldOne = @(& $QScenario $oldScript $false $prepareBlock $runOld)[-1]
  $newO = @(& $QScenario $SetupScript $true $prepareBlock $runNew)[-1]
  $es = @($oldOne.OutputLines | ForEach-Object { Convert-QLine $_ }); $ys = @($newO.OutputLines)
  $difference = ''
  for ($i = 0; $i -lt [Math]::Max($es.Count, $ys.Count); $i++) { if ($es[$i] -cne $ys[$i]) { $difference = 'line ' + $i + ': OLD ' + $es[$i] + ' || NEW ' + $ys[$i]; break } }
  $ei = @($oldOne.Prompts | ForEach-Object { Convert-QLine $_ }); $eu = @($oldOne.Uyarilar | ForEach-Object { Convert-QLine $_ })
  if (-not $difference -and (($ei -join '|') -cne ($newO.Prompts -join '|'))) { $difference = 'prompts: ' + ($ei -join '|') + ' || ' + ($newO.Prompts -join '|') }
  if (-not $difference -and (($eu -join '|') -cne ($newO.Uyarilar -join '|'))) { $difference = 'warnings: ' + ($eu -join '|') + ' || ' + ($newO.Uyarilar -join '|') }
  Check (-not $difference -and $es.Count -gt 0) ('Q ' + $itemName + ': Turkish output identical to ' + $oldName + ' (' + $es.Count + ' lines)') $difference
}
# Firewall mocks under both names. $script:qFw holds v3 states ('done' | 'equivalent' | 'ERROR'); the 2.x mock maps them.
$fwFake = {
  function Get-FirewallState([string]$program, $rules) { $d = $script:qFw[$program]; if ($d -eq 'ERROR') { throw 'okuma hatası (taklit)' }; if (-not $d) { return 'missing' }; return $d }
  function Convert-QProgram([string]$p) { if ($p.EndsWith('\_yonetim\SunucuPaneli.exe')) { return $p.Substring(0, $p.Length - 26) + '\app\ServerPanel.exe' }; if ($p.EndsWith('\bedrock_server.exe') -and -not $p.EndsWith('\bedrock\bedrock_server.exe')) { return $p.Substring(0, $p.Length - 18) + 'bedrock\bedrock_server.exe' }; return $p }
  function GD-Durum([string]$program, $ruleSet) { $d = $script:qFw[(Convert-QProgram $program)]; if ($d -eq 'ERROR') { throw 'okuma hatası (taklit)' }; if (-not $d) { return 'eksik' }; return @{ done = 'tamam'; equivalent = 'esdeger' }[$d] }
  function Get-PublicNetworks { @($script:qCommon) }
  function Ortak-Aglar { @($script:qCommon) }
  function Invoke-FirewallScript($targets, [int[]]$interfaces, [string[]]$legacyPrograms) {
    if (-not $script:qUac) { return [pscustomobject]@{ Started = $false; Code = $null; Messages = @(); Error = 'iptal (taklit)' } }
    foreach ($h in @($targets)) { $script:qFw[$h.Program] = 'done' }
    if (@($interfaces).Count -gt 0) { $script:qCommon = @() }
    return [pscustomobject]@{ Started = $true; Code = 0; Messages = @('rules (taklit)', 'ERROR: yarım kaldı (taklit)'); Error = $null }
  }
  function GD-Uygula($targetList, [int[]]$ifaceList) {
    if (-not $script:qUac) { return [pscustomobject]@{ Basladi = $false; Kod = $null; Mesajlar = @(); Hata = 'iptal (taklit)' } }
    foreach ($h in @($targetList)) { $script:qFw[(Convert-QProgram $h.Program)] = 'done' }
    if (@($ifaceList).Count -gt 0) { $script:qCommon = @() }
    return [pscustomobject]@{ Basladi = $true; Kod = 0; Mesajlar = @('kurallar (taklit)', 'HATA: yarım kaldı (taklit)'); Hata = $null }
  }
  $Sessiz = $script:qSilent; $Silent = $script:qSilent; $GuvenlikDuvariAtla = $script:qSkip; $SkipFirewall = $script:qSkip
  foreach ($y in @($script:qReply)) { if ($null -ne $y) { $script:replies.Enqueue($y) } }
}
# Fixtures read by both installers (2.x and v3 layout side by side).
$qCurrent = New-InstallFolder 'q guncel' $true $false 'ikisi'
# The 2.x installer prints the real desktop path (its shortcut step is mocked; only the path is printed), v3 the scratch one.
$RealDesktop = [Environment]::GetFolderPath('Desktop')
$qWithPhone = New-InstallFolder 'q telefonlu' $true $true 'ikisi'
$qScenarios = @(
  @{ Ad = 'firewall C1 (update, equivalent rules)'; Hedef = $qCurrent; Fw = @{ (Get-BdsPath $qCurrent) = 'equivalent' } },
  @{ Ad = 'firewall C2 (fresh install, accepted)'; Hedef = $newOne; Fw = @{} },
  @{ Ad = 'firewall C3 (fresh install, declined)'; Hedef = $newOne; Fw = @{}; Uac = $false },
  @{ Ad = 'firewall C5 (phone access on)'; Hedef = $qWithPhone; Fw = @{ (Get-BdsPath $qWithPhone) = 'equivalent' }; Uac = $false },
  @{ Ad = 'firewall C7 (Public, Enter)'; Hedef = $qCurrent; Fw = @{ (Get-BdsPath $qCurrent) = 'done' }; CommonFile = @($cafe) },
  @{ Ad = 'firewall C8 (Public, e)'; Hedef = $qCurrent; Fw = @{ (Get-BdsPath $qCurrent) = 'done' }; CommonFile = @($cafe); Reply = @('e') },
  @{ Ad = 'firewall C10 (Public, -Silent)'; Hedef = $qCurrent; Fw = @{ (Get-BdsPath $qCurrent) = 'done' }; CommonFile = @($cafe); Quiet = $true },
  @{ Ad = 'firewall C11 (fresh, Public, evet, bad answer first)'; Hedef = $newOne; Fw = @{}; CommonFile = @($cafe); Reply = @('belki', 'evet') },
  @{ Ad = 'firewall C12 (skipped)'; Hedef = $qCurrent; Fw = @{}; Atla = $true },
  @{ Ad = 'firewall C13 (read error)'; Hedef = $qCurrent; Fw = @{ (Get-BdsPath $qCurrent) = 'ERROR' } }
)
$script:qPaths = @((Get-KPath 'MC [Sunucu]'), (Get-KPath 'MC [Sunucu'), $installed, '\\sunucu\pay\x', 'C:\Program Files\x', 'C:\Windows\x', 'C:\', $RepoDir,
                    [IO.Path]::Combine($RepoDir, 'alt'), (Get-BdsPath $qCurrent), [IO.Path]::Combine($qCurrent, 'ic'), (Get-KPath 'yeni normal'), 'Q:\yok\x', '')
# Whole Invoke-Setup mocks (both names).
$qInstallFake = {
  # 3.0 adds a LAN warning after a declined/skipped firewall step (tested in the migration suite, C); not in 2.x output.
  function Write-LanFirewallWarning { }
  function Ortam-Denetle { }
  function Assert-Environment { }
  function Klasor-Belirle { if (-not (Test-ScratchPath $script:qRoot)) { throw ('SAFETY: ' + $script:qRoot) }; return $script:qRoot }
  function Select-InstallFolder { if (-not (Test-ScratchPath $script:qRoot)) { throw ('SAFETY: ' + $script:qRoot) }; return $script:qRoot }
  function Calisma-Denetle([string]$targetPath) { }
  function Assert-NotRunning([string]$target) { }
  function Panel-Durdur([string]$panelExe) { return $false }
  function Stop-Panel([string]$panelExe) { return $false }
  function Uygulama-Listesi { , @('a.ps1', 'b.ps1') }
  function Get-AppFileList { , @('a.ps1', 'b.ps1') }
  function Dosyalari-Kopyala([string]$targetApp, [string[]]$itemList) { }
  function Copy-AppFiles([string]$targetManagement, [string[]]$list) { }
  function Kisayollari-Olustur([string]$klasor, [string]$targetPath) { if ($script:qShortcutError) { throw 'kısayol hatası (taklit)' } }
  function New-Shortcuts([string]$Folder, [string]$target) { if ($script:qShortcutError) { throw 'kısayol hatası (taklit)' } }
  function Yonetici-Mi { return $script:qAdmin }
  function Test-Administrator { return $script:qAdmin }
  function Guvenlik-Duvari-Adimi([string]$targetPath) { $script:sunucuKurallariVar = $script:qFwServer; return @{ ready = 'hazır'; partial = 'kısmen'; notDone = 'yapılmadı'; skipped = 'atlandı'; unchecked = 'denetlenemedi' }[$script:qFwResult] }
  function Invoke-FirewallStep([string]$target) { $script:serverRulesOk = $script:qFwServer; return $script:qFwResult }
  function Yerel-IPler { , @('192.0.2.10', '198.51.100.7') }
  function Get-LocalIPs { , @('192.0.2.10', '198.51.100.7') }
  function Paneli-Baslat([string]$panelExe, [string]$yonetim, [string]$argList) { Write-Host ('PANEL BASLATILDI ' + $argList) }
  function Start-PanelProcess([string]$panelExe, [string]$management, [string]$arguments) { Write-Host ('PANEL BASLATILDI ' + $arguments) }
  function Surecler([string]$itemName, [string]$pathValue) { @() }
  function Get-ProcessesByPath([string]$name, [string]$path) { @() }
  $Sessiz = $script:qSilent; $KisayolAtla = $script:qSkipShortcuts; $SunucuIndirme = $true
  $Silent = $script:qSilent; $SkipShortcuts = $script:qSkipShortcuts; $SkipServerDownload = $true
  foreach ($y in @($script:qReply)) { if ($null -ne $y) { $script:replies.Enqueue($y) } }
}
$qInstalls = @(
  @{ Ad = 'update, interactive, Enter everywhere'; PhoneOn = $false; Reply = @(); Fw = 'ready'; FwS = $true },
  @{ Ad = 'update, interactive, h to opening the panel, phone on'; PhoneOn = $true; Reply = @('', 'h'); Fw = 'ready'; FwS = $true },
  @{ Ad = 'update, elevated'; PhoneOn = $false; Admin = $true; Fw = 'ready'; FwS = $true },
  @{ Ad = 'update, elevated, phone on, -Silent'; PhoneOn = $true; Admin = $true; Quiet = $true; Fw = 'ready'; FwS = $true },
  @{ Ad = 'update, -Silent, firewall partial without server rules'; PhoneOn = $false; Quiet = $true; Fw = 'partial'; FwS = $false },
  @{ Ad = 'update, -Silent, shortcut error'; PhoneOn = $false; Quiet = $true; ShortcutFails = $true; Fw = 'unchecked'; FwS = $false },
  @{ Ad = 'update, -SkipShortcuts, elevated'; PhoneOn = $false; Admin = $true; KisayolAtla = $true; Fw = 'skipped'; FwS = $false },
  @{ Ad = 'update, declined at "Devam edilsin mi?"'; PhoneOn = $false; Reply = @('h'); Fw = 'ready'; FwS = $true })

$qNo = 0
foreach ($ref in @(@{ ScriptFile = $V21Script; Ad = '2.1'; On = 'Q'; LineFilter = $null }, @{ ScriptFile = $OriginalScript; Ad = '2.0'; On = 'Q0'; LineFilter = '^H\[[^\]]*\](=== |  Panel dili|  Güç planı: )' })) {
  $rb = $ref.ScriptFile; $ra = $ref.Ad; $on = $ref.On
  foreach ($q in $qScenarios) {
    $script:qTarget = $q.Hedef; $script:qFwFirst = $q.Fw; $script:qCommonFirst = $(if ($q.CommonFile) { @($q.CommonFile) } else { @() }); $script:qUacFirst = ($q.Uac -ne $false)
    $script:qSilent = [bool]$q.Quiet; $script:qSkip = [bool]$q.Atla; $script:qReply = @($q.Reply)
    $hz = { $script:qFw = $script:qFwFirst.Clone(); $script:qCommon = @($script:qCommonFirst); $script:qUac = $script:qUacFirst; . $fwFake }
    Compare-QRun ($on + ' ' + $q.Ad) $rb $ra $hz { Guvenlik-Duvari-Adimi $script:qTarget; 'KURALLAR:' + $script:sunucuKurallariVar } { Invoke-FirewallStep $script:qTarget; 'KURALLAR:' + $script:serverRulesOk }
  }
  Compare-QRun ($on + ' Get-InstallFolderProblem on 14 paths') $rb $ra { } { foreach ($y in $script:qPaths) { 'YOL ' + $y + ' => ' + [string](Klasor-Denetle $y) } } { foreach ($y in $script:qPaths) { 'YOL ' + $y + ' => ' + [string](Get-InstallFolderProblem $y) } }
  Compare-QRun ($on + ' Get-ServerNameProblem') $rb $ra { } { foreach ($a in @('', 'a;b', ('x' * 51), "a`tb", 'İyi Ad')) { [string](Sunucu-Adi-Hatasi $a) } } { foreach ($a in @('', 'a;b', ('x' * 51), "a`tb", 'İyi Ad')) { [string](Get-ServerNameProblem $a) } }
  Compare-QRun ($on + ' Read-YesNo prompts and hint') $rb $ra { foreach ($y in @('belki', 'H', '', 'evet')) { $script:replies.Enqueue($y) } } { Sor-EH 'Soru 1?' $true; Sor-EH 'Soru 2?' $false; Sor-EH 'Soru 3?' $true } { Read-YesNo 'Soru 1?' $true; Read-YesNo 'Soru 2?' $false; Read-YesNo 'Soru 3?' $true }
  Compare-QRun ($on + ' Confirm-Eula declined') $rb $ra { foreach ($y in @('x', 'hayır')) { $script:replies.Enqueue($y) } } { Eula-Onayla } { Confirm-Eula }
  Compare-QRun ($on + ' Confirm-Eula -Silent') $rb $ra { $Sessiz = $true; $Silent = $true } { Eula-Onayla } { Confirm-Eula }
  Compare-QRun ($on + ' Confirm-Eula -AcceptEula') $rb $ra { $EulaKabul = $true; $AcceptEula = $true } { Eula-Onayla } { Confirm-Eula }
  Compare-QRun ($on + ' Read-ServerName') $rb $ra { foreach ($y in @('a;b', '  Benim   Sunucum ')) { $script:replies.Enqueue($y) } } { Sunucu-Adi-Sor } { Read-ServerName }
  Compare-QRun ($on + ' Read-ServerName -Silent') $rb $ra { $Sessiz = $true; $Silent = $true } { Sunucu-Adi-Sor } { Read-ServerName }
  Compare-QRun ($on + ' Write-SetupWarning / Write-Step / Write-SummaryLine') $rb $ra { } { Uyari 'deneme'; Adim 3 'Başlık'; Ozet-Satiri 'Klasör' 'C:\x' 'Yellow'; Soluk 's'; Tamam 't'; Bilgi 'b' } { Write-SetupWarning 'deneme'; Write-Step 3 'Başlık'; Write-SummaryLine 'Klasör' 'C:\x' 'Yellow'; Write-Muted 's'; Write-Ok 't'; Write-Info 'b' }

  # Whole installer. Against 2.0 the lines added in 2.1 (banner, panel-settings lines, "Panel dili" summary line) are
  # filtered out (as in the original harness); against 2.1 nothing is filtered.
  foreach ($q in $qInstalls) {
    $qNo++
    $oldH = New-FakeInstall ('Q' + $qNo + ' eski') $q.PhoneOn 'eski' $V21Common
    $newH = New-FakeInstall ('Q' + $qNo + ' yeni') $q.PhoneOn
    $script:qSilent = [bool]$q.Quiet; $script:qSkipShortcuts = [bool]$q.KisayolAtla; $script:qAdmin = [bool]$q.Admin; $script:qShortcutError = [bool]$q.ShortcutFails
    $script:qFwResult = $q.Fw; $script:qFwServer = $q.FwS; $script:qReply = @($q.Reply)
    # Each installer gets its own fake install (2.x layout / v3 layout); the folder name is the same length.
    $script:qRoot = $oldH.RootPath
    $oldOne = @(& $QScenario $rb $false $qInstallFake { Kurulum-Yap })[-1]
    $script:qRoot = $newH.RootPath
    $newO = @(& $QScenario $SetupScript $true $qInstallFake { Invoke-Setup })[-1]
    $es = @($oldOne.OutputLines | Where-Object { -not $ref.LineFilter -or $_ -notmatch $ref.LineFilter } | ForEach-Object { Convert-QLine ($_.Replace($oldH.RootPath, '<KOK>').Replace($RealDesktop, '<MASAUSTU>')) })
    $ys = @($newO.OutputLines | Where-Object { -not $ref.LineFilter -or $_ -notmatch $ref.LineFilter } | ForEach-Object { $_.Replace($newH.RootPath, '<KOK>').Replace($TestDesktop, '<MASAUSTU>') })
    $difference = ''
    for ($i = 0; $i -lt [Math]::Max($es.Count, $ys.Count); $i++) { if ($es[$i] -cne $ys[$i]) { $difference = 'line ' + $i + ': OLD ' + $es[$i] + ' || NEW ' + $ys[$i]; break } }
    if (-not $difference -and ((@($oldOne.Prompts | ForEach-Object { Convert-QLine $_ }) -join '|') -cne ($newO.Prompts -join '|'))) { $difference = 'prompts differ' }
    if (-not $difference -and ((@($oldOne.Uyarilar | ForEach-Object { Convert-QLine ($_.Replace($oldH.RootPath, '<KOK>')) }) -join '|') -cne (@($newO.Uyarilar | ForEach-Object { $_.Replace($newH.RootPath, '<KOK>') }) -join '|'))) { $difference = 'warnings differ' }
    Check (-not $difference -and $es.Count -gt 5) ($on + ' Invoke-Setup ' + $q.Ad + ': identical to ' + $ra + $(if ($ref.LineFilter) { ' apart from banner/settings lines' } else { '' }) + ' (' + $es.Count + ' lines)') $difference
    if ($ref.LineFilter) {
      $newLines = @($newO.OutputLines | Where-Object { $_ -match $ref.LineFilter })
      $expectedExtra = 4
      if ($q.Ad -like '*declined*') { $expectedExtra = 1 }
      Check ($newLines.Count -eq $expectedExtra -and $newLines[0] -match ('Minecraft Server Panel ' + [regex]::Escape($BannerVersion) + ' \(Sunucu Paneli\): kurulum')) ($on + ' Invoke-Setup ' + $q.Ad + ': only the expected new lines vs 2.0 (' + $expectedExtra + ')') ($newLines -join ' || ')
    }
    Stop-Probe $oldH; Stop-Probe $newH
  }
}
Write-Host ('INFO  Q renames actually applied to old lines: ' + ((@($script:qUsed.Keys) | Sort-Object) -join ' ; '))

# ------------------------------------------------------------------ R. READMEs and Setup.cmd (contract G, H, F)
# Personal data that must not appear in the READMEs. Nothing personal is written in this file: the list is built at run
# time from the current Windows user name and the optional MSP_PRIVATE_PATTERNS (literal texts separated by ';', e.g.
# real names), plus generic patterns (user profile paths, mail addresses, links to a real GitHub user).
$privateParts = New-Object System.Collections.Generic.List[string]
if ([Environment]::UserName.Length -ge 3) { $privateParts.Add([regex]::Escape([Environment]::UserName)) }
foreach ($x in ([string]$env:MSP_PRIVATE_PATTERNS -split ';')) { if ($x.Trim().Length -ge 3) { $privateParts.Add([regex]::Escape($x.Trim())) } }
$privateParts.AddRange([string[]]@('[A-Za-z]:\\Users\\', '@gmail', 'github\.com/(?!<)'))
$PrivatePattern = '(?i)' + ($privateParts -join '|')
$en = [IO.File]::ReadAllText($ReadmeEn, [Text.Encoding]::UTF8)
$tr = [IO.File]::ReadAllText($ReadmeTr, [Text.Encoding]::UTF8)
Check ($en.StartsWith("# Minecraft Server Panel`r`n`r`n**English** | [Türkçe](README.tr.md)`r`n")) 'R README.md is English, titled Minecraft Server Panel, links to README.tr.md at the top'
Check ($tr.StartsWith("# Minecraft Server Panel (Sunucu Paneli)`r`n`r`n[English](README.md) | **Türkçe**`r`n")) 'R README.tr.md is Turkish and links to README.md at the top'
$appDataName = [regex]::Match([IO.File]::ReadAllText($Common, [Text.Encoding]::UTF8), "Combine\(\`$LocalAppData, '([^']+)', 'playit'\)").Groups[1].Value
foreach ($p in @(@{ N = 'README.md'; T = $en; U = 'https://github.com/<user-name>/minecraft-server-panel'; G = 'High Performance'; L = 'Language (Dil)'; S = 'Start Server' },
                 @{ N = 'README.tr.md'; T = $tr; U = 'https://github.com/<kullanıcı-adı>/minecraft-server-panel'; G = 'Yüksek Performans'; L = 'Dil'; S = 'Sunucuyu Başlat' })) {
  Check ($p.T.Contains($p.U) -and $p.T.Contains($p.U + '.git')) ('R ' + $p.N + ': download/clone with a placeholder user name')
  Check ($p.T.Contains('`-Language') -and $p.T.Contains('`-Dil`') -and $p.T.Contains($p.G) -and $p.T.Contains('**' + $p.L + ':**') -and $p.T.Contains('GucPlaniDegistir') -eq $false -and $p.T.Contains('ChangePowerPlan') -eq $false) ('R ' + $p.N + ': describes the language choice, -Language (and the 2.x name -Dil) and the power-plan option, no internal key')
  Check ($p.T.Contains('**Server Panel**') -and $p.T.Contains('**Sunucu Paneli**') -and $p.T.Contains($p.S)) ('R ' + $p.N + ': names the shortcuts of both languages')
  Check ($p.T -notmatch $PrivatePattern) ('R ' + $p.N + ': no personal data, no real GitHub user') (@([regex]::Matches($p.T, $PrivatePattern) | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ' ')
  $rb = [IO.File]::ReadAllBytes([IO.Path]::Combine([IO.Path]::GetDirectoryName($ReadmeTr), $p.N))
  Check (-not ($rb[0] -eq 0xEF -and $rb[1] -eq 0xBB) -and -not [regex]::IsMatch($p.T, '[^\r]\n')) ('R ' + $p.N + ': no BOM, CRLF')
  Check ($p.T.Contains("Remove-NetFirewallRule -Group '" + $FirewallGroup + "'") -and $FirewallGroup -ceq 'Minecraft Server Panel' -and $appDataName -ceq 'MinecraftServerPanel' -and $p.T.Contains('%LOCALAPPDATA%\' + $appDataName)) ('R ' + $p.N + ': internal names (firewall group, data folder) match the code (Minecraft Server Panel, MinecraftServerPanel)')
  Check ($p.T -notmatch 'Kurulum\.cmd|kurulum\.ps1|_yonetim|SunucuPaneli\.exe|guncelle\.ps1|yonetim-ayarlari|MCSunucuPaneli|Minecraft Sunucu Paneli') ('R ' + $p.N + ': no 2.x file / folder / group names left') (@([regex]::Matches($p.T, 'Kurulum\.cmd|kurulum\.ps1|_yonetim|SunucuPaneli\.exe|guncelle\.ps1|yonetim-ayarlari|MCSunucuPaneli|Minecraft Sunucu Paneli') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ', ')
}
Check (($en -replace '\s+', ' ').Contains('the power plan option stays **on**') -and ($tr -replace '\s+', ' ').Contains('güç planı ayarı **açık** kalır')) 'R both READMEs: updating a pre-2.1 install keeps the power-plan option on'
Check ($en.Replace('Sunucuyu Başlat', '').Replace('Türkçe', '') -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'R README.md: the only Turkish words are names (Türkçe, Sunucuyu Başlat)' (@([regex]::Matches($en, '\S*[çğıöşüÇĞİÖŞÜ]\S*') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ' ')
# Review round 4: README.md uses the English panel's own labels (read from panel.js's en dictionary; keys renamed in v3).
$pjs = [IO.File]::ReadAllText([IO.Path]::Combine($Work0, 'app\panel\panel.js'), [Text.Encoding]::UTF8)
$labels = @(@{ K = 'internet.title'; V = 'Online play (playit.gg)' }, @{ K = 'internet.key'; V = 'Online play' }, @{ K = 'internet.unlink'; V = 'Unlink' },
               @{ K = 'internet.linkAccount'; V = 'Link a playit.gg account' }, @{ K = 'internet.link'; V = 'Link' }, @{ K = 'allowlist.title'; V = 'Allowlist' },
               @{ K = 'internet.agentDownloadTitle'; V = 'Download the playit agent' }, @{ K = 'phone.title'; V = 'Phone access' }, @{ K = 'common.retry'; V = 'Try again' })
$missingUi = @($labels | Where-Object { -not $pjs.Contains("'" + $_.K + "': '" + $_.V + "'") } | ForEach-Object { $_.K })
$missingRd = @($labels | Where-Object { -not $en.Contains('**' + $_.V + '**') } | ForEach-Object { $_.V })
Check ($missingUi.Count -eq 0 -and $missingRd.Count -eq 0) 'R README.md: card, switch and button names are the English UI labels (Online play, Unlink, Link a playit.gg account, Allowlist, ...)' (('not in panel.js: ' + ($missingUi -join ', ')) + ' | not in README.md: ' + ($missingRd -join ', '))
$oldName = @('Join over the internet', 'Remove connection', 'Link your playit.gg account', 'allowed players', 'playit tool') | Where-Object { $en.Contains($_) }
Check (@($oldName).Count -eq 0) 'R README.md: none of the old labels that the English UI does not show' (@($oldName) -join ', ')
Check (($en -replace '\s+', ' ').Contains("recreated with names in the panel's language") -and ($tr -replace '\s+', ' ').Contains('panelin dilindeki adlarla yeniden oluşturulur')) 'R both READMEs: update recreates the shortcuts with names in the panel language'
Check ($en.Contains("`r`n## Java Edition server (optional)`r`n") -and $tr.Contains("`r`n## Java Edition sunucusu (isteğe bağlı)`r`n")) 'R both READMEs: a Java Edition server section'
Check ($pjs.Contains("'javaSetup.title': 'Install the Java server (Paper)'") -and $en.Contains('**Install the Java server (Paper)**') -and $pjs.Contains("'javaSetup.title': 'Java sunucusunu kur (Paper)'") -and $tr.Contains('**Java sunucusunu kur (Paper)**')) 'R both READMEs: the Java setup card is named with the panel''s own label'
foreach ($p in @(@{ N = 'README.md'; T = $en }, @{ N = 'README.tr.md'; T = $tr })) {
  Check ($p.T.Contains('fill-data.papermc.io') -and $p.T.Contains('Adoptium') -and $p.T.Contains('25565') -and $p.T.Contains('https://aka.ms/MinecraftEULA') -and $p.T.Contains('SHA-256')) ('R ' + $p.N + ': Java section names the download sources, the EULA, the checksum and the port')
}
Check ($pjs.Contains("'banner.javaFirewallButton': 'Add the rules'") -and $en.Contains('**Add the rules**') -and $pjs.Contains("'banner.javaFirewallButton': 'Kuralları ekle'") -and $tr.Contains('**Kuralları ekle**') -and
       ($en -replace '\s+', ' ').Contains('TCP 25565 allowed only on private networks and only from the local network') -and ($tr -replace '\s+', ' ').Contains('TCP 25565 yalnızca özel ağlarda ve yalnızca yerel ağdan izinli')) 'R both READMEs: the Java firewall rules and the panel button that adds them'
$cmdBytes = [IO.File]::ReadAllBytes($CmdPath)
$cmdText = [Text.Encoding]::ASCII.GetString($cmdBytes)
Check (@($cmdBytes | Where-Object { $_ -gt 127 }).Count -eq 0 -and -not [regex]::IsMatch($cmdText, '[^\r]\n') -and $cmdText.Contains('Kurulum tamamlanamadi, hata kodu: %EXIT_CODE%') -and $cmdText.Contains('Setup did not complete, error code: %EXIT_CODE%') -and $cmdText.Contains('First right-click the ZIP file') -and $cmdText.Contains('-File "%~dp0setup.ps1" %*')) 'R Setup.cmd: ASCII only, CRLF, messages in both languages, same launch line (setup.ps1)'
$codeValue = [IO.File]::ReadAllText($SetupScript, [Text.Encoding]::UTF8)
Check ($codeValue.Contains("[ValidateSet('tr', 'en')]") -and $codeValue.Contains("[Alias('Dil')]") -and $codeValue.Contains('$ProductName          = ''Minecraft Server Panel''') -and $codeValue.Contains('$Version              = ''''') -and $codeValue.Contains('[IO.Path]::Combine($SourceDir, ''VERSION'')') -and $Version -ceq $BannerVersion -and $Version -cmatch '^3\.[1-9][0-9]*$') 'R setup.ps1: -Language tr|en parameter (alias -Dil), product name and version 3.x (X.Y of app\VERSION)'
$allCode = [IO.File]::ReadAllText($Common, [Text.Encoding]::UTF8)
$pa = [regex]::Match($allCode, '\$PlayitProgramName\s*=\s*''([^'']*)''').Groups[1].Value
Check ($pa -eq 'Minecraft Server Panel 3.0' -and $pa.Length -le 30 -and $pa -notmatch '[^\x20-\x7E]') 'R common.ps1 (other group) $PlayitProgramName is "Minecraft Server Panel 3.0" (ASCII, <= 30)' $pa

# ------------------------------------------------------------------ S. panel update lock (app\app-update.ps1 runs setup while it holds it)
# A fresh dot-source in a child scope (earlier sections replaced Assert-NotRunning with mocks). The lock name has the test suffix.
$selfLock = & {
  . $SetupScript
  $DefaultFolder = [IO.Path]::Combine($work, 'no-default-folder')
  $target = [IO.Path]::Combine($work, 'self-lock')
  [void][IO.Directory]::CreateDirectory($target)
  $parentPid = [int](Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $PID)).ParentProcessId
  $old = $env:MSP_APP_UPDATER_PID
  $outcome = [ordered]@{}
  $outcome.Name = $AppUpdateMutexName
  $outcome.FreeNoVariable = $(try { Assert-NotRunning $target; 'ok' } catch { 'refused: ' + $_.Exception.Message })
  $held = New-Object System.Threading.Mutex($true, $AppUpdateMutexName)
  try {
    $env:MSP_APP_UPDATER_PID = $null
    $outcome.HeldNoVariable = $(try { Assert-NotRunning $target; 'ok' } catch { 'refused: ' + $_.Exception.Message })
    $env:MSP_APP_UPDATER_PID = [string]$PID
    $outcome.HeldOwnPid = $(try { Assert-NotRunning $target; 'ok' } catch { 'refused: ' + $_.Exception.Message })
    $env:MSP_APP_UPDATER_PID = 'x' + $parentPid
    $outcome.HeldGarbage = $(try { Assert-NotRunning $target; 'ok' } catch { 'refused: ' + $_.Exception.Message })
    $env:MSP_APP_UPDATER_PID = [string]$parentPid
    $outcome.HeldParentPid = $(try { Assert-NotRunning $target; 'ok' } catch { 'refused: ' + $_.Exception.Message })
  } finally {
    $env:MSP_APP_UPDATER_PID = $old
    $held.ReleaseMutex(); $held.Dispose()
  }
  [pscustomobject]$outcome
}
Check ($selfLock.Name -like 'Local\MinecraftServerPanel.AppUpdate*' -and ($null -eq $env:MSP_TEST_MUTEX_SUFFIX -or $selfLock.Name -ceq ('Local\MinecraftServerPanel.AppUpdate.' + $env:MSP_TEST_MUTEX_SUFFIX))) ('S the AppUpdate lock name (with the test suffix): ' + $selfLock.Name)
Check ($selfLock.FreeNoVariable -ceq 'ok') 'S lock free: Assert-NotRunning passes' $selfLock.FreeNoVariable
Check ($selfLock.HeldNoVariable -like 'refused:*' -and ($selfLock.HeldNoVariable.Contains('panelden güncelleniyor') -or $selfLock.HeldNoVariable.Contains('being updated from the panel'))) 'S lock held, setup started by hand: refused (the panel is being updated)' $selfLock.HeldNoVariable
Check ($selfLock.HeldOwnPid -like 'refused:*' -and $selfLock.HeldGarbage -like 'refused:*') 'S lock held, MSP_APP_UPDATER_PID naming another process (its own id) or not a number: refused' ($selfLock.HeldOwnPid + ' | ' + $selfLock.HeldGarbage)
Check ($selfLock.HeldParentPid -ceq 'ok') 'S lock held, MSP_APP_UPDATER_PID = the parent process (the updater): passes (no self-lock)' $selfLock.HeldParentPid
Check ([IO.File]::ReadAllText($SetupScript, [Text.Encoding]::UTF8).Contains("'java-update.ps1', 'app-update.ps1',")) 'S app-update.ps1 is a required file'

# ------------------------------------------------------------------ cleanup: every probe started here has exited
Set-Location -LiteralPath $S
$finish = (Get-Date).AddSeconds(20)
do {
  $leftovers = @(Get-Process -Name ServerPanel, SunucuPaneli -ErrorAction SilentlyContinue | Where-Object { $pathValue = $null; try { $pathValue = $_.Path } catch { }; $pathValue -and $pathValue.StartsWith($S, [StringComparison]::OrdinalIgnoreCase) })
  if ($leftovers.Count -eq 0) { break }
  Start-Sleep -Milliseconds 300
} while ((Get-Date) -lt $finish)
Check ($leftovers.Count -eq 0) 'Z no probe process from this scratch folder is still running' ($leftovers.Count.ToString())
Write-Host ''
Write-Host ('RESULT: ' + $script:elapsed + ' passed, ' + $script:restLeft + ' failed')

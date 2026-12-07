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
$Calisma0 = $RepoRoot
$HistV20 = Get-HistoryTree $HistoryV20Review
$HistV21 = Get-HistoryTree $HistoryV21
# probe\ServerPanel.exe: built here from probe\Probe.cs (a 3-second logger, no network).
[void][IO.Directory]::CreateDirectory([IO.Path]::Combine($S, 'probe'))
& ([IO.Path]::Combine($env:WINDIR, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')) /nologo /target:winexe /r:System.Windows.Forms.dll ('/out:' + [IO.Path]::Combine($S, 'probe\ServerPanel.exe')) ([IO.Path]::Combine($PSScriptRoot, 'probe\Probe.cs')) | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'probe\Probe.cs did not compile' }
$Betik = [IO.Path]::Combine($Calisma0, 'setup.ps1')
$QDepo = $Calisma0
$OrijinalBetik = [IO.Path]::Combine($HistV20, 'kurulum.ps1')   # kurulum.ps1 2.0 (+ review fixes, git history), for section Q0
$V21Betik = [IO.Path]::Combine($HistV21, 'kurulum.ps1')             # kurulum.ps1 2.1 (git history), for section Q
$V21Ortak = [IO.Path]::Combine($HistV21, '_yonetim\ortak.ps1')      # ortak.ps1 2.1 (git history), the 2.1 settings writer
$Ortak = [IO.Path]::Combine($Calisma0, 'app\common.ps1')
$CmdYolu = [IO.Path]::Combine($Calisma0, 'Setup.cmd')
$OnceBetik = [IO.Path]::Combine($PSScriptRoot, 'fixtures\before-r1\kurulum.ps1')     # kurulum.ps1 before round ku-r1 (control runs only; 2.x names; not in git history)
$Beni = [IO.Path]::Combine($Calisma0, 'README.tr.md')     # Turkish README (the earlier checks)
$BeniEn = [IO.Path]::Combine($Calisma0, 'README.md')
$Probe = [IO.Path]::Combine($S, 'probe\ServerPanel.exe')
$Calisma = [IO.Path]::Combine($S, 'work')
foreach ($f in @($Betik, $OrijinalBetik, $V21Betik, $V21Ortak, $Ortak, $CmdYolu, $OnceBetik, $Beni, $BeniEn, $Probe)) { if (-not [IO.File]::Exists($f)) { throw ('missing input: ' + $f) } }
if (-not $Calisma.StartsWith($S + '\')) { throw 'SAFETY: work folder' }
Set-Location -LiteralPath $S
if ([IO.Directory]::Exists($Calisma)) { [IO.Directory]::Delete($Calisma, $true) }
[void][IO.Directory]::CreateDirectory($Calisma)

$script:gecen = 0; $script:kalan = 0
function Kontrol([bool]$kosul, [string]$ad, [string]$ayrinti) {
  if ($kosul) { $script:gecen++; Write-Host ('PASS  ' + $ad) }
  else { $script:kalan++; Write-Host ('FAIL  ' + $ad + $(if ($ayrinti) { '  >> ' + $ayrinti } else { '' })) -ForegroundColor Red }
}

# ------------------------------------------------------------------ 0. static checks
$t = $null; $e = $null
[void][Management.Automation.Language.Parser]::ParseFile($Betik, [ref]$t, [ref]$e)
Kontrol (@($e).Count -eq 0) '0 setup.ps1 parses with 0 errors (PowerShell 5.1)' (($e | ForEach-Object { $_.Message }) -join '; ')
$b = [IO.File]::ReadAllBytes($Betik)
Kontrol ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) '0 setup.ps1 keeps its UTF-8 BOM'
$metin = [IO.File]::ReadAllText($Betik, [Text.Encoding]::UTF8)
Kontrol (-not [regex]::IsMatch($metin, '[^\r]\n')) '0 setup.ps1 has CRLF line endings only'
# Code lines only (comments mention Start-Process too).
$kodMetni = @(($metin -split "`r`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
$spSayisi = [regex]::Matches($kodMetni, 'Start-Process\s').Count
$wdDegerleri = @([regex]::Matches($kodMetni, '-WorkingDirectory\s+([^\s;)]+)') | ForEach-Object { $_.Groups[1].Value })
Kontrol ($spSayisi -eq 3 -and $wdDegerleri.Count -eq 3 -and @($wdDegerleri | Where-Object { $_ -ne '$env:SystemRoot' }).Count -eq 0) '0 every Start-Process (3) passes -WorkingDirectory $env:SystemRoot; none uses the install folder (ku-3, ku-r1)' ('Start-Process: ' + $spSayisi + ', -WorkingDirectory: ' + ($wdDegerleri -join ', '))
Kontrol ($kodMetni.Contains('try { Start-Process $EulaUrl -WorkingDirectory $env:SystemRoot; Start-Process $PrivacyUrl -WorkingDirectory $env:SystemRoot }') -and
         $kodMetni.Contains('$p = Start-Process -FilePath $PsExe -ArgumentList @(''-NoProfile'', ''-NonInteractive'', ''-ExecutionPolicy'', ''Bypass'', ''-EncodedCommand'', $encoded) -Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -PassThru')) '0 the two call sites still start exactly the same targets (EULA/privacy URLs; elevated powershell.exe -EncodedCommand) (ku-r1)'
Kontrol ($metin.Contains('Read-YesNo (Get-SetupText ''Bu ağ "Özel" yapılsın mı?'' ''Switch this network to "Private"?'') $false)')) '0 Public->Private question defaults to No in both languages (ku-6)'
# Decision 7: the 2.x parameter names are accepted as aliases (checked here on the parsed script; section P runs them).
$parametreler = (Get-Command -Name $Betik).Parameters
$aliasTablosu = [ordered]@{ Language = 'Dil'; Folder = 'Klasor'; Silent = 'Sessiz'; AcceptEula = 'EulaKabul'; SkipServerDownload = 'SunucuIndirme'; SkipFirewall = 'GuvenlikDuvariAtla'; SkipShortcuts = 'KisayolAtla' }
$aliasEksik = @($aliasTablosu.Keys | Where-Object { -not $parametreler.ContainsKey($_) -or @($parametreler[$_].Aliases) -notcontains $aliasTablosu[$_] } | ForEach-Object { $_ + '/' + $aliasTablosu[$_] })
Kontrol ($aliasEksik.Count -eq 0) '0 decision 7: every 2.x parameter name is an [Alias()] of its new parameter (-Dil, -Klasor, -Sessiz, -EulaKabul, -SunucuIndirme, -GuvenlikDuvariAtla, -KisayolAtla)' ($aliasEksik -join ', ')
$switchler = @('Silent', 'AcceptEula', 'SkipServerDownload', 'SkipFirewall', 'SkipShortcuts')
Kontrol (@($switchler | Where-Object { $parametreler[$_].ParameterType -ne [System.Management.Automation.SwitchParameter] }).Count -eq 0 -and $parametreler['Language'].ParameterType -eq [string] -and $parametreler['Folder'].ParameterType -eq [string]) '0 parameter types unchanged (5 switches, -Language and -Folder strings)'

. $Betik
Kontrol ($null -ne (Get-Command Start-PanelProcess -CommandType Function -ErrorAction SilentlyContinue)) '0 dot-sourcing only defines the functions'
$dosyaListesi = Get-AppFileList
$surumDosyasi = ([IO.File]::ReadAllText([IO.Path]::Combine($Calisma0, 'app\VERSION'))).Trim()
Kontrol ($surumDosyasi -cmatch '^[0-9]+\.[0-9]+\.[0-9]+$' -and $Version -ceq ($surumDosyasi -replace '\.[0-9]+$', '') -and $LayoutVersion -ceq '3.0') '0 setup.ps1 banner version = X.Y of app\VERSION; the 2.x migration texts keep the layout version 3.0' ($Version + ' / ' + $surumDosyasi)
Kontrol ($RequiredFiles -ccontains 'VERSION' -and $dosyaListesi -ccontains 'VERSION' -and @($dosyaListesi | Where-Object { $_ -like '*.json' -or $_ -like '*.exe' }).Count -eq 0) '0 app\VERSION is a required file and is in the copied app file list (no runtime data)' ($dosyaListesi -join ', ')
$GercekKlasorBelirle = ${function:Select-InstallFolder}    # section E mocks it; section K restores the real one
$GercekKisayollar = ${function:New-Shortcuts}; $GercekGD = ${function:Invoke-FirewallStep}; $GercekEula = ${function:Confirm-Eula}
# 3.0 migration hooks: %LOCALAPPDATA%, the desktop and the Startup folder are scratch folders for the whole run, and the
# 2.x firewall rules of an installation come from $script:eskiKurallar (root -> program paths) instead of Get-NetFirewallRule.
$TestLad = [IO.Path]::Combine($Calisma, 'localappdata'); $TestMasaustu = [IO.Path]::Combine($Calisma, 'masaustu'); $TestBaslangic = [IO.Path]::Combine($Calisma, 'baslangic')
foreach ($k in @($TestLad, $TestMasaustu, $TestBaslangic)) { [void][IO.Directory]::CreateDirectory($k) }
$script:MigrationLocalAppData = $TestLad
function Get-DesktopFolder { $TestMasaustu }
function Get-StartupFolder { $TestBaslangic }
$script:eskiKurallar = @{}
function Get-LegacyFirewallPrograms([string]$root) { @($script:eskiKurallar[$root] | Where-Object { $_ }) }
# -Language carries [ValidateSet('tr','en')] after dot-sourcing; replace it with a plain variable so tests can set and clear it.
Remove-Variable -Name Language -Scope Script -Force -ErrorAction SilentlyContinue
$script:Language = $null
# SAFETY: a code path that falls back to the default install folder (e.g. -Silent without -Folder with the real
# Select-InstallFolder) must never reach a real install: the default is a scratch path for the whole run.
$GuvenliVarsayilan = [IO.Path]::Combine($Calisma, 'varsayilan-klasor-yok')
$DefaultFolder = $GuvenliVarsayilan
function Scratch-Mi([string]$yol) { $yol -and [IO.Path]::GetFullPath($yol).StartsWith($S + '\', [StringComparison]::OrdinalIgnoreCase) }
if (-not (Scratch-Mi $DefaultFolder)) { throw 'SAFETY: default folder is not in the scratch folder' }

# Runs a scriptblock and separates its pipeline output from its Write-Host lines (information stream).
function Calistir([scriptblock]$sb) {
  $kayit = @(& $sb 6>&1)
  $donus = @($kayit | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
  $bilgi = @($kayit | Where-Object { $_ -is [System.Management.Automation.InformationRecord] })
  $yazi = @($bilgi | ForEach-Object { [string]$_.MessageData }) -join "`n"
  return [pscustomobject]@{ Donus = $donus; Yazi = $yazi; Kayit = $bilgi }
}
function Satir-Rengi($r, [string]$parca) {
  foreach ($k in $r.Kayit) { if (([string]$k.MessageData).Contains($parca)) { return [string]$k.MessageData.ForegroundColor } }
  return $null
}

# Console prompts: answers come from a queue (empty answer = Enter); every prompt text is recorded.
$script:yanitlar = New-Object System.Collections.Generic.Queue[string]
$script:istemler = New-Object System.Collections.Generic.List[string]
function Read-Host([string]$Prompt) {
  $script:istemler.Add($Prompt)
  if ($script:yanitlar.Count -gt 0) { $v = $script:yanitlar.Dequeue(); if ($v -eq '<NULL>') { return $null }; return $v }
  return ''
}
# The elevated step is always mocked: records what it would do, never starts a process.
$script:uacCagrilari = New-Object System.Collections.Generic.List[object]
$script:uacKabul = $true
$script:gdDurum = @{}
$script:ortakAglar = @()
function Invoke-FirewallScript($targets, [int[]]$interfaces, [string[]]$legacyPrograms, [string[]]$legacyAnyGroup) {
  $script:uacCagrilari.Add([pscustomobject]@{ Hedefler = @(@($targets) | ForEach-Object { $_.Name }); Arayuzler = @($interfaces); Eski = @($legacyPrograms | Where-Object { $_ }); Grupsuz = @($legacyAnyGroup | Where-Object { $_ }) })
  if (-not $script:uacKabul) {
    return [pscustomobject]@{ Started = $false; Code = $null; Messages = @(); Error = 'The operation was canceled by the user. (taklit)' }
  }
  foreach ($h in @($targets)) { $script:gdDurum[$h.Program] = 'done' }
  if (@($interfaces).Count -gt 0) { $script:ortakAglar = @() }
  if (@($legacyPrograms | Where-Object { $_ }).Count -gt 0 -and -not $script:eskiKalir) { foreach ($k in @($script:eskiKurallar.Keys)) { $script:eskiKurallar[$k] = @() } }
  return [pscustomobject]@{ Started = $true; Code = 0; Messages = @('rules (taklit)'); Error = $null }
}

# ------------------------------------------------------------------ C. firewall step with mocked firewall state
function Get-FirewallState([string]$program, $rules) {
  $d = $script:gdDurum[$program]
  if ($d -eq 'ERROR') { throw 'okuma hatası (taklit)' }
  if (-not $d) { return 'missing' }
  return $d
}
function Get-PublicNetworks { @($script:ortakAglar) }
$kafe = [pscustomobject]@{ Name = 'KafeWiFi'; InterfaceAlias = 'Wi-Fi'; InterfaceIndex = 17; NetworkCategory = 'Public' }

# Fake installation. Layout 'yeni' = v3 (app\common.ps1, app\management-settings.json), 'eski' = 2.x (_yonetim\ortak.ps1,
# _yonetim\yonetim-ayarlari.json), 'ikisi' = both (only for section Q, where the 2.x and the v3 installer read the same folder).
function Kurulum-Klasoru([string]$ad, [bool]$guncelleme, [bool]$telefonAcik, [string]$duzen = 'yeni') {
  $kok = [IO.Path]::Combine($Calisma, $ad)
  if (-not (Scratch-Mi $kok)) { throw 'SAFETY: fixture' }
  if ($duzen -ne 'eski') {
    $yon = [IO.Path]::Combine($kok, 'app')
    [void][IO.Directory]::CreateDirectory($yon)
    if ($guncelleme) { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'common.ps1'), '# sahte', (New-Object Text.UTF8Encoding($true))) }
    if ($telefonAcik) { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'management-settings.json'), '{"PhoneAccess":true,"PinHash":"pbkdf2$1$QQ==$QQ=="}') }
    else { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'management-settings.json'), '{"PhoneAccess":false,"PinHash":null}') }
  }
  if ($duzen -ne 'yeni') {
    $yon = [IO.Path]::Combine($kok, '_yonetim')
    [void][IO.Directory]::CreateDirectory($yon)
    if ($guncelleme) { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'ortak.ps1'), '# sahte', (New-Object Text.UTF8Encoding($true))) }
    if ($telefonAcik) { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'yonetim-ayarlari.json'), '{"TelefonErisimi":true,"PinOzet":"pbkdf2$1$QQ==$QQ=="}') }
    else { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'yonetim-ayarlari.json'), '{"TelefonErisimi":false,"PinOzet":null}') }
  }
  # The server sits in bedrock\ in 3.0 and at the root in 2.x ('ikisi': both).
  if ($guncelleme -and $duzen -ne 'eski') { [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($kok, 'bedrock')); [IO.File]::WriteAllText([IO.Path]::Combine($kok, 'bedrock\bedrock_server.exe'), 'sahte') }
  if ($guncelleme -and $duzen -ne 'yeni') { [IO.File]::WriteAllText([IO.Path]::Combine($kok, 'bedrock_server.exe'), 'sahte') }
  return $kok
}
$guncel = Kurulum-Klasoru 'guncel' $true $false
$telefonlu = Kurulum-Klasoru 'telefonlu' $true $true
$yeni = [IO.Path]::Combine($Calisma, 'yeni')    # does not exist yet: fresh install, no settings file
function Bds([string]$k) { [IO.Path]::Combine($k, 'bedrock\bedrock_server.exe') }
function Pnl([string]$k) { [IO.Path]::Combine($k, 'app\ServerPanel.exe') }

function Sifirla {
  $script:warnings.Clear(); $script:uacCagrilari.Clear(); $script:istemler.Clear(); $script:yanitlar.Clear()
  $script:uacKabul = $true; $script:ortakAglar = @(); $script:gdDurum = @{}
  $script:Silent = $false; $script:SkipFirewall = $false
  $script:serverRulesOk = $null
  $script:eskiKurallar = @{}; $script:eskiKalir = $false
}
function Uac-Metni { ($script:uacCagrilari | ForEach-Object { ($_.Hedefler -join '+') + '/' + ($_.Arayuzler -join ',') }) -join ' | ' }

Sifirla
$script:gdDurum[(Bds $guncel)] = 'equivalent'
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($script:uacCagrilari.Count -eq 0 -and $r.Donus.Count -eq 1 -and $r.Donus[0] -eq 'ready' -and $script:warnings.Count -eq 0) 'C1 update, phone off, server rules equivalent, panel rules missing: no UAC, ready, no warning' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))
Kontrol ($script:serverRulesOk -eq $true) 'C1 server rules flagged as present'
Kontrol ($r.Yazi -like '*Panel: kurallar şimdi gerekmiyor*' -and $r.Yazi -notlike '*Panelin telefondan açılabilmesi için*') 'C1 panel deferral line instead of "kural eklenmesi gerekiyor"'

Sifirla
$r = Calistir { Invoke-FirewallStep $yeni }
Kontrol ((Uac-Metni) -eq 'Minecraft sunucusu+Panel/') 'C2 fresh install: ONE UAC prompt covering server and panel rules (§11.5)' (Uac-Metni)
Kontrol ($r.Donus.Count -eq 1 -and $r.Donus[0] -eq 'ready' -and $script:serverRulesOk -eq $true) 'C2 fresh install accepted: ready, server rules present' ($r.Donus -join ',')

Sifirla
$script:uacKabul = $false
$r = Calistir { Invoke-FirewallStep $yeni }
Kontrol ((Uac-Metni) -eq 'Minecraft sunucusu+Panel/' -and $r.Donus[0] -eq 'notDone' -and $script:serverRulesOk -eq $false) 'C3 fresh install declined: notDone, server rules flagged missing (first-start advice stays)' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))

Sifirla
$script:gdDurum[(Bds $guncel)] = 'missing'
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ((Uac-Metni) -eq 'Minecraft sunucusu+Panel/' -and $r.Donus[0] -eq 'ready') 'C4 update, phone off, server rules missing: panel rules ride along on the same prompt' (Uac-Metni)

Sifirla
$script:gdDurum[(Bds $telefonlu)] = 'equivalent'
$script:uacKabul = $false
$r = Calistir { Invoke-FirewallStep $telefonlu }
Kontrol ((Uac-Metni) -eq 'Panel/') 'C5 update, phone access ON (app\management-settings.json PhoneAccess), panel rules missing: panel is required, UAC for panel only' (Uac-Metni)
Kontrol ($r.Donus[0] -eq 'notDone' -and $script:serverRulesOk -eq $true) 'C5 declined: notDone, but server rules still flagged present (no misleading first-start advice)' ($r.Donus -join ',')

Sifirla
$script:gdDurum[(Bds $telefonlu)] = 'done'; $script:gdDurum[(Pnl $telefonlu)] = 'done'
$r = Calistir { Invoke-FirewallStep $telefonlu }
Kontrol ($script:uacCagrilari.Count -eq 0 -and $r.Donus[0] -eq 'ready' -and $r.Yazi -notlike '*şimdi gerekmiyor*') 'C6 everything present: ready, no UAC, no deferral line'

Sifirla
$script:gdDurum[(Bds $guncel)] = 'done'
$script:ortakAglar = @($kafe)
$r = Calistir { Invoke-FirewallStep $guncel }
$soru = @($script:istemler | Where-Object { $_ -like '*"Özel" yapılsın mı?*' })
Kontrol ($soru.Count -eq 1 -and $soru[0].EndsWith('(e/H)')) 'C7 Public network: question shows (e/H) (ku-6)' ($script:istemler -join ' | ')
Kontrol ($script:uacCagrilari.Count -eq 0 -and $r.Donus[0] -eq 'partial') 'C7 Enter keeps the network Public: no UAC, partial (ku-6)' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))
Kontrol (@($script:warnings | Where-Object { $_ -like 'Ağ profili Ortak bırakıldı*' }).Count -eq 1) 'C7 warning "Ağ profili Ortak bırakıldı" recorded'
Kontrol ((Satir-Rengi $r 'Kafe, okul, otel') -eq 'Yellow') 'C7 "Kafe, okul, otel" caution printed in yellow' (Satir-Rengi $r 'Kafe, okul, otel')
Kontrol ($script:serverRulesOk -eq $true) 'C7 server rules flagged present (no first-start advice for partial)'

Sifirla
$script:gdDurum[(Bds $guncel)] = 'done'
$script:ortakAglar = @($kafe)
$script:yanitlar.Enqueue('e')
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ((Uac-Metni) -eq 'Panel/17' -and $r.Donus[0] -eq 'ready') 'C8 answer e: profile change, panel rules ride along on that prompt, ready' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))
$uacAciklama = $r.Yazi
Kontrol ($uacAciklama -like '*panel için 2 gelen kuralı*' -and $uacAciklama -like '*ağ profilini "Özel" yapmak*') 'C8 UAC explanation lists both parts'

Sifirla
$script:gdDurum[(Bds $guncel)] = 'done'
$script:ortakAglar = @($kafe)
$script:yanitlar.Enqueue('E')
$script:uacKabul = $false
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($r.Donus[0] -eq 'notDone' -and $script:serverRulesOk -eq $true) 'C9 answer E then UAC declined: notDone, server rules still flagged present' ($r.Donus -join ',')

Sifirla
$script:Silent = $true
$script:gdDurum[(Bds $guncel)] = 'done'
$script:ortakAglar = @($kafe)
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($script:istemler.Count -eq 0 -and $script:uacCagrilari.Count -eq 0 -and $r.Donus[0] -eq 'partial') 'C10 -Silent on Public: no question, no UAC, partial (unchanged)' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))
Kontrol (@($script:warnings | Where-Object { $_ -like 'Sessiz kurulumda ağ profili değiştirilmez*' }).Count -eq 1) 'C10 -Silent warning recorded'

Sifirla
$script:ortakAglar = @($kafe)
$script:yanitlar.Enqueue('evet')
$r = Calistir { Invoke-FirewallStep $yeni }
Kontrol ((Uac-Metni) -eq 'Minecraft sunucusu+Panel/17' -and $r.Donus[0] -eq 'ready') 'C11 fresh install on Public + evet: one prompt for server, panel and profile' (Uac-Metni)

Sifirla
$script:SkipFirewall = $true
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($r.Donus[0] -eq 'skipped' -and $script:serverRulesOk -eq $false -and $script:uacCagrilari.Count -eq 0) 'C12 -SkipFirewall: skipped, nothing done'

Sifirla
$script:gdDurum[(Bds $guncel)] = 'ERROR'
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($r.Donus[0] -eq 'unchecked' -and $script:serverRulesOk -eq $false -and $script:uacCagrilari.Count -eq 0) 'C13 rules cannot be read: unchecked, server rules flagged unknown'

# 3.0: 2.x rules of this installation (old group, _yonetim / root program paths) are deleted on the same prompt.
$eskiProgramlar = @([IO.Path]::Combine($guncel, 'bedrock_server.exe'), [IO.Path]::Combine($guncel, '_yonetim\SunucuPaneli.exe'))
Sifirla
$script:gdDurum[(Bds $guncel)] = 'missing'
$script:eskiKurallar[$guncel] = $eskiProgramlar
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ((Uac-Metni) -eq 'Minecraft sunucusu+Panel/' -and ($script:uacCagrilari[0].Eski -join '|') -eq ($eskiProgramlar -join '|') -and ($script:uacCagrilari[0].Grupsuz -join '|') -ceq ($eskiProgramlar -join '|') -and $r.Donus[0] -eq 'ready') 'C14 2.x rules + new server rules missing: ONE prompt adds the new rules (panel rides along) and deletes the 2.x ones' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))
Kontrol ($r.Yazi -like '*bu kurulumun 2.x programları için kalan eski kuralları silmek (bedrock_server.exe, SunucuPaneli.exe; "Minecraft Sunucu Paneli" grubunda ya da grupsuz)*' -and $r.Yazi -like '*2.x sürümünden kalan eski kurallar silindi.*') 'C14 the prompt explanation lists the deletion; removal verified afterwards' $r.Yazi

Sifirla
$script:gdDurum[(Bds $guncel)] = 'equivalent'
$script:eskiKurallar[$guncel] = $eskiProgramlar
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ((Uac-Metni) -eq 'Panel/' -and $script:uacCagrilari[0].Eski.Count -eq 2 -and $r.Donus[0] -eq 'ready' -and $r.Yazi -notlike '*şimdi gerekmiyor*') 'C15 only 2.x rules to delete (new server rules present, phone off): one prompt, panel rules ride along' ((Uac-Metni) + ' / ' + ($r.Donus -join ','))

Sifirla
$script:gdDurum[(Bds $guncel)] = 'equivalent'
$script:eskiKurallar[$guncel] = $eskiProgramlar
$script:eskiKalir = $true
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($r.Donus[0] -eq 'partial' -and $r.Yazi -like '*Bazı eski (2.x) güvenlik duvarı kuralları silinemedi*') 'C16 2.x rules still there after the prompt: partial with a warning' ($r.Donus -join ',')

Sifirla
$script:gdDurum[(Bds $guncel)] = 'equivalent'
$script:eskiKurallar[$guncel] = $eskiProgramlar
$script:uacKabul = $false
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($r.Donus[0] -eq 'notDone' -and $script:uacCagrilari.Count -eq 1) 'C17 2.x rules, UAC declined: notDone' ($r.Donus -join ',')


# ------------------------------------------------------------------ D. panel launch with [ ] in the folder (ku-3)
function Probe-Kur([string]$ad) {
  $kok = [IO.Path]::Combine($Calisma, $ad)
  $yon = [IO.Path]::Combine($kok, 'app')
  [void][IO.Directory]::CreateDirectory($yon)
  $exe = [IO.Path]::Combine($yon, 'ServerPanel.exe')
  [IO.File]::Copy($Probe, $exe, $true)
  return @{ Kok = $kok; Yon = $yon; Exe = $exe; Log = [IO.Path]::Combine($yon, 'probe-log.txt') }
}
function Log-Bekle($h, [int]$ms) {
  $bitis = (Get-Date).AddMilliseconds($ms)
  while ((Get-Date) -lt $bitis) {
    if ([IO.File]::Exists($h.Log)) { Start-Sleep -Milliseconds 300; return @([IO.File]::ReadAllLines($h.Log) | Where-Object { $_ }) }
    Start-Sleep -Milliseconds 100
  }
  return @()
}
function Probe-Bitsin($h) {
  $bitis = (Get-Date).AddSeconds(10)
  while (@(Get-ProcessesByPath 'ServerPanel' $h.Exe).Count -gt 0 -and (Get-Date) -lt $bitis) { Start-Sleep -Milliseconds 200 }
}

foreach ($ad in 'MC Sunucu', 'MC [Sunucu]', 'MC Sunucu]', 'MC [Sunucu') {
  $h = Probe-Kur $ad
  Set-Location -LiteralPath $h.Yon       # current location with brackets too (Start-Process globbed it)
  $script:warnings.Clear()
  $r = Calistir { Start-PanelInBackground $h.Exe $h.Yon }
  $satirlar = @(Log-Bekle $h 8000)
  Kontrol ($satirlar.Count -eq 1 -and $satirlar[0] -eq ('CWD=' + $h.Yon + '|ARGS=--no-browser|')) ('D Start-PanelInBackground starts the panel in "' + $ad + '" with --no-browser and the literal working folder') (($satirlar -join ' / ') + ' ' + ($script:warnings -join ' / '))
  Kontrol ($r.Yazi -like '*arka planda yeniden başlatıldı*' -and $script:warnings.Count -eq 0) ('D "' + $ad + '": success message, no warning') ($script:warnings -join ' / ')
  $r = Calistir { Start-PanelInBackground $h.Exe $h.Yon }
  Start-Sleep -Milliseconds 700
  Kontrol (@([IO.File]::ReadAllLines($h.Log) | Where-Object { $_ }).Count -eq 1) ('D "' + $ad + '": not started twice while the panel runs')
  Probe-Bitsin $h
  [IO.File]::Delete($h.Log)
  $hata = $null
  try { Start-PanelProcess $h.Exe $h.Yon '' } catch { $hata = $_.Exception.Message }
  $satirlar = @(Log-Bekle $h 8000)
  Kontrol ($null -eq $hata -and $satirlar.Count -eq 1 -and $satirlar[0] -eq ('CWD=' + $h.Yon + '|ARGS=|')) ('D Start-PanelProcess (Panel şimdi açılsın mı? path) works in "' + $ad + '"') ([string]$hata + ' ' + ($satirlar -join ' / '))
  Probe-Bitsin $h
  Set-Location -LiteralPath $S
}
# Control: the old call really failed for a matched [ ] folder (so the D tests are meaningful).
$h = Probe-Kur 'eski MC [Sunucu]'
[IO.File]::Delete($h.Log) 2>$null
$eski = 'başladı'
try { Start-Process -FilePath $h.Exe -ArgumentList '--no-browser' -WorkingDirectory $h.Yon } catch { $eski = 'hata' }
Start-Sleep -Milliseconds 1500
Kontrol ($eski -eq 'hata' -and -not [IO.File]::Exists($h.Log)) 'D control: the old Start-Process -WorkingDirectory call fails for "eski MC [Sunucu]"' $eski
Probe-Bitsin $h

# ------------------------------------------------------------------ E. whole Invoke-Setup with mocked side effects (ku-1, ku-3, first-start advice)
$script:yonetici = $false
$script:gdSonuc = 'ready'; $script:gdSunucu = $true
$script:kisayolHata = $false
$script:kisayolCagri = 0
$script:hedefKlasor = $null
function Assert-Environment { }
function Select-InstallFolder { if (-not (Scratch-Mi $script:hedefKlasor)) { throw ('SAFETY: target outside the scratch folder: ' + $script:hedefKlasor) }; return $script:hedefKlasor }
function Assert-NotRunning([string]$target) { }
function Stop-Panel([string]$panelExe) { return $false }
function Get-AppFileList { , @() }
function Copy-AppFiles([string]$targetManagement, [string[]]$list) { }
function Confirm-Eula { throw 'TEST: Confirm-Eula must not be called' }
function New-Shortcuts([string]$Folder, [string]$target) { $script:kisayolCagri++; if ($script:kisayolHata) { throw 'kısayol hatası (taklit)' } }
function Test-Administrator { return $script:yonetici }
function Invoke-FirewallStep([string]$target) { $script:serverRulesOk = $script:gdSunucu; return $script:gdSonuc }
function Get-LocalIPs { , @('192.0.2.10') }
Kontrol ((${function:New-Shortcuts}).ToString() -like '*taklit*' -and (${function:Stop-Panel}).ToString() -notlike '*Kill*') 'E mocks are active (no real shortcuts, no process kills)'

# A fake install whose build.ps1 "builds" the panel by copying the probe. Layout 'yeni' (v3, default) or 'eski' (2.x, for section Q).
function Sahte-Kurulum([string]$ad, [bool]$telefonAcik, [string]$duzen = 'yeni', [string]$ortakKaynak = $Ortak) {
  $kok = Kurulum-Klasoru $ad $true $telefonAcik $duzen
  if ($duzen -eq 'eski') { $yonAd = '_yonetim'; $kayAd = 'kaynak'; $betikAd = 'derle.ps1'; $exeAd = 'SunucuPaneli.exe'; $ortakAd = 'ortak.ps1' }
  else { $yonAd = 'app'; $kayAd = 'src'; $betikAd = 'build.ps1'; $exeAd = 'ServerPanel.exe'; $ortakAd = 'common.ps1' }
  $yon = [IO.Path]::Combine($kok, $yonAd)
  $kay = [IO.Path]::Combine($yon, $kayAd)
  [void][IO.Directory]::CreateDirectory($kay)
  $d = '$e = [IO.Path]::Combine([IO.Path]::GetDirectoryName($PSScriptRoot), ''' + $exeAd + ''')' + "`r`n" +
       '[IO.File]::Copy(''' + $Probe + ''', $e, $true)' + "`r`n" + '[IO.File]::SetLastWriteTime($e, (Get-Date))' + "`r`n" + 'exit 0' + "`r`n"
  [IO.File]::WriteAllText([IO.Path]::Combine($kay, $betikAd), $d, (New-Object Text.UTF8Encoding($true)))
  [IO.File]::Copy($ortakKaynak, [IO.Path]::Combine($yon, $ortakAd), $true)   # the real settings writer
  return @{ Kok = $kok; Yon = $yon; Exe = [IO.Path]::Combine($yon, $exeAd); Log = [IO.Path]::Combine($yon, 'probe-log.txt') }
}
function Kur([hashtable]$k) {
  Sifirla
  $script:Silent = [bool]$k.Sessiz; $script:SkipShortcuts = [bool]$k.KisayolAtla; $script:SkipServerDownload = $true; $script:AcceptEula = $false
  $script:yonetici = [bool]$k.Yonetici; $script:gdSonuc = $k.Gd; $script:gdSunucu = [bool]$k.GdSunucu; $script:kisayolHata = [bool]$k.KisayolHata
  foreach ($y in @($k.Yanitlar)) { if ($null -ne $y) { $script:yanitlar.Enqueue($y) } }
  $script:hedefKlasor = $k.H.Kok
  $hata = $null
  $r = Calistir { try { Invoke-Setup } catch { $hata = $_.Exception.Message; Write-Host ('KURULUM HATASI: ' + $hata) } }
  $satirlar = @(Log-Bekle $k.H 2500)
  return [pscustomobject]@{ Yazi = $r.Yazi; Probe = $satirlar; Istemler = @($script:istemler); Uyarilar = @($script:warnings) }
}
$kurulumHatasi = '*KURULUM HATASI*'

$h = Sahte-Kurulum 'E1 MC [Sunucu]' $false
Set-Location -LiteralPath $h.Yon
$o = Kur @{ H = $h; Yonetici = $false; Gd = 'ready'; GdSunucu = $true }
Set-Location -LiteralPath $S
Kontrol ($o.Yazi -notlike $kurulumHatasi -and $o.Istemler -contains '  Panel şimdi açılsın mı? (E/h)') 'E1 normal user, Enter: asked "Panel şimdi açılsın mı?"' (($o.Istemler -join ' | ') + ' ' + $o.Yazi.Substring([Math]::Max(0, $o.Yazi.Length - 300)))
Kontrol ($o.Probe.Count -eq 1 -and $o.Probe[0] -eq ('CWD=' + $h.Yon + '|ARGS=|')) 'E1 panel opened from a [ ] install folder, literal working folder (ku-3)' ($o.Probe -join ' / ')
Kontrol ($o.Yazi -notlike '*buradan açılmadı*' -and $o.Yazi -notlike '*İlk başlatmada Windows güvenlik duvarı*') 'E1 no elevation note, no first-start advice when server rules exist'
Probe-Bitsin $h

$h = Sahte-Kurulum 'E2' $false
$o = Kur @{ H = $h; Yonetici = $true; Gd = 'ready'; GdSunucu = $true }
Kontrol ($o.Probe.Count -eq 0) 'E2 elevated installer, Enter at every prompt: panel NOT started (ku-1)' ($o.Probe -join ' / ')
Kontrol ($o.Istemler -notcontains '  Panel şimdi açılsın mı? (E/h)' -and $o.Istemler[-1] -eq '  Pencereyi kapatmak için Enter''a basın') 'E2 no "Panel şimdi açılsın mı?" question; window waits for Enter' ($o.Istemler -join ' | ')
Kontrol ($o.Yazi -like '*Kurulum yönetici olarak çalıştığı için panel buradan açılmadı. Paneli masaüstündeki "Sunucu Paneli" kısayoluyla açın.*') 'E2 tells the user to open the panel with the desktop shortcut'
Kontrol (@($o.Uyarilar | Where-Object { $_ -like 'Telefondan erişim açık*' }).Count -eq 0) 'E2 no phone warning when phone access is off' ($o.Uyarilar -join ' / ')

$h = Sahte-Kurulum 'E3' $false
$o = Kur @{ H = $h; Yonetici = $true; Gd = 'ready'; GdSunucu = $true; KisayolAtla = $true }
Kontrol ($o.Probe.Count -eq 0 -and $o.Yazi -like ('*Paneli ' + $h.Exe + ' dosyasına çift tıklayarak açın.*')) 'E3 elevated + -SkipShortcuts: points to ServerPanel.exe instead of the shortcut'

$h = Sahte-Kurulum 'E4' $false
$o = Kur @{ H = $h; Yonetici = $true; Gd = 'ready'; GdSunucu = $true; KisayolHata = $true }
Kontrol ($o.Probe.Count -eq 0 -and $o.Yazi -like ('*Paneli ' + $h.Exe + ' dosyasına çift tıklayarak açın.*')) 'E4 elevated + shortcut creation failed: points to ServerPanel.exe'

$h = Sahte-Kurulum 'E5' $true
$o = Kur @{ H = $h; Yonetici = $true; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Probe.Count -eq 0) 'E5 elevated + -Silent + phone access on: panel NOT started in the background (ku-1)' ($o.Probe -join ' / ')
Kontrol (@($o.Uyarilar | Where-Object { $_ -like 'Telefondan erişim açık; telefonların panele bağlanabilmesi için*' }).Count -eq 1 -and $o.Istemler.Count -eq 0) 'E5 warns that the panel must be opened once for phones; no prompts in -Silent' (($o.Uyarilar -join ' / ') + ' | ' + ($o.Istemler -join ' | '))

$h = Sahte-Kurulum 'E6' $false
$o = Kur @{ H = $h; Yonetici = $true; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Probe.Count -eq 0 -and $o.Yazi -notlike '*buradan açılmadı*' -and $o.Istemler.Count -eq 0) 'E6 elevated + -Silent + phone access off: nothing started, nothing extra printed (as before)'

$h = Sahte-Kurulum 'E7 [telefon]' $true
$o = Kur @{ H = $h; Yonetici = $false; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Probe.Count -eq 1 -and $o.Probe[0] -eq ('CWD=' + $h.Yon + '|ARGS=--no-browser|')) 'E7 normal user + -Silent + phone access on: panel restarted in the background from a [ ] folder' ($o.Probe -join ' / ')
Probe-Bitsin $h

$h = Sahte-Kurulum 'E8' $true
$o = Kur @{ H = $h; Yonetici = $false; Gd = 'ready'; GdSunucu = $true; Yanitlar = @('', 'h') }
Kontrol ($o.Probe.Count -eq 1 -and $o.Probe[0] -eq ('CWD=' + $h.Yon + '|ARGS=--no-browser|') -and $o.Istemler[-1] -eq '  Pencereyi kapatmak için Enter''a basın') 'E8 normal user answers h, phone access on: background panel started, window waits' (($o.Probe -join ' / ') + ' | ' + ($o.Istemler -join ' | '))
Probe-Bitsin $h

$tavsiye = '*İlk başlatmada Windows güvenlik duvarı sorarsa*'
foreach ($d in @(
    @{ Gd = 'ready'; GdSunucu = $true; Beklenen = $false },
    @{ Gd = 'partial'; GdSunucu = $true; Beklenen = $false },
    @{ Gd = 'notDone'; GdSunucu = $true; Beklenen = $false },
    @{ Gd = 'partial'; GdSunucu = $false; Beklenen = $true },
    @{ Gd = 'notDone'; GdSunucu = $false; Beklenen = $true },
    @{ Gd = 'unchecked'; GdSunucu = $false; Beklenen = $true },
    @{ Gd = 'skipped'; GdSunucu = $false; Beklenen = $false })) {
  $h = Sahte-Kurulum ('E9 ' + $d.Gd + ' ' + $d.GdSunucu) $false
  $o = Kur @{ H = $h; Yonetici = $false; Gd = $d.Gd; GdSunucu = $d.GdSunucu; Sessiz = $true }
  Kontrol (($o.Yazi -like $tavsiye) -eq $d.Beklenen -and $o.Yazi -notlike $kurulumHatasi) ('E9 first-start firewall advice for ' + $d.Gd + ' / server rules ' + $d.GdSunucu + ': ' + $d.Beklenen)
}

# ------------------------------------------------------------------ H. ku-r1: EULA links and the elevated firewall step vs. the current location
# Each run happens in a child scope that dot-sources an installer again (setup.ps1, or the pre-fix 2.x kurulum.ps1 as a
# control, which still has the 2.x function names), so the REAL Confirm-Eula, Invoke-FirewallScript and
# Invoke-FirewallStep run. Start-Process is mocked: it records the call and starts the probe instead of the real target
# (never a URL, never powershell.exe; -Verb Open instead of RunAs), passing -WorkingDirectory exactly as the installer
# did, so the real cmdlet's current-location handling is exercised.
# Locations: a normal folder, a matched [..], an unmatched [ and a lone ] (repro: matched [..] and unmatched [ failed).
$script:hProbeNo = 0
function Yeni-Probe {
  $script:hProbeNo++
  $kl = [IO.Path]::Combine($Calisma, 'probe-h\' + $script:hProbeNo)
  [void][IO.Directory]::CreateDirectory($kl)
  $exe = [IO.Path]::Combine($kl, 'ServerPanel.exe')
  [IO.File]::Copy($Probe, $exe, $true)
  return $exe
}
function Probe-Log([string]$exe, [int]$ms) {
  $log = [IO.Path]::Combine([IO.Path]::GetDirectoryName($exe), 'probe-log.txt')
  $bitis = (Get-Date).AddMilliseconds($ms)
  while ((Get-Date) -lt $bitis) {
    if ([IO.File]::Exists($log)) { Start-Sleep -Milliseconds 200; return @([IO.File]::ReadAllLines($log) | Where-Object { $_ }) }
    Start-Sleep -Milliseconds 100
  }
  return @()
}
$script:hKayit = New-Object System.Collections.Generic.List[object]
$script:hYanit = New-Object System.Collections.Generic.Queue[string]
$script:hYukseltildi = $false
$HSenaryo = {
  param([string]$betik, [bool]$eskiAdlar, [string]$konum, [string]$senaryo)
  . $betik
  $DefaultFolder = $GuvenliVarsayilan; $VarsayilanKlasor = $GuvenliVarsayilan
  function Read-Host([string]$Prompt) { if ($script:hYanit.Count -gt 0) { return $script:hYanit.Dequeue() }; return '' }
  function Start-Process {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$FilePath, [Parameter(Position = 1)][string[]]$ArgumentList, [string]$Verb,
          [string]$WindowStyle, [switch]$PassThru, [string]$WorkingDirectory)
    $exe = Yeni-Probe
    $script:hKayit.Add([pscustomobject]@{ FilePath = $FilePath; ArgumentList = @($ArgumentList); Verb = $Verb; WindowStyle = $WindowStyle
                                         PassThru = [bool]$PassThru; WorkingDirectory = $WorkingDirectory
                                         WdVerildi = $PSBoundParameters.ContainsKey('WorkingDirectory'); Probe = $exe })
    $sp = @{ FilePath = $exe }
    if ($PSBoundParameters.ContainsKey('WorkingDirectory')) { $sp.WorkingDirectory = $WorkingDirectory }
    if ($Verb) { $sp.Verb = 'Open' }
    if ($WindowStyle) { $sp.WindowStyle = $WindowStyle }
    if ($PassThru) { $sp.PassThru = $true }
    $sonuc = Microsoft.PowerShell.Management\Start-Process @sp
    if ($Verb -eq 'RunAs') { $script:hYukseltildi = $true }
    $sonuc
  }
  # v3 names and (for the 2.x control script) the 2.x names with the 2.x internal values.
  function Get-FirewallState([string]$program, $rules) { if ($script:hYukseltildi) { return 'done' }; return 'missing' }
  function Get-PublicNetworks { @() }
  function GD-Durum([string]$program, $kurallar) { if ($script:hYukseltildi) { return 'tamam' }; return 'eksik' }
  function Ortak-Aglar { @() }
  function Get-LegacyFirewallPrograms([string]$root) { @() }
  $script:MigrationLocalAppData = $TestLad
  function Get-DesktopFolder { $TestMasaustu }
  function Get-StartupFolder { $TestBaslangic }
  $script:hKayit.Clear(); $script:hYanit.Clear(); $script:hYukseltildi = $false
  $sonucNesnesi = [pscustomobject]@{ Donus = @(); Yazi = ''; Uyarilar = @(); Kayit = @(); Gd = $null }
  Set-Location -LiteralPath $konum
  try {
    $kayit = @()
    if ($senaryo -eq 'eula') {
      $script:hYanit.Enqueue('a'); $script:hYanit.Enqueue('e')
      if ($eskiAdlar) { $kayit = @(& { try { Eula-Onayla; 'DONUS:kabul' } catch { 'DONUS:' + $_.Exception.GetType().Name } } 6>&1) }
      else { $kayit = @(& { try { Confirm-Eula; 'DONUS:kabul' } catch { 'DONUS:' + $_.Exception.GetType().Name } } 6>&1) }
    } elseif ($senaryo -eq 'gd') {
      if ($eskiAdlar) {
        $g = GD-Uygula @(@{ Program = 'C:\yok\bedrock_server.exe'; Kurallar = $IstenenKurallar; Aciklama = 'test'; Ad = 'Minecraft sunucusu' }) @()
        $sonucNesnesi.Gd = [pscustomobject]@{ Basladi = $g.Basladi; Kod = $g.Kod; Hata = $g.Hata }
      } else {
        $g = Invoke-FirewallScript @(@{ Program = 'C:\yok\bedrock_server.exe'; Rules = $ServerRules; Description = 'test'; Name = 'Minecraft sunucusu' }) @()
        $sonucNesnesi.Gd = [pscustomobject]@{ Basladi = $g.Started; Kod = $g.Code; Hata = $g.Error }
      }
    } else {
      if ($eskiAdlar) { $kayit = @(Guvenlik-Duvari-Adimi ([IO.Path]::Combine($Calisma, 'h-yeni-kurulum')) 6>&1) }
      else { $kayit = @(Invoke-FirewallStep ([IO.Path]::Combine($Calisma, 'h-yeni-kurulum')) 6>&1) }
    }
    $sonucNesnesi.Donus = @($kayit | Where-Object { $_ -isnot [System.Management.Automation.InformationRecord] })
    $sonucNesnesi.Yazi = (@($kayit | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData }) -join "`n")
    if ($eskiAdlar) { $sonucNesnesi.Uyarilar = $script:uyarilar.ToArray() } else { $sonucNesnesi.Uyarilar = $script:warnings.ToArray() }
    $sonucNesnesi.Kayit = $script:hKayit.ToArray()     # @(List[object]) here hits a PS 5.1 'Argument types do not match' bug
  } finally { Set-Location -LiteralPath $S }
  return $sonucNesnesi
}
function H-Calistir([string]$betik, [bool]$eskiAdlar, [string]$ad, [string]$senaryo) {
  $konum = [IO.Path]::Combine($Calisma, $ad)
  [void][IO.Directory]::CreateDirectory($konum)
  return @(& $HSenaryo $betik $eskiAdlar $konum $senaryo)[-1]
}
function Ayni([string]$a, [string]$b) { [string]::Equals($a, $b, [StringComparison]::OrdinalIgnoreCase) }
$sistemCwd = 'CWD=' + $env:SystemRoot + '|'

foreach ($ad in @('H normal', 'H MC [Sunucu]', 'H MC [Sunucu', 'H MC Sunucu]')) {
  $o = H-Calistir $Betik $false $ad 'eula'
  $k = @($o.Kayit)
  Kontrol ($k.Count -eq 2 -and $k[0].FilePath -eq $EulaUrl -and $k[1].FilePath -eq $PrivacyUrl -and
           @($k | Where-Object { -not (Ayni $_.WorkingDirectory $env:SystemRoot) }).Count -eq 0 -and
           -not $o.Yazi.Contains('Tarayıcı açılamadı') -and $o.Yazi.Contains('Sözleşmeler kabul edildi.') -and @($o.Donus) -contains 'DONUS:kabul') ('H "' + $ad + '": answer A opens both links (same URLs) with -WorkingDirectory $env:SystemRoot, no "Tarayıcı açılamadı", then E accepts (ku-r1)') ((($k | ForEach-Object { $_.FilePath + ' wd=' + $_.WorkingDirectory }) -join ' ; ') + ' || ' + $o.Yazi)
  $cwdler = @($k | ForEach-Object { @(Probe-Log $_.Probe 6000) -join '' })
  Kontrol ($cwdler.Count -eq 2 -and @($cwdler | Where-Object { -not $_.StartsWith($sistemCwd, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) ('H "' + $ad + '": the replayed link calls really started (in ' + $env:SystemRoot + ')') ($cwdler -join ' / ')

  $o = H-Calistir $Betik $false $ad 'gd'
  $k = @($o.Kayit)
  Kontrol ($o.Gd.Basladi -eq $true -and $o.Gd.Kod -eq 0 -and $null -eq $o.Gd.Hata) ('H "' + $ad + '": Invoke-FirewallScript starts the elevated step (Started, exit 0) (ku-r1)') ('Started=' + $o.Gd.Basladi + ' Code=' + $o.Gd.Kod + ' Error=' + $o.Gd.Hata)
  $kodlanmis = $null
  if ($k.Count -eq 1 -and $k[0].ArgumentList.Count -eq 6) { try { $kodlanmis = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($k[0].ArgumentList[5])) } catch { } }
  Kontrol ($k.Count -eq 1 -and $k[0].FilePath -eq $PsExe -and $k[0].Verb -eq 'RunAs' -and $k[0].WindowStyle -eq 'Hidden' -and $k[0].PassThru -and
           (($k[0].ArgumentList[0..4]) -join ' ') -eq '-NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand' -and
           $kodlanmis -and $kodlanmis.Contains('New-NetFirewallRule') -and (Ayni $k[0].WorkingDirectory $env:SystemRoot) -and
           ((@(Probe-Log $k[0].Probe 6000) -join '').StartsWith($sistemCwd, [StringComparison]::OrdinalIgnoreCase))) ('H "' + $ad + '": same elevated call (powershell.exe -EncodedCommand, RunAs, Hidden, PassThru) + -WorkingDirectory $env:SystemRoot') (($k | ForEach-Object { $_.FilePath + ' ' + $_.Verb + ' ' + $_.WindowStyle + ' wd=' + $_.WorkingDirectory }) -join ' ; ')

  $o = H-Calistir $Betik $false $ad 'adim'
  Kontrol (@($o.Donus).Count -eq 1 -and $o.Donus[0] -eq 'ready' -and @($o.Uyarilar | Where-Object { $_ -like 'Yönetici izni verilmedi*' }).Count -eq 0) ('H "' + $ad + '": firewall step from this location: ready, no misleading "Yönetici izni verilmedi" (ku-r1)') ((@($o.Donus) -join ',') + ' / ' + (@($o.Uyarilar) -join ' / '))
}
# Controls: the pre-fix installer (2.x names) fails from the same locations (so the H tests are meaningful).
foreach ($ad in @('H MC [Sunucu]', 'H MC [Sunucu')) {
  $o = H-Calistir $OnceBetik $true $ad 'eula'
  Kontrol ($o.Yazi.Contains('Tarayıcı açılamadı') -and @($o.Kayit).Count -eq 1 -and -not $o.Kayit[0].WdVerildi) ('H control "' + $ad + '": pre-fix A answer printed "Tarayıcı açılamadı"') $o.Yazi
  $o = H-Calistir $OnceBetik $true $ad 'gd'
  Kontrol ($o.Gd.Basladi -eq $false -and $o.Gd.Hata) ('H control "' + $ad + '": pre-fix GD-Uygula failed before any prompt (' + $o.Gd.Hata + ')')
  $o = H-Calistir $OnceBetik $true $ad 'adim'
  Kontrol ($o.Donus[0] -eq 'yapılmadı' -and @($o.Uyarilar | Where-Object { $_ -like 'Yönetici izni verilmedi; güvenlik duvarı ayarlanmadı*' }).Count -eq 1) ('H control "' + $ad + '": pre-fix firewall step said "Yönetici izni verilmedi" without asking') ((@($o.Donus) -join ',') + ' / ' + (@($o.Uyarilar) -join ' / '))
}

# ------------------------------------------------------------------ FW. decision 2: fixed English firewall rule names, group "Minecraft Server Panel"
function B64([string]$s) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
$fwAdlar = @('Bedrock Server - local network (UDP 19132, 19133, 7551)', 'Bedrock Server - local network (TCP 19132)', 'Bedrock Server - blocked on public and domain networks',
             'Server Panel (phone access, TCP 19150)', 'Server Panel (blocked on public networks)')
$fwHedefler = @(@{ Program = 'C:\yok\bedrock_server.exe'; Rules = $ServerRules; Description = 'D1' }, @{ Program = 'C:\yok\app\ServerPanel.exe'; Rules = $PanelRules; Description = 'D2' })
foreach ($dl in @('tr', 'en')) {
  $script:SetupLanguage = $dl
  $fwB = Get-FirewallScript $fwHedefler @() 'C:\yok\sonuc.txt'
  $fwEksik = @($fwAdlar | Where-Object { -not $fwB.Contains("FromBase64String('" + (B64 $_) + "')") })
  $ek = $(if ($dl -eq 'en') { ' (added by Setup.cmd)' } else { ' (Setup.cmd ekledi)' })
  Kontrol ($FirewallGroup -ceq 'Minecraft Server Panel' -and $fwEksik.Count -eq 0 -and $fwB.Contains("FromBase64String('" + (B64 'Minecraft Server Panel') + "')") -and
           $fwB.Contains("FromBase64String('" + (B64 ('D2: C:\yok\app\ServerPanel.exe' + $ek)) + "')")) ('FW setup in ' + $dl + ': the elevated script uses the fixed English rule names, group "Minecraft Server Panel", localized description') ($fwEksik -join ', ')
}
$script:SetupLanguage = 'tr'
$cs = [IO.File]::ReadAllText([IO.Path]::Combine($Calisma0, 'app\src\ServerPanel.cs'), [Text.Encoding]::UTF8)
Kontrol ($cs.Contains('const string FirewallGroup = "Minecraft Server Panel";') -and $cs.Contains('PsQuote("Server Panel (phone access, TCP " + Port + ")")') -and $cs.Contains('PsQuote("Server Panel (blocked on public networks)")') -and
         $PanelRules[0].Name -ceq 'Server Panel (phone access, TCP 19150)' -and $PanelRules[1].Name -ceq 'Server Panel (blocked on public networks)') 'FW setup.ps1 $PanelRules names and group match ServerPanel.cs (the panel recreates the same rules)'

# ------------------------------------------------------------------ K. ku-r2: install folders whose path contains [ or ]
$KK = [IO.Path]::Combine($Calisma, 'K')
[void][IO.Directory]::CreateDirectory($KK)
function K-Yol([string]$ad) { [IO.Path]::Combine($KK, $ad) }
$genelSon = 'Köşeli parantez içermeyen bir klasör seçin (örn. ' + $DefaultFolder + ').'
$guncellemeIpucu = 'Bu kurulumu güncellemek için: sunucuyu kapatın; panelde Telefondan erişim açıksa kapatın; panel penceresini kapatıp panelin kendiliğinden kapanması için yaklaşık 10 dakika bekleyin (ya da Görev Yöneticisi > Ayrıntılar sekmesinde ServerPanel.exe''yi sonlandırın); sonra klasörü köşeli parantez içermeyen bir adla yeniden adlandırın ve kurulumu o klasörle yeniden çalıştırın.'
function Ret-Mesaji([string]$yol) { 'Klasör yolunda köşeli parantez ([ ya da ]) olamaz: ' + $yol + '. Windows PowerShell bu karakterleri joker karakter sayar;' }

# K1 Get-InstallFolderProblem (the single check every path goes through)
foreach ($v in @('MC [Sunucu]', 'MC [Sunucu', 'MC Sunucu]', 'MC ]Sunucu[', 'MC []', '[Oyunlar]\mcserver')) {
  $yol = K-Yol $v
  $n = Get-InstallFolderProblem $yol
  Kontrol ($n -and $n.StartsWith((Ret-Mesaji $yol)) -and $n.EndsWith($genelSon) -and -not $n.Contains('güncellemek')) ('K1 Get-InstallFolderProblem refuses "' + $v + '", names [ and ] and the path') $n
}
$kurulu = Kurulum-Klasoru 'K\Kurulu [eski]' $true $false 'ikisi'   # 2.x and 3.0 markers: both installers (section Q) see an installation
$n = Get-InstallFolderProblem $kurulu
Kontrol ($n -and $n.StartsWith((Ret-Mesaji $kurulu)) -and $n.EndsWith($guncellemeIpucu)) 'K1 existing install in a [ ] folder: refused with the rename-to-update hint' $n
$normalKurulu = Kurulum-Klasoru 'K\Kurulu normal' $true $false
[IO.Directory]::CreateDirectory((K-Yol 'MC `Sunucu')) | Out-Null
Kontrol ($null -eq (Get-InstallFolderProblem (K-Yol 'yeni normal')) -and $null -eq (Get-InstallFolderProblem $normalKurulu) -and $null -eq (Get-InstallFolderProblem (K-Yol 'MC `Sunucu')) -and $null -eq (Get-InstallFolderProblem (K-Yol 'MC (Sunucu) {2}'))) 'K1 control: normal new folder, normal existing install, backtick, ( ) and { } are still accepted'
Kontrol ((Get-InstallFolderProblem '\\sunucu\pay\[x]') -eq 'Ağ klasörüne (\\...) kurulum yapılamaz; bu bilgisayardaki bir klasörü seçin.' -and (Get-InstallFolderProblem 'C:\Program Files\[x]').StartsWith('Klasör yolunda köşeli parantez')) 'K1 order: UNC message first; otherwise the bracket rule comes before the other folder checks'

# K2 -Folder (also relative, quoted, and update mode)
${function:Select-InstallFolder} = $GercekKlasorBelirle
function K-Belirle {
  $hata = $null; $donus = $null
  $r = Calistir { try { $script:kDonus = Select-InstallFolder } catch [System.ApplicationException] { $script:kHata = $_.Exception.Message } catch { $script:kHata = 'BEKLENMEYEN ' + $_.Exception.GetType().Name + ': ' + $_.Exception.Message } }
  return $r
}
foreach ($v in @('MC [Sunucu]', 'MC [Sunucu', 'MC Sunucu]')) {
  Sifirla; $script:kDonus = $null; $script:kHata = $null
  $script:Folder = K-Yol $v
  $r = K-Belirle
  Kontrol ($null -eq $script:kDonus -and $script:kHata -and $script:kHata.StartsWith((Ret-Mesaji (K-Yol $v))) -and $script:istemler.Count -eq 0) ('K2 -Folder "' + $v + '": installer stops with the bracket message') ([string]$script:kHata + ' / ' + [string]$script:kDonus)
}
Sifirla; $script:kDonus = $null; $script:kHata = $null
Set-Location -LiteralPath $KK
$script:Folder = '"MC [Sunucu"'          # relative and quoted, as typed on the command line
$r = K-Belirle
Set-Location -LiteralPath $S
Kontrol ($script:kHata -and $script:kHata.StartsWith((Ret-Mesaji (K-Yol 'MC [Sunucu')))) 'K2 -Folder relative + quoted: resolved, then refused with the full path' ([string]$script:kHata)
Sifirla; $script:kDonus = $null; $script:kHata = $null
$script:Folder = $kurulu
$r = K-Belirle
Kontrol ($script:kHata -and $script:kHata.EndsWith($guncellemeIpucu)) 'K2 -Folder = existing [ ] install (update mode): refused with the rename hint' ([string]$script:kHata)
Sifirla; $script:kDonus = $null; $script:kHata = $null
$script:Folder = K-Yol 'yeni normal'
$r = K-Belirle
Kontrol ($script:kDonus -eq (K-Yol 'yeni normal') -and $null -eq $script:kHata) 'K2 control: -Folder without brackets is accepted as before' ([string]$script:kHata)
Sifirla; $script:kDonus = $null; $script:kHata = $null
$script:Folder = $normalKurulu
$r = K-Belirle
Kontrol ($script:kDonus -eq $normalKurulu -and $null -eq $script:kHata) 'K2 control: -Folder = existing install without brackets (update) is accepted as before' ([string]$script:kHata)

# K3 folder picker and typed input (update mode included)
$script:Folder = ''
$script:pencere = New-Object System.Collections.Generic.Queue[string]
$script:pencereHata = $false
$script:pencereCagri = 0
function Show-FolderDialog([string]$start) {
  $script:pencereCagri++
  if ($script:pencereHata) { throw 'pencere açılamadı (taklit)' }
  if ($script:pencere.Count -gt 0) { return $script:pencere.Dequeue() }
  return $null
}
$dolu = K-Yol 'Dolu [klasor]'
[void][IO.Directory]::CreateDirectory($dolu); [IO.File]::WriteAllText([IO.Path]::Combine($dolu, 'not.txt'), 'x')
$ustDolu = K-Yol '[Oyunlar]'
[void][IO.Directory]::CreateDirectory($ustDolu); [IO.File]::WriteAllText([IO.Path]::Combine($ustDolu, 'not.txt'), 'x')
foreach ($p in @(
    @{ Ad = 'new [ ] folder'; Secim = (K-Yol 'Yeni [Sunucu]'); Ipucu = $false },
    @{ Ad = 'non-empty [ ] folder (not turned into ...\mcserver)'; Secim = $dolu; Ipucu = $false },
    @{ Ad = 'non-empty parent with [ ] (its mcserver child would have them too)'; Secim = $ustDolu; Ipucu = $false },
    @{ Ad = 'existing install in a [ ] folder (update mode)'; Secim = $kurulu; Ipucu = $true })) {
  Sifirla; $script:kDonus = $null; $script:kHata = $null; $script:pencere.Clear(); $script:pencereHata = $false; $script:pencereCagri = 0
  $script:pencere.Enqueue($p.Secim); $script:pencere.Enqueue((K-Yol 'secilen normal'))
  $r = K-Belirle
  $kirmizi = @($r.Kayit | Where-Object { [string]$_.MessageData.ForegroundColor -eq 'Red' } | ForEach-Object { ([string]$_.MessageData).Trim() })
  $beklenen = (Ret-Mesaji $p.Secim)
  Kontrol ($script:kDonus -eq (K-Yol 'secilen normal') -and $script:pencereCagri -eq 2 -and $kirmizi.Count -eq 1 -and $kirmizi[0].StartsWith($beklenen) -and
           ($kirmizi[0].EndsWith($guncellemeIpucu) -eq $p.Ipucu) -and $r.Yazi.Contains('Lütfen başka bir klasör seçin.') -and -not $r.Yazi.Contains('kurulum şu klasöre yapılacak')) ('K3 picker, ' + $p.Ad + ': refused in red, picker reopened, next valid choice used') (($kirmizi -join ' / ') + ' || ' + [string]$script:kDonus + ' ' + [string]$script:kHata)
}
Sifirla; $script:kDonus = $null; $script:kHata = $null; $script:pencere.Clear(); $script:pencereHata = $true; $script:pencereCagri = 0
$script:yanitlar.Enqueue('"' + (K-Yol 'Yazilan [1') + '"'); $script:yanitlar.Enqueue((K-Yol 'yazilan normal'))
$r = K-Belirle
$kirmizi = @($r.Kayit | Where-Object { [string]$_.MessageData.ForegroundColor -eq 'Red' } | ForEach-Object { ([string]$_.MessageData).Trim() })
Kontrol ($script:kDonus -eq (K-Yol 'yazilan normal') -and $script:istemler.Count -eq 2 -and $kirmizi.Count -eq 1 -and $kirmizi[0].StartsWith((Ret-Mesaji (K-Yol 'Yazilan [1')))) 'K3 typed input (picker unavailable): a typed [ path is refused, the next typed folder is used' (($kirmizi -join ' / ') + ' || ' + ($script:istemler -join ' | ') + ' || ' + [string]$script:kHata)
Sifirla; $script:kDonus = $null; $script:kHata = $null; $script:pencere.Clear(); $script:pencereHata = $false
for ($i = 0; $i -lt 10; $i++) { $script:pencere.Enqueue((K-Yol 'Hep [ayni]')) }
$r = K-Belirle
Kontrol ($null -eq $script:kDonus -and $script:kHata -eq 'Geçerli bir kurulum klasörü seçilmedi.') 'K3 picker keeps returning a [ ] folder: gives up after 10 tries with the existing message' ([string]$script:kHata)

# K4 -Silent without -Folder still uses the default folder (C:\mcserver; here a scratch stand-in, read-only check)
Sifirla; $script:kDonus = $null; $script:kHata = $null
$eskiVarsayilan = $DefaultFolder
$script:DefaultFolder = K-Yol 'varsayilan'
$script:Silent = $true
$r = K-Belirle
$script:DefaultFolder = $eskiVarsayilan; $script:Silent = $false
Kontrol ($script:kDonus -eq (K-Yol 'varsayilan') -and $null -eq $script:kHata) 'K4 -Silent default folder path unchanged' ([string]$script:kHata)
if (-not (Scratch-Mi $DefaultFolder)) { throw 'SAFETY: default folder restored to a non-scratch path' }

# K5 whole Invoke-Setup: the refusal happens in step 1, before anything is copied, built or changed
function Assert-Environment { }
$script:kopyaCagri = 0; $script:calismaCagri = 0; $script:digerCagri = 0
function Assert-NotRunning([string]$target) { $script:calismaCagri++ }
function Stop-Panel([string]$panelExe) { $script:digerCagri++; return $false }
function Get-AppFileList { , @() }
function Copy-AppFiles([string]$targetManagement, [string[]]$list) { $script:kopyaCagri++ }
function Confirm-Eula { $script:digerCagri++; throw 'TEST: Confirm-Eula must not be called' }
function New-Shortcuts([string]$Folder, [string]$target) { $script:digerCagri++ }
function Invoke-FirewallStep([string]$target) { $script:digerCagri++; return 'skipped' }
function Test-Administrator { return $false }
foreach ($p in @(@{ Ad = 'fresh install into "K5 MC [Sunucu]"'; Yol = (Sahte-Kurulum 'K\K5 bos' $false).Kok.Replace('K5 bos', 'K5 MC [Sunucu]'); Ipucu = $false },
                 @{ Ad = 'update of an existing install in "K5 eski [kurulum]"'; Yol = (Sahte-Kurulum 'K\K5 eski [kurulum]' $false).Kok; Ipucu = $true })) {
  Sifirla; $script:kopyaCagri = 0; $script:calismaCagri = 0; $script:digerCagri = 0; $script:kHata = $null
  $script:Folder = $p.Yol; $script:Silent = $true; $script:SkipServerDownload = $true
  $hata = $null
  $r = Calistir { try { Invoke-Setup } catch [System.ApplicationException] { $script:kHata = $_.Exception.Message } catch { $script:kHata = 'BEKLENMEYEN ' + $_.Exception.Message } }
  $exeVar = [IO.File]::Exists([IO.Path]::Combine($p.Yol, 'app\ServerPanel.exe'))
  Kontrol ($script:kHata -and $script:kHata.StartsWith((Ret-Mesaji $p.Yol)) -and ($script:kHata.EndsWith($guncellemeIpucu) -eq $p.Ipucu) -and
           $r.Yazi.Contains('[1/8]') -and -not $r.Yazi.Contains('[2/8]') -and $script:kopyaCagri -eq 0 -and $script:calismaCagri -eq 0 -and $script:digerCagri -eq 0 -and -not $exeVar) ('K5 Invoke-Setup, ' + $p.Ad + ': stops in step 1, nothing copied, built or started') ([string]$script:kHata + ' | copy=' + $script:kopyaCagri + ' other=' + $script:digerCagri + ' exe=' + $exeVar)
}
$script:Folder = ''; $script:Silent = $false

# ------------------------------------------------------------------ F. README (ku-5, ku-6, ku-r2)
$oku = [IO.File]::ReadAllText($Beni, [Text.Encoding]::UTF8)
$kaldirma = $oku.Substring($oku.IndexOf('## Kaldırma'), $oku.IndexOf('## Sorun giderme') - $oku.IndexOf('## Kaldırma'))
Kontrol ($kaldirma -like '*yaklaşık*10 dakika*kendiliğinden kapanır*' -and $kaldirma -like '*Görev Yöneticisi*Ayrıntılar*ServerPanel.exe*Görevi sonlandır*') 'F README uninstall: explains the 10-minute exit and Task Manager (ku-5)'
Kontrol ($kaldirma -like '*kullanımda olduğunu söylerse panel henüz kapanmamıştır*') 'F README uninstall: explains the "file in use" message (ku-5)'
Kontrol ($oku -like '*yalnızca kendi ev ağınızda **E** yazarak kabul edin*') 'F README install step: Public->Private only with E (ku-6)'
$adim3 = $oku.Substring($oku.IndexOf('4. Kurulum klasörünü seçin.'), $oku.IndexOf('5. Minecraft lisansını') - $oku.IndexOf('4. Kurulum klasörünü seçin.'))
Kontrol ($adim3.Contains('Yolunda köşeli parantez (`[` ya da `]`) bulunan klasörler de kabul edilmez')) 'F README.tr install step 4 (where the folder is chosen) states the [ ] rule (ku-r2)' $adim3
$rb = [IO.File]::ReadAllBytes($Beni)
Kontrol (-not ($rb[0] -eq 0xEF -and $rb[1] -eq 0xBB) -and -not [regex]::IsMatch($oku, '[^\r]\n')) 'F README encoding unchanged (no BOM, CRLF)'

# ------------------------------------------------------------------ L. language helper, default and prompt (contract F)
function Get-UICulture { if ($script:uiHata) { throw 'kultur yok (taklit)' }; [pscustomobject]@{ TwoLetterISOLanguageName = $script:uiDil } }
$script:uiHata = $false
foreach ($v in @(@{ Ui = 'tr'; B = 'tr' }, @{ Ui = 'TR'; B = 'tr' }, @{ Ui = 'en'; B = 'en' }, @{ Ui = 'de'; B = 'en' }, @{ Ui = ''; B = 'en' })) {
  $script:uiDil = $v.Ui
  Kontrol ((Get-DefaultLanguage) -ceq $v.B) ('L1 Get-DefaultLanguage: UI culture "' + $v.Ui + '" -> ' + $v.B) (Get-DefaultLanguage)
}
$script:uiHata = $true
Kontrol ((Get-DefaultLanguage) -ceq 'en') 'L1 Get-DefaultLanguage: Get-UICulture failing -> en'
$script:uiHata = $false

function Dil-Dene([string]$param, [string]$ui, [bool]$sessiz, [object[]]$yanit) {
  Sifirla
  $script:Language = $param; $script:uiDil = $ui; $script:Silent = $sessiz
  $script:SetupLanguage = 'xx'; $script:LanguageChosen = $null
  foreach ($y in @($yanit)) { if ($null -ne $y) { $script:yanitlar.Enqueue($y) } }
  $r = Calistir { Select-SetupLanguage }
  $o = [pscustomobject]@{ Dil = $script:SetupLanguage; Secildi = $script:LanguageChosen; Istemler = @($script:istemler); Yazi = $r.Yazi; Kalan = $script:yanitlar.Count }
  $script:Language = ''; $script:Silent = $false
  return $o
}
$o = Dil-Dene 'en' 'tr' $false @()
Kontrol ($o.Dil -ceq 'en' -and $o.Secildi -eq $true -and $o.Istemler.Count -eq 0 -and $o.Yazi -eq '') 'L2 -Language en: English, no question even on a Turkish Windows'
$o = Dil-Dene 'tr' 'en' $true @()
Kontrol ($o.Dil -ceq 'tr' -and $o.Secildi -eq $true -and $o.Istemler.Count -eq 0) 'L2 -Language tr -Silent: Turkish, no question'
$o = Dil-Dene 'EN' 'tr' $false @()
Kontrol ($o.Dil -ceq 'en') 'L2 -Language EN (any case, ValidateSet is case-insensitive) is normalised to en' $o.Dil
$o = Dil-Dene '' 'tr' $true @()
Kontrol ($o.Dil -ceq 'tr' -and $o.Secildi -eq $false -and $o.Istemler.Count -eq 0 -and $o.Yazi -eq '') 'L2 -Silent without -Language on Turkish Windows: tr without asking (not counted as an explicit choice)'
$o = Dil-Dene '' 'fr' $true @()
Kontrol ($o.Dil -ceq 'en' -and $o.Secildi -eq $false -and $o.Istemler.Count -eq 0) 'L2 -Silent without -Language on non-Turkish Windows: en without asking'
$o = Dil-Dene '' 'tr' $false @('')
Kontrol ($o.Dil -ceq 'tr' -and $o.Secildi -eq $true -and $o.Istemler.Count -eq 1 -and $o.Istemler[0] -eq '  Seçiminiz / Your choice [1]') 'L3 prompt on Turkish Windows suggests [1]; Enter -> tr (explicit choice)' ($o.Istemler -join ' | ')
Kontrol ($o.Yazi.Contains('Kurulum dili / Setup language') -and $o.Yazi.Contains('1 = Türkçe') -and $o.Yazi.Contains('2 = English')) 'L3 prompt is bilingual and lists both languages' $o.Yazi
$o = Dil-Dene '' 'en' $false @('')
Kontrol ($o.Dil -ceq 'en' -and $o.Istemler[0] -eq '  Seçiminiz / Your choice [2]') 'L3 prompt on English Windows suggests [2]; Enter -> en' ($o.Istemler -join ' | ')
$o = Dil-Dene '' 'de' $false @('')
Kontrol ($o.Dil -ceq 'en' -and $o.Istemler[0].EndsWith('[2]')) 'L3 prompt on German Windows suggests English'
$o = Dil-Dene '' 'tr' $false @('2')
Kontrol ($o.Dil -ceq 'en' -and $o.Secildi) 'L3 answer 2 -> en'
$o = Dil-Dene '' 'en' $false @(' 1 ')
Kontrol ($o.Dil -ceq 'tr' -and $o.Secildi) 'L3 answer " 1 " -> tr'
foreach ($c in @('TR', 'Türkçe', 'turkce', 'Turkish')) { $o = Dil-Dene '' 'en' $false @($c); Kontrol ($o.Dil -ceq 'tr') ('L3 answer "' + $c + '" -> tr') $o.Dil }
foreach ($c in @('EN', 'English', 'İngilizce', 'ingilizce')) { $o = Dil-Dene '' 'tr' $false @($c); Kontrol ($o.Dil -ceq 'en') ('L3 answer "' + $c + '" -> en') $o.Dil }
$o = Dil-Dene '' 'tr' $false @('x', '3', '2')
Kontrol ($o.Dil -ceq 'en' -and $o.Istemler.Count -eq 3 -and ([regex]::Matches($o.Yazi, '1 ya da 2 yazın. / Please type 1 or 2.')).Count -eq 2) 'L3 invalid answers are asked again with a bilingual hint' ($o.Istemler.Count.ToString() + ' ' + $o.Yazi)
$o = Dil-Dene '' 'tr' $false @('<NULL>')
Kontrol ($o.Dil -ceq 'tr' -and $o.Secildi -eq $false) 'L3 no input (EOF) -> suggested language, not counted as an explicit choice'
$o = Dil-Dene '' 'en' $false @('x', 'x', 'x', 'x', 'x', 'x', 'x', 'x', 'x', 'x', '1')
Kontrol ($o.Dil -ceq 'en' -and $o.Secildi -eq $false -and $o.Istemler.Count -eq 10 -and $o.Kalan -eq 1) 'L3 ten invalid answers -> gives up with the suggested language'
$script:SetupLanguage = 'tr'
Kontrol ((Get-SetupText 'a' 'b') -ceq 'a' -and (Get-ShortcutName 'start') -ceq 'Sunucuyu Başlat') 'L4 Get-SetupText / Get-ShortcutName in tr'
$script:SetupLanguage = 'en'
Kontrol ((Get-SetupText 'a' 'b') -ceq 'b' -and (Get-ShortcutName 'start') -ceq 'Start Server' -and (Get-ShortcutName 'panel') -ceq 'Server Panel' -and (Get-ShortcutName 'stop') -ceq 'Stop Server') 'L4 Get-SetupText / Get-ShortcutName in en'
Kontrol ((Get-ShortcutName 'panel' 'tr') -ceq 'Sunucu Paneli' -and (Get-ShortcutName 'stop' 'tr') -ceq 'Sunucuyu Kapat') 'L4 Get-ShortcutName with an explicit language'

# English texts in the interactive parts (the real functions; earlier sections mocked some of them)
${function:Invoke-FirewallStep} = $GercekGD
${function:Confirm-Eula} = $GercekEula
$script:spCagri = 0
function Start-Process { $script:spCagri++ }
Sifirla; $script:SetupLanguage = 'en'
$script:gdDurum[(Bds $guncel)] = 'done'
$script:ortakAglar = @($kafe)
$r = Calistir { Invoke-FirewallStep $guncel }
$soru = @($script:istemler | Where-Object { $_ -eq '  Switch this network to "Private"? (y/N)' })
Kontrol ($soru.Count -eq 1 -and $r.Donus[0] -eq 'partial' -and $script:uacCagrilari.Count -eq 0) 'L5 en: Public network question "(y/N)", Enter keeps Public, internal result unchanged' ($script:istemler -join ' | ')
Kontrol ((Satir-Rengi $r 'Do not do this on public networks') -eq 'Yellow' -and @($script:warnings | Where-Object { $_ -like 'The network profile was left as Public*' }).Count -eq 1 -and $r.Yazi -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'L5 en: caution in yellow, English warning, no Turkish letters in the output' $r.Yazi
Sifirla; $script:SetupLanguage = 'en'
$script:ortakAglar = @($kafe); $script:yanitlar.Enqueue('y')
$r = Calistir { Invoke-FirewallStep $yeni }
Kontrol ((Uac-Metni) -eq 'Minecraft server+Panel/17' -and $r.Donus[0] -eq 'ready' -and $r.Yazi.Contains('  - 3 inbound rules for the Minecraft server in the "Minecraft Server Panel" group') -and $r.Yazi.Contains('  - 2 inbound rules for the panel in the') -and $r.Yazi.Contains('setting the network profile to "Private"') -and $script:istemler[-1] -eq '  Press Enter when you are ready') 'L5 en: answer y -> one UAC prompt; explanation in English (group "Minecraft Server Panel")' ((Uac-Metni) + ' || ' + $r.Yazi)
Kontrol ($r.Yazi.Contains('Minecraft server: firewall rules added.') -and $r.Yazi.Contains('Network profile set to "Private".') -and $r.Yazi -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'L5 en: results in English'
Sifirla; $script:SetupLanguage = 'en'
$script:gdDurum[(Bds $guncel)] = 'equivalent'
$r = Calistir { Invoke-FirewallStep $guncel }
Kontrol ($r.Yazi -like '*Minecraft server: suitable firewall rules already exist*' -and $r.Yazi -like '*Panel: no rules needed now*Phone access*') 'L5 en: equivalent rules + panel deferral in English' $r.Yazi
Kontrol ((Get-FirewallResultText 'ready') -eq 'ready' -and (Get-FirewallResultText 'partial') -eq 'partly done' -and (Get-FirewallResultText 'notDone') -eq 'not done' -and (Get-FirewallResultText 'skipped') -eq 'skipped' -and (Get-FirewallResultText 'unchecked') -eq 'could not be checked') 'L5 en: firewall result names translated for the summary'
$script:SetupLanguage = 'tr'
Kontrol ((Get-FirewallResultText 'ready') -eq 'hazır' -and (Get-FirewallResultText 'unchecked') -eq 'denetlenemedi' -and (Get-FirewallResultText 'partial') -eq 'kısmen' -and (Get-FirewallResultText 'notDone') -eq 'yapılmadı' -and (Get-FirewallResultText 'skipped') -eq 'atlandı') 'L5 tr: firewall result names shown as in 2.1 (hazır, kısmen, yapılmadı, atlandı, denetlenemedi)'
$script:SetupLanguage = 'en'
$n = Get-InstallFolderProblem (K-Yol 'MC [Sunucu]')
Kontrol ($n.StartsWith('The folder path cannot contain square brackets ([ or ]): ' + (K-Yol 'MC [Sunucu]') + '.') -and $n.EndsWith('Choose a folder without square brackets (e.g. ' + $DefaultFolder + ').')) 'L6 en: bracket refusal in English' $n
$n = Get-InstallFolderProblem $kurulu
Kontrol ($n.EndsWith('then rename the folder to a name without square brackets and run setup again with that folder.')) 'L6 en: rename-to-update hint in English' $n
Kontrol ((Get-InstallFolderProblem '\\sunucu\pay\x') -eq 'Cannot install to a network folder (\\...); choose a folder on this computer.' -and (Get-InstallFolderProblem 'C:\Windows\x').StartsWith('Cannot install to the Program Files or Windows folders')) 'L6 en: other folder refusals in English'
Kontrol ((Get-ServerNameProblem 'a;b') -eq 'The server name cannot contain ;' -and (Get-DefaultServerName) -eq 'Minecraft Server') 'L6 en: server name check and default name in English'
$script:SetupLanguage = 'tr'
Kontrol ((Get-DefaultServerName) -eq 'Minecraft Sunucusu' -and (Get-ServerNameProblem 'a;b') -eq 'Sunucu adında ; kullanılamaz.') 'L6 tr: default server name and check unchanged'
# EULA in English: O opens, A is not "accept"
Sifirla; $script:SetupLanguage = 'en'
$script:yanitlar.Enqueue('a'); $script:yanitlar.Enqueue('n')
$sonuc = $null
$r = Calistir { try { Confirm-Eula; $script:eula = 'kabul' } catch { $script:eula = $_.Exception.GetType().Name + ':' + $_.Exception.Message } }
Kontrol ($script:eula -eq 'OperationCanceledException:The Minecraft license was not accepted; nothing was changed.' -and $r.Yazi.Contains('Please type Y, N or O.') -and $script:istemler[0] -eq '  Do you accept? (Y = yes, N = no, O = open the agreements in your browser)') 'L7 en EULA: "a" is not accepted as yes (asks again), n cancels' ([string]$script:eula + ' || ' + $r.Yazi)
Kontrol ($r.Yazi.Contains('Minecraft End User License Agreement (EULA): ' + $EulaUrl) -and $r.Yazi.Contains('Microsoft Privacy Statement:                 ' + $PrivacyUrl)) 'L7 en EULA: both links listed, aligned'
Sifirla; $script:SetupLanguage = 'en'; $script:yanitlar.Enqueue('yes')
$r = Calistir { try { Confirm-Eula; $script:eula = 'kabul' } catch { $script:eula = $_.Exception.Message } }
Kontrol ($script:eula -eq 'kabul' -and $r.Yazi.Contains('Agreements accepted.')) 'L7 en EULA: yes accepts'
Kontrol ($script:spCagri -eq 0) 'L7 no browser was opened'
Remove-Item -Path function:Start-Process
$script:SetupLanguage = 'tr'

# ------------------------------------------------------------------ M. panel settings written by setup (contract F, B)
$MM = [IO.Path]::Combine($Calisma, 'M')
function M-Kurulum([string]$ad, $json, [bool]$gercekOrtak) {
  $yon = [IO.Path]::Combine($MM, $ad + '\app')
  [void][IO.Directory]::CreateDirectory($yon)
  if ($gercekOrtak) { [IO.File]::Copy($Ortak, [IO.Path]::Combine($yon, 'common.ps1'), $true) }
  else { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'common.ps1'), '# sahte', (New-Object Text.UTF8Encoding($true))) }
  if ($null -ne $json) { [IO.File]::WriteAllText([IO.Path]::Combine($yon, 'management-settings.json'), $json, (New-Object Text.UTF8Encoding($false))) }
  return $yon
}
function M-Json([string]$yon) {
  $y = [IO.Path]::Combine($yon, 'management-settings.json')
  if (-not [IO.File]::Exists($y)) { return $null }
  try { ConvertFrom-Json ([IO.File]::ReadAllText($y, [Text.Encoding]::UTF8)) } catch { 'JSON DEGIL' }
}
# What common.ps1 itself (the scripts' reader) makes of the file.
function M-Ortak-Okur([string]$yon) {
  & { param($b) . $b; Get-ManagementSettings } ([IO.Path]::Combine($yon, 'common.ps1'))
}
function M-Calistir([string]$yon, [bool]$onceki, [string]$dil, [bool]$secildi) {
  Sifirla; $script:SetupLanguage = $dil; $script:LanguageChosen = $secildi
  $r = Calistir { Invoke-SettingsStep $yon $onceki }
  return [pscustomobject]@{ Yazi = $r.Yazi; Uyarilar = @($script:warnings); Json = (M-Json $yon); PanelDili = $script:panelLanguage }
}
function Ozellik-Var($j, [string]$ad) { $null -ne $j -and $null -ne $j.PSObject.Properties[$ad] }

# M1 pure decision table
$script:SetupLanguage = 'en'; $script:LanguageChosen = $false
$y = Get-SettingsToWrite @{} $false
# Feature "idle auto-shutdown default 2 hours": a new install also gets AutoShutdownMinutes = 120 (int).
Kontrol ((@($y.Keys) -join ',') -eq 'Language,ChangePowerPlan,AutoShutdownMinutes' -and $y['Language'] -ceq 'en' -and $y['ChangePowerPlan'] -is [bool] -and -not $y['ChangePowerPlan'] -and $y['AutoShutdownMinutes'] -is [int] -and $y['AutoShutdownMinutes'] -eq 120) 'M1 new install: Language = setup language, ChangePowerPlan = false (even when the language was not chosen explicitly), AutoShutdownMinutes = 120'
$y = Get-SettingsToWrite @{ Language = 'tr'; PhoneAccess = $true } $false
Kontrol ($y['Language'] -ceq 'en' -and $y['ChangePowerPlan'] -eq $false -and $y['AutoShutdownMinutes'] -eq 120) 'M1 new install (no earlier app) overrides a leftover settings file'
$y = Get-SettingsToWrite @{} $false $true
Kontrol ((@($y.Keys) -join ',') -eq 'Language,ChangePowerPlan') 'M1 migrated 2.x install without a settings file: AutoShutdownMinutes not written (missing key keeps the old 60-minute default)'
$y = Get-SettingsToWrite @{ AutoShutdownMinutes = 90 } $false $true
Kontrol (-not $y.Contains('AutoShutdownMinutes')) 'M1 migrated install: a stored AutoShutdownMinutes is never overwritten'
$y = Get-SettingsToWrite @{ Language = 'tr'; ChangePowerPlan = $false } $true $true
Kontrol ($y.Count -eq 0) 'M1 migrated install with settings (update path): nothing written, AutoShutdownMinutes missing stays missing'
$y = Get-SettingsToWrite @{} $true
Kontrol ((@($y.Keys) -join ',') -eq 'ChangePowerPlan' -and $y['ChangePowerPlan'] -eq $true) 'M1 update, nothing set, language not chosen explicitly: only ChangePowerPlan = true'
$script:LanguageChosen = $true
$y = Get-SettingsToWrite @{ AutoShutdownMinutes = 60 } $true
Kontrol ((@($y.Keys) -join ',') -eq 'Language,ChangePowerPlan' -and $y['Language'] -ceq 'en' -and $y['ChangePowerPlan'] -eq $true) 'M1 update, pre-2.1 file, language chosen: Language = setup language, ChangePowerPlan = true'
$y = Get-SettingsToWrite @{ Language = 'tr'; ChangePowerPlan = $false } $true
Kontrol ($y.Count -eq 0) 'M1 update, both present: nothing written (existing Language and ChangePowerPlan=false kept)'
$y = Get-SettingsToWrite @{ Language = 'tr'; ChangePowerPlan = $null } $true
Kontrol ($y.Count -eq 0) 'M1 update, ChangePowerPlan present but null: not touched (only a missing key is filled)'
$y = Get-SettingsToWrite @{ ChangePowerPlan = $false } $true
Kontrol ((@($y.Keys) -join ',') -eq 'Language') 'M1 update, ChangePowerPlan=false present: kept; missing Language filled with the chosen language'

# M2 Invoke-SettingsStep with the real common.ps1 of the working copy
$yon = M-Kurulum 'M2 yeni en' $null $true
$o = M-Calistir $yon $false 'en' $true
Kontrol ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -is [bool] -and $o.Json.ChangePowerPlan -eq $false -and $o.PanelDili -eq 'en') 'M2 new install, en: file created with Language=en, ChangePowerPlan=false' (($o.Uyarilar -join ' / ') + ' ' + ($o.Json | ConvertTo-Json -Compress))
Kontrol ($o.Yazi.Contains('Panel language: English') -and $o.Yazi.Contains('Power plan: not changed') -and $o.Yazi -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'M2 new install, en: English confirmation lines' $o.Yazi
$ok = M-Ortak-Okur $yon
Kontrol ($ok.Language -ceq 'en' -and $ok.ChangePowerPlan -eq $false) 'M2 common.ps1 Get-ManagementSettings reads back Language=en, ChangePowerPlan=false' ($ok | Out-String)
Kontrol ($o.Json.AutoShutdownMinutes -is [int] -and $o.Json.AutoShutdownMinutes -eq 120 -and $ok.AutoShutdownMinutes -eq 120) 'M2 new install: AutoShutdownMinutes = 120 in the file and read back by common.ps1' ($o.Json | ConvertTo-Json -Compress)
$yon = M-Kurulum 'M2 tasinan ayarsiz' $null $true
Sifirla; $script:SetupLanguage = 'tr'; $script:LanguageChosen = $true
[void](Calistir { Invoke-SettingsStep $yon $false $true })
$j = M-Json $yon; $ok = M-Ortak-Okur $yon
Kontrol ($null -ne $j -and $null -eq $j.PSObject.Properties['AutoShutdownMinutes'] -and $ok.AutoShutdownMinutes -eq 60 -and $j.Language -ceq 'tr') 'M2 migrated 2.x install without settings: key not written, effective value stays 60' ($j | ConvertTo-Json -Compress)
$yon = M-Kurulum 'M2 yeni tr' $null $true
$o = M-Calistir $yon $false 'tr' $false
Kontrol ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $false -and $o.Yazi.Contains('Panel dili: Türkçe') -and $o.Yazi.Contains('Güç planı: değiştirilmez')) 'M2 new install, tr (silent default): Language=tr, ChangePowerPlan=false, Turkish lines' $o.Yazi
$pin = '{"PhoneAccess":true,"PinHash":"pbkdf2$1$QQ==$QQ==","AutoShutdownMinutes":90,"WelcomeText":"Selam {ad}"}'
$yon = M-Kurulum 'M3 eski' $pin $true
$o = M-Calistir $yon $true 'en' $true
Kontrol ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $true -and $o.Json.PhoneAccess -eq $true -and $o.Json.PinHash -eq 'pbkdf2$1$QQ==$QQ==' -and $o.Json.AutoShutdownMinutes -eq 90 -and $o.Json.WelcomeText -eq 'Selam {ad}') 'M3 update of a pre-2.1 install, en chosen: Language=en and ChangePowerPlan=true added; PIN, phone access and other keys kept' ($o.Json | ConvertTo-Json -Compress)
Kontrol ($o.Yazi.Contains('Power plan: switches to High Performance')) 'M3 tells that the power plan option stays on' $o.Yazi
$yon = M-Kurulum 'M3 eski sessiz' $pin $true
$o = M-Calistir $yon $true 'en' $false
Kontrol ($o.Uyarilar.Count -eq 0 -and -not (Ozellik-Var $o.Json 'Language') -and $o.Json.ChangePowerPlan -eq $true -and $o.PanelDili -eq 'tr' -and $o.Yazi.Contains('Panel language left unchanged: Türkçe')) 'M3 silent update without -Language: Language not written (stays Turkish), ChangePowerPlan=true' (($o.Json | ConvertTo-Json -Compress) + ' || ' + $o.Yazi)
$yon = M-Kurulum 'M4 yeni surum' '{"Language":"tr","ChangePowerPlan":false,"PinHash":null}' $true
$once = [IO.File]::ReadAllBytes([IO.Path]::Combine($yon, 'management-settings.json'))
$o = M-Calistir $yon $true 'en' $true
$sonra = [IO.File]::ReadAllBytes([IO.Path]::Combine($yon, 'management-settings.json'))
Kontrol ($o.Uyarilar.Count -eq 0 -and ([Convert]::ToBase64String($once) -eq [Convert]::ToBase64String($sonra)) -and $o.PanelDili -eq 'tr' -and $o.Yazi.Contains('Panel language left unchanged: Türkçe') -and $o.Yazi.Contains('Power plan: not changed')) 'M4 update of a 2.1 install (Language=tr, power off), setup in en: file untouched, existing choices kept' $o.Yazi
$yon = M-Kurulum 'M4 en acik' '{"Language":"en","ChangePowerPlan":true}' $true
$o = M-Calistir $yon $true 'tr' $true
Kontrol ($o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $true -and $o.Yazi.Contains('Panel dili değiştirilmedi: English')) 'M4 update of an English install with setup in tr: Language=en kept, power on kept' $o.Yazi
$yon = M-Kurulum 'M5 dosya yok' $null $true
$o = M-Calistir $yon $true 'tr' $true
Kontrol ($o.Uyarilar.Count -eq 0 -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $true) 'M5 update of an install that never saved settings: file created with Language and ChangePowerPlan=true' ($o.Json | ConvertTo-Json -Compress)
Kontrol ($null -eq $o.Json.PSObject.Properties['AutoShutdownMinutes'] -and (M-Ortak-Okur $yon).AutoShutdownMinutes -eq 60) 'M5 update without a stored AutoShutdownMinutes: not written, effective value stays 60 (old default)' ($o.Json | ConvertTo-Json -Compress)
foreach ($deger in @(0, 30, 60, 240)) {
  $yon = M-Kurulum ('M5 sure ' + $deger) ('{"Language":"tr","ChangePowerPlan":false,"AutoShutdownMinutes":' + $deger + '}') $true
  $once = [IO.File]::ReadAllBytes([IO.Path]::Combine($yon, 'management-settings.json'))
  $o = M-Calistir $yon $true 'en' $true
  $sonra = [IO.File]::ReadAllBytes([IO.Path]::Combine($yon, 'management-settings.json'))
  Kontrol ([Convert]::ToBase64String($once) -eq [Convert]::ToBase64String($sonra) -and (M-Ortak-Okur $yon).AutoShutdownMinutes -eq $deger) ('M5 update keeps a stored AutoShutdownMinutes = ' + $deger + ' (file untouched)')
}
$yon = M-Kurulum 'M6 bozuk' '[1,2]' $true
$o = M-Calistir $yon $false 'en' $true
Kontrol ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].StartsWith('Could not write the panel settings (language, power plan): ') -and [IO.File]::ReadAllText([IO.Path]::Combine($yon, 'management-settings.json')) -eq '[1,2]' -and $null -eq $o.PanelDili) 'M6 settings file is a JSON array: warning, file left as it was' ($o.Uyarilar -join ' / ')
$yon = M-Kurulum 'M6 metin' 'bozuk {' $true
$o = M-Calistir $yon $true 'tr' $true
Kontrol ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].StartsWith('Panel ayarları (dil, güç planı) yazılamadı: ') -and [IO.File]::ReadAllText([IO.Path]::Combine($yon, 'management-settings.json')) -eq 'bozuk {') 'M6 settings file is not JSON: Turkish warning, file left as it was' ($o.Uyarilar -join ' / ')
$yon = M-Kurulum 'M7 eski ortak' $null $false
$o = M-Calistir $yon $false 'en' $true
Kontrol ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].Contains('Write-ManagementSetting was not found in common.ps1') -and $null -eq $o.Json) 'M7 common.ps1 without the settings writer: warning only, nothing written' ($o.Uyarilar -join ' / ')

# ------------------------------------------------------------------ N. desktop shortcuts across languages (mocked .lnk files)
# Read-Shortcut / Write-Shortcut are replaced by fakes that store the target and arguments as JSON in a *.lnk file inside
# this scratch folder: no real shortcut is created and the real desktop is never touched.
${function:New-Shortcuts} = $GercekKisayollar
$script:yazilan = New-Object System.Collections.Generic.List[string]
function Read-Shortcut($sh, [string]$path) {
  $j = ConvertFrom-Json ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
  if (-not $j.Target) { throw 'sahte kısayol değil' }
  return @{ Target = [string]$j.Target; Arg = [string]$j.Arg }
}
function Write-Shortcut($sh, [string]$path, $t) {
  if (-not (Scratch-Mi $path)) { throw ('SAFETY: shortcut outside the scratch folder: ' + $path) }
  $script:yazilan.Add([IO.Path]::GetFileName($path))
  $j = [ordered]@{ Target = $t.Target; Arg = $t.Arg; Folder = $t.Folder; Icon = $t.Icon; Description = $t.Description }
  [IO.File]::WriteAllText($path, (ConvertTo-Json $j -Compress), (New-Object Text.UTF8Encoding($false)))
}
$NK = [IO.Path]::Combine($Calisma, 'N')
$NKur = [IO.Path]::Combine($NK, 'kurulum\mcserver')       # install folder (only its path is used)
$NYon = [IO.Path]::Combine($NKur, 'app')
function Sahte-Lnk([string]$klasor, [string]$ad, [string]$hedef, [string]$arg) {
  [IO.File]::WriteAllText([IO.Path]::Combine($klasor, $ad + '.lnk'), (ConvertTo-Json ([ordered]@{ Target = $hedef; Arg = $arg }) -Compress), (New-Object Text.UTF8Encoding($false)))
}
function Masaustu([string]$ad) { $k = [IO.Path]::Combine($NK, $ad); if ([IO.Directory]::Exists($k)) { [IO.Directory]::Delete($k, $true) }; [void][IO.Directory]::CreateDirectory($k); return $k }
function Sirala($a) { $x = [string[]]@($a | ForEach-Object { $_ } | Where-Object { $null -ne $_ }); [Array]::Sort($x, [StringComparer]::Ordinal); return ($x -join ', ') }
function Lnk-Adlari([string]$k) { Sirala @([IO.Directory]::GetFiles($k) | ForEach-Object { [IO.Path]::GetFileName($_) }) }
function Lnk([string]$k, [string]$ad) { ConvertFrom-Json ([IO.File]::ReadAllText([IO.Path]::Combine($k, $ad + '.lnk'), [Text.Encoding]::UTF8)) }
$argBaslat = '-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($NYon, 'start.ps1') + '"'
$argKapat = '-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($NYon, 'stop.ps1') + '"'
$panelHedef = [IO.Path]::Combine($NYon, 'ServerPanel.exe')
function Tr-Kisayollari([string]$k) {
  Sahte-Lnk $k 'Sunucu Paneli' $panelHedef ''
  Sahte-Lnk $k 'Sunucuyu Başlat' $PsExe $argBaslat
  Sahte-Lnk $k 'Sunucuyu Kapat' $PsExe $argKapat
}
function N-Calistir([string]$k, [string]$dil, [string]$panelDili) {
  Sifirla; $script:yazilan.Clear(); $script:SetupLanguage = $dil
  # Section M leaves $script:panelLanguage set; unless a test gives one, the panel language is unknown (falls back to $dil).
  if ($panelDili) { $script:panelLanguage = $panelDili } else { $script:panelLanguage = $null }
  $script:nDonus = $null
  $r = Calistir { $script:nDonus = @(New-Shortcuts $k $NKur) }   # as Invoke-Setup does
  return [pscustomobject]@{ Kaldirilan = (Sirala $script:nDonus); Yazilan = @($script:yazilan); Uyarilar = @($script:warnings); Yazi = $r.Yazi }
}
Kontrol ((${function:Write-Shortcut}).ToString() -like '*WriteAllText*' -and (${function:Read-Shortcut}).ToString() -notlike '*CreateShortcut*') 'N mocks are active (fake .lnk files only)'

$k = Masaustu 'N1 bos'
$o = N-Calistir $k 'tr'
$p = Lnk $k 'Sunucu Paneli'; $b = Lnk $k 'Sunucuyu Başlat'; $c = Lnk $k 'Sunucuyu Kapat'
Kontrol ((Lnk-Adlari $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.Kaldirilan -eq '') 'N1 empty desktop, tr: three Turkish shortcuts' (Lnk-Adlari $k)
Kontrol ($p.Target -eq $panelHedef -and $p.Arg -eq '' -and $b.Target -eq $PsExe -and $b.Arg -eq $argBaslat -and $c.Arg -eq $argKapat -and $b.Folder -eq $NYon -and $b.Icon -like '*shell32.dll,137' -and $c.Icon -like '*shell32.dll,27' -and $p.Icon -eq ($panelHedef + ',0')) 'N1 targets (app\ServerPanel.exe, app\start.ps1, app\stop.ps1), arguments, working folder and icons as in 2.x'
Kontrol ($b.Description -eq 'Minecraft sunucusunu başlatır ve konsolunu gösterir.') 'N1 Turkish description unchanged'

$k = Masaustu 'N2 tr-en'
Tr-Kisayollari $k
$o = N-Calistir $k 'en'
Kontrol ((Lnk-Adlari $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk' -and $o.Kaldirilan -eq 'Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat' -and $o.Uyarilar.Count -eq 0) 'N2 update tr -> en: English shortcuts replace the Turkish ones (no duplicates)' ((Lnk-Adlari $k) + ' | removed: ' + $o.Kaldirilan)
Kontrol ((Lnk $k 'Start Server').Arg -eq $argBaslat -and (Lnk $k 'Start Server').Description -eq 'Starts the Minecraft server and shows its console.') 'N2 English shortcut has the same target/arguments and an English description'

$k = Masaustu 'N3 en-tr'
Sahte-Lnk $k 'Server Panel' $panelHedef ''
Sahte-Lnk $k 'Start Server' $PsExe $argBaslat
Sahte-Lnk $k 'Stop Server' $PsExe $argKapat
$o = N-Calistir $k 'tr'
Kontrol ((Lnk-Adlari $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.Kaldirilan -eq 'Server Panel, Start Server, Stop Server') 'N3 update en -> tr: Turkish shortcuts replace the English ones' (Lnk-Adlari $k)

$k = Masaustu 'N4 ayni dil'
Tr-Kisayollari $k
$o = N-Calistir $k 'tr'
Kontrol ((Lnk-Adlari $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.Kaldirilan -eq '' -and $o.Yazilan.Count -eq 3) 'N4 update in the same language: shortcuts rewritten in place, nothing removed'

$k = Masaustu 'N5 yeniden adlandirilmis'
Sahte-Lnk $k 'Minecraft Aç' $PsExe $argBaslat
Sahte-Lnk $k 'Sunucu Paneli' $panelHedef ''
$o = N-Calistir $k 'en'
Kontrol ((Lnk-Adlari $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk' -and $o.Kaldirilan -eq 'Minecraft Aç, Sunucu Paneli') 'N5 a renamed shortcut of this install is found by target + arguments and replaced' ((Lnk-Adlari $k) + ' | ' + $o.Kaldirilan)

$k = Masaustu 'N6 bicim'
Sahte-Lnk $k 'Sunucuyu Başlat' ($PsExe.ToUpperInvariant()) ('  -noprofile   -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($NYon, 'START.ps1') + '" ')
Sahte-Lnk $k 'Sunucu Paneli' ($panelHedef.ToLowerInvariant()) ''
$o = N-Calistir $k 'en'
Kontrol ($o.Kaldirilan -eq 'Sunucu Paneli, Sunucuyu Başlat') 'N6 matching ignores letter case and extra spaces in target and arguments' $o.Kaldirilan

$k = Masaustu 'N7 baskalari'
$baska = [IO.Path]::Combine($NK, 'baska kurulum\app')
Sahte-Lnk $k 'Sunucu Paneli' ([IO.Path]::Combine($baska, 'ServerPanel.exe')) ''
Sahte-Lnk $k 'Sunucuyu Başlat' $PsExe ('-NoProfile -ExecutionPolicy Bypass -File "' + [IO.Path]::Combine($baska, 'start.ps1') + '"')
Sahte-Lnk $k 'Not Defteri' 'C:\Windows\notepad.exe' ''
Sahte-Lnk $k 'pwsh baslat' 'C:\Program Files\PowerShell\7\pwsh.exe' $argBaslat
Sahte-Lnk $k 'Panel parametreli' $panelHedef '--no-browser'
[IO.File]::WriteAllText([IO.Path]::Combine($k, 'bozuk.lnk'), 'bu bir kısayol değil')
[IO.File]::WriteAllText([IO.Path]::Combine($k, 'not.txt'), 'x')
$o = N-Calistir $k 'en'
Kontrol ((Lnk-Adlari $k) -eq 'Not Defteri.lnk, Panel parametreli.lnk, Server Panel.lnk, Start Server.lnk, Stop Server.lnk, Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, bozuk.lnk, not.txt, pwsh baslat.lnk' -and $o.Kaldirilan -eq '' -and $o.Uyarilar.Count -eq 0) 'N7 another install''s shortcuts, other programs, other arguments and unreadable files are left alone' (Lnk-Adlari $k)
Kontrol ((Lnk $k 'Sunucu Paneli').Target -eq [IO.Path]::Combine($baska, 'ServerPanel.exe')) 'N7 the other install''s "Sunucu Paneli" still points to the other install'
$o = N-Calistir $k 'tr'
Kontrol ((Lnk $k 'Sunucu Paneli').Target -eq $panelHedef -and $o.Kaldirilan -eq 'Server Panel, Start Server, Stop Server') 'N7 setup in tr overwrites a same-named shortcut as 2.x did, and removes this install''s English ones' $o.Kaldirilan

$k = Masaustu 'N8 salt okunur'
Tr-Kisayollari $k
$ro = [IO.Path]::Combine($k, 'Sunucuyu Kapat.lnk')
[IO.File]::SetAttributes($ro, [IO.FileAttributes]::ReadOnly)
$o = N-Calistir $k 'en'
[IO.File]::SetAttributes($ro, [IO.FileAttributes]::Normal)
Kontrol ($o.Uyarilar.Count -eq 1 -and $o.Uyarilar[0].StartsWith('Could not remove an old shortcut: ' + $ro) -and $o.Kaldirilan -eq 'Sunucu Paneli, Sunucuyu Başlat' -and (Lnk-Adlari $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk, Sunucuyu Kapat.lnk') 'N8 an old shortcut that cannot be deleted: warning, the rest still done' (($o.Uyarilar -join ' / ') + ' | ' + (Lnk-Adlari $k))

# N9-N11 (review round 4): the names follow the panel's language (what the panel and the scripts call the shortcuts),
# not the setup language; the setup language is only the fallback when the panel language is unknown.
$k = Masaustu 'N9 panel tr kurulum en'
Tr-Kisayollari $k
$o = N-Calistir $k 'en' 'tr'
Kontrol ((Lnk-Adlari $k) -eq 'Sunucu Paneli.lnk, Sunucuyu Başlat.lnk, Sunucuyu Kapat.lnk' -and $o.Kaldirilan -eq '' -and $o.Yazilan.Count -eq 3) 'N9 English setup, Turkish panel: Turkish shortcuts kept (rewritten in place), none removed' ((Lnk-Adlari $k) + ' | removed: ' + $o.Kaldirilan)
$k = Masaustu 'N10 panel en kurulum tr'
Tr-Kisayollari $k
$o = N-Calistir $k 'tr' 'en'
Kontrol ((Lnk-Adlari $k) -eq 'Server Panel.lnk, Start Server.lnk, Stop Server.lnk' -and $o.Kaldirilan -eq 'Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') 'N10 Turkish setup, English panel: English shortcuts replace the Turkish ones' ((Lnk-Adlari $k) + ' | removed: ' + $o.Kaldirilan)
$script:panelLanguage = 'tr'; $script:SetupLanguage = 'en'
$n1 = (@('panel', 'start', 'stop') | ForEach-Object { Get-ShortcutName $_ }) -join ', '
$n2 = Get-ShortcutName 'stop' 'en'
$script:panelLanguage = $null
$n3 = (@('panel', 'start', 'stop') | ForEach-Object { Get-ShortcutName $_ }) -join ', '
Kontrol ($n1 -eq 'Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat' -and $n2 -eq 'Stop Server' -and $n3 -eq 'Server Panel, Start Server, Stop Server') 'N11 Get-ShortcutName: panel language first, an explicit language wins, setup language when the panel language is unknown' ($n1 + ' | ' + $n2 + ' | ' + $n3)

# ------------------------------------------------------------------ E (new). whole Invoke-Setup with settings and languages
function Assert-Environment { }
# Section K restored the real Select-InstallFolder; mock it again (guarded).
function Select-InstallFolder { if (-not (Scratch-Mi $script:hedefKlasor)) { throw ('SAFETY: target outside the scratch folder: ' + $script:hedefKlasor) }; return $script:hedefKlasor }
function Assert-NotRunning([string]$target) { }
function Stop-Panel([string]$panelExe) { return $false }
function Get-AppFileList { , @() }
function Confirm-Eula { throw 'TEST: Confirm-Eula must not be called' }
function Test-Administrator { return $script:yonetici }
function Invoke-FirewallStep([string]$target) { $script:serverRulesOk = $script:gdSunucu; return $script:gdSonuc }
# Write-SummaryLine writes the label with -NoNewline: the value is the next record (joined with a newline by Calistir).
function Ozet-Degeri([string]$yazi, [string]$etiket) { $m = [regex]::Match($yazi, '(?m)^  ' + [regex]::Escape($etiket) + ' *: \n([^\n]*)'); if ($m.Success) { return $m.Groups[1].Value }; return $null }
function Ortak-Kopyala([string]$kok) { [IO.File]::Copy($Ortak, [IO.Path]::Combine($kok, 'app\common.ps1'), $true) }
function New-Shortcuts([string]$Folder, [string]$target) { $script:kisayolCagri++; if ($script:kisayolHata) { throw 'kısayol hatası (taklit)' }; $script:kisayolKaldirilan }
$script:kisayolKaldirilan = @()
function Start-PanelProcess([string]$panelExe, [string]$management, [string]$arguments) { $script:panelBaslatma.Add($arguments) }
$script:panelBaslatma = New-Object System.Collections.Generic.List[string]
# Fresh install: a mocked copy step puts the real common.ps1 and a fake build.ps1 into the target (no other file).
function Copy-AppFiles([string]$targetManagement, [string[]]$list) {
  if (-not (Scratch-Mi $targetManagement)) { throw ('SAFETY: copy target outside the scratch folder: ' + $targetManagement) }
  [void][IO.Directory]::CreateDirectory([IO.Path]::Combine($targetManagement, 'src'))
  [IO.File]::Copy($Ortak, [IO.Path]::Combine($targetManagement, 'common.ps1'), $true)
  # The fake build.ps1 records the arguments setup passed (no param block: they arrive in $args).
  $d = '$e = [IO.Path]::Combine([IO.Path]::GetDirectoryName($PSScriptRoot), ''ServerPanel.exe'')' + "`r`n" + '[IO.File]::WriteAllText($e, ''sahte'')' + "`r`n" +
       '[IO.File]::WriteAllText([IO.Path]::Combine($PSScriptRoot, ''build-args.txt''), ($args -join '' ''))' + "`r`n" + 'exit 0' + "`r`n"
  [IO.File]::WriteAllText([IO.Path]::Combine($targetManagement, 'src\build.ps1'), $d, (New-Object Text.UTF8Encoding($true)))
}
function Kur2([hashtable]$k) {
  $script:panelBaslatma.Clear()
  $script:SetupLanguage = $k.Dil; $script:LanguageChosen = [bool]$k.Secildi
  $script:kisayolKaldirilan = @($k.Kaldirilan)
  $o = Kur $k
  $j = M-Json ([IO.Path]::Combine($k.H.Kok, 'app'))
  $o | Add-Member -NotePropertyName Json -NotePropertyValue $j
  $o | Add-Member -NotePropertyName Baslatma -NotePropertyValue @($script:panelBaslatma)
  $da = [IO.Path]::Combine($k.H.Kok, 'app\src\build-args.txt')
  $dv = $null; if ([IO.File]::Exists($da)) { $dv = [IO.File]::ReadAllText($da).Trim(); [IO.File]::Delete($da) }
  $o | Add-Member -NotePropertyName DerleArg -NotePropertyValue $dv
  return $o
}
$turkce = '[çğıöşüÇĞİÖŞÜ]'
$yeniKok = [IO.Path]::Combine($Calisma, 'E10 fresh')
$o = Kur2 @{ H = @{ Kok = $yeniKok; Log = [IO.Path]::Combine($yeniKok, 'yok.txt') }; Dil = 'en'; Secildi = $true; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Yazi -notlike $kurulumHatasi -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $false) 'E10 fresh install in English: Language=en, ChangePowerPlan=false written' ($o.Yazi.Substring([Math]::Max(0, $o.Yazi.Length - 600)))
Kontrol ($o.Yazi.Contains('=== Minecraft Server Panel 3.0: setup ===') -and $o.Yazi.Contains('[1/8] Install folder') -and $o.Yazi.Contains('A new installation will be made.') -and $o.Yazi.Contains('[8/8] Done') -and $o.Yazi.Contains('Setup complete.') -and (Ozet-Degeri $o.Yazi 'Panel language') -eq 'English' -and $o.Yazi.Contains('Start the server with the "Start Server" shortcut')) 'E10 English banner, steps, summary and hints'
$masaustuYolu = [Environment]::GetFolderPath('Desktop')
$satirlar = @($o.Yazi -split "`n" | Where-Object { $_ -cmatch $turkce -and -not $_.Contains($masaustuYolu) })
Kontrol ($satirlar.Count -eq 0) 'E10 no Turkish letters anywhere in the English run' ($satirlar -join ' || ')
Kontrol ((Ozet-Degeri $o.Yazi 'Firewall') -eq 'ready' -and (Ozet-Degeri $o.Yazi 'Shortcuts') -eq 'on the desktop: Server Panel, Start Server, Stop Server' -and (Ozet-Degeri $o.Yazi 'Action') -eq 'new installation') 'E10 summary values translated (firewall result, shortcut names)'
Kontrol ($o.DerleArg -ceq '-Language en') 'E10 build.ps1 is called with -Language en (build lines in English)' ([string]$o.DerleArg)

$yeniKok = [IO.Path]::Combine($Calisma, 'E11 taze tr')
$o = Kur2 @{ H = @{ Kok = $yeniKok; Log = [IO.Path]::Combine($yeniKok, 'yok.txt') }; Dil = 'tr'; Secildi = $false; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Yazi -notlike $kurulumHatasi -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $false -and $o.Yazi.Contains('=== Minecraft Server Panel 3.0 (Sunucu Paneli): kurulum ===') -and $o.Yazi.Contains('Kurulum tamamlandı.') -and (Ozet-Degeri $o.Yazi 'Panel dili') -eq 'Türkçe' -and (Ozet-Degeri $o.Yazi 'Kısayollar') -eq 'masaüstünde: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') 'E11 fresh silent install in Turkish: Language=tr, ChangePowerPlan=false, Turkish output'
Kontrol ($o.DerleArg -ceq '-Language tr') 'E11 build.ps1 is called with -Language tr' ([string]$o.DerleArg)

$h = Sahte-Kurulum 'E12 eski 2.0' $false
Ortak-Kopyala $h.Kok
$o = Kur2 @{ H = $h; Dil = 'tr'; Secildi = $false; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Yazi -notlike $kurulumHatasi -and $o.Json.ChangePowerPlan -eq $true -and -not (Ozellik-Var $o.Json 'Language') -and $o.Json.PhoneAccess -eq $false -and (Ozellik-Var $o.Json 'PinHash')) 'E12 silent update of a pre-2.1 install: ChangePowerPlan=true added, Language not written, other keys kept' ($o.Json | ConvertTo-Json -Compress)
Kontrol ($o.Yazi.Contains('GÜNCELLEME yapılacak') -and $o.Yazi.Contains('Güç planı: sunucu açılınca Yüksek Performans''a geçilir')) 'E12 Turkish update output mentions the kept power-plan behaviour'
Probe-Bitsin $h

$h = Sahte-Kurulum 'E13 eski en' $false
Ortak-Kopyala $h.Kok
$o = Kur2 @{ H = $h; Dil = 'en'; Secildi = $true; Gd = 'ready'; GdSunucu = $true; Yanitlar = @('', 'n'); Kaldirilan = @('Sunucu Paneli', 'Sunucuyu Başlat', 'Sunucuyu Kapat') }
Kontrol ($o.Yazi -notlike $kurulumHatasi -and $o.Json.Language -ceq 'en' -and $o.Json.ChangePowerPlan -eq $true) 'E13 interactive update of a pre-2.1 install in English: Language=en and ChangePowerPlan=true' ($o.Json | ConvertTo-Json -Compress)
Kontrol (($o.Istemler -join ' | ') -eq (@('  Continue? (Y/n)', '  Open the panel now? (Y/n)', '  Press Enter to close this window') -join ' | ')) 'E13 English prompts in the right order' ($o.Istemler -join ' | ')
Kontrol ($o.Yazi.Contains('Old shortcuts replaced: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') -and $o.Baslatma.Count -eq 0) 'E13 replaced Turkish shortcuts are reported; panel not opened after answering n' (($o.Baslatma -join ',') + ' || ' + $o.Yazi.Substring([Math]::Max(0, $o.Yazi.Length - 1500)))
Probe-Bitsin $h

$h = Sahte-Kurulum 'E14 yonetici en' $true
Ortak-Kopyala $h.Kok
$o = Kur2 @{ H = $h; Dil = 'en'; Secildi = $true; Yonetici = $true; Gd = 'ready'; GdSunucu = $true }
Kontrol ($o.Baslatma.Count -eq 0 -and $o.Yazi.Contains('Setup is running as administrator, so the panel was not opened from here. Open the panel with the "Server Panel" shortcut on the desktop.') -and @($o.Uyarilar | Where-Object { $_ -like 'Phone access is on; open the panel this way once*' }).Count -eq 1) 'E14 elevated English run: panel not started (ku-1), English shortcut name in the hint' ($o.Yazi.Substring([Math]::Max(0, $o.Yazi.Length - 500)))
$h = Sahte-Kurulum 'E15 telefon en' $true
Ortak-Kopyala $h.Kok
$o = Kur2 @{ H = $h; Dil = 'en'; Secildi = $true; Gd = 'notDone'; GdSunucu = $false; Sessiz = $true }
Kontrol (($o.Baslatma -join ',') -eq '--no-browser' -and $o.Yazi.Contains('Phone access is on, so the panel was restarted in the background.') -and $o.Yazi.Contains('If Windows Firewall asks on the first start') -and (Ozet-Degeri $o.Yazi 'Firewall') -eq 'not done') 'E15 silent English update with phone access: background restart (--no-browser), first-start advice, translated result'

# E16/E17 (review round 4): in update mode the shortcut names follow the panel's (kept) language, not the setup language.
$h = Sahte-Kurulum 'E16 eski 2.0 sessiz en' $false
Ortak-Kopyala $h.Kok
$o = Kur2 @{ H = $h; Dil = 'en'; Secildi = $false; Gd = 'ready'; GdSunucu = $true; Sessiz = $true }
Kontrol ($o.Yazi -notlike $kurulumHatasi -and -not (Ozellik-Var $o.Json 'Language') -and $o.Json.ChangePowerPlan -eq $true -and $o.Yazi.Contains('Panel language left unchanged: Türkçe')) 'E16 silent update of a Turkish pre-2.1 install on English Windows: Language not written, panel stays Turkish, output English' ($o.Json | ConvertTo-Json -Compress)
Kontrol ((Ozet-Degeri $o.Yazi 'Shortcuts') -eq 'on the desktop: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat' -and $o.Yazi.Contains('Start the server with the "Sunucuyu Başlat" shortcut')) 'E16 shortcuts keep the Turkish names the Turkish panel and scripts refer to' ((Ozet-Degeri $o.Yazi 'Shortcuts') + ' || ' + $o.Yazi.Substring([Math]::Max(0, $o.Yazi.Length - 600)))
Kontrol ($o.DerleArg -ceq '-Language en') 'E16 build lines follow the setup language (-Language en)' ([string]$o.DerleArg)
Probe-Bitsin $h

$h = Sahte-Kurulum 'E17 dil tr secim en' $false
Ortak-Kopyala $h.Kok
[IO.File]::WriteAllText([IO.Path]::Combine($h.Yon, 'management-settings.json'), '{"PhoneAccess":false,"PinHash":null,"Language":"tr","ChangePowerPlan":false}')
$o = Kur2 @{ H = $h; Dil = 'en'; Secildi = $true; Gd = 'ready'; GdSunucu = $true; Yanitlar = @('', 'n') }
Kontrol ($o.Yazi -notlike $kurulumHatasi -and $o.Json.Language -ceq 'tr' -and $o.Json.ChangePowerPlan -eq $false -and $o.Yazi.Contains('Panel language left unchanged: Türkçe')) 'E17 Language=tr install, English chosen at the prompt: Language=tr and ChangePowerPlan=false kept' ($o.Json | ConvertTo-Json -Compress)
$sonOzet = $o.Yazi.Substring($o.Yazi.LastIndexOf('Setup complete.'))   # the final summary, not the one shown before 'Continue?'
Kontrol ((Ozet-Degeri $sonOzet 'Shortcuts') -eq 'on the desktop: Sunucu Paneli, Sunucuyu Başlat, Sunucuyu Kapat') 'E17 shortcuts named in the panel language (Turkish), not the setup language' (Ozet-Degeri $sonOzet 'Shortcuts')
Probe-Bitsin $h
$script:panelLanguage = $null

# ------------------------------------------------------------------ DL. build.ps1 -Language (review round 4; real build.ps1 copy, tiny C# source, scratch only)
$DlKaynak = [IO.Path]::Combine($Calisma0, 'app\src\build.ps1')
$dlt = $null; $dle = $null
[void][Management.Automation.Language.Parser]::ParseFile($DlKaynak, [ref]$dlt, [ref]$dle)
$dlb = [IO.File]::ReadAllBytes($DlKaynak); $dlm = [IO.File]::ReadAllText($DlKaynak, [Text.Encoding]::UTF8)
Kontrol (@($dle).Count -eq 0 -and $dlb[0] -eq 0xEF -and $dlb[1] -eq 0xBB -and $dlb[2] -eq 0xBF -and -not [regex]::IsMatch($dlm, '[^\r]\n')) 'DL build.ps1 parses, UTF-8 BOM, CRLF'
Kontrol ([IO.File]::ReadAllText($Betik, [Text.Encoding]::UTF8).Contains('& $PsExe -NoProfile -ExecutionPolicy Bypass -File $build -Language $script:SetupLanguage')) 'DL setup.ps1 passes the setup language to build.ps1'
$DL = [IO.Path]::Combine($Calisma, 'DL')
function Dl-Kur([string]$ad, [string]$cs, [string]$surum = '3.0.0') {
  $kay = [IO.Path]::Combine($DL, $ad + '\app\src')
  if (-not (Scratch-Mi $kay)) { throw 'SAFETY: DL' }
  [void][IO.Directory]::CreateDirectory($kay)
  [IO.File]::Copy($DlKaynak, [IO.Path]::Combine($kay, 'build.ps1'), $true)
  [IO.File]::WriteAllText([IO.Path]::Combine($kay, 'ServerPanel.cs'), $cs)
  if ($surum -ne '-') { [IO.File]::WriteAllText([IO.Path]::Combine($DL, $ad + '\app\VERSION'), $surum) }   # app\VERSION: the app's version (build.ps1 needs it)
  return [IO.Path]::Combine($kay, 'build.ps1')
}
function Dl-Calistir([string]$betik, [string[]]$a) {
  $ErrorActionPreference = 'Continue'
  $c = & $px -NoProfile -ExecutionPolicy Bypass -File $betik @a 2>&1 | ForEach-Object { [string]$_ } | Out-String
  return [pscustomobject]@{ Kod = $LASTEXITCODE; Yazi = $c }
}
$px = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$iyiCs = 'class P { static void Main() { } }'
$kotuCs = 'class P { static void Main() { int x = ; } }'
$b1 = Dl-Kur 'iyi' $iyiCs
$o = Dl-Calistir $b1 @('-Language', 'en')
Kontrol ($o.Kod -eq 0 -and $o.Yazi.Contains('Built: ') -and $o.Yazi.Contains('Phone icons: ') -and $o.Yazi -cnotmatch '[çğıöşüÇĞİÖŞÜ]|Derlendi|Telefon simgeleri') 'DL build.ps1 -Language en: English build lines' $o.Yazi
$o = Dl-Calistir $b1 @('-Language', 'tr')
Kontrol ($o.Kod -eq 0 -and $o.Yazi.Contains('Derlendi: ') -and $o.Yazi.Contains('Telefon simgeleri: ') -and -not $o.Yazi.Contains('Built:')) 'DL build.ps1 -Language tr: Turkish build lines' $o.Yazi
$o = Dl-Calistir $b1 @()
Kontrol ($o.Kod -eq 0 -and $o.Yazi.Contains('Derlendi: ') -and $o.Yazi.Contains('Telefon simgeleri: ')) 'DL build.ps1 without -Language (manual run): Turkish, as before' $o.Yazi
Kontrol ($o.Yazi.Contains([IO.Path]::Combine($DL, 'iyi\app\ServerPanel.exe')) -and [IO.File]::Exists([IO.Path]::Combine($DL, 'iyi\app\ServerPanel.exe')) -and [IO.File]::Exists([IO.Path]::Combine($DL, 'iyi\app\panel\icon-180.png'))) 'DL build.ps1 writes app\ServerPanel.exe and app\panel\icon-*.png (renamed outputs)' $o.Yazi
$b2 = Dl-Kur 'kotu' $kotuCs
$o = Dl-Calistir $b2 @('-Language', 'en')
Kontrol ($o.Kod -ne 0 -and $o.Yazi.Contains('Build failed (exit code ') -and -not $o.Yazi.Contains('Derleme')) 'DL build.ps1 -Language en: compile error reported in English, non-zero exit' $o.Yazi
$o = Dl-Calistir $b2 @('-Language', 'tr')
Kontrol ($o.Kod -ne 0 -and $o.Yazi -match 'Derleme ba\S+ \(\S+ kodu \d') 'DL build.ps1 -Language tr: compile error reported in Turkish' $o.Yazi
$o = Dl-Calistir $b1 @('-Language', 'de')
Kontrol ($o.Kod -ne 0 -and -not $o.Yazi.Contains('Built') -and -not $o.Yazi.Contains('Derlendi')) 'DL build.ps1 -Language de is rejected' $o.Yazi
# app\VERSION (update notice feature): the version goes into the exe's version attributes; a missing or invalid file stops the build.
$dlv = (Get-Item -LiteralPath ([IO.Path]::Combine($DL, 'iyi\app\ServerPanel.exe'))).VersionInfo
Kontrol ($dlv.ProductVersion -ceq '3.0.0' -and $dlv.FileVersion -ceq '3.0.0.0') 'DL build.ps1 compiles app\VERSION into the exe (ProductVersion 3.0.0, FileVersion 3.0.0.0)' ($dlv.ProductVersion + ' / ' + $dlv.FileVersion)
$b3 = Dl-Kur 'surumsuz' $iyiCs '-'
$o = Dl-Calistir $b3 @('-Language', 'en')
Kontrol ($o.Kod -ne 0 -and $o.Yazi.Contains('app\VERSION is missing or not in the form X.Y.Z') -and -not [IO.File]::Exists([IO.Path]::Combine($DL, 'surumsuz\app\ServerPanel.exe'))) 'DL build.ps1 -Language en: missing app\VERSION stops the build (English)' $o.Yazi
$o = Dl-Calistir $b3 @('-Language', 'tr')
Kontrol ($o.Kod -ne 0 -and $o.Yazi.Contains('app\VERSION eksik ya da X.Y.Z bi')) 'DL build.ps1 -Language tr: missing app\VERSION stops the build (Turkish)' $o.Yazi
foreach ($kv in @('3.0', 'v3.0.0', '3.0.0.0', '3.0.0-beta', '')) {
  $b4 = Dl-Kur 'gecersiz' $iyiCs $kv
  $o = Dl-Calistir $b4 @('-Language', 'en')
  Kontrol ($o.Kod -ne 0 -and $o.Yazi.Contains('app\VERSION is missing or not in the form X.Y.Z')) ('DL build.ps1: invalid app\VERSION "' + $kv + '" stops the build') $o.Yazi
}
$tmpLeft = @([IO.Directory]::GetFiles([IO.Path]::GetTempPath(), 'ServerPanel-version-*.cs'))
Kontrol ($tmpLeft.Count -eq 0) 'DL build.ps1 leaves no temporary version source behind' ($tmpLeft -join ', ')

# ------------------------------------------------------------------ P. the real entry point (separate process; stops in step 1)
$px = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$PK = [IO.Path]::Combine($Calisma, 'P')
[void][IO.Directory]::CreateDirectory($PK)
function Surec([string[]]$a) {
  # SAFETY: every run names a scratch folder (-Folder or its alias -Klasor) so the default C:\mcserver is never used.
  $fi = [Array]::FindIndex($a, [Predicate[string]]{ param($x) $x -eq '-Folder' -or $x -eq '-Klasor' })
  if ($fi -lt 0 -or -not (Scratch-Mi $a[$fi + 1])) { throw ('SAFETY: P run without a scratch -Folder: ' + ($a -join ' ')) }
  $ErrorActionPreference = 'Continue'   # the child's stderr lines (P3) must not stop the harness
  $cikti = & $px -NoProfile -ExecutionPolicy Bypass -File $Betik @a 2>&1 | ForEach-Object { [string]$_ } | Out-String
  return [pscustomobject]@{ Kod = $LASTEXITCODE; Yazi = $cikti }
}
$kosebent = [IO.Path]::Combine($PK, 'MC [x]')
$o = Surec @('-Language', 'en', '-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts', '-Folder', $kosebent)
Kontrol ($o.Kod -eq 1 -and $o.Yazi.Contains('=== Minecraft Server Panel 3.0: setup ===') -and $o.Yazi.Contains('[1/8] Install folder') -and $o.Yazi.Contains('ERROR: The folder path cannot contain square brackets') -and -not $o.Yazi.Contains('[2/8]') -and -not [IO.Directory]::Exists($kosebent)) 'P1 setup.ps1 -Language en: English run, refused in step 1, exit 1, nothing created' $o.Yazi
$o = Surec @('-Language', 'tr', '-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts', '-Folder', $kosebent)
Kontrol ($o.Kod -eq 1 -and $o.Yazi.Contains('Minecraft Server Panel 3.0 (Sunucu Paneli)') -and $o.Yazi.Contains('[1/8] Kurulum klas') -and $o.Yazi.Contains('HATA: Klas') -and -not $o.Yazi.Contains('[2/8]')) 'P2 setup.ps1 -Language tr: Turkish run, refused in step 1' $o.Yazi
$o = Surec @('-Language', 'de', '-Silent', '-Folder', $kosebent)
Kontrol ($o.Kod -ne 0 -and $o.Yazi -match 'Language' -and -not $o.Yazi.Contains('[1/8]')) 'P3 -Language de is rejected before anything runs' $o.Yazi
$script:uiHata = $false
$beklenen = 'tr'; try { if ([string](Microsoft.PowerShell.Utility\Get-UICulture).TwoLetterISOLanguageName -ine 'tr') { $beklenen = 'en' } } catch { $beklenen = 'en' }
$o = Surec @('-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts', '-Folder', $kosebent)
$banner = if ($beklenen -eq 'en') { '=== Minecraft Server Panel 3.0: setup ===' } else { '(Sunucu Paneli): kurulum ===' }
Kontrol ($o.Kod -eq 1 -and $o.Yazi.Contains($banner) -and -not $o.Yazi.Contains('Setup language')) ('P4 -Silent without -Language: no question, Windows display language used (' + $beklenen + ')') $o.Yazi
# Decision 7: the same runs with the 2.x parameter names (the original P1-P4 used exactly these).
$o = Surec @('-Dil', 'en', '-Sessiz', '-SunucuIndirme', '-GuvenlikDuvariAtla', '-KisayolAtla', '-Klasor', $kosebent)
Kontrol ($o.Kod -eq 1 -and $o.Yazi.Contains('=== Minecraft Server Panel 3.0: setup ===') -and $o.Yazi.Contains('[1/8] Install folder') -and $o.Yazi.Contains('ERROR: The folder path cannot contain square brackets') -and -not $o.Yazi.Contains('[2/8]') -and -not $o.Yazi.Contains('Setup language') -and -not [IO.Directory]::Exists($kosebent)) 'P5 aliases -Dil en -Sessiz -SunucuIndirme -GuvenlikDuvariAtla -KisayolAtla -Klasor: same as P1' $o.Yazi
$o = Surec @('-Dil', 'tr', '-Sessiz', '-SunucuIndirme', '-GuvenlikDuvariAtla', '-KisayolAtla', '-Klasor', $kosebent)
Kontrol ($o.Kod -eq 1 -and $o.Yazi.Contains('Minecraft Server Panel 3.0 (Sunucu Paneli)') -and $o.Yazi.Contains('[1/8] Kurulum klas') -and $o.Yazi.Contains('HATA: Klas') -and -not $o.Yazi.Contains('[2/8]')) 'P6 aliases with -Dil tr: same as P2' $o.Yazi
$o = Surec @('-Dil', 'de', '-Sessiz', '-Klasor', $kosebent)
Kontrol ($o.Kod -ne 0 -and $o.Yazi -match 'Dil|Language' -and -not $o.Yazi.Contains('[1/8]')) 'P7 alias -Dil de is rejected by the same ValidateSet before anything runs' $o.Yazi
$o = Surec @('-Sessiz', '-SunucuIndirme', '-GuvenlikDuvariAtla', '-KisayolAtla', '-EulaKabul', '-Klasor', $kosebent)
Kontrol ($o.Kod -eq 1 -and $o.Yazi.Contains($banner) -and -not $o.Yazi.Contains('Setup language') -and -not $o.Yazi.Contains('[2/8]')) ('P8 aliases incl. -EulaKabul, -Sessiz without -Dil: no question, Windows display language (' + $beklenen + ')') $o.Yazi

# ------------------------------------------------------------------ Q. Turkish output identical to the 2.1 (and 2.0) installer
# The old kurulum.ps1 and the new setup.ps1 are dot-sourced in separate child scopes with the same mocks (each mock is
# defined under its 2.x and its v3 name; internal values are given in each version's own vocabulary); the colour + text
# of every Write-Host line, the prompts, the warnings and the return values must be identical in Turkish. The OLD lines
# get exactly these renames before the comparison (and nothing else):
$QRenames = @(
  @('(?<=^H\[Green\]=== )Bedrock Server Panel 2\.1(?= \(Sunucu Paneli\): kurulum ===$)', 'Minecraft Server Panel 3.0'),  # product name and version in the banner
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
$QDegerler = @{ 'D:hazır' = 'D:ready'; 'D:kısmen' = 'D:partial'; 'D:yapılmadı' = 'D:notDone'; 'D:atlandı' = 'D:skipped'; 'D:denetlenemedi' = 'D:unchecked' }
$script:qKullanilan = @{}
function Q-Esle([string]$s) {
  if ($QDegerler.ContainsKey($s)) { $script:qKullanilan[$s] = $true; return $QDegerler[$s] }
  foreach ($p in $QRenames) { if ([regex]::IsMatch($s, $p[0])) { $script:qKullanilan[$p[0]] = $true; $s = [regex]::Replace($s, $p[0], $p[1].Replace('$', '$$')) } }
  return $s
}
$QSenaryo = {
  param([string]$betik, [bool]$yeniMi, [scriptblock]$hazirla, [scriptblock]$calistir)
  . $betik
  $DefaultFolder = $GuvenliVarsayilan; $VarsayilanKlasor = $GuvenliVarsayilan
  $RepoDir = $QDepo; $SourceDir = [IO.Path]::Combine($QDepo, 'app'); $Depo = $QDepo; $Kaynak = [IO.Path]::Combine($QDepo, 'app')
  $script:KurulumDili = 'tr'; $script:SetupLanguage = 'tr'
  $script:MigrationLocalAppData = $TestLad
  function Get-DesktopFolder { $TestMasaustu }
  function Get-StartupFolder { $TestBaslangic }
  function Get-LegacyFirewallPrograms([string]$root) { @() }
  $script:yanitlar.Clear(); $script:istemler.Clear()
  $script:qYeniMi = $yeniMi
  function Read-Host([string]$Prompt) { $script:istemler.Add($Prompt); if ($script:yanitlar.Count -gt 0) { return $script:yanitlar.Dequeue() }; return '' }
  . $hazirla
  $kayit = @(& { try { & $calistir } catch { 'ATILDI:' + $_.Exception.GetType().Name + ':' + $_.Exception.Message } } 6>&1)
  $satir = New-Object System.Collections.Generic.List[string]; $tampon = $null
  foreach ($k in $kayit) {
    if ($k -is [System.Management.Automation.InformationRecord]) {
      $parca = '[' + [string]$k.MessageData.ForegroundColor + ']' + [string]$k.MessageData
      if ($null -ne $tampon) { $tampon += $parca } else { $tampon = 'H' + $parca }
      if (-not $k.MessageData.NoNewLine) { $satir.Add($tampon); $tampon = $null }
    } else {
      if ($null -ne $tampon) { $satir.Add($tampon); $tampon = $null }
      $satir.Add('D:' + [string]$k)
    }
  }
  if ($null -ne $tampon) { $satir.Add($tampon) }
  if ($yeniMi) { $uy = $script:warnings.ToArray() } else { $uy = $script:uyarilar.ToArray() }
  [pscustomobject]@{ Satirlar = $satir.ToArray(); Istemler = @($script:istemler); Uyarilar = $uy }
}
function Q-Karsilastir([string]$ad, [string]$eskiBetik, [string]$eskiAd, [scriptblock]$hazirla, [scriptblock]$calEski, [scriptblock]$calYeni) {
  $eski = @(& $QSenaryo $eskiBetik $false $hazirla $calEski)[-1]
  $yeniO = @(& $QSenaryo $Betik $true $hazirla $calYeni)[-1]
  $es = @($eski.Satirlar | ForEach-Object { Q-Esle $_ }); $ys = @($yeniO.Satirlar)
  $fark = ''
  for ($i = 0; $i -lt [Math]::Max($es.Count, $ys.Count); $i++) { if ($es[$i] -cne $ys[$i]) { $fark = 'line ' + $i + ': OLD ' + $es[$i] + ' || NEW ' + $ys[$i]; break } }
  $ei = @($eski.Istemler | ForEach-Object { Q-Esle $_ }); $eu = @($eski.Uyarilar | ForEach-Object { Q-Esle $_ })
  if (-not $fark -and (($ei -join '|') -cne ($yeniO.Istemler -join '|'))) { $fark = 'prompts: ' + ($ei -join '|') + ' || ' + ($yeniO.Istemler -join '|') }
  if (-not $fark -and (($eu -join '|') -cne ($yeniO.Uyarilar -join '|'))) { $fark = 'warnings: ' + ($eu -join '|') + ' || ' + ($yeniO.Uyarilar -join '|') }
  Kontrol (-not $fark -and $es.Count -gt 0) ('Q ' + $ad + ': Turkish output identical to ' + $eskiAd + ' (' + $es.Count + ' lines)') $fark
}
# Firewall mocks under both names. $script:qGd holds v3 states ('done' | 'equivalent' | 'ERROR'); the 2.x mock maps them.
$gdTaklit = {
  function Get-FirewallState([string]$program, $rules) { $d = $script:qGd[$program]; if ($d -eq 'ERROR') { throw 'okuma hatası (taklit)' }; if (-not $d) { return 'missing' }; return $d }
  function Q-Program([string]$p) { if ($p.EndsWith('\_yonetim\SunucuPaneli.exe')) { return $p.Substring(0, $p.Length - 26) + '\app\ServerPanel.exe' }; if ($p.EndsWith('\bedrock_server.exe') -and -not $p.EndsWith('\bedrock\bedrock_server.exe')) { return $p.Substring(0, $p.Length - 18) + 'bedrock\bedrock_server.exe' }; return $p }
  function GD-Durum([string]$program, $kurallar) { $d = $script:qGd[(Q-Program $program)]; if ($d -eq 'ERROR') { throw 'okuma hatası (taklit)' }; if (-not $d) { return 'eksik' }; return @{ done = 'tamam'; equivalent = 'esdeger' }[$d] }
  function Get-PublicNetworks { @($script:qOrtak) }
  function Ortak-Aglar { @($script:qOrtak) }
  function Invoke-FirewallScript($targets, [int[]]$interfaces, [string[]]$legacyPrograms) {
    if (-not $script:qUac) { return [pscustomobject]@{ Started = $false; Code = $null; Messages = @(); Error = 'iptal (taklit)' } }
    foreach ($h in @($targets)) { $script:qGd[$h.Program] = 'done' }
    if (@($interfaces).Count -gt 0) { $script:qOrtak = @() }
    return [pscustomobject]@{ Started = $true; Code = 0; Messages = @('rules (taklit)', 'ERROR: yarım kaldı (taklit)'); Error = $null }
  }
  function GD-Uygula($hedefler, [int[]]$arayuzler) {
    if (-not $script:qUac) { return [pscustomobject]@{ Basladi = $false; Kod = $null; Mesajlar = @(); Hata = 'iptal (taklit)' } }
    foreach ($h in @($hedefler)) { $script:qGd[(Q-Program $h.Program)] = 'done' }
    if (@($arayuzler).Count -gt 0) { $script:qOrtak = @() }
    return [pscustomobject]@{ Basladi = $true; Kod = 0; Mesajlar = @('kurallar (taklit)', 'HATA: yarım kaldı (taklit)'); Hata = $null }
  }
  $Sessiz = $script:qSessiz; $Silent = $script:qSessiz; $GuvenlikDuvariAtla = $script:qAtla; $SkipFirewall = $script:qAtla
  foreach ($y in @($script:qYanit)) { if ($null -ne $y) { $script:yanitlar.Enqueue($y) } }
}
# Fixtures read by both installers (2.x and v3 layout side by side).
$qGuncel = Kurulum-Klasoru 'q guncel' $true $false 'ikisi'
# The 2.x installer prints the real desktop path (its shortcut step is mocked; only the path is printed), v3 the scratch one.
$GercekMasaustu = [Environment]::GetFolderPath('Desktop')
$qTelefonlu = Kurulum-Klasoru 'q telefonlu' $true $true 'ikisi'
$qSenaryolar = @(
  @{ Ad = 'firewall C1 (update, equivalent rules)'; Hedef = $qGuncel; Gd = @{ (Bds $qGuncel) = 'equivalent' } },
  @{ Ad = 'firewall C2 (fresh install, accepted)'; Hedef = $yeni; Gd = @{} },
  @{ Ad = 'firewall C3 (fresh install, declined)'; Hedef = $yeni; Gd = @{}; Uac = $false },
  @{ Ad = 'firewall C5 (phone access on)'; Hedef = $qTelefonlu; Gd = @{ (Bds $qTelefonlu) = 'equivalent' }; Uac = $false },
  @{ Ad = 'firewall C7 (Public, Enter)'; Hedef = $qGuncel; Gd = @{ (Bds $qGuncel) = 'done' }; Ortak = @($kafe) },
  @{ Ad = 'firewall C8 (Public, e)'; Hedef = $qGuncel; Gd = @{ (Bds $qGuncel) = 'done' }; Ortak = @($kafe); Yanit = @('e') },
  @{ Ad = 'firewall C10 (Public, -Silent)'; Hedef = $qGuncel; Gd = @{ (Bds $qGuncel) = 'done' }; Ortak = @($kafe); Sessiz = $true },
  @{ Ad = 'firewall C11 (fresh, Public, evet, bad answer first)'; Hedef = $yeni; Gd = @{}; Ortak = @($kafe); Yanit = @('belki', 'evet') },
  @{ Ad = 'firewall C12 (skipped)'; Hedef = $qGuncel; Gd = @{}; Atla = $true },
  @{ Ad = 'firewall C13 (read error)'; Hedef = $qGuncel; Gd = @{ (Bds $qGuncel) = 'ERROR' } }
)
$script:qYollar = @((K-Yol 'MC [Sunucu]'), (K-Yol 'MC [Sunucu'), $kurulu, '\\sunucu\pay\x', 'C:\Program Files\x', 'C:\Windows\x', 'C:\', $RepoDir,
                    [IO.Path]::Combine($RepoDir, 'alt'), (Bds $qGuncel), [IO.Path]::Combine($qGuncel, 'ic'), (K-Yol 'yeni normal'), 'Q:\yok\x', '')
# Whole Invoke-Setup mocks (both names).
$qKurulumTaklit = {
  # 3.0 adds a LAN warning after a declined/skipped firewall step (tested in the migration suite, C); not in 2.x output.
  function Write-LanFirewallWarning { }
  function Ortam-Denetle { }
  function Assert-Environment { }
  function Klasor-Belirle { if (-not (Scratch-Mi $script:qKok)) { throw ('SAFETY: ' + $script:qKok) }; return $script:qKok }
  function Select-InstallFolder { if (-not (Scratch-Mi $script:qKok)) { throw ('SAFETY: ' + $script:qKok) }; return $script:qKok }
  function Calisma-Denetle([string]$hedef) { }
  function Assert-NotRunning([string]$target) { }
  function Panel-Durdur([string]$panelExe) { return $false }
  function Stop-Panel([string]$panelExe) { return $false }
  function Uygulama-Listesi { , @('a.ps1', 'b.ps1') }
  function Get-AppFileList { , @('a.ps1', 'b.ps1') }
  function Dosyalari-Kopyala([string]$hedefYonetim, [string[]]$liste) { }
  function Copy-AppFiles([string]$targetManagement, [string[]]$list) { }
  function Kisayollari-Olustur([string]$klasor, [string]$hedef) { if ($script:qKisayolHata) { throw 'kısayol hatası (taklit)' } }
  function New-Shortcuts([string]$Folder, [string]$target) { if ($script:qKisayolHata) { throw 'kısayol hatası (taklit)' } }
  function Yonetici-Mi { return $script:qYonetici }
  function Test-Administrator { return $script:qYonetici }
  function Guvenlik-Duvari-Adimi([string]$hedef) { $script:sunucuKurallariVar = $script:qGdSunucu; return @{ ready = 'hazır'; partial = 'kısmen'; notDone = 'yapılmadı'; skipped = 'atlandı'; unchecked = 'denetlenemedi' }[$script:qGdSonuc] }
  function Invoke-FirewallStep([string]$target) { $script:serverRulesOk = $script:qGdSunucu; return $script:qGdSonuc }
  function Yerel-IPler { , @('192.0.2.10', '198.51.100.7') }
  function Get-LocalIPs { , @('192.0.2.10', '198.51.100.7') }
  function Paneli-Baslat([string]$panelExe, [string]$yonetim, [string]$argumanlar) { Write-Host ('PANEL BASLATILDI ' + $argumanlar) }
  function Start-PanelProcess([string]$panelExe, [string]$management, [string]$arguments) { Write-Host ('PANEL BASLATILDI ' + $arguments) }
  function Surecler([string]$ad, [string]$yol) { @() }
  function Get-ProcessesByPath([string]$name, [string]$path) { @() }
  $Sessiz = $script:qSessiz; $KisayolAtla = $script:qKisayolAtla; $SunucuIndirme = $true
  $Silent = $script:qSessiz; $SkipShortcuts = $script:qKisayolAtla; $SkipServerDownload = $true
  foreach ($y in @($script:qYanit)) { if ($null -ne $y) { $script:yanitlar.Enqueue($y) } }
}
$qKurulumlar = @(
  @{ Ad = 'update, interactive, Enter everywhere'; Tel = $false; Yanit = @(); Gd = 'ready'; GdS = $true },
  @{ Ad = 'update, interactive, h to opening the panel, phone on'; Tel = $true; Yanit = @('', 'h'); Gd = 'ready'; GdS = $true },
  @{ Ad = 'update, elevated'; Tel = $false; Yonetici = $true; Gd = 'ready'; GdS = $true },
  @{ Ad = 'update, elevated, phone on, -Silent'; Tel = $true; Yonetici = $true; Sessiz = $true; Gd = 'ready'; GdS = $true },
  @{ Ad = 'update, -Silent, firewall partial without server rules'; Tel = $false; Sessiz = $true; Gd = 'partial'; GdS = $false },
  @{ Ad = 'update, -Silent, shortcut error'; Tel = $false; Sessiz = $true; KisayolHata = $true; Gd = 'unchecked'; GdS = $false },
  @{ Ad = 'update, -SkipShortcuts, elevated'; Tel = $false; Yonetici = $true; KisayolAtla = $true; Gd = 'skipped'; GdS = $false },
  @{ Ad = 'update, declined at "Devam edilsin mi?"'; Tel = $false; Yanit = @('h'); Gd = 'ready'; GdS = $true })

$qNo = 0
foreach ($ref in @(@{ Betik = $V21Betik; Ad = '2.1'; On = 'Q'; Suzgec = $null }, @{ Betik = $OrijinalBetik; Ad = '2.0'; On = 'Q0'; Suzgec = '^H\[[^\]]*\](=== |  Panel dili|  Güç planı: )' })) {
  $rb = $ref.Betik; $ra = $ref.Ad; $on = $ref.On
  foreach ($q in $qSenaryolar) {
    $script:qHedef = $q.Hedef; $script:qGdIlk = $q.Gd; $script:qOrtakIlk = $(if ($q.Ortak) { @($q.Ortak) } else { @() }); $script:qUacIlk = ($q.Uac -ne $false)
    $script:qSessiz = [bool]$q.Sessiz; $script:qAtla = [bool]$q.Atla; $script:qYanit = @($q.Yanit)
    $hz = { $script:qGd = $script:qGdIlk.Clone(); $script:qOrtak = @($script:qOrtakIlk); $script:qUac = $script:qUacIlk; . $gdTaklit }
    Q-Karsilastir ($on + ' ' + $q.Ad) $rb $ra $hz { Guvenlik-Duvari-Adimi $script:qHedef; 'KURALLAR:' + $script:sunucuKurallariVar } { Invoke-FirewallStep $script:qHedef; 'KURALLAR:' + $script:serverRulesOk }
  }
  Q-Karsilastir ($on + ' Get-InstallFolderProblem on 14 paths') $rb $ra { } { foreach ($y in $script:qYollar) { 'YOL ' + $y + ' => ' + [string](Klasor-Denetle $y) } } { foreach ($y in $script:qYollar) { 'YOL ' + $y + ' => ' + [string](Get-InstallFolderProblem $y) } }
  Q-Karsilastir ($on + ' Get-ServerNameProblem') $rb $ra { } { foreach ($a in @('', 'a;b', ('x' * 51), "a`tb", 'İyi Ad')) { [string](Sunucu-Adi-Hatasi $a) } } { foreach ($a in @('', 'a;b', ('x' * 51), "a`tb", 'İyi Ad')) { [string](Get-ServerNameProblem $a) } }
  Q-Karsilastir ($on + ' Read-YesNo prompts and hint') $rb $ra { foreach ($y in @('belki', 'H', '', 'evet')) { $script:yanitlar.Enqueue($y) } } { Sor-EH 'Soru 1?' $true; Sor-EH 'Soru 2?' $false; Sor-EH 'Soru 3?' $true } { Read-YesNo 'Soru 1?' $true; Read-YesNo 'Soru 2?' $false; Read-YesNo 'Soru 3?' $true }
  Q-Karsilastir ($on + ' Confirm-Eula declined') $rb $ra { foreach ($y in @('x', 'hayır')) { $script:yanitlar.Enqueue($y) } } { Eula-Onayla } { Confirm-Eula }
  Q-Karsilastir ($on + ' Confirm-Eula -Silent') $rb $ra { $Sessiz = $true; $Silent = $true } { Eula-Onayla } { Confirm-Eula }
  Q-Karsilastir ($on + ' Confirm-Eula -AcceptEula') $rb $ra { $EulaKabul = $true; $AcceptEula = $true } { Eula-Onayla } { Confirm-Eula }
  Q-Karsilastir ($on + ' Read-ServerName') $rb $ra { foreach ($y in @('a;b', '  Benim   Sunucum ')) { $script:yanitlar.Enqueue($y) } } { Sunucu-Adi-Sor } { Read-ServerName }
  Q-Karsilastir ($on + ' Read-ServerName -Silent') $rb $ra { $Sessiz = $true; $Silent = $true } { Sunucu-Adi-Sor } { Read-ServerName }
  Q-Karsilastir ($on + ' Write-SetupWarning / Write-Step / Write-SummaryLine') $rb $ra { } { Uyari 'deneme'; Adim 3 'Başlık'; Ozet-Satiri 'Klasör' 'C:\x' 'Yellow'; Soluk 's'; Tamam 't'; Bilgi 'b' } { Write-SetupWarning 'deneme'; Write-Step 3 'Başlık'; Write-SummaryLine 'Klasör' 'C:\x' 'Yellow'; Write-Muted 's'; Write-Ok 't'; Write-Info 'b' }

  # Whole installer. Against 2.0 the lines added in 2.1 (banner, panel-settings lines, "Panel dili" summary line) are
  # filtered out (as in the original harness); against 2.1 nothing is filtered.
  foreach ($q in $qKurulumlar) {
    $qNo++
    $eskiH = Sahte-Kurulum ('Q' + $qNo + ' eski') $q.Tel 'eski' $V21Ortak
    $yeniH = Sahte-Kurulum ('Q' + $qNo + ' yeni') $q.Tel
    $script:qSessiz = [bool]$q.Sessiz; $script:qKisayolAtla = [bool]$q.KisayolAtla; $script:qYonetici = [bool]$q.Yonetici; $script:qKisayolHata = [bool]$q.KisayolHata
    $script:qGdSonuc = $q.Gd; $script:qGdSunucu = $q.GdS; $script:qYanit = @($q.Yanit)
    # Each installer gets its own fake install (2.x layout / v3 layout); the folder name is the same length.
    $script:qKok = $eskiH.Kok
    $eski = @(& $QSenaryo $rb $false $qKurulumTaklit { Kurulum-Yap })[-1]
    $script:qKok = $yeniH.Kok
    $yeniO = @(& $QSenaryo $Betik $true $qKurulumTaklit { Invoke-Setup })[-1]
    $es = @($eski.Satirlar | Where-Object { -not $ref.Suzgec -or $_ -notmatch $ref.Suzgec } | ForEach-Object { Q-Esle ($_.Replace($eskiH.Kok, '<KOK>').Replace($GercekMasaustu, '<MASAUSTU>')) })
    $ys = @($yeniO.Satirlar | Where-Object { -not $ref.Suzgec -or $_ -notmatch $ref.Suzgec } | ForEach-Object { $_.Replace($yeniH.Kok, '<KOK>').Replace($TestMasaustu, '<MASAUSTU>') })
    $fark = ''
    for ($i = 0; $i -lt [Math]::Max($es.Count, $ys.Count); $i++) { if ($es[$i] -cne $ys[$i]) { $fark = 'line ' + $i + ': OLD ' + $es[$i] + ' || NEW ' + $ys[$i]; break } }
    if (-not $fark -and ((@($eski.Istemler | ForEach-Object { Q-Esle $_ }) -join '|') -cne ($yeniO.Istemler -join '|'))) { $fark = 'prompts differ' }
    if (-not $fark -and ((@($eski.Uyarilar | ForEach-Object { Q-Esle ($_.Replace($eskiH.Kok, '<KOK>')) }) -join '|') -cne (@($yeniO.Uyarilar | ForEach-Object { $_.Replace($yeniH.Kok, '<KOK>') }) -join '|'))) { $fark = 'warnings differ' }
    Kontrol (-not $fark -and $es.Count -gt 5) ($on + ' Invoke-Setup ' + $q.Ad + ': identical to ' + $ra + $(if ($ref.Suzgec) { ' apart from banner/settings lines' } else { '' }) + ' (' + $es.Count + ' lines)') $fark
    if ($ref.Suzgec) {
      $yeniSatirlar = @($yeniO.Satirlar | Where-Object { $_ -match $ref.Suzgec })
      $beklenenEk = 4
      if ($q.Ad -like '*declined*') { $beklenenEk = 1 }
      Kontrol ($yeniSatirlar.Count -eq $beklenenEk -and $yeniSatirlar[0] -match 'Minecraft Server Panel 3\.0 \(Sunucu Paneli\): kurulum') ($on + ' Invoke-Setup ' + $q.Ad + ': only the expected new lines vs 2.0 (' + $beklenenEk + ')') ($yeniSatirlar -join ' || ')
    }
    Probe-Bitsin $eskiH; Probe-Bitsin $yeniH
  }
}
Write-Host ('INFO  Q renames actually applied to old lines: ' + ((@($script:qKullanilan.Keys) | Sort-Object) -join ' ; '))

# ------------------------------------------------------------------ R. READMEs and Setup.cmd (contract G, H, F)
$en = [IO.File]::ReadAllText($BeniEn, [Text.Encoding]::UTF8)
$tr = [IO.File]::ReadAllText($Beni, [Text.Encoding]::UTF8)
Kontrol ($en.StartsWith("# Minecraft Server Panel`r`n`r`n**English** | [Türkçe](README.tr.md)`r`n")) 'R README.md is English, titled Minecraft Server Panel, links to README.tr.md at the top'
Kontrol ($tr.StartsWith("# Minecraft Server Panel (Sunucu Paneli)`r`n`r`n[English](README.md) | **Türkçe**`r`n")) 'R README.tr.md is Turkish and links to README.md at the top'
$appVeriAdi = [regex]::Match([IO.File]::ReadAllText($Ortak, [Text.Encoding]::UTF8), "Combine\(\`$LocalAppData, '([^']+)', 'playit'\)").Groups[1].Value
foreach ($p in @(@{ N = 'README.md'; T = $en; U = 'https://github.com/<user-name>/minecraft-server-panel'; G = 'High Performance'; L = 'Language (Dil)'; S = 'Start Server' },
                 @{ N = 'README.tr.md'; T = $tr; U = 'https://github.com/<kullanıcı-adı>/minecraft-server-panel'; G = 'Yüksek Performans'; L = 'Dil'; S = 'Sunucuyu Başlat' })) {
  Kontrol ($p.T.Contains($p.U) -and $p.T.Contains($p.U + '.git')) ('R ' + $p.N + ': download/clone with a placeholder user name')
  Kontrol ($p.T.Contains('`-Language') -and $p.T.Contains('`-Dil`') -and $p.T.Contains($p.G) -and $p.T.Contains('**' + $p.L + ':**') -and $p.T.Contains('GucPlaniDegistir') -eq $false -and $p.T.Contains('ChangePowerPlan') -eq $false) ('R ' + $p.N + ': describes the language choice, -Language (and the 2.x name -Dil) and the power-plan option, no internal key')
  Kontrol ($p.T.Contains('**Server Panel**') -and $p.T.Contains('**Sunucu Paneli**') -and $p.T.Contains($p.S)) ('R ' + $p.N + ': names the shortcuts of both languages')
  Kontrol ($p.T -notmatch ('(?i)' + $(if ([Environment]::UserName.Length -ge 3) { [regex]::Escape([Environment]::UserName) + '|' }) + 'yusuf|C:\\Users\\|@gmail|github\.com/(?!<)')) ('R ' + $p.N + ': no personal data, no real GitHub user')
  $rb = [IO.File]::ReadAllBytes([IO.Path]::Combine([IO.Path]::GetDirectoryName($Beni), $p.N))
  Kontrol (-not ($rb[0] -eq 0xEF -and $rb[1] -eq 0xBB) -and -not [regex]::IsMatch($p.T, '[^\r]\n')) ('R ' + $p.N + ': no BOM, CRLF')
  Kontrol ($p.T.Contains("Remove-NetFirewallRule -Group '" + $FirewallGroup + "'") -and $FirewallGroup -ceq 'Minecraft Server Panel' -and $appVeriAdi -ceq 'MinecraftServerPanel' -and $p.T.Contains('%LOCALAPPDATA%\' + $appVeriAdi)) ('R ' + $p.N + ': internal names (firewall group, data folder) match the code (Minecraft Server Panel, MinecraftServerPanel)')
  Kontrol ($p.T -notmatch 'Kurulum\.cmd|kurulum\.ps1|_yonetim|SunucuPaneli\.exe|guncelle\.ps1|yonetim-ayarlari|MCSunucuPaneli|Minecraft Sunucu Paneli') ('R ' + $p.N + ': no 2.x file / folder / group names left') (@([regex]::Matches($p.T, 'Kurulum\.cmd|kurulum\.ps1|_yonetim|SunucuPaneli\.exe|guncelle\.ps1|yonetim-ayarlari|MCSunucuPaneli|Minecraft Sunucu Paneli') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ', ')
}
Kontrol (($en -replace '\s+', ' ').Contains('the power plan option stays **on**') -and ($tr -replace '\s+', ' ').Contains('güç planı ayarı **açık** kalır')) 'R both READMEs: updating a pre-2.1 install keeps the power-plan option on'
Kontrol ($en.Replace('Sunucuyu Başlat', '').Replace('Türkçe', '') -cnotmatch '[çğıöşüÇĞİÖŞÜ]') 'R README.md: the only Turkish words are names (Türkçe, Sunucuyu Başlat)' (@([regex]::Matches($en, '\S*[çğıöşüÇĞİÖŞÜ]\S*') | ForEach-Object { $_.Value } | Sort-Object -Unique) -join ' ')
# Review round 4: README.md uses the English panel's own labels (read from panel.js's en dictionary; keys renamed in v3).
$pjs = [IO.File]::ReadAllText([IO.Path]::Combine($Calisma0, 'app\panel\panel.js'), [Text.Encoding]::UTF8)
$etiketler = @(@{ K = 'internet.title'; V = 'Online play (playit.gg)' }, @{ K = 'internet.key'; V = 'Online play' }, @{ K = 'internet.unlink'; V = 'Unlink' },
               @{ K = 'internet.linkAccount'; V = 'Link a playit.gg account' }, @{ K = 'internet.link'; V = 'Link' }, @{ K = 'allowlist.title'; V = 'Allowlist' },
               @{ K = 'internet.agentDownloadTitle'; V = 'Download the playit agent' }, @{ K = 'phone.title'; V = 'Phone access' }, @{ K = 'common.retry'; V = 'Try again' })
$eksikUi = @($etiketler | Where-Object { -not $pjs.Contains("'" + $_.K + "': '" + $_.V + "'") } | ForEach-Object { $_.K })
$eksikRd = @($etiketler | Where-Object { -not $en.Contains('**' + $_.V + '**') } | ForEach-Object { $_.V })
Kontrol ($eksikUi.Count -eq 0 -and $eksikRd.Count -eq 0) 'R README.md: card, switch and button names are the English UI labels (Online play, Unlink, Link a playit.gg account, Allowlist, ...)' (('not in panel.js: ' + ($eksikUi -join ', ')) + ' | not in README.md: ' + ($eksikRd -join ', '))
$eskiAd = @('Join over the internet', 'Remove connection', 'Link your playit.gg account', 'allowed players', 'playit tool') | Where-Object { $en.Contains($_) }
Kontrol (@($eskiAd).Count -eq 0) 'R README.md: none of the old labels that the English UI does not show' (@($eskiAd) -join ', ')
Kontrol (($en -replace '\s+', ' ').Contains("recreated with names in the panel's language") -and ($tr -replace '\s+', ' ').Contains('panelin dilindeki adlarla yeniden oluşturulur')) 'R both READMEs: update recreates the shortcuts with names in the panel language'
$cmdBayt = [IO.File]::ReadAllBytes($CmdYolu)
$cmdMetin = [Text.Encoding]::ASCII.GetString($cmdBayt)
Kontrol (@($cmdBayt | Where-Object { $_ -gt 127 }).Count -eq 0 -and -not [regex]::IsMatch($cmdMetin, '[^\r]\n') -and $cmdMetin.Contains('Kurulum tamamlanamadi, hata kodu: %EXIT_CODE%') -and $cmdMetin.Contains('Setup did not complete, error code: %EXIT_CODE%') -and $cmdMetin.Contains('First right-click the ZIP file') -and $cmdMetin.Contains('-File "%~dp0setup.ps1" %*')) 'R Setup.cmd: ASCII only, CRLF, messages in both languages, same launch line (setup.ps1)'
$kod = [IO.File]::ReadAllText($Betik, [Text.Encoding]::UTF8)
Kontrol ($kod.Contains("[ValidateSet('tr', 'en')]") -and $kod.Contains("[Alias('Dil')]") -and $kod.Contains('$ProductName          = ''Minecraft Server Panel''') -and $kod.Contains('$Version              = ''''') -and $kod.Contains('[IO.Path]::Combine($SourceDir, ''VERSION'')') -and $Version -ceq '3.0') 'R setup.ps1: -Language tr|en parameter (alias -Dil), product name and version 3.0 (X.Y of app\VERSION)'
$tumKod = [IO.File]::ReadAllText($Ortak, [Text.Encoding]::UTF8)
$pa = [regex]::Match($tumKod, '\$PlayitProgramName\s*=\s*''([^'']*)''').Groups[1].Value
Kontrol ($pa -eq 'Minecraft Server Panel 3.0' -and $pa.Length -le 30 -and $pa -notmatch '[^\x20-\x7E]') 'R common.ps1 (other group) $PlayitProgramName is "Minecraft Server Panel 3.0" (ASCII, <= 30)' $pa

# ------------------------------------------------------------------ cleanup: every probe started here has exited
Set-Location -LiteralPath $S
$bitis = (Get-Date).AddSeconds(20)
do {
  $kalanlar = @(Get-Process -Name ServerPanel, SunucuPaneli -ErrorAction SilentlyContinue | Where-Object { $yol = $null; try { $yol = $_.Path } catch { }; $yol -and $yol.StartsWith($S, [StringComparison]::OrdinalIgnoreCase) })
  if ($kalanlar.Count -eq 0) { break }
  Start-Sleep -Milliseconds 300
} while ((Get-Date) -lt $bitis)
Kontrol ($kalanlar.Count -eq 0) 'Z no probe process from this scratch folder is still running' ($kalanlar.Count.ToString())
Write-Host ''
Write-Host ('RESULT: ' + $script:gecen + ' passed, ' + $script:kalan + ' failed')

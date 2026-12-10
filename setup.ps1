# Minecraft Server Panel 3.0 - setup and update.
#
# Run it by double-clicking Setup.cmd; it does not need to run as administrator.
#   0. Asks for the setup language (Türkçe / English); the panel is installed in that language too.
#   1. Asks for the install folder (recommended: C:\mcserver).
#   2. If the folder already has an installation, it performs an "update": only the app files are replaced;
#      worlds, backups, settings, logs and status files are left untouched. A 2.x installation is first moved to the 3.0
#      layout (app\, bedrock\) once, after confirmation (app\migrate.ps1; resumable and undoable).
#   3. Copies the app files (app) to the install folder (byte for byte, encoding unchanged) and writes the panel's
#      language and power plan settings (on a new install; on an update only the missing ones) and, on a new install
#      only, the automatic shutdown time (2 hours; existing installations keep theirs).
#   4. If the Minecraft server (Bedrock Dedicated Server) is missing, downloads it from minecraft.net into bedrock\ after the license is accepted.
#   5. Builds the panel (ServerPanel.exe) with the .NET Framework compiler that ships with Windows.
#   6. Checks the firewall rules; adds them with a single administrator prompt if needed.
#   7. Creates the desktop shortcuts (replacing this installation's old shortcuts in either language).
#   8. Shows a summary and opens the panel if you want (not when setup runs as administrator).
#
# Options (all optional; the 2.x names -Dil, -Klasor, -Sessiz, -EulaKabul, -SunucuIndirme, -GuvenlikDuvariAtla and
# -KisayolAtla still work as aliases for one release):
#   -Language tr|en       Language of setup and the panel; asked first if not given (with -Silent the Windows language is used).
#   -Folder <path>        Skips the folder picker.
#   -Silent               Asks no questions and uses the defaults (-AcceptEula is also needed if the server is downloaded).
#   -AcceptEula           States that you accept the Minecraft license (EULA) and the Microsoft Privacy Statement.
#   -SkipServerDownload   Does not download the Minecraft server (for testing or an offline setup).
#   -SkipFirewall         Skips the firewall step.
#   -SkipShortcuts        Does not create desktop shortcuts.
# Example:  Setup.cmd -Folder D:\Games\mcserver -Language en
[CmdletBinding()]
param(
  [Alias('Dil')]
  [ValidateSet('tr', 'en')]
  [string]$Language,
  [Alias('Klasor')]
  [string]$Folder,
  [Alias('Sessiz')]
  [switch]$Silent,
  [Alias('EulaKabul')]
  [switch]$AcceptEula,
  [Alias('SunucuIndirme')]
  [switch]$SkipServerDownload,
  [Alias('GuvenlikDuvariAtla')]
  [switch]$SkipFirewall,
  [Alias('KisayolAtla')]
  [switch]$SkipShortcuts
)

# If this file was not read as UTF-8 (with BOM) the Turkish texts are garbled; stop right away with an ASCII message.
if ('ğ'.Length -ne 1) {
  Write-Host 'HATA: setup.ps1 bozuk okundu (UTF-8 BOM eksik). Dosyayi yeniden indirin.' -ForegroundColor Red
  Write-Host 'ERROR: setup.ps1 was read incorrectly (UTF-8 BOM missing). Download the file again.' -ForegroundColor Red
  exit 1
}

# ---------------------------------------------------------------- Constants

$ProductName          = 'Minecraft Server Panel'
$LayoutVersion        = '3.0'   # the version that introduced the app\ + bedrock\ folder layout (2.x migration texts)
$DefaultFolder        = 'C:\mcserver'
$DefaultServerName    = 'Minecraft Sunucusu'
$DefaultServerNameEn  = 'Minecraft Server'
$FirewallGroup        = 'Minecraft Server Panel'               # firewall rule group (fixed; the panel uses the same name)
# Test isolation (MSP_TEST_MUTEX_SUFFIX, set only by tests\run-tests.ps1): a value of 1-16 characters [A-Za-z0-9-] is appended as
# '.<value>' to every mutex name so that a test run never sees the locks of a real install; any other value is ignored. Same rule
# as app\common.ps1, app\migrate.ps1 and app\src\MutexNames.cs.
function Get-MutexNameSuffix([string]$Value = $env:MSP_TEST_MUTEX_SUFFIX) {
  if ($Value -cmatch '^[A-Za-z0-9-]{1,16}\z') { return '.' + $Value }
  return ''
}
$MutexNameSuffix      = Get-MutexNameSuffix
$HostMutexName        = 'Local\MinecraftServerPanel.Host' + $MutexNameSuffix      # held while server-host.ps1 runs
$UpdateMutexName      = 'Local\MinecraftServerPanel.Update' + $MutexNameSuffix    # held while update.ps1 runs
$AutoUpdateMutexName  = 'Local\MinecraftServerPanel.AutoUpdate' + $MutexNameSuffix   # held while auto-update.ps1 checks, updates and starts the server
$MaintenanceMutexName = 'Local\MinecraftServerPanel.Restore' + $MutexNameSuffix   # held while restore.ps1 runs
$AppUpdateMutexName   = 'Local\MinecraftServerPanel.AppUpdate' + $MutexNameSuffix   # held while app\app-update.ps1 runs this setup (see Test-StartedByAppUpdate)
# 2.x mutex names: still checked so that setup never updates over a running 2.x server, update or restore.
$LegacyMutexNames     = @(@('Local\MCBedrockSunucuHost', 'Local\MCBedrockSunucuGuncelleme', 'Local\MCBedrockSunucuBakim') | ForEach-Object { $_ + $MutexNameSuffix })
$PanelUrl             = 'http://127.0.0.1:19150'
$EulaUrl              = 'https://www.minecraft.net/eula'
$PrivacyUrl           = 'https://go.microsoft.com/fwlink/?LinkId=521839'
$MinFreeSpace         = 2GB
$LongPathLimit        = 80     # keep server file paths well below the 260-character limit
$NewInstallAutoShutdown = 120  # minutes; written for new installs only (a missing key means 60, the default before 3.x)
$RepoDir              = $PSScriptRoot
$SourceDir            = [IO.Path]::Combine($RepoDir, 'app')
# Version shown in the setup banner: X.Y of app\VERSION (X.Y.Z, the app's single version source); empty if the file is missing
# or invalid (Assert-Environment then stops setup: app\VERSION is a required file).
$Version              = ''
try {
  $versionMatch = [regex]::Match(([IO.File]::ReadAllText([IO.Path]::Combine($SourceDir, 'VERSION'))).Trim(), '^([0-9]{1,5}\.[0-9]{1,5})\.[0-9]{1,5}$')
  if ($versionMatch.Success) { $Version = $versionMatch.Groups[1].Value }
} catch { }
$PsExe                = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$Csc                  = [IO.Path]::Combine($env:WINDIR, 'Microsoft.NET\Framework64\v4.0.30319\csc.exe')
$RequiredFiles        = @('common.ps1', 'server-host.ps1', 'start.ps1', 'stop.ps1', 'update.ps1', 'auto-update.ps1', 'restore.ps1', 'internet.ps1', 'migrate.ps1', 'uninstall.ps1', 'java.ps1', 'java-update.ps1', 'app-update.ps1', 'live-backup.ps1',
                          'panel\index.html', 'panel\panel.js', 'panel\theme.js', 'panel\panel.css', 'panel\world3d.js', 'panel\world3d-mesh.js', 'panel\world3d-worker.js', 'panel\manifest.webmanifest',
                          'src\Minimap.cs', 'src\JavaMap.cs', 'src\World3D.cs', 'src\BackupFolders.cs', 'src\Cloud.cs', 'src\CloudGoogle.cs', 'src\CloudMicrosoft.cs', 'src\Diagnostics.cs', 'src\MutexNames.cs', 'src\Stats.cs', 'src\ServerPanel.cs', 'src\build.ps1', 'VERSION')

# Inbound rules wanted for bedrock_server.exe (all in the $FirewallGroup group). The rule names are fixed English names,
# the same in both languages.
# ProfileMask is the Profile value of Get-NetFirewallRule: Domain = 1, Private = 2, Public = 4.
$ServerRules = @(
  @{ Name = 'Bedrock Server - local network (UDP 19132, 19133, 7551)'; Action = 'Allow'; Protocol = 'UDP'
     Ports = @('19132', '19133', '7551'); Profile = 'Private'; ProfileMask = 2; Remote = 'LocalSubnet' },
  @{ Name = 'Bedrock Server - local network (TCP 19132)'; Action = 'Allow'; Protocol = 'TCP'
     Ports = @('19132'); Profile = 'Private'; ProfileMask = 2; Remote = 'LocalSubnet' },
  @{ Name = 'Bedrock Server - blocked on public and domain networks'; Action = 'Block'; Protocol = 'Any'
     Ports = @('Any'); Profile = 'Domain,Public'; ProfileMask = 5; Remote = 'Any' }
)

# For ServerPanel.exe (the panel's "Phone access" feature). While the feature is off the panel listens only on 127.0.0.1,
# so the rules have no effect then. Names and format match the rules the panel creates itself (ServerPanel.cs).
$PanelRules = @(
  @{ Name = 'Server Panel (phone access, TCP 19150)'; Action = 'Allow'; Protocol = 'TCP'
     Ports = @('19150'); Profile = 'Private'; ProfileMask = 2; Remote = 'LocalSubnet' },
  @{ Name = 'Server Panel (blocked on public networks)'; Action = 'Block'; Protocol = 'Any'
     Ports = @('Any'); Profile = 'Domain,Public'; ProfileMask = 5; Remote = 'Any' }
)

# For java\runtime\bin\java.exe (the optional Java Edition server, installed from the panel). Only set up when it is installed;
# names and format match the rules the panel creates itself (ServerPanel.cs JavaRuleCreateScript).
$JavaRules = @(
  @{ Name = 'Java Server - local network (TCP 25565)'; Action = 'Allow'; Protocol = 'TCP'
     Ports = @('25565'); Profile = 'Private'; ProfileMask = 2; Remote = 'LocalSubnet' },
  @{ Name = 'Java Server - blocked on public and domain networks'; Action = 'Block'; Protocol = 'Any'
     Ports = @('Any'); Profile = 'Domain,Public'; ProfileMask = 5; Remote = 'Any' }
)

# Also for java.exe: Bedrock players through Geyser (the panel's "Bedrock players" option). Geyser listens on 19132 over UDP (RakNet,
# NetherNet) and TCP (NetherNet signalling). Set up together with $JavaRules (one prompt); the Java block rule above already covers
# public and domain networks. Names and format match the panel (ServerPanel.cs JavaFirewallScript).
$GeyserRules = @(
  @{ Name = 'Java Server - Bedrock players via Geyser (UDP 19132)'; Action = 'Allow'; Protocol = 'UDP'
     Ports = @('19132'); Profile = 'Private'; ProfileMask = 2; Remote = 'LocalSubnet' },
  @{ Name = 'Java Server - Bedrock players via Geyser (TCP 19132)'; Action = 'Allow'; Protocol = 'TCP'
     Ports = @('19132'); Profile = 'Private'; ProfileMask = 2; Remote = 'LocalSubnet' }
)

$script:warnings = New-Object System.Collections.Generic.List[string]
$script:serverRulesOk = $false   # set by Invoke-FirewallStep
$script:panelLanguage = $null             # set by Invoke-SettingsStep: the panel language ('tr' / 'en'); $null if unknown

# ---------------------------------------------------------------- Language

# Setup language: 'tr' or 'en' (chosen by Select-SetupLanguage; stays 'tr' when the file is dot-sourced for tests).
$script:SetupLanguage = 'tr'
$script:LanguageChosen = $false   # the language was given with -Language or answered at the prompt (not the silent-setup default)

# Returns the Turkish or the English text, depending on the setup language.
function Get-SetupText([string]$tr, [string]$en) {
  if ($script:SetupLanguage -ceq 'en') { return $en }
  return $tr
}

# 'tr' if the Windows display language is Turkish, otherwise 'en'.
function Get-DefaultLanguage {
  $k = ''
  try { $k = [string](Get-UICulture).TwoLetterISOLanguageName } catch { }
  if ($k -ieq 'tr') { return 'tr' }
  return 'en'
}

function Get-LanguageName([string]$d) {
  if ($d -ceq 'en') { return 'English' }
  return 'Türkçe'
}

# Uses -Language if given. Otherwise asks first (in both languages); the suggested answer is the Windows language.
# With -Silent the Windows language is used without asking.
function Select-SetupLanguage {
  if ($Language) { $script:SetupLanguage = $Language.ToLowerInvariant(); $script:LanguageChosen = $true; return }
  $v = Get-DefaultLanguage
  $script:SetupLanguage = $v
  $script:LanguageChosen = $false
  if ($Silent) { return }
  $vNo = '2'
  if ($v -eq 'tr') { $vNo = '1' }
  Write-Host ''
  Write-Host '  Kurulum dili / Setup language' -ForegroundColor Cyan
  Write-Host '    1 = Türkçe'
  Write-Host '    2 = English'
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  Seçiminiz / Your choice [' + $vNo + ']')
    if ($null -eq $c) { return }
    $c = $c.Trim().Replace([string][char]0x130, 'i').ToLowerInvariant()
    if ($c -eq '') { $script:LanguageChosen = $true; return }
    if (@('1', 'tr', 't', 'türkçe', 'turkce', 'turkish') -contains $c) { $script:SetupLanguage = 'tr'; $script:LanguageChosen = $true; return }
    if (@('2', 'en', 'english', 'ingilizce') -contains $c) { $script:SetupLanguage = 'en'; $script:LanguageChosen = $true; return }
    Write-Host '  1 ya da 2 yazın. / Please type 1 or 2.' -ForegroundColor Yellow
  }
}

# ---------------------------------------------------------------- Console output and questions

function Write-Step([int]$no, [string]$title) {
  Write-Host ''
  Write-Host ('[' + $no + '/8] ' + $title) -ForegroundColor Cyan
}
function Write-Info([string]$m) { Write-Host ('  ' + $m) }
function Write-Muted([string]$m) { Write-Host ('  ' + $m) -ForegroundColor DarkGray }
function Write-Ok([string]$m) { Write-Host ('  ' + $m) -ForegroundColor Green }
function Write-SetupWarning([string]$m) {
  Write-Host ('  ' + (Get-SetupText 'UYARI: ' 'WARNING: ') + $m) -ForegroundColor Yellow
  $script:warnings.Add($m)
}
# Expected errors are thrown as ApplicationException, a user cancellation as OperationCanceledException.
function Stop-WithError([string]$m) { throw (New-Object System.ApplicationException($m)) }
function Stop-Cancelled([string]$m) { throw (New-Object System.OperationCanceledException($m)) }

# Yes/no question. Empty answer = default. With -Silent returns the default without asking. Answers in either language are accepted.
function Read-YesNo([string]$question, [bool]$default) {
  if ($Silent) { return $default }
  $suffix = Get-SetupText '(e/H)' '(y/N)'
  if ($default) { $suffix = Get-SetupText '(E/h)' '(Y/n)' }
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  ' + $question + ' ' + $suffix)
    if ($null -eq $c) { return $default }
    $c = $c.Trim().ToLowerInvariant()
    if ($c -eq '') { return $default }
    if (@('e', 'evet', 'y', 'yes') -contains $c) { return $true }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { return $false }
    Write-Host ('  ' + (Get-SetupText 'Lütfen E (evet) ya da H (hayır) yazın.' 'Please type Y (yes) or N (no).')) -ForegroundColor Yellow
  }
  return $default
}

function Wait-Enter([string]$m) {
  if ($Silent) { return }
  [void](Read-Host ('  ' + $m))
}

# ---------------------------------------------------------------- Path helpers

function Join-PathString([string]$a, [string]$b) { [IO.Path]::Combine($a, $b) }

function Test-SamePath([string]$a, [string]$b) {
  [string]::Equals($a.TrimEnd('\'), $b.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}

# $true if $path is the $parent folder itself or inside it.
function Test-PathUnder([string]$path, [string]$parent) {
  if (-not $path -or -not $parent) { return $false }
  $u = $parent.TrimEnd('\')
  if ([string]::Equals($path.TrimEnd('\'), $u, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  return $path.StartsWith($u + '\', [StringComparison]::OrdinalIgnoreCase)
}

# Turns a path typed by the user into a full path (relative paths are resolved against PowerShell's current folder). $null if invalid.
function Resolve-UserPath([string]$path) {
  $y = $path.Trim().Trim('"').Trim()
  if (-not $y) { return $null }
  try {
    $y = [Environment]::ExpandEnvironmentVariables($y)
    if ($y -match '^[A-Za-z]:$') { $y += '\' }
    if ($y -notmatch '^([A-Za-z]:[\\/]|[\\/][\\/])') { $y = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($y) }
    $y = [IO.Path]::GetFullPath($y)
  } catch { return $null }
  $rootDir = [IO.Path]::GetPathRoot($y)
  if ($y.Length -gt $rootDir.Length) { $y = $y.TrimEnd('\') }
  return $y
}

function Test-DriveRoot([string]$path) { $path.TrimEnd('\').Length -le 2 }

function Test-Installation([string]$k) {
  if (-not $k) { return $false }
  # 3.0: app\common.ps1 or bedrock\bedrock_server.exe; 2.x (moved to the 3.0 layout by app\migrate.ps1): _yonetim\ortak.ps1 or
  # bedrock_server.exe at the root; an interrupted migration: its journal.
  return ([IO.File]::Exists((Join-PathString $k 'app\common.ps1')) -or [IO.File]::Exists((Join-PathString $k 'bedrock\bedrock_server.exe')) -or
          [IO.File]::Exists((Join-PathString $k '_yonetim\ortak.ps1')) -or [IO.File]::Exists((Join-PathString $k 'bedrock_server.exe')) -or
          [IO.File]::Exists((Join-PathString $k 'app\migration\journal.json')))
}

function Test-FolderEmpty([string]$k) {
  if (-not [IO.Directory]::Exists($k)) { return $true }
  try {
    $e = [IO.Directory]::EnumerateFileSystemEntries($k).GetEnumerator()
    try { return (-not $e.MoveNext()) } finally { $e.Dispose() }
  } catch { return $false }
}

# Returns a reason (in the setup language) why the path cannot be the install folder; $null if it can.
function Get-InstallFolderProblem([string]$full) {
  if (-not $full) { return (Get-SetupText 'Klasör yolu geçersiz.' 'The folder path is not valid.') }
  if ($full.StartsWith('\\')) { return (Get-SetupText 'Ağ klasörüne (\\...) kurulum yapılamaz; bu bilgisayardaki bir klasörü seçin.' 'Cannot install to a network folder (\\...); choose a folder on this computer.') }
  # Paths containing [ ]: Windows PowerShell 5.1 treats them as wildcards. With an unmatched [ "powershell -File" (build,
  # shortcuts, server) does not run at all; if [..] matches another folder's name, -File and dot-sourcing run the script there.
  if ($full.IndexOfAny('[]'.ToCharArray()) -ge 0) {
    $m = Get-SetupText ('Klasör yolunda köşeli parantez ([ ya da ]) olamaz: ' + $full + '. Windows PowerShell bu karakterleri joker karakter sayar; ' +
                'böyle bir klasörde sunucu ve panel başlatılamayabilir ya da başka bir klasördeki dosyalar çalıştırılabilir.') `
               ('The folder path cannot contain square brackets ([ or ]): ' + $full + '. Windows PowerShell treats these characters as wildcards; ' +
                'in such a folder the server and the panel may fail to start, or files in another folder may be run.')
    if (Test-Installation $full) {
      return ($m + (Get-SetupText (' Bu kurulumu güncellemek için: sunucuyu kapatın; panelde Telefondan erişim açıksa kapatın; panel penceresini ' +
                           'kapatıp panelin kendiliğinden kapanması için yaklaşık 10 dakika bekleyin (ya da Görev Yöneticisi > Ayrıntılar ' +
                           'sekmesinde ServerPanel.exe''yi sonlandırın); sonra klasörü köşeli parantez içermeyen bir adla yeniden adlandırın ' +
                           've kurulumu o klasörle yeniden çalıştırın.') `
                          (' To update this installation: stop the server; turn off Phone access in the panel if it is on; close the panel ' +
                           'window and wait about 10 minutes for the panel to exit on its own (or end ServerPanel.exe on the Details tab ' +
                           'of Task Manager); then rename the folder to a name without square brackets and run setup again with that folder.')))
    }
    return ($m + (Get-SetupText (' Köşeli parantez içermeyen bir klasör seçin (örn. ' + $DefaultFolder + ').') (' Choose a folder without square brackets (e.g. ' + $DefaultFolder + ').')))
  }
  $rootDir = [IO.Path]::GetPathRoot($full)
  if (-not $rootDir -or $rootDir.Length -lt 3 -or $rootDir[1] -ne ':') { return ((Get-SetupText 'Klasör yolu geçersiz: ' 'The folder path is not valid: ') + $full) }
  $drive = New-Object IO.DriveInfo($rootDir)
  if ($drive.DriveType -eq [IO.DriveType]::NoRootDirectory -or -not $drive.IsReady) { return ((Get-SetupText 'Sürücü bulunamadı ya da hazır değil: ' 'Drive not found or not ready: ') + $rootDir) }
  if ($drive.DriveType -eq [IO.DriveType]::Network) { return (Get-SetupText 'Ağ sürücüsüne kurulum yapılamaz; bu bilgisayardaki bir sürücüyü seçin.' 'Cannot install to a network drive; choose a drive on this computer.') }
  if ($drive.DriveType -eq [IO.DriveType]::CDRom) { return (Get-SetupText 'CD/DVD sürücüsüne kurulum yapılamaz.' 'Cannot install to a CD/DVD drive.') }
  if (Test-DriveRoot $full) {
    return (Get-SetupText ('Sürücünün köküne (' + $rootDir + ') doğrudan kurulum yapılamaz; içinde bir klasör seçin (örn. ' + (Join-PathString $rootDir 'mcserver') + ').') `
                  ('Cannot install directly to the root of a drive (' + $rootDir + '); choose a folder inside it (e.g. ' + (Join-PathString $rootDir 'mcserver') + ').'))
  }
  foreach ($kept in @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:windir)) {
    if ($kept -and (Test-PathUnder $full ([IO.Path]::GetFullPath($kept)))) {
      return (Get-SetupText ('Program Files ve Windows klasörlerine (' + $kept + ') kurulum yapılamaz. Örneğin ' + $DefaultFolder + ' seçin.') `
                    ('Cannot install to the Program Files or Windows folders (' + $kept + '). Choose ' + $DefaultFolder + ', for example.'))
    }
  }
  if (Test-PathUnder $full $RepoDir) {
    return (Get-SetupText ('Kurulum, indirdiğiniz uygulama klasörünün (' + $RepoDir + ') kendisine ya da içine yapılamaz. Başka bir klasör seçin (örn. ' + $DefaultFolder + ').') `
                  ('Cannot install into the downloaded app folder (' + $RepoDir + ') or a folder inside it. Choose another folder (e.g. ' + $DefaultFolder + ').'))
  }
  if ([IO.File]::Exists($full)) { return ((Get-SetupText 'Bu yol bir dosya; bir klasör seçin: ' 'This path is a file; choose a folder: ') + $full) }
  $parent = [IO.Path]::GetDirectoryName($full)
  while ($parent) {
    if (Test-Installation $parent) {
      return (Get-SetupText ('Bu klasör başka bir sunucu kurulumunun (' + $parent + ') içinde. O kurulumun kendi klasörünü ya da başka bir klasör seçin.') `
                    ('This folder is inside another server installation (' + $parent + '). Choose that installation''s own folder or another folder.'))
    }
    $parent = [IO.Path]::GetDirectoryName($parent)
  }
  return $null
}

# ---------------------------------------------------------------- Folder selection

function Show-FolderDialog([string]$start) {
  Add-Type -AssemblyName System.Windows.Forms
  $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
  $owner = New-Object System.Windows.Forms.Form
  try {
    $dialog.Description = Get-SetupText ('Sunucunun kurulacağı klasörü seçin (önerilen: ' + $DefaultFolder + '). Yeni bir klasör için "Yeni Klasör Oluştur"u kullanın.') `
                             ('Choose the folder to install the server in (recommended: ' + $DefaultFolder + '). Use "Make New Folder" for a new folder.')
    $dialog.ShowNewFolderButton = $true
    $dialog.RootFolder = [Environment+SpecialFolder]::MyComputer
    if ($start -and [IO.Directory]::Exists($start)) { $dialog.SelectedPath = $start }
    $owner.TopMost = $true          # keep the dialog from opening behind the console
    $owner.ShowInTaskbar = $false
    if ($dialog.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) { return $dialog.SelectedPath }
    return $null
  } finally {
    $dialog.Dispose()
    $owner.Dispose()
  }
}

function Select-InstallFolder {
  if ($Folder) {
    $full = Resolve-UserPath $Folder
    $reason = Get-InstallFolderProblem $full
    if ($reason) { Stop-WithError $reason }
    if (-not (Test-Installation $full) -and -not (Test-FolderEmpty $full)) {
      Stop-WithError (Get-SetupText ('Klasör boş değil ve içinde bir sunucu kurulumu da yok: ' + $full + '. Boş bir klasör ya da yeni bir klasör adı verin (örn. ' + (Join-PathString $full 'mcserver') + ').') `
                  ('The folder is not empty and contains no server installation: ' + $full + '. Give an empty folder or a new folder name (e.g. ' + (Join-PathString $full 'mcserver') + ').'))
    }
    return $full
  }
  if ($Silent) {
    $reason = Get-InstallFolderProblem $DefaultFolder
    if ($reason) { Stop-WithError $reason }
    if (-not (Test-Installation $DefaultFolder) -and -not (Test-FolderEmpty $DefaultFolder)) {
      Stop-WithError (Get-SetupText ($DefaultFolder + ' boş değil ve içinde bir sunucu kurulumu yok. -Folder ile başka bir klasör verin.') `
                  ($DefaultFolder + ' is not empty and contains no server installation. Give another folder with -Folder.'))
    }
    return $DefaultFolder
  }
  Write-Info (Get-SetupText 'Kurulum klasörünü seçmeniz için bir pencere açılıyor (görmüyorsanız görev çubuğuna bakın).' 'A window is opening for you to choose the install folder (if you do not see it, check the taskbar).')
  Write-Muted (Get-SetupText ('Önerilen: ' + $DefaultFolder + '. Var olan bir kurulumu güncellemek için o kurulumun klasörünü seçin.') `
               ('Recommended: ' + $DefaultFolder + '. To update an existing installation, choose that installation''s folder.'))
  $start = $DefaultFolder
  if (-not [IO.Directory]::Exists($start)) { $start = $env:SystemDrive + '\' }
  for ($attempt = 0; $attempt -lt 10; $attempt++) {
    $choice = $null
    try {
      $choice = Show-FolderDialog $start
      if (-not $choice) { Stop-Cancelled (Get-SetupText 'Klasör seçilmedi; kurulum yapılmadı.' 'No folder was chosen; nothing was installed.') }
    } catch [System.OperationCanceledException] {
      throw
    } catch {
      Write-Muted ((Get-SetupText 'Klasör seçme penceresi açılamadı (' 'Could not open the folder picker (') + $_.Exception.Message + ').')
      $choice = Read-Host ('  ' + (Get-SetupText 'Kurulum klasörü' 'Install folder') + ' [' + $DefaultFolder + ']')
      if (-not $choice) { $choice = $DefaultFolder }
    }
    $full = Resolve-UserPath $choice
    $reason = $null
    if ($full -and -not (Test-DriveRoot $full)) { $reason = Get-InstallFolderProblem $full }   # forbidden folders are rejected right away
    if (-not $reason -and $full -and -not (Test-Installation $full) -and ((Test-DriveRoot $full) -or -not (Test-FolderEmpty $full))) {
      # If a drive root or a non-empty folder (such as Documents) was chosen, do not scatter files there: use a new subfolder.
      $reason0 = Get-SetupText 'Seçilen klasör boş değil' 'The chosen folder is not empty'
      if (Test-DriveRoot $full) { $reason0 = Get-SetupText 'Sürücünün köküne doğrudan kurulmaz' 'Setup does not install directly to the root of a drive' }
      $full = Join-PathString $full 'mcserver'
      Write-Info ($reason0 + (Get-SetupText '; kurulum şu klasöre yapılacak: ' '; installing to this folder instead: ') + $full)
    }
    if (-not $reason) { $reason = Get-InstallFolderProblem $full }
    if (-not $reason -and -not (Test-Installation $full) -and -not (Test-FolderEmpty $full)) {
      $reason = (Get-SetupText 'Klasör boş değil ve içinde bir sunucu kurulumu yok: ' 'The folder is not empty and contains no server installation: ') + $full
    }
    if (-not $reason) { return $full }
    Write-Host ('  ' + $reason) -ForegroundColor Red
    Write-Info (Get-SetupText 'Lütfen başka bir klasör seçin.' 'Please choose another folder.')
    if ($full -and [IO.Directory]::Exists($full)) { $start = $full }
  }
  Stop-WithError (Get-SetupText 'Geçerli bir kurulum klasörü seçilmedi.' 'No valid install folder was chosen.')
}

# ---------------------------------------------------------------- Environment and running processes

function Test-Mutex([string]$name) {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($name, [ref]$m)) { $m.Dispose(); return $true }
    return $false
  } catch [System.UnauthorizedAccessException] { return $true }
}

# Processes named $name whose file is exactly $path.
function Get-ProcessesByPath([string]$name, [string]$path) {
  @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object {
      $p = $null
      try { $p = $_.Path } catch { }
      $p -and (Test-SamePath $p $path)
    })
}

function Test-Administrator {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  try { return (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
  finally { $identity.Dispose() }
}

function Test-Utf8Bom([string]$path) {
  $fs = [IO.File]::OpenRead($path)
  try {
    $b = New-Object byte[] 3
    $n = $fs.Read($b, 0, 3)
    return ($n -eq 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
  } finally { $fs.Dispose() }
}

function Assert-Environment {
  if ([Environment]::OSVersion.Version.Major -lt 10) { Stop-WithError (Get-SetupText 'Bu uygulama Windows 10 ya da Windows 11 gerektirir.' 'This app requires Windows 10 or Windows 11.') }
  if (-not [IO.Directory]::Exists($SourceDir)) {
    Stop-WithError (Get-SetupText ('Uygulama dosyaları bulunamadı: ' + $SourceDir + '. ZIP dosyasını önce "Tümünü ayıkla" ile bir klasöre çıkarın ve Setup.cmd''yi o klasörden çalıştırın.') `
                ('App files not found: ' + $SourceDir + '. First extract the ZIP file to a folder with "Extract All", then run Setup.cmd from that folder.'))
  }
  foreach ($g in $RequiredFiles) {
    if (-not [IO.File]::Exists((Join-PathString $SourceDir $g))) { Stop-WithError (Get-SetupText ('Uygulama dosyası eksik: app\' + $g + '. Depoyu yeniden indirin.') ('App file missing: app\' + $g + '. Download the repository again.')) }
  }
  if (-not [IO.File]::Exists($Csc)) {
    Stop-WithError (Get-SetupText ('.NET Framework 4 derleyicisi bulunamadı (' + $Csc + '). Windows Update ile .NET Framework 4.8''i kurup yeniden deneyin.') `
                ('The .NET Framework 4 compiler was not found (' + $Csc + '). Install .NET Framework 4.8 with Windows Update and try again.'))
  }
  foreach ($f in @(Get-ChildItem -LiteralPath $SourceDir -File -Recurse | Where-Object { $_.Extension -ieq '.ps1' })) {
    if (-not (Test-Utf8Bom $f.FullName)) {
      Write-SetupWarning ($f.Name + (Get-SetupText ' UTF-8 BOM olmadan kaydedilmiş; içindeki Türkçe metinler bozuk görünebilir.' ' was saved without a UTF-8 BOM; its non-English characters may display incorrectly.'))
    }
  }
  if (Test-Administrator) {
    Write-SetupWarning (Get-SetupText 'Kurulum yönetici olarak çalışıyor; buna gerek yok (Setup.cmd''ye normal çift tıklamak yeterli). Kısayollar bu yönetici hesabının masaüstüne oluşturulur ve panel kurulumun sonunda açılmaz.' `
                 'Setup is running as administrator; this is not needed (a normal double-click on Setup.cmd is enough). The shortcuts are created on this administrator account''s desktop and the panel is not opened at the end of setup.')
  }
}

# Was this setup started by the panel update (app\app-update.ps1, "Update now" in the panel)? That script holds the AppUpdate
# lock while it runs setup, and names its own process id in MSP_APP_UPDATER_PID: only a setup whose parent is that process
# may continue while the lock is held (any other setup, for example started by hand meanwhile, is refused).
function Test-StartedByAppUpdate {
  $updater = 0
  if (-not [int]::TryParse([string]$env:MSP_APP_UPDATER_PID, [ref]$updater) -or $updater -le 0) { return $false }
  try { $parent = [int](Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $PID) -ErrorAction Stop).ParentProcessId }
  catch { return $false }
  return ($parent -eq $updater)
}

# Update mode: stops if that installation's server, update or restore is running.
function Assert-NotRunning([string]$target) {
  $exe = Join-PathString $target 'bedrock\bedrock_server.exe'
  if ((Test-Mutex $HostMutexName) -or @(Get-ProcessesByPath 'bedrock_server' $exe).Count -gt 0) {
    Stop-WithError (Get-SetupText ('Minecraft sunucusu şu anda çalışıyor. Önce "' + (Get-ShortcutName 'stop') + '" ile ya da panelden kapatın, sonra kurulumu yeniden çalıştırın.') `
                ('The Minecraft server is running right now. Stop it first with "' + (Get-ShortcutName 'stop') + '" or from the panel, then run setup again.'))
  }
  if ((Test-Mutex $UpdateMutexName) -or (Test-Mutex $AutoUpdateMutexName)) { Stop-WithError (Get-SetupText 'Minecraft sunucusu şu anda güncelleniyor. Güncelleme bitince kurulumu yeniden çalıştırın.' 'The Minecraft server is being updated right now. Run setup again when the update has finished.') }
  if (Test-Mutex $MaintenanceMutexName) { Stop-WithError (Get-SetupText 'Şu anda bir yedek geri yükleniyor. Bitince kurulumu yeniden çalıştırın.' 'A backup is being restored right now. Run setup again when it has finished.') }
  if ((Test-Mutex $AppUpdateMutexName) -and -not (Test-StartedByAppUpdate)) { Stop-WithError (Get-SetupText 'Sunucu Paneli şu anda panelden güncelleniyor. Bitince kurulumu yeniden çalıştırın.' 'The Server Panel is being updated from the panel right now. Run setup again when it has finished.') }
  # A 2.x installation being updated: its scripts still use the old mutex names.
  foreach ($legacy in $LegacyMutexNames) {
    if (Test-Mutex $legacy) {
      Stop-WithError (Get-SetupText 'Minecraft sunucusu ya da bakım işlemi (güncelleme, geri yükleme) şu anda çalışıyor. Bitince ya da kapatınca kurulumu yeniden çalıştırın.' `
                                    'The Minecraft server or a maintenance task (update, restore) is running right now. Run setup again when it has finished or been stopped.')
    }
  }
  # 2.x server at the root, 2.x online play (playit) of this installation (app\migrate.ps1).
  $problems = @(Get-LegacyRunningProblems $target)
  if ($problems.Count -gt 0) { Stop-WithError ($problems -join ' ') }
}

# Closes this installation's open panel (does not affect the server). $true if one was closed.
# $processName: 'ServerPanel' (3.0) or 'SunucuPaneli' (the 2.x panel, closed before the migration).
function Stop-Panel([string]$panelExe, [string]$processName = 'ServerPanel') {
  $on = @(Get-ProcessesByPath $processName $panelExe)
  if ($on.Count -eq 0) { return $false }
  foreach ($p in $on) { try { $p.Kill() } catch { } }
  foreach ($p in $on) { try { [void]$p.WaitForExit(10000) } catch { } }
  if (@(Get-ProcessesByPath $processName $panelExe).Count -gt 0) {
    Stop-WithError (Get-SetupText ('Açık olan Sunucu Paneli kapatılamadı. Paneli kapatıp (gerekirse Görev Yöneticisi''nden "' + $processName + '") kurulumu yeniden çalıştırın.') `
                ('Could not close the open Server Panel. Close the panel (if needed, end "' + $processName + '" in Task Manager) and run setup again.'))
  }
  return $true
}

# ---------------------------------------------------------------- App files

# Files to copy, with paths relative to app: *.ps1, VERSION, panel\*, src\*.cs, src\build.ps1.
# Runtime data (*.json, logs, commands, ServerPanel.exe...) is never copied, even if it is present in the repository.
function Get-AppFileList {
  $list = New-Object System.Collections.Generic.List[string]
  foreach ($f in @(Get-ChildItem -LiteralPath $SourceDir -File)) {
    if ($f.Extension -ieq '.ps1') { $list.Add($f.Name) }
  }
  $list.Add('VERSION')   # the app's version (read by build.ps1 and common.ps1)
  $panel = (Get-Item -LiteralPath (Join-PathString $SourceDir 'panel')).FullName
  foreach ($f in @(Get-ChildItem -LiteralPath $panel -File -Recurse)) {
    if ($f.Extension -ieq '.tmp') { continue }
    $list.Add('panel\' + $f.FullName.Substring($panel.Length + 1))
  }
  foreach ($f in @(Get-ChildItem -LiteralPath (Join-PathString $SourceDir 'src') -File)) {
    if ($f.Extension -ieq '.cs') { $list.Add('src\' + $f.Name) }
  }
  $list.Add('src\build.ps1')
  , $list.ToArray()
}

function Get-FileSha256([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# Files are copied as is (byte for byte); UTF-8 BOM and line endings are kept, then the content is verified.
function Copy-AppFiles([string]$targetManagement, [string[]]$list) {
  foreach ($g in $list) {
    $k = Join-PathString $SourceDir $g
    $h = Join-PathString $targetManagement $g
    $dir = [IO.Path]::GetDirectoryName($h)
    if (-not [IO.Directory]::Exists($dir)) { [void][IO.Directory]::CreateDirectory($dir) }
    if ([IO.File]::Exists($h)) {
      $props = [IO.File]::GetAttributes($h)
      if ($props -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($h, ($props -bxor [IO.FileAttributes]::ReadOnly)) }
    }
    [IO.File]::Copy($k, $h, $true)
    if ((Get-FileSha256 $k) -ne (Get-FileSha256 $h)) { Stop-WithError ((Get-SetupText 'Dosya doğru kopyalanamadı: app\' 'Could not copy the file correctly: app\') + $g) }
  }
  # Uninstall.cmd goes to the install root (next to app\); it runs app\uninstall.ps1.
  $k = Join-PathString $RepoDir 'Uninstall.cmd'
  $h = Join-PathString ([IO.Path]::GetDirectoryName($targetManagement.TrimEnd('\'))) 'Uninstall.cmd'
  if (-not [IO.File]::Exists($k)) { Write-SetupWarning (Get-SetupText ('Uninstall.cmd bulunamadı (' + $k + '); kaldırmak için app\uninstall.ps1 dosyasını PowerShell ile çalıştırın.') ('Uninstall.cmd was not found (' + $k + '); to uninstall, run app\uninstall.ps1 with PowerShell.')); return }
  if ([IO.File]::Exists($h)) {
    $props = [IO.File]::GetAttributes($h)
    if ($props -band [IO.FileAttributes]::ReadOnly) { [IO.File]::SetAttributes($h, ($props -bxor [IO.FileAttributes]::ReadOnly)) }
  }
  [IO.File]::Copy($k, $h, $true)
  if ((Get-FileSha256 $k) -ne (Get-FileSha256 $h)) { Stop-WithError (Get-SetupText 'Dosya doğru kopyalanamadı: Uninstall.cmd' 'Could not copy the file correctly: Uninstall.cmd') }
}

# ---------------------------------------------------------------- Panel settings (language and power plan)

# Keys and values in management-settings.json (hashtable; empty if the file is missing or empty). Throws if the file
# exists but is not a JSON object (nothing is written then, so that its settings are not damaged).
function Read-ManagementSettingsKeys([string]$targetManagement) {
  $h = @{}
  $path = Join-PathString $targetManagement 'management-settings.json'
  if (-not [IO.File]::Exists($path)) { return $h }
  $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
  if ([string]::IsNullOrWhiteSpace($text)) { return $h }
  $j = ConvertFrom-Json -InputObject $text
  if ($j -isnot [Management.Automation.PSCustomObject]) { throw (Get-SetupText 'management-settings.json beklenmeyen biçimde' 'management-settings.json has an unexpected format') }
  foreach ($p in $j.PSObject.Properties) { $h[$p.Name] = $p.Value }
  return $h
}

# Settings that setup writes ($current: keys in the file; $previousSetup: app\common.ps1 existed before copying;
# $migrated: a 2.x installation was moved to the 3.0 layout in this run).
#  New install: Language = setup language, ChangePowerPlan = false (power plan untouched; can be turned on in the panel),
#    AutoShutdownMinutes = $NewInstallAutoShutdown (2 hours).
#  Update: an existing Language is kept; if it is missing (before 2.1, Turkish) the setup language is written only if
#    it was chosen explicitly. If ChangePowerPlan is missing, true is written: older versions always switched the power
#    plan, so that installation keeps working as before.
#  AutoShutdownMinutes is never written on an update or for a migrated 2.x installation (even one without a settings
#    file): a stored value stays as it is, and a missing key keeps meaning 60 minutes (the old default, see
#    Get-ManagementSettings), so the behaviour of an existing installation does not change silently.
function Get-SettingsToWrite([hashtable]$current, [bool]$previousSetup, [bool]$migrated = $false) {
  $write = [ordered]@{}
  if (-not $previousSetup) {
    $write['Language'] = $script:SetupLanguage
    $write['ChangePowerPlan'] = $false
    if (-not $migrated) { $write['AutoShutdownMinutes'] = $NewInstallAutoShutdown }
    return $write
  }
  if (-not $current.ContainsKey('Language') -and $script:LanguageChosen) { $write['Language'] = $script:SetupLanguage }
  if (-not $current.ContainsKey('ChangePowerPlan')) { $write['ChangePowerPlan'] = $true }
  return $write
}

# Written with Write-ManagementSetting from the installed common.ps1 (read-modify-write; the file is never left half
# written and the other keys are kept); loaded in a separate scope, like Write-ServerName.
function Save-ManagementSettings([string]$targetManagement, [Collections.IDictionary]$values) {
  & {
    param($commonScript, $d)
    . $commonScript
    if (-not (Get-Command Write-ManagementSetting -CommandType Function -ErrorAction SilentlyContinue)) { throw (Get-SetupText 'common.ps1 içinde Write-ManagementSetting bulunamadı.' 'Write-ManagementSetting was not found in common.ps1.') }
    Write-ManagementSetting $d | Out-Null
  } (Join-PathString $targetManagement 'common.ps1') $values
}

function Invoke-SettingsStep([string]$targetManagement, [bool]$previousSetup, [bool]$migrated = $false) {
  $script:panelLanguage = $null
  $current = $null
  try {
    $current = Read-ManagementSettingsKeys $targetManagement
    $write = Get-SettingsToWrite $current $previousSetup $migrated
    if ($write.Count -gt 0) {
      Save-ManagementSettings $targetManagement $write
      $current = Read-ManagementSettingsKeys $targetManagement
      foreach ($k in @($write.Keys)) {
        if (-not $current.ContainsKey($k) -or $current[$k] -isnot $write[$k].GetType() -or $current[$k] -ne $write[$k]) {
          throw ((Get-SetupText 'yazılan değer dosyada görünmüyor: ' 'the written value does not appear in the file: ') + $k)
        }
      }
    }
  } catch {
    Write-SetupWarning ((Get-SetupText 'Panel ayarları (dil, güç planı) yazılamadı: ' 'Could not write the panel settings (language, power plan): ') + $_.Exception.Message +
           (Get-SetupText '. Bunları panelin yönetim ayarlarından seçebilirsiniz.' '. You can choose them in the panel''s management settings.'))
    return
  }
  $d = 'tr'
  if ($current['Language'] -is [string] -and [string]$current['Language'] -ceq 'en') { $d = 'en' }
  $script:panelLanguage = $d
  if ($d -ceq $script:SetupLanguage) {
    Write-Ok ((Get-SetupText 'Panel dili: ' 'Panel language: ') + (Get-LanguageName $d))
  } else {
    Write-Info ((Get-SetupText 'Panel dili değiştirilmedi: ' 'Panel language left unchanged: ') + (Get-LanguageName $d) +
           (Get-SetupText ' (panelin yönetim ayarlarından değiştirilebilir).' ' (you can change it in the panel''s management settings).'))
  }
  if ($current['ChangePowerPlan'] -is [bool] -and $current['ChangePowerPlan']) {
    Write-Muted (Get-SetupText 'Güç planı: sunucu açılınca Yüksek Performans''a geçilir, kapanınca eski haline döner (panelin yönetim ayarlarından kapatılabilir).' `
                 'Power plan: switches to High Performance while the server runs and is restored when it stops (you can turn this off in the panel''s management settings).')
  } else {
    Write-Muted (Get-SetupText 'Güç planı: değiştirilmez (panelin yönetim ayarlarından açılabilir). Sunucu açıkken bilgisayar yine de uykuya geçmez.' `
                 'Power plan: not changed (you can turn this on in the panel''s management settings). The computer still does not go to sleep while the server runs.')
  }
}

# ---------------------------------------------------------------- Minecraft server

function Confirm-Eula {
  Write-Info (Get-SetupText 'Minecraft sunucu yazılımı (Bedrock Dedicated Server) bu pakette yoktur; kurulum onu doğrudan' 'The Minecraft server software (Bedrock Dedicated Server) is not included in this package; setup downloads it')
  Write-Info (Get-SetupText 'Microsoft''un sitesinden (minecraft.net) indirecek. İndirip kullanmak için şunları kabul etmelisiniz:' 'directly from Microsoft''s website (minecraft.net). To download and use it, you must accept:')
  Write-Info ('  ' + (Get-SetupText 'Minecraft Son Kullanıcı Lisans Sözleşmesi (EULA): ' 'Minecraft End User License Agreement (EULA): ') + $EulaUrl)
  Write-Info ('  ' + (Get-SetupText 'Microsoft Gizlilik Bildirimi:                     ' 'Microsoft Privacy Statement:                 ') + $PrivacyUrl)
  if ($AcceptEula) { Write-Ok (Get-SetupText 'Sözleşmeler -AcceptEula ile kabul edildi.' 'Agreements accepted with -AcceptEula.'); return }
  if ($Silent) {
    Stop-WithError (Get-SetupText 'Sessiz kurulumda Minecraft sunucusunu indirmek için sözleşmeleri -AcceptEula ile kabul etmelisiniz (ya da -SkipServerDownload ile indirmeyi atlayın).' `
                'In silent setup you must accept the agreements with -AcceptEula to download the Minecraft server (or skip the download with -SkipServerDownload).')
  }
  # "Open" is A ("Aç") in Turkish but O in English, so that in English A is not mistaken for "accept".
  $openLetter = Get-SetupText 'a' 'o'
  for ($i = 0; $i -lt 20; $i++) {
    $c = Read-Host ('  ' + (Get-SetupText 'Kabul ediyor musunuz? (E = evet, H = hayır, A = sözleşmeleri tarayıcıda aç)' 'Do you accept? (Y = yes, N = no, O = open the agreements in your browser)'))
    if ($null -eq $c) { break }
    $c = $c.Trim().ToLowerInvariant()
    if (@('e', 'evet', 'y', 'yes') -contains $c) { Write-Ok (Get-SetupText 'Sözleşmeler kabul edildi.' 'Agreements accepted.'); return }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { break }
    if ($c -eq $openLetter) {
      # The working directory is given explicitly: otherwise Start-Process treats the current location as a wildcard path and fails if it contains [ ].
      try { Start-Process $EulaUrl -WorkingDirectory $env:SystemRoot; Start-Process $PrivacyUrl -WorkingDirectory $env:SystemRoot }
      catch { Write-Muted ((Get-SetupText 'Tarayıcı açılamadı: ' 'Could not open the browser: ') + $_.Exception.Message) }
      continue
    }
    Write-Host ('  ' + (Get-SetupText 'Lütfen E, H ya da A yazın.' 'Please type Y, N or O.')) -ForegroundColor Yellow
  }
  Stop-Cancelled (Get-SetupText 'Minecraft lisansı kabul edilmedi; hiçbir değişiklik yapılmadı.' 'The Minecraft license was not accepted; nothing was changed.')
}

function Get-DefaultServerName { Get-SetupText $DefaultServerName $DefaultServerNameEn }

# Same rule as the panel: 1-50 characters, no ; and no control characters.
function Get-ServerNameProblem([string]$name) {
  if ($name.Length -lt 1 -or $name.Length -gt 50) { return (Get-SetupText 'Sunucu adı 1 ile 50 karakter arasında olmalı.' 'The server name must be 1 to 50 characters long.') }
  if ($name.IndexOf(';') -ge 0) { return (Get-SetupText 'Sunucu adında ; kullanılamaz.' 'The server name cannot contain ;') }
  foreach ($ch in $name.ToCharArray()) { if ([char]::IsControl($ch)) { return (Get-SetupText 'Sunucu adında kontrol karakteri olamaz.' 'The server name cannot contain control characters.') } }
  return $null
}

function Read-ServerName {
  $default = Get-DefaultServerName
  if ($Silent) { return $default }
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  ' + (Get-SetupText 'Sunucu adı (telefonlarda listede görünür)' 'Server name (shown in the list on phones)') + ' [' + $default + ']')
    if ($null -eq $c) { break }
    $c = ([regex]::Replace($c, '\s+', ' ')).Trim()
    if ($c -eq '') { break }
    $reason = Get-ServerNameProblem $c
    if (-not $reason) { return $c }
    Write-Host ('  ' + $reason) -ForegroundColor Yellow
  }
  return $default
}

# Value of a key in server.properties ($null if missing).
function Get-ServerProperty([string]$file, [string]$key) {
  if (-not [IO.File]::Exists($file)) { return $null }
  foreach ($s in [IO.File]::ReadAllLines($file, [Text.Encoding]::UTF8)) {
    if ($s -match ('^\s*' + [regex]::Escape($key) + '\s*=(.*)$')) { return $Matches[1].Trim() }
  }
  return $null
}

# Written with Write-ServerProperty from the installed common.ps1 (only that line changes); loaded in a separate scope.
function Write-ServerName([string]$targetManagement, [string]$name) {
  & {
    param($commonScript, $value)
    . $commonScript
    if (-not (Get-Command Write-ServerProperty -CommandType Function -ErrorAction SilentlyContinue)) { throw (Get-SetupText 'common.ps1 içinde Write-ServerProperty bulunamadı.' 'Write-ServerProperty was not found in common.ps1.') }
    Write-ServerProperty 'server-name' $value | Out-Null
  } (Join-PathString $targetManagement 'common.ps1') $name
}

# ---------------------------------------------------------------- Firewall and network profile

function Join-SortedList($d) { ((@($d) | ForEach-Object { [string]$_ } | Sort-Object) -join ',') }

function Get-FirewallRuleSummary($rule) {
  $pf = $rule | Get-NetFirewallPortFilter
  $af = $rule | Get-NetFirewallAddressFilter
  (@([string]$rule.Direction, [string]$rule.Action, [string]$rule.Enabled, [string][int]$rule.Profile,
      [string]$pf.Protocol, (Join-SortedList $pf.LocalPort), (Join-SortedList $pf.RemotePort),
      (Join-SortedList $af.LocalAddress), (Join-SortedList $af.RemoteAddress), [string]$rule.EdgeTraversalPolicy) -join '|')
}

function Get-FirewallExpected($rules) {
  foreach ($k in $rules) {
    (@('Inbound', $k.Action, 'True', [string]$k.ProfileMask, $k.Protocol, (Join-SortedList $k.Ports), 'Any',
        'Any', (Join-SortedList $k.Remote), 'Block') -join '|')
  }
}

# 'done'      : the group has exactly the wanted rules ($rules) for this program.
# 'equivalent': the group has no rules for it, but rules doing the same job (e.g. added by hand) already exist; left alone.
# 'missing'   : rules must be added or the group's rules fixed.
# Read-only; needs no administrator rights.
function Get-FirewallState([string]$program, $rules) {
  $requested = @(Get-FirewallExpected $rules)
  $inGroup = New-Object System.Collections.Generic.List[string]
  foreach ($k in @(Get-NetFirewallRule -Group $FirewallGroup -ErrorAction SilentlyContinue)) {
    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)
    if (Test-SamePath $p $program) { $inGroup.Add((Get-FirewallRuleSummary $k)) }
  }
  if ($inGroup.Count -gt 0) {
    if ($inGroup.Count -ne $requested.Count) { return 'missing' }
    foreach ($i in $requested) { if (-not $inGroup.Contains($i)) { return 'missing' } }
    return 'done'
  }
  $other = New-Object System.Collections.Generic.List[string]
  foreach ($f in @(Get-NetFirewallApplicationFilter -Program ([Management.Automation.WildcardPattern]::Escape($program)) -ErrorAction SilentlyContinue)) {
    if (-not (Test-SamePath ([Environment]::ExpandEnvironmentVariables([string]$f.Program)) $program)) { continue }
    foreach ($k in @($f | Get-NetFirewallRule)) { $other.Add((Get-FirewallRuleSummary $k)) }
  }
  foreach ($i in $requested) { if (-not $other.Contains($i)) { return 'missing' } }
  return 'equivalent'
}

function Get-GatewayInterfaces {
  $h = @{}
  try {
    foreach ($ni in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($ni.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up) { continue }
      if ($ni.NetworkInterfaceType -eq [Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }
      $props = $ni.GetIPProperties()
      $gateway = @($props.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
      if ($gateway.Count -eq 0) { continue }
      try { $h[[int]$props.GetIPv4Properties().Index] = $true } catch { }
    }
  } catch { }
  return $h
}

# Connections that reach the internet (have a default gateway) and use the Public profile.
function Get-PublicNetworks {
  $g = Get-GatewayInterfaces
  @(Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { [string]$_.NetworkCategory -eq 'Public' -and $g.ContainsKey([int]$_.InterfaceIndex) })
}

# For the script that runs as administrator: text values are embedded as Base64 (no quoting/special-character issues).
function ConvertTo-Base64Expression([string]$s) {
  '([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) + ''')))'
}

# $targets: programs whose rules are (re)created; each is @{ Program; Rules; Description }.
# $legacyPrograms: programs whose rules in the 2.x group ('Minecraft Sunucu Paneli') are deleted (only this installation's
# programs; rules of other programs in that group are never touched).
# $legacyAnyGroup: the exact 2.x program paths of this installation (Get-LegacyExactPrograms); for the ones also in
# $legacyPrograms, their rules in any group or none are deleted too (early 2.x installers created the server rules
# without a group). Rules of any other program or path are never touched.
# The 'rules ...', 'removed ...', 'profile ...' and 'ERROR: ...' lines in the result file are internal markers (independent of the language).
function Get-FirewallScript($targets, [int[]]$interfaces, [string]$resultFile, [string[]]$legacyPrograms, [string[]]$legacyAnyGroup) {
  $s = New-Object System.Collections.Generic.List[string]
  $s.Add('$ErrorActionPreference = ''Stop''')
  $s.Add('$group = ' + (ConvertTo-Base64Expression $FirewallGroup))
  $s.Add('$resultFile = ' + (ConvertTo-Base64Expression $resultFile))
  $s.Add('$messages = New-Object System.Collections.Generic.List[string]')
  $s.Add('$code = 0')
  $s.Add('try {')
  if (@($legacyPrograms).Count -gt 0) {
    $s.Add('  $legacyGroup = ' + (ConvertTo-Base64Expression $MigrationLegacyFirewallGroup))
    foreach ($lp in @($legacyPrograms)) {
      $s.Add('  $program = ' + (ConvertTo-Base64Expression $lp))
      $s.Add('  foreach ($k in @(Get-NetFirewallRule -Group $legacyGroup -ErrorAction SilentlyContinue)) {')
      $s.Add('    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)')
      $s.Add('    if ([string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { $k | Remove-NetFirewallRule }')
      $s.Add('  }')
      if (@($legacyAnyGroup | Where-Object { $_ -and [string]::Equals($_, $lp, [StringComparison]::OrdinalIgnoreCase) }).Count -gt 0) {
        $s.Add('  foreach ($f in @(Get-NetFirewallApplicationFilter -Program ([Management.Automation.WildcardPattern]::Escape($program)) -ErrorAction SilentlyContinue)) {')
        $s.Add('    $p = [Environment]::ExpandEnvironmentVariables([string]$f.Program)')
        $s.Add('    if ([string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { $f | Get-NetFirewallRule | Remove-NetFirewallRule }')
        $s.Add('  }')
      }
      $s.Add('  $messages.Add(''removed ' + [IO.Path]::GetFileName($lp) + ''')')
    }
  }
  foreach ($h in @($targets)) {
    # This group's rules for this program are deleted and recreated; other rules are left alone.
    $s.Add('  $program = ' + (ConvertTo-Base64Expression $h.Program))
    $s.Add('  $description = ' + (ConvertTo-Base64Expression ($h.Description + ': ' + $h.Program + (Get-SetupText ' (Setup.cmd ekledi)' ' (added by Setup.cmd)'))))
    $s.Add('  foreach ($k in @(Get-NetFirewallRule -Group $group -ErrorAction SilentlyContinue)) {')
    $s.Add('    $p = [Environment]::ExpandEnvironmentVariables([string]($k | Get-NetFirewallApplicationFilter).Program)')
    $s.Add('    if ([string]::Equals($p, $program, [StringComparison]::OrdinalIgnoreCase)) { $k | Remove-NetFirewallRule }')
    $s.Add('  }')
    foreach ($k in $h.Rules) {
      $line = '  New-NetFirewallRule -DisplayName ' + (ConvertTo-Base64Expression $k.Name) + ' -Group $group -Description $description' +
               ' -Direction Inbound -Action ' + $k.Action + ' -Profile ' + $k.Profile + ' -Program $program'
      if ($k.Protocol -ne 'Any') { $line += ' -Protocol ' + $k.Protocol + ' -LocalPort ' + ($k.Ports -join ',') }
      if ($k.Remote -ne 'Any') { $line += ' -RemoteAddress ' + $k.Remote }
      $s.Add($line + ' | Out-Null')
    }
    $s.Add('  $messages.Add(''rules ' + [IO.Path]::GetFileName($h.Program) + ''')')
  }
  foreach ($i in $interfaces) {
    $s.Add('  Set-NetConnectionProfile -InterfaceIndex ' + [int]$i + ' -NetworkCategory Private')
    $s.Add('  $messages.Add(''profile ' + [int]$i + ''')')
  }
  $s.Add('} catch { $code = 1; $messages.Add(''ERROR: '' + $_.Exception.Message) }')
  $s.Add('try { [IO.File]::WriteAllLines($resultFile, $messages.ToArray(), (New-Object Text.UTF8Encoding($false))) } catch { }')
  $s.Add('exit $code')
  return ($s -join "`r`n")
}

# Sets up the rules and/or the network profile with a single administrator (UAC) prompt.
function Invoke-FirewallScript($targets, [int[]]$interfaces, [string[]]$legacyPrograms, [string[]]$legacyAnyGroup) {
  $resultFile = Join-PathString ([IO.Path]::GetTempPath()) ('mc-setup-' + [Guid]::NewGuid().ToString('N') + '.txt')
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((Get-FirewallScript $targets $interfaces $resultFile $legacyPrograms $legacyAnyGroup)))
  $result = [pscustomobject]@{ Started = $false; Code = $null; Messages = @(); Error = $null }
  try {
    # -WorkingDirectory: without it Start-Process treats the current location as a wildcard path; if it contains [ ] the
    # prompt never opens and the error looks like "permission was not given".
    $p = Start-Process -FilePath $PsExe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded) -Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -PassThru
  } catch {
    $result.Error = $_.Exception.Message
    return $result
  }
  $result.Started = $true
  try { [void]$p.Handle } catch { }
  if ($p.WaitForExit(180000)) { try { $result.Code = $p.ExitCode } catch { } }
  else { $result.Error = Get-SetupText 'yönetici işlemi 3 dakikada bitmedi' 'the elevated step did not finish within 3 minutes' }
  if ([IO.File]::Exists($resultFile)) {
    try { $result.Messages = @([IO.File]::ReadAllLines($resultFile, [Text.Encoding]::UTF8)) } catch { }
    Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
  }
  return $result
}

# Display text for the result of Invoke-FirewallStep.
function Get-FirewallResultText([string]$firewall) {
  switch ($firewall) {
    'ready'     { return (Get-SetupText 'hazır' 'ready') }
    'partial'   { return (Get-SetupText 'kısmen' 'partly done') }
    'notDone'   { return (Get-SetupText 'yapılmadı' 'not done') }
    'skipped'   { return (Get-SetupText 'atlandı' 'skipped') }
    'unchecked' { return (Get-SetupText 'denetlenemedi' 'could not be checked') }
  }
  return $firewall
}

# After a declined prompt or -SkipFirewall: if bedrock\bedrock_server.exe has no allow rules (ours or equivalent ones;
# 2.x rules point to the old path and do not count), players on the local network cannot connect. Read-only check.
function Write-LanFirewallWarning([string]$target, [string]$firewall) {
  if ($script:serverRulesOk) { return }
  if ($firewall -eq 'skipped') {
    $state = $null
    try { $state = Get-FirewallState (Join-PathString $target 'bedrock\bedrock_server.exe') $ServerRules } catch { }
    if ($state -eq 'done' -or $state -eq 'equivalent') { $script:serverRulesOk = $true; return }
  }
  Write-SetupWarning (Get-SetupText 'Güvenlik duvarında sunucu için izin kuralı yok: yerel ağdaki (LAN) oyuncular, kurulum güvenlik duvarı adımıyla yeniden çalıştırılana (ve Windows izin penceresinde "Evet" denene) kadar sunucuya bağlanamaz.' `
               'There is no firewall allow rule for the server: players on the local network (LAN) cannot connect until setup is run again with the firewall step (and "Yes" is clicked in the Windows permission prompt).')
}

# Returns: 'ready' | 'partial' | 'notDone' | 'skipped' | 'unchecked' (internal values; shown with Get-FirewallResultText).
# Also sets $script:serverRulesOk: whether suitable rules for bedrock_server.exe (ours or equivalent ones) are in place.
function Invoke-FirewallStep([string]$target) {
  $script:serverRulesOk = $false
  if ($SkipFirewall) { Write-Muted (Get-SetupText 'Atlandı (-SkipFirewall).' 'Skipped (-SkipFirewall).'); return 'skipped' }
  # The panel rules are only for "Phone access". While that feature is off, no prompt is shown just for them; if a prompt
  # is shown anyway for another reason they are added too (so that turning the feature on needs no second prompt). The
  # panel also adds missing rules itself when the feature is turned on.
  $phoneEnabled = Test-PhoneAccess (Join-PathString $target 'app')
  $targets = @(
    @{ Type = 'server'; Program = (Join-PathString $target 'bedrock\bedrock_server.exe'); Rules = $ServerRules
       Description = (Get-SetupText 'Minecraft Bedrock sunucusu' 'Minecraft Bedrock server')
       Name = (Get-SetupText 'Minecraft sunucusu' 'Minecraft server')
       NeedText = (Get-SetupText 'Telefonların sunucuya bağlanabilmesi için güvenlik duvarına kural eklenmesi gerekiyor.' 'Firewall rules are needed so that phones can connect to the server.')
       ListText = (Get-SetupText 'minecraft sunucusu için' 'for the Minecraft server') },
    @{ Type = 'panel'; Program = (Join-PathString $target 'app\ServerPanel.exe'); Rules = $PanelRules
       Description = (Get-SetupText 'Sunucu Paneli (telefondan erişim)' 'Server Panel (phone access)')
       Name = 'Panel'
       NeedText = (Get-SetupText 'Panelin telefondan açılabilmesi için (özellik açılana kadar etkisizdir) güvenlik duvarına kural eklenmesi gerekiyor.' 'Firewall rules are needed so that the panel can be opened from phones (they have no effect until that feature is turned on).')
       ListText = (Get-SetupText 'panel için' 'for the panel') }
  )
  # The Java server only if it was installed from the panel (still the same single prompt).
  $javaExe = Join-PathString $target 'java\runtime\bin\java.exe'
  if ([IO.File]::Exists($javaExe)) {
    $targets += @{ Type = 'java'; Program = $javaExe; Rules = ($JavaRules + $GeyserRules)
       Description = (Get-SetupText 'Minecraft Java sunucusu' 'Minecraft Java server')
       Name = (Get-SetupText 'Java sunucusu' 'Java server')
       NeedText = (Get-SetupText 'Java Edition oyuncularının sunucuya bağlanabilmesi için güvenlik duvarına kural eklenmesi gerekiyor.' 'Firewall rules are needed so that Java Edition players can connect to the server.')
       ListText = (Get-SetupText 'Java sunucusu için' 'for the Java server') }
  }
  $missing = New-Object System.Collections.Generic.List[object]
  $panelLater = $null
  foreach ($h in $targets) {
    $status = $null
    try { $status = Get-FirewallState $h.Program $h.Rules }
    catch {
      Write-SetupWarning ((Get-SetupText 'Güvenlik duvarı kuralları okunamadı: ' 'Could not read the firewall rules: ') + $_.Exception.Message)
      return 'unchecked'
    }
    switch ($status) {
      'done'   { Write-Ok ($h.Name + (Get-SetupText (': kurallar hazır ("' + $FirewallGroup + '" grubu).') (': rules are in place ("' + $FirewallGroup + '" group).'))) }
      'equivalent' { Write-Ok ($h.Name + (Get-SetupText ': uygun güvenlik duvarı kuralları zaten var; değişiklik gerekmiyor.' ': suitable firewall rules already exist; no change needed.')) }
      default   {
        if ($h.Type -eq 'panel' -and -not $phoneEnabled) { $panelLater = $h }
        else { Write-Info $h.NeedText; $missing.Add($h) }
      }
    }
    if ($h.Type -eq 'server' -and ($status -eq 'done' -or $status -eq 'equivalent')) { $script:serverRulesOk = $true }
  }
  # 2.x rules of this installation (old group, old program paths): replaced on the same prompt.
  $legacyPrograms = @()
  try { $legacyPrograms = @(Get-LegacyFirewallPrograms $target) } catch { }
  if ($legacyPrograms.Count -gt 0) {
    Write-Info (Get-SetupText ('Bu kurulumun 2.x sürümünden kalan güvenlik duvarı kuralları var (eski program yolları: ' + (($legacyPrograms | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', ') + '); yenileriyle değiştirilecek.') `
                 ('This installation has firewall rules left from version 2.x (old program paths: ' + (($legacyPrograms | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', ') + '); they will be replaced by the new ones.'))
  }

  $interfaces = @()
  $common = @()
  try { $common = @(Get-PublicNetworks) } catch { }
  if ($common.Count -gt 0) {
    foreach ($a in $common) {
      Write-Info (Get-SetupText ('Bağlı olduğunuz ağ "' + $a.Name + '" (' + $a.InterfaceAlias + ') şu an "Ortak (Public)" profilinde.') `
                   ('The network you are connected to, "' + $a.Name + '" (' + $a.InterfaceAlias + '), currently uses the "Public" profile.'))
    }
    Write-Info (Get-SetupText 'Ortak profilde telefonlar sunucuya bağlanamaz. Bu ağ kendi ev ağınızsa "Özel (Private)" yapılması önerilir.' 'Phones cannot connect to the server on a Public network. If this is your own home network, switching it to "Private" is recommended.')
    Write-Host ('  ' + (Get-SetupText 'Kafe, okul, otel gibi herkese açık ağlarda bunu yapmayın.' 'Do not do this on public networks such as cafes, schools or hotels.')) -ForegroundColor Yellow
    if ($Silent) {
      Write-SetupWarning (Get-SetupText 'Sessiz kurulumda ağ profili değiştirilmez. Gerekirse: Ayarlar > Ağ ve İnternet > bağlı ağınız > Ağ profili türü: Özel.' 'Silent setup does not change the network profile. If needed: Settings > Network & internet > your network > Network profile type: Private.')
    } elseif (Read-YesNo (Get-SetupText 'Bu ağ "Özel" yapılsın mı?' 'Switch this network to "Private"?') $false) {
      $interfaces = @($common | ForEach-Object { [int]$_.InterfaceIndex })
    } else {
      Write-SetupWarning (Get-SetupText 'Ağ profili Ortak bırakıldı; telefonlar bağlanamayabilir.' 'The network profile was left as Public; phones may not be able to connect.')
    }
  }
  if ($panelLater) {
    if ($missing.Count -gt 0 -or $interfaces.Count -gt 0 -or $legacyPrograms.Count -gt 0) {
      Write-Info $panelLater.NeedText
      $missing.Add($panelLater)
    } else {
      Write-Muted (Get-SetupText 'Panel: kurallar şimdi gerekmiyor; "Telefondan erişim" panelden açılırken eklenir (Windows o zaman bir kez izin ister).' `
                   'Panel: no rules needed now; they are added when "Phone access" is turned on in the panel (Windows asks for permission once then).')
    }
  }
  $ruleRequired = ($missing.Count -gt 0 -or $legacyPrograms.Count -gt 0)
  if (-not $ruleRequired -and $interfaces.Count -eq 0) {
    if ($common.Count -gt 0) { return 'partial' }
    return 'ready'
  }

  Write-Host ''
  Write-Info (Get-SetupText 'Şimdi Windows bir izin penceresi (Kullanıcı Hesabı Denetimi) gösterecek. Bu izin yalnızca şunlar için kullanılır:' 'Windows will now show a permission prompt (User Account Control). It is used only for:')
  foreach ($h in $missing) {
    Write-Info (Get-SetupText ('  - "' + $FirewallGroup + '" grubunda ' + $h.ListText + ' ' + @($h.Rules).Count + ' gelen kuralı: yerel ağdan izin, ortak ağlardan engel') `
                 ('  - ' + @($h.Rules).Count + ' inbound rules ' + $h.ListText + ' in the "' + $FirewallGroup + '" group: allow from the local network, block from public networks'))
  }
  if ($legacyPrograms.Count -gt 0) {
    Write-Info (Get-SetupText ('  - bu kurulumun 2.x programları için kalan eski kuralları silmek (' + (($legacyPrograms | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', ') + '; "' + $MigrationLegacyFirewallGroup + '" grubunda ya da grupsuz)') `
                 ('  - deleting the old rules left for this installation''s 2.x programs (' + (($legacyPrograms | ForEach-Object { [IO.Path]::GetFileName($_) }) -join ', ') + '; in the "' + $MigrationLegacyFirewallGroup + '" group or without a group)'))
  }
  if ($interfaces.Count -gt 0) { Write-Info (Get-SetupText '  - ağ profilini "Özel" yapmak' '  - setting the network profile to "Private"') }
  Write-Info (Get-SetupText 'Pencerede "Evet"e tıklayın. Görünmüyorsa görev çubuğunda yanıp sönen kalkan simgesine tıklayın.' 'Click "Yes" in that window. If you do not see it, click the flashing shield icon on the taskbar.')
  Wait-Enter (Get-SetupText 'Hazır olduğunuzda Enter''a basın' 'Press Enter when you are ready')
  $r = Invoke-FirewallScript $missing.ToArray() $interfaces $legacyPrograms (Get-LegacyExactPrograms $target)
  if (-not $r.Started) {
    Write-SetupWarning (Get-SetupText ('Yönetici izni verilmedi; güvenlik duvarı ayarlanmadı (' + $r.Error + '). Bu adımı tekrarlamak için kurulumu aynı klasörle yeniden çalıştırın.') `
                 ('Administrator permission was not given; the firewall was not set up (' + $r.Error + '). To repeat this step, run setup again with the same folder.'))
    return 'notDone'
  }
  foreach ($m in $r.Messages) {
    if ($m -like 'ERROR:*') { $detail = $m.Substring(6).Trim(); Write-SetupWarning (Get-SetupText ('Yönetici işlemi: HATA: ' + $detail) ('Elevated step: ERROR: ' + $detail)) }
  }
  if ($r.Error) { Write-SetupWarning ((Get-SetupText 'Yönetici işlemi: ' 'Elevated step: ') + $r.Error) }
  $all = $true
  foreach ($h in $missing) {
    $new = $null
    try { $new = Get-FirewallState $h.Program $h.Rules } catch { }
    if ($new -eq 'done') {
      Write-Ok ($h.Name + (Get-SetupText ': güvenlik duvarı kuralları eklendi.' ': firewall rules added.'))
      if ($h.Type -eq 'server') { $script:serverRulesOk = $true }
    }
    elseif ($h.Type -eq 'panel') {
      $all = $false
      Write-SetupWarning (Get-SetupText 'Panel için güvenlik duvarı kuralları eklenemedi; "Telefondan erişim" açılırken panel yeniden izin ister.' 'Could not add the panel''s firewall rules; the panel asks for permission again when "Phone access" is turned on.')
    }
    elseif ($h.Type -eq 'java') {
      $all = $false
      Write-SetupWarning (Get-SetupText 'Java sunucusu için güvenlik duvarı kuralları eklenemedi; Java oyuncuları bağlanamayabilir. Kurallar paneldeki uyarıdan da eklenebilir.' 'Could not add the Java server''s firewall rules; Java players may not be able to connect. The rules can also be added from the notice in the panel.')
    }
    else { $all = $false; Write-SetupWarning (Get-SetupText 'Güvenlik duvarı kuralları eklenemedi; telefonlar bağlanamayabilir.' 'Could not add the firewall rules; phones may not be able to connect.') }
  }
  if ($legacyPrograms.Count -gt 0) {
    $legacyLeft = @()
    try { $legacyLeft = @(Get-LegacyFirewallPrograms $target) } catch { }
    if ($legacyLeft.Count -eq 0) { Write-Ok (Get-SetupText '2.x sürümünden kalan eski kurallar silindi.' 'The old rules left from version 2.x were deleted.') }
    else { $all = $false; Write-SetupWarning (Get-SetupText 'Bazı eski (2.x) güvenlik duvarı kuralları silinemedi; zararsızdır, kurulum bir sonraki çalıştırmada yeniden dener.' 'Some old (2.x) firewall rules could not be deleted; they do no harm, and setup tries again the next time it runs.') }
  }
  if ($interfaces.Count -gt 0) {
    $remaining = @()
    try { $remaining = @(Get-PublicNetworks) } catch { }
    if ($remaining.Count -eq 0) { Write-Ok (Get-SetupText 'Ağ profili "Özel" yapıldı.' 'Network profile set to "Private".') }
    else { $all = $false; Write-SetupWarning (Get-SetupText 'Ağ profili değiştirilemedi.' 'Could not change the network profile.') }
  } elseif ($common.Count -gt 0) { $all = $false }
  if ($all) { return 'ready' }
  return 'partial'
}

# ---------------------------------------------------------------- Shortcuts and summary

# Names of the desktop shortcuts (localized user text). Without $language: the panel language (after Invoke-SettingsStep;
# the panel and the scripts refer to the shortcut by this name), or the setup language if that is unknown.
# Type: 'panel' | 'start' | 'stop'.
function Get-ShortcutName([string]$type, [string]$Language) {
  if (-not $Language) { if ($script:panelLanguage) { $Language = $script:panelLanguage } else { $Language = $script:SetupLanguage } }
  $en = ($Language -ceq 'en')
  switch ($type) {
    'panel'  { if ($en) { return 'Server Panel' } else { return 'Sunucu Paneli' } }
    'start'  { if ($en) { return 'Start Server' } else { return 'Sunucuyu Başlat' } }
    'stop'   { if ($en) { return 'Stop Server' } else { return 'Sunucuyu Kapat' } }
  }
  return $type
}

function Get-ShortcutDefinitions([string]$target) {
  $management = Join-PathString $target 'app'
  $legacy = Join-PathString $target '_yonetim'   # 2.x app folder: shortcuts pointing there are replaced too
  $shell32 = Join-PathString $env:SystemRoot 'System32\shell32.dll'
  $panelExe = Join-PathString $management 'ServerPanel.exe'
  @(
    @{ Type = 'panel'; Name = (Get-ShortcutName 'panel'); Target = $panelExe; Arg = ''; Icon = $panelExe + ',0'; Folder = $management
       Legacy = @{ Target = (Join-PathString $legacy 'SunucuPaneli.exe'); Arg = '' }
       Description = (Get-SetupText 'Minecraft sunucusunun yönetim paneli: durum, oyuncular, ayarlar, dünyalar, sürüm ve yedekler.' 'Management panel for the Minecraft server: status, players, settings, worlds, version and backups.') },
    @{ Type = 'start'; Name = (Get-ShortcutName 'start'); Target = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-PathString $management 'start.ps1') + '"'); Icon = $shell32 + ',137'; Folder = $management
       Legacy = @{ Target = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-PathString $legacy 'baslat.ps1') + '"') }
       Description = (Get-SetupText 'Minecraft sunucusunu başlatır ve konsolunu gösterir.' 'Starts the Minecraft server and shows its console.') },
    @{ Type = 'stop'; Name = (Get-ShortcutName 'stop'); Target = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-PathString $management 'stop.ps1') + '"'); Icon = $shell32 + ',27'; Folder = $management
       Legacy = @{ Target = $PsExe; Arg = ('-NoProfile -ExecutionPolicy Bypass -File "' + (Join-PathString $legacy 'kapat.ps1') + '"') }
       Description = (Get-SetupText 'Minecraft sunucusunu dünyayı kaydedip kapatır ve yedek alır.' 'Saves the world, stops the Minecraft server and makes a backup.') }
  )
}

# Folders used for shortcuts (functions so that tests can point them at scratch folders).
function Get-DesktopFolder { [Environment]::GetFolderPath('Desktop') }
function Get-StartupFolder { [Environment]::GetFolderPath('Startup') }

# 2.x startup shortcut "Sunucu Paneli (telefon).lnk" of this installation (-> _yonetim\SunucuPaneli.exe): replaced by the
# 3.0 one ("Minecraft Server Panel (phone).lnk" -> app\ServerPanel.exe --no-browser, as the panel creates it) while Phone
# access is on, otherwise only removed. Other shortcuts are not touched. Returns 'replaced' | 'removed' | $null.
function Update-StartupShortcut([string]$target, [bool]$phoneAccess) {
  $folder = Get-StartupFolder
  if (-not $folder) { return $null }
  $old = Join-PathString $folder $MigrationLegacyStartupName
  if (-not [IO.File]::Exists($old)) { return $null }
  $management = Join-PathString $target 'app'
  $panelExe = Join-PathString $management 'ServerPanel.exe'
  $sh = New-Object -ComObject WScript.Shell
  try {
    $o = $null
    try { $o = Read-Shortcut $sh $old } catch { return $null }
    if (-not $o.Target -or -not (Test-SamePath $o.Target (Join-PathString $target '_yonetim\SunucuPaneli.exe'))) { return $null }
    $result = 'removed'
    if ($phoneAccess) {
      # Same description as the panel writes (in the panel language).
      $description = 'Minecraft Sunucu Paneli: telefondan erişim için arka planda çalışır.'
      if ((Get-ShortcutName 'panel') -ceq 'Server Panel') { $description = 'Minecraft Server Panel: runs in the background for phone access.' }
      $t = @{ Target = $panelExe; Arg = '--no-browser'; Folder = $management; Icon = $panelExe + ',0'; Description = $description }
      Write-Shortcut $sh (Join-PathString $folder $MigrationStartupName) $t
      $result = 'replaced'
    }
    [IO.File]::Delete($old)
    return $result
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
}

# Can the file name be written in the system ANSI code page? WScript.Shell opens and saves shortcuts under that code
# page: on an English Windows "Sunucuyu Başlat.lnk" would be read and written as "Sunucuyu Baslat.lnk".
function Test-AnsiFileName([string]$path) {
  $e = [Text.Encoding]::GetEncoding([Text.Encoding]::Default.CodePage, (New-Object Text.EncoderExceptionFallback), (New-Object Text.DecoderExceptionFallback))
  try { [void]$e.GetBytes([IO.Path]::GetFileName($path)); return $true } catch { return $false }
}

# Target and arguments of a shortcut (does not write the file). Throws if it cannot be read.
function Read-Shortcut($sh, [string]$path) {
  if (Test-AnsiFileName $path) {
    $l = $sh.CreateShortcut($path)
    return @{ Target = [string]$l.TargetPath; Arg = [string]$l.Arguments }
  }
  # Shell.Application reads the file by its Unicode name.
  $app = New-Object -ComObject Shell.Application
  try {
    $item = $app.NameSpace([IO.Path]::GetDirectoryName($path)).ParseName([IO.Path]::GetFileName($path))
    if (-not $item -or -not $item.IsLink) { throw ('Not a shortcut: ' + $path) }
    $k = $item.GetLink
    return @{ Target = [string]$k.Path; Arg = [string]$k.Arguments }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($app) }
}

# Saved under an ASCII name in the same folder, then copied to its real name (see Test-AnsiFileName).
function Write-Shortcut($sh, [string]$path, $t) {
  $tmp = Join-PathString ([IO.Path]::GetDirectoryName($path)) ('msp-' + [guid]::NewGuid().ToString('N') + '.lnk')
  try {
    $l = $sh.CreateShortcut($tmp)
    $l.TargetPath = $t.Target
    $l.Arguments = $t.Arg
    $l.WorkingDirectory = $t.Folder
    $l.IconLocation = $t.Icon
    $l.Description = $t.Description
    $l.WindowStyle = 1
    $l.Save()
    [IO.File]::Copy($tmp, $path, $true)
  } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
}

function Format-ShortcutArguments([string]$a) { ([regex]::Replace(([string]$a).Trim(), '\s+', ' ')).ToLowerInvariant() }

# Does the shortcut belong to this definition of this installation (the name is ignored: same target and arguments)?
function Test-ShortcutMatch($read, $t) {
  if (-not $read -or -not $read.Target) { return $false }
  return ((Test-SamePath $read.Target $t.Target) -and (Format-ShortcutArguments $read.Arg) -ceq (Format-ShortcutArguments $t.Arg))
}

# Creates the shortcuts. This installation's old shortcuts (named in the other language or renamed by hand; same target
# and arguments) are removed after the new ones are created, so no shortcut is left twice on the desktop.
# Returns: the names of the removed old shortcuts (one by one; the caller collects them with @()).
function New-Shortcuts([string]$Folder, [string]$target) {
  $definitions = @(Get-ShortcutDefinitions $target)
  $removed = New-Object System.Collections.Generic.List[string]
  $sh = New-Object -ComObject WScript.Shell
  try {
    $old = @{}
    foreach ($t in $definitions) { $old[$t.Type] = New-Object System.Collections.Generic.List[string] }
    if ([IO.Directory]::Exists($Folder)) {
      foreach ($f in @([IO.Directory]::GetFiles($Folder, '*.lnk'))) {
        if ([IO.Path]::GetExtension($f) -ine '.lnk') { continue }
        $o = $null
        try { $o = Read-Shortcut $sh $f } catch { continue }
        foreach ($t in $definitions) { if ((Test-ShortcutMatch $o $t) -or ($t.Legacy -and (Test-ShortcutMatch $o $t.Legacy))) { $old[$t.Type].Add($f); break } }
      }
    }
    foreach ($t in $definitions) {
      $new = Join-PathString $Folder ($t.Name + '.lnk')
      Write-Shortcut $sh $new $t
      foreach ($e in $old[$t.Type]) {
        if (Test-SamePath $e $new) { continue }
        try { [IO.File]::Delete($e); $removed.Add([IO.Path]::GetFileNameWithoutExtension($e)) }
        catch { Write-SetupWarning ((Get-SetupText 'Eski kısayol kaldırılamadı: ' 'Could not remove an old shortcut: ') + $e + ' (' + $_.Exception.Message + ')') }
      }
    }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
  return $removed.ToArray()
}

function Get-LocalIPs {
  $result = New-Object System.Collections.Generic.List[string]
  try {
    foreach ($ni in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
      if ($ni.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up) { continue }
      if ($ni.NetworkInterfaceType -eq [Net.NetworkInformation.NetworkInterfaceType]::Loopback) { continue }
      $props = $ni.GetIPProperties()
      $gateway = @($props.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' })
      if ($gateway.Count -eq 0) { continue }
      foreach ($u in $props.UnicastAddresses) { if ($u.Address.AddressFamily -eq 'InterNetwork') { $result.Add($u.Address.ToString()) } }
    }
  } catch { }
  , $result.ToArray()
}

# Is the panel's "Phone access" setting on? (management-settings.json; $false if the file is missing or unreadable)
function Test-PhoneAccess([string]$targetManagement) {
  $path = Join-PathString $targetManagement 'management-settings.json'
  try {
    if (-not [IO.File]::Exists($path)) { return $false }
    $j = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path, [Text.Encoding]::UTF8))
    $p = $j.PSObject.Properties['PhoneAccess']
    return ($p -and $p.Value -is [bool] -and $p.Value)
  } catch { return $false }
}

# Starts the panel with this window's rights (working directory: app). Start-Process is not used: Windows PowerShell 5.1
# treats the working directory as a wildcard path and cannot start the panel if the folder name contains [ ].
function Start-PanelProcess([string]$panelExe, [string]$management, [string]$arguments) {
  $psi = New-Object System.Diagnostics.ProcessStartInfo($panelExe)
  $psi.Arguments = $arguments
  $psi.WorkingDirectory = $management
  $psi.UseShellExecute = $true
  $p = [System.Diagnostics.Process]::Start($psi)
  if ($p) { $p.Dispose() }
}

# With Phone access on the panel must keep running; a panel closed during the update is restarted in the background.
function Start-PanelInBackground([string]$panelExe, [string]$management) {
  try {
    if (@(Get-ProcessesByPath 'ServerPanel' $panelExe).Count -gt 0) { return }
    Start-PanelProcess $panelExe $management '--no-browser'
    Write-Info (Get-SetupText 'Telefondan erişim açık olduğu için panel arka planda yeniden başlatıldı.' 'Phone access is on, so the panel was restarted in the background.')
  } catch {
    Write-SetupWarning (Get-SetupText ('Panel arka planda başlatılamadı: ' + $_.Exception.Message + '. Telefonlar için paneli bir kez açın.') `
                 ('Could not start the panel in the background: ' + $_.Exception.Message + '. Open the panel once so that phones can use it.'))
  }
}

function Write-SummaryLine([string]$label, [string]$value, [string]$color) {
  Write-Host ('  ' + $label.PadRight(19) + ': ') -NoNewline
  if ($color) { Write-Host $value -ForegroundColor $color } else { Write-Host $value }
}

# ---------------------------------------------------------------- Moving a 2.x installation to the 3.0 layout (app\migrate.ps1)

# Step 2 (update mode): if the folder has the 2.x layout, shows what will be moved where and asks for confirmation (not
# with -Silent); if a previous migration was interrupted, asks whether to finish it or undo it. Nothing is changed here,
# except when the user chooses to undo an interrupted migration. Returns 'migrate' | 'resume' | 'rolledBack' | $null.
function Confirm-Migration([string]$target) {
  $state = Get-MigrationState $target
  if ($state -eq 'corrupt') {
    Stop-WithError (Get-SetupText ('Yarıda kalmış bir klasör taşımasının kaydı okunamadı: ' + (Join-PathString $target 'app\migration\journal.json') + '. Hiçbir şey değiştirilmedi; dosyaları elle denetleyin.') `
                ('The record of an interrupted folder move could not be read: ' + (Join-PathString $target 'app\migration\journal.json') + '. Nothing was changed; check the files by hand.'))
  }
  if ($state -eq 'needed') {
    $plan = New-MigrationPlan $target -IgnoreLocked @(Get-LegacyPanelExe $target)
    Write-Host ''
    Write-Info (Get-SetupText ('Bu klasördeki kurulum 2.x sürümüne ait. ' + $LayoutVersion + ' sürümünde klasör düzeni değişti; kurulum dosyaları bir kez yeni yerlerine taşıyacak:') `
                 ('The installation in this folder is version 2.x. Version ' + $LayoutVersion + ' uses a new folder layout; setup will move the files to their new places once:'))
    $lines = $plan.SummaryTr
    if ($script:SetupLanguage -ceq 'en') { $lines = $plan.SummaryEn }
    foreach ($l in $lines) { Write-Info ('  - ' + $l) }
    Write-Muted (Get-SetupText 'Her şey aynı disk içinde taşınır, kopyalanmaz; hiçbir dünya, yedek ya da ayar silinmez. Bir adım başarısız olursa yapılan her şey geri alınır. Güvenlik duvarı kuralları ve kısayollar da yeni yollarla değiştirilir.' `
                 'Everything is moved on the same disk, not copied; no world, backup or setting is deleted. If a step fails, everything done so far is undone. Firewall rules and shortcuts are also replaced with the new paths.')
    foreach ($n in $plan.Notes) { Write-Muted $n }
    if ($plan.Problems.Count -gt 0) {
      Stop-WithError ((Get-SetupText 'Yeni klasör düzenine taşıma yapılamıyor; hiçbir şey değiştirilmedi. ' 'Cannot move to the new folder layout; nothing was changed. ') + ($plan.Problems -join ' '))
    }
    if (-not (Read-YesNo (Get-SetupText 'Yeni klasör düzenine taşınsın mı?' 'Move to the new folder layout?') $true)) {
      Stop-Cancelled (Get-SetupText 'Taşıma yapılmadı; hiçbir değişiklik yapılmadı. Kurulum 2.x haliyle çalışmaya devam eder.' 'The move was not done; nothing was changed. The installation keeps working as 2.x.')
    }
    return 'migrate'
  }
  if ($state -eq 'interrupted') {
    $p = Get-MigrationProgress $target
    Write-Host ''
    Write-Info (Get-SetupText ('Bu klasörde yarıda kalmış bir klasör taşıması var (2.x -> 3.0; başlangıç ' + $p.Started + ', ' + $p.Done + '/' + $p.Total + ' adım yapıldı).') `
                 ('This folder has an interrupted folder move (2.x -> 3.0; started ' + $p.Started + ', ' + $p.Done + '/' + $p.Total + ' steps done).'))
    if ($Silent) {
      Write-Info (Get-SetupText 'Sessiz kurulum: taşıma kaldığı yerden tamamlanacak.' 'Silent setup: the move will be finished from where it stopped.')
      return 'resume'
    }
    for ($i = 0; $i -lt 10; $i++) {
      $c = Read-Host ('  ' + (Get-SetupText 'D = devam et (taşımayı tamamla), G = geri al (2.x haline döndür), İ = iptal [D]' 'C = continue (finish the move), U = undo (back to 2.x), X = cancel [C]'))
      if ($null -eq $c) { $c = '' }
      $c = $c.Trim().Replace([string][char]0x130, 'i').ToLowerInvariant()
      if (@('', 'd', 'devam', 'c', 'continue') -contains $c) { return 'resume' }
      if (@('g', 'geri', 'u', 'undo') -contains $c) {
        Assert-NotRunning $target
        Undo-Migration $target
        Write-Ok (Get-SetupText 'Taşıma geri alındı: kurulum 2.x haliyle duruyor, hiçbir şey silinmedi. Kurulumu yeniden çalıştırarak taşımayı istediğiniz zaman yapabilirsiniz.' `
                       'The move was undone: the installation is as it was (2.x) and nothing was deleted. You can run setup again to do the move at any time.')
        return 'rolledBack'
      }
      if (@('i', 'iptal', 'x', 'cancel', 'h', 'n') -contains $c) { break }
      Write-Host ('  ' + (Get-SetupText 'Lütfen D, G ya da İ yazın.' 'Please type C, U or X.')) -ForegroundColor Yellow
    }
    Stop-Cancelled (Get-SetupText 'Kurulum yapılmadı; yarıda kalan taşıma olduğu gibi bırakıldı.' 'Setup was cancelled; the interrupted move was left as it is.')
  }
  return $null
}

# Step 3: closes the 2.x panel of this installation (it is stateless) and runs or finishes the migration.
function Invoke-MigrationStep([string]$target, [string]$mode) {
  Write-Info (Get-SetupText 'Kurulum yeni klasör düzenine taşınıyor (2.x -> 3.0)...' 'Moving the installation to the new folder layout (2.x -> 3.0)...')
  if (Stop-Panel (Get-LegacyPanelExe $target) 'SunucuPaneli') { Write-Info (Get-SetupText 'Açık olan 2.x paneli kapatıldı (sunucuyu etkilemez).' 'The open 2.x panel was closed (this does not affect the server).') }
  if ($mode -eq 'resume') {
    $script:migrationResult = Resume-Migration $target
  } else {
    $plan = New-MigrationPlan $target
    if ($plan.Problems.Count -gt 0) {
      Stop-WithError ((Get-SetupText 'Yeni klasör düzenine taşıma yapılamıyor; hiçbir şey değiştirilmedi. ' 'Cannot move to the new folder layout; nothing was changed. ') + ($plan.Problems -join ' '))
    }
    $script:migrationResult = Invoke-Migration $plan
  }
  Write-Ok (Get-SetupText 'Klasör düzeni taşındı ve doğrulandı.' 'The folder layout was moved and verified.')
}

# The user declined the administrator prompt right after the migration: the 2.x phone-access rules point to the old exe, so
# phone access is turned off (the PIN stays). The panel's switch adds the rules (one prompt) when it is turned on again.
function Disable-PhoneAccessAfterMigration([string]$management) {
  try {
    Save-ManagementSettings $management ([ordered]@{ PhoneAccess = $false })
    Write-SetupWarning (Get-SetupText 'Yönetici izni verilmediği için telefondan erişim kapatıldı (eski güvenlik duvarı kuralları 2.x yollarını gösteriyor). Panelde "Telefondan erişim"i yeniden açtığınızda Windows bir kez izin ister; PIN aynı kalır.' `
                 'Administrator permission was not given, so phone access was turned off (the old firewall rules point to the 2.x paths). When you turn "Phone access" on again in the panel, Windows asks for permission once; the PIN stays the same.')
  } catch {
    Write-SetupWarning ((Get-SetupText 'Telefondan erişim kapatılamadı: ' 'Could not turn off phone access: ') + $_.Exception.Message)
  }
}

# Step 8: what was moved where.
function Write-MigrationSummary([string]$target) {
  Write-Host ''
  Write-Host ('  ' + (Get-SetupText 'Yeni klasör düzenine taşınanlar (2.x -> 3.0):' 'Moved to the new folder layout (2.x -> 3.0):')) -ForegroundColor Cyan
  foreach ($l in $script:migrationResult.Summary) { Write-Info ('  - ' + $l) }
  foreach ($n in $script:migrationResult.Notes) { Write-Muted ('  ' + $n) }
  Write-Muted (Get-SetupText ('Eski uygulama dosyaları silinmedi (' + (Join-PathString $target 'app\migration\v2-app') + '); panel düzgün çalıştıktan sonra isterseniz bu klasörü silebilirsiniz.') `
               ('The old app files were not deleted (' + (Join-PathString $target 'app\migration\v2-app') + '); once the panel works properly, you may delete that folder.'))
}

# ---------------------------------------------------------------- Main flow

function Invoke-Setup {
  Write-Host (Get-SetupText ('=== ' + $ProductName + ' ' + $Version + ' (Sunucu Paneli): kurulum ===') ('=== ' + $ProductName + ' ' + $Version + ': setup ===')) -ForegroundColor Green
  Assert-Environment

  Write-Step 1 (Get-SetupText 'Kurulum klasörü' 'Install folder')
  $target = Select-InstallFolder
  $management = Join-PathString $target 'app'
  $serverExe = Join-PathString $target 'bedrock\bedrock_server.exe'
  $panelExe = Join-PathString $management 'ServerPanel.exe'
  $script:migrationResult = $null
  Write-Ok ((Get-SetupText 'Klasör: ' 'Folder: ') + $target)

  Write-Step 2 (Get-SetupText 'Hazırlık' 'Preparation')
  $update = Test-Installation $target
  $migration = $null   # 'migrate' | 'resume' (2.x installation moved to the 3.0 layout in step 3)
  if ($update) {
    Write-Info (Get-SetupText 'Bu klasörde bir kurulum var: GÜNCELLEME yapılacak.' 'This folder already has an installation: it will be UPDATED.')
    Write-Muted (Get-SetupText 'Yalnızca uygulama dosyaları yenilenir; dünyalar, yedekler, ayarlar, kayıtlar ve durum dosyaları korunur.' 'Only the app files are replaced; worlds, backups, settings, logs and status files are kept.')
    Assert-NotRunning $target
    $migration = Confirm-Migration $target
    if ($migration -eq 'rolledBack') { return }
  } else {
    Write-Info (Get-SetupText 'Yeni kurulum yapılacak.' 'A new installation will be made.')
  }
  $empty = (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($target))).AvailableFreeSpace
  if ($empty -lt $MinFreeSpace) {
    Write-SetupWarning ((Get-SetupText 'Sürücüde yalnızca {0:N1} GB boş alan var; sunucu, dünyalar ve yedekler için en az 2 GB önerilir.' 'Only {0:N1} GB is free on the drive; at least 2 GB is recommended for the server, worlds and backups.') -f ($empty / 1GB))
  }
  if ($target.Length -gt $LongPathLimit) {
    Write-SetupWarning (Get-SetupText ('Klasör yolu uzun (' + $target.Length + ' karakter). Sunucu dosyalarında "yol çok uzun" hatası alınabilir; ' + $DefaultFolder + ' gibi kısa bir yol önerilir.') `
                 ('The folder path is long (' + $target.Length + ' characters). Server files may hit "path too long" errors; a short path such as ' + $DefaultFolder + ' is recommended.'))
  }
  foreach ($oneDrive in @($env:OneDrive, $env:OneDriveConsumer, $env:OneDriveCommercial)) {
    if ($oneDrive -and (Test-PathUnder $target $oneDrive)) {
      Write-SetupWarning (Get-SetupText 'Klasör OneDrive içinde. Eşitleme, dünya dosyalarını kilitleyip sunucuyu bozabilir; OneDrive dışında bir klasör önerilir.' 'The folder is inside OneDrive. Syncing can lock world files and break the server; a folder outside OneDrive is recommended.')
      break
    }
  }
  # A 2.x server at the root is moved to bedrock\ in step 3.
  $serverExists = [IO.File]::Exists($serverExe) -or ($migration -and [IO.File]::Exists((Join-PathString $target 'bedrock_server.exe')))
  $toDownload = (-not $serverExists -and -not $SkipServerDownload)
  if ($toDownload) { Confirm-Eula }
  if (-not $Silent) {
    Write-Host ''
    $operation = Get-SetupText 'yeni kurulum' 'new installation'
    if ($update) { $operation = Get-SetupText 'güncelleme (dünyalar, yedekler ve ayarlar korunur)' 'update (worlds, backups and settings are kept)' }
    if ($migration) { $operation = Get-SetupText 'güncelleme 2.x -> 3.0 (yeni klasör düzenine taşıma; dünyalar, yedekler ve ayarlar korunur)' 'update 2.x -> 3.0 (move to the new folder layout; worlds, backups and settings are kept)' }
    $serverText = Get-SetupText 'zaten kurulu' 'already installed'
    if ($toDownload) { $serverText = Get-SetupText 'minecraft.net''ten indirilecek' 'will be downloaded from minecraft.net' }
    elseif (-not $serverExists) { $serverText = Get-SetupText 'indirilmeyecek (-SkipServerDownload)' 'will not be downloaded (-SkipServerDownload)' }
    $firewallText = Get-SetupText 'denetlenecek (gerekirse yönetici izni istenir)' 'will be checked (administrator permission is requested if needed)'
    if ($SkipFirewall) { $firewallText = Get-SetupText 'atlanacak' 'will be skipped' }
    $shortcutText = Get-SetupText 'masaüstüne oluşturulacak' 'will be created on the desktop'
    if ($SkipShortcuts) { $shortcutText = Get-SetupText 'atlanacak' 'will be skipped' }
    Write-SummaryLine (Get-SetupText 'Klasör' 'Folder') $target
    Write-SummaryLine (Get-SetupText 'İşlem' 'Action') $operation
    Write-SummaryLine (Get-SetupText 'Minecraft sunucusu' 'Minecraft server') $serverText
    Write-SummaryLine (Get-SetupText 'Güvenlik duvarı' 'Firewall') $firewallText
    Write-SummaryLine (Get-SetupText 'Kısayollar' 'Shortcuts') $shortcutText
    if (-not (Read-YesNo (Get-SetupText 'Devam edilsin mi?' 'Continue?') $true)) { Stop-Cancelled (Get-SetupText 'Kurulum yapılmadı; hiçbir değişiklik yapılmadı.' 'Setup was cancelled; nothing was changed.') }
  }

  Write-Step 3 (Get-SetupText 'Uygulama dosyaları' 'App files')
  if ($update) { Assert-NotRunning $target }
  if ($migration) { Invoke-MigrationStep $target $migration }
  if (-not [IO.Directory]::Exists($management)) { [void][IO.Directory]::CreateDirectory($management) }
  if (Stop-Panel $panelExe) { Write-Info (Get-SetupText 'Açık olan panel kapatıldı (sunucuyu etkilemez).' 'The open panel was closed (this does not affect the server).') }
  # Was the app installed before (a folder with only bedrock_server.exe does not count)? The settings defaults depend on it.
  # A migrated 2.x installation counts if it had panel settings (they were converted to management-settings.json).
  $previousApp = [IO.File]::Exists((Join-PathString $management 'common.ps1')) -or
                 ([IO.File]::Exists((Join-PathString $management 'migration\journal.json')) -and [IO.File]::Exists((Join-PathString $management 'management-settings.json')))
  $list = Get-AppFileList
  Copy-AppFiles $management $list
  Write-Ok ((Get-SetupText ($list.Count.ToString() + ' dosya kopyalandı ve doğrulandı: ') ($list.Count.ToString() + ' files copied and verified: ')) + $management)
  Invoke-SettingsStep $management $previousApp ([bool]$script:migrationResult)

  Write-Step 4 (Get-SetupText 'Minecraft sunucusu' 'Minecraft server')
  $downloaded = $false
  if ([IO.File]::Exists($serverExe)) {
    $s = (Get-Item -LiteralPath $serverExe).VersionInfo.FileVersion
    Write-Ok (Get-SetupText ('Zaten kurulu (sürüm ' + $s + '). Güncellemek için panelde Sürüm kartını kullanın.') ('Already installed (version ' + $s + '). To update it, use the Version card in the panel.'))
  } elseif ($SkipServerDownload -or -not $toDownload) {
    # Download only if the license was accepted in step 2.
    Write-SetupWarning (Get-SetupText 'Minecraft sunucusu indirilmedi (-SkipServerDownload). Kurmak için kurulumu bu seçenek olmadan aynı klasörle yeniden çalıştırın.' 'The Minecraft server was not downloaded (-SkipServerDownload). To install it, run setup again with the same folder without this option.')
  } else {
    Write-Info (Get-SetupText 'minecraft.net''ten indiriliyor; internet hızına göre birkaç dakika sürebilir.' 'Downloading from minecraft.net; this can take a few minutes depending on your internet speed.')
    & $PsExe -NoProfile -ExecutionPolicy Bypass -File (Join-PathString $management 'update.ps1') -FirstInstall
    $code = $LASTEXITCODE
    if ($code -ne 0 -or -not [IO.File]::Exists($serverExe)) {
      Stop-WithError (Get-SetupText ('Minecraft sunucusu indirilemedi ya da kurulamadı (çıkış kodu ' + $code + '). Ayrıntılar yukarıda ve ' + (Join-PathString $management 'logs') + ' klasöründe. İnternet bağlantınızı denetleyip kurulumu aynı klasörle yeniden çalıştırın.') `
                  ('Could not download or install the Minecraft server (exit code ' + $code + '). Details are above and in the ' + (Join-PathString $management 'logs') + ' folder. Check your internet connection and run setup again with the same folder.'))
    }
    $downloaded = $true
    Write-Ok ((Get-SetupText 'Minecraft sunucusu kuruldu (sürüm ' 'Minecraft server installed (version ') + (Get-Item -LiteralPath $serverExe).VersionInfo.FileVersion + ').')
  }
  if ($downloaded) {
    $name = Read-ServerName
    try {
      Write-ServerName $management $name
      if ((Get-ServerProperty (Join-PathString $target 'bedrock\server.properties') 'server-name') -ne $name) { throw (Get-SetupText 'server.properties''te değer görünmüyor.' 'the value does not appear in server.properties.') }
      Write-Ok ((Get-SetupText 'Sunucu adı: ' 'Server name: ') + $name)
    } catch {
      Write-SetupWarning (Get-SetupText ('Sunucu adı yazılamadı (' + $_.Exception.Message + '). Panelin "Sunucu ayarları" kartından değiştirebilirsiniz.') `
                   ('Could not write the server name (' + $_.Exception.Message + '). You can change it in the panel''s "Server settings" card.'))
    }
  }

  Write-Step 5 'Panel'
  $build = Join-PathString $management 'src\build.ps1'
  $before = (Get-Date).AddSeconds(-2)
  Write-Info (Get-SetupText 'ServerPanel.exe derleniyor...' 'Building ServerPanel.exe...')
  & $PsExe -NoProfile -ExecutionPolicy Bypass -File $build -Language $script:SetupLanguage
  $code = $LASTEXITCODE
  if ($code -ne 0) {
    Stop-WithError (Get-SetupText ('Panel derlenemedi (build.ps1 çıkış kodu ' + $code + '). Derleyicinin hata satırları yukarıda. Uygulama dosyaları kopyalandı ama panel güncel değil; depoyu yeniden indirip kurulumu tekrarlayın.') `
                ('Could not build the panel (build.ps1 exit code ' + $code + '). The compiler''s error lines are above. The app files were copied but the panel is not up to date; download the repository again and rerun setup.'))
  }
  if (-not [IO.File]::Exists($panelExe) -or [IO.File]::GetLastWriteTime($panelExe) -lt $before) {
    Stop-WithError (Get-SetupText ('Derleme bitti ama ' + $panelExe + ' oluşmadı ya da yenilenmedi.') ('The build finished but ' + $panelExe + ' was not created or not updated.'))
  }
  Write-Ok ((Get-SetupText 'Panel hazır: ' 'Panel ready: ') + $panelExe)

  Write-Step 6 (Get-SetupText 'Güvenlik duvarı' 'Firewall')
  $firewall = Invoke-FirewallStep $target
  if ($script:migrationResult -and $firewall -eq 'notDone' -and (Test-PhoneAccess $management)) { Disable-PhoneAccessAfterMigration $management }
  if ($firewall -eq 'notDone' -or $firewall -eq 'skipped') { Write-LanFirewallWarning $target $firewall }

  Write-Step 7 (Get-SetupText 'Masaüstü kısayolları' 'Desktop shortcuts')
  $shortcut = Get-SetupText 'atlandı' 'skipped'
  $shortcutExists = $false
  if ($SkipShortcuts) {
    Write-Muted (Get-SetupText 'Atlandı (-SkipShortcuts).' 'Skipped (-SkipShortcuts).')
  } else {
    try {
      $desktop = Get-DesktopFolder
      $removed = @(New-Shortcuts $desktop $target)
      $shortcut = (Get-SetupText 'masaüstünde: ' 'on the desktop: ') + ((@('panel', 'start', 'stop') | ForEach-Object { Get-ShortcutName $_ }) -join ', ')
      $shortcutExists = $true
      Write-Ok ((Get-SetupText 'Oluşturuldu: ' 'Created: ') + $desktop)
      if ($removed.Count -gt 0) { Write-Muted ((Get-SetupText 'Yerlerine konan eski kısayollar: ' 'Old shortcuts replaced: ') + ($removed -join ', ')) }
    } catch {
      $shortcut = Get-SetupText 'oluşturulamadı' 'could not be created'
      Write-SetupWarning ((Get-SetupText 'Kısayollar oluşturulamadı: ' 'Could not create the shortcuts: ') + $_.Exception.Message)
    }
  }

  if ($update) {
    try {
      switch (Update-StartupShortcut $target (Test-PhoneAccess $management)) {
        'replaced' { Write-Ok ((Get-SetupText 'Windows açılış kısayolu yenisiyle değiştirildi: ' 'The Windows startup shortcut was replaced by the new one: ') + $MigrationStartupName) }
        'removed'  { Write-Muted (Get-SetupText 'Eski (2.x) Windows açılış kısayolu kaldırıldı (telefondan erişim kapalı).' 'The old (2.x) Windows startup shortcut was removed (phone access is off).') }
      }
    } catch { Write-SetupWarning ((Get-SetupText 'Windows açılış kısayolu güncellenemedi: ' 'Could not update the Windows startup shortcut: ') + $_.Exception.Message) }
  }

  Write-Step 8 (Get-SetupText 'Bitti' 'Done')
  Write-Host ''
  Write-Host ('  ' + (Get-SetupText 'Kurulum tamamlandı.' 'Setup complete.')) -ForegroundColor Green
  $operation = Get-SetupText 'yeni kurulum' 'new installation'
  if ($update) { $operation = Get-SetupText 'güncelleme (dünyalar, yedekler ve ayarlar korundu)' 'update (worlds, backups and settings were kept)' }
  if ($script:migrationResult) { $operation = Get-SetupText 'güncelleme 2.x -> 3.0 (yeni klasör düzeni; dünyalar, yedekler ve ayarlar korundu)' 'update 2.x -> 3.0 (new folder layout; worlds, backups and settings were kept)' }
  $serverText = Get-SetupText 'indirilmedi' 'not downloaded'
  $serverColor = 'Yellow'
  if ([IO.File]::Exists($serverExe)) { $serverText = (Get-SetupText 'sürüm ' 'version ') + (Get-Item -LiteralPath $serverExe).VersionInfo.FileVersion; $serverColor = '' }
  $firewallColor = ''
  if ($firewall -ne 'ready') { $firewallColor = 'Yellow' }
  Write-SummaryLine (Get-SetupText 'Klasör' 'Folder') $target
  Write-SummaryLine (Get-SetupText 'İşlem' 'Action') $operation
  Write-SummaryLine (Get-SetupText 'Minecraft sunucusu' 'Minecraft server') $serverText $serverColor
  Write-SummaryLine 'Panel' ($PanelUrl + (Get-SetupText ' (telefondan açmak için: panel > Telefondan erişim)' ' (to open it from phones: panel > Phone access)'))
  if ($script:panelLanguage) { Write-SummaryLine (Get-SetupText 'Panel dili' 'Panel language') (Get-LanguageName $script:panelLanguage) }
  Write-SummaryLine (Get-SetupText 'Güvenlik duvarı' 'Firewall') (Get-FirewallResultText $firewall) $firewallColor
  Write-SummaryLine (Get-SetupText 'Kısayollar' 'Shortcuts') $shortcut
  if ($script:migrationResult) { Write-MigrationSummary $target }
  Write-Host ''
  Write-Info (Get-SetupText ('Sunucuyu masaüstündeki "' + (Get-ShortcutName 'start') + '" kısayoluyla ya da panelden başlatın.') ('Start the server with the "' + (Get-ShortcutName 'start') + '" shortcut on the desktop or from the panel.'))
  Write-Info (Get-SetupText 'Telefonlardan (aynı Wi-Fi ağında): Minecraft > Oyna > Arkadaşlar > LAN Oyunları,' 'From phones (on the same Wi-Fi network): Minecraft > Play > Friends > LAN Games,')
  $ips = Get-LocalIPs   # returns an array (may be empty); do not wrap it in @() again
  $address = Get-SetupText 'panelde yazan IP adresi' 'the IP address shown in the panel'
  if ($ips.Count -gt 0) { $address = $ips -join (Get-SetupText ' ya da ' ' or ') }
  Write-Info (Get-SetupText ('ya da Sunucular > Sunucu Ekle: adres ' + $address + ', bağlantı noktası 19132.') ('or Servers > Add Server: address ' + $address + ', port 19132.'))
  if ($firewall -ne 'skipped' -and -not $script:serverRulesOk) {
    Write-Muted (Get-SetupText 'İlk başlatmada Windows güvenlik duvarı sorarsa "Özel ağlar"ı işaretleyip "Erişime izin ver"i seçin.' 'If Windows Firewall asks on the first start, tick "Private networks" and choose "Allow access".')
  }
  if ($script:warnings.Count -gt 0) {
    Write-Host ''
    Write-Host ('  ' + (Get-SetupText 'Dikkat edilmesi gerekenler:' 'Things to check:')) -ForegroundColor Yellow
    foreach ($u in $script:warnings) { Write-Host ('   - ' + $u) -ForegroundColor Yellow }
  }
  $phone = ($update -and (Test-PhoneAccess $management))
  if ((-not $Silent -or $phone) -and (Test-Administrator)) {
    # A panel started from here would inherit this window's administrator rights, and the server, playit and other
    # processes it starts would run as administrator too. So it is not opened from here; the user opens it normally.
    Write-Host ''
    $how = Get-SetupText ('masaüstündeki "' + (Get-ShortcutName 'panel') + '" kısayoluyla') ('with the "' + (Get-ShortcutName 'panel') + '" shortcut on the desktop')
    if (-not $shortcutExists) { $how = Get-SetupText ($panelExe + ' dosyasına çift tıklayarak') ('by double-clicking ' + $panelExe) }
    Write-Info (Get-SetupText ('Kurulum yönetici olarak çalıştığı için panel buradan açılmadı. Paneli ' + $how + ' açın.') ('Setup is running as administrator, so the panel was not opened from here. Open the panel ' + $how + '.'))
    if ($phone) { Write-SetupWarning (Get-SetupText 'Telefondan erişim açık; telefonların panele bağlanabilmesi için paneli bu şekilde bir kez açın.' 'Phone access is on; open the panel this way once so that phones can connect to it.') }
    Wait-Enter (Get-SetupText 'Pencereyi kapatmak için Enter''a basın' 'Press Enter to close this window')
  } elseif (-not $Silent) {
    Write-Host ''
    if (Read-YesNo (Get-SetupText 'Panel şimdi açılsın mı?' 'Open the panel now?') $true) {
      try { Start-PanelProcess $panelExe $management '' }
      catch { Write-SetupWarning ((Get-SetupText 'Panel açılamadı: ' 'Could not open the panel: ') + $_.Exception.Message) ; Wait-Enter (Get-SetupText 'Kapatmak için Enter''a basın' 'Press Enter to close') }
    } else {
      if ($phone) { Start-PanelInBackground $panelExe $management }
      Wait-Enter (Get-SetupText 'Pencereyi kapatmak için Enter''a basın' 'Press Enter to close this window')
    }
  } elseif ($phone) {
    Start-PanelInBackground $panelExe $management
  }
}

# The 2.x -> 3.0 migration (functions only); read from the downloaded app folder, it is not installed yet.
$MigrationScript = [IO.Path]::Combine($SourceDir, 'migrate.ps1')
if ([IO.File]::Exists($MigrationScript)) { . $MigrationScript }

# For tests: when the file is dot-sourced (". .\setup.ps1") only the functions are defined and setup does not run.
if ($MyInvocation.InvocationName -eq '.') { return }

# For the messages before the language prompt: -Language or the Windows language.
if ($Language) { $script:SetupLanguage = $Language.ToLowerInvariant() } else { $script:SetupLanguage = Get-DefaultLanguage }

# If started outside 64-bit Windows PowerShell 5.1 (PowerShell 7 or 32-bit), restart in it.
if ($PSVersionTable.PSEdition -eq 'Core' -or -not [Environment]::Is64BitProcess) {
  if (-not [Environment]::Is64BitOperatingSystem) {
    Write-Host (Get-SetupText 'HATA: Minecraft sunucusu 64 bit Windows gerektirir; bu bilgisayarda 32 bit Windows var.' 'ERROR: The Minecraft server requires 64-bit Windows; this computer has 32-bit Windows.') -ForegroundColor Red
    exit 1
  }
  $ps = $PsExe
  if (-not [Environment]::Is64BitProcess) { $ps = [IO.Path]::Combine($env:SystemRoot, 'Sysnative\WindowsPowerShell\v1.0\powershell.exe') }
  $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
  foreach ($a in $PSBoundParameters.GetEnumerator()) {
    if ($a.Value -is [System.Management.Automation.SwitchParameter]) {
      if ($a.Value.IsPresent) { $arguments += ('-' + $a.Key) }
    } else {
      $v = [string]$a.Value
      if ($v -match '\s' -and $v.EndsWith('\')) { $v = $v.TrimEnd('\') }   # keep "...\" from turning into an escaped quote
      $arguments += ('-' + $a.Key)
      $arguments += $v
    }
  }
  & $ps @arguments
  exit $LASTEXITCODE
}
if ($PSVersionTable.PSVersion.Major -lt 5) {
  Write-Host (Get-SetupText 'HATA: Windows PowerShell 5.1 gerekir (Windows 10 ve 11 ile birlikte gelir).' 'ERROR: Windows PowerShell 5.1 is required (it comes with Windows 10 and 11).') -ForegroundColor Red
  exit 1
}

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$exitCode = 0
try {
  Select-SetupLanguage
  try { $Host.UI.RawUI.WindowTitle = $ProductName + ' - ' + (Get-SetupText 'Kurulum' 'Setup') } catch { }
  Invoke-Setup
} catch [System.OperationCanceledException] {
  Write-Host ''
  Write-Host ((Get-SetupText 'İPTAL: ' 'CANCELLED: ') + $_.Exception.Message) -ForegroundColor Yellow
  $exitCode = 1
} catch [System.ApplicationException] {
  Write-Host ''
  Write-Host ((Get-SetupText 'HATA: ' 'ERROR: ') + $_.Exception.Message) -ForegroundColor Red
  $exitCode = 1
} catch {
  Write-Host ''
  Write-Host ((Get-SetupText 'HATA: ' 'ERROR: ') + $_.Exception.Message + (Get-SetupText ' (setup.ps1 satır ' ' (setup.ps1 line ') + $_.InvocationInfo.ScriptLineNumber + ')') -ForegroundColor Red
  $exitCode = 1
}
exit $exitCode

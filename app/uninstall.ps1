# Minecraft Server Panel - uninstall.
#
# Run it with Uninstall.cmd in the install folder (or: powershell -ExecutionPolicy Bypass -File <install>\app\uninstall.ps1).
# It never stops anything: if the server, its manager, an update, a restore, an online play setup step or the panel is
# running, it refuses and changes nothing. Otherwise it shows what will be removed, asks for confirmation and removes:
#   - this installation's firewall rules (one administrator prompt): only rules whose program is inside this install
#     folder and that are in the app's firewall group, in the 2.x group or in no group (rules in other groups are kept),
#   - this installation's desktop and Startup shortcuts (found by their target, whatever their name),
#   - %LOCALAPPDATA%\MinecraftServerPanel (online play data),
#   - the app folder (app\: panel, scripts, settings, logs, player history) and Uninstall.cmd.
# WORLDS AND BACKUPS ARE KEPT: the whole bedrock\ folder (server, bedrock\worlds, bedrock\backups) and java\ stay. They
# are removed only with -RemoveWorlds AND after a second question that names the folders.
#
# Options:
#   -Silent         Asks nothing and does not wait at the end (for tests and scripts). Cannot be combined with -RemoveWorlds.
#   -RemoveWorlds   Also removes bedrock\ (server, worlds, backups) and java\, after a second, explicit question.
#   -FromCmd        Set by Uninstall.cmd, which then removes itself (otherwise this script removes Uninstall.cmd).
[CmdletBinding()]
param(
  [switch]$Silent,
  [switch]$RemoveWorlds,
  [switch]$FromCmd
)

# If this file was not read as UTF-8 (with BOM) the Turkish texts are garbled; stop right away with an ASCII message.
if ('ğ'.Length -ne 1) {
  Write-Host 'HATA: uninstall.ps1 bozuk okundu (UTF-8 BOM eksik).' -ForegroundColor Red
  Write-Host 'ERROR: uninstall.ps1 was read incorrectly (UTF-8 BOM missing).' -ForegroundColor Red
  exit 1
}

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$FirewallGroup       = 'Minecraft Server Panel'      # same as setup.ps1 and the panel
$LegacyFirewallGroup = 'Minecraft Sunucu Paneli'   # 2.x group (app\migrate.ps1 $MigrationLegacyFirewallGroup)
$DataFolderName      = 'MinecraftServerPanel'        # %LOCALAPPDATA%\MinecraftServerPanel (common.ps1 $InternetDataDir is its playit subfolder)
$PsExe               = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')

# The language is read once at the start (the settings file is removed with app\).
$script:UninstallLanguage = 'tr'
function Get-UninstallText([string]$tr, [string]$en) {
  if ($script:UninstallLanguage -ceq 'en') { return $en }
  return $tr
}

function Write-Info([string]$m) { Write-Host ('  ' + $m) }
function Write-Muted([string]$m) { Write-Host ('  ' + $m) -ForegroundColor DarkGray }
function Write-Ok([string]$m) { Write-Host ('  ' + $m) -ForegroundColor Green }
function Write-Warn([string]$m) { Write-Host ('  ' + $m) -ForegroundColor Yellow }

# Folders (functions so that tests can point them at scratch folders).
function Get-DesktopFolder { [Environment]::GetFolderPath('Desktop') }
function Get-StartupFolder { [Environment]::GetFolderPath('Startup') }
function Get-DataFolder { [IO.Path]::Combine($LocalAppData, $DataFolderName) }

# $true if $path is the $parent folder itself or inside it (case-insensitive, no wildcards).
function Test-PathUnder([string]$path, [string]$parent) {
  if (-not $path -or -not $parent) { return $false }
  try { $path = [IO.Path]::GetFullPath($path); $parent = [IO.Path]::GetFullPath($parent) } catch { return $false }
  $u = $parent.TrimEnd('\')
  if ([string]::Equals($path.TrimEnd('\'), $u, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  return $path.StartsWith($u + '\', [StringComparison]::OrdinalIgnoreCase)
}

# Yes/no question; empty answer = No. Answers in either language are accepted.
function Read-YesNo([string]$question) {
  for ($i = 0; $i -lt 10; $i++) {
    $c = Read-Host ('  ' + $question + ' ' + (Get-UninstallText '(e/H)' '(y/N)'))
    if ($null -eq $c) { return $false }
    $c = $c.Trim().ToLowerInvariant()
    if ($c -eq '') { return $false }
    if (@('e', 'evet', 'y', 'yes') -contains $c) { return $true }
    if (@('h', 'hayır', 'hayir', 'n', 'no') -contains $c) { return $false }
    Write-Warn (Get-UninstallText 'Lütfen E (evet) ya da H (hayır) yazın.' 'Please type Y (yes) or N (no).')
  }
  return $false
}

# ---------------------------------------------------------------- What is running

function Test-InternetSetupRunning {
  $m = $null
  try {
    if ([Threading.Mutex]::TryOpenExisting($InternetMutexName, [ref]$m)) { $m.Dispose(); return $true }
  } catch [System.UnauthorizedAccessException] { return $true }
  return $false
}

# This installation's processes named $name whose file is exactly $path.
function Get-InstallProcesses([string]$name, [string]$path) {
  @(Get-Process -Name $name -ErrorAction SilentlyContinue | Where-Object {
      $p = $null
      try { $p = $_.Path } catch { }
      $p -and [string]::Equals($p, $path, [StringComparison]::OrdinalIgnoreCase)
    })
}

# Texts of everything that blocks the uninstall (empty: nothing is running). Uses the same mutexes and process checks as
# setup and the scripts; nothing is stopped.
function Get-RunningProblems {
  $l = New-Object System.Collections.Generic.List[string]
  if ((Test-HostRunning) -or @(Get-ServerProcesses).Count -gt 0) {
    $l.Add((Get-UninstallText 'Minecraft sunucusu çalışıyor: önce panelden ya da "Sunucuyu Kapat" kısayoluyla kapatın.' 'The Minecraft server is running: stop it first from the panel or with the "Stop Server" shortcut.'))
  }
  if ((Test-UpdateRunning) -or (Test-AutoUpdateRunning)) { $l.Add((Get-UninstallText 'Minecraft sunucusu güncelleniyor: güncelleme bitince yeniden deneyin.' 'The Minecraft server is being updated: try again when the update has finished.')) }
  if (Test-MaintenanceRunning) { $l.Add((Get-UninstallText 'Bir yedek geri yükleniyor: bitince yeniden deneyin.' 'A backup is being restored: try again when it has finished.')) }
  if (Test-AppUpdateRunning) { $l.Add((Get-UninstallText 'Sunucu Paneli güncelleniyor: bitince yeniden deneyin.' 'The Server Panel is being updated: try again when it has finished.')) }
  if ((Test-InternetSetupRunning) -or @(Get-PlayitProcesses).Count -gt 0) {
    $l.Add((Get-UninstallText 'İnternetten katılım (playit) çalışıyor: bitmesini bekleyin ya da sunucuyu kapatın.' 'Online play (playit) is running: wait for it to finish or stop the server.'))
  }
  if ((Test-PanelRunning) -or @(Get-InstallProcesses 'ServerPanel' $PanelExe).Count -gt 0) {
    $l.Add((Get-UninstallText 'Sunucu Paneli açık: panelde Telefondan erişim açıksa kapatın, panel penceresini kapatın ve panelin kendiliğinden kapanması için yaklaşık 10 dakika bekleyin (ya da Görev Yöneticisi > Ayrıntılar''da ServerPanel.exe''yi sonlandırın).' `
                               'The Server Panel is open: turn off Phone access in the panel if it is on, close the panel window and wait about 10 minutes for the panel to exit on its own (or end ServerPanel.exe on the Details tab of Task Manager).'))
  }
  $l.ToArray()
}

# ---------------------------------------------------------------- Shortcuts

# Can the file name be written in the system ANSI code page? WScript.Shell opens shortcuts under that code page: on an
# English Windows "Sunucuyu Başlat.lnk" would be opened as "Sunucuyu Baslat.lnk".
function Test-AnsiFileName([string]$path) {
  $e = [Text.Encoding]::GetEncoding([Text.Encoding]::Default.CodePage, (New-Object Text.EncoderExceptionFallback), (New-Object Text.DecoderExceptionFallback))
  try { [void]$e.GetBytes([IO.Path]::GetFileName($path)); return $true } catch { return $false }
}

# Target and arguments of a shortcut. Throws if it cannot be read.
function Read-ShortcutTarget($sh, [string]$path) {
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

# Does a shortcut belong to this installation? Its target is inside the install folder, or it starts powershell.exe with
# a script inside the install folder (Start Server / Stop Server).
function Test-ShortcutBelongs($o, [string]$root) {
  if (-not $o -or -not $o.Target) { return $false }
  if (Test-PathUnder $o.Target $root) { return $true }
  $leaf = [IO.Path]::GetFileName($o.Target)
  if ($leaf -ine 'powershell.exe' -and $leaf -ine 'pwsh.exe') { return $false }
  foreach ($m in [regex]::Matches([string]$o.Arg, '(?i)-File\s+(?:"([^"]+)"|(\S+))')) {
    $f = $m.Groups[1].Value
    if (-not $f) { $f = $m.Groups[2].Value }
    if (Test-PathUnder $f $root) { return $true }
  }
  return $false
}

# This installation's shortcuts (*.lnk) in a folder (full paths).
function Get-InstallShortcuts([string]$folder, [string]$root) {
  $l = New-Object System.Collections.Generic.List[string]
  if (-not $folder -or -not [IO.Directory]::Exists($folder)) { return $l.ToArray() }
  $sh = New-Object -ComObject WScript.Shell
  try {
    foreach ($f in @([IO.Directory]::GetFiles($folder, '*.lnk'))) {
      if ([IO.Path]::GetExtension($f) -ine '.lnk') { continue }
      $o = $null
      try { $o = Read-ShortcutTarget $sh $f } catch { continue }
      if (Test-ShortcutBelongs $o $root) { $l.Add($f) }
    }
  } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
  $l.ToArray()
}

# ---------------------------------------------------------------- Firewall

# Does a rule in this group count as this app's? The app's group, the 2.x group, or no group.
function Test-OwnFirewallGroup([string]$group) {
  return (-not $group -or $group -ceq $FirewallGroup -or $group -ceq $LegacyFirewallGroup)
}

# This installation's firewall rules (read-only; needs no administrator rights): rules whose program is inside the install
# folder and whose group is the app's, the 2.x one or none. Each: @{ Id; Name; Group; Program }.
function Get-InstallFirewallRules([string]$root) {
  $l = New-Object System.Collections.Generic.List[object]
  $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
  foreach ($f in @(Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue)) {
    $program = [string]$f.Program
    if (-not $program -or $program -eq 'Any' -or $program -eq 'System') { continue }
    $program = [Environment]::ExpandEnvironmentVariables($program)
    if (-not (Test-PathUnder $program $root)) { continue }
    foreach ($r in @($f | Get-NetFirewallRule -ErrorAction SilentlyContinue)) {
      if (-not (Test-OwnFirewallGroup ([string]$r.Group)) -or -not $seen.Add([string]$r.Name)) { continue }
      $l.Add(@{ Id = [string]$r.Name; Name = [string]$r.DisplayName; Group = [string]$r.Group; Program = $program })
    }
  }
  $l.ToArray()
}

# For the script that runs as administrator: text values are embedded as Base64 (no quoting/special-character issues).
function ConvertTo-Base64Expression([string]$s) {
  '([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(''' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) + ''')))'
}

# The script run as administrator: removes the given rules by id, each only if (checked again there) its program is still
# inside the install folder and its group is the app's, the 2.x one or none. Result lines: 'removed <id>', 'ERROR: ...'.
function Get-FirewallRemovalScript([string[]]$ids, [string]$root, [string]$resultFile) {
  $s = New-Object System.Collections.Generic.List[string]
  $s.Add('$ErrorActionPreference = ''Stop''')
  $s.Add('$root = ' + (ConvertTo-Base64Expression ($root.TrimEnd('\'))))
  $s.Add('$groups = @(' + (ConvertTo-Base64Expression $FirewallGroup) + ', ' + (ConvertTo-Base64Expression $LegacyFirewallGroup) + ')')
  $s.Add('$resultFile = ' + (ConvertTo-Base64Expression $resultFile))
  $s.Add('$messages = New-Object System.Collections.Generic.List[string]')
  $s.Add('$code = 0')
  foreach ($id in @($ids)) {
    $s.Add('try {')
    $s.Add('  $id = ' + (ConvertTo-Base64Expression $id))
    $s.Add('  $r = @(Get-NetFirewallRule -Name $id -ErrorAction SilentlyContinue)')
    $s.Add('  if ($r.Count -eq 1) {')
    $s.Add('    $p = [IO.Path]::GetFullPath([Environment]::ExpandEnvironmentVariables([string]($r[0] | Get-NetFirewallApplicationFilter).Program))')
    $s.Add('    $g = [string]$r[0].Group')
    $s.Add('    if ($p.StartsWith($root + ''\'', [StringComparison]::OrdinalIgnoreCase) -and (-not $g -or $groups -ccontains $g)) { $r[0] | Remove-NetFirewallRule; $messages.Add(''removed '' + $id) }')
    $s.Add('  }')
    $s.Add('} catch { $code = 1; $messages.Add(''ERROR: '' + $_.Exception.Message) }')
  }
  $s.Add('try { [IO.File]::WriteAllLines($resultFile, $messages.ToArray(), (New-Object Text.UTF8Encoding($false))) } catch { }')
  $s.Add('exit $code')
  return ($s -join "`r`n")
}

# Removes the rules with a single administrator (UAC) prompt. Returns @{ Started; Removed (ids); Errors; Error }.
function Invoke-FirewallRemoval($rules, [string]$root) {
  $resultFile = [IO.Path]::Combine([IO.Path]::GetTempPath(), 'msp-uninstall-' + [Guid]::NewGuid().ToString('N') + '.txt')
  $ids = @($rules | ForEach-Object { [string]$_.Id })
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes((Get-FirewallRemovalScript $ids $root $resultFile)))
  $result = @{ Started = $false; Removed = @(); Errors = @(); Error = $null }
  try {
    $p = Start-Process -FilePath $PsExe -ArgumentList @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded) -Verb RunAs -WindowStyle Hidden -WorkingDirectory $env:SystemRoot -PassThru
  } catch {
    $result.Error = $_.Exception.Message
    return $result
  }
  $result.Started = $true
  try { [void]$p.Handle } catch { }
  if (-not $p.WaitForExit(180000)) { $result.Error = Get-UninstallText 'yönetici işlemi 3 dakikada bitmedi' 'the elevated step did not finish within 3 minutes' }
  if ([IO.File]::Exists($resultFile)) {
    $lines = @()
    try { $lines = @([IO.File]::ReadAllLines($resultFile, [Text.Encoding]::UTF8)) } catch { }
    Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
    $result.Removed = @($lines | Where-Object { $_ -like 'removed *' } | ForEach-Object { $_.Substring(8) })
    $result.Errors = @($lines | Where-Object { $_ -like 'ERROR:*' } | ForEach-Object { $_.Substring(6).Trim() })
  }
  return $result
}

# ---------------------------------------------------------------- Removing folders and files

# Deletes a folder tree (or file) that must be inside one of the allowed folders. Returns $null or the error text.
function Remove-Path([string]$path, [string[]]$allowedParents) {
  $ok = $false
  foreach ($a in $allowedParents) { if ((Test-PathUnder $path $a) -and -not [string]::Equals(([IO.Path]::GetFullPath($path)).TrimEnd('\'), ([IO.Path]::GetFullPath($a)).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) { $ok = $true } }
  if (-not $ok) { throw ('SAFETY: refusing to delete ' + $path) }
  try {
    if ([IO.Directory]::Exists($path)) { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop }
    elseif ([IO.File]::Exists($path)) { Remove-Item -LiteralPath $path -Force -ErrorAction Stop }
    if ([IO.Directory]::Exists($path) -or [IO.File]::Exists($path)) { return (Get-UninstallText 'tamamen silinemedi' 'could not be removed completely') }
    return $null
  } catch { return $_.Exception.Message }
}

# ---------------------------------------------------------------- Main flow

# Returns the exit code: 0 = uninstalled (warnings are listed), 1 = refused, cancelled or failed before anything changed.
# Cloud accounts (Google Drive, OneDrive): before the data folder with the encrypted sign-ins is removed, the panel signs out
# (ServerPanel.exe --cloud-signout-all; Google's access is revoked, Microsoft has no revocation). Waited for at most 15 seconds, best effort.
# $null: nothing to do (no sign-in); otherwise @{ Done; Error }.
function Invoke-CloudSignOutAll([string]$app, [string]$cloudDir) {
  if (-not [IO.Directory]::Exists($cloudDir) -or @([IO.Directory]::GetFiles($cloudDir, '*.token')).Count -eq 0) { return $null }
  $exe = [IO.Path]::Combine($app, 'ServerPanel.exe')
  if (-not [IO.File]::Exists($exe)) { return @{ Done = $false; Error = 'ServerPanel.exe' } }
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo($exe, ('--cloud-signout-all --data "' + $cloudDir + '"'))
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    if (-not $p.WaitForExit(15000)) { return @{ Done = $false; Error = 'timeout' } }   # never stopped (its own network timeouts end it)
    if ($p.ExitCode -ne 0) { return @{ Done = $false; Error = ('exit ' + $p.ExitCode) } }
    return @{ Done = $true; Error = $null }
  } catch { return @{ Done = $false; Error = $_.Exception.Message } }
}

function Invoke-Uninstall {
  $root = $RootDir
  $app = $AppDir
  $bedrock = $BedrockDir
  $java = [IO.Path]::Combine($root, 'java')
  $worlds = $WorldsDir
  $backups = $BackupsDir
  $cmdFile = [IO.Path]::Combine($root, 'Uninstall.cmd')
  $script:UninstallLanguage = Get-CurrentLanguage

  Write-Host (Get-UninstallText '=== Minecraft Server Panel (Sunucu Paneli): kaldırma ===' '=== Minecraft Server Panel: uninstall ===') -ForegroundColor Green
  Write-Info ((Get-UninstallText 'Kurulum klasörü: ' 'Install folder: ') + $root)

  # This script must be inside <root>\app of a real installation, never at a drive root.
  if ([IO.Path]::GetPathRoot($root).TrimEnd('\') -ieq $root.TrimEnd('\') -or -not [IO.File]::Exists([IO.Path]::Combine($app, 'common.ps1'))) {
    Write-Host ('  ' + (Get-UninstallText 'HATA: bu klasör bir Minecraft Server Panel kurulumu gibi görünmüyor; hiçbir şey değiştirilmedi.' 'ERROR: this folder does not look like a Minecraft Server Panel installation; nothing was changed.')) -ForegroundColor Red
    return 1
  }
  if ($Silent -and $RemoveWorlds) {
    Write-Host ('  ' + (Get-UninstallText 'HATA: -RemoveWorlds, dünyaları silmeden önce açıkça sorar; -Silent ile birlikte kullanılamaz. Hiçbir şey değiştirilmedi.' 'ERROR: -RemoveWorlds asks explicitly before deleting worlds, so it cannot be combined with -Silent. Nothing was changed.')) -ForegroundColor Red
    return 1
  }
  $problems = @(Get-RunningProblems)
  if ($problems.Count -gt 0) {
    Write-Host ('  ' + (Get-UninstallText 'Kaldırma yapılmadı; hiçbir şey değiştirilmedi ve hiçbir şey durdurulmadı:' 'Nothing was uninstalled; nothing was changed and nothing was stopped:')) -ForegroundColor Red
    foreach ($p in $problems) { Write-Host ('   - ' + $p) -ForegroundColor Red }
    return 1
  }

  # What will be removed.
  $rules = @()
  $rulesError = $null
  try { $rules = @(Get-InstallFirewallRules $root) } catch { $rulesError = $_.Exception.Message }
  $shortcuts = @(@(Get-InstallShortcuts (Get-DesktopFolder) $root) + @(Get-InstallShortcuts (Get-StartupFolder) $root))
  $data = Get-DataFolder
  $dataExists = [IO.Directory]::Exists($data)
  $cloudDir = [IO.Path]::Combine($data, 'cloud')
  $cloudSignedIn = [IO.Directory]::Exists($cloudDir) -and @([IO.Directory]::GetFiles($cloudDir, '*.token')).Count -gt 0
  $javaExists = [IO.Directory]::Exists($java)
  $bedrockExists = [IO.Directory]::Exists($bedrock)

  Write-Host ''
  Write-Info (Get-UninstallText 'Şunlar kaldırılacak:' 'The following will be removed:')
  if ($rulesError) { Write-Info ('  - ' + (Get-UninstallText 'güvenlik duvarı kuralları okunamadı (' 'the firewall rules could not be read (') + $rulesError + (Get-UninstallText '); onlar elle silinmeli' '); remove them by hand')) }
  elseif ($rules.Count -gt 0) {
    Write-Info ('  - ' + ((Get-UninstallText 'bu kurulumun {0} güvenlik duvarı kuralı (yönetici izni bir kez istenir): ' 'this installation''s {0} firewall rules (administrator permission is asked once): ') -f $rules.Count) +
                ((@($rules | ForEach-Object { $_.Name }) | Sort-Object -Unique) -join ', '))
  } else { Write-Info ('  - ' + (Get-UninstallText 'güvenlik duvarı kuralı yok' 'no firewall rules found')) }
  if ($shortcuts.Count -gt 0) { Write-Info ('  - ' + (Get-UninstallText 'kısayollar: ' 'shortcuts: ') + ((@($shortcuts | ForEach-Object { [IO.Path]::GetFileNameWithoutExtension($_) })) -join ', ')) }
  else { Write-Info ('  - ' + (Get-UninstallText 'kısayol yok' 'no shortcuts found')) }
  if ($dataExists) { Write-Info ('  - ' + $data + (Get-UninstallText ' (internetten katılım verileri; playit.gg hesabınızdaki bu bilgisayarın kaydını playit.gg sitesinden ayrıca silebilirsiniz)' ' (online play data; you can also remove this computer from your playit.gg account on the playit.gg website)')) }
  if ($cloudSignedIn) { Write-Info ('  - ' + (Get-UninstallText 'bulut hesaplarındaki oturum (Google Drive / OneDrive); buluta yüklenmiş yedekler orada kalır' 'the cloud account sign-ins (Google Drive / OneDrive); backups already uploaded stay in the cloud')) }
  Write-Info ('  - ' + $app + (Get-UninstallText ' (panel, ayarlar, kayıtlar, oyuncu geçmişi)' ' (panel, settings, logs, player history)'))
  if ([IO.File]::Exists($cmdFile)) { Write-Info ('  - ' + $cmdFile) }
  Write-Host ''
  if ($RemoveWorlds) {
    Write-Warn (Get-UninstallText '-RemoveWorlds verildi: dünyalar ve yedekler de silinebilir; bunun için ayrıca sorulacak.' '-RemoveWorlds was given: worlds and backups may be deleted too; you will be asked separately.')
  } else {
    Write-Ok (Get-UninstallText 'Korunacaklar (silinmez):' 'Kept (not deleted):')
    if ($bedrockExists) { Write-Ok ('  - ' + $bedrock + (Get-UninstallText ' (Minecraft sunucusu, dünyalar: ' ' (Minecraft server, worlds: ') + $worlds + (Get-UninstallText ', yedekler: ' ', backups: ') + $backups + ')') }
    if ($javaExists) { Write-Ok ('  - ' + $java) }
  }

  if (-not $Silent) {
    if (-not (Read-YesNo (Get-UninstallText 'Kaldırılsın mı?' 'Uninstall?'))) {
      Write-Warn (Get-UninstallText 'İptal edildi; hiçbir şey değiştirilmedi.' 'Cancelled; nothing was changed.')
      return 1
    }
  }
  $deleteWorlds = $false
  if ($RemoveWorlds -and ($bedrockExists -or $javaExists)) {
    Write-Host ''
    Write-Host ('  ' + (Get-UninstallText 'DİKKAT: şu klasörler KALICI olarak silinecek (geri alınamaz):' 'WARNING: the following folders will be deleted PERMANENTLY (this cannot be undone):')) -ForegroundColor Red
    if ([IO.Directory]::Exists($worlds)) { Write-Host ('   - ' + $worlds + (Get-UninstallText ' (dünyalar)' ' (worlds)')) -ForegroundColor Red }
    if ([IO.Directory]::Exists($backups)) { Write-Host ('   - ' + $backups + (Get-UninstallText ' (yedekler)' ' (backups)')) -ForegroundColor Red }
    if ($bedrockExists) { Write-Host ('   - ' + $bedrock + (Get-UninstallText ' (Minecraft sunucusu ve ayarları, geri kalan her şey)' ' (Minecraft server and its settings, everything else)')) -ForegroundColor Red }
    if ($javaExists) { Write-Host ('   - ' + $java) -ForegroundColor Red }
    $word = Get-UninstallText 'sil' 'delete'
    $c = Read-Host ('  ' + ((Get-UninstallText 'Dünyaları ve yedekleri de silmek için "{0}" yazın (başka her yanıt onları korur)' 'To delete the worlds and backups too, type "{0}" (any other answer keeps them)') -f $word))
    if ($null -ne $c -and @('sil', 'delete') -contains $c.Trim().ToLowerInvariant()) { $deleteWorlds = $true }
    else { Write-Ok (Get-UninstallText 'Dünyalar ve yedekler korunacak.' 'The worlds and backups will be kept.') }
  }

  $removed = New-Object System.Collections.Generic.List[string]
  $kept = New-Object System.Collections.Generic.List[string]
  $warnings = New-Object System.Collections.Generic.List[string]
  Write-Host ''

  # 1. Firewall rules (one administrator prompt).
  if ($rules.Count -gt 0) {
    Write-Info (Get-UninstallText 'Güvenlik duvarı kuralları için Windows bir izin penceresi gösterecek; "Evet"e tıklayın.' 'Windows will show a permission prompt for the firewall rules; click "Yes".')
    $r = Invoke-FirewallRemoval $rules $root
    if (-not $r.Started) {
      $warnings.Add((Get-UninstallText ('Yönetici izni verilmedi; güvenlik duvarı kuralları silinmedi (' + $r.Error + '). Yönetici olarak açılan PowerShell''de: Remove-NetFirewallRule -Group ''' + $FirewallGroup + '''') `
                                       ('Administrator permission was not given; the firewall rules were not removed (' + $r.Error + '). In PowerShell run as administrator: Remove-NetFirewallRule -Group ''' + $FirewallGroup + '''')))
    } else {
      foreach ($e in $r.Errors) { $warnings.Add((Get-UninstallText 'Güvenlik duvarı: HATA: ' 'Firewall: ERROR: ') + $e) }
      if ($r.Error) { $warnings.Add((Get-UninstallText 'Güvenlik duvarı: ' 'Firewall: ') + $r.Error) }
      $removed.Add(((Get-UninstallText '{0} güvenlik duvarı kuralı' '{0} firewall rules') -f @($r.Removed).Count))
      if (@($r.Removed).Count -lt $rules.Count) { $warnings.Add(((Get-UninstallText '{0} güvenlik duvarı kuralı silinemedi.' '{0} firewall rules could not be removed.') -f ($rules.Count - @($r.Removed).Count))) }
    }
  }
  if ($rulesError) { $warnings.Add((Get-UninstallText ('Güvenlik duvarı kuralları okunamadı; yönetici olarak açılan PowerShell''de: Remove-NetFirewallRule -Group ''' + $FirewallGroup + '''') ('The firewall rules could not be read; in PowerShell run as administrator: Remove-NetFirewallRule -Group ''' + $FirewallGroup + ''''))) }

  # 2. Shortcuts.
  foreach ($k in $shortcuts) {
    try { [IO.File]::Delete($k); $removed.Add($k) }
    catch { $warnings.Add((Get-UninstallText 'Kısayol silinemedi: ' 'Could not remove a shortcut: ') + $k + ' (' + $_.Exception.Message + ')') }
  }

  # 3. %LOCALAPPDATA%\MinecraftServerPanel (cloud sign-ins first, while the panel program still exists).
  if ($cloudSignedIn) {
    $c = Invoke-CloudSignOutAll $app $cloudDir
    if ($c -and $c.Done) { $removed.Add((Get-UninstallText 'bulut hesaplarındaki oturum (yüklenmiş yedekler bulutta kalır)' 'the cloud account sign-ins (uploaded backups stay in the cloud)')) }
    elseif ($c) {
      $warnings.Add((Get-UninstallText ('Bulut hesaplarından çıkış tamamlanamadı (' + $c.Error + '); bu bilgisayardaki oturum yine de silinir. Erişimi tamamen kaldırmak için: Google Hesabı > Güvenlik > Üçüncü taraf uygulamalar; Microsoft hesabı: https://account.live.com/consent/Manage') `
                                       ('Signing out of the cloud accounts did not finish (' + $c.Error + '); the sign-in on this computer is deleted anyway. To remove the access completely: Google Account > Security > Third-party apps; Microsoft account: https://account.live.com/consent/Manage')))
    }
  }
  if ($dataExists) {
    $e = Remove-Path $data @([IO.Path]::GetDirectoryName($data))
    if ($e) { $warnings.Add((Get-UninstallText 'Silinemedi: ' 'Could not remove: ') + $data + ' (' + $e + ')') } else { $removed.Add($data) }
  }

  # 4. Worlds, backups and the server (only after the second confirmation).
  if ($deleteWorlds) {
    foreach ($k in @($bedrock, $java)) {
      if (-not [IO.Directory]::Exists($k)) { continue }
      $e = Remove-Path $k @($root)
      if ($e) { $warnings.Add((Get-UninstallText 'Silinemedi: ' 'Could not remove: ') + $k + ' (' + $e + ')'); $kept.Add($k) } else { $removed.Add($k) }
    }
  } else {
    if ($bedrockExists) { $kept.Add($bedrock + (Get-UninstallText ' (Minecraft sunucusu, dünyalar ve yedekler)' ' (Minecraft server, worlds and backups)')) }
    if ($javaExists) { $kept.Add($java) }
  }

  # 5. The app folder (this script's own folder: the script is already loaded, so it can be deleted) and Uninstall.cmd.
  try { Set-Location -LiteralPath ([IO.Path]::GetTempPath()); [Environment]::CurrentDirectory = [IO.Path]::GetTempPath() } catch { }
  $e = Remove-Path $app @($root)
  if ($e) { $warnings.Add((Get-UninstallText ('Uygulama klasörü tamamen silinemedi (' + $e + '): ' + $app + '. Açık bir pencere ya da program o klasörü kullanıyor olabilir; kapatıp klasörü elle silin.') `
                                             ('The app folder could not be removed completely (' + $e + '): ' + $app + '. An open window or program may be using it; close it and delete the folder by hand.'))) }
  else { $removed.Add($app) }
  if ([IO.File]::Exists($cmdFile)) {
    if ($FromCmd) { $removed.Add($cmdFile) }   # Uninstall.cmd removes itself when this script ends
    else {
      $e = Remove-Path $cmdFile @($root)
      if ($e) { $warnings.Add((Get-UninstallText 'Silinemedi: ' 'Could not remove: ') + $cmdFile + ' (' + $e + ')') } else { $removed.Add($cmdFile) }
    }
  }

  # Summary.
  Write-Host ''
  Write-Host ('  ' + (Get-UninstallText 'Kaldırma tamamlandı.' 'Uninstall complete.')) -ForegroundColor Green
  Write-Info (Get-UninstallText 'Kaldırılanlar:' 'Removed:')
  foreach ($k in $removed) { Write-Info ('   - ' + $k) }
  if ($kept.Count -gt 0) {
    Write-Ok (Get-UninstallText 'Korunanlar:' 'Kept:')
    foreach ($k in $kept) { Write-Ok ('   - ' + $k) }
    Write-Muted (Get-UninstallText ('Dünyalarınız ve yedekleriniz ' + $bedrock + ' klasöründe duruyor. İstemiyorsanız klasörü elle silebilirsiniz; aynı klasöre yeniden kurulum yaparsanız kaldığı yerden devam eder.') `
                                   ('Your worlds and backups are still in ' + $bedrock + '. Delete the folder by hand if you do not want them; if you install again into the same folder, everything continues where it left off.'))
  }
  if ($warnings.Count -gt 0) {
    Write-Warn (Get-UninstallText 'Dikkat edilmesi gerekenler:' 'Things to check:')
    foreach ($w in $warnings) { Write-Warn ('   - ' + $w) }
  }
  return 0
}

# For tests: when the file is dot-sourced (". .\uninstall.ps1") only the functions are defined and nothing runs.
if ($MyInvocation.InvocationName -eq '.') { return }

$exitCode = 1
try {
  try { $Host.UI.RawUI.WindowTitle = 'Minecraft Server Panel - ' + (Get-UninstallText 'Kaldır' 'Uninstall') } catch { }
  $exitCode = Invoke-Uninstall
} catch {
  Write-Host ''
  Write-Host ((Get-UninstallText 'HATA: ' 'ERROR: ') + $_.Exception.Message) -ForegroundColor Red
  $exitCode = 1
}
if (-not $Silent) {
  Write-Host ''
  [void](Read-Host ('  ' + (Get-UninstallText 'Pencereyi kapatmak için Enter''a basın' 'Press Enter to close this window')))
}
exit $exitCode

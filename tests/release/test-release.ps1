# Tests for tools\make-release.ps1. Everything happens in a scratch clone of the repository (its working tree is committed
# there with a throwaway identity; the real repository is only read): the ZIP's exact file list and contents, the SHA-256 file,
# reproducibility, the dirty-tree refusal and -AllowDirty, version and build failures, and finally setup.ps1 run FROM THE
# UNZIPPED COPY into a fake install (dot-sourced in a child powershell.exe with the firewall, shortcuts, panel start and
# %LOCALAPPDATA% mocked or redirected; no server download).
param([string]$Repo, [string]$WorkRoot)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
if (-not $Repo) { $Repo = $RepoRoot }
if (-not $WorkRoot) { $WorkRoot = Get-TestWorkDir 'release' }
$Repo = [IO.Path]::GetFullPath($Repo)
$W = [IO.Path]::GetFullPath($WorkRoot)
if ($W.StartsWith($Repo.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -or $W -like '*mcserver*') { throw ('SAFETY: work folder ' + $W) }
$PsExe = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')

$script:passCount = 0; $script:failCount = 0
function Check([bool]$condition, [string]$name, [string]$detail) {
  if ($condition) { $script:passCount++; Write-Host ('PASS  ' + $name) }
  else { $script:failCount++; Write-Host ('FAIL  ' + $name + $(if ($detail) { '  >> ' + $detail } else { '' })) -ForegroundColor Red }
}
function Test-Scratch([string]$p) { $p -and [IO.Path]::GetFullPath($p).StartsWith($W + '\', [StringComparison]::OrdinalIgnoreCase) }
function Invoke-Git([string]$dir, [string[]]$a) {
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { $o = & git -C $dir @a 2>&1 | ForEach-Object { [string]$_ } } finally { $ErrorActionPreference = $old }
  if ($LASTEXITCODE -ne 0) { throw ('git ' + ($a -join ' ') + ': ' + ($o -join ' ')) }
  return $o
}
function Invoke-Release([string[]]$a) {
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { $o = & $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $Clone 'tools\make-release.ps1') @a 2>&1 | ForEach-Object { [string]$_ } | Out-String }
  finally { $ErrorActionPreference = $old }
  return [pscustomobject]@{ Code = $LASTEXITCODE; Text = $o }
}
function Get-Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Get-ZipEntries([string]$zip) {
  $z = [IO.Compression.ZipFile]::OpenRead($zip)
  try { , @($z.Entries | ForEach-Object { [pscustomobject]@{ Name = $_.FullName; Time = $_.LastWriteTime; Length = $_.Length } }) } finally { $z.Dispose() }
}
function Get-ZipText([string]$zip, [string]$entry) {
  $z = [IO.Compression.ZipFile]::OpenRead($zip)
  try { $e = $z.GetEntry($entry); if (-not $e) { return $null }; $r = New-Object IO.StreamReader ($e.Open()); try { $r.ReadToEnd() } finally { $r.Dispose() } } finally { $z.Dispose() }
}

# ------------------------------------------------------------------ scratch clone with the current working tree committed
# git marks its object files read-only; clear that before deleting a previous run's folder.
if ([IO.Directory]::Exists($W)) {
  foreach ($f in [IO.Directory]::GetFiles($W, '*', [IO.SearchOption]::AllDirectories)) { [IO.File]::SetAttributes($f, [IO.FileAttributes]::Normal) }
  [IO.Directory]::Delete($W, $true)
}
[void][IO.Directory]::CreateDirectory($W)
$Clone = Join-Path $W 'repo'
$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
& git clone --quiet --no-hardlinks $Repo $Clone 2>&1 | Out-Null
$ErrorActionPreference = $old
if (-not (Test-Path -LiteralPath (Join-Path $Clone '.git'))) { throw 'clone failed' }
foreach ($f in (Invoke-Git $Repo @('-c', 'core.quotepath=off', 'ls-files', '--cached', '--others', '--exclude-standard'))) {
  if (-not $f) { continue }
  $src = Join-Path $Repo $f
  if (-not [IO.File]::Exists($src)) { continue }
  $dst = Join-Path $Clone $f
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dst))
  [IO.File]::Copy($src, $dst, $true)
}
[void](Invoke-Git $Clone @('add', '-A'))
$pending = @(Invoke-Git $Clone @('status', '--porcelain') | Where-Object { $_ })
if ($pending.Count -gt 0) { [void](Invoke-Git $Clone @('-c', 'user.name=release-test', '-c', 'user.email=release-test@example.invalid', 'commit', '--quiet', '-m', 'test snapshot')) }
Check (@(Invoke-Git $Clone @('status', '--porcelain') | Where-Object { $_ }).Count -eq 0) 'scratch clone is clean'
$Version = ([IO.File]::ReadAllText((Join-Path $Clone 'app\VERSION'))).Trim()
$ZipName = 'minecraft-server-panel-' + $Version + '.zip'
$Zip = Join-Path $Clone ('dist\' + $ZipName)
$Sha = $Zip + '.sha256'

# ------------------------------------------------------------------ A. clean run
$t = [IO.File]::ReadAllText((Join-Path $Clone 'tools\make-release.ps1'), [Text.Encoding]::UTF8)
$b = [IO.File]::ReadAllBytes((Join-Path $Clone 'tools\make-release.ps1'))
$tk = $null; $pe = $null; [void][Management.Automation.Language.Parser]::ParseFile((Join-Path $Clone 'tools\make-release.ps1'), [ref]$tk, [ref]$pe)
Check (@($pe).Count -eq 0 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF -and -not [regex]::IsMatch($t, '[^\r]\n')) 'A make-release.ps1 parses, UTF-8 BOM, CRLF'
Check ((Get-Content -LiteralPath (Join-Path $Clone '.gitignore')) -contains '/dist/') 'A .gitignore ignores /dist/'
$tempBefore = @([IO.Directory]::GetDirectories([IO.Path]::GetTempPath(), 'msp-release-*')).Count
$r = Invoke-Release @()
Check ($r.Code -eq 0 -and [IO.File]::Exists($Zip) -and [IO.File]::Exists($Sha)) ('A clean tree: exit 0, ' + $ZipName + ' and .sha256 written') $r.Text
Check ($r.Text.Contains('Version: ' + $Version) -and $r.Text.Contains('Build OK (ServerPanel.exe ' + $Version)) 'A output names the version and the build check' $r.Text
Check (@([IO.Directory]::GetDirectories([IO.Path]::GetTempPath(), 'msp-release-*')).Count -eq $tempBefore) 'A temporary build folder removed'
Check (@(Invoke-Git $Clone @('status', '--porcelain', '--untracked-files=all') | Where-Object { $_ }).Count -eq 0) 'A working tree still clean afterwards (dist\ ignored, nothing built in place)'
Check (-not [IO.File]::Exists((Join-Path $Clone 'app\ServerPanel.exe')) -and -not [IO.File]::Exists((Join-Path $Clone 'app\panel\icon-180.png'))) 'A no build output in the repository app\ folder'
$shaText = [IO.File]::ReadAllText($Sha)
$hash1 = Get-Sha $Zip
Check ($shaText -ceq ($hash1 + '  ' + $ZipName + "`n")) 'A .sha256 = "<sha256>  <name>" (sha256sum format) and matches the ZIP' $shaText

# ------------------------------------------------------------------ B. exact file list and contents
$top = @('Setup.cmd', 'setup.ps1', 'Uninstall.cmd', 'README.md', 'README.tr.md', 'PRIVACY.md', 'LICENSE', 'LICENSE.md', 'LICENSE.txt')
$expected = @(Invoke-Git $Clone @('-c', 'core.quotepath=off', 'ls-files') | Where-Object { $_ -and (($top -ccontains $_) -or $_.StartsWith('app/')) })
$expectedSorted = [string[]]$expected.Clone(); [Array]::Sort($expectedSorted, [StringComparer]::Ordinal)
$entries = Get-ZipEntries $Zip
$names = @($entries | ForEach-Object { $_.Name })
Check (($names -join '|') -ceq ($expectedSorted -join '|')) ('B ZIP holds exactly the tracked release files, in ordinal order (' + $names.Count + ')') (($names -join ', ') + ' VS ' + ($expectedSorted -join ', '))
foreach ($must in @('Setup.cmd', 'setup.ps1', 'Uninstall.cmd', 'README.md', 'README.tr.md', 'app/VERSION', 'app/common.ps1', 'app/uninstall.ps1', 'app/migrate.ps1', 'app/java.ps1', 'app/java-update.ps1', 'app/live-backup.ps1', 'app/update.ps1', 'app/auto-update.ps1', 'app/app-update.ps1', 'app/src/ServerPanel.cs', 'app/src/JavaMap.cs', 'app/src/build.ps1', 'app/panel/index.html', 'app/panel/panel.js', 'app/panel/world3d.js', 'app/panel/world3d-mesh.js', 'app/panel/world3d-worker.js')) {
  Check ($names -ccontains $must) ('B ZIP contains ' + $must)
}
Check (@($names | Where-Object { $_ -match '^(tests|tools|\.github|dist)/|^\.git|\.(exe|dll|pdb|json|zip|log|tmp)$|/icon-[0-9]+\.png$' }).Count -eq 0) 'B no tests, tools, CI, git files, executables, runtime data or build output' (($names | Where-Object { $_ -match '^(tests|tools|\.github)/|^\.git|\.(exe|json)$' }) -join ', ')
Check (@($names | Where-Object { $_.Contains('\') -or $_.StartsWith('/') -or $_.Contains('..') }).Count -eq 0) 'B entry names: forward slashes, relative, no ..'
$diff = @()
$z = [IO.Compression.ZipFile]::OpenRead($Zip)
try {
  foreach ($e in $z.Entries) {
    $ms = New-Object IO.MemoryStream; $s = $e.Open(); try { $s.CopyTo($ms) } finally { $s.Dispose() }
    $orig = [IO.File]::ReadAllBytes((Join-Path $Clone $e.FullName.Replace('/', '\')))
    if ([Convert]::ToBase64String($ms.ToArray()) -cne [Convert]::ToBase64String($orig)) { $diff += $e.FullName }
  }
} finally { $z.Dispose() }
Check ($diff.Count -eq 0) 'B every entry is byte-identical to the file (BOM and CRLF kept)' ($diff -join ', ')
Check (@($entries | ForEach-Object { $_.Time.UtcDateTime.ToString('s') } | Sort-Object -Unique).Count -eq 1) 'B every entry has the same time (the last commit)'
$required = & { param($p) . $p; $RequiredFiles } (Join-Path $Clone 'setup.ps1')
Check (@($required | Where-Object { $names -cnotcontains ('app/' + $_.Replace('\', '/')) }).Count -eq 0) 'B every file in setup.ps1 $RequiredFiles is in the ZIP'
# Licence guard (3D view): Mojang's pack files and anything built from them (textures, the atlas, the 2D map colours derived from
# the atlas: map-colours.txt) must never be in the repository
# (tracked or untracked-but-not-ignored files) or in the release. The 3D view only reads the user's own copy of the pack.
$mojang = '(^|/)(terrain_texture\.json|blocks\.json|flipbook_textures\.json|biomes_client\.json|atlas\.png|atlas\.json|map-colours\.txt)$|(^|/)textures/blocks/|\.tga$'
$repoFiles = @(Invoke-Git $Repo @('-c', 'core.quotepath=off', 'ls-files', '--cached', '--others', '--exclude-standard') | Where-Object { $_ })
$packFiles = @(@($repoFiles) + @($names) | Where-Object { $_ -imatch $mojang })
Check ($packFiles.Count -eq 0) 'B licence guard: no terrain_texture.json, blocks.json, flipbook/biome files, textures/blocks/*, .tga, atlas or map-colours.txt in the repository or the ZIP' ($packFiles -join ', ')
Check (@(@('textures/blocks/stone.png', 'x/resource_pack/blocks.json', 'textures/terrain_texture.json', 'world3d/atlas/0123456789ab/atlas.png', 'app/world3d/atlas/0123456789ab/map-colours.txt', 'map-colours.txt') | Where-Object { $_ -inotmatch $mojang }).Count -eq 0) 'B licence guard pattern catches pack files and the derived map colours (self-check)'
Check (@(@('app/src/Minimap.cs', 'app/src/JavaMap.cs', 'docs/map-colours.md', 'tests/cs/ProbeWorld3D.cs', 'app/panel/world3d.js') | Where-Object { $_ -imatch $mojang }).Count -eq 0) 'B licence guard pattern does not catch the app''s own files (self-check)'

# ------------------------------------------------------------------ C. reproducible
Start-Sleep -Seconds 2
$r = Invoke-Release @()
Check ($r.Code -eq 0 -and (Get-Sha $Zip) -ceq $hash1 -and [IO.File]::ReadAllText($Sha) -ceq $shaText) 'C second run: byte-identical ZIP and the same .sha256' $r.Text

# ------------------------------------------------------------------ D. dirty tree
$readme = Join-Path $Clone 'README.md'
$readmeBytes = [IO.File]::ReadAllBytes($readme)
[IO.File]::AppendAllText($readme, "`r`nlocal edit`r`n")
$r = Invoke-Release @()
Check ($r.Code -eq 1 -and $r.Text.Contains('uncommitted changes or untracked files') -and $r.Text.Contains('README.md') -and (Get-Sha $Zip) -ceq $hash1) 'D modified file: refused (exit 1, lists the file), the old ZIP is untouched' $r.Text
$r = Invoke-Release @('-AllowDirty')
Check ($r.Code -eq 0 -and $r.Text.Contains('WARNING: -AllowDirty') -and (Get-ZipText $Zip 'README.md').EndsWith("local edit`r`n")) 'D -AllowDirty: exit 0 with a warning; the ZIP holds the working-tree content' $r.Text
[IO.File]::WriteAllBytes($readme, $readmeBytes)
$extra = Join-Path $Clone 'app\notes-untracked.ps1'
[IO.File]::WriteAllText($extra, '# not tracked')
$r = Invoke-Release @()
Check ($r.Code -eq 1 -and $r.Text.Contains('notes-untracked.ps1')) 'D untracked file: refused' $r.Text
$r = Invoke-Release @('-AllowDirty')
Check ($r.Code -eq 0 -and @(Get-ZipEntries $Zip | Where-Object { $_.Name -like '*notes-untracked*' }).Count -eq 0) 'D -AllowDirty: untracked files are never packed' $r.Text
[IO.File]::Delete($extra)

# ------------------------------------------------------------------ E. version and build failures (-AllowDirty, scratch clone only)
$vf = Join-Path $Clone 'app\VERSION'
$vb = [IO.File]::ReadAllBytes($vf)
foreach ($bad in @('3.0', 'v3.0.0', '3.0.0-beta', '')) {
  [IO.File]::WriteAllText($vf, $bad)
  $r = Invoke-Release @('-AllowDirty')
  Check ($r.Code -eq 1 -and ($r.Text.Contains('app\VERSION is not in the form X.Y.Z'))) ('E invalid app\VERSION "' + $bad + '": refused') $r.Text
}
[IO.File]::Delete($vf)
$r = Invoke-Release @('-AllowDirty')
Check ($r.Code -eq 1 -and $r.Text.Contains('app\VERSION not found')) 'E missing app\VERSION: refused' $r.Text
[IO.File]::WriteAllBytes($vf, $vb)
$cs = Join-Path $Clone 'app\src\ServerPanel.cs'
$csBytes = [IO.File]::ReadAllBytes($cs)
[IO.File]::AppendAllText($cs, "`r`nthis is not C#`r`n")
$tempBefore = @([IO.Directory]::GetDirectories([IO.Path]::GetTempPath(), 'msp-release-*')).Count
$r = Invoke-Release @('-AllowDirty')
Check ($r.Code -eq 1 -and $r.Text.Contains('the panel does not build')) 'E compile error: refused' $r.Text
Check (@([IO.Directory]::GetDirectories([IO.Path]::GetTempPath(), 'msp-release-*')).Count -eq $tempBefore) 'E compile error: temporary folder removed'
[IO.File]::WriteAllBytes($cs, $csBytes)
Check (@(Invoke-Git $Clone @('status', '--porcelain', '--untracked-files=all') | Where-Object { $_ }).Count -eq 0) 'E scratch clone restored (clean)'
$r = Invoke-Release @()
Check ($r.Code -eq 0 -and (Get-Sha $Zip) -ceq $hash1) 'E clean run again: same ZIP as the first run' $r.Text

# ------------------------------------------------------------------ F. setup.ps1 from the unzipped copy into a fake install
$Unzipped = Join-Path $W ('unzipped\minecraft-server-panel-' + $Version)
[IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Unzipped)
$Target = Join-Path $W 'install\mcserver'
$Lad = Join-Path $W 'localappdata'; $Desk = Join-Path $W 'desktop'; $Start = Join-Path $W 'startup'
foreach ($d in @($Lad, $Desk, $Start)) { [void][IO.Directory]::CreateDirectory($d) }
foreach ($p in @($Target, $Lad, $Desk, $Start)) { if (-not (Test-Scratch $p)) { throw ('SAFETY: ' + $p) } }
$harness = @'
param([string]$SetupScript, [string]$Target, [string]$Lad, [string]$Desk, [string]$Start)
$ErrorActionPreference = 'Stop'
. $SetupScript
$DefaultFolder = [IO.Path]::Combine([IO.Path]::GetDirectoryName($Target), 'no-default-folder')
$script:MigrationLocalAppData = $Lad
$script:SetupLanguage = 'en'; $script:LanguageChosen = $true
$Silent = $true; $SkipServerDownload = $true; $SkipFirewall = $true; $SkipShortcuts = $true; $AcceptEula = $false
function Select-InstallFolder { return $Target }
function Get-DesktopFolder { $Desk }
function Get-StartupFolder { $Start }
function Test-Administrator { $false }
function Confirm-Eula { throw 'TEST: Confirm-Eula must not be called' }
function Invoke-FirewallStep([string]$target) { return 'skipped' }
function New-Shortcuts { throw 'TEST: New-Shortcuts must not be called' }
function Start-PanelProcess { throw 'TEST: the panel must not be started' }
function Start-PanelInBackground { throw 'TEST: the panel must not be started' }
function Start-Process { throw 'SAFETY: Start-Process' }
function New-NetFirewallRule { throw 'SAFETY: New-NetFirewallRule' }
function Remove-NetFirewallRule { throw 'SAFETY: Remove-NetFirewallRule' }
function Set-NetConnectionProfile { throw 'SAFETY: Set-NetConnectionProfile' }
Invoke-Setup
Write-Host 'HARNESS-END'
'@
$harnessFile = Join-Path $W 'setup-harness.ps1'
[IO.File]::WriteAllText($harnessFile, $harness, (New-Object Text.UTF8Encoding($true)))
$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$out = & $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $harnessFile -SetupScript (Join-Path $Unzipped 'setup.ps1') -Target $Target -Lad $Lad -Desk $Desk -Start $Start 2>&1 | ForEach-Object { [string]$_ } | Out-String
$code = $LASTEXITCODE
$ErrorActionPreference = $old
Check ($code -eq 0 -and $out.Contains('HARNESS-END') -and $out.Contains('Setup complete.') -and $out.Contains('=== Minecraft Server Panel ' + ($Version -replace '\.[0-9]+$', '') + ': setup ===')) 'F setup.ps1 from the unzipped ZIP completes a fresh install (banner shows X.Y of app\VERSION)' $out
$appFiles = @($names | Where-Object { $_.StartsWith('app/') } | ForEach-Object { $_.Substring(4).Replace('/', '\') })
$missing = @($appFiles | Where-Object { -not [IO.File]::Exists((Join-Path $Target ('app\' + $_))) -or (Get-Sha (Join-Path $Target ('app\' + $_))) -cne (Get-Sha (Join-Path $Unzipped ('app\' + $_))) })
Check ($missing.Count -eq 0) ('F every app file of the ZIP is installed byte-identical (' + $appFiles.Count + ')') ($missing -join ', ')
$exe = Join-Path $Target 'app\ServerPanel.exe'
Check ([IO.File]::Exists($exe) -and [Diagnostics.FileVersionInfo]::GetVersionInfo($exe).ProductVersion -ceq $Version) ('F setup built ServerPanel.exe ' + $Version + ' from the ZIP source') $out
Check ([IO.File]::Exists((Join-Path $Target 'Uninstall.cmd')) -and (Get-Sha (Join-Path $Target 'Uninstall.cmd')) -ceq (Get-Sha (Join-Path $Unzipped 'Uninstall.cmd'))) 'F Uninstall.cmd installed at the install root'
$ms = Get-Content -LiteralPath (Join-Path $Target 'app\management-settings.json') -Raw | ConvertFrom-Json
Check ($ms.Language -ceq 'en' -and $ms.AutoShutdownMinutes -eq 120) 'F settings of a new install written (Language en, 2 hours)'
Check (@([IO.Directory]::GetFiles($Desk)).Count -eq 0 -and @([IO.Directory]::GetFiles($Start)).Count -eq 0 -and -not [IO.Directory]::Exists((Join-Path $Lad 'MinecraftServerPanel'))) 'F no shortcuts, nothing in the (scratch) LOCALAPPDATA'
Check (@($names | Where-Object { $_ -like 'app/ServerPanel.exe' }).Count -eq 0) 'F the ZIP carries no ServerPanel.exe (setup builds it)'

# ------------------------------------------------------------------ H. "Update now" (app\app-update.ps1) against this release
$csText = [IO.File]::ReadAllText((Join-Path $Clone 'app\src\ServerPanel.cs'), [Text.Encoding]::UTF8)
$csRequired = @([regex]::Matches([regex]::Match($csText, 'internal static readonly string\[\] ReleaseRequiredFiles = \{([^}]*)\}').Groups[1].Value, '@?"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
Check (($csRequired -join '|') -ceq (@($required) -join '|')) 'H ServerPanel.cs ReleaseRequiredFiles = setup.ps1 $RequiredFiles (same order)' (($csRequired -join ', ') + ' VS ' + (@($required) -join ', '))
$csTop = @([regex]::Matches([regex]::Match($csText, 'static readonly string\[\] ReleaseTopFiles = \{([^}]*)\}').Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value })
$mrTop = @([regex]::Matches([regex]::Match([IO.File]::ReadAllText((Join-Path $Clone 'tools\make-release.ps1')), '\$TopFiles = @\(([^)]*)\)').Groups[1].Value, "'([^']+)'") | ForEach-Object { $_.Groups[1].Value })
Check ($csTop.Count -gt 5 -and ($csTop -join '|') -ceq ($mrTop -join '|')) 'H ServerPanel.cs ReleaseTopFiles = make-release.ps1 $TopFiles'
# The parameters app-update.ps1 passes must stay setup.ps1 parameters (an older panel runs a newer setup.ps1 with them).
$setupParams = (Get-Command -Name (Join-Path $Unzipped 'setup.ps1')).Parameters
$updaterText = [IO.File]::ReadAllText((Join-Path $Unzipped 'app\app-update.ps1'), [Text.Encoding]::UTF8)
Check ($updaterText.Contains("'-Folder', `$RootDir, '-Language', `$language,") -and $updaterText.Contains("'-Silent', '-SkipServerDownload', '-SkipFirewall', '-SkipShortcuts')") -and
       $setupParams['Folder'].ParameterType -eq [string] -and $setupParams['Language'].ParameterType -eq [string] -and
       @('Silent', 'SkipServerDownload', 'SkipFirewall', 'SkipShortcuts' | Where-Object { $setupParams[$_].ParameterType -ne [System.Management.Automation.SwitchParameter] }).Count -eq 0) 'H app-update.ps1 runs setup.ps1 with -Folder -Language -Silent -SkipServerDownload -SkipFirewall -SkipShortcuts, all setup.ps1 parameters'
# The panel's own layout check (CheckReleaseLayout in the ServerPanel.exe built in F) accepts this ZIP.
$layoutProbe = @"
`$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
`$p = [Reflection.Assembly]::LoadFrom('$($exe.Replace("'", "''"))').GetType('ServerPanel.Program', `$true)
`$m = `$p.GetMethod('CheckReleaseLayout', [Reflection.BindingFlags]'NonPublic,Public,Static')
`$z = [IO.Compression.ZipFile]::OpenRead('$($Zip.Replace("'", "''"))')
try { `$r = `$m.Invoke(`$null, @(`$z, '$Version')); if (`$null -eq `$r) { 'LAYOUT-OK' } else { 'LAYOUT: ' + `$r } } finally { `$z.Dispose() }
"@
$old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
$out = & $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command $layoutProbe 2>&1 | ForEach-Object { [string]$_ } | Out-String
$ErrorActionPreference = $old
Check ($out.Trim() -ceq 'LAYOUT-OK') 'H the panel''s release layout check accepts this ZIP' $out
# A real run: the installed app-update.ps1 runs the unzipped setup.ps1 over the F install (same version; real build, no panel start).
# Only with the test mutex suffix (tests\run-tests.ps1): without it the real lock names would be used.
if ($env:MSP_TEST_MUTEX_SUFFIX) {
  $x = Join-Path $Target ('app\app-update\x_' + [Guid]::NewGuid().ToString('N'))
  if (-not (Test-Scratch $x)) { throw ('SAFETY: ' + $x) }
  foreach ($file in [IO.Directory]::GetFiles($Unzipped, '*', [IO.SearchOption]::AllDirectories)) {
    $dest = Join-Path $x $file.Substring($Unzipped.Length + 1)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
    [IO.File]::Copy($file, $dest)
  }
  $world = Join-Path $Target 'bedrock\worlds\W\level.dat'
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($world))
  [IO.File]::WriteAllText($world, 'world data')
  $exeTime = [IO.File]::GetLastWriteTimeUtc($exe)
  Start-Sleep -Seconds 1
  $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  $out = & $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $Target 'app\app-update.ps1') -SourceFolder $x -ToVersion $Version -FromVersion $Version -NoPanelStart 2>&1 | ForEach-Object { [string]$_ } | Out-String
  $code = $LASTEXITCODE
  $ErrorActionPreference = $old
  $result = $null
  try { $result = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $Target 'app\app-update-result.json'))) } catch { }
  $logFile = @(Get-ChildItem -LiteralPath (Join-Path $Target 'app\logs') -Filter 'app-update_*.log' | Sort-Object Name -Descending)[0]
  $logText = if ($logFile) { [IO.File]::ReadAllText($logFile.FullName) } else { '' }
  Check ($code -eq 0 -and $result.ok -eq $true -and $result.to -ceq $Version) ('H app-update.ps1 with the real setup.ps1: exit 0, result ok (' + $code + ')') ($out + $logText)
  Check ($logText.Contains('setup: ') -and $logText.Contains('Setup complete.') -and $logText.Contains('setup.ps1 exit code: 0') -and $logText.Contains('Updated to ' + $Version + '.')) 'H the real setup ran in update mode under the AppUpdate lock (no self-lock) and its output is in the log' $logText
  Check ([IO.File]::GetLastWriteTimeUtc($exe) -gt $exeTime -and [Diagnostics.FileVersionInfo]::GetVersionInfo($exe).ProductVersion -ceq $Version) 'H ServerPanel.exe was rebuilt'
  Check ([IO.File]::ReadAllText($world) -ceq 'world data' -and -not [IO.Directory]::Exists($x) -and @([IO.Directory]::GetDirectories((Join-Path $Target 'app\app-update'))).Count -eq 0) 'H the world is untouched; the release folder and the rollback copy are removed'
  Check (@(Get-Process -Name ServerPanel -ErrorAction SilentlyContinue | Where-Object { $pp = $null; try { $pp = $_.Path } catch { }; $pp -and $pp.StartsWith($W, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) 'H no panel was started (-NoPanelStart)'
} else { Write-Host 'NOTE  H real app-update.ps1 run skipped: MSP_TEST_MUTEX_SUFFIX is not set (run through tests\run-tests.ps1)' }
# ------------------------------------------------------------------ G. Google client secret from the git-ignored tools\google-client-secret.txt
$secretFile = Join-Path $Clone 'tools\google-client-secret.txt'
$cloudBefore = Get-Sha (Join-Path $Clone 'app\src\Cloud.cs')
[IO.File]::WriteAllText($secretFile, "GOCSPX-TestOnly_0123456789abcdef`r`n", (New-Object Text.UTF8Encoding($false)))
$r = Invoke-Release @()
$zipCloud = Get-ZipText $Zip 'app/src/Cloud.cs'
Check ($r.Code -eq 0 -and $zipCloud.Contains('public const string GoogleClientSecret = "GOCSPX-TestOnly_0123456789abcdef";') -and (Get-Sha (Join-Path $Clone 'app\src\Cloud.cs')) -ceq $cloudBefore) 'G secret written into the ZIP''s Cloud.cs only; the ignored file does not make the tree dirty; the repository file is unchanged' $r.Text
Check ($r.Text.Contains('Build OK')) 'G the panel builds with the secret written in' $r.Text
[IO.File]::WriteAllText($secretFile, 'not-a-secret', (New-Object Text.UTF8Encoding($false)))
$r = Invoke-Release @()
Check ($r.Code -eq 1 -and $r.Text.Contains('does not hold a Google client secret')) 'G a file without a GOCSPX- secret is refused' $r.Text
[IO.File]::Delete($secretFile)

Write-Host ''
Write-Host ('RESULT: ' + $script:passCount + ' passed, ' + $script:failCount + ' failed')
if ($script:failCount -gt 0) { exit 1 }

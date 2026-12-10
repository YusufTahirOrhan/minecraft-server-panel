# Makes the release ZIP for users (maintainer tool; not part of an installation):
#   dist\minecraft-server-panel-<version>.zip         what a user needs to run Setup.cmd (no tests, tools or CI files)
#   dist\minecraft-server-panel-<version>.zip.sha256  its SHA-256 ("<hash>  <file name>", the sha256sum format)
# The version comes from app\VERSION (the app's single version source). The ZIP holds the git-tracked files of the release
# set, taken from the working tree: Setup.cmd, setup.ps1, Uninstall.cmd, README.md, README.tr.md, PRIVACY.md, LICENSE (if present) and
# everything under app\. ServerPanel.exe is NOT included: setup.ps1 always builds it from app\src on the user's computer
# (step 5). Before packing, the panel is built once from a copy of app\ in a temporary folder to make sure the source compiles
# and carries the right version; the copy is deleted afterwards.
# The ZIP is reproducible: entries in a fixed (ordinal) order with forward slashes, every entry dated with the last commit's
# time, files at the ZIP root (Windows "Extract All" puts them into a folder named after the ZIP).
# Refuses to run if the git working tree has uncommitted changes or untracked files, unless -AllowDirty is given.
# Writes only below dist\ and the temporary folder. Exit code 0 = done, 1 = refused or failed.
param(
  [switch]$AllowDirty,
  [string]$OutDir
)
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $Repo 'dist' }
$PsExe = [IO.Path]::Combine($env:SystemRoot, 'System32\WindowsPowerShell\v1.0\powershell.exe')
$TopFiles = @('Setup.cmd', 'setup.ps1', 'Uninstall.cmd', 'README.md', 'README.tr.md', 'PRIVACY.md', 'LICENSE', 'LICENSE.md', 'LICENSE.txt')

function Stop-Release([string]$m) { Write-Host ('ERROR: ' + $m) -ForegroundColor Red; exit 1 }

# Runs git in the repository and returns its output lines (wrap the call in @() for an array); stops on a non-zero exit code.
function Invoke-Git([string[]]$arguments) {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { $out = & git -C $Repo @arguments 2>&1 | ForEach-Object { [string]$_ } }
  finally { $ErrorActionPreference = $old }
  if ($LASTEXITCODE -ne 0) { Stop-Release ('git ' + ($arguments -join ' ') + ' failed: ' + ($out -join ' ')) }
  return $out
}

# The files of the release, relative to the repository with backslashes, sorted (ordinal).
function Get-ReleaseFileList {
  $names = @(Invoke-Git @('-c', 'core.quotepath=off', 'ls-files') | Where-Object { $_ })
  $list = New-Object System.Collections.Generic.List[string]
  foreach ($n in $names) {
    $p = $n.Replace('/', '\')
    $include = ($TopFiles -ccontains $p) -or $p.StartsWith('app\', [StringComparison]::Ordinal)
    if (-not $include) { continue }
    if (-not [IO.File]::Exists((Join-Path $Repo $p))) { Stop-Release ('tracked file missing from the working tree: ' + $p) }
    $list.Add($p)
  }
  $a = $list.ToArray()
  [Array]::Sort($a, [StringComparer]::Ordinal)
  return , $a
}

Write-Host '=== Minecraft Server Panel: make release ===' -ForegroundColor Green
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Stop-Release 'git was not found.' }

# --- version
$versionFile = Join-Path $Repo 'app\VERSION'
if (-not [IO.File]::Exists($versionFile)) { Stop-Release ('app\VERSION not found: ' + $versionFile) }
$Version = ([IO.File]::ReadAllText($versionFile)).Trim()
if ($Version -cnotmatch '^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}$') { Stop-Release ('app\VERSION is not in the form X.Y.Z: ' + $Version) }
Write-Host ('Version: ' + $Version)

# --- clean working tree
$dirty = @(Invoke-Git @('status', '--porcelain', '--untracked-files=all') | Where-Object { $_ })
if ($dirty.Count -gt 0) {
  if (-not $AllowDirty) {
    Write-Host 'The working tree has uncommitted changes or untracked files:' -ForegroundColor Red
    foreach ($d in ($dirty | Select-Object -First 20)) { Write-Host ('  ' + $d) -ForegroundColor Red }
    Stop-Release 'commit or stash them first, or run with -AllowDirty (the ZIP then holds the working-tree contents of the tracked files).'
  }
  Write-Host ('WARNING: -AllowDirty: ' + $dirty.Count + ' uncommitted change(s); the ZIP holds the working-tree contents of the tracked files.') -ForegroundColor Yellow
}
$commit = @(Invoke-Git @('rev-parse', '--short=12', 'HEAD'))[0]
$commitTime = [DateTimeOffset]::FromUnixTimeSeconds([long](@(Invoke-Git @('log', '-1', '--format=%ct'))[0])).UtcDateTime
Write-Host ('Commit: ' + $commit + ' (' + $commitTime.ToString('yyyy-MM-dd HH:mm:ss') + ' UTC)')

$files = Get-ReleaseFileList
foreach ($must in @('Setup.cmd', 'setup.ps1', 'Uninstall.cmd', 'README.md', 'README.tr.md', 'app\VERSION', 'app\live-backup.ps1', 'app\src\ServerPanel.cs', 'app\src\Minimap.cs', 'app\src\JavaMap.cs', 'app\src\World3D.cs', 'app\src\BackupFolders.cs', 'app\src\Cloud.cs', 'app\src\CloudGoogle.cs', 'app\src\CloudMicrosoft.cs', 'app\src\Diagnostics.cs', 'app\src\MutexNames.cs', 'app\src\Stats.cs', 'app\src\build.ps1', 'app\panel\theme.js', 'app\panel\world3d.js', 'app\panel\world3d-mesh.js', 'app\panel\world3d-worker.js')) {
  if ($files -cnotcontains $must) { Stop-Release ('required file is not tracked by git: ' + $must) }
}
# Everything setup.ps1 requires must be in the ZIP (its own list, read without running setup).
$required = & {
  param($setupScript)
  . $setupScript
  $RequiredFiles
} (Join-Path $Repo 'setup.ps1')
foreach ($r in @($required)) {
  if ($files -cnotcontains ('app\' + $r)) { Stop-Release ('setup.ps1 requires app\' + $r + ', which is not in the release file list') }
}
foreach ($f in $files) {
  if ($f -match '\.(exe|dll|pdb|json|zip|log|tmp)$' -or $f -like 'app\panel\icon-*') { Stop-Release ('runtime or build output is tracked and would be packed: ' + $f) }
}
Write-Host ('Files: ' + $files.Count)

# --- Google client secret (Desktop app client). Google does not treat it as confidential, but it is kept out of git (no secret
# scanning alerts): it lives in the git-ignored tools\google-client-secret.txt and is written into app\src\Cloud.cs only in the
# build copy and the ZIP. Without the file the ZIP carries Cloud.cs as committed (an empty secret).
$Overrides = @{}
$secretFile = Join-Path $PSScriptRoot 'google-client-secret.txt'
if ([IO.File]::Exists($secretFile)) {
  $secret = [IO.File]::ReadAllText($secretFile).Trim()
  if ($secret -cnotmatch '^GOCSPX-[A-Za-z0-9_-]{10,100}$') { Stop-Release 'tools\google-client-secret.txt does not hold a Google client secret (GOCSPX-...)' }
  $latin1 = [Text.Encoding]::GetEncoding(28591)   # round-trips every byte, so the BOM and CRLF stay as they are
  $cloudText = $latin1.GetString([IO.File]::ReadAllBytes((Join-Path $Repo 'app\src\Cloud.cs')))
  $marker = 'public const string GoogleClientSecret = "";'
  $at = $cloudText.IndexOf($marker, [StringComparison]::Ordinal)
  if ($at -lt 0 -or $cloudText.IndexOf($marker, $at + 1, [StringComparison]::Ordinal) -ge 0) { Stop-Release ('app\src\Cloud.cs must contain exactly one ' + $marker) }
  $cloudText = $cloudText.Substring(0, $at) + 'public const string GoogleClientSecret = "' + $secret + '";' + $cloudText.Substring($at + $marker.Length)
  $Overrides['app\src\Cloud.cs'] = $latin1.GetBytes($cloudText)
  Write-Host 'Google client secret from tools\google-client-secret.txt written into app\src\Cloud.cs (build copy and ZIP only).'
}
function Get-ReleaseBytes([string]$f) { if ($Overrides.ContainsKey($f)) { return $Overrides[$f] }; return [IO.File]::ReadAllBytes((Join-Path $Repo $f)) }

# --- build check in a temporary folder (never in the repository)
$temp = Join-Path ([IO.Path]::GetTempPath()) ('msp-release-' + [Guid]::NewGuid().ToString('N'))
try {
  foreach ($f in $files) {
    if (-not $f.StartsWith('app\', [StringComparison]::Ordinal)) { continue }
    $target = Join-Path $temp $f
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
    [IO.File]::WriteAllBytes($target, (Get-ReleaseBytes $f))
  }
  Write-Host 'Building the panel in a temporary folder...'
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  $buildOut = & $PsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File (Join-Path $temp 'app\src\build.ps1') -Language en 2>&1 | ForEach-Object { [string]$_ }
  $code = $LASTEXITCODE
  $ErrorActionPreference = $old
  if ($code -ne 0) { foreach ($l in $buildOut) { Write-Host ('  ' + $l) }; Stop-Release ('the panel does not build (build.ps1 exit code ' + $code + ')') }
  $exe = Join-Path $temp 'app\ServerPanel.exe'
  if (-not [IO.File]::Exists($exe)) { Stop-Release 'the build did not produce ServerPanel.exe' }
  $built = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe).ProductVersion
  if ($built -cne $Version) { Stop-Release ('the built panel reports version ' + $built + ', app\VERSION says ' + $Version) }
  Write-Host ('Build OK (ServerPanel.exe ' + $built + '; not packed: setup builds it on the user''s computer).')
} finally {
  if ([IO.Directory]::Exists($temp)) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}

# --- ZIP
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
[void][IO.Directory]::CreateDirectory($OutDir)
$name = 'minecraft-server-panel-' + $Version + '.zip'
$zipPath = Join-Path $OutDir $name
$partial = $zipPath + '.partial'
if ([IO.File]::Exists($partial)) { [IO.File]::Delete($partial) }
$stamp = New-Object DateTimeOffset ($commitTime.Year, $commitTime.Month, $commitTime.Day, $commitTime.Hour, $commitTime.Minute, ($commitTime.Second - ($commitTime.Second % 2)), [TimeSpan]::Zero)
$fs = [IO.File]::Open($partial, [IO.FileMode]::CreateNew)
try {
  $zip = New-Object IO.Compression.ZipArchive ($fs, [IO.Compression.ZipArchiveMode]::Create, $true)
  try {
    foreach ($f in $files) {
      $entry = $zip.CreateEntry($f.Replace('\', '/'), [IO.Compression.CompressionLevel]::Optimal)
      $entry.LastWriteTime = $stamp
      $bytes = Get-ReleaseBytes $f
      $s = $entry.Open()
      try { $s.Write($bytes, 0, $bytes.Length) } finally { $s.Dispose() }
    }
  } finally { $zip.Dispose() }
} finally { $fs.Dispose() }
if ([IO.File]::Exists($zipPath)) { [IO.File]::Delete($zipPath) }
[IO.File]::Move($partial, $zipPath)

# --- check the ZIP and write its SHA-256
$check = [IO.Compression.ZipFile]::OpenRead($zipPath)
try {
  $inZip = @($check.Entries | ForEach-Object { $_.FullName.Replace('/', '\') })
  if (($inZip -join "`n") -cne ($files -join "`n")) { Stop-Release 'the ZIP does not hold exactly the release file list' }
  foreach ($e in $check.Entries) {
    $ms = New-Object IO.MemoryStream
    $s = $e.Open(); try { $s.CopyTo($ms) } finally { $s.Dispose() }
    $orig = Get-ReleaseBytes $e.FullName.Replace('/', '\')
    if ($ms.Length -ne $orig.Length -or [Convert]::ToBase64String($ms.ToArray()) -cne [Convert]::ToBase64String($orig)) { Stop-Release ('ZIP entry differs from the file: ' + $e.FullName) }
  }
} finally { $check.Dispose() }
$hash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
$shaPath = $zipPath + '.sha256'
[IO.File]::WriteAllText($shaPath, ($hash + '  ' + $name + "`n"), (New-Object Text.UTF8Encoding($false)))
Write-Host ('ZIP:     ' + $zipPath + ' (' + (New-Object IO.FileInfo $zipPath).Length + ' bytes, ' + $files.Count + ' files)') -ForegroundColor Green
Write-Host ('SHA-256: ' + $hash + '  (' + $shaPath + ')') -ForegroundColor Green
exit 0

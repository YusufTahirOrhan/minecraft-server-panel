# Backup while the server runs, the copy and the zip (started by server-host.ps1 hidden, at below-normal priority; never run it by hand).
# server-host.ps1 has paused the world saves (Bedrock 'save hold' until BDS listed the files; Java 'save-off' + 'save-all flush') and
# written app\backup-staging\<id>\manifest.json { Id, Edition, Mode: bedrock | java, World, Files: [{ Name, Length }], SpareBytes }.
#  A. While saving is paused, the world is copied to <staging>\worlds and copied.json { Ok, Message, Locked } is written; the host
#     resumes saving as soon as that file appears (or this process ends).
#      - Bedrock: every listed file (a path inside the world folder) is cut to exactly its listed length (BDS keeps appending to the
#        log file); a file shorter than listed is an error; a sharing violation is retried 3 times, then reported as Locked. The
#        world's other files outside db\ (packs, json) are copied as they are; db\ files that are not listed are skipped.
#      - Java: the whole worlds folder except session.lock.
#     Before the copy the drive must have twice the world's size plus SpareBytes free.
#  B. The copy is zipped as a 'running' backup (New-Backup -Kind running: only the newest 3 running/crash backups are kept, inside the
#     cap of 10), result.json { Ok, Path, MB, Deleted, Message, CopyMs } is written and the copy is deleted.
# Exit code: 0 done, 1 failed, 2 the server keeps the world files locked. Running backups stay on this computer: they are not copied
# to the backup folders and not uploaded to the cloud (the shutdown backup still is).
param([string]$ManifestPath)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
try { [Diagnostics.Process]::GetCurrentProcess().PriorityClass = [Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }

# Writes a small result file (temp file, then put in place) so the host never reads a half-written one.
function Write-WorkerFile([string]$path, $data) {
  $temp = $path + '.tmp'
  Write-FileDurable $temp (ConvertTo-Json -InputObject $data -Depth 4)
  Move-FileReplace $temp $path
}

# Is the error a sharing/lock violation (the file is held open by the server without sharing)?
function Test-LockError($exception) {
  for ($e = $exception; $e; $e = $e.InnerException) {
    $code = $e.HResult -band 0xFFFF
    if ($e -is [IO.IOException] -and ($code -eq 32 -or $code -eq 33)) { return $true }
  }
  return $false
}

# Copies a file opened so that the server can keep writing, renaming and deleting it. $length -ge 0: exactly that many bytes (a
# shorter file is an error); -1: the whole file as it is now. A sharing violation is retried 3 times.
function Copy-LiveFile([string]$source, [string]$target, [long]$length) {
  [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
  for ($try = 1; ; $try++) {
    try {
      $in = New-Object IO.FileStream($source, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete), 65536)
      break
    } catch {
      if ($try -ge 4 -or -not (Test-LockError $_.Exception)) { throw }
      Start-Sleep -Milliseconds 250
    }
  }
  try {
    $left = $length
    if ($length -lt 0) { $left = $in.Length }
    elseif ($in.Length -lt $length) { throw ((Get-LocalizedText '{0} listelenenden kısa ({1} < {2} bayt).' '{0} is shorter than listed ({1} < {2} bytes).') -f [IO.Path]::GetFileName($source), $in.Length, $length) }
    $out = New-Object IO.FileStream($target, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
      $buffer = New-Object byte[] 1048576
      while ($left -gt 0) {
        $n = $in.Read($buffer, 0, [int][math]::Min([long]$buffer.Length, $left))
        if ($n -le 0) { throw ((Get-LocalizedText '{0} okunurken dosya sonu.' 'Unexpected end of {0}.') -f [IO.Path]::GetFileName($source)) }
        $out.Write($buffer, 0, $n)
        $left -= $n
      }
    } finally { $out.Dispose() }
  } finally { $in.Dispose() }
}

# A path inside the world folder from the list: plain parts only ('db/000215.ldb', 'level.dat').
function Test-ListedName([string]$name) {
  if (-not $name -or $name.Contains('\') -or $name.Contains(':') -or $name.StartsWith('/')) { return $false }
  foreach ($part in $name.Split('/')) { if ($part -eq '' -or $part -eq '.' -or $part -eq '..') { return $false } }
  return $true
}

$staging = $null
$copiedFile = $null
$resultFile = $null
$exitCode = 1
try {
  $full = [IO.Path]::GetFullPath($ManifestPath)
  $staging = Split-Path -Parent $full
  # Only a staging folder of this installation is ever written or deleted.
  if (-not $staging.StartsWith(([IO.Path]::GetFullPath($BackupStagingDir)).TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { throw ('not a staging folder: ' + $staging) }
  $copiedFile = Join-Path $staging 'copied.json'
  $resultFile = Join-Path $staging 'result.json'
  $m = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($full, [Text.Encoding]::UTF8))
  Use-Edition ([string]$m.Edition)
  $copyRoot = Join-Path $staging 'worlds'
  $world = [string]$m.World
  $spare = $LiveBackupSpareBytes
  if ($null -ne $m.SpareBytes) { $spare = [long]$m.SpareBytes }
  $sw = [Diagnostics.Stopwatch]::StartNew()

  # ---- A. copy while saving is paused ----
  $copied = [ordered]@{ Ok = $false; Message = $null; Locked = $false }
  try {
    if ([string]$m.Mode -ceq 'java') {
      $problem = Get-LiveBackupSpaceProblem (Get-FolderBytes $WorldsDir) $staging $spare
      if ($problem) { throw $problem }
      $root = $WorldsDir.TrimEnd('\')
      foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Force)) {
        if ($f.Name -ieq 'session.lock') { continue }
        Copy-LiveFile $f.FullName (Join-Path $copyRoot $f.FullName.Substring($root.Length + 1)) -1
      }
    } else {
      if (-not $world -or -not (Test-ListedName $world) -or $world.Contains('/')) { throw ((Get-LocalizedText 'Geçersiz dünya adı: ' 'Invalid world name: ') + $world) }
      $source = Join-Path $WorldsDir $world
      $target = Join-Path $copyRoot $world
      $problem = Get-LiveBackupSpaceProblem (Get-FolderBytes $source) $staging $spare
      if ($problem) { throw $problem }
      $listed = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
      foreach ($x in @($m.Files)) {
        $name = [string]$x.Name
        if (-not (Test-ListedName $name)) { throw ((Get-LocalizedText 'Listede geçersiz bir dosya yolu var: ' 'The list has an invalid file path: ') + $name) }
        $relative = $name.Replace('/', '\')
        if (-not $listed.Add($relative)) { continue }
        Copy-LiveFile (Join-Path $source $relative) (Join-Path $target $relative) ([long]$x.Length)
      }
      if ($listed.Count -eq 0) { throw (Get-LocalizedText 'listede dosya yok' 'the list has no files') }
      # The world's other files (packs, json; they do not change while the server runs) as they are; unlisted db\ files are skipped.
      $base = $source.TrimEnd('\')
      foreach ($f in @(Get-ChildItem -LiteralPath $base -Recurse -File -Force)) {
        $relative = $f.FullName.Substring($base.Length + 1)
        if ($listed.Contains($relative) -or $relative -like 'db\*') { continue }
        Copy-LiveFile $f.FullName (Join-Path $target $relative) -1
      }
    }
    $copied.Ok = $true
  } catch {
    $copied.Locked = [bool](Test-LockError $_.Exception)
    $copied.Message = (Get-LocalizedText 'dosyalar kopyalanamadı: ' 'could not copy the files: ') + $_.Exception.GetBaseException().Message
  }
  $copyMs = [long]$sw.Elapsed.TotalMilliseconds
  Write-WorkerFile $copiedFile $copied
  if (-not $copied.Ok) {
    Write-WorkerFile $resultFile ([ordered]@{ Ok = $false; Path = $null; MB = $null; Deleted = @(); Message = $copied.Message; CopyMs = $copyMs; Locked = $copied.Locked })
    if ($copied.Locked) { $exitCode = 2 } else { $exitCode = 1 }
  } else {
    # ---- B. zip the copy (saving runs again meanwhile) ----
    $y = New-Backup -WorldsSource $copyRoot -Kind running -NoTempCleanup
    $r = [ordered]@{ Ok = $true; Path = $y.Path; MB = $y.MB; Message = $null; CopyMs = $copyMs; Locked = $false }
    $r['Deleted'] = [object[]]@($y.Deleted)
    Write-WorkerFile $resultFile $r
    $exitCode = 0
  }
} catch {
  $message = $_.Exception.Message
  try { if ($resultFile) { Write-WorkerFile $resultFile ([ordered]@{ Ok = $false; Path = $null; MB = $null; Deleted = @(); Message = $message; CopyMs = 0; Locked = $false }) } } catch { }
  $exitCode = 1
} finally {
  if ($staging) { Remove-Item -LiteralPath (Join-Path $staging 'worlds') -Recurse -Force -ErrorAction SilentlyContinue }
}
exit $exitCode

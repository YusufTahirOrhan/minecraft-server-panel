# Restores one world from a backup. The panel's Backups card runs this with "Restore"; it can also be run by hand:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<install folder>\app\restore.ps1" -Backup "<install folder>\bedrock\backups\backup_....zip" -World "<world folder>" [-GameMode <game mode>] [-Difficulty <difficulty>]
#   Java server: -Edition java -Backup "<install folder>\java\backups\backup_....zip"; the world's dimension folders <World>_nether and
#   <World>_the_end are restored with it (a dimension missing from the backup is removed too, so the world is never mixed).
# Runs only while the server is stopped; while it runs the server cannot be started and no update can be done.
#  1. Only worlds/<World>/ is extracted from the backup to a temp folder (file paths that leave the folder are rejected).
#  2. A normal backup (safety backup) is made of the current state of all worlds; the backup being restored is not
#     deleted because of the backup limit.
#  3. worlds\<World> is replaced with the one from the backup; level-name=<World> (and, if given, gamemode /
#     difficulty) is written to server.properties in one go while the restore lock is held.
#     server.properties, allowlist.json and permissions.json are not restored from the backup.
# Log: app\logs\restore_<time>.log. The last line of stdout is a one-line JSON result:
#   {"Ok":true|false,"Message":"...","SafetyBackup":"<zip name>"|null}
# With -Panel nothing else is written to stdout. Exit code: 0 on success, 1 on error.
param(
  [string]$Backup,   # full path of the backup file (only <install folder>\bedrock\backups\backup_*.zip)
  [string]$World,   # folder name of the world to restore (worlds/<name>/ in the backup)
  [string]$GameMode,     # optional: this world's game mode (survival, creative, adventure) -> gamemode
  [string]$Difficulty,  # optional: this world's difficulty (peaceful, easy, normal, hard) -> difficulty
  [string]$Edition = 'bedrock',   # bedrock | java (anything else counts as bedrock)
  [switch]$Panel    # started from the panel: only the result line is written to stdout
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$isJava = $Edition -ceq 'java'   # (read before common.ps1, which sets its own $Edition)
. (Join-Path $PSScriptRoot 'common.ps1')
if ($isJava) { Use-Edition 'java' }
$ServerExeName = [IO.Path]::GetFileName($ServerExe)   # bedrock_server.exe or java.exe

$RestoreDir = Join-Path $AppDir 'restore'
$Time = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$RestoreLogCount = 20
$utf8 = New-Object Text.UTF8Encoding($false)
$script:record = $null
$script:safetyBackup = $null

function Write-Log([string]$m) {
  $line = '[Restore ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
  if ($script:record) { try { $script:record.WriteLine($line) } catch { } }
  if (-not $Panel) { Write-Host $line }
}

# Expected error (shown to the user): the message goes into the result as is.
function Stop-WithError([string]$message) { throw (New-Object System.ApplicationException $message) }

# The innermost original message of an error (without PowerShell's "Exception calling ..." wrapper).
function Get-ErrorText($errorRecord) {
  $e = $errorRecord.Exception
  while ($e.InnerException) { $e = $e.InnerException }
  return $e.Message
}

# Is it a plain folder name? (no path separator, "..", invalid characters, trailing dot/space that Windows trims, device name)
function Test-WorldFolderName([string]$name) {
  if ([string]::IsNullOrWhiteSpace($name) -or $name.Length -gt 200) { return $false }
  if ($name -eq '.' -or $name.Contains('..')) { return $false }
  if ($name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { return $false }
  if ($name.EndsWith('.', [StringComparison]::Ordinal) -or $name.EndsWith(' ', [StringComparison]::Ordinal)) { return $false }
  if ($name -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\..*)?$') { return $false }
  return $true
}

# backup_2026-12-06_01-23-45.zip -> "06.12.2026 01:23" (Turkish) or "2026-12-06 01:23" (English)
function Format-BackupDate([string]$name) {
  if ($name -match '^backup_(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})-(\d{2})\.zip$') {
    if ((Get-CurrentLanguage) -ceq 'en') { return ($Matches[1] + '-' + $Matches[2] + '-' + $Matches[3] + ' ' + $Matches[4] + ':' + $Matches[5]) }
    return ($Matches[3] + '.' + $Matches[2] + '.' + $Matches[1] + ' ' + $Matches[4] + ':' + $Matches[5])
  }
  return $name
}

# One-line result JSON; ASCII only (ConvertTo-JsonEscaped), so the console code page cannot corrupt it.
function Get-ResultLine([bool]$done, [string]$message) {
  $t = 'false'
  if ($done) { $t = 'true' }
  $safetyBackupJson = 'null'
  if ($script:safetyBackup) { $safetyBackupJson = '"' + (ConvertTo-JsonEscaped $script:safetyBackup) + '"' }
  return ('{"Ok":' + $t + ',"Message":"' + (ConvertTo-JsonEscaped $message) + '","SafetyBackup":' + $safetyBackupJson + '}')
}

# Puts everything back as it was before step 5 (Java dimension folders in reverse order, then the world). $true if all of it worked.
function Undo-WorldMoves {
  try {
    for ($i = $dimMoves.Count - 1; $i -ge 0; $i--) {
      $m = $dimMoves[$i]
      if ($m.Placed) { [IO.Directory]::Move($m.Target, $m.Temp); $m.Placed = $false }
      if ($m.Previous) { [IO.Directory]::Move($m.Previous, $m.Target); $m.Previous = $null }
    }
    if (Test-Path -LiteralPath $targetWorld) { [IO.Directory]::Move($targetWorld, $tempWorld) }
    if ($script:previousFolder) { [IO.Directory]::Move($script:previousFolder, $targetWorld); $script:previousFolder = $null }
    return $true
  } catch { return $false }
}

$created = $false
$mutex = $null
try { $mutex = New-Object System.Threading.Mutex($true, $MaintenanceMutexName, [ref]$created) } catch { $created = $false }
if (-not $created) {
  if ($mutex) { $mutex.Dispose() }
  [Console]::Out.WriteLine((Get-ResultLine $false (Get-LocalizedText 'Başka bir geri yükleme sürüyor; bitmesini bekleyin.' 'Another restore is running; wait for it to finish.')))
  exit 1
}

$done = $false
$message = $null
$backupPath = $null
$tempRoot = $null      # <RootDir>\app\restore\<guid>
$tempWorld = $null    # world extracted from the backup
$tempKeep = $false
$previousFolder = $null   # the world's current state stays here while it is being replaced
$dimMoves = New-Object System.Collections.Generic.List[object]   # Java dimension folders: Target, Temp, Previous, Placed
$targetWorld = $null
try {
  Initialize-Folders
  $script:record = New-Object IO.StreamWriter((Join-Path $LogsDir ('restore_' + $Time + '.log')), $true, $utf8)
  $script:record.AutoFlush = $true
  Write-Log ((Get-LocalizedText 'İstek: yedek "{0}", dünya "{1}".' 'Request: backup "{0}", world "{1}".') -f $Backup, $World)

  # 1. The server and updates must be stopped (checked after the restore lock is taken).
  if (Test-HostRunning) { Stop-WithError (Get-LocalizedText 'Sunucu çalışıyor. Geri yüklemek için önce sunucuyu kapatın.' 'The server is running. Stop the server before restoring.') }
  if ((Test-UpdateRunning) -or (Test-AutoUpdateRunning)) { Stop-WithError (Get-LocalizedText 'Sunucu güncelleniyor. Güncelleme bitince yeniden deneyin.' 'The server is being updated. Try again when the update finishes.') }
  if (Test-AppUpdateRunning) { Stop-WithError (Get-LocalizedText 'Sunucu Paneli güncelleniyor. Bitince yeniden deneyin.' 'The Server Panel is being updated. Try again when it finishes.') }
  if ((Get-ServerProcesses).Count -gt 0) { Stop-WithError ((Get-LocalizedText 'Sunucu ({0}) çalışıyor. Geri yüklemek için önce sunucuyu kapatın.' 'The server ({0}) is running. Stop the server before restoring.') -f $ServerExeName) }

  # 2. Inputs.
  if ([string]::IsNullOrWhiteSpace($Backup)) { Stop-WithError (Get-LocalizedText 'Yedek dosyası belirtilmedi.' 'No backup file was given.') }
  try {
    $backupPath = $Backup.Trim()
    if (-not [IO.Path]::IsPathRooted($backupPath)) { $backupPath = [IO.Path]::Combine($BackupsDir, $backupPath) }
    $backupPath = [IO.Path]::GetFullPath($backupPath)
  } catch { Stop-WithError (Get-LocalizedText 'Geçersiz yedek dosyası yolu.' 'Invalid backup file path.') }
  $backupName = [IO.Path]::GetFileName($backupPath)
  $backupFolder = [IO.Path]::GetDirectoryName($backupPath)
  $backupsFull = [IO.Path]::GetFullPath($BackupsDir).TrimEnd('\')
  if (-not $backupFolder -or -not [string]::Equals($backupFolder.TrimEnd('\'), $backupsFull, [StringComparison]::OrdinalIgnoreCase) -or $backupName -notmatch '^backup_[0-9_-]+\.zip$') {
    Stop-WithError (Get-LocalizedText 'Geçersiz yedek dosyası: yalnızca backups klasöründeki backup_....zip dosyaları geri yüklenebilir.' 'Invalid backup file: only backup_....zip files in the backups folder can be restored.')
  }
  if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) { Stop-WithError ((Get-LocalizedText 'Yedek dosyası bulunamadı: ' 'Backup file not found: ') + $backupName) }
  if (-not (Test-WorldFolderName $World)) { Stop-WithError (Get-LocalizedText 'Geçersiz dünya adı.' 'Invalid world name.') }
  if (($GameMode -and @('survival', 'creative', 'adventure') -cnotcontains $GameMode) -or ($Difficulty -and @('peaceful', 'easy', 'normal', 'hard') -cnotcontains $Difficulty)) {
    Stop-WithError (Get-LocalizedText 'Geçersiz oyun modu ya da zorluk.' 'Invalid game mode or difficulty.')
  }
  if (-not (Test-Path -LiteralPath $PropertiesFile -PathType Leaf)) { Stop-WithError (Get-LocalizedText 'server.properties bulunamadı; kurulum eksik görünüyor. Geri yükleme yapılmadı.' 'server.properties not found; the installation looks incomplete. Nothing was restored.') }

  # 3. Extract only this world to a temp folder. Done BEFORE the safety backup: because of the backup limit the
  #    safety backup may delete the (oldest) backup being restored.
  Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
  if (Test-Path -LiteralPath $RestoreDir) {
    foreach ($k in @(Get-ChildItem -LiteralPath $RestoreDir -Directory -Force)) {
      # A half-done extraction is deleted; a kept folder (KEEP.txt) is not, because the world in it is the only copy.
      if ($k.Name -match '^[0-9a-f]{32}$' -and -not (Test-Path -LiteralPath (Join-Path $k.FullName 'KEEP.txt'))) {
        Remove-Item -LiteralPath $k.FullName -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log ((Get-LocalizedText 'Yarım kalmış bir geri yüklemeden kalan geçici klasör silindi: ' 'Deleted a temporary folder left by an unfinished restore: ') + $k.FullName)
      }
      else { Write-Log ((Get-LocalizedText 'WARNING: önceki bir geri yüklemeden kalan klasör var (silinmedi): ' 'WARNING: a folder from an earlier restore is still there (not deleted): ') + $k.FullName) }
    }
  }
  $tempRoot = Join-Path $RestoreDir ([Guid]::NewGuid().ToString('N'))
  $tempWorld = Join-Path $tempRoot $World
  [void][IO.Directory]::CreateDirectory($tempWorld)
  # Java: the dimension folders are extracted next to the world (only if the backup has them).
  $folders = @($World)
  if ($isJava) { $folders += @(($World + '_nether'), ($World + '_the_end')) }
  $fileCount = 0
  Write-Log ((Get-LocalizedText 'Yedek açılıyor: ' 'Opening the backup: ') + $backupName)
  $zip = $null
  try { $zip = [IO.Compression.ZipFile]::OpenRead($backupPath) } catch { Stop-WithError ((Get-LocalizedText 'Yedek dosyası açılamadı (bozuk olabilir): ' 'Could not open the backup file (it may be damaged): ') + (Get-ErrorText $_)) }
  try {
    foreach ($folder in $folders) {
      $tempFull = [IO.Path]::GetFullPath((Join-Path $tempRoot $folder)).TrimEnd('\') + '\'
      $prefix = 'worlds/' + $folder + '/'
      foreach ($g in $zip.Entries) {
        $name = $g.FullName.Replace('\', '/')
        if (-not $name.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $relative = $name.Substring($prefix.Length)
        if ($relative.Length -eq 0) { continue }
        # Zip-slip protection: the target path is resolved and must stay inside the temp folder.
        $target = $null
        try { $target = [IO.Path]::GetFullPath($tempFull + $relative.Replace('/', '\')) } catch { $target = $null }
        if (-not $target -or -not $target.StartsWith($tempFull, [StringComparison]::OrdinalIgnoreCase)) {
          Stop-WithError ((Get-LocalizedText 'Yedekte güvenli olmayan bir dosya yolu var ("{0}"); geri yükleme yapılmadı.' 'The backup contains an unsafe file path ("{0}"); nothing was restored.') -f $g.FullName)
        }
        if ($name.EndsWith('/', [StringComparison]::Ordinal)) { [void][IO.Directory]::CreateDirectory($target); continue }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        [IO.Compression.ZipFileExtensions]::ExtractToFile($g, $target, $false)
        if ($folder -ceq $World) { $fileCount++ }
      }
    }
  } catch [System.ApplicationException] { throw }
  catch { Stop-WithError ((Get-LocalizedText 'Yedek açılamadı: ' 'Could not extract the backup: ') + (Get-ErrorText $_)) }
  finally { $zip.Dispose() }
  if ($fileCount -eq 0) { Stop-WithError ((Get-LocalizedText 'Yedekte "{0}" adlı dünya yok.' 'The backup has no world named "{0}".') -f $World) }
  if (-not (Test-Path -LiteralPath (Join-Path $tempWorld 'level.dat') -PathType Leaf)) { Stop-WithError ((Get-LocalizedText 'Yedekteki "{0}" dünyasında level.dat yok; geri yükleme yapılmadı.' 'The world "{0}" in the backup has no level.dat; nothing was restored.') -f $World) }
  Write-Log ((Get-LocalizedText 'Yedekten {0} dosya açıldı.' 'Files extracted from the backup: {0}.') -f $fileCount)

  # 4. Safety backup of the current state (a normal backup; the backup limit applies).
  Write-Log (Get-LocalizedText 'Dünyaların şimdiki hali yedekleniyor (güvenlik yedeği)...' 'Backing up the current worlds (safety backup)...')
  $y = $null
  # The backup being restored is not deleted by the limit (if the restore stops half-way, the world is still in that backup).
  try { $y = New-Backup -Keep $backupName } catch { Stop-WithError ((Get-LocalizedText 'Güvenlik yedeği alınamadı: {0} Hiçbir şey değiştirilmedi.' 'Could not make the safety backup: {0} Nothing was changed.') -f (Get-ErrorText $_)) }
  $script:safetyBackup = [IO.Path]::GetFileName($y.Path)
  Write-Log ((Get-LocalizedText 'Güvenlik yedeği alındı: {0} ({1} MB).' 'Safety backup saved: {0} ({1} MB).') -f $script:safetyBackup, $y.MB)
  foreach ($s in @($y.Deleted)) { Write-Log ((Get-LocalizedText 'Eski yedek silindi: ' 'Old backup deleted: ') + $s) }
  if ($y.Kept) { Write-Log ((Get-LocalizedText 'Geri yüklenen yedek, yedek sayısı sınırına rağmen silinmedi: ' 'The backup being restored was kept despite the backup limit: ') + $y.Kept) }
  $sourceDeleted = @($y.Deleted) -contains $backupName

  # 5. Replace the world folder (a move on the same disk: fast and atomic). If it fails, the old folder is put back.
  if ((Get-ServerProcesses).Count -gt 0) { Stop-WithError ((Get-LocalizedText 'Sunucu ({0}) bu sırada başlatılmış; geri yükleme yapılmadı.' 'The server ({0}) was started in the meantime; nothing was restored.') -f $ServerExeName) }
  $worldsFolder = $WorldsDir
  [void][IO.Directory]::CreateDirectory($worldsFolder)
  $targetWorld = Join-Path $worldsFolder $World
  if (Test-Path -LiteralPath $targetWorld) {
    $path = Join-Path $RestoreDir ('previous-' + $World + '-' + $Time)
    try { [IO.Directory]::Move($targetWorld, $path) }
    catch { Stop-WithError ((Get-LocalizedText 'Dünya klasörü taşınamadı (içindeki bir dosya kullanılıyor olabilir): {0} Dünya eski haliyle bırakıldı.' 'Could not move the world folder (a file in it may be in use): {0} The world was left as it was.') -f (Get-ErrorText $_)) }
    $previousFolder = $path
    Write-Log ((Get-LocalizedText 'Dünyanın şimdiki hali geçici olarak taşındı: ' 'The current world was moved aside temporarily: ') + $previousFolder)
  }
  try { [IO.Directory]::Move($tempWorld, $targetWorld) }
  catch {
    $reason = Get-ErrorText $_
    if ($previousFolder) {
      try { [IO.Directory]::Move($previousFolder, $targetWorld); $previousFolder = $null }
      catch { Stop-WithError ((Get-LocalizedText 'Dünya yerine konamadı ({0}) ve eski klasör geri taşınamadı. Dünyanın eski hali şurada: {1} (güvenlik yedeğinde de var).' 'Could not put the world in place ({0}), and the old folder could not be moved back. The previous world is here: {1} (it is also in the safety backup).') -f $reason, $previousFolder) }
    }
    Stop-WithError ((Get-LocalizedText 'Dünya yerine konamadı: {0} Dünya eski haliyle bırakıldı.' 'Could not put the world in place: {0} The world was left as it was.') -f $reason)
  }
  Write-Log ((Get-LocalizedText 'Yedekteki dünya yerine kondu: ' 'The world from the backup is in place: ') + $targetWorld)
  # Java: the dimension folders are replaced too (a dimension the backup does not have is moved aside, so the world is not mixed).
  if ($isJava) {
    try {
      foreach ($dim in @(($World + '_nether'), ($World + '_the_end'))) {
        $m = [pscustomobject]@{ Target = (Join-Path $worldsFolder $dim); Temp = (Join-Path $tempRoot $dim); Previous = $null; Placed = $false }
        $dimMoves.Add($m)
        if (Test-Path -LiteralPath $m.Target) {
          $m.Previous = Join-Path $RestoreDir ('previous-' + $dim + '-' + $Time)
          [IO.Directory]::Move($m.Target, $m.Previous)
        }
        if (Test-Path -LiteralPath $m.Temp) { [IO.Directory]::Move($m.Temp, $m.Target); $m.Placed = $true; Write-Log ((Get-LocalizedText 'Boyut klasörü yerine kondu: ' 'Dimension folder in place: ') + $m.Target) }
      }
    } catch {
      $reason = Get-ErrorText $_
      if (Undo-WorldMoves) { Stop-WithError ((Get-LocalizedText 'Dünya yerine konamadı: {0} Dünya eski haliyle bırakıldı.' 'Could not put the world in place: {0} The world was left as it was.') -f $reason) }
      Stop-WithError ((Get-LocalizedText 'Dünya yerine konamadı ({0}) ve değişiklik geri alınamadı. Dünyanın eski hali şurada: {1} (güvenlik yedeğinde de var).' 'Could not put the world in place ({0}), and the change could not be undone. The previous world is here: {1} (it is also in the safety backup).') -f $reason, $RestoreDir)
    }
  }

  # 6. Select this world: level-name (and, if given, gamemode / difficulty) change in server.properties in one go.
  try {
    $changes = [ordered]@{ 'level-name' = $World }
    if ($GameMode) { $changes['gamemode'] = $GameMode }
    if ($Difficulty) { $changes['difficulty'] = $Difficulty }
    $different = @($changes.Keys | Where-Object { (Read-ServerProperty $_) -cne $changes[$_] })
    if ($different.Count -eq 0) { Write-Log (Get-LocalizedText 'Bu dünya ve ayarları zaten seçili; server.properties değişmedi.' 'This world and its settings are already selected; server.properties was not changed.') }
    else { Write-ServerProperty $changes; Write-Log ('server.properties: ' + (($different | ForEach-Object { $_ + '=' + $changes[$_] }) -join ', ')) }
  } catch {
    $reason = Get-ErrorText $_
    $backTaken = Undo-WorldMoves
    if ($backTaken) { Stop-WithError ((Get-LocalizedText 'server.properties güncellenemedi: {0} Dünya eski haliyle bırakıldı.' 'Could not update server.properties: {0} The world was left as it was.') -f $reason) }
    $suffix = ''
    if ($previousFolder) { $suffix = (Get-LocalizedText ' Dünyanın eski hali şurada: {0}.' ' The previous world is here: {0}.') -f $previousFolder }
    Stop-WithError (((Get-LocalizedText 'server.properties güncellenemedi ({0}) ve değişiklik geri alınamadı.' 'Could not update server.properties ({0}), and the change could not be undone.') -f $reason) + $suffix + ((Get-LocalizedText ' Güvenlik yedeği: {0}.' ' Safety backup: {0}.') -f $script:safetyBackup))
  }

  # 7. Temp folders (the old state is in the safety backup).
  $done = $true
  if ($previousFolder) {
    try { Remove-Item -LiteralPath $previousFolder -Recurse -Force; Write-Log (Get-LocalizedText 'Dünyanın eski hali silindi (güvenlik yedeğinde duruyor).' 'Deleted the previous world (it is kept in the safety backup).') }
    catch { Write-Log ((Get-LocalizedText 'WARNING: dünyanın eski hali silinemedi: ' 'WARNING: could not delete the previous world: ') + $previousFolder + ' (' + (Get-ErrorText $_) + ')') }
    $previousFolder = $null
  }
  foreach ($m in $dimMoves) {
    if ($m.Previous) {
      try { Remove-Item -LiteralPath $m.Previous -Recurse -Force }
      catch { Write-Log ((Get-LocalizedText 'WARNING: boyut klasörünün eski hali silinemedi: ' 'WARNING: could not delete the previous dimension folder: ') + $m.Previous + ' (' + (Get-ErrorText $_) + ')') }
    }
  }
  $message = (Get-LocalizedText '"{0}" dünyası {1} tarihli yedekten geri yüklendi; sunucu başlatıldığında bu dünya açılır. Dünyanın önceki hali güvenlik yedeğinde: {2}.' 'The world "{0}" was restored from the backup of {1}; it opens when the server starts. The previous state of the world is in the safety backup: {2}.') -f $World, (Format-BackupDate $backupName), $script:safetyBackup
  if ($sourceDeleted) { $message += (Get-LocalizedText ' Not: geri yüklenen yedek en eskisiydi; yedek sayısı sınırı ({0}) yüzünden listeden silindi.' ' Note: the restored backup was the oldest one; it was removed from the list because of the backup limit ({0}).') -f $BackupCount }
  Write-Log $message
} catch {
  $done = $false
  if ($_.Exception -is [System.ApplicationException]) { $message = $_.Exception.Message }
  else { $message = (Get-LocalizedText 'Geri yükleme beklenmedik bir hatayla durdu: ' 'The restore stopped with an unexpected error: ') + (Get-ErrorText $_) }
  # If the safety backup deleted the (oldest) backup being restored, the extracted world is now the only copy: it is not
  # deleted but moved to a name that the temp folder cleanup does not touch.
  if ($tempWorld -and $backupPath -and (Test-Path -LiteralPath $tempWorld) -and -not (Test-Path -LiteralPath $backupPath) -and
      @(Get-ChildItem -LiteralPath $tempWorld -Force -ErrorAction SilentlyContinue).Count -gt 0) {
    $stored = Join-Path $RestoreDir ('recovered-' + $World + '-' + $Time)
    try { [IO.Directory]::Move($tempWorld, $stored) }
    catch {
      $stored = $tempWorld; $tempKeep = $true
      # The next restore deletes half-done extractions; while this marker file exists, this folder is not deleted.
      try { [IO.File]::WriteAllText((Join-Path $tempRoot 'KEEP.txt'), $backupName, $utf8) } catch { }
    }
    $message += (Get-LocalizedText ' Geri yüklenmek istenen yedek artık yok; içindeki dünya şurada saklandı: ' ' The backup you wanted to restore no longer exists; the world from it was saved here: ') + $stored
  }
  Write-Log ('ERROR: ' + $message)
} finally {
  if ($tempRoot -and -not $tempKeep -and (Test-Path -LiteralPath $tempRoot)) { Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue }
  try {
    if ((Test-Path -LiteralPath $RestoreDir) -and @(Get-ChildItem -LiteralPath $RestoreDir -Force).Count -eq 0) { Remove-Item -LiteralPath $RestoreDir -Force }
  } catch { }
  try {
    $all = @(Get-ChildItem -LiteralPath $LogsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'restore_*.log' } | Sort-Object Name -Descending)
    if ($all.Count -gt $RestoreLogCount) { $all[$RestoreLogCount..($all.Count - 1)] | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue } }
  } catch { }
  if ($script:record) { try { $script:record.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}

if (-not $Panel) {
  Write-Host ''
  if ($done) { Write-Host $message -ForegroundColor Green } else { Write-Host $message -ForegroundColor Red }
}
[Console]::Out.WriteLine((Get-ResultLine $done $message))
[Console]::Out.Flush()
if ($done) { exit 0 }
exit 1

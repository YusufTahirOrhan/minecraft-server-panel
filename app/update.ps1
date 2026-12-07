# Updates the Bedrock server to the latest stable version published by Microsoft.
# Started from the panel's Version card; it can also be run by hand:
#   powershell -NoProfile -ExecutionPolicy Bypass -File "<install folder>\app\update.ps1"
# The server lives in <install folder>\bedrock. Kept: worlds\ (the worlds), backups\, server.properties, allowlist.json, permissions.json.
# A backup is made before the update. The old version's files are moved to app\update\old-<version>\
# (only the previous version is kept). If a step fails, the change is undone.
# -FirstInstall: downloads and installs the server while bedrock_server.exe does not exist yet (called by the setup program).
# There is no version comparison, backup or old-<version> folder; progress is written to the console. Items in the folder
# with the same names as the package's are not deleted but moved to app\update\pre-setup_<time>\.
# Does not run while a restore from backup (restore.ps1) is running.
param(
  [switch]$Panel,       # started from the panel (no window)
  [switch]$SameVersion,   # reinstall even if the version is the same (for testing)
  [switch]$FirstInstall   # first install: downloads and installs the server while bedrock_server.exe does not exist
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'common.ps1')

$UpdateFile = Join-Path $AppDir 'update.json'
$WorkDir     = Join-Path $AppDir 'update'
$KeptFiles     = @('server.properties', 'allowlist.json', 'permissions.json')   # left untouched if present
$Skipped     = @('worlds', 'backups')   # never replaced (backups is not in the package; listed so it can never be moved aside)
$VersionsUrl = 'https://net-secondary.web.minecraft-services.net/api/v1.0/download/links'
$UserAgent      = 'MinecraftServerPanel/3.0'
$utf8        = New-Object Text.UTF8Encoding($false)
$Operation       = Get-LocalizedText 'güncelleme' 'the update'
if ($FirstInstall) { $Operation = Get-LocalizedText 'setup' 'the installation' }

$info = [ordered]@{
  Status     = 'running'   # running | done | upToDate | error
  Pid       = $PID
  Stage     = (Get-LocalizedText 'Hazırlanıyor' 'Preparing')
  Percent     = 0
  Message     = $null
  Old      = $null
  New      = $null
  Start = (Get-Date).ToString('s')
  End     = $null
}
$script:lastWrite = [datetime]::MinValue
$script:record = $null

function Write-Log([string]$m) {
  $label = 'Update'
  if ($FirstInstall) { $label = 'Install' }
  $line = '[' + $label + ' ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '] ' + $m
  if ($script:record) { try { $script:record.WriteLine($line) } catch { } }
  if (-not $Panel) { Write-Host $line }
}

# Progress is written to update.json for the panel (at most every 400 ms).
function Write-UpdateProgress([switch]$Force) {
  if (-not $Force -and ((Get-Date) - $script:lastWrite).TotalMilliseconds -lt 400) { return }
  $script:lastWrite = Get-Date
  $temp = $UpdateFile + '.tmp'
  try {
    [IO.File]::WriteAllText($temp, ($info | ConvertTo-Json), $utf8)
    for ($i = 0; $i -lt 10; $i++) {
      try { Move-Item -LiteralPath $temp -Destination $UpdateFile -Force -ErrorAction Stop; return } catch { Start-Sleep -Milliseconds 50 }
    }
  } catch { }
}

function Set-UpdateStage([string]$name, [double]$percent) {
  $info.Stage = $name
  $info.Percent = $percent
  Write-UpdateProgress -Force
  Write-Log $name
}

function Invoke-FileDownload([string]$url, [string]$target) {
  $ids = @($UserAgent, 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)')
  for ($k = 0; $k -lt $ids.Count; $k++) {
    $request = [Net.HttpWebRequest]::Create($url)
    $request.UserAgent = $ids[$k]
    $request.Timeout = 30000
    $request.ReadWriteTimeout = 60000
    try { $response = $request.GetResponse() }
    catch [Net.WebException] {
      $code = 0
      if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
      if ($code -eq 403 -and $k -eq 0) { Write-Log (Get-LocalizedText 'İndirme sunucusu isteği reddetti (403); farklı istemci kimliğiyle yeniden deneniyor.' 'The download server refused the request (403); retrying with a different client identity.'); continue }
      throw
    }
    try {
      $total = $response.ContentLength
      $inStream = $response.GetResponseStream()
      $outStream = New-Object IO.FileStream($target, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
      try {
        $buffer = New-Object byte[] 262144
        $received = 0L
        $lastTens = 0
        while (($n = $inStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
          $outStream.Write($buffer, 0, $n)
          $received += $n
          if ($total -gt 0) {
            $info.Percent = [math]::Round(3 + 77 * $received / $total, 1)
            $info.Stage = (Get-LocalizedText 'İndiriliyor ({0:N0} / {1:N0} MB)' 'Downloading ({0:N0} / {1:N0} MB)') -f ($received / 1MB), ($total / 1MB)
            $tens = [math]::Floor(10 * $received / $total)
            if (-not $Panel -and $tens -gt $lastTens) { $lastTens = $tens; Write-Host ('  %' + (10 * $tens)) }
          } else {
            $info.Stage = (Get-LocalizedText 'İndiriliyor ({0:N0} MB)' 'Downloading ({0:N0} MB)') -f ($received / 1MB)
          }
          Write-UpdateProgress
        }
      } finally { $outStream.Dispose(); $inStream.Dispose() }
      if ($total -gt 0 -and $received -ne $total) { throw ((Get-LocalizedText 'İndirme yarıda kesildi ({0:N0} / {1:N0} bayt).' 'The download was cut off ({0:N0} / {1:N0} bytes).') -f $received, $total) }
      Write-Log ((Get-LocalizedText 'İndirildi: {0:N1} MB' 'Downloaded: {0:N1} MB') -f ($received / 1MB))
      return
    } finally { $response.Dispose() }
  }
}

# Moves the moved items back to their old places in reverse order. Returns $true if all were undone.
function Undo-ServerUpdate($moved, [string]$oldFolder, [string]$newFolder) {
  $done = $true
  for ($i = $moved.Count - 1; $i -ge 0; $i--) {
    $t = $moved[$i]
    $target = Join-Path $BedrockDir $t.Name
    try {
      if (Test-Path -LiteralPath $target) { Move-Item -LiteralPath $target -Destination (Join-Path $newFolder $t.Name) }
      if ($t.Old) { Move-Item -LiteralPath (Join-Path $oldFolder $t.Name) -Destination $target }
    } catch {
      $done = $false
      Write-Log ((Get-LocalizedText 'ERROR: geri alınamadı: ' 'ERROR: could not undo: ') + $t.Name + ' (' + $_.Exception.Message + ')')
    }
  }
  return $done
}

$created = $false
$mutex = New-Object System.Threading.Mutex($true, $UpdateMutexName, [ref]$created)
if (-not $created) {
  $mutex.Dispose()
  if (-not $Panel) { Write-Host (Get-LocalizedText 'Güncelleme zaten sürüyor.' 'An update is already running.') }
  exit 1
}

$exitCode = 0
$part = $null
$newFolder = $null
try {
  Initialize-Folders
  New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
  $logPath = Join-Path $LogsDir ('update_' + (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss') + '.log')
  $script:record = New-Object IO.StreamWriter($logPath, $true, $utf8)
  $script:record.AutoFlush = $true
  Write-UpdateProgress -Force

  if (Test-MaintenanceRunning) { throw (Get-LocalizedText 'Yedekten geri yükleme sürüyor. Geri yükleme bitince yeniden deneyin.' 'A backup is being restored. Try again when the restore finishes.') }
  if ($FirstInstall) {
    if (Test-Path -LiteralPath $ServerExe) { throw ((Get-LocalizedText 'Sunucu zaten kurulu ({0}). Güncellemek için update.ps1''yi -FirstInstall olmadan çalıştırın.' 'The server is already installed ({0}). To update it, run update.ps1 without -FirstInstall.') -f $ServerExe) }
    $installed = $null
    Write-Log ((Get-LocalizedText 'Minecraft sunucusu şu klasöre kurulacak: ' 'The Minecraft server will be installed in: ') + $BedrockDir)
  } else {
    if ((Test-HostRunning) -or (Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Sunucu çalışıyor. Güncellemek için önce sunucuyu kapatın.' 'The server is running. Stop the server before updating.') }
    if (-not (Test-Path -LiteralPath $ServerExe)) { throw ((Get-LocalizedText 'Sunucu programı bulunamadı: {0}. Sunucu kurulu değil; Setup.cmd ile kurun.' 'Server program not found: {0}. The server is not installed; install it with Setup.cmd.') -f $ServerExe) }
    $installed = (Get-Item -LiteralPath $ServerExe).VersionInfo.FileVersion
  }
  $info.Old = $installed

  Set-UpdateStage (Get-LocalizedText 'En son sürüm öğreniliyor' 'Checking for the latest version') 1
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]12288
  $list = Invoke-RestMethod -Uri $VersionsUrl -UserAgent $UserAgent -TimeoutSec 30
  $address = @($list.result.links | Where-Object { $_.downloadType -eq 'serverBedrockWindows' } | ForEach-Object { [string]$_.downloadUrl })[0]
  if (-not $address) { throw (Get-LocalizedText 'Windows sunucusunun indirme adresi bulunamadı.' 'Could not find the download address of the Windows server.') }
  $u = [Uri]$address
  if ($u.Scheme -ne 'https' -or $u.Host -ne 'www.minecraft.net') { throw ((Get-LocalizedText 'Beklenmeyen indirme adresi: ' 'Unexpected download address: ') + $address) }
  $m = [regex]::Match($u.AbsolutePath, '/bedrock-server-(\d+(?:\.\d+){1,3})\.zip$')
  if (-not $m.Success) { throw ((Get-LocalizedText 'İndirme adresinden sürüm okunamadı: ' 'Could not read the version from the download address: ') + $address) }
  $targetVersion = $m.Groups[1].Value
  $info.New = $targetVersion
  if ($FirstInstall) { Write-Log ((Get-LocalizedText 'En son sürüm: ' 'Latest version: ') + $targetVersion) }
  else { Write-Log ((Get-LocalizedText 'Kurulu sürüm: {0}, en son sürüm: {1}' 'Installed version: {0}, latest version: {1}') -f $installed, $targetVersion) }

  if (-not $FirstInstall -and -not $SameVersion -and [Version]$targetVersion -le [Version]$installed) {
    $info.Status = 'upToDate'
    $info.Stage = Get-LocalizedText 'Güncel' 'Up to date'
    $info.Percent = 100
    $info.Message = (Get-LocalizedText 'Sunucu zaten en son sürümde ({0}).' 'The server is already on the latest version ({0}).') -f $installed
    Write-Log $info.Message
    return
  }

  $zip = Join-Path $WorkDir ('bedrock-server-' + $targetVersion + '.zip')
  $part = $zip + '.part'
  Remove-Item -LiteralPath $zip, $part -Force -ErrorAction SilentlyContinue
  Set-UpdateStage (Get-LocalizedText 'İndiriliyor' 'Downloading') 3
  Invoke-FileDownload $address $part
  Move-Item -LiteralPath $part -Destination $zip
  $part = $zip

  Set-UpdateStage (Get-LocalizedText 'Dosyalar açılıyor' 'Extracting files') 81
  $newFolder = Join-Path $WorkDir ('new-' + $targetVersion)
  if (Test-Path -LiteralPath $newFolder) { Remove-Item -LiteralPath $newFolder -Recurse -Force }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  [IO.Compression.ZipFile]::ExtractToDirectory($zip, $newFolder)
  Remove-Item -LiteralPath $zip -Force
  $part = $null

  Set-UpdateStage (Get-LocalizedText 'Microsoft imzası doğrulanıyor' 'Verifying the Microsoft signature') 88
  $newExe = Join-Path $newFolder 'bedrock_server.exe'
  if (-not (Test-Path -LiteralPath $newExe)) { throw (Get-LocalizedText 'İndirilen pakette bedrock_server.exe bulunamadı.' 'bedrock_server.exe was not found in the downloaded package.') }
  $signature = Get-AuthenticodeSignature -LiteralPath $newExe
  if ($signature.Status -ne 'Valid' -or -not $signature.SignerCertificate -or $signature.SignerCertificate.Subject -notmatch '(^|,\s*)O=Microsoft Corporation(,|$)') {
    throw ((Get-LocalizedText 'bedrock_server.exe imzası doğrulanamadı ({0}); {1} yapılmadı.' 'Could not verify the bedrock_server.exe signature ({0}); {1} was not done.') -f $signature.Status, $Operation)
  }
  $packageVersion = (Get-Item -LiteralPath $newExe).VersionInfo.FileVersion
  if ([Version]$packageVersion -ne [Version]$targetVersion) { throw ((Get-LocalizedText 'Paketteki sürüm ({0}) beklenenle ({1}) uyuşmuyor; {2} yapılmadı.' 'The version in the package ({0}) does not match the expected one ({1}); {2} was not done.') -f $packageVersion, $targetVersion, $Operation) }
  Write-Log ((Get-LocalizedText 'İmza geçerli: {0}. Paket sürümü {1}.' 'Signature valid: {0}. Package version {1}.') -f $signature.SignerCertificate.Subject, $packageVersion)

  if ($FirstInstall) {
    if ((Get-ServerProcesses).Count -gt 0 -or (Test-Path -LiteralPath $ServerExe)) { throw (Get-LocalizedText 'Bu sırada klasöre başka bir sunucu kurulmuş; kurulum yapılmadı.' 'Another server was installed in the folder in the meantime; nothing was installed.') }
    Set-UpdateStage (Get-LocalizedText 'Sunucu dosyaları yerleştiriliyor' 'Placing the server files') 96
    # Created only if the folder has an item with the same name (it is moved instead of deleted).
    $oldFolder = Join-Path $WorkDir ('pre-setup_' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  } else {
    if ((Test-HostRunning) -or (Get-ServerProcesses).Count -gt 0) { throw (Get-LocalizedText 'Sunucu bu sırada başlatılmış; güncelleme yapılmadı.' 'The server was started in the meantime; the update was not done.') }
    Set-UpdateStage (Get-LocalizedText 'Yedek alınıyor' 'Making a backup') 90
    $y = New-Backup
    Write-Log ((Get-LocalizedText 'Yedek alındı: {0} ({1} MB).' 'Backup saved: {0} ({1} MB).') -f $y.Path, $y.MB)

    Set-UpdateStage (Get-LocalizedText 'Sunucu dosyaları değiştiriliyor' 'Replacing the server files') 96
    $oldFolder = Join-Path $WorkDir ('old-' + $installed)
    if (Test-Path -LiteralPath $oldFolder) { $oldFolder += '_' + (Get-Date -Format 'yyyyMMdd-HHmmss') }
    New-Item -ItemType Directory -Path $oldFolder | Out-Null
  }
  $moved = New-Object System.Collections.Generic.List[object]
  try {
    foreach ($o in @(Get-ChildItem -LiteralPath $newFolder -Force)) {
      if ($Skipped -contains $o.Name) { continue }
      $target = Join-Path $BedrockDir $o.Name
      $isExists = Test-Path -LiteralPath $target
      if ($isExists -and $KeptFiles -contains $o.Name) { continue }
      if ($isExists) {
        if (-not (Test-Path -LiteralPath $oldFolder)) { New-Item -ItemType Directory -Path $oldFolder | Out-Null }
        Move-Item -LiteralPath $target -Destination (Join-Path $oldFolder $o.Name)
      }
      $moved.Add([pscustomobject]@{ Name = $o.Name; Old = $isExists })
      Move-Item -LiteralPath $o.FullName -Destination $target
    }
    $newInstalled = (Get-Item -LiteralPath $ServerExe).VersionInfo.FileVersion
    if ([Version]$newInstalled -ne [Version]$packageVersion) { throw ((Get-LocalizedText 'kurulumdan sonra sürüm {0} görünüyor (beklenen {1})' 'after installing, the version shows as {0} (expected {1})') -f $newInstalled, $packageVersion) }
  } catch {
    $reason = $_.Exception.Message
    Write-Log ((Get-LocalizedText 'ERROR: dosyalar değiştirilemedi: {0} Değişiklikler geri alınıyor.' 'ERROR: could not replace the files: {0} Undoing the changes.') -f $reason)
    if (Undo-ServerUpdate $moved $oldFolder $newFolder) {
      if ((Test-Path -LiteralPath $oldFolder) -and @(Get-ChildItem -LiteralPath $oldFolder -Force).Count -eq 0) { Remove-Item -LiteralPath $oldFolder -Force }
      if ($FirstInstall) { throw ((Get-LocalizedText 'Sunucu dosyaları yerleştirilemedi ({0}). Klasör kurulum öncesindeki haline döndürüldü.' 'Could not place the server files ({0}). The folder was returned to how it was before the installation.') -f $reason) }
      throw ((Get-LocalizedText 'Dosyalar değiştirilemedi ({0}). Eski sürüm yerinde bırakıldı; sunucu eskisi gibi çalışır.' 'Could not replace the files ({0}). The old version was left in place; the server works as before.') -f $reason)
    }
    if ($FirstInstall) {
      $suffix = ''
      if (Test-Path -LiteralPath $oldFolder) { $suffix = (Get-LocalizedText ' Klasörde önceden bulunan öğeler şurada: ' ' The items that were already in the folder are here: ') + $oldFolder }
      throw (((Get-LocalizedText 'Sunucu dosyaları yerleştirilemedi ({0}) ve geri alma tamamlanamadı.' 'Could not place the server files ({0}), and undoing could not be completed.') -f $reason) + $suffix)
    }
    throw ((Get-LocalizedText 'Dosyalar değiştirilemedi ({0}) ve geri alma tamamlanamadı. Eski dosyalar şurada: {1}' 'Could not replace the files ({0}), and undoing could not be completed. The old files are here: {1}') -f $reason, $oldFolder)
  }
  # Packs added to the server folder later (subfolders of behavior_packs / resource_packs) and items in config are
  # moved back into the new version: old-<version> is deleted at the next update. Only those not in the new package; Mojang's
  # own packs that it no longer ships are not moved. Packs added to worlds (worlds\<world>\...) are never touched.
  $privateMoved = New-Object System.Collections.Generic.List[string]
  if (-not $FirstInstall) {
    foreach ($k in 'behavior_packs', 'resource_packs', 'config') {
      $oldAlt = Join-Path $oldFolder $k
      $newAlt = Join-Path $BedrockDir $k
      if (-not (Test-Path -LiteralPath $oldAlt -PathType Container) -or -not (Test-Path -LiteralPath $newAlt -PathType Container)) { continue }
      foreach ($c in @(Get-ChildItem -LiteralPath $oldAlt -Force)) {
        if (Test-Path -LiteralPath (Join-Path $newAlt $c.Name)) { continue }   # came with the new package
        # Only Mojang's own folder names (case-sensitive, exact name); user packs such as 'Vanilla Plus' are moved.
        if ($k -ne 'config' -and $c.Name -cmatch '^((vanilla|chemistry)(_\d+(\.\d+)*)?|vanilla_base|editor|server_(editor_library|library|ui_library)|experimental_[a-z0-9_]+)$') {
          Write-Log ((Get-LocalizedText 'Bilgi: {0} (Mojang paketi) yeni sürümde yok; taşınmadı, eski sürüm klasöründe: {1}' 'Info: {0} (Mojang pack) is not in the new version; it was not moved and is in the old version folder: {1}') -f ($k + '\' + $c.Name), $oldFolder)
          continue
        }
        try { Move-Item -LiteralPath $c.FullName -Destination (Join-Path $newAlt $c.Name); $privateMoved.Add($k + '\' + $c.Name) }
        catch { Write-Log (((Get-LocalizedText 'WARNING: {0} yeni sürüme taşınamadı; eski sürüm klasöründe duruyor: ' 'WARNING: {0} could not be moved to the new version; it stays in the old version folder: ') -f ($k + '\' + $c.Name)) + $_.Exception.Message) }
      }
    }
    if ($privateMoved.Count -gt 0) { Write-Log ((Get-LocalizedText 'Sunucu klasörüne eklenmiş öğeler yeni sürüme taşındı: ' 'Items added to the server folder were moved to the new version: ') + ($privateMoved -join ', ')) }
    $oldAllowlist = Join-Path $oldFolder 'config\default\permissions.json'
    $newAllowlist = Join-Path $BedrockDir 'config\default\permissions.json'
    try {
      if ((Test-Path -LiteralPath $oldAllowlist -PathType Leaf) -and (Test-Path -LiteralPath $newAllowlist -PathType Leaf) -and
          [IO.File]::ReadAllText($oldAllowlist) -cne [IO.File]::ReadAllText($newAllowlist)) {
        Write-Log ((Get-LocalizedText 'WARNING: config\default\permissions.json yeni sürümünkiyle değişti; modül izinlerini elle değiştirdiyseniz yeniden uygulayın (eskisi: {0}).' 'WARNING: config\default\permissions.json was replaced by the new version''s; if you changed module permissions by hand, apply them again (old file: {0}).') -f $oldAllowlist)
      }
    } catch { }
  }
  if (-not $FirstInstall) { Write-Log ((Get-LocalizedText 'Eski sürümün dosyaları saklandı: ' 'The old version''s files were kept in: ') + $oldFolder) }
  elseif (Test-Path -LiteralPath $oldFolder) { Write-Log ((Get-LocalizedText 'Klasörde paketle aynı adlı öğeler vardı; silinmedi, şuraya taşındı: ' 'The folder had items with the same names as the package; they were not deleted but moved to: ') + $oldFolder) }

  Remove-Item -LiteralPath $newFolder -Recurse -Force -ErrorAction SilentlyContinue
  $newFolder = $null
  if (-not $FirstInstall) {
    foreach ($d in @(Get-ChildItem -LiteralPath $WorkDir -Directory | Where-Object { $_.Name -like 'old-*' -and $_.FullName -ne $oldFolder })) {
      Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
      Write-Log ((Get-LocalizedText 'Daha eski sürümün dosyaları silindi: ' 'Deleted the files of an older version: ') + $d.Name)
    }
  }

  $info.Status = 'done'
  $info.Stage = Get-LocalizedText 'Tamamlandı' 'Done'
  $info.Percent = 100
  $info.New = $newInstalled
  if ($FirstInstall) { $info.Message = (Get-LocalizedText 'Minecraft sunucusu ({0}) kuruldu.' 'The Minecraft server ({0}) was installed.') -f $newInstalled }
  else {
    $info.Message = (Get-LocalizedText 'Sunucu {0} sürümünden {1} sürümüne güncellendi.' 'The server was updated from version {0} to {1}.') -f $installed, $newInstalled
    if ($privateMoved.Count -gt 0) { $info.Message += (Get-LocalizedText ' Sunucu klasörüne eklenmiş paketler korundu: ' ' Packs added to the server folder were kept: ') + ($privateMoved -join ', ') + '.' }
  }
  Write-Log $info.Message
} catch {
  $exitCode = 1
  $info.Status = 'error'
  $info.Message = $_.Exception.Message
  Write-Log ('ERROR: ' + $_.Exception.Message)
} finally {
  if ($part) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
  if ($newFolder -and (Test-Path -LiteralPath $newFolder)) { Remove-Item -LiteralPath $newFolder -Recurse -Force -ErrorAction SilentlyContinue }
  if ($info.Status -eq 'running') {
    $info.Status = 'error'
    if ($FirstInstall) { $info.Message = Get-LocalizedText 'Kurulum beklenmedik şekilde durdu.' 'The installation stopped unexpectedly.' } else { $info.Message = Get-LocalizedText 'Güncelleme beklenmedik şekilde durdu.' 'The update stopped unexpectedly.' }
  }
  $info.End = (Get-Date).ToString('s')
  Write-UpdateProgress -Force   # the panel sees the final state before the lock is released
  if ($script:record) { try { $script:record.Dispose() } catch { } }
  try { $mutex.ReleaseMutex() } catch { }
  $mutex.Dispose()
}
exit $exitCode

# Second backup folder (feature 4): the setting rule (common.ps1 Test-SecondBackupFolder), the copy with verification and
# retention (Copy-BackupToSecondFolder) in scratch folders, and the stop flow wiring in server-host.ps1 (text checks).
. (Join-Path $PSScriptRoot 'setup-env.ps1') -TestName 'second-backup'
. $commonPath
$utf8 = New-Object System.Text.UTF8Encoding($false)

# ================= setting rule =================
$good = @('D:\Backups', 'D:\Backups\', 'E:\', 'z:\a b\c', 'C:\Data\OneDrive\Minecraft yedek', ('D:\' + ('a' * 197)))
$bad = @('', 'D:', 'D:Backups', '\\server\share', '\\?\D:\x', 'D:/Backups', 'D:\a\..\b', 'D:\a\.\b', 'D:\a\\b', 'D:\\', 'D:\a.', 'D:\a ', 'D:\a\ b \c ',
  'D:\CON', 'D:\x\nul.txt', 'D:\a*b', 'D:\a?b', 'D:\a|b', 'D:\a"b', 'D:\a<b', 'D:\a:b', ("D:\a`tb"), ('D:\' + ('a' * 198)), '1:\x', 'relative\path',
  $fakeRoot, ($fakeRoot + '\'), ($fakeRoot + '\bedrock\backups'), ($fakeRoot.ToUpperInvariant() + '\app'))
foreach ($s in $good) { Check (Test-SecondBackupFolder $s) ('rule: valid ' + $s.Substring(0, [math]::Min(40, $s.Length))) }
foreach ($s in $bad) { Check (-not (Test-SecondBackupFolder $s)) ('rule: invalid "' + $s.Substring(0, [math]::Min(40, $s.Length)) + '"') }
Check (Test-SecondBackupFolder ($fakeRoot + '2\x')) 'rule: a sibling folder whose name only starts like the install folder is allowed'
Check (Test-SecondBackupFolder (Split-Path -Parent $fakeRoot)) 'rule: the folder that contains the install is allowed (only backup_*.zip files are ever deleted there)'

# ================= settings file =================
Remove-Item -LiteralPath $ManagementSettingsFile -Force -ErrorAction SilentlyContinue
Check ((Get-ManagementSettings).SecondBackupFolder -ceq '') 'settings: off (empty) by default'
$second = Join-Path $work 'second'
[IO.File]::WriteAllText($ManagementSettingsFile, ('{"SecondBackupFolder":' + (ConvertTo-Json $second) + '}'), $utf8)
Check ((Get-ManagementSettings).SecondBackupFolder -ceq $second) 'settings: valid folder read'
foreach ($v in @('"\\\\nas\\x"', '5', 'true', ('"' + ($fakeRoot -replace '\\', '\\') + '\\bedrock"'))) {
  [IO.File]::WriteAllText($ManagementSettingsFile, '{"SecondBackupFolder":' + $v + '}', $utf8)
  Check ((Get-ManagementSettings).SecondBackupFolder -ceq '') ('settings: invalid ' + $v + ' -> off')
}

# ================= copy =================
$worldDir = Join-Path $WorldsDir 'Test'
[void][IO.Directory]::CreateDirectory((Join-Path $worldDir 'db'))
[IO.File]::WriteAllText((Join-Path $worldDir 'level.dat'), 'level', $utf8)
$rnd = New-Object byte[] 300000; (New-Object Random 7).NextBytes($rnd); [IO.File]::WriteAllBytes((Join-Path $worldDir 'db\000001.ldb'), $rnd)
function Set-Second([string]$folder) { [IO.File]::WriteAllText($ManagementSettingsFile, ('{"SecondBackupFolder":' + (ConvertTo-Json $folder) + '}'), $utf8) }

Remove-Item -LiteralPath $ManagementSettingsFile -Force
$y = New-Backup
$c = Copy-BackupToSecondFolder $y.Path
Check ($c.Status -ceq 'off' -and $null -eq $c.Message) 'copy: setting off -> off, nothing done'

# folder missing on an existing drive -> unavailable, nothing created
Set-Second $second
$sw = [Diagnostics.Stopwatch]::StartNew()
$c = Copy-BackupToSecondFolder $y.Path
Check ($c.Status -ceq 'unavailable' -and $c.Message -like '*' + $second + '*' -and -not (Test-Path -LiteralPath $second)) 'copy: folder missing -> unavailable, the folder is not created'
# a drive letter that does not exist (USB drive unplugged) -> unavailable at once
$used = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name.Substring(0, 1).ToUpperInvariant() })
$free = @('QRSTUVWXYJKLMNOP'.ToCharArray() | Where-Object { $used -notcontains [string]$_ })[0]
Set-Second ([string]$free + ':\Backups')
$sw = [Diagnostics.Stopwatch]::StartNew()
$c = Copy-BackupToSecondFolder $y.Path
$sw.Stop()
Check ($c.Status -ceq 'unavailable' -and $sw.Elapsed.TotalSeconds -lt 5) ('copy: drive ' + $free + ': not connected -> unavailable in ' + [math]::Round($sw.Elapsed.TotalMilliseconds) + ' ms, no error thrown')

# ok: verified copy, no temp file left
[void][IO.Directory]::CreateDirectory($second)
Set-Second $second
$c = Copy-BackupToSecondFolder $y.Path
$copy = Join-Path $second ([IO.Path]::GetFileName($y.Path))
Check ($c.Status -ceq 'ok' -and $c.File -ceq $copy -and (Test-Path -LiteralPath $copy)) 'copy: ok, copied under the same name'
Check ((Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $y.Path -Algorithm SHA256).Hash) 'copy: SHA-256 equal to the local backup'
Check (@(Get-ChildItem -LiteralPath $second -Filter '*.tmp').Count -eq 0) 'copy: no .tmp left'

# retention: the same count as locally; only our names are deleted
Remove-Item -LiteralPath $copy -Force
$foreign = @('backup_manual.zip', 'notes.txt', 'backup_2020-01-01_00-00-00.zip.bak', 'backup_2020-01-01_00-00-00 (1).zip', 'Backup_x.zip.tmp')
foreach ($n in $foreign) { [IO.File]::WriteAllText((Join-Path $second $n), 'foreign', $utf8) }
$old = @()
for ($i = 1; $i -le 12; $i++) { $n = 'backup_2021-01-{0:00}_10-00-00.zip' -f $i; $old += $n; [IO.File]::WriteAllText((Join-Path $second $n), 'old', $utf8) }
[IO.File]::WriteAllText((Join-Path $second 'backup_2021-02-01_10-00-00.zip.tmp'), 'partial', $utf8)
[void][IO.Directory]::CreateDirectory((Join-Path $second 'backup_2019-01-01_10-00-00.zip'))   # a folder with our name: never deleted
$c = Copy-BackupToSecondFolder $y.Path
$ours = @(Get-ChildItem -LiteralPath $second -File | Where-Object { $_.Name -match $BackupFilePattern } | Sort-Object Name -Descending | ForEach-Object { $_.Name })
Check ($c.Status -ceq 'ok' -and $ours.Count -eq $BackupCount -and $ours[0] -ceq [IO.Path]::GetFileName($y.Path)) ('retention: ' + $ours.Count + ' backups kept, the new one is the newest')
Check ($c.Deleted.Count -eq 3 -and ($c.Deleted -join ',') -ceq (($old[2], $old[1], $old[0]) -join ',')) 'retention: the 3 oldest of ours deleted'
$left = @($foreign | Where-Object { Test-Path -LiteralPath (Join-Path $second $_) })
Check ($left.Count -eq $foreign.Count) 'retention: files that do not match backup_<ts>.zip are never deleted'
Check (-not (Test-Path -LiteralPath (Join-Path $second 'backup_2021-02-01_10-00-00.zip.tmp')) -and (Test-Path -LiteralPath (Join-Path $second 'backup_2019-01-01_10-00-00.zip'))) 'cleanup: our leftover .tmp removed; a folder with a backup name is kept'

# a copy that cannot be written -> error, no partial file, no exception
Start-Sleep -Milliseconds 1100   # backup names have one-second resolution
$y2 = New-Backup
$blocker = Join-Path $second ([IO.Path]::GetFileName($y2.Path) + '.tmp')
if ($blocker -ne (Join-Path $second ([IO.Path]::GetFileName($y.Path) + '.tmp'))) {
  [void][IO.Directory]::CreateDirectory($blocker)
  $err = $null
  try { $c = Copy-BackupToSecondFolder $y2.Path } catch { $err = $_ }
  Check ($null -eq $err -and $c.Status -ceq 'error' -and ($c.Message -like 'Could not copy to the second backup folder: *' -or $c.Message -like 'İkinci yedek klasörüne kopyalanamadı: *')) ('copy: write error -> error status, never throws (' + $c.Status + ': ' + $c.Message + ')')
  Check (-not (Test-Path -LiteralPath (Join-Path $second ([IO.Path]::GetFileName($y2.Path))))) 'copy: no final file after a failed copy'
  Remove-Item -LiteralPath $blocker -Force
}
# a backup path that is not ours -> error, nothing copied
$c = Copy-BackupToSecondFolder (Join-Path $BackupsDir 'other.zip')
Check ($c.Status -ceq 'error') 'copy: a file that is not a backup_<ts>.zip -> error'
# local backups untouched by the second-folder retention
Check (@(Get-ChildItem -LiteralPath $BackupsDir -Filter 'backup_*.zip').Count -ge 2) 'local backups are not touched'

# ================= Java server: copies go to a java\ subfolder =================
Use-Edition 'java'
$javaWorld = Join-Path $WorldsDir 'World'
[void][IO.Directory]::CreateDirectory($javaWorld)
[IO.File]::WriteAllText((Join-Path $javaWorld 'level.dat'), 'java level', $utf8)
Set-Second $second
$bedrockCopies = @(Get-ChildItem -LiteralPath $second -File | Where-Object { $_.Name -match $BackupFilePattern } | ForEach-Object { $_.Name } | Sort-Object)
Start-Sleep -Milliseconds 1100
$yj = New-Backup
$c = Copy-BackupToSecondFolder $yj.Path
$javaSecond = Join-Path $second 'java'
$javaCopy = Join-Path $javaSecond ([IO.Path]::GetFileName($yj.Path))
Check ($yj.Path.StartsWith($JavaBackupsDir + '\') -and $c.Status -ceq 'ok' -and $c.File -ceq $javaCopy -and $c.Folder -ceq $javaSecond -and (Test-Path -LiteralPath $javaCopy)) 'Java: the copy goes to <second folder>\java (created when needed)' ($c.Status + ' ' + $c.File + ' ' + $c.Message)
Check ((Get-FileHash -LiteralPath $javaCopy -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $yj.Path -Algorithm SHA256).Hash) 'Java: copy verified (SHA-256 equal)'
$afterCopies = @(Get-ChildItem -LiteralPath $second -File | Where-Object { $_.Name -match $BackupFilePattern } | ForEach-Object { $_.Name } | Sort-Object)
Check (($afterCopies -join ',') -ceq ($bedrockCopies -join ',') -and $c.Deleted.Count -eq 0) 'Java: the Bedrock copies in the folder itself are untouched (separate retention)'
$missingBase = Join-Path $work 'second-missing'
Set-Second $missingBase
$c = Copy-BackupToSecondFolder $yj.Path
Check ($c.Status -ceq 'unavailable' -and -not (Test-Path -LiteralPath $missingBase)) 'Java: second folder missing -> unavailable; neither it nor java\ is created'
Use-Edition 'bedrock'
# ================= stop flow wiring (server-host.ps1) =================
$hostText = [IO.File]::ReadAllText((Join-Path $fakeApp 'server-host.ps1'), [Text.Encoding]::UTF8)
$iBackup = $hostText.IndexOf('$y = New-Backup'); $iCopy = $hostText.IndexOf('Copy-BackupToSecondFolder $y.Path'); $iSummary = $hostText.IndexOf('Write-FileAtomic $LastShutdownFile')
Check ($iBackup -gt 0 -and $iCopy -gt $iBackup -and $iSummary -gt $iCopy) 'host: copy right after the local backup and before last-shutdown.json is written'
Check ($hostText.Contains('$summary.SecondBackup = $c.Status; $summary.SecondBackupMessage = $c.Message') -and $hostText.Contains("Write-Log ('WARNING: ' + `$c.Message)")) 'host: result recorded in last-shutdown.json and a warning logged'
Check (@([regex]::Matches($hostText, 'Copy-BackupToSecondFolder')).Count -eq 1) 'host: only the normal stop backup is copied'
Write-Outcome

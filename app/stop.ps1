# "Stop Server" shortcut: warns the players, stops the server with "stop" (the world is saved),
# makes a timestamped backup (the last 10 are kept), and restores the power plan (if changed) and sleep setting.
# If the management process is not running, it also stops the playit agent (online play) it left behind.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
Use-Edition (Get-ServerEdition)   # Bedrock or Java (Paper): a server left running is found by its edition's program path
try { . (Join-Path $PSScriptRoot 'internet.ps1') } catch { }   # if it cannot be loaded, a leftover playit agent is still stopped by path
try { $Host.UI.RawUI.WindowTitle = (Get-LocalizedText 'Minecraft Sunucusu' 'Minecraft Server') + $(if ($Edition -ceq 'java') { ' (Java)' } else { '' }) + (Get-LocalizedText ' - Kapat' ' - Stop') } catch { }

if ($Edition -ceq 'java') { Write-Host (Get-LocalizedText '=== Minecraft Java Sunucusu: Kapat ===' '=== Minecraft Java Server: Stop ===') -ForegroundColor Green }
else { Write-Host (Get-LocalizedText '=== Minecraft Bedrock Sunucusu: Kapat ===' '=== Minecraft Bedrock Server: Stop ===') -ForegroundColor Green }

# Stops playitd processes left over from this installation (IPC 'stop', then kill by path); returns how many were stopped.
# If no process matches the path, internet.ps1 checks the playit pipe (also stops a playitd left over from another folder).
function Stop-RemainingPlayit {
  $n = 0
  try {
    if (Get-Command -Name 'Stop-PlayitLeftovers' -CommandType Function -ErrorAction SilentlyContinue) { $n = Stop-PlayitLeftovers 5000 }
    else {
      $list = @(Get-PlayitProcesses)
      $n = $list.Count
      $list | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    if ($n -gt 0) { Write-Host (Get-LocalizedText 'Arka planda kalan playit aracı (internetten katılım) kapatıldı.' 'The playit agent (online play) left running in the background was stopped.') -ForegroundColor Green }
  } catch { Write-Host ((Get-LocalizedText 'playit aracı kapatılamadı: ' 'Could not stop the playit agent: ') + $_.Exception.Message) -ForegroundColor Red }
  return $n
}

function Write-ShutdownSummary($o) {
  Write-Host ''
  if (-not $o) { Write-Host (Get-LocalizedText 'Kapanış özeti bulunamadı.' 'No shutdown summary was found.') -ForegroundColor Yellow; return }
  if ($o.Forced) { Write-Host (Get-LocalizedText 'UYARI: Sunucu zamanında kapanmadığı için zorla sonlandırıldı.' 'WARNING: the server did not stop in time, so it was forced to close.') -ForegroundColor Red }
  else { Write-Host (Get-LocalizedText 'Sunucu düzgün kapatıldı; dünya kaydedildi.' 'The server stopped cleanly; the world was saved.') -ForegroundColor Green }
  if ($o.Automatic) { Write-Host (Get-LocalizedText 'Sunucu, kimse bağlı olmadığı için otomatik kapandı.' 'The server stopped automatically because nobody was online.') -ForegroundColor Green }
  if ($o.UpdateRestart) { Write-Host (Get-LocalizedText 'Sunucu güncelleme için kapandı; güncelleme bitince kendiliğinden yeniden açılır.' 'The server stopped to be updated; it starts again by itself when the update is done.') -ForegroundColor Yellow }
  $crashCount = @($o.Crashes | Where-Object { $_ }).Count
  if ($o.RestartGaveUp) { Write-Host (Get-LocalizedText 'Sunucu çok sık çöktüğü için bir daha yeniden başlatılmadı.' 'The server crashed too often, so it was not restarted again.') -ForegroundColor Red }
  elseif ($crashCount -gt 0) { Write-Host ((Get-LocalizedText 'Sunucu bu oturumda {0} kez beklenmedik şekilde kapandı ve yeniden başlatıldı.' 'The server stopped unexpectedly {0} time(s) in this session and was started again.') -f $crashCount) -ForegroundColor Yellow }
  if ($o.Backup) { Write-Host ((Get-LocalizedText 'Yedek: ' 'Backup: ') + $o.Backup + ' (' + $o.BackupMB + ' MB)') -ForegroundColor Green }
  foreach ($m in @($o.Power)) { if ($m) { Write-Host $m -ForegroundColor Green } }
  foreach ($h in @($o.Errors)) { if ($h) { Write-Host ((Get-LocalizedText 'Sorun: ' 'Problem: ') + $h) -ForegroundColor Red } }
}

# auto-update.ps1 is checking or updating before a start: it must not start the server (or stops it right after starting it;
# a stop command written while the new server starts up could be cleared by it).
$autoCancelled = $false
if (Test-AutoUpdateRunning) {
  try { [IO.File]::WriteAllText($AutoUpdateCancelFile, (Get-Date).ToString('s')); $autoCancelled = $true } catch { }
}
if ($autoCancelled -and -not (Test-HostRunning)) {
  Write-Host (Get-LocalizedText 'Bekleyen başlatma iptal edildi; süren güncelleme güvenli biçimde tamamlanacak.' 'The pending start was cancelled; the running update will finish safely.') -ForegroundColor Yellow
  Wait-WindowClose 30
  exit 0
}

if (Test-HostRunning) {
  $d = Read-Status
  $reader = $null
  if ($d -and $d.Log -and (Test-Path -LiteralPath $d.Log)) { $reader = Open-Log $d.Log $true }
  if ($d -and ($d.Status -eq 'stopping' -or $d.Status -eq 'backingUp')) {
    # If the shutdown started automatically, it can be cancelled when someone joins at the last moment; a manual request prevents that.
    # While it backs up the command is no longer read, but it still keeps the server from restarting for an update.
    Write-CommandFile '__STOP__'
    Write-Host (Get-LocalizedText 'Sunucu zaten kapanıyor; bitmesi bekleniyor...' 'The server is already shutting down; waiting for it to finish...')
  } else {
    Write-CommandFile '__STOP__'
    Write-Host (Get-LocalizedText 'Kapatma isteği gönderildi. Oyuncu varsa 30 saniye önceden uyarılır; sonra dünya kaydedilir ve yedek alınır.' 'Shutdown request sent. Players online get a 30-second warning; then the world is saved and a backup is made.')
  }
  Write-Host ''
  $end = (Get-Date).AddMinutes(10)
  while ((Test-HostRunning) -and (Get-Date) -lt $end) {
    Show-NewLogLines $reader
    Start-Sleep -Milliseconds 300
  }
  Start-Sleep -Milliseconds 300
  Show-NewLogLines $reader
  if ($reader) { $reader.Dispose() }
  if (Test-HostRunning) {
    Write-Host (Get-LocalizedText 'Sunucu 10 dakika içinde kapanmadı. Biraz sonra bu kısayolu yeniden çalıştırın.' 'The server did not stop within 10 minutes. Run this shortcut again a little later.') -ForegroundColor Red
  } else {
    $o = $null
    if (Test-Path -LiteralPath $LastShutdownFile) { try { $o = [IO.File]::ReadAllText($LastShutdownFile, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { } }
    Write-ShutdownSummary $o
  }
} else {
  $leftover = Get-ServerProcesses
  $d = Read-Status
  # The tunnel is closed in both cases (playit first, then the server; same order as the management process).
  $playitStopped = Stop-RemainingPlayit
  if ($leftover.Count -gt 0) {
    Write-Host (Get-LocalizedText 'Sunucu, yönetim süreci olmadan çalışıyor (beklenmedik durum); düzgün kaydetme komutu gönderilemiyor.' 'The server is running without the server manager (unexpected); a proper save command cannot be sent.') -ForegroundColor Red
    Write-Host (Get-LocalizedText 'Zorla kapatılırsa son otomatik kayıttan sonraki değişiklikler kaybolabilir.' 'If it is forced to close, changes since the last automatic save may be lost.') -ForegroundColor Red
    $c = Read-Host (Get-LocalizedText 'Zorla kapatılsın mı? (E/H)' 'Force it to close? (Y/N)')
    if ($c -match '^\s*[EeYy]') {
      $leftover | Stop-Process -Force -ErrorAction SilentlyContinue
      $leftover | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
      try { $y = New-Backup; Write-Host ((Get-LocalizedText 'Yedek: ' 'Backup: ') + $y.Path + ' (' + $y.MB + ' MB)') -ForegroundColor Green }
      catch { Write-Host ((Get-LocalizedText 'Yedek alınamadı: ' 'Could not make a backup: ') + $_.Exception.Message) -ForegroundColor Red }
    } else {
      Write-Host (Get-LocalizedText 'Sunucu kapatılmadı; çalışmaya devam ediyor.' 'The server was not stopped; it keeps running.')
      Wait-WindowClose 30
      exit 0
    }
  }
  if ($d) {
    foreach ($m in (Restore-PowerSettings $d)) { Write-Host $m -ForegroundColor Green }
    Remove-Item -LiteralPath $StatusFile -Force -ErrorAction SilentlyContinue
    Write-Host (Get-LocalizedText 'Önceki oturumdan kalan ayarlar geri yüklendi.' 'Settings left over from the previous session were restored.') -ForegroundColor Green
  } elseif ($leftover.Count -eq 0 -and $playitStopped -eq 0) {
    Write-Host (Get-LocalizedText 'Sunucu zaten kapalı.' 'The server is already stopped.') -ForegroundColor Yellow
  }
}
Wait-WindowClose 30

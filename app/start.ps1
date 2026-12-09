# "Start Server" shortcut: starts the server (if needed) and shows its console.
# Closing this window does NOT stop the server; to stop it, type "stop" or use the "Stop Server" shortcut.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')
Use-Edition (Get-ServerEdition)   # Bedrock or Java (Paper): the edition chosen in the panel
# The console window title names the edition the shortcut started (the shortcut names stay the same for both).
try { $Host.UI.RawUI.WindowTitle = (Get-LocalizedText 'Minecraft Sunucusu' 'Minecraft Server') + $(if ($Edition -ceq 'java') { ' (Java)' } else { '' }) } catch { }

if ($Edition -ceq 'java') { Write-Host (Get-LocalizedText '=== Minecraft Java Sunucusu ===' '=== Minecraft Java Server ===') -ForegroundColor Green }
else { Write-Host (Get-LocalizedText '=== Minecraft Bedrock Sunucusu ===' '=== Minecraft Bedrock Server ===') -ForegroundColor Green }
Initialize-Folders
$AutoUpdateScript = Join-Path $AppDir 'auto-update.ps1'

# Waits while auto-update.ps1 runs (checking, updating, starting) and shows the update's stage; at most 35 minutes.
# Returns the server's status once it runs, else $null.
function Wait-AutoUpdateStart {
  $end = (Get-Date).AddSeconds(10)
  while (-not (Test-AutoUpdateRunning) -and -not (Test-HostRunning) -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 200 }
  $end = (Get-Date).AddMinutes(35)
  $shown = $null
  $updateFile = Join-Path $AppDir 'update.json'
  while ((Test-AutoUpdateRunning) -and (Get-Date) -lt $end) {
    try {
      $u = [IO.File]::ReadAllText($updateFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
      if ($u.Auto -eq $true -and $u.Status -eq 'running' -and $u.Stage -and $u.Stage -cne $shown) { $shown = [string]$u.Stage; Write-Host ((Get-LocalizedText 'Güncelleme: {0}' 'Update: {0}') -f $shown) }
    } catch { }
    Start-Sleep -Milliseconds 500
  }
  if (Test-HostRunning) { return (Read-Status) }
  return $null
}

$connect = $false
if (-not (Test-HostRunning) -and (Test-AutoUpdateRunning)) {
  Write-Host (Get-LocalizedText 'Otomatik güncelleme denetimi sürüyor; sunucu bitince kendiliğinden açılır.' 'An automatic update check is running; the server starts by itself when it finishes.') -ForegroundColor Yellow
  [void](Wait-AutoUpdateStart)
}
if (Test-HostRunning) {
  $connect = $true
  $d = Read-Status
  if ($d -and ($d.Status -eq 'stopping' -or $d.Status -eq 'backingUp')) {
    Write-Host (Get-LocalizedText 'Sunucu şu anda kapanıyor. Kapanış bitince yeniden başlatabilirsiniz.' 'The server is shutting down right now. You can start it again when it has stopped.') -ForegroundColor Yellow
  } else {
    Write-Host (Get-LocalizedText 'Sunucu zaten çalışıyor; konsoluna bağlanılıyor.' 'The server is already running; connecting to its console.') -ForegroundColor Yellow
  }
} else {
  if ((Get-ServerProcesses).Count -gt 0) {
    Write-Host (Get-LocalizedText 'Yönetim süreci olmadan çalışan bir sunucu bulundu (beklenmedik durum).' 'Found a server running without the server manager (unexpected).') -ForegroundColor Red
    Write-Host (Get-LocalizedText 'Önce "Sunucuyu Kapat" kısayolunu çalıştırın, sonra yeniden başlatın.' 'Run the "Stop Server" shortcut first, then start it again.') -ForegroundColor Red
    Wait-WindowClose 60
    exit 1
  }
  if (Test-MaintenanceRunning) {
    Write-Host (Get-LocalizedText 'Yedek geri yükleniyor; bitince başlatabilirsiniz.' 'A backup is being restored; you can start the server when it finishes.') -ForegroundColor Yellow
    Wait-WindowClose 60
    exit 1
  }
  if (Test-UpdateRunning) {
    Write-Host (Get-LocalizedText 'Sunucu güncelleniyor; bitince başlatabilirsiniz.' 'The server is being updated; you can start it when the update finishes.') -ForegroundColor Yellow
    Wait-WindowClose 60
    exit 1
  }
  if (Test-AppUpdateRunning) {
    Write-Host (Get-LocalizedText 'Sunucu Paneli güncelleniyor; birkaç dakika sonra başlatabilirsiniz.' 'The Server Panel is being updated; you can start the server in a few minutes.') -ForegroundColor Yellow
    Wait-WindowClose 60
    exit 1
  }
  if (-not (Test-Path -LiteralPath $ServerExe)) {
    Write-Host ((Get-LocalizedText 'Sunucu programı bulunamadı: ' 'Server program not found: ') + $ServerExe) -ForegroundColor Red
    if ($Edition -ceq 'java') { Write-Host (Get-LocalizedText 'Java sunucusu kurulu değil; panelde kurun.' 'The Java server is not installed; install it in the panel.') -ForegroundColor Red }
    else { Write-Host (Get-LocalizedText 'Sunucu kurulu değil; Setup.cmd ile kurun.' 'The server is not installed; install it with Setup.cmd.') -ForegroundColor Red }
    Wait-WindowClose 60
    exit 1
  }
  if ((Get-ManagementSettings).AutoUpdateEnabled -and (Test-Path -LiteralPath $AutoUpdateScript)) {
    # Automatic updates are on: auto-update.ps1 installs a newer stable version first (if any), then starts the server.
    Write-Host (Get-LocalizedText 'Önce güncellemeler denetleniyor...' 'Checking for updates first...')
    Write-Host (Get-LocalizedText 'Bu pencereyi kapatmak güncellemeyi durdurmaz.' 'Closing this window does not stop the update.') -ForegroundColor DarkGray
    $psi = New-Object System.Diagnostics.ProcessStartInfo("$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe")
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $AutoUpdateScript + '" -Start'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $AppDir
    [void][System.Diagnostics.Process]::Start($psi)
    $d = Wait-AutoUpdateStart
    try {
      $last = ([IO.File]::ReadAllText($AutoUpdateFile, [Text.Encoding]::UTF8) | ConvertFrom-Json).Last
      if ($last.Message) { Write-Host ([string]$last.Message) -ForegroundColor $(if ($last.Result -eq 'updated') { 'Green' } else { 'Yellow' }) }
    } catch { }
    if (-not $d) {
      Write-Host (Get-LocalizedText 'Sunucu başlatılamadı.' 'The server could not be started.') -ForegroundColor Red
      if (Test-Path -LiteralPath $HostErrorFile) { Get-Content -LiteralPath $HostErrorFile -Encoding UTF8 | ForEach-Object { Write-Host $_ -ForegroundColor Red } }
      Wait-WindowClose 120
      exit 1
    }
  } else {
    Write-Host (Get-LocalizedText 'Sunucu başlatılıyor...' 'Starting the server...')
    $psi = New-Object System.Diagnostics.ProcessStartInfo("$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe")
    $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $HostScript + '"'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $AppDir
    $hp = [System.Diagnostics.Process]::Start($psi)
    $end = (Get-Date).AddSeconds(30)
    $d = $null
    do {
      Start-Sleep -Milliseconds 300
      $d = Read-Status
      if ($d -and $d.HostPid -eq $hp.Id -and $d.Log) { break }
    } while (-not $hp.HasExited -and (Get-Date) -lt $end)

    if (-not ($d -and $d.HostPid -eq $hp.Id -and $d.Log)) {
      if ($hp.HasExited -and (Test-HostRunning)) {
        # Another start happened at the same time; connect to the running server.
        $connect = $true
        $d = Read-Status
      } else {
        Write-Host (Get-LocalizedText 'Sunucu başlatılamadı.' 'The server could not be started.') -ForegroundColor Red
        if (Test-Path -LiteralPath $HostErrorFile) { Get-Content -LiteralPath $HostErrorFile -Encoding UTF8 | ForEach-Object { Write-Host $_ -ForegroundColor Red } }
        $last = Get-ChildItem -LiteralPath $LogsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'server_*.log' } | Sort-Object Name -Descending | Select-Object -First 1
        if ($last) { Get-Content -LiteralPath $last.FullName -Encoding UTF8 -Tail 15 | ForEach-Object { Write-ColoredLine $_ } }
        Wait-WindowClose 120
        exit 1
      }
    }
  }
}

if (-not ($d -and $d.Log -and (Test-Path -LiteralPath $d.Log))) {
  Write-Host (Get-LocalizedText 'Sunucu kaydı (log) bulunamadı.' 'The server log was not found.') -ForegroundColor Red
  Wait-WindowClose 60
  exit 1
}

Write-Host ''
Write-Host (Get-LocalizedText 'Sunucu komutu yazıp Enter''a basabilirsiniz (örnek: list, say Merhaba, op OyuncuAdı).' 'You can type a server command and press Enter (for example: list, say Hello, op PlayerName).') -ForegroundColor DarkGray
Write-Host (Get-LocalizedText 'Bu pencereyi kapatmak sunucuyu KAPATMAZ. Kapatmak için "kapat" yazın ya da "Sunucuyu Kapat" kısayolunu kullanın.' 'Closing this window does NOT stop the server. To stop it, type "stop" or use the "Stop Server" shortcut.') -ForegroundColor DarkGray
Write-Host ''

$reader = Open-Log $d.Log $false
$lines = @($reader.ReadToEnd() -split "`r?`n" | Where-Object { $_ -ne '' })
if ($lines.Count -gt 40) {
  Write-Host ((Get-LocalizedText '... (önceki {0} satır gizlendi)' '... ({0} earlier lines hidden)') -f ($lines.Count - 40)) -ForegroundColor DarkGray
  $lines = $lines[-40..-1]
}
foreach ($s in $lines) { Write-ColoredLine $s }

$stopWatcher = Join-Path $CommandsDir ('watcher-' + $PID + '.stop')
while ($true) {
  Show-NewLogLines $reader

  $key = $false
  try { $key = [Console]::KeyAvailable } catch { }
  if ($key) {
    $k = Read-Host '>'
    if ($k) {
      $k = $k.Trim()
      if ($k -eq 'kapat' -or $k -eq 'stop') {
        Write-CommandFile '__STOP__'
        Write-Host (Get-LocalizedText 'Kapatma isteği gönderildi.' 'Shutdown request sent.') -ForegroundColor Yellow
      } elseif ($k) {
        Write-CommandFile $k
      }
    }
  }

  if (Test-Path -LiteralPath $stopWatcher) {
    Remove-Item -LiteralPath $stopWatcher -Force -ErrorAction SilentlyContinue
    $reader.Dispose()
    Write-Host (Get-LocalizedText 'Konsol kapatılıyor; sunucu çalışmaya devam ediyor.' 'Closing the console; the server keeps running.') -ForegroundColor Yellow
    exit 0
  }

  if (-not (Test-HostRunning)) {
    Start-Sleep -Milliseconds 300
    Show-NewLogLines $reader
    Write-Host ''
    Write-Host (Get-LocalizedText 'Sunucu kapandı.' 'The server has stopped.') -ForegroundColor Yellow
    break
  }
  Start-Sleep -Milliseconds 250
}
$reader.Dispose()
Wait-WindowClose 30

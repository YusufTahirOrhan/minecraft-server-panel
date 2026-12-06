# "Sunucuyu Başlat" kısayolu: sunucuyu (gerekirse) başlatır ve konsolunu gösterir.
# Bu pencereyi kapatmak sunucuyu KAPATMAZ; kapatmak için "kapat" yazın ya da "Sunucuyu Kapat" kısayolunu kullanın.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ortak.ps1')
try { $Host.UI.RawUI.WindowTitle = (Dil-Metni 'Minecraft Sunucusu' 'Minecraft Server') } catch { }

Write-Host (Dil-Metni '=== Minecraft Bedrock Sunucusu ===' '=== Minecraft Bedrock Server ===') -ForegroundColor Green
Klasorleri-Hazirla

$baglan = $false
if (Host-Calisiyor) {
  $baglan = $true
  $d = Durum-Oku
  if ($d -and ($d.Durum -eq 'kapaniyor' -or $d.Durum -eq 'yedekleniyor')) {
    Write-Host (Dil-Metni 'Sunucu şu anda kapanıyor. Kapanış bitince yeniden başlatabilirsiniz.' 'The server is shutting down right now. You can start it again when it has stopped.') -ForegroundColor Yellow
  } else {
    Write-Host (Dil-Metni 'Sunucu zaten çalışıyor; konsoluna bağlanılıyor.' 'The server is already running; connecting to its console.') -ForegroundColor Yellow
  }
} else {
  if ((Sunucu-Surecleri).Count -gt 0) {
    Write-Host (Dil-Metni 'Yönetim süreci olmadan çalışan bir sunucu bulundu (beklenmedik durum).' 'Found a server running without the server manager (unexpected).') -ForegroundColor Red
    Write-Host (Dil-Metni 'Önce "Sunucuyu Kapat" kısayolunu çalıştırın, sonra yeniden başlatın.' 'Run the "Stop Server" shortcut first, then start it again.') -ForegroundColor Red
    Pencereyi-Kapat 60
    exit 1
  }
  if (Bakim-Suruyor) {
    Write-Host (Dil-Metni 'Yedek geri yükleniyor; bitince başlatabilirsiniz.' 'A backup is being restored; you can start the server when it finishes.') -ForegroundColor Yellow
    Pencereyi-Kapat 60
    exit 1
  }
  if (Guncelleme-Suruyor) {
    Write-Host (Dil-Metni 'Sunucu güncelleniyor; bitince başlatabilirsiniz.' 'The server is being updated; you can start it when the update finishes.') -ForegroundColor Yellow
    Pencereyi-Kapat 60
    exit 1
  }
  if (-not (Test-Path -LiteralPath $SunucuExe)) {
    Write-Host ((Dil-Metni 'Sunucu programı bulunamadı: ' 'Server program not found: ') + $SunucuExe) -ForegroundColor Red
    Write-Host (Dil-Metni 'Sunucu kurulu değil; Kurulum.cmd ile kurun.' 'The server is not installed; install it with Kurulum.cmd.') -ForegroundColor Red
    Pencereyi-Kapat 60
    exit 1
  }
  Write-Host (Dil-Metni 'Sunucu başlatılıyor...' 'Starting the server...')
  $psi = New-Object System.Diagnostics.ProcessStartInfo("$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe")
  $psi.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $HostBetik + '"'
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.WorkingDirectory = $Yonetim
  $hp = [System.Diagnostics.Process]::Start($psi)
  $bitis = (Get-Date).AddSeconds(30)
  $d = $null
  do {
    Start-Sleep -Milliseconds 300
    $d = Durum-Oku
    if ($d -and $d.HostPid -eq $hp.Id -and $d.Log) { break }
  } while (-not $hp.HasExited -and (Get-Date) -lt $bitis)

  if (-not ($d -and $d.HostPid -eq $hp.Id -and $d.Log)) {
    if ($hp.HasExited -and (Host-Calisiyor)) {
      # Aynı anda başka bir başlatma olmuş; çalışan sunucuya bağlan.
      $baglan = $true
      $d = Durum-Oku
    } else {
      Write-Host (Dil-Metni 'Sunucu başlatılamadı.' 'The server could not be started.') -ForegroundColor Red
      if (Test-Path -LiteralPath $HostHata) { Get-Content -LiteralPath $HostHata -Encoding UTF8 | ForEach-Object { Write-Host $_ -ForegroundColor Red } }
      $son = Get-ChildItem -LiteralPath $Loglar -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'sunucu_*.log' } | Sort-Object Name -Descending | Select-Object -First 1
      if ($son) { Get-Content -LiteralPath $son.FullName -Encoding UTF8 -Tail 15 | ForEach-Object { Satir-Yaz $_ } }
      Pencereyi-Kapat 120
      exit 1
    }
  }
}

if (-not ($d -and $d.Log -and (Test-Path -LiteralPath $d.Log))) {
  Write-Host (Dil-Metni 'Sunucu kaydı (log) bulunamadı.' 'The server log was not found.') -ForegroundColor Red
  Pencereyi-Kapat 60
  exit 1
}

Write-Host ''
Write-Host (Dil-Metni 'Sunucu komutu yazıp Enter''a basabilirsiniz (örnek: list, say Merhaba, op OyuncuAdı).' 'You can type a server command and press Enter (for example: list, say Hello, op PlayerName).') -ForegroundColor DarkGray
Write-Host (Dil-Metni 'Bu pencereyi kapatmak sunucuyu KAPATMAZ. Kapatmak için "kapat" yazın ya da "Sunucuyu Kapat" kısayolunu kullanın.' 'Closing this window does NOT stop the server. To stop it, type "stop" or use the "Stop Server" shortcut.') -ForegroundColor DarkGray
Write-Host ''

$okuyucu = Log-Ac $d.Log $false
$satirlar = @($okuyucu.ReadToEnd() -split "`r?`n" | Where-Object { $_ -ne '' })
if ($satirlar.Count -gt 40) {
  Write-Host ((Dil-Metni '... (önceki {0} satır gizlendi)' '... ({0} earlier lines hidden)') -f ($satirlar.Count - 40)) -ForegroundColor DarkGray
  $satirlar = $satirlar[-40..-1]
}
foreach ($s in $satirlar) { Satir-Yaz $s }

$izleyiciKapat = Join-Path $Komutlar ('izleyici-' + $PID + '.kapat')
while ($true) {
  Log-Bosalt $okuyucu

  $tus = $false
  try { $tus = [Console]::KeyAvailable } catch { }
  if ($tus) {
    $k = Read-Host '>'
    if ($k) {
      $k = $k.Trim()
      if ($k -eq 'kapat' -or $k -eq 'stop') {
        Komut-Gonder '__KAPAT__'
        Write-Host (Dil-Metni 'Kapatma isteği gönderildi.' 'Shutdown request sent.') -ForegroundColor Yellow
      } elseif ($k) {
        Komut-Gonder $k
      }
    }
  }

  if (Test-Path -LiteralPath $izleyiciKapat) {
    Remove-Item -LiteralPath $izleyiciKapat -Force -ErrorAction SilentlyContinue
    $okuyucu.Dispose()
    Write-Host (Dil-Metni 'Konsol kapatılıyor; sunucu çalışmaya devam ediyor.' 'Closing the console; the server keeps running.') -ForegroundColor Yellow
    exit 0
  }

  if (-not (Host-Calisiyor)) {
    Start-Sleep -Milliseconds 300
    Log-Bosalt $okuyucu
    Write-Host ''
    Write-Host (Dil-Metni 'Sunucu kapandı.' 'The server has stopped.') -ForegroundColor Yellow
    break
  }
  Start-Sleep -Milliseconds 250
}
$okuyucu.Dispose()
Pencereyi-Kapat 30

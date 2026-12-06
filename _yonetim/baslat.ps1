# "Sunucuyu Başlat" kısayolu: sunucuyu (gerekirse) başlatır ve konsolunu gösterir.
# Bu pencereyi kapatmak sunucuyu KAPATMAZ; kapatmak için "kapat" yazın ya da "Sunucuyu Kapat" kısayolunu kullanın.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ortak.ps1')
try { $Host.UI.RawUI.WindowTitle = 'Minecraft Sunucusu' } catch { }

Write-Host '=== Minecraft Bedrock Sunucusu ===' -ForegroundColor Green
Klasorleri-Hazirla

$baglan = $false
if (Host-Calisiyor) {
  $baglan = $true
  $d = Durum-Oku
  if ($d -and ($d.Durum -eq 'kapaniyor' -or $d.Durum -eq 'yedekleniyor')) {
    Write-Host 'Sunucu şu anda kapanıyor. Kapanış bitince yeniden başlatabilirsiniz.' -ForegroundColor Yellow
  } else {
    Write-Host 'Sunucu zaten çalışıyor; konsoluna bağlanılıyor.' -ForegroundColor Yellow
  }
} else {
  if ((Sunucu-Surecleri).Count -gt 0) {
    Write-Host 'Yönetim süreci olmadan çalışan bir sunucu bulundu (beklenmedik durum).' -ForegroundColor Red
    Write-Host 'Önce "Sunucuyu Kapat" kısayolunu çalıştırın, sonra yeniden başlatın.' -ForegroundColor Red
    Pencereyi-Kapat 60
    exit 1
  }
  if (Bakim-Suruyor) {
    Write-Host 'Yedek geri yükleniyor; bitince başlatabilirsiniz.' -ForegroundColor Yellow
    Pencereyi-Kapat 60
    exit 1
  }
  if (Guncelleme-Suruyor) {
    Write-Host 'Sunucu güncelleniyor; bitince başlatabilirsiniz.' -ForegroundColor Yellow
    Pencereyi-Kapat 60
    exit 1
  }
  if (-not (Test-Path -LiteralPath $SunucuExe)) {
    Write-Host ('Sunucu programı bulunamadı: ' + $SunucuExe) -ForegroundColor Red
    Write-Host 'Sunucu kurulu değil; Kurulum.cmd ile kurun.' -ForegroundColor Red
    Pencereyi-Kapat 60
    exit 1
  }
  Write-Host 'Sunucu başlatılıyor...'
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
      Write-Host 'Sunucu başlatılamadı.' -ForegroundColor Red
      if (Test-Path -LiteralPath $HostHata) { Get-Content -LiteralPath $HostHata -Encoding UTF8 | ForEach-Object { Write-Host $_ -ForegroundColor Red } }
      $son = Get-ChildItem -LiteralPath $Loglar -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'sunucu_*.log' } | Sort-Object Name -Descending | Select-Object -First 1
      if ($son) { Get-Content -LiteralPath $son.FullName -Encoding UTF8 -Tail 15 | ForEach-Object { Satir-Yaz $_ } }
      Pencereyi-Kapat 120
      exit 1
    }
  }
}

if (-not ($d -and $d.Log -and (Test-Path -LiteralPath $d.Log))) {
  Write-Host 'Sunucu kaydı (log) bulunamadı.' -ForegroundColor Red
  Pencereyi-Kapat 60
  exit 1
}

Write-Host ''
Write-Host 'Sunucu komutu yazıp Enter''a basabilirsiniz (örnek: list, say Merhaba, op OyuncuAdı).' -ForegroundColor DarkGray
Write-Host 'Bu pencereyi kapatmak sunucuyu KAPATMAZ. Kapatmak için "kapat" yazın ya da "Sunucuyu Kapat" kısayolunu kullanın.' -ForegroundColor DarkGray
Write-Host ''

$okuyucu = Log-Ac $d.Log $false
$satirlar = @($okuyucu.ReadToEnd() -split "`r?`n" | Where-Object { $_ -ne '' })
if ($satirlar.Count -gt 40) {
  Write-Host ('... (önceki ' + ($satirlar.Count - 40) + ' satır gizlendi)') -ForegroundColor DarkGray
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
        Write-Host 'Kapatma isteği gönderildi.' -ForegroundColor Yellow
      } elseif ($k) {
        Komut-Gonder $k
      }
    }
  }

  if (Test-Path -LiteralPath $izleyiciKapat) {
    Remove-Item -LiteralPath $izleyiciKapat -Force -ErrorAction SilentlyContinue
    $okuyucu.Dispose()
    Write-Host 'Konsol kapatılıyor; sunucu çalışmaya devam ediyor.' -ForegroundColor Yellow
    exit 0
  }

  if (-not (Host-Calisiyor)) {
    Start-Sleep -Milliseconds 300
    Log-Bosalt $okuyucu
    Write-Host ''
    Write-Host 'Sunucu kapandı.' -ForegroundColor Yellow
    break
  }
  Start-Sleep -Milliseconds 250
}
$okuyucu.Dispose()
Pencereyi-Kapat 30

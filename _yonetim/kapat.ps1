# "Sunucuyu Kapat" kısayolu: oyuncuları uyarır, dünyayı kaydederek "stop" ile kapatır,
# tarih damgalı yedek alır (son 10 yedek kalır), güç planını ve uyku ayarını eski haline döndürür.
# Yönetim süreci çalışmıyorsa, ondan kalmış playit aracını (internetten katılım) da kapatır.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ortak.ps1')
try { . (Join-Path $PSScriptRoot 'internet.ps1') } catch { }   # yüklenemezse kalan playit aracı yine yola göre kapatılır
try { $Host.UI.RawUI.WindowTitle = 'Minecraft Sunucusu - Kapat' } catch { }

Write-Host '=== Minecraft Bedrock Sunucusu: Kapat ===' -ForegroundColor Green

# Bu kurulumdan kalmış playitd süreçlerini kapatır (IPC 'stop', sonra yola göre sonlandırma); kapatılan sayıyı döndürür.
# Yola uyan süreç yoksa da internet.ps1 playit kanalına bakar (başka bir klasörden kalmış playitd'yi de kapatır).
function Playit-Kalanlari-Kapat {
  $n = 0
  try {
    if (Get-Command -Name 'Playit-Artiklari-Durdur' -CommandType Function -ErrorAction SilentlyContinue) { $n = Playit-Artiklari-Durdur 5000 }
    else {
      $liste = @(Playit-Surecleri)
      $n = $liste.Count
      $liste | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    if ($n -gt 0) { Write-Host 'Arka planda kalan playit aracı (internetten katılım) kapatıldı.' -ForegroundColor Green }
  } catch { Write-Host ('playit aracı kapatılamadı: ' + $_.Exception.Message) -ForegroundColor Red }
  return $n
}

function Ozet-Yaz($o) {
  Write-Host ''
  if (-not $o) { Write-Host 'Kapanış özeti bulunamadı.' -ForegroundColor Yellow; return }
  if ($o.Zorla) { Write-Host 'UYARI: Sunucu zamanında kapanmadığı için zorla sonlandırıldı.' -ForegroundColor Red }
  else { Write-Host 'Sunucu düzgün kapatıldı; dünya kaydedildi.' -ForegroundColor Green }
  if ($o.Otomatik) { Write-Host 'Sunucu, kimse bağlı olmadığı için otomatik kapandı.' -ForegroundColor Green }
  if ($o.Yedek) { Write-Host ('Yedek: ' + $o.Yedek + ' (' + $o.YedekMB + ' MB)') -ForegroundColor Green }
  foreach ($m in @($o.Guc)) { if ($m) { Write-Host $m -ForegroundColor Green } }
  foreach ($h in @($o.Hatalar)) { if ($h) { Write-Host ('Sorun: ' + $h) -ForegroundColor Red } }
}

if (Host-Calisiyor) {
  $d = Durum-Oku
  $okuyucu = $null
  if ($d -and $d.Log -and (Test-Path -LiteralPath $d.Log)) { $okuyucu = Log-Ac $d.Log $true }
  if ($d -and ($d.Durum -eq 'kapaniyor' -or $d.Durum -eq 'yedekleniyor')) {
    # Kapanış otomatik başlamışsa son anda biri bağlanınca iptal edilebilir; elle istek bunu engeller.
    if ($d.Durum -eq 'kapaniyor') { Komut-Gonder '__KAPAT__' }
    Write-Host 'Sunucu zaten kapanıyor; bitmesi bekleniyor...'
  } else {
    Komut-Gonder '__KAPAT__'
    Write-Host 'Kapatma isteği gönderildi. Oyuncu varsa 30 saniye önceden uyarılır; sonra dünya kaydedilir ve yedek alınır.'
  }
  Write-Host ''
  $bitis = (Get-Date).AddMinutes(10)
  while ((Host-Calisiyor) -and (Get-Date) -lt $bitis) {
    Log-Bosalt $okuyucu
    Start-Sleep -Milliseconds 300
  }
  Start-Sleep -Milliseconds 300
  Log-Bosalt $okuyucu
  if ($okuyucu) { $okuyucu.Dispose() }
  if (Host-Calisiyor) {
    Write-Host 'Sunucu 10 dakika içinde kapanmadı. Biraz sonra bu kısayolu yeniden çalıştırın.' -ForegroundColor Red
  } else {
    $o = $null
    if (Test-Path -LiteralPath $SonKapanis) { try { $o = [IO.File]::ReadAllText($SonKapanis, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { } }
    Ozet-Yaz $o
  }
} else {
  $artik = Sunucu-Surecleri
  $d = Durum-Oku
  # Tünel her iki yanıtta da kapanır (önce playit, sonra sunucu; yönetim süreciyle aynı sıra).
  $playitKapatilan = Playit-Kalanlari-Kapat
  if ($artik.Count -gt 0) {
    Write-Host 'Sunucu, yönetim süreci olmadan çalışıyor (beklenmedik durum); düzgün kaydetme komutu gönderilemiyor.' -ForegroundColor Red
    Write-Host 'Zorla kapatılırsa son otomatik kayıttan sonraki değişiklikler kaybolabilir.' -ForegroundColor Red
    $c = Read-Host 'Zorla kapatılsın mı? (E/H)'
    if ($c -match '^\s*[EeYy]') {
      $artik | Stop-Process -Force -ErrorAction SilentlyContinue
      $artik | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
      try { $y = Yedek-Al; Write-Host ('Yedek: ' + $y.Yol + ' (' + $y.MB + ' MB)') -ForegroundColor Green }
      catch { Write-Host ('Yedek alınamadı: ' + $_.Exception.Message) -ForegroundColor Red }
    } else {
      Write-Host 'Sunucu kapatılmadı; çalışmaya devam ediyor.'
      Pencereyi-Kapat 30
      exit 0
    }
  }
  if ($d) {
    foreach ($m in (Guc-GeriYukle $d)) { Write-Host $m -ForegroundColor Green }
    Remove-Item -LiteralPath $DurumDosya -Force -ErrorAction SilentlyContinue
    Write-Host 'Önceki oturumdan kalan ayarlar geri yüklendi.' -ForegroundColor Green
  } elseif ($artik.Count -eq 0 -and $playitKapatilan -eq 0) {
    Write-Host 'Sunucu zaten kapalı.' -ForegroundColor Yellow
  }
}
Pencereyi-Kapat 30

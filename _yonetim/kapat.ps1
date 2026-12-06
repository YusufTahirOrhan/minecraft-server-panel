# "Sunucuyu Kapat" kısayolu: oyuncuları uyarır, dünyayı kaydederek "stop" ile kapatır,
# tarih damgalı yedek alır (son 10 yedek kalır), güç planını (değiştirildiyse) ve uyku ayarını eski haline döndürür.
# Yönetim süreci çalışmıyorsa, ondan kalmış playit aracını (internetten katılım) da kapatır.
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ortak.ps1')
try { . (Join-Path $PSScriptRoot 'internet.ps1') } catch { }   # yüklenemezse kalan playit aracı yine yola göre kapatılır
try { $Host.UI.RawUI.WindowTitle = (Dil-Metni 'Minecraft Sunucusu - Kapat' 'Minecraft Server - Stop') } catch { }

Write-Host (Dil-Metni '=== Minecraft Bedrock Sunucusu: Kapat ===' '=== Minecraft Bedrock Server: Stop ===') -ForegroundColor Green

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
    if ($n -gt 0) { Write-Host (Dil-Metni 'Arka planda kalan playit aracı (internetten katılım) kapatıldı.' 'The playit agent (online play) left running in the background was stopped.') -ForegroundColor Green }
  } catch { Write-Host ((Dil-Metni 'playit aracı kapatılamadı: ' 'Could not stop the playit agent: ') + $_.Exception.Message) -ForegroundColor Red }
  return $n
}

function Ozet-Yaz($o) {
  Write-Host ''
  if (-not $o) { Write-Host (Dil-Metni 'Kapanış özeti bulunamadı.' 'No shutdown summary was found.') -ForegroundColor Yellow; return }
  if ($o.Zorla) { Write-Host (Dil-Metni 'UYARI: Sunucu zamanında kapanmadığı için zorla sonlandırıldı.' 'WARNING: the server did not stop in time, so it was forced to close.') -ForegroundColor Red }
  else { Write-Host (Dil-Metni 'Sunucu düzgün kapatıldı; dünya kaydedildi.' 'The server stopped cleanly; the world was saved.') -ForegroundColor Green }
  if ($o.Otomatik) { Write-Host (Dil-Metni 'Sunucu, kimse bağlı olmadığı için otomatik kapandı.' 'The server stopped automatically because nobody was online.') -ForegroundColor Green }
  if ($o.Yedek) { Write-Host ((Dil-Metni 'Yedek: ' 'Backup: ') + $o.Yedek + ' (' + $o.YedekMB + ' MB)') -ForegroundColor Green }
  foreach ($m in @($o.Guc)) { if ($m) { Write-Host $m -ForegroundColor Green } }
  foreach ($h in @($o.Hatalar)) { if ($h) { Write-Host ((Dil-Metni 'Sorun: ' 'Problem: ') + $h) -ForegroundColor Red } }
}

if (Host-Calisiyor) {
  $d = Durum-Oku
  $okuyucu = $null
  if ($d -and $d.Log -and (Test-Path -LiteralPath $d.Log)) { $okuyucu = Log-Ac $d.Log $true }
  if ($d -and ($d.Durum -eq 'kapaniyor' -or $d.Durum -eq 'yedekleniyor')) {
    # Kapanış otomatik başlamışsa son anda biri bağlanınca iptal edilebilir; elle istek bunu engeller.
    if ($d.Durum -eq 'kapaniyor') { Komut-Gonder '__KAPAT__' }
    Write-Host (Dil-Metni 'Sunucu zaten kapanıyor; bitmesi bekleniyor...' 'The server is already shutting down; waiting for it to finish...')
  } else {
    Komut-Gonder '__KAPAT__'
    Write-Host (Dil-Metni 'Kapatma isteği gönderildi. Oyuncu varsa 30 saniye önceden uyarılır; sonra dünya kaydedilir ve yedek alınır.' 'Shutdown request sent. Players online get a 30-second warning; then the world is saved and a backup is made.')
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
    Write-Host (Dil-Metni 'Sunucu 10 dakika içinde kapanmadı. Biraz sonra bu kısayolu yeniden çalıştırın.' 'The server did not stop within 10 minutes. Run this shortcut again a little later.') -ForegroundColor Red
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
    Write-Host (Dil-Metni 'Sunucu, yönetim süreci olmadan çalışıyor (beklenmedik durum); düzgün kaydetme komutu gönderilemiyor.' 'The server is running without the server manager (unexpected); a proper save command cannot be sent.') -ForegroundColor Red
    Write-Host (Dil-Metni 'Zorla kapatılırsa son otomatik kayıttan sonraki değişiklikler kaybolabilir.' 'If it is forced to close, changes since the last automatic save may be lost.') -ForegroundColor Red
    $c = Read-Host (Dil-Metni 'Zorla kapatılsın mı? (E/H)' 'Force it to close? (Y/N)')
    if ($c -match '^\s*[EeYy]') {
      $artik | Stop-Process -Force -ErrorAction SilentlyContinue
      $artik | Wait-Process -Timeout 30 -ErrorAction SilentlyContinue
      try { $y = Yedek-Al; Write-Host ((Dil-Metni 'Yedek: ' 'Backup: ') + $y.Yol + ' (' + $y.MB + ' MB)') -ForegroundColor Green }
      catch { Write-Host ((Dil-Metni 'Yedek alınamadı: ' 'Could not make a backup: ') + $_.Exception.Message) -ForegroundColor Red }
    } else {
      Write-Host (Dil-Metni 'Sunucu kapatılmadı; çalışmaya devam ediyor.' 'The server was not stopped; it keeps running.')
      Pencereyi-Kapat 30
      exit 0
    }
  }
  if ($d) {
    foreach ($m in (Guc-GeriYukle $d)) { Write-Host $m -ForegroundColor Green }
    Remove-Item -LiteralPath $DurumDosya -Force -ErrorAction SilentlyContinue
    Write-Host (Dil-Metni 'Önceki oturumdan kalan ayarlar geri yüklendi.' 'Settings left over from the previous session were restored.') -ForegroundColor Green
  } elseif ($artik.Count -eq 0 -and $playitKapatilan -eq 0) {
    Write-Host (Dil-Metni 'Sunucu zaten kapalı.' 'The server is already stopped.') -ForegroundColor Yellow
  }
}
Pencereyi-Kapat 30

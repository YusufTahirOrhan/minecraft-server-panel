# Writes the runtime data of a fake 2.x installation with the 2.1 code itself (runs in a child powershell.exe).
# <Root>\_yonetim must already hold a copy of the 2.1 app (_yonetim of the 2.1 commit) and <Root> the BDS files and worlds.
# The 2.1 ortak.ps1 of that copy is dot-sourced, so $Kok is <Root>: its writers (Yonetim-Ayari-Yaz, Durum-Yaz, Yedek-Al,
# Dosya-Kalici-Yaz, Klasorleri-Hazirla) only write inside <Root>. Nothing else is touched (no %LOCALAPPDATA%, no mutex).
param([string]$Root, [int]$Phone, [string]$Pin, [string]$Language)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'test-paths.ps1')
if (-not $Root.StartsWith((Get-TestWorkDir 'migration') + '\work\', [StringComparison]::OrdinalIgnoreCase)) { throw ('SAFETY: ' + $Root) }
. ([IO.Path]::Combine($Root, '_yonetim\ortak.ps1'))
if ($Kok -ne $Root) { throw ('SAFETY: ortak.ps1 root ' + $Kok) }
Klasorleri-Hazirla

[void](Yonetim-Ayari-Yaz ([ordered]@{
  OtoKapanmaDakika = 90; HosgeldinAcik = $true; HosgeldinMetni = 'Hoş geldin {ad}! <b>"Çok" güzel</b> & ''tırnak'' {sayi}'
  InternetAcik = $false; TelefonErisimi = [bool]$Phone; Dil = $Language; GucPlaniDegistir = $true; PinOzet = $Pin; GelecekAyar = 5
}))

Durum-Yaz ([ordered]@{
  HostPid = $null; SunucuPid = $null; Durum = 'kapali'; Log = (Join-Path $Loglar 'sunucu_2026-12-01_10-00-00.log')
  Baslangic = '2026-12-01T10:00:00'; Hazir = $false; Surum = '1.21.0.1'; Dunya = 'Bedrock level'; Oyuncular = 0
  OyuncuDetay = @([ordered]@{ Ad = 'Ayşe'; Giris = '2026-12-01T10:05:00' }, [ordered]@{ Ad = 'Can'; Giris = '2026-12-01T10:06:00' })
  OtoKapanmaDakika = 90; BosBaslangic = $null
  OncekiPlan = '381b4222-f694-41f0-9685-ff5bb260df2e'; OncekiKapakAC = 1; KapakPlani = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
  Internet = [ordered]@{ Durum = 'kapali'; Adres = $null; Port = 19132; Mesaj = $null; WebSitesiBaglantisi = $null }
})

# Two real 2.1 backups (one second apart: the name is the time).
$y1 = Yedek-Al
Start-Sleep -Milliseconds 1100
$y2 = Yedek-Al
[IO.File]::WriteAllText((Join-Path $Yedekler 'yedek_2026-01-01_00-00-00.zip.tmp'), 'yarım yedek')
[IO.File]::WriteAllText((Join-Path $Yedekler 'not.txt'), 'kullanıcı notu')

Dosya-Kalici-Yaz $SonKapanis (([ordered]@{
  Zaman = '2026-12-01T12:00:00'; CikisKodu = 0; Zorla = $false; Otomatik = $true; Yedek = $y2.Yol; YedekMB = $y2.MB; YedekSayisi = 2
  SilinenYedekler = @('yedek_2025-01-01_00-00-00.zip', 'yedek_2025-01-02_00-00-00.zip'); Guc = @('Güç planı geri yüklendi.'); Hatalar = @()
}) | ConvertTo-Json -Depth 4)

$u8 = New-Object Text.UTF8Encoding($false)
$y = Join-Path $Root '_yonetim'
[IO.File]::WriteAllText((Join-Path $y 'oyuncular.json'), '[{"Ad":"Ayşe","Xuid":"2535400000000001","IlkGiris":"2026-11-01T10:00:00","SonGiris":"2026-12-01T10:05:00","SonCikis":"2026-12-01T11:00:00","ToplamDakika":320,"OturumSayisi":7},{"Ad":"Can","Xuid":"2535400000000002","IlkGiris":"2026-11-02T10:00:00","SonGiris":"2026-12-01T10:06:00","SonCikis":null,"ToplamDakika":15,"OturumSayisi":1}]', $u8)
[IO.File]::WriteAllText((Join-Path $y 'konumlar.json'), '{"Zaman":"2026-12-01T10:30:00","Oyuncular":[{"Ad":"Ayşe","Boyut":"overworld","X":1.5,"Y":64,"Z":-3,"Yon":90.25}]}', $u8)
[IO.File]::WriteAllText((Join-Path $y 'dunya-ayarlari.json'), '{"Bedrock level":{"mod":"survival","zorluk":"easy"},"İkinci Dünya":{"mod":"creative","zorluk":"peaceful"}}', $u8)
[IO.File]::WriteAllText((Join-Path $y 'surumler.json'), '{"sonKontrol":"2026-12-01T09:00:00","kararli":"1.21.0.1","onizleme":"1.21.10.20","gecmis":[{"surum":"1.21.0.1","tur":"kararli","ilkGorulme":"2026-11-01"},{"surum":"1.21.10.20","tur":"onizleme","ilkGorulme":"2026-11-15"}]}', $u8)
[IO.File]::WriteAllText((Join-Path $y 'guncelleme.json'), '{"Durum":"bitti","Pid":4242,"Asama":"Bitti","Yuzde":100,"Mesaj":"Sunucu güncellendi.","Eski":"1.20.0.1","Yeni":"1.21.0.1","Baslangic":"2026-11-30T08:00:00","Bitis":"2026-11-30T08:03:00"}', $u8)
[IO.File]::WriteAllText((Join-Path $y 'oturumlar.json'), '[{"Ozet":"c2Vzc2lvbmhhc2g=","Olusturma":"2026-11-01T10:00:00","SonKullanim":"2026-12-01T10:00:00","Cihaz":"Telefon"}]', $u8)
[IO.File]::WriteAllText((Join-Path $y 'oyuncular.bozuk.json'), '{bozuk', $u8)
[IO.File]::WriteAllText($HostHata, 'host hatası (2.x)', $u8)
[IO.File]::WriteAllText((Join-Path $y 'panel-hata.log'), 'panel hatası (2.x)', $u8)
foreach ($n in 'sunucu_2026-12-01_10-00-00.log', 'sunucu_2026-11-30_09-00-00.log', 'guncelleme_2026-11-29_08-00-00.log', 'geri-yukleme_2026-11-28_07-00-00.log', 'panel.log') {
  [IO.File]::WriteAllText((Join-Path $Loglar $n), ('[Yönetim 10:00] ' + $n), $u8)
}
Write-Output ('OK ' + $y1.Yol + ' ' + $y2.Yol)

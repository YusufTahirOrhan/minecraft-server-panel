# Sunucu panelini derler: _yonetim\SunucuPaneli.exe (simgesiyle birlikte). Telefonda ana ekrana eklenince kullanılan
# PNG simgelerini de yazar: _yonetim\panel\ikon-180.png, ikon-192.png, ikon-512.png.
# Windows'ta yerleşik gelen .NET Framework derleyicisini kullanır; ek kurulum gerekmez. Kurulum klasörü serbesttir:
# yollar bu betiğin konumundan (<kurulum klasörü>\_yonetim\kaynak) bulunur.
# -Dil: çıktı satırlarının dili ('tr' ya da 'en'; kurulum.ps1 kurulum dilini verir). Verilmezse Türkçe.
param([ValidateSet('tr', 'en')][string]$Dil = 'tr')
$ErrorActionPreference = 'Stop'
$kaynak  = $PSScriptRoot
$yonetim = Split-Path $kaynak -Parent
$arayuz  = Join-Path $yonetim 'panel'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$ico = Join-Path $kaynak 'panel.ico'
$exe = Join-Path $yonetim 'SunucuPaneli.exe'

# Simge: yeşil zemin üzerinde sunucu dolabı; dönen değer PNG baytlarıdır.
# $tam: zemin kenarlara kadar dolu ve saydamlık yok (24 bit; telefon simgeleri: iOS saydam yerleri siyah gösterir ve
# köşeleri kendisi yuvarlar). Aksi halde saydam zemin üzerinde yuvarlak köşeli kare (.ico için).
Add-Type -AssemblyName System.Drawing
function Simge-Ciz([int]$n, [bool]$tam = $false) {
  if ($tam) { $bmp = New-Object Drawing.Bitmap $n, $n, ([Drawing.Imaging.PixelFormat]::Format24bppRgb) }
  else { $bmp = New-Object Drawing.Bitmap $n, $n }
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $f = $n / 64.0
  function Yuvarlak([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $p.AddArc($x, $y, 2 * $r, 2 * $r, 180, 90); $p.AddArc($x + $w - 2 * $r, $y, 2 * $r, 2 * $r, 270, 90)
    $p.AddArc($x + $w - 2 * $r, $y + $h - 2 * $r, 2 * $r, 2 * $r, 0, 90); $p.AddArc($x, $y + $h - 2 * $r, 2 * $r, 2 * $r, 90, 90)
    $p.CloseFigure(); $p
  }
  $firca = New-Object Drawing.Drawing2D.LinearGradientBrush ((New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF $n, $n), [Drawing.Color]::FromArgb(67, 160, 71), [Drawing.Color]::FromArgb(27, 94, 32))
  if ($tam) {
    # Kenar piksellerinin yarı boyanmaması için tuvalden biraz taşan bir kare doldurulur.
    $firca.WrapMode = [Drawing.Drawing2D.WrapMode]::TileFlipXY
    $g.FillRectangle($firca, -1, -1, $n + 2, $n + 2)
  } else {
    $g.Clear([Drawing.Color]::Transparent)
    $zemin = Yuvarlak (2 * $f) (2 * $f) (60 * $f) (60 * $f) (14 * $f)
    $g.FillPath($firca, $zemin)
  }
  $beyaz = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(245, 255, 255, 255))
  $yesil = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(46, 125, 50))
  foreach ($y in 14, 28, 42) {
    $g.FillPath($beyaz, (Yuvarlak (13 * $f) ($y * $f) (38 * $f) (10 * $f) (3 * $f)))
    $g.FillEllipse($yesil, 42 * $f, ($y + 3) * $f, 4 * $f, 4 * $f)
    if ($n -ge 32) { $g.FillRectangle($yesil, 18 * $f, ($y + 4) * $f, 14 * $f, 2 * $f) }
  }
  $g.Dispose()
  $ms = New-Object IO.MemoryStream
  $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
  , $ms.ToArray()
}
$boyutlar = 16, 24, 32, 48, 64, 256
$resimler = @($boyutlar | ForEach-Object { , (Simge-Ciz $_) })
$cikti = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $cikti
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$boyutlar.Count)
$konum = 6 + 16 * $boyutlar.Count
for ($i = 0; $i -lt $boyutlar.Count; $i++) {
  $b = $boyutlar[$i] % 256
  $w.Write([byte]$b); $w.Write([byte]$b); $w.Write([byte]0); $w.Write([byte]0)
  $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$resimler[$i].Length); $w.Write([uint32]$konum)
  $konum += $resimler[$i].Length
}
foreach ($r in $resimler) { $w.Write($r) }
$w.Flush()
[IO.File]::WriteAllBytes($ico, $cikti.ToArray())

# Telefon simgeleri (panel\manifest.webmanifest ve index.html'deki apple-touch-icon bunları gösterir).
if (-not (Test-Path -LiteralPath $arayuz)) { [void](New-Item -ItemType Directory -Path $arayuz) }
foreach ($boyut in 180, 192, 512) {
  [IO.File]::WriteAllBytes((Join-Path $arayuz ('ikon-' + $boyut + '.png')), (Simge-Ciz $boyut $true))
}

& $csc /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 /win32icon:$ico /out:$exe `
  /r:System.Web.Extensions.dll /r:System.Windows.Forms.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll `
  (Join-Path $kaynak 'SunucuPaneli.cs')
$en = ($Dil -ceq 'en')
if ($LASTEXITCODE -ne 0) {
  if ($en) { throw "Build failed (exit code $LASTEXITCODE)." } else { throw "Derleme başarısız (çıkış kodu $LASTEXITCODE)." }
}
if ($en) { Write-Host "Built: $exe" } else { Write-Host "Derlendi: $exe" }
if ($en) { $s = 'Phone icons: ' } else { $s = 'Telefon simgeleri: ' }
Write-Host ($s + (Join-Path $arayuz 'ikon-180.png') + ", ikon-192.png, ikon-512.png")

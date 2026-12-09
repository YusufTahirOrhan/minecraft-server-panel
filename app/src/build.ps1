# Builds the server panel: app\ServerPanel.exe (with its icon). Also writes the PNG icons used when the panel is
# added to a phone's home screen: app\panel\icon-180.png, icon-192.png, icon-512.png.
# Uses the .NET Framework compiler that ships with Windows; nothing extra to install. The install folder is free:
# paths are found from this script's location (<install folder>\app\src).
# -Language: language of the output lines ('tr' or 'en'; setup.ps1 passes the setup language). Turkish if not given.
param([ValidateSet('tr', 'en')][string]$Language = 'tr')
$ErrorActionPreference = 'Stop'
$src  = $PSScriptRoot
$management = Split-Path $src -Parent
$webRoot  = Join-Path $management 'panel'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$ico = Join-Path $src 'panel.ico'
$exe = Join-Path $management 'ServerPanel.exe'
$en = ($Language -ceq 'en')

# App version: app\VERSION (X.Y.Z) is the only place it is written; it goes into the exe's version attributes (the panel reads
# it from there). common.ps1 (Get-AppVersion) and tools\make-release.ps1 read the same file.
$versionFile = Join-Path $management 'VERSION'
$appVersion = ''
if ([IO.File]::Exists($versionFile)) { $appVersion = ([IO.File]::ReadAllText($versionFile)).Trim() }
if ($appVersion -cnotmatch '^[0-9]{1,5}\.[0-9]{1,5}\.[0-9]{1,5}$') {
  if ($en) { throw "app\VERSION is missing or not in the form X.Y.Z: $versionFile" } else { throw "app\VERSION eksik ya da X.Y.Z biçiminde değil: $versionFile" }
}

# Icon: a server rack on a green background; returns the PNG bytes.
# $full: background fills to the edges and has no transparency (24 bit; phone icons: iOS shows transparent areas as black and
# rounds the corners itself). Otherwise a rounded square on a transparent background (for the .ico).
Add-Type -AssemblyName System.Drawing
function New-IconBitmap([int]$n, [bool]$full = $false) {
  if ($full) { $bmp = New-Object Drawing.Bitmap $n, $n, ([Drawing.Imaging.PixelFormat]::Format24bppRgb) }
  else { $bmp = New-Object Drawing.Bitmap $n, $n }
  $g = [Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = 'AntiAlias'
  $f = $n / 64.0
  function New-RoundedRectPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $p.AddArc($x, $y, 2 * $r, 2 * $r, 180, 90); $p.AddArc($x + $w - 2 * $r, $y, 2 * $r, 2 * $r, 270, 90)
    $p.AddArc($x + $w - 2 * $r, $y + $h - 2 * $r, 2 * $r, 2 * $r, 0, 90); $p.AddArc($x, $y + $h - 2 * $r, 2 * $r, 2 * $r, 90, 90)
    $p.CloseFigure(); $p
  }
  $brush = New-Object Drawing.Drawing2D.LinearGradientBrush ((New-Object Drawing.PointF 0, 0), (New-Object Drawing.PointF $n, $n), [Drawing.Color]::FromArgb(67, 160, 71), [Drawing.Color]::FromArgb(27, 94, 32))
  if ($full) {
    # Fill a square slightly larger than the canvas so the edge pixels are not half painted.
    $brush.WrapMode = [Drawing.Drawing2D.WrapMode]::TileFlipXY
    $g.FillRectangle($brush, -1, -1, $n + 2, $n + 2)
  } else {
    $g.Clear([Drawing.Color]::Transparent)
    $background = New-RoundedRectPath (2 * $f) (2 * $f) (60 * $f) (60 * $f) (14 * $f)
    $g.FillPath($brush, $background)
  }
  $white = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(245, 255, 255, 255))
  $green = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(46, 125, 50))
  foreach ($y in 14, 28, 42) {
    $g.FillPath($white, (New-RoundedRectPath (13 * $f) ($y * $f) (38 * $f) (10 * $f) (3 * $f)))
    $g.FillEllipse($green, 42 * $f, ($y + 3) * $f, 4 * $f, 4 * $f)
    if ($n -ge 32) { $g.FillRectangle($green, 18 * $f, ($y + 4) * $f, 14 * $f, 2 * $f) }
  }
  $g.Dispose()
  $ms = New-Object IO.MemoryStream
  $bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
  , $ms.ToArray()
}
$sizes = 16, 24, 32, 48, 64, 256
$images = @($sizes | ForEach-Object { , (New-IconBitmap $_) })
$output = New-Object IO.MemoryStream
$w = New-Object IO.BinaryWriter $output
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
$position = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $b = $sizes[$i] % 256
  $w.Write([byte]$b); $w.Write([byte]$b); $w.Write([byte]0); $w.Write([byte]0)
  $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$position)
  $position += $images[$i].Length
}
foreach ($r in $images) { $w.Write($r) }
$w.Flush()
[IO.File]::WriteAllBytes($ico, $output.ToArray())

# Phone icons (shown by panel\manifest.webmanifest and the apple-touch-icon in index.html).
if (-not (Test-Path -LiteralPath $webRoot)) { [void](New-Item -ItemType Directory -Path $webRoot) }
foreach ($dimension in 180, 192, 512) {
  [IO.File]::WriteAllBytes((Join-Path $webRoot ('icon-' + $dimension + '.png')), (New-IconBitmap $dimension $true))
}

# Sources: every .cs file in this folder (ServerPanel.cs, Minimap.cs, JavaMap.cs, ...; setup.ps1 copies src\*.cs).
$sources = @(Get-ChildItem -LiteralPath $src -File | Where-Object { $_.Extension -ieq '.cs' } | Sort-Object Name | ForEach-Object { $_.FullName })
# The version attributes are compiled from a temporary file (deleted right after), so nothing is written into the source folder.
$versionSource = Join-Path ([IO.Path]::GetTempPath()) ('ServerPanel-version-' + [Guid]::NewGuid().ToString('N') + '.cs')
[IO.File]::WriteAllText($versionSource, ('[assembly: System.Reflection.AssemblyVersion("' + $appVersion + '.0")]' + "`r`n" +
  '[assembly: System.Reflection.AssemblyFileVersion("' + $appVersion + '.0")]' + "`r`n" +
  '[assembly: System.Reflection.AssemblyInformationalVersion("' + $appVersion + '")]' + "`r`n"), (New-Object Text.UTF8Encoding($false)))
try {
  & $csc /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 /win32icon:$ico /out:$exe `
    /r:System.Web.Extensions.dll /r:System.Windows.Forms.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Drawing.dll /r:System.Security.dll `
    $sources $versionSource
} finally {
  Remove-Item -LiteralPath $versionSource -Force -ErrorAction SilentlyContinue
}
if ($LASTEXITCODE -ne 0) {
  if ($en) { throw "Build failed (exit code $LASTEXITCODE)." } else { throw "Derleme başarısız (çıkış kodu $LASTEXITCODE)." }
}
if ($en) { Write-Host "Built: $exe" } else { Write-Host "Derlendi: $exe" }
if ($en) { $s = 'Phone icons: ' } else { $s = 'Telefon simgeleri: ' }
Write-Host ($s + (Join-Path $webRoot 'icon-180.png') + ", icon-192.png, icon-512.png")

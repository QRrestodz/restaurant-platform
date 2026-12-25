# Builds the Windows desktop dashboard (Electron) for this restaurant.
# Output: desktop-app\dist\<Product Name>-win32-x64\  and  desktop-app\dist\<Product Name>-win32-x64.zip
#
# Requirements: Node.js 20+ (npm). The first build downloads Electron (~100 MB).
# Usage:  pwsh -File build.ps1
#         pwsh -File build.ps1 -Arch arm64
#         pwsh -File build.ps1 -SkipInstall
param(
  [string]$Arch = 'x64',
  [switch]$SkipInstall
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
Set-Location $here

# Product name comes from ..\brand.json (desktop.productName)
$brand = Get-Content (Join-Path $here '..\brand.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$product = if ($brand.desktop -and $brand.desktop.productName) { [string]$brand.desktop.productName } else { ([string]$brand.name + ' Dashboard') }
$version = (Get-Content (Join-Path $here 'package.json') -Raw -Encoding UTF8 | ConvertFrom-Json).version
if (-not $version) { $version = '1.0.0' }
Write-Host "Building '$product' v$version ($Arch)..."

# 1. icon.ico (256x256) from tools\icon.png
$iconSrc = Join-Path $here 'tools\icon.png'
if (Test-Path $iconSrc) {
  $buildDir = Join-Path $here 'build'
  New-Item -ItemType Directory -Force -Path $buildDir | Out-Null
  Add-Type -AssemblyName System.Drawing
  $img = [System.Drawing.Image]::FromFile($iconSrc)
  try {
    $bmp = New-Object System.Drawing.Bitmap 256, 256
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.DrawImage($img, 0, 0, 256, 256)
    $g.Dispose()
    $bmp.Save((Join-Path $buildDir 'icon-256.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
  } finally { $img.Dispose() }
  & node (Join-Path $here 'tools\make-ico.mjs') (Join-Path $buildDir 'icon-256.png') (Join-Path $buildDir 'icon.ico')
  if ($LASTEXITCODE -ne 0) { throw 'make-ico failed' }
}

# 2. dependencies (Electron + packager) - downloaded once per clone
if (-not $SkipInstall -and -not (Test-Path (Join-Path $here 'node_modules\electron'))) {
  Write-Host 'Installing Electron (first time only)...'
  & npm install --no-audit --no-fund
  if ($LASTEXITCODE -ne 0) { throw 'npm install failed' }
}

# 3. package the app
$dist = Join-Path $here 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null
$packArgs = @(
  '.', $product,
  "--platform=win32",
  "--arch=$Arch",
  "--out=$dist",
  '--overwrite',
  "--app-version=$version",
  "--icon=$(Join-Path $here 'build\icon.ico')",
  '--ignore=^/dist($|/)',
  '--ignore=^/build($|/)',
  '--ignore=^/\.gitignore$',
  '--ignore=^/build\.ps1$',
  '--ignore=^/README\.md$',
  "--extra-resource=$(Join-Path $here '..\brand.json')"
)
& npx --yes @electron/packager @packArgs
if ($LASTEXITCODE -ne 0) { throw 'electron packager failed' }

$outDir = Join-Path $dist ("$product-win32-$Arch")
if (-not (Test-Path $outDir)) { throw "packager output not found: $outDir" }
$zip = Join-Path $dist ("$product-win32-$Arch.zip")
if (Test-Path $zip) { Remove-Item $zip -Force }
Compress-Archive -Path (Join-Path $outDir '*') -DestinationPath $zip
Write-Host ''
Write-Host "OK -> $outDir"
Write-Host "ZIP -> $zip"

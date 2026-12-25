<#
.SYNOPSIS
  Creates a new restaurant clone from the shared template.

.DESCRIPTION
  Copies template\ -> restaurants\<slug>\ and applies the restaurant's brand
  (brand.json: name, colors, logo, phones, Supabase project, URLs, package ids,
  Android apps, desktop app). Each clone is a complete, independent site + apps
  that talks to its own Supabase project.

  Re-running on an existing clone: pass -Force to recreate it from the template
  (the old folder is deleted), or simply edit <clone>\brand.json and run
      node scripts\apply-brand.mjs --dir restaurants\<slug>

.EXAMPLE
  pwsh -File scripts\new-restaurant.ps1 -Slug pizza-house -Name "Pizza House" `
       -SupabaseUrl https://xxxx.supabase.co -SupabaseKey sb_publishable_xxx `
       -SiteUrl https://pizzahouse.example.com -Logo .\logo.png -Icon .\icon.png

.EXAMPLE
  # From a prepared brand file (used for the Smile Food reference clone)
  pwsh -File scripts\new-restaurant.ps1 -Slug smile-food -BrandJson .\smile-food.brand.json

.EXAMPLE
  # Build the 3 Android APKs + the Windows desktop app right away
  pwsh -File scripts\new-restaurant.ps1 -Slug pizza-house -Name "Pizza House" -BuildApps
#>
param(
  [Parameter(Mandatory = $true)]
  [ValidatePattern('^[a-z0-9][a-z0-9-]*$')]
  [string]$Slug,

  # Display name, e.g. "Pizza House" (default: taken from -BrandJson or "My Restaurant")
  [string]$Name,

  # Optional brand.json whose fields are merged over the template's brand.json
  [string]$BrandJson,

  # Supabase project (Project URL + anon / publishable key) - leave empty to use the local mock
  [string]$SupabaseUrl,
  [string]$SupabaseKey,

  # Public website URL where this clone's folder will be deployed (no /admin/ suffix)
  [string]$SiteUrl,

  # Logo (wide, transparent PNG/WebP/JPG) and square app icon (512x512 PNG)
  [string]$Logo,
  [string]$Icon,

  # Optional contact / ordering overrides
  [string]$WhatsApp,
  [string]$Phones,        # comma or space separated, e.g. "0673455742,0799917014"
  [string]$OrderPrefix,   # e.g. "SF" -> SF-000123
  [string]$Currency,
  [string]$TaglineEn,
  [string]$TaglineFr,
  [string]$TaglineAr,

  # Delete an existing restaurants\<slug> folder first
  [switch]$Force,

  # Run the app build scripts after cloning (customer/admin/table APK + desktop app)
  [switch]$BuildApps,

  # Skip PNG launcher icon generation (faster; icons stay as copied from the template)
  [switch]$SkipIcons
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$template = Join-Path $repo 'template'
$dest = Join-Path $repo 'restaurants' $Slug
$applyBrand = Join-Path $repo 'scripts\apply-brand.mjs'

if (-not (Test-Path (Join-Path $template 'brand.json'))) { throw "Template not found: $template" }
if (-not (Test-Path $applyBrand)) { throw "Missing script: $applyBrand" }

Write-Host "== New restaurant '$Slug' =="
Write-Host "   template : $template"
Write-Host "   clone    : $dest"

# 1. copy template -> restaurants\<slug>
if (Test-Path $dest) {
  if (-not $Force) {
    throw "Already exists: $dest  (use -Force to recreate it, or edit brand.json there and run: node scripts\apply-brand.mjs --dir restaurants\$Slug)"
  }
  Write-Host '   -Force: removing the existing clone...'
  Remove-Item -Recurse -Force $dest
}
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
Copy-Item -Path $template -Destination $dest -Recurse -Force

# never copy build outputs / dependencies
$junkDirs = @(
  'desktop-app\node_modules', 'desktop-app\dist', 'desktop-app\build',
  'apps\customer-app\build', 'apps\admin-app\build', 'apps\table-app\build'
)
foreach ($j in $junkDirs) {
  $p = Join-Path $dest $j
  if (Test-Path $p) { Remove-Item -Recurse -Force $p }
}

# 2. apply the brand (regenerates brand.js/css, web titles, seed settings, Android ids/urls, desktop config, icons)
$abArgs = @($applyBrand, '--dir', $dest, '--slug', $Slug)
function Add-Arg([string]$flag, [string]$value) {
  if ($value -and $value.Trim()) { $script:abArgs += @("--$flag", $value.Trim()) }
}
if ($BrandJson) {
  if (-not (Test-Path $BrandJson)) { throw "BrandJson not found: $BrandJson" }
  $abArgs += @('--brand-json', (Resolve-Path $BrandJson).Path)
}
Add-Arg 'name' $Name
Add-Arg 'site-url' $SiteUrl
Add-Arg 'supabase-url' $SupabaseUrl
Add-Arg 'supabase-key' $SupabaseKey
Add-Arg 'whatsapp' $WhatsApp
Add-Arg 'phones' $Phones
Add-Arg 'order-prefix' $OrderPrefix
Add-Arg 'currency' $Currency
Add-Arg 'tagline-en' $TaglineEn
Add-Arg 'tagline-fr' $TaglineFr
Add-Arg 'tagline-ar' $TaglineAr
if ($Logo) {
  if (-not (Test-Path $Logo)) { throw "Logo not found: $Logo" }
  $abArgs += @('--logo', (Resolve-Path $Logo).Path)
}
if ($Icon) {
  if (-not (Test-Path $Icon)) { throw "Icon not found: $Icon" }
  $abArgs += @('--icon', (Resolve-Path $Icon).Path)
}
if ($SkipIcons) { $abArgs += '--skip-icons' }

Write-Host ''
& node @abArgs
if ($LASTEXITCODE -ne 0) { throw 'apply-brand.mjs failed' }

# 3. optional: build the apps now
if ($BuildApps) {
  Write-Host ''
  Write-Host '== Building apps =='
  foreach ($a in @('customer-app', 'admin-app', 'table-app')) {
    $script = Join-Path $dest "apps\$a\build.ps1"
    if (-not (Test-Path $script)) { Write-Host "   skip $a (no build.ps1)"; continue }
    Write-Host "   building $a..."
    & pwsh -NoProfile -ExecutionPolicy Bypass -File $script
    if ($LASTEXITCODE -ne 0) { throw "Build failed: $a" }
  }
  $dscript = Join-Path $dest 'desktop-app\build.ps1'
  if (Test-Path $dscript) {
    Write-Host '   building desktop-app...'
    & pwsh -NoProfile -ExecutionPolicy Bypass -File $dscript
    if ($LASTEXITCODE -ne 0) { throw 'Build failed: desktop-app' }
  }
}

# 4. checklist
$brand = Get-Content (Join-Path $dest 'brand.json') -Raw -Encoding UTF8 | ConvertFrom-Json
Write-Host ''
Write-Host "== Done: $($brand.name)  ->  restaurants\$Slug =="
Write-Host ''
Write-Host 'Next steps:'
Write-Host "  1. Supabase: create the restaurant's project, then run in SQL Editor (in order):"
Write-Host "       restaurants\$Slug\supabase\install.sql   (schema + demo menu; or schema.sql + your own seed)"
Write-Host "     Create the admin user in Authentication > Users (email + password)."
Write-Host "  2. Check restaurants\$Slug\brand.json  (supabase.url / supabase.key / siteUrl) and re-run if changed:"
Write-Host "       node scripts\apply-brand.mjs --dir restaurants\$Slug"
Write-Host "  3. Deploy the folder restaurants\$Slug\ to your static hosting (the whole folder: index.html, table.html, admin\, apps\...)"
Write-Host "  4. Build apps (if not built now):"
Write-Host "       pwsh -File restaurants\$Slug\apps\customer-app\build.ps1"
Write-Host "       pwsh -File restaurants\$Slug\apps\admin-app\build.ps1"
Write-Host "       pwsh -File restaurants\$Slug\apps\table-app\build.ps1"
Write-Host "       pwsh -File restaurants\$Slug\desktop-app\build.ps1"
Write-Host "  5. Local preview with the mock database:  node restaurants\$Slug\dev\mock-server.mjs"
Write-Host "  6. Table QR codes: Admin > Settings > print table QR sheet (tables 1..N)."

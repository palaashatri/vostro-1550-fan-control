# package.ps1 - builds dist/vostro-fan-control-<Version>.zip for a release.
# Builds the driver first when the WDK/MSVC toolchain is available.
param(
    [string]$Version = 'dev'
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path $PSScriptRoot -Parent
$dist = Join-Path $repoRoot 'dist'
$stage = Join-Path $dist "stage-$Version"

New-Item -ItemType Directory -Path $dist -Force | Out-Null
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $stage -Force | Out-Null

# Try to include a freshly built driver binary; not fatal without the toolchain.
$sys = Join-Path $repoRoot 'driver\ecaccess.sys'
if (-not (Test-Path $sys)) {
    try {
        & (Join-Path $repoRoot 'driver\build.ps1')
    } catch {
        Write-Warning "Driver build skipped (toolchain not available): $($_.Exception.Message)"
    }
}

foreach ($dir in 'app', 'driver', 'installer') {
    Copy-Item (Join-Path $repoRoot $dir) (Join-Path $stage $dir) -Recurse -Force
}
Copy-Item (Join-Path $repoRoot 'README.md') $stage

# strip build artifacts and machine-specific files
Remove-Item (Join-Path $stage 'driver\*.obj') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $stage 'app\fan-config.json') -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $stage 'app\discovery') -Recurse -Force -ErrorAction SilentlyContinue
if (-not (Test-Path $sys)) {
    Remove-Item (Join-Path $stage 'driver\ecaccess.sys') -Force -ErrorAction SilentlyContinue
}

$zip = Join-Path $dist "vostro-fan-control-$Version.zip"
Remove-Item $zip -Force -ErrorAction SilentlyContinue
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip
Remove-Item $stage -Recurse -Force

Write-Host "Created $zip" -ForegroundColor Green

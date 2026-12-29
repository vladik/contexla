param(
  [ValidateSet("prod")]
  [string]$Environment = "prod",
  [switch]$SkipDependencyFetch,
  [switch]$Distribution
)

$ErrorActionPreference = "Stop"
$platform = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..\platform")).Path
$previousMixEnv = $env:MIX_ENV
$env:MIX_ENV = $Environment

Push-Location $platform
try {
  if (-not $SkipDependencyFetch) {
    mix deps.get --only $Environment
    if ($LASTEXITCODE -ne 0) { throw "Dependency fetch failed." }
  }

  mix assets.setup
  if ($LASTEXITCODE -ne 0) { throw "Asset setup failed." }

  mix assets.deploy
  if ($LASTEXITCODE -ne 0) { throw "Asset build failed." }

  mix release contexla --overwrite
  if ($LASTEXITCODE -ne 0) { throw "Release build failed." }

  $releasePath = Join-Path $platform "_build\$Environment\rel\contexla"
  Write-Host "Built Contexla release at $releasePath"

  if ($Distribution) {
    $root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
    $distDir = Join-Path $root "dist"
    $zipPath = Join-Path $distDir "contexla-windows.zip"

    if (Test-Path $distDir) { Remove-Item $distDir -Recurse -Force }
    New-Item -ItemType Directory -Path $distDir | Out-Null

    $examplesDir = Join-Path $releasePath "examples"
    if (-not (Test-Path $examplesDir)) {
      New-Item -ItemType Directory -Path $examplesDir | Out-Null
    }
    Copy-Item (Join-Path $root "cli\examples\seaweedfs.json") $examplesDir -Force

    Write-Host "Creating distribution ZIP: $zipPath"
    Compress-Archive -Path "$releasePath\*" -DestinationPath $zipPath -Force
    Write-Host "Distribution package: $zipPath"
  }
} finally {
  Pop-Location

  if ($null -eq $previousMixEnv) {
    Remove-Item Env:MIX_ENV -ErrorAction SilentlyContinue
  } else {
    $env:MIX_ENV = $previousMixEnv
  }
}

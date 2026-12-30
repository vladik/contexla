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

# Checks whether any DLLs in the release output directory are locked by another process.
# Returns the list of locked file paths, or an empty array when the directory is clean.
function Get-LockedReleaseDlls {
  param([string]$relPath)
  if (-not (Test-Path $relPath)) { return @() }
  $locked = [System.Collections.Generic.List[string]]::new()
  Get-ChildItem -Recurse $relPath -Filter "*.dll" -ErrorAction SilentlyContinue | ForEach-Object {
    try {
      $f = [System.IO.File]::Open($_.FullName, 'Open', 'ReadWrite', 'None')
      $f.Close()
    } catch {
      $locked.Add($_.FullName)
    }
  }
  return $locked.ToArray()
}

# Validates a ZIP archive by decompressing every entry. Throws if the archive is
# corrupt or any entry cannot be decompressed.
function Assert-ArchiveValid {
  param([string]$zipPath)
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
  try {
    $buf = New-Object byte[] 65536
    $count = 0
    foreach ($entry in $archive.Entries) {
      if ($entry.Length -gt 0) {
        $stream = $entry.Open()
        try { while ($stream.Read($buf, 0, $buf.Length) -gt 0) {} }
        finally { $stream.Dispose() }
      }
      $count++
    }
    Write-Host "Archive validated: $count entries extracted cleanly"
  } finally {
    $archive.Dispose()
  }
}

Push-Location $platform
try {
  if (-not $SkipDependencyFetch) {
    # Temporarily relax error handling so advisory-only stderr output (exit 0) doesn't terminate
    $prevEA = $ErrorActionPreference; $ErrorActionPreference = "Continue"
    mix deps.get --only $Environment
    $depsExitCode = $LASTEXITCODE
    $ErrorActionPreference = $prevEA
    if ($depsExitCode -ne 0) { throw "Dependency fetch failed." }
  }

  mix assets.setup
  if ($LASTEXITCODE -ne 0) { throw "Asset setup failed." }

  mix assets.deploy
  if ($LASTEXITCODE -ne 0) { throw "Asset build failed." }

  # Check for a running release that has DLLs locked in the build output directory.
  # Locked DLLs prevent mix release from cleaning the directory. Stop the running
  # release before rebuilding, then retry.
  $relPath = Join-Path $platform "_build\$Environment\rel"
  $locked = Get-LockedReleaseDlls $relPath
  if ($locked.Count -gt 0) {
    $fileList = $locked -join "`n  "
    throw @"
Build output directory contains files locked by another process.
A Contexla release may be running from: $relPath

Stop the running release, then retry this script.
To identify the process:
  Get-Process | Where-Object { `$_.Path -like '*contexla*' }

Locked files:
  $fileList
"@
  }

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

    $wh = Get-ChildItem -Path (Join-Path $releasePath "lib") -Filter "contexla_website_health-*" -Directory | Select-Object -First 1
    if ($wh) {
      $websiteHealthEbin = "lib/$($wh.Name)/ebin"
    } else {
      $websiteHealthEbin = "lib/contexla_website_health-0.1.0/ebin"
    }

    $sampleConfigPath = Join-Path $examplesDir ".env.contexla.sample"
    $sampleConfig = @"
# Contexla sample environment configuration
# Copy to the persistent config location:
#   Windows: %PROGRAMDATA%\Contexla\contexla@127.0.0.1\.env.contexla
#   Linux:   /etc/contexla/contexla@127.0.0.1/.env.contexla
# Then run: contexla config

DATABASE_URL=ecto://user:password@localhost/contexla
SECRET_KEY_BASE=
CONTEXLA_ENCRYPTION_KEY=
PORT=4100

# Artifact storage (S3-compatible)
CONTEXLA_ARTIFACTS_ENDPOINT=http://localhost:18333
CONTEXLA_ARTIFACTS_BUCKET=contexla-artifacts
CONTEXLA_ARTIFACTS_REGION=us-east-1
CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=
CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=

# Website Health application (included in release)
CONTEXLA_APPLICATION_PACKAGES=$websiteHealthEbin|Contexla.Applications.WebsiteHealth.Package

# Node role: all | web | worker (default: all)
CONTEXLA_NODE_ROLE=all

# Topology: standalone | distributed (default: standalone)
CONTEXLA_TOPOLOGY=standalone
"@
    Set-Content -Path $sampleConfigPath -Value $sampleConfig -Encoding utf8
    Write-Host "Sample configuration: examples\.env.contexla.sample"

    Write-Host "Creating distribution ZIP: $zipPath"
    $archiveException = $null
    try {
      Compress-Archive -Path "$releasePath\*" -DestinationPath $zipPath -Force
    } catch {
      $archiveException = $_
    }

    # Validate by decompressing every entry regardless of whether Compress-Archive threw.
    # On Windows, Compress-Archive may throw on Dispose() when release DLLs have
    # user-mapped sections open during compression; the archive is typically still
    # written correctly in that case. Full extraction catches genuine corruption.
    Assert-ArchiveValid $zipPath

    if ($archiveException) {
      Write-Host "Note: Compress-Archive threw during finalization (Windows DLL locking); archive passed full extraction."
    }

    $sizeMB = [math]::Round((Get-Item $zipPath).Length / 1MB, 1)
    Write-Host "Distribution package: $zipPath ($sizeMB MB)"
  }
} finally {
  Pop-Location

  if ($null -eq $previousMixEnv) {
    Remove-Item Env:MIX_ENV -ErrorAction SilentlyContinue
  } else {
    $env:MIX_ENV = $previousMixEnv
  }
}

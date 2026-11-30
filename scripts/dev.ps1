param(
  [ValidateRange(1, 65535)]
  [int]$Port = 4100,
  [switch]$Iex
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path

function Build-Package {
  param([string]$RelPath)
  Write-Host "==> Building $RelPath" -ForegroundColor Cyan
  Push-Location (Join-Path $repoRoot $RelPath)
  try {
    mix deps.get
    if ($LASTEXITCODE -ne 0) { throw "deps.get failed for $RelPath" }
    mix compile
    if ($LASTEXITCODE -ne 0) { throw "compile failed for $RelPath" }
  } finally {
    Pop-Location
  }
}

function Ebin {
  param([string]$RelPath, [string]$AppName)
  $path = [System.IO.Path]::Combine($repoRoot, $RelPath, "_build", "dev", "lib", $AppName, "ebin")
  return $path.Replace("\", "/")
}

# ── Applications ──────────────────────────────────────────────────────────────
Build-Package "applications/content_integrity_monitor"
Build-Package "applications/digital_estate_assessment"

$env:CONTEXLA_APPLICATION_PACKAGES = @(
  "$(Ebin 'applications/content_integrity_monitor' 'content_integrity_monitor')|Contexla.Applications.ContentIntegrityMonitor.Package",
  "$(Ebin 'applications/digital_estate_assessment' 'contexla_estate')|Contexla.Applications.DigitalEstateAssessment.Package"
) -join ";"

# ── Integrations ──────────────────────────────────────────────────────────────
Build-Package "integrations/drupal"

$env:CONTEXLA_INTEGRATION_PACKAGES = @(
  "$(Ebin 'integrations/drupal' 'contexla_drupal')|Contexla.Integrations.Drupal.Package"
) -join ";"

# ── Adapters ──────────────────────────────────────────────────────────────────
Build-Package "adapters/generic_http_json"
Build-Package "adapters/generic_http_html"
Build-Package "adapters/generic_csv"

$env:CONTEXLA_ADAPTER_PACKAGES = @(
  "$(Ebin 'adapters/generic_http_json' 'generic_http_json')|Contexla.Adapters.GenericHttpJson.Package",
  "$(Ebin 'adapters/generic_http_html' 'generic_http_html')|Contexla.Adapters.GenericHttpHtml.Package",
  "$(Ebin 'adapters/generic_csv'       'generic_csv'      )|Contexla.Adapters.GenericCsv.Package"
) -join ";"

# ── Tools ─────────────────────────────────────────────────────────────────────
Build-Package "tools/pdf_text"

Write-Host "==> npm install (tools/web_browser)" -ForegroundColor Cyan
Push-Location (Join-Path $repoRoot "tools/web_browser")
try {
  npm install --silent
  if ($LASTEXITCODE -ne 0) { throw "npm install failed for tools/web_browser" }
  mix deps.get
  if ($LASTEXITCODE -ne 0) { throw "deps.get failed for tools/web_browser" }
  mix compile --force
  if ($LASTEXITCODE -ne 0) { throw "compile failed for tools/web_browser" }
} finally {
  Pop-Location
}

# Mix copies priv files only when .ex files change. Force-sync priv so .js edits are always picked up.
Write-Host "==> Syncing priv files (tools/web_browser)" -ForegroundColor Cyan
$wbPrivSrc  = Join-Path $repoRoot "tools/web_browser/priv"
$wbPrivDest = Join-Path $repoRoot "tools/web_browser/_build/dev/lib/web_browser/priv"
if (Test-Path $wbPrivDest) {
  Copy-Item -Path "$wbPrivSrc/*" -Destination $wbPrivDest -Recurse -Force
}

$env:CONTEXLA_TOOL_PACKAGES = @(
  "$(Ebin 'tools/pdf_text'    'pdf_text'   )|Contexla.Tools.PdfText.Package",
  "$(Ebin 'tools/web_browser' 'web_browser')|Contexla.Tools.WebBrowser.Package"
) -join ";"

# ── Platform ──────────────────────────────────────────────────────────────────
Write-Host ""
Write-Host "==> Starting platform on port $Port" -ForegroundColor Green

Push-Location (Join-Path $repoRoot "platform")
try {
  mix deps.get
  if ($LASTEXITCODE -ne 0) { throw "platform deps.get failed" }

  mix ecto.migrate
  if ($LASTEXITCODE -ne 0) { throw "platform migration failed" }

  mix contexla.platform.packages.migrate
  if ($LASTEXITCODE -ne 0) { throw "package migration failed" }

  $env:PORT = $Port.ToString()
  if ($Iex) {
    & iex.bat -S mix phx.server
  } else {
    mix phx.server
  }
} finally {
  Pop-Location
}

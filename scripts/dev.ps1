param(
  [ValidateRange(1, 65535)]
  [int]$Port = 4000,
  [switch]$SkipBrowser
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path

function Build-Package {
  param([string]$RelPath)
  $absPath = Join-Path $repoRoot $RelPath
  Write-Host "==> Building $RelPath" -ForegroundColor Cyan
  Push-Location $absPath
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
  return [System.IO.Path]::Combine($repoRoot, $RelPath, "_build", "dev", "lib", $AppName, "ebin")
}

function Join-PackageRegistrations {
  param([array]$Pairs)
  return ($Pairs | ForEach-Object { "$($_[0])|$($_[1])" }) -join ";"
}

# ── Applications ──────────────────────────────────────────────────────────────
Build-Package "applications/content_integrity_monitor"
Build-Package "applications/digital_estate_assessment"

$env:CONTEXLA_APPLICATION_PACKAGES = Join-PackageRegistrations @(
  @((Ebin "applications/content_integrity_monitor" "content_integrity_monitor"),
    "Contexla.Applications.ContentIntegrityMonitor.Package"),
  @((Ebin "applications/digital_estate_assessment" "contexla_estate"),
    "Contexla.Applications.DigitalEstateAssessment.Package")
)

# ── Integrations ──────────────────────────────────────────────────────────────
Build-Package "integrations/drupal"

$env:CONTEXLA_INTEGRATION_PACKAGES = Join-PackageRegistrations @(
  @((Ebin "integrations/drupal" "contexla_drupal"), "Contexla.Integrations.Drupal.Package")
)

# ── Adapters ──────────────────────────────────────────────────────────────────
Build-Package "adapters/generic_http_json"
Build-Package "adapters/generic_http_html"
Build-Package "adapters/generic_csv"

$env:CONTEXLA_ADAPTER_PACKAGES = Join-PackageRegistrations @(
  @((Ebin "adapters/generic_http_json" "generic_http_json"), "Contexla.Adapters.GenericHttpJson.Package"),
  @((Ebin "adapters/generic_http_html" "generic_http_html"), "Contexla.Adapters.GenericHttpHtml.Package"),
  @((Ebin "adapters/generic_csv"       "generic_csv"),       "Contexla.Adapters.GenericCsv.Package")
)

# ── Tools ─────────────────────────────────────────────────────────────────────
Build-Package "tools/pdf_text"

$toolPairs = @(
  @((Ebin "tools/pdf_text" "pdf_text"), "Contexla.Tools.PdfText.Package")
)

if (-not $SkipBrowser) {
  Build-Package "tools/web_browser"
  $toolPairs += @(
    @((Ebin "tools/web_browser" "web_browser"), "Contexla.Tools.WebBrowser.Package")
  )
}

$env:CONTEXLA_TOOL_PACKAGES = Join-PackageRegistrations $toolPairs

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
  mix phx.server
} finally {
  Pop-Location
}

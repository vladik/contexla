param(
  [ValidateRange(1, 65535)]
  [int]$Port = 4000,
  [switch]$SkipBrowser
)

$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path

function Build-Package {
  param([string]$RelPath)
  $absPath = (Resolve-Path -LiteralPath (Join-Path $repoRoot $RelPath)).Path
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
  return $absPath
}

function Get-Ebin {
  param([string]$AbsPath, [string]$AppName)
  return Join-Path $AbsPath "_build\dev\lib\$AppName\ebin"
}

function Format-Packages {
  param([array]$Pairs)
  return ($Pairs | ForEach-Object { "$($_[0])|$($_[1])" }) -join ";"
}

# ── Applications ─────────────────────────────────────────────────────────────
$cimPath = Build-Package "applications/content_integrity_monitor"
$deaPath = Build-Package "applications/digital_estate_assessment"

$env:CONTEXLA_APPLICATION_PACKAGES = Format-Packages @(
  @((Get-Ebin $cimPath "content_integrity_monitor"), "Contexla.Applications.ContentIntegrityMonitor.Package"),
  @((Get-Ebin $deaPath "contexla_estate"),           "Contexla.Applications.DigitalEstateAssessment.Package")
)

# ── Integrations ─────────────────────────────────────────────────────────────
$drupalPath = Build-Package "integrations/drupal"

$env:CONTEXLA_INTEGRATION_PACKAGES = Format-Packages @(
  @((Get-Ebin $drupalPath "contexla_drupal"), "Contexla.Integrations.Drupal.Package")
)

# ── Adapters ──────────────────────────────────────────────────────────────────
$jsonPath = Build-Package "adapters/generic_http_json"
$htmlPath = Build-Package "adapters/generic_http_html"
$csvPath  = Build-Package "adapters/generic_csv"

$env:CONTEXLA_ADAPTER_PACKAGES = Format-Packages @(
  @((Get-Ebin $jsonPath "generic_http_json"), "Contexla.Adapters.GenericHttpJson.Package"),
  @((Get-Ebin $htmlPath "generic_http_html"), "Contexla.Adapters.GenericHttpHtml.Package"),
  @((Get-Ebin $csvPath  "generic_csv"),       "Contexla.Adapters.GenericCsv.Package")
)

# ── Tools ─────────────────────────────────────────────────────────────────────
$pdfPath = Build-Package "tools/pdf_text"
$toolPairs = @(
  @((Get-Ebin $pdfPath "pdf_text"), "Contexla.Tools.PdfText.Package")
)

if (-not $SkipBrowser) {
  $browserPath = Build-Package "tools/web_browser"
  $toolPairs += @(@((Get-Ebin $browserPath "web_browser"), "Contexla.Tools.WebBrowser.Package"))
}

$env:CONTEXLA_TOOL_PACKAGES = Format-Packages $toolPairs

# ── Platform ──────────────────────────────────────────────────────────────────
$platformPath = Join-Path $repoRoot "platform"
Write-Host ""
Write-Host "==> Starting platform on port $Port" -ForegroundColor Green

Push-Location $platformPath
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

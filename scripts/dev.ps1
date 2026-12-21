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
Build-Package "applications/uptime_monitor"
Build-Package "applications/content_feeder"
Build-Package "applications/website_health"

$env:CONTEXLA_APPLICATION_PACKAGES = @(
  "$(Ebin 'applications/content_integrity_monitor' 'content_integrity_monitor'      )|Contexla.Applications.ContentIntegrityMonitor.Package",
  "$(Ebin 'applications/digital_estate_assessment' 'contexla_estate'                )|Contexla.Applications.DigitalEstateAssessment.Package",
  "$(Ebin 'applications/uptime_monitor'            'contexla_uptime'                )|Contexla.Applications.UptimeMonitor.Package",
  "$(Ebin 'applications/content_feeder'            'content_feeder'                 )|Contexla.Applications.ContentFeeder.Package",
  "$(Ebin 'applications/website_health'            'contexla_website_health'        )|Contexla.Applications.WebsiteHealth.Package"
) -join ";"

# ── Connectors ────────────────────────────────────────────────────────────────
Build-Package "connectors/http"
Build-Package "connectors/file"
Build-Package "connectors/webhook"
Build-Package "connectors/github"
Build-Package "connectors/storage"

$env:CONTEXLA_CONNECTOR_PACKAGES = @(
  "$(Ebin 'connectors/http'     'contexla_connector_http'    )|Contexla.Connectors.Http.Package",
  "$(Ebin 'connectors/file'     'contexla_connector_file'    )|Contexla.Connectors.File.Package",
  "$(Ebin 'connectors/webhook'  'contexla_connector_webhook' )|Contexla.Connectors.Webhook.Package",
  "$(Ebin 'connectors/github'   'contexla_connector_github'  )|Contexla.Connectors.Github.Package",
  "$(Ebin 'connectors/storage'  'contexla_connector_storage' )|Contexla.Connectors.Storage.Package"
) -join ";"

# ── Tools ─────────────────────────────────────────────────────────────────────
Build-Package "tools/html_parser"
Build-Package "tools/pdf_text"

Write-Host "==> Building tools/web_browser" -ForegroundColor Cyan
Push-Location (Join-Path $repoRoot "tools/web_browser")
try {
  $nodeModulesPath = Join-Path $repoRoot "tools/web_browser/node_modules"
  if (-not (Test-Path $nodeModulesPath)) {
    Write-Host "    npm install (first run)" -ForegroundColor DarkCyan
    npm install --silent
    if ($LASTEXITCODE -ne 0) { throw "npm install failed for tools/web_browser" }
  }
  mix deps.get
  if ($LASTEXITCODE -ne 0) { throw "deps.get failed for tools/web_browser" }
  mix compile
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
  "$(Ebin 'tools/html_parser' 'html_parser')|Contexla.Tools.HtmlParser.Package",
  "$(Ebin 'tools/pdf_text'    'pdf_text'   )|Contexla.Tools.PdfText.Package",
  "$(Ebin 'tools/web_browser' 'web_browser')|Contexla.Tools.WebBrowser.Package"
) -join ";"

# ── Platform ──────────────────────────────────────────────────────────────────
# Kill any stale erl processes holding port $Port (left over from a prior Ctrl+C that
# did not terminate the BEAM child). This releases any Oban advisory locks so the new
# run does not block indefinitely on pg_advisory_lock.
$stalePortPid = (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue).OwningProcess |
  Select-Object -First 1
if ($stalePortPid) {
  Write-Host "==> Killing stale process on port $Port (PID $stalePortPid)..." -ForegroundColor Yellow
  Stop-Process -Id $stalePortPid -Force -ErrorAction SilentlyContinue
  Start-Sleep -Milliseconds 500
}

Write-Host ""
Write-Host "==> Starting platform on port $Port" -ForegroundColor Green

Push-Location (Join-Path $repoRoot "platform")
try {
  Write-Host "    [1/4] deps.get..." -ForegroundColor DarkGray
  mix deps.get
  if ($LASTEXITCODE -ne 0) { throw "platform deps.get failed" }

  Write-Host "    [2/4] ecto.migrate..." -ForegroundColor DarkGray
  mix ecto.migrate
  if ($LASTEXITCODE -ne 0) { throw "platform migration failed" }

  Write-Host "    [3/4] packages.migrate..." -ForegroundColor DarkGray
  mix contexla.platform.packages.migrate
  if ($LASTEXITCODE -ne 0) { throw "package migration failed" }

  Write-Host "    [4/4] phx.server - open http://localhost:$Port once you see [info] Running" -ForegroundColor DarkGray
  $env:PORT = $Port.ToString()
  if ($Iex) {
    & iex.bat -S mix phx.server
  } else {
    mix phx.server
  }
} finally {
  Pop-Location
}

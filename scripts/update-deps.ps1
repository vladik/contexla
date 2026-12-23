$ErrorActionPreference = "Stop"
$repoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path

$projects = @(
  # SDKs first — apps/connectors/tools inherit their version constraints
  "platform",
  "applications/sdk",
  "connectors/sdk",
  "tools/sdk",
  # Bundled connectors and tools are a fixed set in this repo
  "connectors/http",
  "connectors/file",
  "connectors/webhook",
  "connectors/github",
  "connectors/storage",
  "tools/html_parser",
  "tools/pdf_text",
  "tools/web_browser"
  # Applications are intentionally excluded — they are installable packages
  # with their own release lifecycle. Run update-deps.ps1 inside each app
  # directory individually if needed.
)

foreach ($p in $projects) {
  Write-Host "==> $p" -ForegroundColor Cyan
  Push-Location (Join-Path $repoRoot $p)
  try {
    mix deps.update --all
    if ($LASTEXITCODE -ne 0) { throw "deps.update failed for $p" }
  } finally {
    Pop-Location
  }
}

Write-Host ""
Write-Host "==> Done. SDK lock files updated." -ForegroundColor Green
Write-Host "    Run dev.ps1 to rebuild with the new versions." -ForegroundColor DarkGray

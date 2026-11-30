param(
  [string]$ApplicationPath = (Join-Path $PSScriptRoot "..\applications\digital_estate_assessment"),
  [ValidateRange(1, 65535)]
  [int]$Port = 4100
)

$ErrorActionPreference = "Stop"

$application = (Resolve-Path -LiteralPath $ApplicationPath).Path
$platform = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..\platform")).Path

Push-Location $application
try {
  mix compile
  if ($LASTEXITCODE -ne 0) { throw "Application compilation failed." }
} finally {
  Pop-Location
}

$applicationEbin = Join-Path $application "_build\dev\lib\contexla_estate\ebin"

$env:CONTEXLA_APPLICATION_PACKAGES = "$applicationEbin|Contexla.Applications.DigitalEstateAssessment.Package"
$env:PORT = $Port.ToString()

Push-Location $platform
try {
  mix contexla.platform.packages.migrate
  if ($LASTEXITCODE -ne 0) { throw "Application package migration failed." }

  mix phx.server
} finally {
  Pop-Location
}

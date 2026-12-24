# Getting started

## Prerequisites

- Elixir 1.20 and Erlang/OTP 29
- Docker with Compose for the development PostgreSQL service
- Git
- Node.js is not required for the Phoenix asset toolchain

## Repository structure

```text
platform/                             Phoenix release and shared platform
applications/sdk/                     Application package contract
applications/content_integrity_monitor/
applications/uptime_monitor/
applications/content_feeder/
applications/website_health/
tools/sdk/                            Tool definition and package contract
tools/html_parser/
tools/pdf_text/
tools/web_browser/
connectors/sdk/                       Connector package contract
connectors/http/
connectors/webhook/
connectors/storage/
integrations/sdk/                     Integration package contract
integrations/drupal/
intelligence/providers/               AI provider packages
ui/                                   Shared UI kit (contexla_ui)
docs/                                 Product and architecture source of truth
```

Each package is a separate Mix project. The platform depends only on the SDKs;
it does not compile against any concrete Application, Tool, Connector, or
Integration. These packages are compiled independently and registered through the
runtime registry during development.

## Start PostgreSQL

Start Docker Desktop, then from the repository root:

```powershell
docker compose up -d postgres
```

Default credentials are `contexla/contexla_dev`, port `15432`. Override with
`POSTGRES_PORT`. Development artifacts are stored under `platform/.tmp/artifacts`.

## Run the full platform

The simplest way to compile all packages and start the platform:

```powershell
.\scripts\dev.ps1
```

This updates Hex, compiles all applications, connectors, and tools, sets the
package registration environment variables, runs migrations, and starts
`phx.server` on port 4100. Use `-Port` to override and `-Iex` for an
interactive session:

```powershell
.\scripts\dev.ps1 -Port 4200 -Iex
```

## Run Content Integrity Monitor only

For faster startup when working only on Content Integrity Monitor:

```powershell
.\scripts\dev-integrity.ps1
```

Compiles and registers Content Integrity Monitor only, then migrates and starts
the server on port 4100.

## Bootstrap the administrator

Contexla does not expose public registration and does not ship a default
password. Create the first administrator once:

```powershell
$env:CONTEXLA_ADMIN_EMAIL = "admin@example.com"
$env:CONTEXLA_ADMIN_PASSWORD = "replace-with-a-unique-temporary-password"
mix contexla.admin.bootstrap
Remove-Item Env:CONTEXLA_ADMIN_PASSWORD
```

The task refuses to run after any user exists. The administrator must change the
bootstrap password before accessing platform routes.

## Test packages independently

```powershell
# Applications
Set-Location applications/sdk;                  mix test
Set-Location ../content_integrity_monitor;      mix test
Set-Location ../uptime_monitor;                 mix test
Set-Location ../content_feeder;                 mix test
Set-Location ../website_health;                 mix test

# Tools
Set-Location ../../tools/sdk;                   mix test
Set-Location ../html_parser;                    mix test
Set-Location ../pdf_text;                       mix test

# Connectors
Set-Location ../../connectors/sdk;              mix test
Set-Location ../http;                           mix test
Set-Location ../webhook;                        mix test
Set-Location ../storage;                        mix test

# Integrations
Set-Location ../../integrations/sdk;            mix test
Set-Location ../drupal;                         mix test

# Platform (requires PostgreSQL)
Set-Location ../../platform;                    mix test
```

## Continuous integration

`.github/workflows/ci.yml` compiles, format-checks, and tests every independent
Mix project. The platform job runs against PostgreSQL 17 and builds browser
assets. Each package job is independent — the platform must pass without any
concrete package dependency.

After those jobs pass, CI builds a production platform release with zero
concrete packages, migrates an empty database, bootstraps an administrator, runs
release diagnostics, starts the release, and verifies health endpoints.

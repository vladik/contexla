# Installation and upgrades

## Release contents

The platform is an operating-system-specific BEAM release. Build it on the same
OS/architecture family used by the target host:

```powershell
.\scripts\build-release.ps1
```

The release is written to `platform/_build/prod/rel/contexla`. It intentionally
contains no concrete Application or Integration dependency. A customer
distribution places approved package contents in a separate, versioned package
directory and supplies their `ebin` registrations at runtime.

On Windows, `scripts/build-release.ps1 -Distribution` writes
`dist/contexla-windows.zip`. It compiles Website Health independently and puts
its `ebin` and `priv` under `packages/contexla_website_health` in the ZIP.
Download published binaries from
[GitHub Releases](https://github.com/vladik/contexla/releases). Release
maintainers attach the generated ZIP to the corresponding tagged release.
The `dist/` directory is local build output, so a source checkout contains
the build script and installation instructions.

Set `CONTEXLA_APPLICATION_PACKAGES` using the sample registration and an absolute
path to that directory. Omit the variable for an installation with no
Applications. For an existing distribution, update the registration to the
new package location before running its migration or starting the service.
The release defaults to on-demand BEAM code loading so the registry can load
the trusted packages at startup.

## Required runtime configuration

Supply secrets through the process environment or an external secret manager,
not a checked-in file:

```text
DATABASE_URL                            PostgreSQL URL
SECRET_KEY_BASE                         unique Phoenix signing secret
CONTEXLA_ARTIFACTS_ENDPOINT            S3-compatible endpoint URL
CONTEXLA_ARTIFACTS_BUCKET              S3 bucket name
CONTEXLA_ARTIFACTS_REGION              S3 region (default: us-east-1)
CONTEXLA_ARTIFACTS_ACCESS_KEY_ID       S3 access key
CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY   S3 secret key
PHX_HOST                               public host name
PORT                                   HTTP port, default 4100
POOL_SIZE                              database pool size, default 10
PHX_SERVER                             set to true only for the serving process
CONTEXLA_APPLICATION_PACKAGES          optional semicolon-separated ebin|Entry.Module
CONTEXLA_CONNECTOR_PACKAGES            optional semicolon-separated ebin|Entry.Module
CONTEXLA_TOOL_PACKAGES                 optional semicolon-separated ebin|Entry.Module
CONTEXLA_INTEGRATION_PACKAGES          optional semicolon-separated ebin|Entry.Module
```

For local development, start SeaweedFS with `docker compose --profile full up -d`; the
default dev credentials are in `cli/examples/seaweedfs.json`. For production, supply any
S3-compatible endpoint. Run `contexla.bat config` once to provision the bucket before
starting the platform; the platform itself does not create buckets at startup.

Generate `SECRET_KEY_BASE` during deployment. Do not reuse it across customer
installations. Package paths must be absolute and point to controlled,
checksum-verified package contents.

## First installation

Run the CLI configuration wizard from the extracted release directory. The wizard
validates infrastructure, provisions the storage bucket, runs platform and package
migrations, registers bundled packages, bootstraps the initial administrator, and
writes the platform configuration file:

```powershell
.\contexla.bat config
```

After the wizard completes, start the platform service:

```powershell
.\start.bat
```

For unattended environments, use automated mode with an env file containing
`CONTEXLA_CONFIG_MODE=new` and all required fields including `CONTEXLA_ADMIN_EMAIL`
and `CONTEXLA_ADMIN_PASSWORD`:

```powershell
.\contexla.bat config --config .env.contexla
```

The serving process never runs migrations implicitly.

## Upgrade

The upgrade command requires explicit backup and maintenance window acknowledgment,
verifies environment health, runs platform and registered package migrations under
an advisory lock, and verifies the schema before marking the environment complete:

```powershell
.\contexla.bat upgrade
```

For unattended environments, add `CONTEXLA_BACKUP_ACKNOWLEDGED=true` to the env file:

```powershell
.\contexla.bat upgrade --config .env.contexla
```

Manual upgrade order when bypassing the wizard:

1. Verify a recoverable PostgreSQL and S3 Artifact backup.
2. Stop traffic and stop the old release.
3. Retain the old release and exact trusted packages for rollback.
4. Install the new release and curated package versions without overwriting the old directory.
5. Apply the same runtime configuration and run `migrate_all/0`.
6. Run `diagnostics/0`, then start the serving process.
7. Verify health, authentication, Application definitions, and one bounded smoke action before restoring traffic.

Agent and MCP Operations check the stored Instance version against the
installed Application. Approval Requests also retain the version that was
reviewed. After an Application upgrade, a request for a different version
requires a new approval. Historical requests with no recorded version remain
visible and cannot execute. Legacy Instance management lookups retain their
existing version reconciliation behavior.

Database migrations may make binary rollback unsafe. Restore the coordinated pre-upgrade backup when the release notes do not explicitly support database downgrade.

## Breaking changes

### API token format (commit 5f9519a)

API tokens issued before the Identity token consolidation in commit `5f9519a`
are incompatible with the current implementation and must be regenerated. The
token hash algorithm and storage schema changed during consolidation. No
migration path is provided; Contexla was not in production at the time of this
change.

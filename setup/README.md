# Contexla Setup

Pre-flight infrastructure validation and initial configuration tool. Run before starting the platform for the first time, or when joining an existing cluster with a new node.

The platform itself does not provision infrastructure at startup. All provisioning happens here, once.

## What Setup covers

- PostgreSQL connectivity check
- S3-compatible storage connectivity check (PUT/GET/DELETE probe)
- S3 bucket provisioning (initial setup only)
- Security key generation (`SECRET_KEY_BASE`, `CONTEXLA_ENCRYPTION_KEY`)

## Usage

### Interactive wizard

```sh
cd setup
mix deps.get
mix run -e "Contexla.Setup.run_wizard()"
```

The wizard prompts for any values not already set in the environment. Environment variables take precedence.

### Non-interactive (automated deployment)

Set all required environment variables, then run:

```sh
mix run -e "Contexla.Setup.validate()"
mix run -e "Contexla.Setup.provision_storage()"
mix run -e "Contexla.Setup.Keys.print_new_installation_keys()"
```

### Generate security keys only

```sh
mix run -e "Contexla.Setup.Keys.print_new_installation_keys()"
```

## Required environment variables

```
DATABASE_URL                            PostgreSQL connection URL
CONTEXLA_ARTIFACTS_ENDPOINT            S3-compatible endpoint URL
CONTEXLA_ARTIFACTS_BUCKET              Bucket name
CONTEXLA_ARTIFACTS_REGION              Region (default: us-east-1)
CONTEXLA_ARTIFACTS_ACCESS_KEY_ID       Access key
CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY   Secret key
```

## Examples

See `examples/seaweedfs.json` for a minimal SeaweedFS S3 credentials configuration for local development. Start SeaweedFS with:

```sh
docker compose --profile storage up -d
```

## After Setup

1. Store the generated keys securely (they cannot be regenerated without recreating the installation).
2. Set all runtime environment variables on the target host.
3. Apply database migrations:
   ```sh
   bin/contexla eval "Contexla.Platform.Release.migrate_all()"
   ```
4. Bootstrap the initial administrator:
   ```sh
   CONTEXLA_ADMIN_EMAIL=admin@example.org \
   CONTEXLA_ADMIN_PASSWORD="<temporary>" \
   bin/contexla eval "Contexla.Platform.Release.bootstrap_admin()"
   ```
5. Start the platform.

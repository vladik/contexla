# Contexla CLI, Configuration and Upgrade Implementation Plan v1.4

## Overview

Native Elixir OTP CLI (`cli/`) delivered in the same release as the platform,
running on the same BEAM runtime. Replaces the standalone `setup/` project.
Provides two commands — `config` and `upgrade` — with an Owl-based guided
terminal experience for new and existing installations.

## Architecture

### Key decisions

- **Single release**: `cli/` is a path dependency of `platform/`; both compile into
  the same `contexla` Mix release. No separate binary.
- **No circular dependency**: `cli/` does not `import` or alias `Contexla.*` platform
  modules. DB and S3 operations use raw Postgrex and ExAws directly.
- **OTP Application mode**: `contexla_cli` is listed as `:load` in the release, so it
  is available on the BEAM but no supervisor starts during normal platform boot.
- **Entry point**: `bin/contexla eval "Contexla.Cli.main(System.argv())"` from root
  launcher scripts. `System.argv()` in an eval context receives args after `--`.
- **Owl confinement**: Owl is a dependency of `cli/` only; never added to `platform/`.

### Directory structure

```
cli/
  mix.exs
  .formatter.exs
  lib/
    cli.ex                   # Contexla.Cli — main/1 entry point
    cli/
      application.ex         # Contexla.Cli.Application (OTP app, no worker supervisor)
      command.ex             # OptionParser-based command dispatch
      output.ex              # Owl + plain-text fallback for non-TTY
      keys.ex                # Security key generation (ported from setup/)
      validate.ex            # Infrastructure connectivity checks (ported from setup/)
      port_check.ex          # TCP socket bind check
      installation.ex        # Installation ID, ownership marker, pair verification
      wizard.ex              # Interactive wizard (Phase 2 implementation)
  test/
    test_helper.exs
    cli_test.exs
    validate_test.exs
    keys_test.exs
    port_check_test.exs
    installation_test.exs
  examples/
    seaweedfs.json
```

### Command surface

```
contexla config [--config <env-file>]
contexla upgrade
contexla --help | help
contexla --version | version
```

**Mode selection** (Phase 2):
- `--config <file>` present → automated (no prompts, fails fast on missing vars)
- TTY attached, no `--config` → guided interactive wizard
- No TTY, no `--config` → env-var-only mode (platform reads env directly; CLI not invoked)

### Installation identity

- Installation ID: random URL-safe 16-byte token, non-secret
- Stored in: `platform_settings` table (key `"installation.id"`) + S3 object `_contexla/installation`
- Pair verification: both locations must carry the same ID before upgrade proceeds

---

## Phase 1 — Foundation (current phase)

### 1.0 Project scaffold

- [x] `cli/mix.exs` — `:contexla_cli`, Owl + Postgrex + ExAws + Hackney + Jason deps
- [x] `cli/.formatter.exs`
- [x] `cli/lib/cli/application.ex` — `use Application`, empty supervisor
- [x] `cli/lib/cli.ex` — `main/1` delegates to `Command.dispatch/1`
- [x] Add `{:contexla_cli, path: "../cli"}` to `platform/mix.exs` deps
- [x] Add `contexla_cli: :load` to `platform/mix.exs` release apps

### 1.1 Command dispatch

- [x] `cli/lib/cli/command.ex` — parse `config`, `upgrade`, `--help`/`help`/`-h`, `--version`/`version`
- [x] Unknown subcommand prints error and exits 1
- [x] `--help` prints banner, version, available commands, examples; exits 0
- [x] `--version` prints version string; exits 0
- [x] `config` and `upgrade` print Phase 2 placeholder; exits 0

### 1.2 Terminal output

- [x] `cli/lib/cli/output.ex` — Owl wrapper with TTY detection and plain-text fallback
- [x] Functions: `step/2`, `print/1`, `error/1`, `success/1`, `prompt/2`, `prompt_secret/1`

### 1.3 Ported modules (from `setup/`)

- [x] `cli/lib/cli/keys.ex` — `Contexla.Cli.Keys` (renamed from `Contexla.Setup.Keys`)
- [x] `cli/lib/cli/validate.ex` — `Contexla.Cli.Validate` (renamed from `Contexla.Setup.Validate`)
  - [x] `check_postgresql/1`, `check_s3/1`, `ensure_bucket/1`, `parse_database_url/1`
  - [x] `build_ex_aws_config/1` made public (`@doc false`)
  - [x] NEW: `check_database_state/1` → `:fresh | :existing_contexla | :existing_other | {:error, reason}`
  - [x] NEW: `check_bucket_state/1` → `:fresh | :claimed | :nonempty | {:error, reason}`
- [x] `cli/lib/cli/wizard.ex` — `Contexla.Cli.Wizard` (renamed, Phase 2 wires it in)

### 1.4 New modules

- [x] `cli/lib/cli/port_check.ex`
  - `check/1`, `check/2` — actual TCP socket bind, not HTTP probe
  - Returns `:ok | {:error, :in_use} | {:error, :invalid_port} | {:error, {:bind_failed, reason}}`
  - `default_port/0` → 4100
- [x] `cli/lib/cli/installation.ex`
  - `generate_id/0` — 16-byte URL-safe random ID
  - `marker_key/0` → `"_contexla/installation"`
  - `read_db_id/1`, `write_db_id/2` — `platform_settings` table via raw Postgrex
  - `read_s3_id/1`, `write_s3_marker/2` — S3 JSON object via ExAws
  - `verify_pair/1` — asserts DB ID == S3 ID

### 1.5 Release overlays

- [x] `platform/rel/overlays/contexla.bat` — root launcher; routes CLI and service commands
- [x] `platform/rel/overlays/start.bat` — `bin/contexla.bat start`
- [x] `platform/rel/overlays/stop.bat` — `bin/contexla.bat stop`

### 1.6 Tests

- [x] `cli/test/cli_test.exs` — command routing, help, version, unknown
- [x] `cli/test/validate_test.exs` — ported validate tests + new DB/bucket state checks
- [x] `cli/test/keys_test.exs` — key format and length
- [x] `cli/test/port_check_test.exs` — invalid port, free port, occupied port, default_port
- [x] `cli/test/installation_test.exs` — generate_id, marker_key (unit only; DB/S3 integration deferred)

### 1.7 Cleanup

- [x] `setup/` deleted (`git rm -r setup/`)
- [x] AGENTS.md references updated from `setup/` to `cli/`
- [x] `scripts/build-release.ps1` paths updated

---

## Phase 2 — Configuration command (deferred)

- Guided wizard (`Contexla.Cli.Wizard`) wired to `config` command
- `--config <file>` automated mode: parse env file, validate, write installation marker
- Port selection with socket-bind check
- Fresh vs. existing installation flow (new vs. join)
- `.env.contexla` generation with chmod 600

## Phase 3 — Upgrade command (deferred)

- `upgrade` command: backup, `Contexla.Release.migrate_all()` via `eval`, verify, rollback
- Pre-upgrade checks: pair verification, version matrix
- Windows ZIP distribution and `scripts/build-release.ps1` `-Distribution` flag

---

## Configuration contract (env vars)

Required for all modes:

| Variable | Description |
|---|---|
| `DATABASE_URL` | PostgreSQL connection URL |
| `CONTEXLA_ARTIFACTS_ENDPOINT` | S3-compatible endpoint |
| `CONTEXLA_ARTIFACTS_BUCKET` | Bucket name |
| `CONTEXLA_ARTIFACTS_ACCESS_KEY_ID` | Access key |
| `CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY` | Secret key |
| `SECRET_KEY_BASE` | 128-hex-char secret |
| `CONTEXLA_ENCRYPTION_KEY` | Base64-encoded 32-byte key |

Optional:

| Variable | Default |
|---|---|
| `PORT` | `4100` |
| `CONTEXLA_ARTIFACTS_REGION` | `us-east-1` |

# Secrets domain — Phase 3 security hardening

**Status:** Core implementation complete (`65be93e`, 2026-12-27). Five security
corrections identified by independent review are recorded in plan v5 Phase 5 as
mandatory pre-Phase-6 items (OAuth identity drift, session credential versioning,
migration sentinel error handling, connection-level access control, save-time
validation).

## Scope

Five security hardening groups closing the remaining gaps identified in the
Phase 3 security review of the Secrets consolidation. All groups are complete.

---

## Security constraints (non-negotiable)

- Secret values exist in memory only as necessary at trusted management,
  validation, and execution boundaries.
- The platform does not provide a generic "read secret" operation to an
  Application, Tool, Agent, or MCP client.
- An assigned but invalid or disabled Secret does not trigger fallback to
  anonymous execution — it is a hard error.
- Never autogenerate a replacement key for an existing encrypted database.
- No profile edit changes the lifecycle of a shared Secret behind the
  admin's back.
- Keep only references and descriptors in persisted Invocation input and job
  args.
- No secret store access from native or external Tool packages.

---

## Group 1 — Migration completeness

### Storage credential fields
- [x] Migration covers all three credential slots per Connection:
  `credentials`, `oauth_client`, `oauth_tokens`.
- [x] `credentials` column encrypted with `EncryptedMap`.
- [x] Migration uses a local schema inside the migration file to read the
  `credentials` column via `EncryptedMap` without touching the application
  schema.

### Virtual credentials field
- [x] `Connection` schema declares `field :credentials, :map, virtual: true`
  — not persisted or loaded in ordinary `Repo` loads.
- [x] Only execution paths that explicitly resolve credentials receive the
  decrypted value.

---

## Group 2 — Safe credential assignment

### Create-and-rebind semantics
- [x] Inline credential edit always unassigns the old Secret and creates a
  new private Secret — never replaces a shared Secret value in-place.
- [x] The UI never allows editing the value of a shared Secret through a
  Connection edit form.

### Fail-closed resolution
- [x] `Secrets.resolve_for_use/3` returns:
  - `{:ok, payload, usage}` — secret found and enabled.
  - `{:error, :not_found}` — no usage assigned; callers treat as anonymous
    (permitted).
  - `{:error, :disabled}` or `{:error, :expired}` — assigned but invalid;
    callers must return an error, never fall back to anonymous.
- [x] All execution paths that call `resolve_for_use/3` handle `:disabled`
  and `:expired` as fatal errors, not ignored conditions.
- [x] `HttpHelpers.auth_options/1` returns `{:ok, opts} | {:error, :malformed_auth_config}`.
  `auth_type` present but unrecognized, or required fields missing/blank, is a
  hard error. Only `nil`, empty map, and `auth_type: "none"` are the anonymous
  paths. `probe/2`, `test/2`, and all three `Package` dispatch functions
  (`read/2`, `write/2`, `fetch_page/3`) propagate the error via `with`.

### SecretPicker
- [x] The Connection edit LiveView uses a `<select>` populated by
  `Secrets.picker_options(@current_user_context)` for the
  `credentials_secret_id` field.
- [x] `picker_options/1` is defined on the `Secrets` facade; it returns
  `[{name, id}]` tuples and is visible only to admin users.
- [x] `current_user_context={@current_user_context}` is threaded to the
  connection form component.

---

## Group 3 — Connection execution authorization

### Actor/instance context threading
- [x] `ApplicationSDK.Runtime` `connection_read/3`, `connection_read_all/3`,
  and `connection_write/3` accept two additional optional parameters:
  `actor_id \\ nil` and `instance_id \\ nil` (5-arity with defaults).
- [x] `PlatformServices` callbacks updated to 5-arity to match.
- [x] `Platform.Applications.Services` verifies `actor_id` resolves to an
  existing `User` before executing connection operations.
- [x] Content Feeder `Fetcher.fetch/3` and workers thread `actor_id` and
  `instance_id` from job args.
- [x] Content Integrity Monitor executor passes `nil, nil` for `actor_id` and
  `instance_id` (no user context available in background checks).

### HTTP URL origin restriction
- [x] HTTP connector `resolve_url/2` rejects absolute URLs that do not share
  the same origin (scheme + host + port) as the configured endpoint, returning
  `{:error, :url_origin_mismatch}`.
- [x] `fetch_page/3` pagination cursor URLs (`{:cursor, next_url}`) are
  validated against the configured endpoint origin before use.
- [x] `same_origin?/2` uses direct pattern-match binding on `URI.parse/1`
  results (no `with` else branch; `URI.parse/1` always succeeds).

---

## Group 4 — OAuth correctness

### oauth_client Secret slot
- [x] `oauth_client` credential slot is defined alongside `credentials` and
  `oauth_tokens` in the Connection schema and Secrets usage assignment.
- [x] OAuth client credentials are stored and resolved through the same
  `Secrets.resolve_for_use/3` path, not in plain connection settings.

### Pre-call CAS (Compare-And-Swap)
- [x] Token refresh reads the `oauth_tokens` slot version before making the
  provider HTTP call.
- [x] After a successful token exchange, the refresh uses
  `Secrets.system_replace_for_use/5` with the pre-read `expected_version`.
- [x] If the version has changed concurrently (another process already
  refreshed), the CAS write fails without overwriting the newer token.

---

## Group 5 — Session consistency

### PubSub invalidation on Secret rotate/disable
- [x] `Secrets.replace_value/4` calls `invalidate_connection_sessions/1`
  after a successful value replacement.
- [x] `Secrets.disable/2` calls `invalidate_connection_sessions/1` after a
  successful disable.
- [x] `invalidate_connection_sessions/1` queries all `Usage` rows for the
  secret with `resource_kind == "connection"` and broadcasts
  `{:close_session, conn_id}` on the `"connection_sessions"` PubSub topic for
  each connection.

### Credential verification on reconnect
- [x] `Gateway.Session` verifies credentials before reconnecting after a
  health-check failure.
- [x] `verify_credentials/1` calls `Secrets.resolve_for_use/3`; `:not_found`
  is treated as anonymous (permitted); `:disabled`/`:expired` stop the session
  with `{:stop, {:credentials_revoked, reason}, data}`.
- [x] A connection with no assigned credentials (`id: nil`) skips
  verification.

---

## Changed contracts

| Module | Change |
|---|---|
| `ApplicationSDK.Runtime` | `connection_read/3→5`, `connection_read_all/3→5`, `connection_write/3→5` |
| `ApplicationSDK.PlatformServices` | Matching 5-arity callbacks |
| `Platform.Applications.Services` | `connection_*` functions accept `actor_id, instance_id`; verify actor |
| `Connectors.Http.Package` | `resolve_url/2` returns `{:ok, url} \| {:error, :url_origin_mismatch}` |
| `Platform.Secrets` | `replace_value/4` and `disable/2` call `invalidate_connection_sessions/1` |
| `Platform.Secrets` | `picker_options/1` added |
| `Connections.Gateway.Session` | Credential verification before reconnect |
| Content Feeder `Fetcher` | `fetch/1→3` with `actor_id, instance_id` |
| Content Feeder workers | Thread `actor_id, instance_id` to `Fetcher` and `Runtime` |

## Known limitations and deferred verification

- OAuth Group 4 implementation was reviewed for correctness against the design;
  full OAuth token rotation flow requires a live OAuth provider to verify
  end-to-end.
- Actor verification checks that the `actor_id` is a valid `User` row; it does
  not currently check whether the user is authorized to access the specific
  Connection. Full connection-level RBAC is a future hardening item.
- PubSub invalidation and session reconnect guard are unit-testable but were
  not covered by automated integration tests in this phase.

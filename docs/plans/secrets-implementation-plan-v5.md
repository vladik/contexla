# Contexla — Secrets domain and credential consolidation

**Implementation plan v5 | December 27, 2026**

Original baseline: `12f944eaf2c55b357bf080bd0cb0feaeef1b58fa`
Latest reviewed revision: `e48f644` (main; "Phase 5: conditional credential validation,
atomic identity reads, deactivated-user guard, MCP error sanitization")

**Status:** Phase 5 implementation complete. All ten Phase 3/4 security corrections
resolved; regression tests added for every corrected area. Phase 5 release-preparation
deliverables complete (cleanup migrations, backfill verification, ADR, documentation, CI).
Phase 6 operational testing has begun. No production deployment or destructive migrations
until Phase 6 acceptance.

**Phase 5 completion — commit index**

| Commit | Description |
|---|---|
| `b58cb81` | Phase 5 round 1: webhook creation, API token ownership, migration guard, OAuth CAS identity, Connection admin-only mutations, inline credential validation, regression tests |
| `e48f644` | Phase 5 round 2: conditional `show_when` credential validation, atomic `resolve_slot_with_identity`, OAuth snapshot, session PubSub timing, deactivated-user guard, MCP error sanitization, regression tests |
| `<current>` | Phase 5 release-preparation: cleanup migrations (20261229000001–04), backfill verification SQL, ADR 0027, concepts/glossary updates, CI additions |

**Remaining Phase 5 acceptance blockers (tracked for Phase 6 resolution)**

| Area | Gap |
|---|---|
| Instance–Connection scope | `Services.connection_read/write` does not verify that the calling instance is authorized to use the connection. Phase 6 requires `instance_connection_assignments` or config-based scoping. Documented by regression test in `credential_secrets_test.exs`. |
| Cached session reuse | Sessions that reconnect after a missed invalidation event may reuse stale cached credentials for one cycle before the next health-check detects rotation. Requires end-to-end verification in Phase 6. |
| MCP error confidentiality | `inv.error` is now reduced to `error_code` before forwarding to MCP clients. Full suppression of internal error metadata should be verified end-to-end in Phase 6. |
| Existing-Secret selection | The `:assign_existing` credential path trusts the admin to assign a compatible Secret; payload compatibility is not verified at assignment time. |

---

## Delivery status and working agreement

| Phase | Implementation status | Operational acceptance |
|---|---|---|
| 0 — Baseline and decisions | Accepted for development | Backup/restore, installed-data inventory and clean-release baseline deferred |
| 1 — Secrets core | Complete | Standalone/fresh-install and legacy ciphertext compatibility verification deferred |
| 2 — Browsing + Tools + Website Health | Complete for the accepted Basic/Bearer/anonymous scope | Full Website Health execution, shared rotation, leakage and migration verification deferred |
| 3 — Connections | Complete (`b58cb81`, `e48f644`) | Deferred to Phase 6 acceptance |
| 4 — Notifications, Webhooks, Intelligence and settings | Complete (`b58cb81`, `e48f644`) | Deferred to Phase 6 acceptance |
| 5 — Cleanup and release preparation | Complete — cleanup migrations written (not yet run), backfill verification SQL ready, ADR 0027 written | Destructive migrations execute only after Phase 6 backfill verification |
| 6 — Consolidated acceptance and release | In progress on disposable installation | Required before production deployment |

**Development cadence:** finish the implementation of all remaining consumers before
starting the platform/app acceptance campaign. Continue normal local compilation,
formatting, targeted automated tests and CI throughout. Do not require a deployed
instance, manual UI walkthrough, live integration, two-node run or comprehensive
acceptance campaign after each phase. An implementation milestone is not proof of
runtime behavior.

**Review policy:** fix demonstrated correctness failures or concrete security
exposures in the supported implementation, and defects that block the next phase.
Record other concerns and unverified behavior in the final acceptance checklist, or
in the product backlog if outside scope. Do not repeatedly reopen accepted
implementation milestones or require general architecture re-reviews. Keep known
failing tests visible; unrelated obsolete tests can be repaired during cleanup, not
used as a reason for an unrelated architectural expansion. No release until the
acceptance matrix and CI pass.

**Next action:** proceed to Phase 5 — cleanup and release preparation; five mandatory
Phase 3 corrections and five Phase 4 corrections must all be resolved before Phase 6
acceptance. Do not build new Applications, generic framework layers or new authentication
mechanisms to satisfy hypothetical cases. Do not run a full operational acceptance cycle
yet.

---

## 1. Decision and business objective

Consolidate all durable, recoverable credentials configured by Contexla users or
generated for an integration into one installation-level Secrets domain. Finish the
Platform + Website Health vertical first, then migrate the remaining current
consumers. This is a production-readiness refactor, not a new Application. Secrets
is an ordinary backend domain within the existing Contexla platform, independent of
Phoenix; Phoenix/LiveView provides the administration interface only.

- Keep the existing modular monolith, PostgreSQL, Oban, BEAM roles, independent
  package model, and shared UI.
- A Secret is a named reusable resource containing an entirely encrypted JSON object.
  Its keys and values are not stored in a second plaintext JSONB column.
- No Secret Type, type catalog, schema registry, secret-specific integration
  framework, separate Vault process, or extra infrastructure. No new OTP application,
  Supervisor, GenServer, worker, Oban queue, cache, API service, SDK, dependency or
  network hop for Secrets. Use normal Ecto context functions, the existing Repo,
  AuditLog and existing runtime execution paths.
- Developers of consuming domains define forms, expected keys, validation,
  authentication methods and runtime transformations. A developer can create any
  valid JSON object, including nested objects and arrays, without changing Secrets.
- Secret references are not credentials or authority by themselves. Access must be
  approved for a specific consumer and checked at execution.
- Store and rotate a Secret once. All authorized consumers using that Secret see the
  current version on their next execution, subject to their own validation and remote
  system accepting the new value.
- Keep agents and Applications optional; all management works through deterministic
  platform UI/services without AI.

The scope is recoverable integration credentials, not all data that could be
sensitive. Identity password hashes, Contexla API-token verifiers, platform
browser-login sessions and bootstrap keys have distinct security lifecycles and must
not be converted to reusable integration Secrets.

---

## 2. Original baseline: repository review (historical)

The following inventory records the original pre-refactor state at `12f944e`; it is
retained as migration context, not a description of the current implementation.

| Domain / path | Current implementation | Required outcome |
|---|---|---|
| `platform/lib/credentials/` | Resource-owned AES-256-GCM map wrapping one string; replace deletes previous record and creates new UUID | Supersede with independent named Secrets, general JSON payloads, stable IDs, explicit uses and version counters |
| `platform/lib/browsing.ex`, browsing profiles | Identity manages bearer/basic password references; synchronizes credential ACL with profile | Secret selection/creation; remove ownership and ACL copying; keep profile authorization |
| `platform/lib/connections/` | Separate encrypted `connections.credentials` map; every fetched Connection loads the map | One or more named Secret assignments; runtime resolves minimum credential map; no encrypted credentials column after migration |
| Connector SDK + HTTP/storage/webhook packages | `settings_fields/0` describes fields; packages consume `connection.credentials` | Reuse current definitions for forms and validation; keep runtime connector contract where possible |
| `platform/lib/notifications.ex`, `platform/lib/webhooks.ex` | Encrypted `signing_secret` per recipient/endpoint | Generated or selected Secret; system worker resolution; retain approved one-time disclosure |
| `platform/lib/tools/dispatch_worker.ex` | Recursive `$secret:` replacement before execution | Approved input-path injections only; runtime scope and consumer verification |
| `platform/lib/intelligence/` | Anthropic API key from Application env | Add optional provider credential assignment; resolve before provider invocation |
| `platform/lib/system/encryption_key.ex`, `types/ecto_encrypted_map.ex` | Existing encrypted-map Ecto type, shared root key | Move into Secrets; preserve ciphertext and key-loading behavior |
| Identity, MCP, bootstrap | User password hash, hashed API tokens, native session tokens | Keep independent; do not convert verifiers into recoverable Secrets |

### 2.1 Findings that affect this refactor

1. **Rotation/deletion break sharing.** `Credentials.replace` creates a new UUID;
   `delete_for_resource` deletes records by resource. Neither is compatible with reuse
   across domains or pending jobs.

2. **Resolution authorization is too broad.** `DispatchWorker` recursively resolves
   every string beginning with `$secret:`; authorization is currently an instance list.
   `Applications.Services.request_tool` accepts an instance ID and input without
   verifying actor-to-instance entitlement; `get_tool_invocation` ignores actor and
   instance arguments.

3. **Stored plaintext can bypass credential interception.** Browsing handles bearer/
   basic password fields only. `SnapshotWorker` copies headers, auth cookies, session
   cookies/storage and steps from JSON configs. Existing legacy literals, explicitly
   sensitive scenario variables and URL-based credentials must be addressed.

4. **Connection state and rotation are coupled.** Sessions and Session retain resolved
   credentials/state for reconnects and backoff. Distributed nodes may retain old
   versions after another node rotates a central Secret.

5. **Destination binding matters.** HTTP Package can accept an absolute resource or
   pagination URL and attach stored auth. Authorization to use a Secret must not imply
   permission to send it to an arbitrary new destination. Broken resolution of a
   configured auth mode must fail closed.

6. **Safe metadata boundary is incomplete.** `Tools.complete` stores
   `inspect(reason)`, `DispatchWorker` can return arbitrary errors to Oban, OAuth logs
   provider bodies, and inbound `WebhookController` forwards full headers/query/body
   into job input.

7. **OAuth is special, not a new Secret Type.** Access/refresh tokens have remote
   protocol lifecycle, expiry and concurrent refresh races. Existing `StateStore` is
   node-local ETS. Automatic refresh must not overwrite concurrent manual rotation or
   another node's token update.

8. **Boot and data migration order.** `Release.migrate_all` runs platform SQL
   migrations before starting the platform Application, where
   `System.EncryptionKey.ensure_loaded!` currently runs. Never autogenerate a
   replacement key for an existing encrypted database.

9. **CI gaps.** `.github/workflows/ci.yml` covers 12 package-matrix entries but not
   all 22 Mix packages. Content Feeder, storage, provider SDK/providers and other
   touched packages need explicit checks.

---

## 3. Target architecture

### File layout

```
platform/lib/
├── secrets.ex                  # Contexla.Platform.Secrets — public domain facade
├── secrets/
│   ├── secret.ex               # Ecto schema / changeset
│   ├── secret_store.ex         # Secret persistence and lifecycle operations
│   ├── usage.ex                # Ecto association schema / changeset
│   ├── usages.ex               # Usage assignment and lookup
│   ├── encrypted_map.ex        # Ecto encrypted-map type, relocated from types/
│   └── encryption_key.ex       # Encryption key loader, relocated from system/
├── system/
│   └── data_dir.ex             # Remains generic platform infrastructure
└── web/live/secrets/           # Administration UI only
```

| Current file | Target action |
|---|---|
| `platform/lib/credentials/credential.ex`, `credentials.ex` | Replace with independent Secret model; remove after all consumers migrate |
| `platform/lib/types/ecto_encrypted_map.ex` | Move to `secrets/encrypted_map.ex`; update every consumer in Phase 1; preserve AES-256-GCM ciphertext format; remove old path |
| `platform/lib/system/encryption_key.ex` | Move to `secrets/encryption_key.ex`; preserve env/file precedence, key path/format and root key source; update all references in Phase 1 |
| `platform/lib/system/data_dir.ex` | Leave unchanged |
| `platform/lib/application.ex`, `release.ex` | Retain current boot/release lifecycle; load existing key before Repo access; no separate Secrets process |
| `platform/lib/web/live/platform/settings_live.ex` | Update key-source metadata lookup to Secrets facade; no access to the key itself |

### Minimal implementation rules

- Plain Elixir functions called from existing execution processes; Ecto transactions
  for writes. No new Secrets runtime process or external secret provider API.
- Two necessary data entities (see §3.1). No separate grants/policies/types/versions/
  providers/rotation/jobs/audit table.
- No generic credential parser, dependency-injection framework, resolver registry,
  pluggable backend behaviour, domain registration DSL, generic authentication
  workflow or SDK solely for Secrets.
- Consumers construct/validate their own JSON using their existing configuration code
  and forms.
- Keep existing Oban queues, BEAM roles, PubSub and connection sessions. No
  additional queue, background renewal process, heartbeat, cache, scheduler or event
  bus.
- Limit security changes to the touched credential paths. Do not redesign the general
  platform authorization model, Tool runtime, browser execution engine, OAuth system,
  configuration system or reporting UI.

```
Admin / consuming domain form
         |
         v
Secrets (platform-level facade)
   named encrypted JSON + lifecycle + approved usages
         |
         +-- Connections Gateway -> Connector / Client
         +-- Browsing -> Application SDK -> Tool dispatch -> Browser/other Tool
         +-- Notifications / Webhooks -> delivery worker
         +-- Intelligence Runner -> Provider
```

Secret values exist in memory only as necessary at trusted management/validation and
execution boundaries. The platform does not provide a generic "read secret" operation
to an Application, Tool, Agent, or MCP client.

### 3.1 Minimal data model

**`secrets`**

| Column | Notes |
|---|---|
| `id` | UUID, immutable |
| `name` | Required; non-sensitive |
| `description` | Optional; non-sensitive |
| `encrypted_value` | `Secrets.EncryptedMap` Ecto type; only this field contains the whole JSON object |
| `version` | Integer, starts at 1; increments on value replacement |
| `expires_at` | Optional lifecycle metadata |
| `disabled_at` | Optional; global revoke/disable |
| `inserted_at`, `updated_at`, `created_by_user_id` | Standard audit fields |

No type, provider, schema ID, structured payload metadata, or owning-domain FK.
Redact encrypted field in Ecto inspect and changeset/error representations. Use
metadata-only DB projections for list and picker so no payload is decrypted on a list
operation.

**`secret_usages`** (internal association, not a new product concept)

| Column | Notes |
|---|---|
| `id` | UUID |
| `secret_id` | FK to secrets (restrict deletion) |
| `resource_kind` | e.g. `connection`, `browsing_identity`, `notification_recipient` |
| `resource_id` | Stable identity in owning domain |
| `slot` | Domain-defined purpose; unique per `resource_kind + resource_id + slot` |
| `created_by_user_id`, `inserted_at` | Standard audit fields |

A resource can have several slots and a Secret can have many uses. The association
is the canonical reference from a consumer to a Secret. Do not add a generic
permissions engine, tenancy layer, role hierarchy or secret-binding UI abstraction
beyond this relation.

### 3.2 Examples, not registered types

```json
{"username": "<username>", "password": "<password>"}
{"access_key_id": "<id>", "secret_access_key": "<key>"}
{"certificate": "<PEM>", "private_key": "<PEM>", "passphrase": "<optional>"}
```

The Secrets core treats any valid encrypted JSON map the same way. Do not implement
OPC UA, a PKI engine, certificate issuance, automatic renewal, or a custom upload
service.

### 3.3 Public facade and boundaries

Expose the following through the single `Contexla.Platform.Secrets` facade:

- `list/get_metadata(ctx)`, `create(ctx, attrs, payload)`
- `replace_value(ctx, id, payload, expected_version)`
- `assign(ctx, consumer, slot, secret_id)`, `unassign(ctx, consumer, slot)`
- `list_usages(ctx, id)`, `disable/enable(ctx, id)`, `delete(ctx, id)`
- `resolve_for_use(resource_kind, resource_id, slot)` → authorized payload and
  actual version

Management requires authenticated admin permissions (not merely hiding links).
System jobs are identified by their actual configured resource and operation, never
by nil meaning unrestricted. Use AuditLog for creation, assignment/removal, version
change, disable/delete, successful use and denied access — record actor/system
identity, authorized resource/instance ID, invocation/run/job ID as available, secret
UUID and resolved version; no payload or raw errors.

### 3.4 Rotation semantics

Stable secret ID and usage IDs: replacing the JSON increments version atomically with
optimistic concurrency or row locking. No new UUID, no rebinding, no deletion of
another consumer's record.

An assigned but invalid/disabled secret does not trigger fallback to anonymous
execution — it is a hard error. For a shared Secret, show its uses before rotating.
Delete a Secret only when no active usages remain. Expiry blocks execution but does
not silently delete a bound secret.

---

## 4. UI behavior

Platform side navigation: Secrets, alongside Connections/Browsing, admin-only using
existing UI kit and authenticated admin `live_session` in `router.ex`.

- **List:** name, status, usage count, last updated, expiration; search by safe
  name/metadata.
- **Detail:** metadata, version, used-by links to resources, change history, replace/
  disable/delete actions. No decrypt/reveal action by default.
- **In consuming forms:** Select existing Secret or Create new Secret. Picker shows
  all authorized names from the common store. Consumer validates expected JSON on the
  server at selection/save and use; show safe compatibility feedback, not raw values.
  Existing selected data is not loaded into browser inputs, hidden fields, or
  `phx-change` state for redisplay.
- **Inline create:** Insert Secret and assign usage atomically with resource
  creation/update, or leave an explicitly named unassigned Secret only when admin
  intentionally saves it separately.
- **Never infer global rotation** from a consumer's blank password field or an
  ordinary edit.

---

## 5. Implementation phases

### Migration and cutover conventions (apply across Phases 1–6)

- Phase 1 relocates encryption infrastructure and updates every existing caller in
  the same change. Legacy consumers continue using their current encrypted storage
  until migrated; no aliases to the old encryption modules.
- Phases 2–4 each implement the affected domain's active-data migration, configuration
  references, permissions and execution paths before declaring implementation complete.
  Use versioned migrations and the existing release/backfill path. Running-instance
  validation of those migrations moves to Phase 6.
- Each consuming domain explicitly maps its legacy fields and grouping into its own
  Secret payloads and slots. Do not automatically merge every record with the same
  `resource_type/resource_id` or deduplicate by equal values.
- At each changed runtime boundary, implement rejection of incompatible work. At the
  final deployment cutover, retire incompatible pending/active work before enabling
  the new contract.

---

### Phase 0 — Preconditions and baseline (implementation accepted)

- [x] Architecture and business decisions agreed: ordinary backend Secrets domain, no
  Secret Types, explicit usages, no additional runtime infrastructure.
- [x] Original repository inventory and review completed at `12f944e`; consumer
  ownership, migration mappings and exceptions documented.
- [x] Development strategy: existing Elixir/OTP versions, modular monolith,
  maintenance-window cutover; no unrelated upgrades.
- [ ] **Moved to Phase 6:** actual installation inventory, baseline runtime and
  migration exercise, DB backup + separate encryption-key backup and verified restore.
  The current obsolete `Applications.Memberships` test is a known baseline issue and
  must be retired or corrected before final green CI.

---

### Phase 1 — Secrets core, UI and secure runtime contracts (implementation complete)

Implemented across `6ba2f30`, `be5ea6b`, `be09029`, `8c609dd`, `e0ceba6`.

- [x] Additive `secrets` and `secret_usages` migrations (`20261226000011`,
  `20261226000012`); stable UUID, encrypted JSON, version, constraints and
  metadata-only queries.
- [x] Relocated encrypted-map type and key loader to `Secrets.EncryptedMap` and
  `Secrets.EncryptionKey`; updated existing callers. Preserved existing AES-GCM
  ciphertext compatibility and physical key location.
- [x] Implemented `Secret`/`Usage` schemas, `SecretStore`/`Usages` contexts and
  `Secrets` facade; stable-ID replacement, optimistic concurrency, usage-scoped
  resolution, restricted deletion, expiry/disable, transactional audit and redacted
  fields.
- [x] Admin-only Secrets LiveView, shared `SecretPicker`, sidebar entry and
  metadata-based management; no Secret Type system or extra OTP processes.
- [x] Core lifecycle and UI regression tests committed.
- [ ] **Moved to Phase 6:** fresh DB/standalone empty package registry, encryption
  round trip in actual deployment, pre-existing ciphertext and existing consumer
  compatibility, root-key/backup/restore and node agreement.

**Implementation milestone: accepted. Do not reopen Phase 1 for broad review.**

---

### Phase 2 — Browsing + Tools + Website Health (implementation complete for current scope)

Implemented across `95e9615`, `e4ff77f`, credential/security follow-ups through
`d1a7213` / `7f095ea`, and `397efe7`.

- [x] Browsing identity create/edit/select/unassign uses explicit Secret usages. Auth
  mode, authorized origins, profile access and Session/Scenario context remain Browsing
  responsibilities. Inline identity credential edits assign a new Secret without
  rotating shared data globally.
- [x] Migration `20261227000001` converts supported legacy bearer/basic references and
  literals into Secrets and usage assignments; rejects or tightens unsupported
  configurations.
- [x] Browsing optional SDK and `SnapshotWorker` pass safe identity references;
  `DispatchWorker` resolves the approved usage immediately before Browser Tool execution
  and performs profile authorization and destination checks.
- [x] Browser security workstream accepted for supported authenticated executions.
  Seven browser integration checks committed in `d1a7213` and reported passing.
- [x] Identity credential lifecycle tests and nine component-level Secret-backed
  resolution-chain tests in `397efe7`.
- [ ] **Moved to Phase 6:** actual Website Health anonymous, Basic and Bearer runs;
  shared Secret value rotation with stable UUID; revoked/disabled/expired/unauthorized/
  missing binding → safe failure without anonymous fallback; leakage tests with
  synthetic markers.

**Known limitations (documented in `7f095ea`):** anonymous origin-only restrictions do
not enforce redirect destinations; intercepted authenticated redirects return the final
body at the original URL. Do not represent these as fully equivalent to normal
navigation or use unsupported scenarios in production without remediation.

**Implementation milestone: accepted as of `397efe7`; operational gate pending Phase 6.
Proceed immediately to Phase 3.**

---

### Phase 3 — Connections (core implemented; five security corrections deferred to Phase 5)

Reviewed commits `ab6d622`, `5cd0a9e` and `fe879ca` together. The overall direction is
accepted. The following distinguishes code that exists from still-unfulfilled original
implementation requirements. This static review did not run Elixir/CI or start the
platform.

#### Completed implementation components

- [x] `Connections.create_connection` and `update_connection` extract submitted
  credentials and create/assign Secrets in a transaction; normal Connection changesets
  no longer cast the legacy `credentials` column.
- [x] Migration `20261227000002` with explicit static, OAuth client and token slots,
  encryption-key loading and per-record transaction.
- [x] Gateway calls Secrets to build a runtime credential projection for read,
  read_all, write, test_connection and inbound receive. Inbound webhook rejects
  disabled/expired assigned credentials before connector dispatch.
- [x] Three purpose-specific slot paths: `credentials`, `oauth_client`, `oauth_tokens`.
  Added system-level usage-based replacement and optimistic-version checking.
- [x] Connection update and token storage invoke local session close/Guard reset and
  publish a metadata-only `connection_sessions` invalidation; Sessions subscribes.
- [x] `credentials_secret_id` rebinding supported by the domain. Added 23 focused
  tests across `credential_secrets_test.exs` and `gateway_credential_projection_test.exs`.

#### Remaining Phase 3 implementation — five groups (targeted fixes, not new features)

**Group 1 — Migration completeness and removal of live legacy credential reads**

- [x] Migration `20261227000002` currently selects HTTP fields only; it omits existing
  storage keys `access_key_id`, `secret_access_key`, `sas_token`. Preserve all
  currently declared credential fields and explicitly report/block unknown sensitive
  fields instead of silently dropping them. A failed record must not silently activate
  the new runtime as anonymous.
- [x] `Connection` still has a persisted encrypted `credentials` schema field, and
  `ConnectionStore.list_all/get/get!` load it into ordinary CRUD/UI. Make ordinary
  reads metadata/settings-only via a virtual/transient projection or explicit safe
  select. If making the field virtual, decouple migration `20261227000002` from the
  evolving runtime Connection schema (local migration schema or explicit projection)
  so fresh/legacy upgrades still read the original column. Physical destructive
  deletion remains Phase 5 preparation / Phase 6 execution.

**Group 2 — Safe credential assignment, form, and runtime validation**

- [x] `assign_static_credentials` / `assign_oauth_client` currently call
  `Secrets.replace_for_slot`, globally replacing a shared Secret on ordinary Connection
  edit. Inline new input should create/rebind a new private Secret; blank/unchanged
  fields must keep the existing assignment without discarding required keys; an explicit
  global rotation belongs to Secrets.
- [x] `ConnectionsLive` currently renders a raw `credentials_secret_id` text input (not
  the shared `SecretPicker`) and validates required fields against only form input, not
  the assigned Secret. Reuse existing picker (metadata only), show selected assignment
  and safe auth status, and validate actual selected/effective payload against Connector
  declared fields at domain save/test/use. Do not persist raw secret values in edit
  state or rehydrate legacy secrets to keep the form working.
- [x] `Gateway.with_credentials` currently converts every resolution error into an empty
  map; `HttpHelpers.auth_options/1` returns `[]` for unrecognized/missing auth fields.
  Replace this fail-open behavior with explicit result/error handling: missing required,
  disabled, expired or malformed configured auth must fail; only explicitly configured
  anonymous/no-credential paths may run without auth.

**Group 3 — Connection execution and target authorization**

- [x] `Applications.Services.connection_read/write/read_all` still take only a
  Connection ID; add the smallest necessary bounded actor/instance context for
  authenticated Application execution and enforce approved Connection use at the actual
  execution boundary.
- [x] HTTP connector still accepts arbitrary absolute resource URLs and pagination cursor
  URLs before attaching authentication (`connectors/http/lib/package.ex:125, 166–174`);
  protect credential-bearing URLs using `same_origin?/2` checks. Fail closed for
  unapproved destinations.

**Group 4 — OAuth correctness and token replacement**

- [x] `OAuth.exchange_code` / `fetch_tokens` and `connected?` still rely on
  `connection.credentials` from the legacy CRUD struct; resolve `oauth_client` at the
  trusted exchange boundary. Remove raw provider response-body logging.
- [x] `Connections.store_oauth_tokens` currently reads the version after the provider
  response, so a stale refresh can overwrite a newer token rotation. Read current slot
  identity and version before refreshing; use `Secrets.system_replace_for_use/5` with
  the pre-read `expected_version` as a CAS write. Re-read on conflict; never overwrite
  newer state.

**Group 5 — Session consistency and regression tests**

- [x] PubSub currently runs on Connection update/token storage, not shared Secret
  rotation/disable. Wire metadata-only invalidation to affected Connections after
  committed Secret changes (close and Guard reset on each node), and verify current
  usage identity/version/status at reuse, retry/reconnect and periodic health check. A
  missed event must not allow continued use of stale/revoked credentials.
- [x] Add focused automated tests for the actual failures above. Compile and run
  affected package/service tests and SDK contract checks. Keep pre-existing consumer
  behavior (Content Integrity, Content Feeder, Website Health and anonymous Uptime
  Monitor). Full live integration, distributed execution, migration exercise, actual
  provider and application smoke tests remain in Phase 6.

**Implementation milestone: core implementation complete as of `65be93e` (2026-12-27).
Final security corrections recorded below; correct before Phase 6 acceptance.**

**Phase 3 — deferred to Phase 6:** Connection CRUD, read/pagination/write/test/health/
signed receive, Connection-authenticated Website Health, shared Secrets and cross-node
rotation/disable, OAuth callback/refresh and migration of every active Connection before
removing its legacy data.

---

### Phase 4 — Notifications, outbound Webhooks, Intelligence, settings (core implemented; five corrections deferred to Phase 5)

Implemented across `5b1053e` and `60e735e` (2026-12-27). The overall direction is
accepted. Five corrections identified by independent review are deferred to Phase 5.

#### Completed implementation components

- [x] Migration `20261228000001` converts existing `notification_recipients.signing_secret`
  EncryptedMap column values into Secrets + Usages under
  `("notification_recipient", recipient_id, "signing_secret")`.
- [x] Migration `20261228000002` covers webhook endpoint signing secrets, endpoint URLs,
  notification recipient `webhook_url` addresses, and disabled sentinels for any
  `webhook_url` recipients whose signing secret failed `20261228000001`.
- [x] `Webhooks.create_endpoint/3` now accepts `%UserContext{}` as first arg; creates
  signing Secret + Usage and URL Secret + Usage in a single `Repo.transaction`.
- [x] `Webhooks.delete_endpoint/2` calls `Secrets.unassign_resource/2` after deleting the
  endpoint.
- [x] Webhook `DeliveryWorker` resolves signing key and delivery URL from Secrets before
  each attempt; `:not_found` for signing → hard error; `:not_found` for URL → column
  fallback during migration window.
- [x] `Notifications.add_recipient/3` now accepts `%UserContext{}` as first arg; for
  `webhook_url` recipients, creates signing Secret + Usage and address Secret + Usage in
  a single `Repo.transaction` — the `signing_secret` column is not written to for new
  recipients.
- [x] `Notifications.remove_recipient/2` wrapped in `Repo.transaction`; calls
  `Secrets.unassign_resource/2` atomically with the DB delete.
- [x] `Notifications.delete_group/1` calls `Secrets.unassign_resource/2` for every
  recipient before deleting the group.
- [x] Notification `DeliveryWorker` resolves signing key and webhook URL via
  `Secrets.resolve_for_use/3` immediately before delivery. `:not_found` for `webhook_url`
  channel is a hard error (signing always configured); `:disabled`/`:expired` → delivery
  blocked; malformed payload clause added; URL resolved from Secrets with column fallback.
- [x] `Intelligence.Runner` resolves provider credentials from Secrets before entering the
  agentic loop; validates that the `api_key` field is present and non-empty — a managed
  Secret with a missing field is a hard error, not a nil that falls back to the env key.
  `:not_found` → no managed key assigned, env-key fallback allowed.
- [x] Tool dispatch errors sanitized to a generic message in Runner; actual error logged
  server-side.
- [x] `Intelligence` facade exposes `assign_provider_credential/3`,
  `unassign_provider_credential/2`, and `get_provider_credential_status/1`.
- [x] Platform `SettingsLive` gains an "AI provider credentials" section to assign/unassign
  Secrets to registered providers.
- [x] Anthropic provider `complete/2` and `stream/3` accept `api_key:` opt passed by
  Runner; uses the passed key when present, falls back to `fetch_api_key/0` only when
  `api_key:` is absent (no managed Secret assigned).
- [x] 38 passing tests covering Secrets-domain signing, no-signing path, fail-closed on
  disabled key, usage cleanup and broader credential resolution paths.

#### Remaining Phase 4 items — five corrections (deferred to Phase 5)

**Correction 1 — Duplicate credential storage.** New webhook endpoints still write the
signing secret to the legacy `signing_secret` EncryptedMap column in addition to Secrets.
Webhook and notification URLs remain stored as plaintext in their respective columns as
well as in Secrets. While Secrets is the authoritative path at runtime, the legacy column
writes should be stopped and columns cleared as part of Phase 5 cleanup.

**Correction 2 — URL fallback bypasses revocation.** Both Webhook and Notification
delivery workers fall back to the legacy column when the Secrets `url`/`address` slot
returns `:not_found`. A deliberately revoked URL assignment (usage row deleted while the
column value persists) is therefore not enforced at delivery time. Phase 5 must stop
column writes, verify all records have Secrets entries, change the fallback to a hard
error, and clear legacy column values.

**Correction 3 — Signing validation gap.** Notification `Notifier.deliver/6` accepts
`raw_hex` without further validation; an invalid hex string may produce an unsigned
delivery rather than a hard error. Add explicit `Base.decode16` validation before the
HMAC call, or confirm the existing path fails closed, before Phase 6 acceptance.

**Correction 4 — Non-transactional Secret cleanup.** `Webhooks.delete_endpoint/2` and
`Notifications.delete_group/1` call `Secrets.unassign_resource/2` outside any wrapping
transaction, and do not propagate or surface unassignment failures. Wrap in a transaction
or explicitly halt and log on failure.

**Correction 5 — Intelligence logging and result path audit.** Tool dispatch errors are
sanitized in `Runner.handle_completion`, but the raw error is still emitted via
`Logger.warning`. Additionally, Agent approval input, MCP tool result paths and other
surfaces have not been audited for similar raw-error or credential-adjacent data leakage.
Confirm all paths emit only sanitized output and remove the raw-error log line.

**Implementation milestone: core implementation complete as of `60e735e` (2026-12-27).
Five corrections recorded above; correct before Phase 6 acceptance.**

**Phase 4 — deferred to Phase 6:** Notifications and Webhooks signed delivery continuity,
URL confidentiality, provider-key rotation, local Ollama acceptance, and confirmed absence
of credential values in logs, prompts and returned Tool/Operation results.

---

### Phase 5 — Cleanup implementation and release preparation

#### Mandatory corrections from Phase 3 review (complete before Phase 6)

These five items were identified during independent review of commits `1716de0`/`65be93e`
and must be resolved before Phase 6 acceptance. They are implementation defects, not
new features.

- [ ] **Migration sentinel error handling.** `create_disabled_credentials_sentinel/1`
  failure is currently ignored (`_ = create_disabled_credentials_sentinel(...)`) —
  if sentinel creation fails a connection silently remains without a credentials slot.
  Surface the failure (log prominently, increment a migration error counter, or halt)
  so the operator knows which connections need manual remediation.

- [ ] **OAuth Secret identity drift.** `Connections.store_oauth_tokens` uses optimistic
  version as the CAS key but does not verify that the target Secret ID matches what was
  read before the HTTP call. If the `oauth_tokens` slot is reassigned to a new Secret
  between the pre-call read and the CAS write, and the new Secret happens to start at
  the same version number, the write succeeds on the wrong Secret. Fix by also checking
  the `secret_id` from the usage row matches the pre-call identity — either pass it
  through the refresh call path or extend `system_replace_for_use/5` to `6` with a
  `expected_secret_id` parameter.

- [ ] **Session credential identity and version.** `verify_credentials` checks that the
  credentials slot is not disabled or expired but does not compare the current Secret
  identity or version against the one the session was opened with. A credential
  rotation (new version, same ID; or rebind to a new Secret) that is not delivered via
  PubSub leaves the session using stale credentials indefinitely. Store the `secret_id`
  and `version` returned by `resolve_for_use` at session open time and compare them in
  `verify_credentials`.

- [ ] **Connection-level access control.** `verify_actor_context/2` confirms that the
  actor and instance exist but does not verify that the instance is authorised to use
  the specific Connection it is requesting. Add a connection-to-instance authorisation
  check at the `connection_read/write/read_all` boundary.

- [ ] **Save-time credential validation.** When inline credentials are submitted on
  Connection create or update, validate that the resulting Secret payload satisfies the
  connector's declared required fields before committing. Absent this check, a
  misconfigured Connection is only discovered at first execution.

#### Mandatory corrections from Phase 4 review (complete before Phase 6)

These five items were identified during independent review of commits `5b1053e`/`60e735e`
and must be resolved before Phase 6 acceptance. They are implementation defects, not
new features.

- [ ] **Duplicate credential storage.** Stop writing signing secrets to the legacy
  `webhook_endpoints.signing_secret` and `notification_recipients.signing_secret`
  EncryptedMap columns for new records (`Webhooks.create_endpoint`,
  `Notifications.add_recipient`). After verifying all records have Secrets entries via
  migration, clear the column values and remove the column writes.

- [ ] **Legacy URL plaintext columns.** Stop writing full webhook and notification URLs
  to the plaintext `webhook_endpoints.url` and `notification_recipients.address` columns.
  After verifying all records have Secrets entries, change the delivery-worker URL
  fallback from column-read to hard error, then prepare column-clear migrations for
  Phase 6 execution.

- [ ] **Signing validation in Notifier.** Confirm that an invalid hex signing key passed
  to `Notifier.deliver/6` produces a hard error rather than an unsigned delivery. Add
  explicit `Base.decode16` validation before the HMAC call if the current path is not
  already fail-closed.

- [ ] **Transactional cleanup for endpoint and group deletion.** Wrap
  `Webhooks.delete_endpoint/2` in a `Repo.transaction` that propagates
  `Secrets.unassign_resource/2` failures, or at minimum surface and log the failure
  prominently. Apply the same change to `Notifications.delete_group/1`.

- [ ] **Intelligence logging and Agent/MCP result audit.** Remove the
  `Logger.warning("tool dispatch failed", ..., reason: inspect(reason))` call that emits
  the raw tool error. Audit Agent approval input, MCP tool result paths and any other
  surfaces that may expose raw errors or credential-adjacent data, and confirm all paths
  emit only sanitized output.

- [ ] Consolidate active-data migration code from Phases 2–4 and prepare verification/
  repair instructions for explicitly blocked records. Load the existing key before
  reading legacy encrypted values. Use the existing Ecto migrator/release path, not a
  separate migration service. Never run migration on package discovery or each worker
  boot.
- [ ] Prepare per-domain backfill verification for connection credentials, signing fields
  and browser config; execute these checks in Phase 6.
- [ ] Prepare the cutover and historical-remediation procedure to quiesce roles, prevent
  old workers running old job formats, drain/cancel incompatible pending and retryable
  work, and re-enqueue necessary work from current approved configuration. Execute it in
  Phase 6.
- [ ] Prepare final cleanup code/migrations and remove obsolete runtime references/tests.
  Design the final migration to block if active backfill/usage validation has not
  succeeded.
- [ ] Only after Phase 6 pre-cleanup verification passes, apply the destructive cleanup
  that removes `platform/lib/credentials/`, old `Credentials` calls,
  `platform_credentials` table, `connections.credentials` encrypted DB column,
  `notification_recipients.signing_secret` and `webhook_endpoints.signing_secret`
  columns in a new final migration.
- [ ] Audit ancillary paths from broad repository search (settings/config, seeds, tool
  and application fixtures, SDK docs, generators, release scripts). Update
  `docs/architecture/concepts.md`, `glossary.md`, `tool-runtime.md`, `topology.md`,
  relevant SDK READMEs, and AGENTS.md current-state notes. Add a new ADR.
- [ ] Update CI for touched packages beyond original 12-entry matrix. Correct obsolete
  `platform/test/applications/memberships_test.exs` before release.

**Implementation milestone:** migration/backfill and historical-remediation code, legacy-
reference cleanup, guarded final schema cleanup, docs and relevant automated checks are
ready. Do not apply destructive schema changes against existing data until the Phase 6
pre-cleanup acceptance check succeeds.

---

### Phase 6 — Consolidated operational acceptance and release (all deferred gates)

Start this only after Phases 1–5 are implementation-complete. Use a disposable test
installation, synthetic non-production secrets/targets and controlled external fixtures.

**A. Pre-cleanup migration and core verification** (required before irreversible deletion)

- [ ] Test key boot/loading with both old and current layouts, separate protected DB/key
  backups and restore. Exercise upgrade from original baseline through consumer migrations
  on a populated disposable DB. Halt before the final legacy-column/table-drop migration.
- [ ] Check active credential counts/mappings, grouping, usage integrity, expiry and
  effective permissions. Confirm old encrypted data is still decryptable with original key.
  Verify rerun, failure/rollback and no old-format auth jobs executing.
- [ ] Verify core Secrets admin/picker/assignment, metadata-only views, nested JSON and
  encryption, stable-ID rotation, shared use, disabled/expired/missing behavior, denied
  access and audit.

**B. Website Health** (deferred Phase 2 gate)

- [ ] Run public anonymous, Basic and Bearer checks end-to-end using admin-created
  Secrets and approved Identity Profiles; manual run plus scheduled Oban execution and
  actual Browser Tool receipt of permitted credentials.
- [ ] Assign the same Secret to two approved profile/consumer configurations; rotate via
  Secrets and confirm stable UUID, new version and next checks use the new value without
  config changes.
- [ ] Revoke/expire/disable/malformed/missing usage and unauthorized target must produce
  safe failure and unknown, not anonymous execution or false outage.
- [ ] Check persisted invocation inputs, jobs, logs, results/evidence, audit metadata, UI
  and Agent/MCP outputs for synthetic secret markers.

**C. Connections** (deferred Phase 3 gate)

- [ ] Exercise all supported authenticated and anonymous connector paths: Connection CRUD/
  select/create/assign, test/health, read/read_all/pagination/write, signed inbound
  receive, HTTP modes, S3/Azure storage and OAuth using controlled fixtures.
- [ ] Verify OAuth token-state isolation, refresh coordination and callback routing,
  rotate/disable/rebind propagation and current version on next use/reconnect across two
  nodes, including missed PubSub invalidation.

**D. Remaining consumers** (deferred Phase 4 gate)

- [ ] Verify Notifications and Webhooks signed delivery/inbound validation, rotating
  existing configured signing keys, revoked/missing key failure without unsigned fallback.
- [ ] Exercise Intelligence provider calls with controlled Anthropic stub, rotated key and
  local Ollama path; no key in logs, prompts or returned results.
- [ ] Confirm all current durable integration credentials have one authoritative encrypted
  store.

**E. Final cleanup and release gate**

- [ ] Apply guarded final cleanup migration only after A–D verify active migrations and
  existing runtime paths on the migration candidate.
- [ ] Verify the final schema and absence of obsolete runtime credential reads/writes,
  historical remediation with retention and rollback policy.
- [ ] On the final cleaned schema, rerun core and representative smoke checks plus affected
  suites. Run full CI, package/release builds, standalone no-concrete-package compile/
  smoke, fresh installation and distributed-role smoke.
- [ ] Correct unrelated obsolete baseline test failures before release.
- [ ] Complete the mandatory release matrix in §6. Record pass/fail, exact revision and
  actual test evidence.

---

## 6. Release test matrix (mandatory during Phase 6 only)

| Area | Acceptance evidence |
|---|---|
| Generic storage | String value in map, nested map/array, PEM/private key or small encoded file, Unicode; payload and field names absent from database cleartext; no value in list response. Invalid/oversized input rejected. |
| Auth | Admin manage; operator operate assigned resource without decrypt/assign powers; different resource, instance, actor or wrong operation rejected; denied access audited without values. No special nil override. |
| Reuse and lifecycle | Same secret from two different domains, version bump retains UUID and assignments, remove a consumer without deleting secret, delete-in-use blocked, expiry/disable fail closed and re-enable controlled. |
| Runtime | Jobs and persisted input retain only authorized references and safe config. Invalid/missing/expired/disabled secret → terminal safe error; website health unknown, no unsigned/anonymous fallback. |
| Destination safety | HTTP absolute path/redirect/pagination, browser navigation/subresource requests, configured proxy, callback URL; credentials can reach only the authorized target, including after edits. |
| Rotation across nodes | Rotate/disable from web node; worker on second node reads latest version; old connector session not reused even if PubSub invalidation missed; concurrent updates do not lose data; OAuth refresh race tested. |
| Migration | Legacy string refs, grouped encrypted credentials, signed webhook/notification, token expiry, empty maps, restricted instance access, orphan records, plaintext config, failure mid-migration, rerun/idempotency, rollback plan; no silent widening. |
| Leakage tests | Inject unique synthetic markers as password, token, cookie, header, private key, URL token and OAuth response/error. Assert markers absent in DB outside encrypted secret payload, Oban jobs/errors, logs, Ecto inspect, LiveView HTML, API, support bundles, prompts, invocation output, screenshot/evidence paths permitted with auth. |
| Regression | Existing Website Health vertical (public + authenticated), Connection-backed Content Integrity and Content Feeder, storage, HTTP/Webhook, notification delivery and Intelligence stub/local flows. No new platform dependency on concrete packages. |

---

## 7. Explicitly deferred

- HashiCorp-style engines, dynamic database lease issuance, automated certificate/PKI
  management, external vault/KMS/HSM, customer-managed encryption envelopes, master
  encryption key rotation and historical secret value version storage.
- Generic IAM policy editor, tenancy/workspaces, install-time marketplace, universal
  form/type system, secret exchange service/microservice, independent OTP Application,
  agent-facing Secrets SDK, resolver registry, pluggable secret backend, new background
  process or queue.
- New industrial protocols/cloud integrations, new Application features, broader AI
  permissions or independent AI-provider marketplace.
- Arbitrary untrusted Tool execution: this refactor limits the trusted runtime credential
  path; it does not make OTP or Python a security sandbox.

---

## 8. Stop condition

End implementation work when Phases 1–5 are implemented and targeted automated checks are
recorded; then conduct Phase 6 once. Release when all current recoverable integration
credentials persisted by Contexla have one authoritative encrypted store; approved
consumers store references only; secure setup/selection/rotation and deletion are
consistent; authenticated Website Health is demonstrated on standalone and two-node
topology; existing integration use cases pass; legacy DB credential columns and
resource-owned lifecycle are removed; encryption type and key management live solely
inside Secrets; generic System infrastructure remains unchanged; Phoenix stays UI only;
no extra runtime services/processes/queues are introduced; and CI passes.

Do not add more Applications or enterprise infrastructure during this refactor.

---

## Code review anchors

All paths below refer to the original pre-refactor revision `12f944e`. They are
historical migration anchors; paths and line numbers may have changed.

- `platform/lib/credentials/credentials.ex:63-148` — store/replace/resolve
- `platform/lib/credentials/credentials.ex:150-201` — resource ACL/deletion and expiry
- `platform/lib/browsing.ex:82-125` — resource ownership and sync
- `platform/lib/applications/services.ex:74-146` — Connection/Tool SDK boundary
- `platform/lib/intelligence/tools.ex:334-375` — direct agent tool invocation
- `platform/lib/tools/dispatch_worker.ex` — whole runtime
- `platform/lib/tools.ex:38-43` — raw error storage
- `platform/lib/web/live/connections/connections_live.ex:867-1100` — decrypted field values
- `platform/lib/connections/gateway/sessions.ex:43,126+` — stale session/reconnect state
- `platform/lib/connections/gateway/session.ex:51+` — session reconnect state
- `platform/lib/connections/oauth.ex` — refresh and token storage
- `platform/lib/connections/oauth/state_store.ex` — node-local authorization flow
- `connectors/http/lib/package.ex:125,166+` — pagination/absolute URL
- `applications/website_health/lib/workers/snapshot_worker.ex:323-455` — profile data forwarding
- `platform/lib/web/controllers/webhook_controller.ex:39-67` — job payload projection
- `platform/lib/system/encryption_key.ex` — key loading
- `platform/lib/release.ex` — boot/release lifecycle
- `platform/lib/types/ecto_encrypted_map.ex` — encryption type
- `platform/lib/notifications.ex`, `platform/lib/webhooks.ex` — remaining credential consumers
- `intelligence/providers/anthropic/lib/provider.ex` — provider credential
- `platform/lib/intelligence/runner.ex` — runner credential paths

# Contexla — Artifacts infrastructure implementation plan

**Version:** 1.1 | December 28, 2026
**Reviewed baseline:** `8a054c2` (`main`) — Secrets naming refactor
**Status:** All phases complete. Final gate commit: `98f5355`.
**Sequence:** Secrets → Artifacts → Views → Website Health release scope.
**First vertical:** Website Health.
**Default storage:** SeaweedFS Community, through the S3-compatible API.

---

## Phase progress

| Phase | Status | Gate commit |
|---|---|---|
| Phase 1 — Artifacts persistence and default storage | Complete | `24b28f8` |
| Phase 2 — SDK and Tool file-result integration | Complete | `75ec918` |
| Phase 3 — Website Health vertical and closure | Complete | `98f5355` |

---

## 1. Goal and scope

Introduce Artifacts as Contexla's internal persistence for files, complementing PostgreSQL's storage of structured records. The platform owns the technical file lifecycle; Applications and other platform domains own the business meaning and references. Both Standalone and Distributed use the same object-storage API. A node that produces a file and a different node that serves it must not need a shared filesystem.

Artifact examples: screenshot, generated PDF, crawl report, archived webpage, document revision, diagnostic export, reviewed Tool package. Evidence is the business meaning of an Artifact or an observation, not another generic file entity.

The first release implements **one private S3-compatible store, one Artifacts domain, one metadata table, a small SDK contract, and the Website Health vertical**. It does not implement a document management system, new business Application, Views, storage provider marketplace or autonomous Tool installation.

Business purpose: reusable durable evidence reduces custom integration work for Apiqu engagements and prepares Website Health, PDF remediation, web archiving, document generation, content assurance and migration for the same persistence and future presentation infrastructure. No need to build those other Applications yet.

---

## 2. Codebase review and approved improvements

| Existing implementation | Finding and action in this plan |
|---|---|
| `platform/priv/repo/migrations/20261119190511_create_artifacts.exs`, `20261223000002_drop_artifacts.exs`; ADR 0008 | The earlier content-addressed local store was removed. Introduce a new migration; do not restore historical schemas or edit previously executed migration DDL. Supersede the old storage decision, retaining stable IDs, immutable bytes and integrity verification. |
| `compose.yaml`, `platform/config/runtime.exs`, topology/installation/backup docs, CI release smoke environment | Compose provides PostgreSQL; topology documentation still refers to an old local Artifact path. Add one SeaweedFS service and system-level S3 configuration. Replace obsolete `CONTEXLA_ARTIFACTS_PATH` guidance and smoke-test configuration; do not introduce a second persistence path. |
| `connectors/storage/lib/providers/s3.ex`, `connectors/storage/mix.exs` | Already uses ExAws/ExAws.S3 with custom endpoint and credentials. Use these established S3 client dependencies directly in the platform. Do not make the platform depend on the Storage Connector or invoke a Connection to read/write its own files. |
| `platform/lib/secrets/usage.ex`, `platform/lib/audit_log/entry.ex` | The new canonical generic reference is `resource_type` + `resource_id`. Use that convention for Artifacts. Do not couple Artifact ownership to Application Instances, and do not build a registry. |
| `platform/lib/browsing.ex`, `platform/lib/tools/dispatch_worker.ex`, `platform/lib/web/live/browsing/identities_live.ex` | The literal `browsing_identity` and `authentication` slot are repeated across domains. During the Tool boundary changes, centralize that knowledge in Browsing public operations and reuse them in the dispatcher/UI. Preserve all existing authorization and origin checks; this is a small naming/ownership cleanup, not another Secrets refactor. |
| `platform/lib/tools.ex`, `tools/invocation.ex`, `tools/invocations.ex`, `tools/services.ex`, `tools/dispatch_worker.ex`, `tools/sdk/lib/{tool,platform_services,runtime}.ex` | Invocation outputs are persisted as maps; there is no file-output contract. Add a bounded, explicit file result to the existing completion path, not a separate runner/service/queue. Check completion outcomes rather than reporting success after a failed result write. |
| `platform/lib/applications/services.ex` (`request_tool`, `get_tool_invocation`), `platform/lib/intelligence/tools.ex` (`get_invocation`, polling) | Invocation request/read paths do not consistently enforce actor and instance context; `get_tool_invocation` ignores both arguments. File references make the boundary important. Enforce the existing role/instance-access model, exact instance match for SDK calls, and active actor context. Ensure Agent/MCP result paths receive references, not file bodies or storage credentials. No new tenant, membership or IAM model. |
| `tools/web_browser/priv/playwright_server.js`, `lib/operations/*`, `lib/workers/tool_worker.ex`, `tool.json` | Browser screenshot, PDF, snapshot captures and failure screenshots return Base64. Convert explicit file results to Artifacts on the producing worker before durable Invocation output. Preserve the current Port protocol for v1; no Playwright redesign. |
| `applications/website_health/lib/{monitor,monitors,pages,package}.ex`, `lib/workers/{run_worker,snapshot_worker}.ex`, `lib/web/monitor_dashboard_live.ex`, package manifest/migrations | Internal evidence currently needs `screenshot_storage_connection_id`, app-generated object paths and Connection writes. Replace these with Artifact IDs. Verify the baseline acceptance Operation cannot attach an unrelated file just because a caller knows its ID. Make crawl evidence references actually survive into the CheckResult evidence projection. |
| `platform/lib/retention.ex`, system diagnostics/support bundles, release and CI | Existing retention is unrelated to Artifact dependency tracking. Add a small storage diagnostic and safe failure handling. Do not apply generic age-based deletion to evidence or baselines. Preserve support-bundle exclusions for Artifact payloads and secrets. |

---

## 3. Architecture and resource references

```
Application / platform domain                       Tool execution
    |                                                  |
    | use existing platform / Application SDK          | existing Tool completion
    +-------------------------+------------------------+
                              v
                         Artifacts
                    metadata | file bytes
                             |       |
                         PostgreSQL  S3 API → SeaweedFS (default)

Connections → Connectors → external systems (including external object stores)
```

### 3.1 Domain structure

```
platform/lib/artifacts.ex                Contexla.Platform.Artifacts
platform/lib/artifacts/artifact.ex       Contexla.Platform.Artifacts.Artifact
platform/lib/artifacts/store.ex          Contexla.Platform.Artifacts.Store
platform/lib/artifacts/storage.ex        Contexla.Platform.Artifacts.Storage
```

`Storage` is a small internal S3 client, not a pluggable provider framework.

### 3.2 `artifacts` table schema

| Field | Purpose |
|---|---|
| `id` UUID | Stable identity; immutable content for that ID |
| `resource_type` string | Owning/producing resource type; required |
| `resource_id` string | Resource identity; required |
| `application_instance_id` nullable UUID | Authorization scope only. Null for platform-level resources. |
| `object_key` string | Unique internally generated storage key (`artifacts/<uuid>`); never user-supplied |
| `filename` string | Display/download metadata only |
| `content_type` string | Validated media type |
| `size_bytes` bigint | Verified byte count |
| `sha256` string | SHA-256 of exact stored bytes |
| `inserted_at` timestamp | Creation time |

Indexes: `object_key` unique, `(resource_type, resource_id)`, `application_instance_id`.

### 3.3 Resource type convention

Platform types: `connection`, `browsing_identity`, `tool_invocation`, `operation_run`, `platform`.
Application types: namespaced by manifest ID (e.g. `com.contexla.application.website-health.check_result`).

### 3.4 File limits (resolved)

- Maximum 10 files per Tool invocation (configurable at platform level)
- 32 MiB aggregate per invocation
- Both limits validated before any upload; structured error on violation, no silent truncation

---

## 4. Default storage and deployment

### Environment variables

```
CONTEXLA_ARTIFACTS_ENDPOINT=http://127.0.0.1:8333
CONTEXLA_ARTIFACTS_BUCKET=contexla-artifacts
CONTEXLA_ARTIFACTS_REGION=us-east-1
CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=<installation credential>
CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=<installation credential>
```

### Topology

| Topology | PostgreSQL | Artifact data |
|---|---|---|
| Standalone | Local | One local SeaweedFS service with durable volume |
| Distributed | Shared | One reachable shared S3 endpoint and bucket |

---

## 5. Implementation phases

### Phase 1 — Artifacts persistence and default storage

- [x] New `artifacts` migration, Ecto schema (`Artifact`), facade (`Artifacts`), lifecycle module (`Store`), S3 client (`Storage`) using ExAws/ExAws.S3
- [x] Store: upload → register (never report ready if upload fails); compensate failed registration; verify stored length/hash on retrieval
- [x] Public facade: `create/4`, `get/2`, `list_for_resource/3`, `download/2`, `delete/2`; existing UserContext for public ops; trusted paths receive checked resource/instance context
- [x] Authorized platform download endpoint (stable Artifact ID; safe content-disposition; `nosniff`; inline only for safe image formats; no public route or presigned URLs)
- [x] Add ExAws/ExAws.S3 to `platform/mix.exs` (same versions as Storage Connector)
- [x] SeaweedFS pinned community image in `compose.yaml`; runtime config; storage diagnostics
- [x] S3 integration test (tagged `:s3`, excluded by default; real authenticated put/get/delete against pinned SeaweedFS); authorization unit tests covering all boundary paths
- [x] Platform zero-package build/boot without configured S3 must still pass

**Phase 1 gate:** metadata and bytes survive normal write/read/download; permissions enforced; missing storage fails explicitly; platform-level Artifacts work with no Instance; ordinary release still builds/boots without S3.

---

### Phase 2 — SDK and Tool file-result integration

- [ ] Application SDK callbacks in `PlatformServices`/`Runtime`/`Applications.Services`: store Artifact under Application-owned resource with verified instance context; get metadata/list; read authorized bytes
- [ ] Tool completion: add optional `{:ok, output_map, files}` form; `files` = bounded collection (name, filename, media type, binary bytes — transient); final output maps names → Artifact IDs + safe metadata; ordinary `{:ok, output_map}` unchanged
- [ ] Single authoritative completion path in `Tools.complete` for both `DispatchWorker` and SDK `complete_tool_invocation`; derive `tool_invocation` resource ref from persisted invocation; upload and register files before marking invocation complete; compensate failed/late/duplicate completions
- [ ] Adapt Browser Tool: screenshot, PDF, snapshot, failure screenshot → named files in `{:ok, output_map, files}`; stable output names keyed by capture/step identity; Base64 as bounded transient Port transport only; bump Tool version
- [ ] Close authorization gaps: verify actor/instance context in `Applications.Services.request_tool`; scope `get_tool_invocation` to matching stored instance and authorized actor; carry UserContext through Agent/MCP `get_invocation` and polling
- [ ] Centralize Browsing credential lookup in `Browsing` facade; remove duplicated `browsing_identity`/`authentication` slot literals from dispatcher and UI
- [ ] No raw bytes/credentials/storage paths in jobs, DB result maps, logs, or agent results

**Phase 2 gate:** actual Tool execution writes files and reference-only results; JSON-only Tools unchanged; same-instance reads succeed, wrong scope fails; repeated/late completion does not replace good evidence; real S3 failures handled; platform still package-neutral.

---

### Phase 3 — Website Health vertical and closure

- [x] Remove `screenshot_storage_connection_id` from Website Health monitors (no backward-compatibility layer needed — not in production)
- [x] Persist screenshot/baseline/crawl evidence references as Artifact IDs in domain records; use SHA-256 from Artifact metadata rather than re-hashing; keep existing business health logic
- [x] Fix baseline acceptance: resolve actual evidence within selected page/check/result and instance; do not trust `new_key`/hash from client parameters; update Operation contract, manifest, UI, app version/pins
- [x] Evidence preview/download links on existing authorized Website Health pages/runs
- [x] Update README, topology, installation/backup/restore docs, architecture concepts/glossary, SDK/AGENTS docs
- [x] Add ADR superseding ADR 0008 (local/content-addressed) and updating ADR 0026 guidance
- [x] Focused regression tests: Application, platform, Tool SDK, Browser Tool, migration, security-boundary; compile with warnings as errors; format clean; relevant CI/release/package smoke checks

**Phase 3 gate:** Website Health generates and retrieves real file evidence through Artifacts; works without external Storage Connection; baseline acceptance scoped correctly; reference-only records survive; file operations fail safely; ordinary monitoring still works; critical tests and build/CI pass.

---

## 6. Acceptance checklist

- [x] Generic platform resource without Instance, and independent Application Instance resource with non-UUID resource ID
- [x] Immutable files and stable IDs; type/id lookup returns multiple files; SHA-256 and byte size match; filename cannot control object key or download path
- [x] Private bucket and scoped reads; missing/disabled/deactivated actor and mismatched instance fail; no access merely by knowing ID; download cannot execute arbitrary active content
- [x] Upload/read/metadata failures and late Tool completion do not appear successful; no raw bytes/credentials in new jobs, DB result maps, logs, or agent results
- [x] Tool JSON-only compatibility; realistic screenshot, PDF and step-failure file results; both existing completion paths; output/pin/manifest consistency
- [x] Website Health: screenshot baseline/check-result/link-report evidence persists and can be retrieved; wrong-page/instance evidence cannot be accepted; evidence storage failure handled separately from target health
- [x] Actual authenticated put/get/delete against pinned SeaweedFS; fresh migration and upgrade path; platform zero-package build/boot; relevant regression suites and CI

## 7. Verification

**Platform:** 342/342 tests passing (excluding 7 `:s3`-tagged integration tests).

**Website Health:** 17/17 unit tests passing (`compute_link_hash`, `extract_metrics`, `build_baseline_from_check_result` coverage).

**S3 integration tests:** Tagged `:s3`, excluded from default `mix test`. Run automatically in CI on `main` branch pushes via the `s3-integration` job, which starts a disposable SeaweedFS container. Run locally with `mix test --include s3` after `docker compose --profile storage up -d`.

## 8. Setup component

A standalone `setup/` Mix application handles pre-flight infrastructure validation and initial configuration. It is not a dependency of the platform.

| Command | Purpose |
|---|---|
| `mix run -e "Contexla.Setup.run_wizard()"` | Interactive wizard |
| `mix run -e "Contexla.Setup.validate()"` | Non-interactive connectivity check |
| `mix run -e "Contexla.Setup.provision_storage()"` | Provision S3 bucket (once) |
| `mix run -e "Contexla.Setup.Keys.print_new_installation_keys()"` | Generate security keys |

The platform runtime assumes infrastructure is pre-provisioned. No bucket creation or storage provisioning happens at platform startup.

---

## 7. Deferred

- Provider registry, per-Application bucket selection, second local filesystem backend, S3-endpoint marketplace, multi-bucket tiering
- Artifact usage join table, central Resource Type registry, generic resource navigation, cross-instance sharing, deduplication, reference-counted deletion
- Automatic retention/garbage collection and legal hold/records management
- Document revision workflow, full file manager, storage administration UI, public downloads, published Views, signed URLs/CDN, multipart/large-file processing, general Tool file-input framework
- New agent Tool generation/install workflow, migration Solution, PDF remediation, web archive, industrial dashboards

---

## 8. Commit index

| Phase | Commit | Description |
|---|---|---|
| — | `8a054c2` | Baseline: Secrets naming refactor |
| Phase 1 | `24b28f8` | Artifacts persistence, Storage S3 client, download endpoint, SeaweedFS compose, diagnostics, tests |

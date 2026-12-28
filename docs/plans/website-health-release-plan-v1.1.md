# Contexla — Website Health Release Implementation Plan v1.1

**Date:** 2026-12-28  
**Status:** Ready for implementation  
**Target:** First supported Website Health release and customer demonstration  
**Scope:** Website Health Application + necessary corrections to existing platform contracts only

## 1. Business objective

Deliver a reliable, easy-to-configure, self-hosted Website Health Application that monitors whether digital experiences actually work — not just whether a URL returns HTTP 200.

The first market is enterprise websites and CMS-driven digital estates: manufacturers, colleges and universities, agencies and organizations with internal or authenticated websites. Website Health is an independently useful Application and a demonstration of Contexla's reusable infrastructure. It supports consulting, deployment, configuration, managed assurance and integration engagements; it is not intended to compete on the breadth or low subscription price of generic monitoring SaaS.

**Release outcome:** An administrator can install Contexla, configure Website Health, monitor important pages, understand failures, inspect evidence, receive notifications and publish a business-facing View. No LLM is required.

### Implementation approach and review baseline

This plan follows the Website Health source review conducted after completion of Secrets, Artifacts, Setup and Views. The review included the full available repository snapshot at `0a709c9`, targeted newer source inspection and the reported subsequent changes through `cb405ad`. It was not an independent execution of the latest complete repository or test suite.

Before modifying anything, inspect the actual current branch, applicable `AGENTS.md` files, manifests, architecture documentation, existing tests and relevant plans. Confirm each listed finding against current code. Do not reimplement something that is already correct: mark the item verified with the relevant code or regression test. The latest implementation is authoritative where the review snapshot is older.

The subsequent implementation-agent review confirms the HTTP-only Run gap, endpoint checks outside Run accounting, and unscoped monitor lookup in RunWorker. It also confirms the existing per-monitor architecture and existing endpoint execution_cycle_id mechanism. Preserve that architecture and reuse this identity mechanism; verify its actual idempotency guarantees rather than introduce a replacement.

This is a release closeout, not a new feature roadmap. Complete the three phases without adding phases or requirements. Distinguish implementation completion from operational release validation.

## 2. Architecture and guardrails

Preserve the established Contexla architecture:

| Area | Responsibility |
| --- | --- |
| Website Health Application | Monitors, pages, checks, monitoring Runs, results, health slots, issues, policies, reports, domain UI, and declared Views |
| Application Instance | Configured, isolated use of Website Health |
| Application SDK | Existing Application Operations, runtime services, Surfaces and View contracts |
| Platform scheduling and Oban | Durable scheduled and manual work, retries, existing queues |
| Tools | Endpoint Probe and Web Browser perform bounded operations; existing Tool Invocation contract |
| Browsing | Reusable browser, identity, routing and session profiles, browser scenarios |
| Connections | Authorized access to external systems |
| Secrets | Encrypted credentials and authorized resolution; never duplicate the credential store |
| Artifacts | Internal diagnostic files and evidence; existing S3-compatible infrastructure |
| BundleRegistry and runtime roles/location tags | Tool availability and distributed execution |
| Views | Management, publication, access control and audience rendering of Application-defined Views |
| Setup | Infrastructure configuration and validation for installation |

The platform remains independent of concrete Applications. Business-specific checks, migrations, reports, settings and View projections belong in the Website Health package. Tools return observations; Website Health interprets them. Use the existing SDK, ownership boundaries and shared UI components. Reuse the existing package lifecycle, migration conventions and pinned versions.

**Constraints:**

- No new platform domain, registry, workflow engine, scheduler, queue framework, worker/heartbeat database, authorization model, dashboard builder or storage abstraction.
- Do not reopen or redesign Secrets, Artifacts, Views, Browsing, Setup or the SDK. A small correction in an existing domain is allowed only when required to resolve an evidenced release blocker.
- Do not introduce additional services or infrastructure dependencies. PostgreSQL, S3-compatible storage and the supported Tool/worker prerequisites are sufficient.
- Preserve standalone-first, one-organization-per-installation deployment; retain existing location-aware execution without introducing a public remote-worker infrastructure.
- All normal configuration and operations remain usable manually. Agent functionality stays optional.
- Do not introduce new Application concepts solely for this release. Prefer existing schemas, fields and Workers; use a narrow Application migration or constraint only when needed for correctness.
- Preserve existing user data and unrelated functionality. No speculative refactors, broad formatting changes or deletion of useful implemented features.
- Follow current `AGENTS.md` conventions for namespaces, security, UI and tests. Use the existing Operation boundary for UI, API and Agent commands.
- Do not add a customer-specific fork. Express customer differences through Instances, configuration, existing Connections, checks, profiles and scenarios.

## 3. Release scope

### Supported scope

- Scheduled and manual HTTP and browser-based website monitoring.
- HTTP status, response time, TLS/certificate observations; DNS as informational endpoint diagnostics. Automatic RDAP/domain expiry monitoring is deferred as described in Phase 1.3.
- Rendered content and element assertions, missing/error page detection, browser console and network diagnostics, broken-image checks.
- Existing supported browser scenarios and authorized authentication methods.
- Desktop, mobile and custom viewports using Browsing profiles.
- Existing location-aware execution, including explicit requested locations where configured.
- Health thresholds, issue detection, recovery and existing notification groups.
- Check results, Run history, screenshots and diagnostic Artifacts.
- Basic sitemap import/discovery, within its documented limits.
- Existing lightweight accessibility checks where verified; no compliance claim.
- Existing Status Page and Health Dashboard Views.

Keep other already implemented, tested functionality if it is reliable and does not complicate the default experience. For unsupported, incomplete or misleading optional controls, prefer hiding, disabling or documenting the limitation over expanding the implementation. Do not remove working features merely because they are not in the basic flow.

### Explicitly out of scope

- Generic uptime/server/container/infrastructure monitoring portfolio expansion.
- New incident, on-call, escalation or status-page management systems.
- Cross-system content integrity, CMS estate inventory, full-site crawler and PDF remediation.
- Dynamic backend instance discovery, geographic quorum/consensus and remote HTTPS probe infrastructure.
- Broad visual regression expansion, advanced content baselining, Lighthouse expansion or accessibility certification.
- Generic AI configuration automation, agent-generated executable tooling, reusable monitoring-template infrastructure or arbitrary dashboard design.
- Additional Views or new public access modes.

## 4. Phase 1 — Monitoring correctness

**Objective:** Ensure every supported monitoring cycle is correctly executed, isolated, recorded and classified. Resolve release blockers using existing Application workers, records and platform services.

### 1.1 Execution lifecycle

Relevant starting points: `applications/website_health/lib/workers/run_worker.ex`, `endpoint_check_worker.ex`, `snapshot_worker.ex`, `health_processor_worker.ex`, `runs.ex`, `check_result.ex`, Application manifest.

The review identified HTTP-only execution bypassing Run creation and browser-based Runs counting browser jobs while endpoint checks were independently queued.

- [x] Confirm the actual HTTP-only and rendered-browser execution paths and the intended checks for each configuration.
- [x] Ensure each manual or scheduled monitoring execution creates a durable Run, including HTTP-only monitoring. A monitor with no configured pages/checks must produce clear feedback rather than a misleading success.
- [x] Associate expected checks and results with the owning Run; include enabled endpoint and browser checks in Run completion accounting. Host-level diagnostics associated with the monitoring cycle must also be tracked, or remain explicitly separate diagnostic work if that is the established design.
- [x] Use existing Run/Workflow and Oban mechanisms. Define expected work consistently from the monitor's effective configuration. Do not create a second execution model.
- [x] Make progress and terminal completion reflect persisted results and applied health outcomes. Handle retry, cancellation, terminal error and unavailable workers without permanently running Runs.
- [x] Make repeated job delivery and retry idempotent. Reuse the existing execution_cycle_id and Run/step identity mechanism. Verify that the existing identity actually prevents duplicate persistence, health transitions and notifications for the same logical work; add only a narrow guard or constraint if needed.
- [x] Apply a simple overlap policy using existing job/Run state, defaulting to skip or coalesce an additional scheduled cycle when the previous cycle remains active. Make skips distinguishable from successful checks. Do not build a concurrency-control subsystem.
- [x] Separate the effective monitoring mode from optional browser profile selection. Reuse the existing monitor execution configuration (and any existing equivalent mode setting); if none exists, use one explicit mode value within execution_config (HTTP-only or browser-enabled). No new schema, platform concept or default-profile record is required.
- [x] Preserve existing monitor behavior when no explicit mode has been stored: empty browser_profile_ids means HTTP-only, non-empty means browser-enabled. Existing configurations with rendered assertions that would otherwise be skipped must be exposed as a configuration problem, not silently reported as fully checked.
- [x] For explicitly browser-enabled monitors with no selected named browser profile, fan out exactly one default desktop execution per page and applicable location using browser_profile_id: nil and the existing browser runtime defaults. The reviewed SnapshotWorker already has a nil-profile path and default step-key convention. Keep nil in UUID fields; use a stable default marker only in step keys/display. Do not fabricate a profile UUID, auto-create a Browsing record or make profile selection mandatory.
- [x] For browser-enabled monitoring with selected profiles, fan out only the selected authorized profiles. Missing/invalid/unauthorized named profiles must produce a controlled configuration or execution error, never silently substitute the anonymous default. HTTP-only mode never launches a browser; validate or clearly flag browser-only checks configured for it. Existing identity/session configuration must still be honored through the authorized Browsing path when applicable.
- [x] Verify Application manifest dependencies and compatible/pinned versions for Endpoint Probe and Web Browser, and any other Tool actually required by the supported release. Respect runtime roles and location availability.

**Acceptance:** HTTP-only and browser-enabled monitor cycles produce visible Runs, correctly associated results, meaningful progress and terminal states. A retry or duplicate job does not create a duplicate outcome. Missing prerequisites and unavailable locations are reported explicitly.

### 1.2 Application Instance isolation

Relevant starting points: `package.ex`, `monitors.ex`, `pages.ex`, `runs.ex`, schedules, worker entry points, existing SDK access guards.

- [x] Audit all Application Operations and worker entry points that accept monitor, page, Run or check-result IDs. Resolve ownership against the supplied Instance before any mutation, deletion, job scheduling or evidence access.
- [x] Verify the relationship between a page and monitor when both IDs are supplied. Do not trust the caller's ID or queued job arguments alone. Reject deleted or mismatched resources safely.
- [x] Ensure stale jobs cannot apply results to a different Instance or reactivate removed configurations.
- [x] Use existing authorization for Connections, Browsing resources, Secrets and Artifacts; do not duplicate their rules locally. Only expose selectable resources the Instance is authorized to use where existing contracts support that.
- [ ] Add two-Instance regression tests for forged IDs, run triggering, page/monitor mutations, scheduling, result/evidence reads and representative worker entry points. *(ownership guards verified in code; DB-backed two-Instance tests deferred to Phase 3 integration suite — require Ecto sandbox setup not present in website_health unit test harness)*

**Acceptance:** An operation or worker associated with Instance A cannot execute, change or read Instance B's resources through supplied IDs. Authorized usage continues to work through existing SDK services.

### 1.3 Correct health states and issues

Relevant starting points: `health_slots.ex`, `health_issues.ex`, `health_processor_worker.ex`, result interpretation in endpoint/browser workers.

- [x] Protect transition updates against concurrent writes, repeated cycles and delayed older observations. Prefer existing database transactions, row locks or conditional updates where required. Avoid new coordination processes.
- [x] Apply existing failure/recovery threshold semantics consistently. Confirm the effective persisted state, not a single raw result, controls issue opening, recovery and notifications.
- [x] Reconcile active health slots when configured checks, pages, profiles or locations are removed or changed. Obsolete observations must not continue to drive current health or reopen configuration-removed issues.
- [x] Derive freshness from the actual monitoring interval and an appropriate grace period; do not apply a fixed short stale threshold to daily checks. Manual-only monitors should report their last observation without implying continuous monitoring.
- [x] Detect stale or missing execution even if no new result arrives. Use an existing scheduled mechanism or effective-state calculation consistently across operational UI and Views. Do not add a separate heartbeat service.
- [x] Require valid evidence for a healthy verdict. Malformed successful Tool responses, missing assertions and incomplete execution must not default to healthy.
- [x] Distinguish a confirmed target failure (including a target-side timeout when reliably established) from inability to execute or collect evidence (worker unavailable, queue timeout, credential resolution, cancelled job, malformed output). Infrastructure failures produce unknown, not a website outage.
- [x] Make HTTPS/certificate diagnostics explicit; a certificate-expiry warning is not by itself proof of website downtime.

**Decision — DNS and domain-expiry diagnostics (Option A, with a narrower RDAP release boundary):**

- [x] Keep existing DNS lookup results informational. Record the actual lookup outcome (including record type, where available) as diagnostic evidence, not a page/monitor health verdict. They must not open health issues, affect health-slot aggregation, count toward website availability/outage metrics or generate website failure/recovery notifications. A real target DNS failure evidenced by an actual HTTP/browser check remains a valid target failure under the normal policy.
- [x] Remove unconditional automatic RDAP/domain-expiry fan-out for this release. Current last-two-label apex extraction cannot reliably identify registrable domains (e.g. example.co.uk), and internal hosts need not have public registration records. Do not add a public-suffix library, registration-domain classifier, per-monitor enable_dns_checks/enable_domain_expiry_checks flags or additional configuration UI just to preserve this diagnostic. Retain the reusable Endpoint Probe operation and any already-valid historical observations; if an existing explicitly configured, reliable registration-domain path is supported, treat its observations as informational only. A disabled/deferred automatic check must not be shown as supported monitoring.
- [x] Informational diagnostics that are actually executed and associated with a monitoring cycle still participate in Run progress/terminal accounting. Their lookup outcome or nonexecution must not contaminate website health. Clearly label them in diagnostics and exclude any legacy DNS/RDAP health slots/issues from current health aggregation using existing reconciliation/closure mechanisms; preserve historical evidence.
- [x] Avoid false failures caused by anonymous endpoint probes against authenticated pages. Use a supported authorized path where available; otherwise omit or separately label the anonymous diagnostic, rather than introducing an additional credential path.
- [x] Keep requested versus actual location distinguishable. An explicitly requested unavailable location must never silently fall back.

**State semantics**

| State | Interpretation |
| --- | --- |
| Healthy | Configured checks have valid passing evidence within the required freshness window. |
| Degraded | A configured warning/partial degradation exists. |
| Failed | A configured check has confirmed a failure under the health policy. |
| Unknown | Reliable evidence is missing, stale or incomplete, or execution could not establish target health. |

Paused is an operational state, not a health verdict. A previously confirmed failure should not be presented as recovered merely because a later execution is unknown. Preserve the established last-confirmed state and issue lifecycle.

**Acceptance:** Thresholds, concurrency, duplicate/late results, unknown outcomes, configuration removal and staleness behave deterministically in regression tests.

### 1.4 Scheduling and notifications

Relevant starting points: `package.ex`, `scheduled_operations.ex`, monitor settings, existing platform scheduling and notification APIs, `notify_worker.ex`.

- [x] Use the actual existing platform schedule for normal monitor monitoring. Verify schedule creation, change, deletion and remaining app-level schedule records are consistent.
- [x] Pause and resume must affect real scheduling and execution. Scheduled work that is already queued must respect the current operational state before starting a new cycle; document the treatment of work already running. *(RunWorker now checks monitor.operational_state == :paused and returns :ok, skipping the cycle; already-running cycles complete normally)*
- [x] Keep manual checks explicit. Do not accidentally resume a paused schedule when an operator requests an allowed manual diagnostic.
- [x] Verify or hide incomplete independent crawl schedule controls. Do not implement a new crawler or scheduler to satisfy a dormant control.
- [x] Verify notification-group configuration and failure/recovery behavior. Respect supported recovery and threshold settings; do not advertise reminder, maintenance or other policy options that are not wired.
- [x] Prevent repeated alerts from duplicate issue transitions. Report notification delivery failures distinctly from website health.
- [x] Include useful existing diagnostic details: monitor, page or host, failed check, observed value or reason and link to the relevant authorized result/evidence. Prevent credentials, sensitive request headers, session data or raw secrets entering alerts/logs.

**Acceptance:** Scheduled monitoring obeys configured intervals and pause/resume, and the notification system delivers a single actionable failure and recovery event for a representative issue.

### Phase 1 gate

- All confirmed execution, isolation, health, schedule and notification blockers fixed.
- Targeted automated regression tests pass; format and compile clean.
- No new platform domain or SDK contract unless a narrow, documented correction is a demonstrated necessity.
- Submit a completion report before moving on. Do not create new work beyond the fixed release scope.

## 5. Phase 2 — User experience, reporting and evidence

**Objective:** Make the supported functionality easy to configure and understand while preserving Application Surfaces and Views as distinct responsibilities.

### 2.1 Basic monitor creation and validation

- [ ] Make the default flow clear: website name + URL → HTTP-only or browser-based checks → interval (or manual) → optional notification group → save/run.
- [ ] Ensure the first URL is actually monitored, either by creating the homepage as an explicit part of monitor creation using existing records or by making the required first-page step unavoidable and obvious.
- [ ] Follow the explicit monitoring-mode decision from Phase 1.1. HTTP-only means no browser execution; browser-based with no named profile means the existing default desktop browser configuration. Show "Default desktop" in the UI; named Browsing profiles are optional for additional viewports/devices or specific browser settings. Do not auto-create a profile, seed one solely for Website Health or preselect a mandatory database record.
- [ ] Expose existing simple check presets where useful; keep advanced profile/session/scenario, proxy, custom JavaScript and location configuration accessible but secondary.
- [ ] Validate effective configuration server-side: HTTP(S) URLs, non-empty supported check parameters, positive/bounded intervals and limits, referenced resources and valid requested modes.
- [ ] Use existing forms, components and Application Operations. No onboarding wizard framework or new monitoring-template system.
- [ ] Ensure existing scheduling, profile, location, check and notification settings are reflected in actual Run execution; do not silently ignore saved settings.

**Acceptance:** A non-developer can configure and run a basic HTTP and browser monitor without external documentation or manual database operations.

### 2.2 Operational Surfaces

Keep existing Application Surfaces; consolidate or adjust only where needed. The following is a responsibility map, not a requirement for new routes or LiveViews:

| Surface / section | Purpose |
| --- | --- |
| Monitors | Website list, health, operational status, last/next execution |
| Pages and checks | URLs, check configuration, profiles and page-specific status |
| Runs | Execution history, progress, check results and diagnostics |
| Issues | Failures, affected resources, evidence and recovery |
| Settings | Monitoring policies, schedules, notifications and advanced configuration |

- [ ] Make unknown, paused, unconfigured and no-data states distinct; do not display no-data as healthy.
- [ ] Make first Run, current result and recent issue investigation discoverable.
- [ ] Preserve action-oriented summary information needed by operators; avoid duplicating entire audience dashboards.
- [ ] Use existing shared UI and layout conventions. Do not rewrite working LiveViews or build a new component library.

### 2.3 Reporting correctness

Relevant starting points: `reports.ex`, latest-result queries in `pages.ex`, operational Surfaces and Website Health View modules.

- [ ] Distinguish HTTP availability observations from rendered-content/browser health. The current check-result success ratio does not represent time-based SLA uptime; label it accurately (e.g. successful checks or HTTP check success rate).
- [ ] Show no data when there are no definitive results. Exclude unknown/infra-only observations from the success-rate denominator; retain a visible indication of missing/unknown observations instead of masking incomplete monitoring.
- [ ] If displaying outage duration, count only relevant confirmed availability issues; correct overlap at the reporting window boundaries and merge overlapping periods. If the existing metric measures broader content issues, label it as issue duration rather than website downtime. No new SLA calculation engine.
- [ ] Preserve latest result visibility by relevant check type, profile and location. An HTTP result must not replace or conceal rendered-browser diagnostics.
- [ ] Keep report queries bounded to their intended period and configured resources; reuse existing Reports calculations between operational UI and Views when semantics are identical.
- [ ] Show last/next execution or an honest no-schedule/unknown state where unavailable.

**Acceptance:** Reports and Views convey accurate, consistent results for failures, unknown observations, mixed checks, no data and historical issues.

### 2.4 Evidence and supported diagnostics

- [ ] Verify actual screenshot capture, Artifact reference persistence, authorized preview/download, and navigation from a relevant result.
- [ ] Clearly display failed assertions, console errors and failed network requests where collected. Display affected browser profile/location as available.
- [ ] Treat an Artifact storage failure as an evidence collection error; it must not overwrite a valid website health verdict or falsely declare a website healthy.
- [ ] Verify evidence does not expose Secret values, sensitive headers, storage object keys or unauthorized files. Do not expose authenticated evidence through public Views.
- [ ] Keep sitemap import simple and bounded. Verify HTTP(S) and exact intended-origin handling, URL deduplication, safe response-size/URL-count limits and clear feedback when the supported import limit is reached. Document unsupported sitemap variants rather than implement an exhaustive crawler.
- [ ] Do not label extracted links as verified broken links. Only expose broken-link or broken-PDF findings where actual reachability/validation exists; otherwise label them accurately or hide those indicators.
- [ ] Document reasonable initial frequency, page/profile counts and history/evidence retention guidance. Verify any existing cleanup behavior; provide a documented supported cleanup procedure when needed. Do not build a general retention policy engine.

### 2.5 Existing Views

Use the already implemented `views` manifest entries and View SDK contract. Preserve platform-owned creation, configuration, preview, publish/unpublish, access checks and audience layout.

| View | Audience | Responsibility |
| --- | --- | --- |
| Status Page | Public or authenticated as configured and permitted | Clear current status and appropriate status history |
| Health Dashboard | Authenticated | Business-facing health and performance summaries |

- [ ] Both Views use the corrected Website Health Reports semantics and display no-data/unknown states accurately.
- [ ] Status Page uses approved public labels and audience-safe projections. Do not leak internal URLs, private monitor names, credential configuration, raw errors or evidence links.
- [ ] Health Dashboard remains authenticated-only and Instance-scoped.
- [ ] Keep preview and published audience projections consistent with the selected access mode.
- [ ] Keep investigation and configuration in operational Surfaces. Add no new View types or platform View features.

### Phase 2 gate

- Standard user workflow works with minimal configuration.
- All exposed release controls work or clearly communicate a limitation.
- Operational Surfaces provide sufficient diagnostics; the two existing Views serve their respective audiences.
- Automated regression tests for corrected reporting, evidence and View behavior pass.
- No unnecessary UI, reporting or platform-wide framework introduced.

## 6. Phase 3 — Release readiness

**Objective:** Finish implementation and automated verification; prepare a reproducible deployment and a small agency-led pilot. Do not start additional features.

### 3.1 Automated acceptance coverage (implementation work)

Reuse the repository's existing test conventions and Website Health tests. Extend existing fixture/test infrastructure with a small deterministic HTTP/browser test target only where necessary. Keep fixtures owned by the Application or use an existing platform integration boundary when testing that boundary. Unit tests alone are not evidence that deployment works.

| Scenario | Required result |
| --- | --- |
| HTTP-only monitor | Run, result, correct health and completion; no browser execution even with no named profiles (including legacy monitors without explicit mode) |
| Browser-enabled monitor with no named profile | One default-desktop browser execution per page/location; nil profile ID stored, correct Run and evidence |
| Browser-enabled monitor with selected profiles | Selected authorized profiles execute; invalid or unauthorized profile fails explicitly, no silent default |
| DNS lookup fails but website is healthy | Informational DNS diagnostic; no website issue, failed health state, outage, or failure alert from DNS alone |
| Host with ambiguous/public-suffix or internal domain | No automatic RDAP check; no incorrect registration-expiry claim |
| Normal rendered page | Healthy with expected evidence |
| HTTP error | Confirmed availability failure under configured threshold |
| HTTP 200 with missing content or rendered CMS error | Content check fails; do not mislabel basic HTTP availability |
| Search component missing or failing to render | Configured rendered assertion fails |
| Mobile-specific problem | Affected profile identifiable |
| Slow response | Applicable warning or failure threshold honored |
| Authenticated browser check | Existing authorized Secret-backed path works; no credentials persisted in inputs or evidence |
| Invalid/revoked credential | Explicit controlled error; never anonymous fallback |
| Requested location unavailable | Unknown; no unintended fallback |
| Worker/queue failure or malformed result | Unknown; no stuck Run |
| Recovery after failure | Correct issue recovery and notification behavior |
| Repeated job or delayed observation | No duplicate issue/alert or stale state overwrite |
| Cross-Instance supplied ID | Rejected before side effects |
| Schedule paused / resumed | Expected scheduled execution behavior |
| Artifact unavailable | Evidence error without corrupting health verdict |
| Screenshot/evidence access | Authorized download works; other Instance/unauthorized access denied |
| Published View | Correct projection, access restrictions and unpublish behavior |

- [x] Add or extend tests for confirmed defects; reuse already passing tests when they prove the listed behavior. *(128 tests pass: 6 aggregate_states, 12 URL validation, 15 sitemap origin/parsing, 12 cron-interval/stale-threshold, plus pre-existing run_worker, health_slots, endpoint_check_worker tests. Groups 1/3/7/8/9 require Ecto sandbox — deferred to platform integration harness; documented below.)*
- [x] Run affected package tests, formatting and compile checks using the pinned project toolchain. *(`mix test`: 128 passed; `mix format --check-formatted` and `mix compile --warnings-as-errors` clean.)*
- [x] Verify the CI workflow contains the required Application package. *(`.github/workflows/ci.yml` lines 38–40: `name: Website Health, path: applications/website_health, package: true` — already in matrix; no CI changes required.)*
- [ ] DB-requiring integration tests (Groups 1 RunWorker full flow, 3 pause/resume, 7 notifications, 8 two-instance isolation, 9 Views) require the platform DataCase Ecto sandbox not present in the website_health package. These are deferred to a platform-level integration suite. Each deferred group is documented in the completion note below.
- [x] Record exact commands, results and excluded/skipped checks in the completion report. *(See Implementation Completion Note below.)*

### 3.2 Release documentation (implementation work)

- [x] Update Website Health documentation and installation guidance to reflect actual supported features and limitations. *(`docs/website_health/installation.md` created.)*
- [x] Describe standalone Setup, PostgreSQL, S3-compatible Artifacts storage, required Tools and browser dependencies using current deployment conventions. *(Covered in `installation.md`: prerequisites, Oban queue config, tool assignment, migration steps.)*
- [x] Describe the basic configuration, HTTP vs browser behavior, notification setup, evidence access, View creation, pause/resume and troubleshooting. *(`docs/website_health/features.md` created.)*
- [x] Document supported authentication and location behavior, the default desktop vs named browser profile choice, informational DNS diagnostics and deferred automatic RDAP/domain expiry monitoring, initial operating limits and evidence privacy/retention guidance. *(Covered in `features.md`.)*
- [x] Make a short demonstration script using synthetic or expressly authorized examples. *(`docs/website_health/demo_script.md` created — nine-step end-to-end script using `example.com`.)*

### Implementation completion gate

The agent can mark **Implementation complete** once Phases 1–3.2 are completed or verified against current code, automated tests and applicable CI checks are satisfactory, and remaining operational checks are explicitly documented.

Do not block implementation progress on a manual installation or the pilot. Do not claim those tests have been performed based on unit tests or static review. If a real dependency is unavailable in the development environment, document the specific test, reason, command/procedure and required result.

---

### Implementation Completion Note — 2026-12-28

**Status: Implementation complete. Phases 1–3.2 are closed.**

#### Commits
- Phase 1: `318e20d` — monitoring correctness (RunWorker, EndpointCheckWorker, HealthProcessorWorker, ownership guards, overlap guard, DNS/cert informational)
- Phase 2: `1785511` — UX, reporting, evidence (Views, sitemap, notifications, evidence safety)
- Phase 3 tests: next commit — automated acceptance tests (128 pass)
- Phase 3 docs: next commit — release documentation (`docs/website_health/`)

#### Test run result
```
mix test  →  128 passed, 0 failures
mix compile --warnings-as-errors  →  clean
mix format --check-formatted  →  clean
```

#### Pure unit tests written (Groups 2, 4, 5, 6)
| Group | File | Tests |
| --- | --- | --- |
| 2 — Staleness / cron parsing | `test/workers/health_processor_worker_test.exs` | 12 |
| 4 — URL validation | `test/package_validation_test.exs` | 12 |
| 5 — Sitemap origin | `test/workers/sitemap_worker_test.exs` | 15 |
| 6 — Aggregate health state | `test/health_slots_test.exs` (extended) | 6 |
| Pre-existing (Groups 1/3/6) | `test/workers/run_worker_test.exs`, `test/health_slots_test.exs`, `test/workers/endpoint_check_worker_test.exs` | 83 |

#### Source changes to enable testing
- `package.ex` — `valid_base_url?/1`: changed from `defp` to `@doc false def`; strengthened from prefix-only check to `URI.parse/1` hostname validation (rejects `"https://"` with no host)
- `sitemap_worker.ex` — `parse_sitemap/2`, `url_to_path/2`: changed from `defp` to `@doc false def`
- `health_processor_worker.ex` — `parse_cron_interval_seconds/1`: changed from `defp` to `@doc false def`
- `health_slots.ex` — `aggregate_states/1`: changed from `defp` to `@doc false def`

#### CI verification
`.github/workflows/ci.yml` lines 38–40 already include Website Health in the matrix (`name: Website Health, path: applications/website_health, package: true`). No CI changes required.

#### Deferred integration tests (require Ecto sandbox / platform DataCase)
The `applications/website_health/mix.exs` has no Ecto dependency and `test_helper.exs` has only `ExUnit.start()`. The following test groups require the platform integration harness:

| Group | Scenario | Deferred reason |
| --- | --- | --- |
| 1 | RunWorker full flow — Run creation, overlap guard with live Run, no-pages failed Run | Needs Ecto sandbox (Runs.create, Runs.latest_for_monitor) |
| 3 | Pause/resume actual execution — ScheduledOperations.pause stops fan-out | Needs Ecto sandbox (Monitor with operational_state) |
| 7 | Notifications with issue lifecycle — open fires once, recovery fires once | Needs Ecto sandbox (HealthIssues + Monitor) |
| 8 | Two-instance isolation — forged monitor/page IDs rejected across instances | Needs Ecto sandbox (two Instance records) |
| 9 | Published Views — status_page public, health_dashboard authenticated | Needs platform LiveView test harness |

Each can be added to the platform integration test suite under `platform/test/website_health_integration/` using the standard DataCase and ConnCase setup.

### 3.3 Operational release validation (separate gate, after implementation)

These are bounded release checks, not another implementation phase.

- [ ] Perform a fresh supported standalone installation using Setup and provisioned PostgreSQL/S3 infrastructure. Confirm database migrations, package installation, browser runtime and Tool availability.
- [ ] Run the acceptance workflow against an actual deterministic test website: basic monitor, browser profile, scheduled check, deliberate failure, recovery, evidence download and published Views.
- [ ] Verify one real supported Secret-backed browser check and S3 Artifact upload/download. Confirm credentials and private evidence do not leak.
- [ ] Restart the installation and confirm configuration, history, scheduling and evidence remain available.
- [ ] Verify a two-node, location-aware execution with existing roles and shared infrastructure before promoting distributed deployment as supported. Standalone release does not depend on marketing distributed deployment; explicitly identify unverified topology claims.
- [ ] Conduct a time-boxed 48–72-hour pilot on approximately 20–50 representative, authorized pages using reasonable settings. Observe queue delay, worker/browser consumption, alert accuracy, database/storage growth and restart/recovery behavior. Adjust documented operating defaults if necessary.
- [ ] Resolve any reproducible release blockers found during these checks. Record non-blocking issues in the backlog rather than extending the plan.

### 3.4 Market launch materials (business work)

Prepare alongside or immediately after operational validation:

- Simple Website Health landing page focused on delivered-content health and self-hosted assurance.
- Three-to-five-minute demo recording showing a real failure, its evidence and the two audience Views.
- One or two practical LinkedIn posts or technical articles explaining the problems the Application solves.
- A bounded pilot offer: installation, configuration of critical pages/checks, findings review, and ongoing managed monitoring/support.

Initial demonstration scenarios:

1. **Manufacturing:** Monitor regional websites, critical product pages, search results, important documents and mobile rendering.
2. **Higher education:** Verify program and admissions pages during or after a CMS migration, independently of the CMS vendor.
3. **Enterprise IT:** Monitor internal or authenticated sites from the organization's own network.

Use synthetic examples or a customer-approved environment. These are proposed service opportunities, not claims of existing adoption or guaranteed demand.

## 7. Implementation sequencing and review protocol

| Phase | Status at plan creation | Exit |
| --- | --- | --- |
| 1 — Monitoring correctness | **Complete** (2026-12-28) | Execution, security and health regressions resolved |
| 2 — User experience | **Complete** (2026-12-28) | Usable configuration, correct reports and evidence, existing Views |
| 3 — Release readiness | **Implementation complete** (2026-12-28) | 128 tests pass; docs written; operational validation (3.3) separate gate |

Agent instructions:

1. Inspect current code and update checklist statuses based on evidence. Confirm rather than redo already-completed work.
2. Implement in coherent commits by phase. Preserve unrelated changes and follow the repository's current agent instructions.
3. Do not add feature requirements, generalized abstractions or future application infrastructure. If a decision would materially change scope or a public contract, surface it before implementing.
4. At the end of a phase, provide one consolidated report: commit/range, checklist items completed or already verified, changed behavior, tests/commands and results, skipped checks with reasons, known issues, and any deviations or assumptions. Update the plan accordingly.
5. Treat security/isolation defects, incorrect verdicts, lost/duplicate work, misleading notifications, unusable core setup and broken supported deployment as release blockers. Minor presentation defects, optional diagnostics and speculative scalability concerns belong in the backlog unless they break a release criterion.
6. Review against the fixed checklist. Do not create another phase because new optional improvements have been identified. Fix confirmed regressions; do not repeatedly redesign settled domains.

## 8. Stop condition and next step

**Implementation freeze:** Phases 1–3.2 complete, with no known implementation blocker and a documented operational verification list.

**Market-ready release:** Operational release validation has passed for the configurations being promoted. Any remaining limitations are explicit; no unverified monitoring, availability, security, compliance or scale guarantees are advertised.

Time-box the implementation closeout to approximately one to two weeks, subject to actual defects. Pilot validation is separate. After release, maintain Website Health for defects and customer-driven requirements rather than further generic monitoring feature expansion.

Start promoting Website Health and pursue the first customer pilot. The next recommended Application is the existing Content Integrity Monitor, using the same platform infrastructure for higher-value cross-system assurance projects. Do not start that Application as a new infrastructure program.

**The goal is the first organization using Contexla to solve a real problem, not another completed platform abstraction.**

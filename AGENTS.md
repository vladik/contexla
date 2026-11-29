# Working on Contexla

This repository is being developed proof by proof. Preserve the product
boundaries below when planning or changing it.

## Before making changes

1. Read `README.md` and `docs/README.md`.
2. Read the documents linked for the area being changed.
3. Check Git status and preserve unrelated user changes.
4. State assumptions when a decision is not documented.

## Product constraints

- Contexla is a digital-content integration and automation platform, not a CMS.
- Build a portfolio of focused Applications, not one universal workflow product.
- Optimize first for a small agency that must ship and sell incrementally.
- Use a solution-led, platform-backed, service-assisted commercial model. Sell a
  defined customer outcome first; explain Contexla as the delivery foundation
  second.
- Treat consulting, implementation, managed assurance, support, and future
  licensing as complementary revenue paths. Do not optimize only for license
  sales.
- The initial deployment model is one organization per installation. Do not add
  organizations, tenants, or workspaces without an explicit product decision.
- Applications are installed once and may have many Application Instances.
- Use **Application**, not "App", in Contexla product UI, documentation, and
  public contracts. Framework-standard names such as OTP app or `app.js` may
  remain. **Solution** is a commercial offer that may combine Applications,
  Integrations, and services; it is not a platform entity.
- The platform depends only on Application/Integration SDKs and must compile and
  boot with zero concrete packages. Never add a concrete Application or
  Integration as a platform dependency.
- AI is optional. Core workflows must remain usable manually through UI or API.
- Agents may operate and extend the platform, but deterministic execution and
  stored evidence are authoritative.
- Prefer a modular monolith and OTP applications over microservices.
- Do not add a generic visual workflow builder in the initial product.
- Do not create empty future Applications or abstractions without demonstrated
  reuse.
- Early customer distributions are curated supported package combinations, not
  a marketplace. Never create customer forks; represent differences through
  Instances, configuration, Connections, pinned Tool versions, and bounded
  extensions.
- Do not require on-premise installation for a bounded snapshot engagement when
  an approved evidence package and agreed secure processing environment satisfy
  the customer. Keep customer-hosted execution available when policy requires
  it.

## Architectural placement rule

Use this test before adding functionality:

```text
Complete independent business use case?  -> Application
Configured use of an Application?         -> Application Instance
Native component in/near external system? -> Connector
Low-level external communication?         -> Client
Implements an Application-facing external-system contract? -> Adapter
Small reusable operation within an Application? -> Processor (owned by the Application)
Infrastructure needed by many Applications? -> Core/Runtime
```

Adapters may be reusable across Applications only when their contract is truly
shared. Do not make an Adapter generic merely to avoid two small domain-specific
translations.

## Implementation principles

- Follow `docs/development/module-naming.md`. Module namespaces must expose the
  repository package category, full package name, and meaningful folder path.
  For example,
  `applications/content_integrity_monitor/test/simulators/external_http_source.ex`
  defines
  `Contexla.Applications.ContentIntegrityMonitor.Test.Simulators.ExternalHttpSource`.
  Do not shorten `ContentIntegrityMonitor` to `Integrity`, and do not place
  Application-owned fixtures, simulators, or acceptance infrastructure outside
  the owning Application. Existing shorter namespaces are transitional; do not
  expand them with new functionality.
- Applications own their domain and database tables.
- Applications also own their services, migrations, workers, execution, reports,
  domain UI surfaces, and optional namespaced browser assets. The platform owns
  the authenticated shell, global theme/assets, navigation, and generic routes.
  Shared route-independent components belong in `contexla_ui`; Applications
  must never depend on `Contexla.Platform.Web`.
- Reuse and extend the established `contexla_ui` primitives and shell patterns.
  Do not create parallel Application-local buttons, inputs, modals, tables,
  themes, or full-page layouts unless the shared contract genuinely cannot
  express a validated requirement.
- Preserve the shared hierarchy: platform shell, contextual surface header,
  then content canvas. Public authentication and error pages never render inside
  the authenticated shell; flash messages are viewport-level toasts.
- Build Instance surfaces with the shared Application frame and use the
  documented overview, collection, list/detail, sectioned form, Run, comparison,
  report, and settings patterns. Start new packages with the Application SDK
  generator; generated packages must remain independent of the platform and
  concrete Applications.
- Shared platform code owns only cross-Application concerns.
- Use Oban for durable jobs and OTP supervision for runtime processes.
- Store secrets encrypted and never include them in logs, artifacts, prompts, or
  operation input unless explicitly required and authorized.
- Applications own their Processors (pure functions) and Workers (Oban.Worker).
  Workers use namespaced queue names provisioned at startup by the platform
  registry; each application's queues are isolated and never shared.
- Treat generated code as untrusted. V1 requires developer review, CI
  validation, supported installation, and explicit administrator approval
  before execution.
- Prefer deterministic validation for correctness; use AI for planning,
  interpretation, suggestions, and bounded generation.
- Keep Runs auditable and retain evidence for important findings.
- Execute Application Operations only through the platform Operation boundary.
  Commands use POST or trusted runtime services; GET is reserved for declared
  read Operations. Enforce input schemas, approval, safe audit projection, and
  Invocation history before calling Application code.
- Keep package lifecycle stages explicit: validate/build, migrate/install, then
  discover/start. Registry startup must not run Application migrations, and an
  Instance must never execute against a different Application version than the
  one it pins.
- Start integrations with the least invasive acquisition method that can prove
  value, such as uploaded snapshots, APIs, or read-only collection.

## Documentation rules

- Update the relevant documentation when changing a product boundary or public
  contract.
- Record consequential, hard-to-reverse architecture decisions as ADRs under
  `docs/decisions/`.
- Mark hypotheses as hypotheses. Do not present an unvalidated market claim as a
  settled requirement.
- Keep terminology consistent with `docs/architecture/concepts.md`.

## Current sequence

Contexla uses portfolio-led market development: independently useful
Applications are working demonstrations that help the agency create demand and
win broader integration and automation projects. A paid need is the strongest
signal but is not required before a bounded portfolio proof. Read
`docs/product/business-intent-and-priorities.md` before proposing product work.

1. Treat Digital Estate Assessment as an architecture proof. Do not extend it
   unless it is needed as a technical fixture or a buyer specifically validates
   its standalone outcome.
2. Keep the documented standalone Content Integrity Monitor contract,
   synthetic demonstration, proof boundary, and stop condition authoritative.
3. Complete the Content Integrity Monitor UI so non-technical users can
   understand results at a glance: replace the current stats-and-issues layout
   with a fact × source matrix showing healthy/overdue/missing/unavailable
   states, and ensure the demo flow (create → run → inspect) is self-evident.
4. Publish and show the completed use case before broadening integrations,
   comparison behavior, or platform infrastructure.
5. Add Agent operation only after the deterministic Application works manually
   through the same Application services.
6. Start another Application only when it passes the standalone-value and
   bounded-portfolio tests.

Before adding platform infrastructure, identify the current Application proof
or strongly supported customer outcome that requires it. Portfolio-led does not
mean building the hypothetical full platform.

## Current implementation state

- Tools are independently compiled OTP applications that wrap a single external
  capability (CLI, port process, or HTTP API). Each tool ships a `tool.json`
  manifest, implements `Contexla.Tools.Sdk.Tool`, and runs its own Oban worker
  queue. Applications declare tool dependencies in `application.json` ("tools"
  array) and invoke them through `Contexla.Applications.Sdk.Runtime` using
  persisted invocation IDs and Oban polling. The former Capability/Processor/
  Binding unified tool runtime has been removed; tools are now independent OTP
  packages, not platform-owned processors.
- `pdf_text` under `tools/pdf_text` is the reference single-operation tool
  (pdftotext via System.cmd). `tools/sdk` provides the tool SDK, generator, and
  `mix contexla.tool.package` packaging task. `tool.json` supports `operations`
  (list of operation names) and `systemRequirements` (shell checks). The platform
  Registry runs system requirement checks at tool registration time; `Registry.tool_checks/1`
  returns results. The Operations Console shows tool status (ready/missing_requirements/unhealthy)
  and lists missing runtime dependencies.
- `web_browser` under `tools/web_browser` is the reference multi-operation tool.
  It renders web pages in a headless Chromium browser via Playwright and exposes
  ten operations: screenshot, pdf, accessibility (axe-core), html, dom_snapshot,
  inspect_links, inspect_metadata, console_errors, network_requests, execute_script.
  The entry module routes by `"operation"` key in the input map. Each operation is
  an isolated module under `lib/operations/`. Requires Chromium and Node.js on the
  host — declared via `systemRequirements` in tool.json. Browser contexts are
  created fresh per job via `BrowserPool`; the shared `Playwright.Browser` instance
  is managed by `PlaywrightServer` under the OTP supervision tree.
- Gateway adapters (Generic REST API JSON, HTML, CSV) are independently compiled
  OTP apps under `adapters/`. Each adapter implements `Contexla.Adapters.Sdk.Adapter`
  and is loaded by the platform Registry at startup. `adapters/sdk` provides the
  packaging SDK and `mix contexla.adapter.package` task. The platform's `Gateway`
  module dispatches to adapters through Registry at runtime instead of a
  compile-time map. In development, adapters are registered as atom modules via
  `adapter_packages` config in `dev.exs`; installed archives (`.contexla-adapter`)
  are scanned and loaded by the `Packages.Installer` at startup.

- Digital Estate Assessment is independently compiled and source-linked through
  the runtime registry; it is not a platform dependency.
- The platform owns stable generic Application routes and dynamically mounts
  package-declared LiveView surfaces.
- External registered OTP Applications are started with their supervision trees.
  Package manifests are checked against compiled definitions, Application
  migrations run through an explicit task, and Instance access enforces the
  exact registered version.
- Application Operations have declared command/read and input contracts. The
  platform records Operation Invocations and links Application-owned Runs when
  supplied; Digital Estate Assessment starts Runs through this boundary.
- Applications use explicit typed `Contexla.Applications.Sdk.Runtime` functions
  for shared host services. Dynamic platform function dispatch is not part of
  the SDK contract.
- Current Instance and source-import lifecycle actions produce append-only Audit
  Events. Tool/Operation audit projections redact schema-marked
  sensitive fields, and persisted or user-facing failures use bounded codes/messages
  rather than serialized internal terms.
- GitHub CI independently format-checks, compiles, and tests every Mix project;
  its PostgreSQL-backed platform job also builds assets; Application jobs build
  trusted `.contexla-app` archives; Tool jobs build trusted `.contexla-tool`
  archives; Adapter jobs build trusted `.contexla-adapter` archives.
- The package-neutral platform builds as a BEAM release. Release-safe commands
  explicitly migrate platform and Application schemas, bootstrap the initial
  administrator, and run bounded diagnostics; server startup never performs
  those mutations. PostgreSQL and Artifact storage are one backup boundary.
- Application packages declare a shared icon, one new-Instance surface, and one
  default Instance surface. The sidebar is Instance-first and canonical
  `/applications/:instance_id` URLs resolve through that default declaration.
- Every Instance has platform-owned General settings for its name and optional
  icon override. Every Application declares one settings surface for its own
  mutable domain configuration; configuration updates remain Application-
  validated through the SDK boundary.
- The platform shell includes a context-aware Contexla Agent workspace with
  Chat and Activity views. It currently exposes only an honest unconfigured
  state; no AI provider, Agent Session persistence, tool execution, or approval
  runtime is implemented. Agent Sessions must remain separate from authoritative
  Application Runs and Tool Invocations.
- `contexla_ui` provides the shared Application frame and demonstrated layout
  patterns. The SDK starter generates an independently compiled package using
  those contracts; it is scaffolding, not a bundled product Application.
- The Application owns the `contexla_estate` PostgreSQL schema and migration
  lifecycle. Instances share its tables through `application_instance_id`.
- The fixture-backed Digital Estate Assessment vertical slice is implemented:
  create Instance, upload/validate Artifact, queue Oban Run, normalize through
  the Drupal Adapter, invoke the bundled Composer Tool, persist
  evidence/inventory/relationships/findings, inspect results, and render
  HTML/JSON reports. The
  HTML report includes decision and scope, method, declared limitations,
  inventory, comparison, finding provenance, review history, and evidence.
- Findings preserve deterministic versus expert origin, and status changes are
  recorded as append-only Review Decisions with reviewer and rationale.
- Installation administrators have a read-only Operations Console with bounded
  readiness, registered package state, recent Operation Invocations, Oban job
  metadata, lifecycle audit events, and Application Instance links.
  Payloads, job arguments, secrets, Artifact contents, and exception text are
  intentionally excluded; external uptime checks and logs remain required.
- Administrators can download an in-memory, checksummed support bundle from the
  Operations Console. Its allow-list and exclusions are documented under
  `docs/operations/`; the isolated operations failure drill must continue to
  prove that private markers cannot enter any bundle entry.
- Consecutive successful Snapshots for an Instance and target are compared by
  stable inventory identity, preserving added, changed, and removed values.
- A read-only Drush collector spike under `connectors/drupal_snapshot/` has been
  run against a disposable Drupal 11 site. Clean and seeded synthetic-college
  snapshots completed the real Artifact, Oban, persistence, comparison,
  deterministic Finding, and report path. Aggregate
  content/media counts are normalized as evidence-backed Resources.
- The synthetic proof is not real buyer evidence and must not be presented as
  commercial validation. Local DDEV database checkpoints and generated ZIPs are
  development state, not repository fixtures or customer artifacts.
- Digital Estate Assessment is retained as an architecture proof, not the
  current commercial priority. The active portfolio hypothesis is a generic
  Content Integrity Monitor that detects missing, stale, or inconsistent facts
  across configured authoritative sources and delivered representations. Its
  first proof must remain bounded as described in
  `docs/product/business-intent-and-priorities.md`.
- Content Integrity Monitor is independently generated and owns its
  `contexla_integrity` schema, Monitors, Sources, Facts, Runs, source checks,
  Observations, Issues, Evidence, workers, and UI. Its first slice uses exact
  JSON/HTML extraction processors and a development-only synthetic content chain.
  PostgreSQL-backed overdue, pending, missing, healthy, and unavailable modes
  completed through Operations, Oban, evidence, Issue reconciliation, and history. This is a technical portfolio proof, not market
  validation.
- Repository-wide module namespaces follow the folder-matched convention:
  `Contexla.Platform.*` for the platform, `Contexla.Applications.*` for
  Applications, and `Contexla.Integrations.*` for Integrations. The former
  `Contexla.*` and `Contexla.Web.*` namespaces have been removed.


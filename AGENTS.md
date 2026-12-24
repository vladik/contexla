# Working on Contexla

This repository is being developed proof by proof. Preserve the product
boundaries below when planning or changing it.

## Before making changes

1. Read `README.md` and the relevant docs in `docs/` for the area being changed.
2. Check Git status and preserve unrelated user changes.
3. State assumptions when a decision is not documented.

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

1. Keep the documented standalone Content Integrity Monitor contract,
   synthetic demonstration, proof boundary, and stop condition authoritative.
2. Complete the Content Integrity Monitor UI so non-technical users can
   understand results at a glance: replace the current stats-and-issues layout
   with a fact × source matrix showing healthy/overdue/missing/unavailable
   states, and ensure the demo flow (create → run → inspect) is self-evident.
3. Publish and show the completed use case before broadening integrations,
   comparison behavior, or platform infrastructure.
4. Add Agent operation only after the deterministic Application works manually
   through the same Application services.
5. Start another Application only when it passes the standalone-value and
   bounded-portfolio tests.

Before adding platform infrastructure, identify the current Application proof
or strongly supported customer outcome that requires it. Portfolio-led does not
mean building the hypothetical full platform.

## Current implementation state

**Package model:** Tools, Connectors, and Integrations are independently
compiled OTP applications registered through the platform's bundle registry at
startup. The platform depends only on their SDKs. `scripts/dev.ps1` compiles
all packages and starts the platform with them source-linked.

**Tools** (`tools/`): `pdf_text` is the reference single-operation tool
(pdftotext via `System.cmd`). `web_browser` is the reference multi-operation
tool — headless Chromium via Playwright, exposing ten operations (screenshot,
pdf, accessibility, html, dom_snapshot, inspect_links, inspect_metadata,
console_errors, network_requests, execute_script). Each tool ships a
`tool.json` manifest, implements `Contexla.Tools.Sdk.Tool`, and runs its own
Oban worker queue. Applications invoke tools through
`Contexla.Applications.Sdk.Runtime` using persisted invocation IDs and Oban
polling.

**Connectors** (`connectors/`): http, webhook, and storage connectors are
independently compiled OTP apps. Each implements `Contexla.Connectors.Sdk`.

**Applications** (`applications/`): Content Integrity Monitor, Uptime Monitor,
Content Feeder, and Website Health are the active portfolio applications.
Each owns its PostgreSQL schema, migrations, workers, processors, UI surfaces,
and Oban queues. Content Integrity Monitor is the current primary portfolio
proof: it owns Monitors, Sources, Facts, Runs, Observations, Issues, and
Evidence; exact JSON/HTML extraction processors; and a development-only
synthetic content chain covering overdue, pending, missing, healthy, and
unavailable modes.

**AI workspace:** The platform shell includes a Contexla Agent workspace with
Chat and Activity views. It currently shows only an honest unconfigured state;
no AI provider, Session persistence, tool execution, or approval runtime is
implemented. Agent Sessions are separate from authoritative Application Runs
and Tool Invocations.

**Intelligence providers** (`intelligence/providers/`): Each provider is an
independently compiled OTP app implementing `Contexla.Intelligence.Providers.Sdk.Provider`
— `provider_key/0`, `models/0`, `complete/2`, and `stream/3`. Providers are
registered in config (not via env var):

```elixir
config :contexla,
  intelligence_providers: [
    Contexla.Intelligence.Providers.Ollama.Provider,
    Contexla.Intelligence.Providers.Anthropic.Provider
  ]
```

The first entry is the default provider. Anthropic requires `ANTHROPIC_API_KEY`
(or `config :contexla_intelligence_provider_anthropic, api_key: "..."`). Ollama
requires a local server at `http://localhost:11434`. The message format follows
the Anthropic content block model; see the SDK `@moduledoc` for the full
contract.

**Operations Console:** Administrators have a read-only console showing
readiness, registered package state, recent Operation Invocations, Oban job
metadata, and lifecycle audit events. Payloads, job arguments, secrets,
Artifact contents, and exception text are intentionally excluded. Administrators
can download a checksummed support bundle; the operations failure drill must
continue to prove that private markers cannot enter any bundle entry.

**Module namespaces:** `Contexla.Platform.*` for the platform,
`Contexla.Applications.*` for Applications, `Contexla.Connectors.*` for
Connectors, `Contexla.Tools.*` for Tools, `Contexla.Integrations.*` for
Integrations, `Contexla.Intelligence.*` for AI providers. The former
`Contexla.*` and `Contexla.Web.*` namespaces have been removed.

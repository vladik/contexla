# Working on Contexla

This repository is being developed proof by proof. Preserve the product
boundaries below when planning or changing it.

## Before making changes

1. Read the applicable AGENTS.md files (root, then any directory-specific).
2. Read `README.md` and the relevant docs in `docs/` for the area being changed.
3. Read any approved implementation plan in `docs/plans/` for the current task.
4. Check Git status and preserve unrelated user changes.
5. Review affected code and callers before implementation.
6. If the approved plan and existing architecture conflict, request clarification
   rather than silently choosing a direction.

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
Complete independent business use case?           -> Application
Configured use of an Application?                 -> Application Instance
Native component in/near external system?         -> Connector
Low-level external communication?                 -> Client
Implements an Application-facing external-system contract? -> Adapter
Bounded executable unit with its own schema/runtime? -> Tool
Infrastructure needed by many Applications?       -> Core/Runtime
```

**Tool** is the formal reusable executable extension concept (ADR 0024).
Capability, Processor, and Capability Binding are superseded terms; do not
introduce them. Adapters may be reusable across Applications only when their
contract is truly shared.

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
- Applications own their domain services and Workers (Oban.Worker). Workers use
  namespaced queue names provisioned at startup by the platform registry; each
  application's queues are isolated and never shared.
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

## Development and review workflow

Follow these steps for every implementation task:

1. **Plan before coding.** Follow the approved implementation plan and
   acceptance criteria in `docs/plans/`. Review all affected files and their
   callers before writing any code.
2. **Preserve existing behavior.** Do not change unrelated behavior, add
   unrelated dependencies, or introduce unnecessary abstractions. Three similar
   lines are better than a premature abstraction.
3. **Fix root causes.** Treat individual symptoms as signals pointing to an
   underlying problem. Fix the root cause rather than patching each symptom
   separately.
4. **Write focused tests.** Add regression tests for critical behavior,
   including failure paths, boundary conditions, and actual execution boundaries
   that the existing test suite does not already cover. Tests must reflect real
   behavior, not mocked approximations of it.
5. **Verify before reporting.** Run `mix compile` and the relevant test suite
   (`mix test`) against the changed modules. Fix compilation errors and
   regressions introduced by the change. Report pre-existing failures that
   existed before the change rather than fixing them; note them in the
   completion report as pre-existing. If the approved plan explicitly defers
   operational verification, say so rather than skipping it silently. Never
   claim a test passed without running it.
6. **Commit logically.** Make small, reversible commits with messages that
   explain why the change was made, not just what changed. Separate
   documentation changes from implementation changes.
7. **Distinguish completion from deployment.** Completing implementation is not
   the same as operational verification. State clearly what has been
   implemented, what tests were run, and what has not been verified in
   production.
8. **Request clarification when blocked.** Only pause to ask when a material
   architectural or business decision remains unresolved and cannot be
   answered by reading the existing code or documentation.

## Completion report

After finishing a task, provide a concise report containing:

- **Starting and final commits** — commit SHAs before and after the change.
- **Completed plan items** — which acceptance criteria are satisfied.
- **Outstanding items** — anything deferred, blocked, or not yet attempted.
- **Changed contracts and migrations** — public function signatures, SDK
  callbacks, database migrations, or inter-package protocols that changed.
- **Tests executed and results** — exact test commands run and their outcomes
  (pass count, failures). Do not summarize without running.
- **Known limitations and deferred verification** — what remains unverified and
  why (e.g., requires a running database, production environment, or manual
  test).

## Documentation ownership

| Location | Purpose |
|---|---|
| `AGENTS.md` | Repository-wide architecture and development rules |
| `platform/AGENTS.md` | Platform-specific implementation conventions |
| `docs/architecture/` | Authoritative architectural contracts |
| `docs/decisions/` | Consequential architectural decisions (ADRs) |
| `docs/plans/` | Approved implementation plans |
| Automated tests | Executable evidence of correctness |

Reference existing documents instead of duplicating their contents. Update the
relevant documentation when changing a product boundary or public contract.
Record consequential, hard-to-reverse decisions as ADRs under `docs/decisions/`.

## Documentation rules

- Update the relevant documentation when changing a product boundary or public
  contract.
- Record consequential, hard-to-reverse architecture decisions as ADRs under
  `docs/decisions/`.
- Mark hypotheses as hypotheses. Do not present an unvalidated market claim as a
  settled requirement.
- Keep terminology consistent with `docs/architecture/concepts.md`.

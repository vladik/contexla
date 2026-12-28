# Contexla — Views Implementation Plan

**Status:** Complete · **Date:** December 28, 2026 · **Final commit:** Phase 4 (see git log)  
**First vertical:** Website Health  
**Delivery:** Four implementation phases; consolidated acceptance review.

## 1. Objective and business purpose

Introduce a platform-wide Views domain that lets administrators and operators present application data to different audiences without exposing operational UI.

Contexla already provides independently useful Applications with their own business data, operations and Surfaces. Views extend them into presentation products: a customer-facing status page, a management health dashboard, a marketing content-integrity dashboard or, in future, a production dashboard for a manufacturing plant.

One Application Instance can support multiple named Views with independent settings, filters, URLs and access. This helps Contexla serve enterprise clients with reusable applications and business-facing interfaces, without duplicating monitoring infrastructure or building a new frontend for every engagement.

The goal is not a generic dashboard builder or BI platform.

## 2. Architecture and terminology

| Concept | Meaning |
| --- | --- |
| Application | Independently useful business product. |
| Application Instance | Configured use of an Application, owning its operational data. |
| Surface | Application-provided operational UI for setup, management and troubleshooting. |
| View | Configured presentation of an Application Instance's data. |
| ViewDefinition | Internal SDK structure describing an application-provided View. |
| Published / Unpublished | Publication state of a configured View. |

The manifest property is **views**. Navigation is **Views**. The create screen asks users to select an available View. ViewDefinition is internal only. No Template, Variant, View Type, View Instance or separate dashboard concept.

```text
Application package
  application.json
    surfaces[]   -> existing operational UI
    operations   -> existing application work
    views[]      -> trusted presentation definitions

Application Instance
    owns business data, configuration, runs and results
         |
         | read-only, instance-scoped data
         v
Configured Views (platform-owned records)
    |-- Corporate Website Status
    |-- Internal Website Status
    +-- Marketing Health Dashboard
         |
         v
Platform-managed URL, access and publication
```

- Preserve the existing Surface contract, routes and operational UI framework.
- Applications own their available Views, settings, validation, domain queries and visual presentation.
- Platform owns configured View records, management, routing, authorization, publication, layout and audit events.
- A View reads existing Application data. It does not own a duplicate business database or schedule work.
- Views are optional. Applications without Views remain unaffected.
- Existing PostgreSQL, runtime topology, UI Kit/Layout and release packaging are sufficient. No new OTP application, supervisor, queue, storage provider, dashboard engine or mandatory service.
- No additional changes to the frozen Secrets, Artifacts, Setup, Browsing, Connections or Tools domains are required.

## 3. User experience and access

### Management

Add a top-level **Views** section. The list shows name, application instance, application-provided View label, publication status, access and URL.

Create flow:

1. Click **Create View**.
2. Select an Application Instance that offers Views.
3. Select a View, e.g. Status Page or Health Dashboard.
4. Set a name, URL slug and access; configure application-provided settings.
5. Save unpublished, preview and publish when ready.

Discover eligible instances through the existing authorized Application Instance listing and BundleRegistry: collect installed Application IDs with non-empty views lists, filter eligible instances against those IDs, and resolve the selected instance's available Views from its registered definition. Use in-memory filtering or a database filter by the registered IDs, as appropriate. Recheck eligibility on submission. Do not persist a has_views flag or create a second discovery mechanism.

An optional shortcut from an Application's operational UI opens the same flow with the instance preselected. Do not add mandatory View-related Surfaces to every Application.

Manage existing Views: edit, preview, publish, unpublish, duplicate, delete and copy URL. Duplication copies settings into a new unpublished record with a unique slug.

| Saved View | Based on | Configuration | Access |
| --- | --- | --- | --- |
| Corporate Website Status | Status Page | Three public websites | Public |
| Internal Website Status | Status Page | Websites used by IT | Authenticated |
| Marketing Health | Health Dashboard | Marketing websites, 7 days | Authenticated |
| Executive Health | Health Dashboard | Selected websites, 30 days | Authenticated |

These are four configurations, not four implementations or four Application Instances.

### Initial access and publication policy

Reuse existing Identity roles. Do not introduce Viewer roles or a new permissions model.

| Action | Administrator | Operator | Anonymous |
| --- | --- | --- | --- |
| List and preview permitted Views | Yes | Yes | No |
| Create/duplicate and edit unpublished Views | Yes | Yes | No |
| Publish/unpublish; delete | Yes | No | No |
| Read a published authenticated View | Yes | Yes | No |
| Read a published public View | Yes | Yes | Yes |

All authenticated actions use existing instance-access semantics and enforce active-user status and password-change requirements. Authenticated Views do not yet provide per-client isolation or restricted viewer-only accounts.

Safe defaults:

- New Views are unpublished and authenticated. Duplicates also start unpublished and authenticated.
- A definition must explicitly opt into anonymous/public access; default false.
- Public means anyone able to reach the URL, not an unlisted or private share link.
- Published settings cannot be edited in place in v1. Unpublish, edit, preview, republish. This avoids accidental changes to public disclosure and avoids a revision-management subsystem. Display the Published state, make settings read-only, and explain: "Unpublish this View before editing its settings." Operators cannot unpublish; show the need for an administrator where appropriate.
- Publication requires an explicit admin action and server-side validation. Saving does not publish.
- Unpublish immediately stops serving audience data on subsequent requests; already observed or downloaded information cannot be recalled.
- Publication does not automatically expose a self-hosted installation to the internet. Network/TLS/reverse-proxy decisions remain with the deploying organization.

## Phase 1 — Application SDK and manifest integration

### 1.1 Extend existing application contracts

Relevant existing files: applications/sdk/lib/{surface,definition,manifest,validator}.ex; platform/lib/bundle_registry.ex and its Store.

Add:

- `Contexla.Applications.Sdk.ViewDefinition` in applications/sdk/lib/view_definition.ex.
- Optional `views: []` to the existing Application Definition struct/type.
- Parsing of optional views from application.json through the existing compile-time manifest mechanism.
- Validate non-empty stable string IDs, labels, module references and public-access flag; reject duplicate IDs within each Application.
- Validate implementation modules and required callbacks when validating an application package.
- Registry lookup by application ID and view definition ID. Reuse Application definition storage, not another registry or a definitions database table.

Example Website Health manifest addition:

```json
{
  "views": [
    {
      "id": "status_page",
      "label": "Status Page",
      "description": "Display selected website health status.",
      "module": "Contexla.Applications.WebsiteHealth.Web.Views.StatusPage",
      "allowPublic": true
    },
    {
      "id": "health_dashboard",
      "label": "Health Dashboard",
      "description": "Review health metrics and trends.",
      "module": "Contexla.Applications.WebsiteHealth.Web.Views.HealthDashboard",
      "allowPublic": false
    }
  ]
}
```

This supplements, not replaces, the existing manifest. Resolve implementation modules only from trusted installed package code, never from a submitted field, URL or persisted View. Do not convert request/database strings into new atoms.

Existing manifests without views continue to parse, validate, install and run. No change to mandatory Surface validation or manifest version needed for an optional additive field.

### 1.2 Minimal application-provided presentation contract

Use one small contract documented by ViewDefinition. Do not introduce a renderer registry, dynamic LiveView per definition, widget framework or generic JSON form language.

Proposed callbacks (names may follow existing SDK conventions; preserve responsibilities):

```elixir
settings_data(instance_id, config)
# -> {:ok, data} | {:error, reason}

validate_config(instance_id, config, access_mode)
# -> {:ok, normalized_config} | {:error, reason}

settings(assigns)
# -> Phoenix function component for application-specific fields

load_data(instance_id, config, access_mode)
# -> {:ok, presentation_data} | {:error, reason}

render(assigns)
# -> Phoenix function component for read-only presentation
```

- Platform authorizes the owning instance first. App receives trusted instance ID, normalized config and audience mode. No unrestricted system actor or entire instance configuration passed to presentation.
- Platform owns the surrounding form, generic fields and submission. App supplies the settings fields/data; application-specific form values live under config.
- `settings_data/2` is used only in the authorized configuration lifecycle (e.g. to load the list of monitors belonging to the selected instance). Call it when opening/configuring the form or when its relevant inputs change, not every component render. If no option data is needed, return `{:ok, %{}}`. `settings/1` renders from supplied assigns; do not put database queries inside it.
- `validate_config/3` performs full configuration validation and normalization on create, update and publish: reject unexpected keys, invalid ranges, disallowed access modes and resources outside the owning instance.
- `load_data/3` is exclusively for read-only audience presentation. Check configuration compatibility, required keys, bounded values and current resource ownership/existence as part of the scoped data-loading queries. For selected monitor IDs, use a bounded instance-scoped lookup and verify that all requested IDs were found. Do not rerun the full configuration workflow, load management options or add another validation callback on reads. Fail closed if saved configuration is no longer compatible.
- `load_data/3` returns explicit audience-appropriate projections, not Ecto structs, raw evidence or unrestricted connection/application data. `render/1` renders from supplied assigns without querying the database.
- Settings data is never included in audience rendering. Preview always uses the saved View's `access_mode` (including before publication), not the previewing user's role or an access mode from the request. Public-capable does not mean public: an authenticated Status Page preview uses authenticated mode, and a View saved as public uses public mode. Save validated settings before previewing. Preview must enforce the definition's audience restrictions and use exactly the same projection as the audience URL.
- App renders normal Phoenix HEEx components. Reuse existing shared UI packages. Preserve dependency direction: Applications depend on SDK/shared UI, not on platform.
- No new PlatformServices/Runtime CRUD callbacks solely to mirror Views. Platform calls trusted definitions through existing registry. Add further SDK functionality only for a concrete Application need.

### Acceptance

- [x] Manifests without views work unchanged.
- [x] Registry discovers valid definitions; invalid and duplicate definitions rejected.
- [x] Same definition ID in different Applications resolves correctly.
- [x] Instance discovery uses BundleRegistry; settings option loading and audience data loading remain separate.
- [x] Five callbacks only, with rendering components free of database queries.
- [x] Public access defaults false; no request-controlled module or dynamic atom creation.
- [x] Existing Surface/Operation tests pass.

## Phase 2 — Platform Views domain, management and rendering

### 2.1 Domain structure and persistence

Follow existing facade/context/schema conventions:

```text
platform/lib/
  views.ex
  views/
    view.ex
    store.ex
  web/
    live/views/
      index_live.ex
      settings_live.ex
    controllers/
      view_controller.ex
```

One migration, one table: views.

| Column | Purpose |
| --- | --- |
| id (UUID) | Configured View identity. |
| application_instance_id (UUID, FK) | Required direct owner; one Application Instance per View. |
| view_definition_id (string) | Stable ID from that instance's installed application manifest. |
| name (string) | User-facing title. |
| slug (string) | Unique URL name, normalized and validated. |
| config (JSONB) | Validated application-specific settings. |
| access_mode (Ecto.Enum) | :authenticated or :public; default :authenticated. |
| published_at (UTC timestamp, nullable) | Null = unpublished; non-null = published. |
| timestamps | Existing repository convention. |

Unique DB constraint on slug; index on application_instance_id. Use existing UUID, timestamp and changeset conventions. Slugs are lowercase URL-safe ASCII with conservative length bounds and no nested paths. Require name, slug, valid config. The instance and definition references are fixed for a saved View; create another View to change them.

Direct instance FK is appropriate: unlike generic Artifacts/Secrets resources, a View presents precisely one Application Instance. No polymorphic ownership or additional resource registry. Use resource_type = "view" for existing AuditLog integration.

Do not add a denormalized application_id to views. Resolve application_id from the referenced Application Instance and use it with view_definition_id for registry lookup. The instance must be read anyway to enforce status and access. Keep one source of truth; a join or existing instance lookup is sufficient.

Follow the existing Ecto.Enum pattern for access_mode:

```elixir
field :access_mode, Ecto.Enum,
  values: [:authenticated, :public],
  default: :authenticated
```

Persist as a non-null column with authenticated default. Invalid values are rejected by the changeset and domain; the enum is not a substitute for checking whether a definition permits public access.

Deletion: use FK restrict and explicit View management for physical instance deletion. Archived instances, missing instances or uninstalled definitions must make their audience Views unavailable. Preserve configured records rather than silently substitute another implementation. Publish only from active instances; do not activate an instance as a side effect of View creation. Verify existing activation/archive behavior when wiring this gate.

### 2.2 Domain functions and security

Views facade covers list/get, create/update, duplicate, publish/unpublish, delete, preview and published lookup. Keep authorization in the domain, not only the UI.

- Authorize management using existing UserContext and role checks, including current user validity. Require admin for publish, unpublish and delete.
- Resolve definition from the owning instance's current trusted installed Application. Missing definitions or incompatible configuration fail closed; never silently substitute a different View.
- Perform full configuration validation on create/update/publish. On audience reads and preview, perform only lightweight compatibility and ownership/existence validation inside load_data, as specified in Phase 1. Missing, removed or foreign resources must never fall back to broader scope.
- Serialize competing mutations of the same View with a short Repo.transaction and a row lock (SELECT FOR UPDATE). Load the current View inside the transaction; never trust a previously loaded LiveView struct to determine publication state. Recheck authorization and mutation eligibility against that row. Update requires published_at to be null and returns `{:error, :already_published}` if publication occurred before the save. Publish validates the actual locked, current configuration and definition, then sets published_at in the same transaction. Unpublish and delete follow the same row-level serialization. Audit writes participate in the transaction. No separate locking service, revision table or concurrency infrastructure.
- Audit create/edit/duplicate/publish/unpublish/delete through existing AuditLog transactional patterns. Do not log arbitrary config or presentation data.
- Explicit audience lookup by slug. Anonymous reads require published + public + active instance + public-enabled definition. Authenticated reads require existing valid identity checks. Nil user is not a general system bypass.
- Audience instance lookup is read-only: avoid helpers that update the stored Application version during guest rendering.
- Return safe not-found/unavailable responses. Never expose module names, SQL errors, credentials, connection URLs or stack traces.
- Use private/no-store cache headers for audience and preview responses. Public presentation is noindex by default. Do not claim noindex makes data private.

### 2.3 Routing, management and presentation

```text
/views                  -> management list
/views/new              -> create
/views/:id/edit         -> settings
/views/:id/preview      -> authenticated preview
/v/:slug                -> audience presentation
```

- Management uses existing Phoenix LiveView and UI Kit/Layout components under the platform shell and role guards.
- In platform/lib/web/router.ex, keep /views, /views/new, /views/:id/edit and /views/:id/preview within the existing authenticated browser scope, with the appropriate management role checks. Management LiveViews use the existing authenticated live_session; the preview controller is an authenticated controller route.
- Declare GET /v/:slug in a separate scope of the same router, outside authenticated live_session blocks and outside pipelines requiring login or password-change completion globally. Reuse the existing browser pipeline, including session loading, optional current-user context and normal browser security headers.
- The audience controller delegates conditional authorization to the Views domain on every request. A published public View may render for a guest only if the owning instance is active and its definition allows public access. A published authenticated View requires a valid current user, existing password-change completion and instance-access checks. Unauthorized requests must not load or render presentation data. A missing user is never an implicit system context.
- Reuse existing identity and authorization helpers; do not create another authentication mechanism, router or session type.
- One generic audience controller renders trusted function components using the existing web stack. Explicit presentation layout, including for authenticated readers: no admin sidebar, agent, operations, setup or instance navigation.
- Server-rendered read-only HTML in v1. Refresh retrieves current recorded data. Manual refresh is sufficient initially; optional bounded wallboard refresh can use the same authorized GET path if necessary. No new socket protocol or polling worker.
- Preview shares renderer and projections, but uses management authorization instead of requiring publication. No anonymous previews. Preview loads the saved access_mode and applies the same audience restrictions as published rendering; a previewing administrator is not given a broader data projection.
- Published View settings are visibly read-only. Disable editing/saving, explain that an administrator must unpublish before changes, and show a meaningful error if a concurrent publication causes a save to be rejected.
- Clear empty, unavailable and stale-data states. Requests do not trigger checks, external integration calls, crawls or jobs.
- No generic query endpoint. Saved filters constrain all reads. Visitor-supplied URL parameters cannot expand scope.
- No public Artifact download in v1. Private evidence stays in operational UI. Future published evidence requires a specific View-scoped access path, not relaxing global Artifact permissions.

### Acceptance

- [x] Multiple saved Views can use one definition with independent names/settings/URLs.
- [x] Apps without Views unchanged; unavailable definitions handled safely.
- [x] Management roles enforced at UI and backend.
- [x] Route tests exercise the actual router and pipelines: anonymous requests reach published public audience Views without a login redirect; anonymous/private requests are denied access to data; valid authenticated readers can open authenticated Views. Unpublished Views, archived instances and missing definitions are unavailable. Deactivated accounts and incomplete password-change requirements cannot authorize authenticated Views.
- [x] All management and preview routes remain behind the existing authentication guards. Audience rendering never makes management endpoints guest-accessible; no authentication pipeline inadvertently intercepts legitimate anonymous public GET requests.
- [x] Slug uniqueness, public opt-in, config validation and instance scope enforced even for direct requests bypassing UI.
- [x] Audit, publish/edit concurrency and unpublish verified: a stale draft save cannot alter a published View, and publish validates the current locked settings.
- [x] Published settings are visibly read-only with clear unpublish instructions and a meaningful concurrent-save error.
- [x] Public preview uses the exact saved public projection even for administrators; authenticated preview uses the saved authenticated projection. Unsaved form or request parameters cannot change preview scope.
- [x] Read validation is bounded, does not load settings options, and fails closed on deleted/foreign resources.
- [x] Audience layout contains no operational navigation or actions.

## Phase 3 — Website Health: first vertical and UI separation

### 3.1 Refactor presentation out of operational surfaces

Existing Website Health UI is largely assembled in applications/website_health/lib/web/monitor_dashboard_live.ex. Its load_state combines Monitors, Pages, Runs, HealthIssues and Reports; the LiveView contains both reporting calculations and many mutation handlers.

Keep existing operational surfaces and routes:

- **Monitors:** listing, creation and concise state overview.
- **Monitor:** summary, page configuration, schedules, assertions, identity/browser/location settings, issue investigation and manual runs.
- **Runs / Monitor Runs:** execution history, technical diagnostics, evidence and screenshot/download access.
- **Configuration:** operational settings.

Extract calculations from MonitorDashboardLive into the existing Reports domain only when a new View needs that calculation or both a Surface and a View share it. Prefer existing Reports functions where sufficient. Being testable in isolation is not by itself a reason to move operational-only calculations. Leave unrelated operational code in place. Extract shared presentation components only where actually reused. No second reporting framework.

Use existing HealthSlots, HealthIssues, CheckResults, health state and run history. Do not calculate alternative health verdicts or change existing availability/outage definitions during UI refactoring. Keep unknown/stale and infrastructure failure separate from website failure. Do not average percentages or sum overlapping outages and label them overall availability/downtime.

Retain the concise summary operators need for diagnosis. Move detailed audience-oriented metrics, trends and presentation to Views. Remove redundant reporting sections only after replacements work. Do not copy the entire operational dashboard or remove existing routes, events, evidence links and functionality.

### 3.2 Website Health — Status Page

Implement under applications/website_health/lib/web/views/status_page.ex and its component/template as needed. Declare in application.json.

Purpose: internal or customer-facing overview of explicitly selected websites/services.

Settings:
- One or more monitor IDs from the owning instance; require explicit selection.
- Per-monitor display labels suitable for the audience. Public labels required; no fallback to internal names/URLs for public.
- Bounded recent reporting period (e.g. 24 hours or 7 days), when used for displayed metrics.

Presentation:
- View title, current overall health summary, selected monitor labels and current status.
- Latest observation/update time. Distinguish no data, unknown/stale, confirmed degradation and failure.
- Per-monitor availability and compact recent history where existing data supports it. No invented healthy history or uptime.
- Responsive, accessible, minimal audience layout.

Public-safe projection only: display labels, supported health states, selected numerical metrics and timestamps. Exclude private URLs, backend identities, internal locations, rule expressions, raw issues, raw HTML, request headers, evidence paths, credentials and stack traces.

Status Page supports public or authenticated access. Public still requires explicit admin publication.

### 3.3 Website Health — Health Dashboard

Implement under applications/website_health/lib/web/views/health_dashboard.ex and its component/template as needed. Declare in application.json.

Purpose: read-only dashboard for IT, marketing, management or other internal audiences.

Settings:
- Explicit selection of monitors within the owning instance.
- Bounded reporting period (24 hours, 7 days, 30 days).
- Display labels if useful. No custom widget designer.

Presentation:
- Current health state and failing/degraded-page counts.
- Per-monitor availability and outage duration.
- Health and response-time trends based on recorded results, with units/time ranges.
- Existing content/browser indicators: network and JS errors, affected pages with broken images/documents, content-change findings where checks provide the data.
- Last observation and clear no-data states.

Authenticated only in v1. No raw credentials/evidence or mutation controls; advanced diagnostics stay in operational Surfaces. Reuse Reports functions and components.

### 3.4 Correctness and scope

For both Views:

- Validate monitor UUIDs and ownership using existing Website Health functions (e.g. Monitors.get(monitor_id, instance_id)) before querying results.
- Bound reporting windows, monitor selection and output size; limit recent history queries. Avoid unbounded result sets and needless per-page queries.
- Read persisted observations, without triggering new monitoring work.
- Deleted or foreign configured resources fail closed with a safe unavailable/configuration message. Never fall back to selecting all monitors.
- Test explicit audience projections separately from operational structs and HTML rendering, including sensitive values seeded in the underlying evidence.

### Acceptance

- [x] StatusPage and HealthDashboard declared in application.json with correct allowPublic values.
- [x] All five ViewDefinition callbacks implemented in both modules.
- [x] StatusPage allows public access; HealthDashboard declared allowPublic: false.
- [x] Public mode uses public_labels; authenticated mode uses monitor names.
- [x] load_data fails closed (monitors_unavailable) when any saved monitor ID is gone or foreign.
- [x] Shared reporting functions (compact_history, avg_response_ms, failing_page_count) added to Reports.
- [x] Healthy, degraded, failed, unknown states rendered; no-data state shown.
- [x] Settings inputs named under config[...] for form submission.
- [x] Regression tests cover config validation logic, projection safety, rendering states.
- [ ] End-to-end: create two Status Pages and a Health Dashboard on a live instance (operational verification, deferred).
- [ ] Metrics on live data verified to match Reports definitions for same monitor/period (deferred).
- [ ] No loss of operational surfaces verified on a live installation (deferred).

## Phase 4 — Consolidated acceptance, documentation and closeout ✓ Complete

Complete implementation and automated verification. Do not add new phases or expand scope in response to optional improvements.

### Automated verification

- SDK tests for manifest/definition/validator additions.
- Platform domain, authorization and controller/LiveView tests for lifecycle, access, separate settings, isolation and missing/removed resources.
- Website Health View tests and regression tests for extracted reporting calculations.
- At least one cross-layer automated test: manifest registration -> create configured View -> publish -> render fixture observations -> deny unauthorized access -> unpublish -> deny audience access.
- Existing Applications without Views, Surface routing and existing Artifact access remain valid.
- Run mix format checks, compile with warnings-as-errors and relevant SDK/platform/Website Health tests using repository toolchain.
- Keep existing CI package matrix aligned. No new service required for Views.

### Documentation

- ADR in docs/decisions/ (next available number): SDK definitions vs platform configurations, rendering, publication and security.
- Update architecture concepts/glossary and Application SDK README, including one manifest and implementation example.
- Document Views management, access, publication, public-data disclosure and networking limitations.
- Document Website Health Views and where operators still find settings, runs and evidence.
- Record phase checklist completion and exact verification commands/results.

### Completion rule

Close the implementation after all mandatory items and automated tests are complete. Later manual demonstration on a disposable installation and client-specific deployment/access review are operational release gates, not new implementation phases. Report pending operational verification honestly.

Provide one consolidated completion report: commit range, implemented features, files/migrations, tests run and pass/fail counts, known limitations and outstanding operational verification. No unrelated refactoring of Secrets, Artifacts, Setup or other infrastructure.

## Explicitly deferred

- Drag-and-drop dashboard builder, widgets, arbitrary SQL/query DSL, generic template language.
- Cross-Application composite Views, multiple-instance aggregation, multi-tenant/client ACLs and separate Viewer accounts/roles.
- Unlisted links, access tokens/passwords, embedding, custom domains, expanded SSO and white-label theme builder.
- View revisions, scheduled reports/PDF exports, subscriptions, materialized reports and new caching infrastructure.
- Public evidence/Artifact access, public incident editing and on-call management.
- Agent-generated rendering code, autonomous publication, new agent/MCP/REST operations for Views.
- New business Applications beyond Website Health as part of this implementation.

These are possible future commercial extensions, not acceptance requirements.

## Implementation guidance and review baseline

This plan is based on the earlier static Contexla review of the SDK manifest/definition/surface contracts, BundleRegistry, Application instance contexts, router/root-shell layout and Website Health MonitorDashboardLive/Reports. The inspected snapshot was 0a709c9; later user-reported Artifacts/Setup and cleanup commits through 3eaa615 form the stated baseline. Verify exact paths, helpers and instance lifecycle against current main before implementing. This plan is not a fresh validation of current main or an executed test report.

Read the current root and relevant package AGENTS.md before editing. Reuse existing patterns, naming and dependencies. Contexla has not been deployed to production according to the earlier implementation context. Views are new and require no legacy-data backfill.

Initial scope decisions made in this plan:
- Existing admin/operator roles; admin-only publication/unpublication/deletion, operator draft configuration.
- Five SDK callbacks, distinct configuration option loading and audience data loading, and previews based on saved access_mode.
- One Views table with no redundant application_id or has_views flag; existing BundleRegistry for discovery.
- Full write-time validation, lightweight scoped read-time checks and row-level transactions for publication/mutation.
- Server-rendered audience pages first; LiveView retained for management and operational Surfaces.
- Explicit unpublish/edit/republish instead of storing revisions.
- Public-capable Status Page and authenticated Health Dashboard only.

These are initial implementation choices, not fundamental restrictions of the architecture.

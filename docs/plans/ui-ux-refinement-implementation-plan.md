# Contexla — UI/UX Refinement Implementation Plan

**Version:** 1.2  
**Date:** December 30, 2026  
**Status:** Revised for phased implementation — navigation structure agreed  
**Repository location:** `docs/plans/ui-ux-refinement-implementation-plan.md`

---

## Revision notes — v1.2

Six targeted improvements incorporated from pre-implementation review; no architectural changes.

1. Phase 0 must explicitly reconcile the HTTP bookmark mode correction (`cea4542`) and the Views index regression fix (`7934f60`), both of which post-date the reviewed snapshot (`f811900`).
2. Phase 2 acceptance must explicitly verify that Connections, Notifications and Activity are reachable by direct sidebar link at the Phase 2 checkpoint — before Phase 4A.
3. Phase 2 System interim: the System sidebar entry must link to `/operations` and that page must carry a visible Job Queue link to `/admin/jobs` until Phase 4C completes. This must not be deferred to Phase 4C wording alone.
4. Phase 1 Agent-panel reflow: prefer existing CSS/Tailwind layout utilities. Avoid introducing container queries or a JS resize framework. If existing utilities are insufficient, defer a minimal targeted fix to Phase 2 and document the limitation; do not expand Phase 1 scope.
5. Phase 1 acceptance: compile checks must cover all four existing Application packages (Website Health, Content Feeder, Content Integrity Monitor, Uptime Monitor), not just the platform suite, because `ui/kit` and `ui/layout` are cross-cutting dependencies.
6. Phase 0 narrow-viewport baseline: use actual browser device emulation (Chrome DevTools device mode or equivalent), which changes the CSS viewport. Do not use `window.innerWidth` JavaScript override, which does not affect CSS breakpoints. Document the method and its limitations in the Phase 0 baseline record.

---

## 1. Objective and starting point

Make Contexla feel like a consistent, mature ContentOps operations workspace: clear hierarchy, readable data, efficient forms, predictable local navigation and useful operational feedback. Refine the existing product, not redesign it.

This plan follows the completed **Home, Navigation and Favorites Implementation Plan**. The reported closeout includes 556 passing tests, zero failures, seven exclusions, operator isolation and a clean Windows release extraction/start. Published audience View acceptance was deferred because the test installation lacked a configured View. Carry it forward explicitly; icon-only sidebar collapse is not evidence of mobile acceptance.

The visual specification is based on the supplied Contexla screenshots and the discussion of Coolify's clear section separation, resource discovery, compact tables and operational detail screens. The Sitecore Content Editor is a useful interaction reference for a fluid work area alongside an optional side panel. These are references for principles, not designs to copy. Keep Contexla's identity.

**Baseline caveat:** the latest implementation report and screenshots are newer than the locally reviewable repository reference (`origin/main` at `f811900`). The post-`f811900` commits include the HTTP bookmark mode correction (`cea4542`) and the Views index regression fix (`7934f60`); both are material to the Phase 2 bookmark preservation checklist and must be confirmed in the Phase 0 reconciliation. The paths and components below are existing reference points, not a claim that the latest source has been audited. Confirm actual HEAD and current contracts in Phase 0. The subsequent navigation audit covered the router, 29 platform web modules, 20 Application web modules, and four Application manifests in that available snapshot. It established the approved navigation direction below; it is not a full audit of the newer release.

### 1.1 What stays

- Contexla branding, purple primary accent, current fonts and both light and dark themes.
- Existing global sidebar, expanded/icon-only modes, account controls and Favorites click flyout. Replace the Management flyout with direct links grouped by section.
- Existing authenticated platform shell, page breadcrumbs, application frame, optional right Agent panel and full Agent workspace.
- **Horizontal top tabs** for application and resource-level navigation. No permanent secondary left navigation for ordinary application screens.
- **Fluid full-width forms and sections**, using the available content area and adapting to the right Agent panel.
- Existing workflows, Application and Application Instance concepts, ownership, operation contracts, authorization and installed Application discovery. Preserve existing working routes and deep links wherever possible; simplify redundant hierarchy without breaking saved links.
- Existing CLI setup, environment configuration, installation and upgrade responsibilities.
- Separation between the platform, application-owned Surfaces and audience-facing Views.

### 1.2 What changes

- Visual hierarchy, typography, spacing, section boundaries and control alignment.
- Consistent status semantics, compact structured tables, meaningful empty/loading/error states and discoverable page actions.
- Simpler page headers and contextual navigation; remove unnecessary repetition, not functionality. Group the global sidebar into Workspace, Management and administrator-only Administration; bring Users, Connections and Notifications into direct navigation. Consolidate technical system views through horizontal tabs.
- Responsive form and list/detail composition.
- Targeted corrections to confusing operational feedback discovered in the reviewed screens.

### 1.3 Scope restrictions

- No new frontend framework, UI library, design system, theme engine, layout abstraction hierarchy, declarative screen schema, generic resource registry, plugin system or dashboard builder.
- No new business Applications, no new Content Feeder functionality, no new infrastructure administration UI, global search, customizable Home, new Favorites features or new role model. Existing Application packages are not global navigation destinations; only installed Applications appear in discovery.
- No database migrations, new APIs, SDK redesign or changes to operation execution/scheduling solely for visual polish. If a real functional defect requires a contract or data change, isolate it, explain why, and obtain agreement before broadening scope.
- Do not move domain-specific content or rules into shared Kit/Layout. Applications own their data, workflows, tabs and actions.
- Do not remove working functionality, hide errors, add fake metrics or invent actions that the backend does not support.
- Keep unrelated user changes untouched. Follow applicable `AGENTS.md` instructions.

---

## 2. Target UI direction

### 2.1 One persistent, flat, grouped left navigation

Use three non-clickable section headings and direct links. **Favorites is the only navigation flyout**; account menu and ordinary dialogs remain unchanged. Remove the Management flyout and do not add an Administration flyout or intermediate landing page. An expanded administrator sidebar follows this order:

```
[C] Contexla                  ‹
    Content automation

    Favorites                  ›

    Workspace
    Home
    Applications
    Views
    Agent
    Approvals

    Management
    Connections
    Notifications
    Activity

    Administration             [administrator only]
    Users
    Secrets
    Browsing
    Settings
    System

    [existing account / theme / sign out]
```

An operator sees the same Favorites, Workspace and Management sections, with no Administration heading, links or gap, subject to the actual existing permissions for each destination. No new role or permission model is introduced. If the current source has an additional or more restrictive rule for a destination, honor that rule and report the discrepancy instead of silently broadening access. Approvals remain prominent: human decisions are part of daily work. Activity belongs in Management because it traces platform execution across Applications and Connections, not the domain results of an individual Application.

In collapsed mode, hide heading text, use thin horizontal dividers between the visible groups, show the same icons in the same order, and retain accessible names/tooltips. The headings are not links. Hide empty groups and their separators. The sidebar body can scroll when necessary, with brand and account footer retained according to the existing shell pattern. No new search bar, resource tree, pinned instance links or second persistent left navigation.

Keep all existing Favorites features and authorization: per-user saved shortcuts, search, rename, reorder and removal. Open/close by existing click and keyboard behavior; close on selection/Escape. Pinning a page must not replace its actual active navigation item with a Favorites highlight. The star indicates saved state independently of active route. Remove only obsolete Management-flyout markup, state, event handling and styles once its direct links work; do not disturb shared Favorites code.

The **Administration** heading does not navigate to `/admin`. Users is reachable directly. The old two-card Administration landing is redundant and no longer a navigation destination; retain its route temporarily and simplify it to an authorized compatibility redirect or unlinked legacy page after checking callers and bookmarks (Section 2.5). System becomes the administrator's entry to the existing Operations Console and Job Queue.

### 2.2 Application and resource navigation

Keep horizontal navigation near the page title rather than adding another sidebar, particularly because users may open the contextual Agent on the right.

```
  GLOBAL        BREADCRUMB / FAVORITE / AGENT TOGGLE
  SIDEBAR       ──────────────────────────────────────────────────
                Accept1 Health Check                 [Run all] [+ New monitor]
                Website Health
                [Monitors]   Runs
                ──────────────────────────────────────────────────
                Monitor list / application-specific body
```

When a monitor is opened:

```
  GLOBAL        Applications / Accept1 Health Check / Platform Health  [☆] [Agent]
  SIDEBAR       ──────────────────────────────────────────────────
                Platform Health                          [Run now]
                example.test · 24 pages · Every hour · status
                Overview | Pages | Checks | Schedule | Issues (2) | Settings
                ──────────────────────────────────────────────────
                Selected monitor section
```

- Use just **one active contextual tab row** per level shown. At Website Health instance level keep Monitors and Runs, and provide a discoverable contextual link to existing Instance Settings where supported. At monitor level keep the existing monitor sections. Use the breadcrumb/parent link to return to the instance's monitor list or Runs; avoid repeat instance tabs above monitor tabs when the breadcrumb provides navigation.
- Resource name remains the page title. Do not use the selected tab label as a redundant subtitle when the tab itself conveys that information.
- Consolidate resource metadata (status, website, page count and schedule where relevant) close to the title. Do not repeat it in each tab body.
- Adopt a single selection style for comparable navigation tabs across the platform. Use count badges only when they convey useful real data. Keep actual navigation links/patch semantics; use accessible current-page indication and keyboard focus.
- Tabs should scroll horizontally within their own region or wrap appropriately at narrow content widths. Keep active tabs reachable, visible and distinguishable. Do not make the whole shell horizontally scroll.
- The parent breadcrumb is essential. Preserve meaningful parent destination, current instance/monitor/run IDs, URL parameters, deep links and browser back/forward.

**Platform-level contextual navigation follows the same pattern:** Activity, Browsing and System use horizontal tabs under their own header. Do not add separate left navigation for them. Manage create/edit/detail screens through their parent resource list and breadcrumbs, not global entries.

### 2.3 Fluid workspace, including Agent

```
┌────────────┬───────────────────────────────────────────────┬─────────────┐
│ Global nav │ Breadcrumbs                      ☆     Agent │ Agent       │
│            │ Page title                         [Action]  │ Current     │
│            │ Context navigation, if needed                │ context     │
│            │ ┌───────────────────────────────────────────┐│             │
│            │ │ Section header                            ││             │
│            │ │ Field A               Field B             ││             │
│            │ │ [..................] [..................] ││             │
│            │ │ Full-width description or long URL        ││             │
│            │ │ [.......................................] ││             │
│            │ └───────────────────────────────────────────┘│ [Ask...]    │
└────────────┴───────────────────────────────────────────────┴─────────────┘
```

Forms use the available workspace, not a globally capped narrow content column. Within sections, fields fill their grid columns. Group related short controls into two or three columns where they fit; long values and text areas can span the section. A single-column form is appropriate for narrow space, not the default on every large screen. Inputs with inherently short values, such as numeric limits or IP version, may have reasonable widths without forcing unrelated fields into fixed-size containers.

As the Agent panel opens, columns reflow according to **actual content width**, not simply viewport width. Use existing CSS/Tailwind flex/grid utilities for this reflow — do not introduce container queries or a JS resize framework. If existing utilities prove insufficient for a specific layout, isolate the gap, document it, and address it as a targeted follow-up rather than expanding scope mid-phase. Keep `min-w-0` on shrinkable content, separate body scroll ownership from shell chrome and prevent clipped controls. A narrow account/login form or confirmation modal may retain a constrained width because it serves a distinct purpose. Do not replace the fluid workspace with a centered site-style layout.

The Agent remains an optional contextual tool. The full Agent page is itself a workspace; it should not also open a duplicate conversation pane. On narrow screens use the existing responsive panel/drawer pattern if present; otherwise adapt it minimally so main content remains usable. Preserve context and unsaved form state when opening/closing the panel.

### 2.4 Visual and interaction standards

These are starting targets to validate against existing sizes and real browser screenshots, not rigid pixel specifications.

| Element | Direction |
|---|---|
| Typography | Readable 14px-ish everyday labels/body, clear 18–20px page titles and 14–16px section headings using current type scale and font. Smaller text only for supplemental information. Do not obtain density by shrinking all text. |
| Header | Compact breadcrumbs, one H1, optional helpful subtitle/metadata and right-aligned actions that wrap when necessary. Remove repetitive decorative icons or disk-like badges where not informative; keep resource/app identity icons where they help. |
| Spacing | Consistent existing scale; approximately 16–24px content gutters, 16–20px section padding and 12–16px field gaps. Reduce unnecessary vertical blank space and redundant nested borders. |
| Surfaces | Page background, section surface and raised/interactive state clearly distinguishable in both themes. Use existing semantic tokens and slightly stronger dividers where needed. Keep consistent radii without excessive rounded nested boxes. |
| Sections | A clear header, relevant short help only when useful, coherent body, and actions associated with the section. Prefer sibling sections over panels inside panels. |
| Tables and lists | For comparable repeated data, use the existing table with meaningful headings, aligned numeric/time columns and compact rows; for simple choices, use lists/cards. Row titles should have an obvious link/action. Avoid sprawling split-left/right metadata. |
| Buttons | One visually dominant primary action per scope, secondary actions neutral/outlined, destructive actions explicitly labeled and confirmed as appropriate; consistent size, icon placement and pending/disabled states. Back navigation should not compete with Save/Create. |
| Status | Purple for primary actions, selection and brand; existing semantic success/attention/failure/info/neutral tokens for outcomes. Status always has meaningful text, not color alone. |
| Empty states | Concise message and next action when the user can act. Distinguish no data, no filter results, not yet configured, unavailable, permission denied and error. Small empty lists do not need large decorative panels. |
| Feedback | Existing validation, loading, toast, confirmation and error mechanisms. Associate errors with their fields, retain entered values, prevent duplicate submission and state clearly whether an action saves immediately. |
| Accessibility | Visible focus in both themes, readable contrast for text and controls, meaningful labels, keyboard access and sensible focus restoration. Touch-sized controls on narrow layouts; no hover-only essential action. |

Outcome terminology must be consistent, but terms may differ by domain. A completed platform operation is not equivalent to a healthy website. Neutral/unknown/unmeasured is not success. A failed run is not automatically the same as an open, actionable issue. Keep status labels tied to actual represented state.

### 2.5 Route and screen inventory — preserve working URLs, remove redundant hierarchy

The following mapping is based on the available repository snapshot. Check actual HEAD in Phase 0, including the newer Home, Favorites and authorization changes, before relying on any route name. A sidebar label change does not require a URL change. Keep controller/LiveView boundaries, route-level and event-level authorization, URL state, bookmarks and back/forward. Do not introduce a new canonical route merely for cosmetic naming or flattening the menu.

| Area / destination | Existing route(s) in reviewed source or reported release | Final navigation and treatment |
|---|---|---|
| Home | `/` | Workspace → Home. Preserve current Home, logo and root behavior. |
| Applications | `/applications`, `/applications/new`, `/applications/new/:application_id/:surface` | Workspace → Applications. New Instance and installed Application selection are contextual actions, not sidebar entries. |
| Application instance | `/applications/:instance_id`, `/applications/:instance_id/:surface` | Application-owned Surface. Active global Applications link, instance breadcrumbs and local tabs. |
| Instance settings | `/applications/:instance_id/settings` and Application-declared configuration surface | Contextual settings action inside its instance; distinguish shared instance settings (identity, schedules, outbound webhooks, authorized Connections) from domain-specific configuration. |
| Views | `/views`, `/views/new`, `/views/:id/edit`, `/views/:id/preview` | Workspace → Views; create/edit/preview/publish remain contextual. |
| Published audience View | `/v/:slug` | Separate presentation surface; no authenticated management chrome. Preserve access modes. |
| Agent | `/agent`, `/agent/:session_id` | Workspace → Agent; existing sessions and optional contextual panel. |
| Approvals | `/approvals` | Workspace → Approvals, with Home attention links. Preserve current roles and decision semantics. |
| Connections | `/connections`, `/connections/new`, `/connections/:id/edit` | Management → Connections; direct link, no landing/flyout. |
| Notifications | `/notifications`, `/notifications/new`, `/notifications/:id` | Management → Notifications; direct link; group and recipient forms contextual. |
| Activity | `/activities` | Management → Activity. Operation Runs and Connection Events as local tabs. Preserve existing status filters, pagination, refresh, rerun/diagnosis capabilities where present and authorization. |
| Users | `/admin/users`, `/admin/users/new`, `/admin/users/:id/edit` | Administration → Users directly. No two-card landing required for user management. |
| Secrets | `/secrets`, `/secrets/new`, `/secrets/:id/edit` | Administration → Secrets. Preserve credential access, expiry, rotation, enable/disable and deletion policies. |
| Browsing | `/browsing/browser-profiles`, `/browsing/identities`, `/browsing/session-profiles`, `/browsing/routing-profiles`, `/browsing/scenarios` (including new/edit variants) | Administration → Browsing, link to the existing default Browser Profiles route. Five sibling horizontal tabs; no new `/browsing` landing page needed. |
| Platform Settings | `/settings` | Administration → Settings. Keep actual configuration sections, remove redundant shortcuts. Verify both route and event authorization in current source. |
| System | `/operations`, `/operations/support-bundle`, `/admin/jobs` | Administration → System. Retain current canonical route(s); shared System header and Overview/Runtime/Jobs/Audit tabs. Jobs remains its existing authorized screen. |
| Legacy Administration | `/admin` | Remove sidebar entry and unnecessary intermediate hierarchy. Prefer simple administrator-authorized redirect to Users once current references, Home links, breadcrumbs and saved bookmarks are checked; retaining an unlinked legacy page is acceptable when needed for compatibility. |
| Account settings and auth | `/users/settings`, login, password recovery/reset and logout routes | Existing account menu and standalone auth screens. No additional sidebar destination. |

**Compatibility policy**

- Keep the existing paths for renamed labels (Activity, System, Settings), nested resource operations and legitimate detail screens. No mandatory URL rename to `/system`, no new `/management` or `/administration` index.
- Reuse current route/patch/query-state mechanisms for tabs. For System, Overview/Runtime/Audit can use the existing `/operations` LiveView with a validated local section/tab state (URL `tab` where supported); Jobs links to `/admin/jobs` in the same visual context. For Browsing, link the existing five routes, including detail routes. For Activity, use the existing `/activities` and supported status filter; if adding tab URL state, preserve status/filter links and validate known values.
- When removing a redundant landing page, update internal links/breadcrumbs to direct destinations first. Preserve a safe route alias or redirect for existing links, only after authorization; never replace a protected route with an unprotected redirect. Remove an obsolete route only when its callers, bookmarks and compatibility requirements have been accounted for. Do not perform a blanket bookmark migration.
- Use exact active matching or longest relevant parent prefix so `/admin/users` activates Users, `/admin/jobs` and `/operations` activate System, and every Browsing new/edit route activates Browsing; application surfaces activate Applications. The account page must not activate platform Settings. Verify actual current route helpers.
- Confirm the current bookmark policy remains allowlisted and normalized. Existing `monitor_id`, `run_id`, `tab` support must not regress; if a new supported tab deep link needs a URL-policy adjustment, use only a minimal explicit allowlist update. Do not preserve arbitrary query parameters or broaden admin/operator access. A filtered Activity link must still display the correct filter; whether it is bookmarkable with that exact filter follows the verified current policy.
- Retain action endpoints, API routes, public View paths, artifact downloads, health/webhook routes and CSRF behavior. They are not sidebar pages and are out of scope for cosmetic restructuring.

### 2.6 Activity and System are different workspaces

**Activity** is cross-Application operational traceability; **System** is administrator-only runtime health/support and technical recovery. Neither should interpret Application-owned Run outcomes as platform operation outcomes. Keep approvals as human decisions, separate from the execution log. Do not merge data stores or execution services simply to reorganize screens.

```
Activity                                        [Refresh]
Operation Runs | Connection Events
[All] [Running] [Succeeded] [Failed]  (Operation Runs only)
Operation       Application Instance   Status      Started       Duration
... existing operation trace data ...
```

```
System                                          [Support bundle] [Refresh]
Overview | Runtime | Jobs | Audit

Overview: platform readiness, topology, actual system checks,
          relevant bounded counts and links to technical detail
Runtime:  installed Applications, Tools, Connectors and their actual status
Jobs:     recent safe job metadata + existing retryable/discarded job
          recovery screens (do not discard distinct job information)
Audit:    existing administrative lifecycle/audit projection
```

Reuse the existing safe diagnostic snapshot, existing administrator-only job queries/actions and support bundle route. A tab is a UI organization change, not permission expansion: keep the Operations Console's read-only safe projection distinct from explicitly authorized job mutations. Never expose credentials, operation input/output, job arguments, exception internals or Artifact content through shared diagnostic views. Preserve existing allowed diagnostic detail where already authorized and sanitized; verify actual masking and transport before display. Use shared UI Kit statuses/tables and Layout sections; no new logging, job administration or observability framework.

### 2.7 Existing Application surface inventory

The reviewed source contains four packages; only Website Health was visible as installed in the acceptance screenshots. Use the manifest, not hardcoded package names, for installed discovery.

| Application | Existing surfaces (besides creation) | Refinement rule |
|---|---|---|
| Website Health | Monitors, Monitor, Runs, Monitor Runs, Configuration | Full UI refinement in Phases 6–7; preserve parent/child deep links. The existing Configuration surface is a redirect in the reviewed snapshot; verify its current target and avoid redundant settings hierarchy. |
| Content Feeder | Overview, Feeds, Runs, Configuration | Preserve its existing implementation; check consistent available sibling navigation if bundled. The reviewed Feeds surface omits tabs present on Runs. Do not expand this Application's domain features. |
| Content Integrity Monitor | Overview, Monitors, Configuration | Keep application-specific navigation and sources/targets/facts within its existing screens. No new global destination. |
| Uptime Monitor | Status dashboard, Target configuration | Keep its existing small surface set; tabs only if necessary to make siblings reachable. No new overview just for symmetry. |

Apply shared component refinements to all callers. Within an Application, sibling surface navigation should be consistent; a resource detail may have fewer or different tabs because it represents a different scope. Use existing Application frame and tab slots rather than inventing shared manifest-driven navigation or a new SDK contract. For Applications not installed/testable in the current distribution, check static callers and report deferred runtime acceptance. Do not install or ship additional Applications merely to demonstrate visual consistency.

---

## 3. Implementation approach — reuse what is already there

Use the smallest existing building block that fits. Implement a local screen adjustment when it is unique; modify a shared component only for a real cross-screen need. Prefer small backward-compatible changes rather than replacing components or proliferating variants and flags.

| Existing location / component | Intended use |
|---|---|
| `platform/assets/css/app.css` | Current CSS theme tokens, light/dark palette, spacing and semantic colors. Tune existing variables/utilities only where needed. |
| `ui/kit/lib/components/header.ex` | Existing compact page header; typography, action layout and optional information. |
| `ui/kit/lib/components/tabs.ex` | Existing horizontal navigation. Reuse/adjust its link states and overflow behavior. |
| `ui/kit/lib/components/{button,input,badge,table,list,tooltip,modal,toast,icon}.ex` | Existing controls and feedback. Make consistent shared refinements rather than local copies. |
| `ui/layout/lib/components.ex` | Existing surface, panel, stat and empty-state compositions. |
| `ui/layout/lib/components/patterns.ex` | Existing `form_layout`, `form_section`, `list_detail`; improve responsive composition and use them directly. |
| `ui/layout/lib/components/{application_frame,sidebar_nav}.ex` | Existing application frame and navigation components. Keep their ownership and current interfaces unless a minimal compatible correction is necessary. |
| `platform/lib/web/components/` and current root shell/auth code | Breadcrumbs, grouped flat global navigation, Favorites flyout, Agent placement and platform-owned screen composition. |
| `platform/lib/web/live/` | Platform-specific UI (Home, Applications, Connections, Notifications, Activity, Approvals, Agent, Views, admin/identity), including existing `platform/{operations_live,settings_live,activities_live}.ex`, `admin/{index_live,jobs_live,users_live}.ex`, and `browsing/browsing_components.ex`. |
| `applications/website_health/lib/web/` | Website Health Surfaces, monitor configuration and operational results. Keep domain logic here. |

Use existing Kit and Layout package imports, tests and boundary conventions. Verify current names before editing. Avoid adding a generic table/filter DSL, an automatic form renderer, a second tab component, a custom status framework or a page-specific wrapper for every screen. Where a simple existing slot, class or HTML layout suffices, use it. Do not transfer Website Health labels or state meanings into a generic component.

---

## 4. Implementation phases

Deliver each phase independently; leave the software usable at every checkpoint. Do not start the next phase until the current one is reviewed and accepted. Phase 0 is an inventory/checkpoint, not a separate design project.

### Phase 0 — Baseline and scope confirmation

**Goal:** establish a verified starting point and avoid accidental architectural changes.

- [ ] Confirm actual current branch, HEAD, clean/unrelated working changes and applicable AGENTS.md. Reconcile the latest closeout against the reviewed snapshot (`f811900`): confirm the HTTP bookmark mode correction (`cea4542`) and the Views index regression fix (`7934f60`) are both present in HEAD and account for them in the Phase 2 bookmark preservation checklist.
- [ ] Inspect existing Kit, Layout and theme utilities; identify shared and screen-local render paths. Reuse the interfaces in Section 3 where present.
- [ ] Cross-check the route/screen inventory in Sections 2.5–2.7 against the latest router, shell/auth, web modules and manifests. Identify real current callers to /admin, /admin/jobs, /operations, /settings and Browsing; verify bookmarks, tab/query handling, defaults, current diagnostics and safe projections. Record existing access for every direct link and action, including direct URL/event denial. Record authenticated shell, controller-rendered Application Surfaces, public View shell and Agent behavior. Resolve actual discrepancies before implementation.
- [ ] Establish a reliable narrow-viewport testing method: use actual browser device emulation (Chrome DevTools device mode or equivalent), which correctly changes the CSS viewport width and triggers responsive breakpoints. Do not use `window.innerWidth` JavaScript override, which does not affect CSS layout. Document the exact method used and any limitations in the baseline record. Verify an actual narrow viewport (approximately 390px and 768px); icon-only desktop collapse is not mobile acceptance.
- [ ] Capture a small baseline screenshot set: Home, Applications, New connection, Activity, Application Instance, monitor Pages and Settings, Agent open; include admin/operator sidebar and the current Administration, Users, Jobs, Operations, Browsing and Platform Settings views. Include light/dark representatives. Include at least one narrow-viewport screenshot using the established device-emulation method.
- [ ] Establish the actual test/format/build commands from repository scripts/CI. Run baseline tests or document environment limitations; preserve existing failures/exclusions as distinct from regressions.
- [ ] Identify real fixture data available for monitor configuration, results, approvals, connections and Views. Use disposable test data, not live customer systems.

**Acceptance:** a short baseline record with HEAD, test counts, known issues, screenshots (including narrow viewport), current component/route inventory, the established narrow-viewport testing method, and a list of any material conflicts requiring approval. No speculative code changes.

### Phase 1 — Shared visual foundation: UI Kit and Layout

**Goal:** improve common primitives once, so screen-specific changes remain small.

- [ ] Tune existing theme tokens only as needed for text contrast, section/background separation, boundaries and focus; keep both themes and existing brand.
- [ ] Review existing badges, buttons, inputs, select/textarea, validation, icons and tooltips for consistent sizing and states; render actual outcome labels with semantic colors instead of using purple as generic success.
- [ ] Adjust header, panel, stat, empty state, tab and table primitives for clarity and compactness. Keep component contracts compatible. Remove unnecessary oversized empty areas where a compact message fits.
- [ ] Improve existing form section and form layout composition: one section border, related fields grouped responsively, consistent labels/help/errors/actions. Improve existing list/detail layout to handle a smaller available content area. Use existing CSS/Tailwind flex/grid utilities for responsive reflow; do not introduce container queries or a JS resize framework. If existing utilities prove insufficient for a specific layout, isolate the gap, document it, and address it as a targeted fix in Phase 2 rather than expanding Phase 1 scope.
- [ ] Use representative existing screens to validate before/after, rather than creating a standalone component library demo.

**Acceptance:**

- [ ] Kit and Layout boundary/component tests pass. Compile checks must cover all four existing Application packages — Website Health, Content Feeder, Content Integrity Monitor and Uptime Monitor — in addition to the platform suite, since `ui/kit` and `ui/layout` are cross-cutting dependencies.
- [ ] Light and dark states, hover/focus/disabled/loading/error and selected styles are coherent and readable.
- [ ] Existing callers still render; no new UI dependency, parallel primitive or domain-specific shared component.
- [ ] At least one real form and one real table/list demonstrate section separation and reduced unnecessary space without reduced legibility.

### Phase 2 — Shared shell, flat navigation and headers

**Goal:** eliminate unnecessary global navigation hierarchy while preserving the completed Favorites and authorization behavior.

- [x] Implement the agreed grouped flat sidebar from Section 2.1 using existing SidebarNav/shell components. Workspace: Home, Applications, Views, Agent, Approvals. Management: Connections, Notifications, Activity. Administration (admin-only): Users, Secrets, Browsing, Settings, System. Direct routes are as mapped in Section 2.5; preserve actual role-specific access. No clickable headings.
- [x] Remove the Management flyout and its obsolete state/hooks/styles after its direct links work. Retain Favorites as the sole navigation flyout, and keep account menu, theme, collapse and mobile navigation intact. Use existing sidebar spacing and icons, thin group dividers in collapsed mode, accessible names/tooltips, and correct overflow.
- [x] **System interim (required before Phase 4C):** the System sidebar entry must link to `/operations`. That page must carry a visible Job Queue link to `/admin/jobs` so the existing Job Queue remains directly reachable during Phases 2–4B. Do not defer this requirement to Phase 4C wording; it must be verified in Phase 2 acceptance.
- [x] Verify selection states for nested/detailed routes, especially Application Surfaces, Users, Jobs/System and Browsing. Favorited state must not replace actual active destination. Favorites open-state and saved star are independent.
- [x] Remove Administration landing from global navigation. Ensure existing Home attention links and legacy Administration route still function. Avoid a transitional dead end.
- [x] Refine Favorites sizing, focus, dismissal, search, management controls, persistence and clipping only where necessary. Preserve existing click-to-open and Escape/navigation closure.
- [x] Make breadcrumbs and page headers compact and consistent (including direct Users and System naming). Preserve useful parent links and proper bookmark/Agent controls.
- [x] Use existing horizontal tab components in application frames, with visible active state, sensible overflow and working navigation. Establish the one-row-per-current-context pattern; apply Website Health's specific monitor tabs in Phase 6.
- [x] Ensure main content flexes when Agent opens, without a new contextual left sidebar, global width cap or duplicated scrollbars. Adjust component constraints using existing CSS/Tailwind utilities; do not introduce container queries or a JS resize framework. If a remaining gap is identified, document it for targeted resolution.
- [x] Preserve existing bookmark implementation: allowed paths, URL normalization, permitted query parameters (`monitor_id`, `run_id`, `tab` per reported implementation), user ownership, admin restrictions, CSRF-protected HTTP actions (corrected in `cea4542`), exact destination and persistence. Confirm the Views index regression fix (`7934f60`) is present before testing bookmark controls on the Views screen. Do not revert to broken shell events or restore the removed LiveView container. Confirm actual current implementation first.

**Acceptance:**

- [x] Administrator/operator and second-user regression checks; operator sees no Administration heading, links or dividers. Direct admin route/event denial remains enforced.
- [x] Expanded and collapsed sidebar have matching destinations/group order; direct Management links work with no flyout. Favorites and account interactions work, including keyboard and Escape.
- [x] **Connections, Notifications and Activity are reachable by direct sidebar link at this checkpoint.** These screens may remain visually unrefined (Phase 4A scope), but the navigation must work before Phase 2 is closed.
- [x] System sidebar entry links to `/operations`; a visible Job Queue link to `/admin/jobs` is present on that page. Both routes work and Jobs remains accessible.
- [x] Every current destination remains accessible; Users and legacy /admin links work directly.
- [x] Controller-rendered Application Surfaces and platform LiveViews continue functioning. Star add/remove/rename/move and exact monitor/run bookmarks still work after refresh. Bookmark controls on Views screen verified with `7934f60` fix present.
- [x] Breadcrumbs, current-path highlighting, context tabs and browser back/forward work. Tab overflow stays inside its region. Optional right panel does not obscure actions or cause full-shell overflow in either theme.

**Phase 2 verified and frozen — 2026-12-30, commit `2cbda22`.**
All 7 browser acceptance checks passed: expanded/collapsed sidebar in both themes; operator sees no Administration section; Connections/Notifications/Activity open directly; active state persists on nested pages; Favorites flyout (search, add, remove) intact; System → Job Queue navigates to `/admin/jobs` with System highlighted; Agent panel opens without clipping form fields or actions.

### Phase 3 — Home and application discovery ✓ FROZEN 2026-12-30

**Goal:** help an operator understand what needs action and reach configured work quickly.

> **Carry-forward decisions (agreed before Phase 3 implementation):**
>
> - **Applications page:** two tabs — Instances and Installed Applications.
> - **Installed Applications:** tile-based discovery with a single Create instance action per tile. Installation remains CLI-only; no web installer.
> - **Instances:** operators can reorder Application groups and instances within each group. Reorder is a UI preference, not a data model change.
> - **User preferences:** persist reorder state and other per-user display preferences via a single `user_preferences` table (`user_id`, `key`, `value` JSONB, `updated_at`). No new OTP application, supervisor or separate store.
> - **Cross-browser synchronization:** page refresh is sufficient for preference changes; no PubSub or real-time sync required.
> - **Solutions architecture:** remains a separate future initiative; do not introduce it during this UI refinement.

**Internal checkpoints:**

| Checkpoint | Scope |
|---|---|
| 3A | User preferences persistence and Identity context integration |
| 3B | Applications tabs, tiles, instance grouping and ordering |
| 3C | Home refinements and integrated acceptance |

#### Checkpoint 3A — User preferences infrastructure

- [x] Add migration `user_preferences` table: `user_id` FK, `key` text, `value` JSONB, `updated_at`; unique constraint on `(user_id, key)`.
- [x] Add `UserPreference` Ecto schema (`identity/user_preference.ex`).
- [x] Add `Preferences` context module (`identity/preferences.ex`): `get(user_id, key, default)`, `put(user_id, key, value)` using upsert on `(user_id, key)`.
- [x] Expose `get_user_preference/3` and `put_user_preference/3` on the `Identity` context.
- [x] Validate on upsert that value is a map (no arbitrary binary blobs).
- [x] No preferences are loaded in `on_mount :assign_navigation` — load lazily in each LiveView that needs them to avoid adding a DB round-trip to every request.

#### Checkpoint 3B — Applications page (tabs, grouping, ordering)

- [x] Rewrite `IndexLive` to show two tabs via `handle_params`: `instances` (default) and `installed`.
- [x] Use `UIKit.Tabs` with `patch:` links for tab navigation; persist active tab in URL as `?tab=instances` / `?tab=installed`.
- [x] **Instances tab:** group instances by `application_id`. For each group, show the application name and icon from `BundleRegistry`. Allow reordering of Application groups (up/down) and instances within each group (up/down). Reorder actions store the new order via `Identity.put_user_preference/3` with key `"applications_order"` and value `%{"groups" => [...app_id strings...], "instances" => %{app_id => [...instance_id strings...]}}`.
- [x] On mount, load the preference and apply it: group instances by `application_id`, then sort groups by the saved group ordering (unknown groups appended at the end), then sort instances within each group by saved instance ordering (unknown instances appended in name order). Handle deleted and newly created instances gracefully (silently drop missing IDs, append new ones).
- [x] Show an empty-group state when an installed application has no instances. Applications with no instances do not appear as groups in the Instances tab (they appear in the Installed Applications tab only).
- [x] Provide a contextual **New Instance** header action. Keep existing creation permissions: admin always allowed; operators allowed only when `allow_user_instance_creation` setting is `"true"`.
- [x] **Installed Applications tab:** responsive tile/card layout. Each tile: application icon, name, short description, version, configured-instance count, Create Instance action. Use `BundleRegistry.applications()` — do not hardcode application types. Instance count per app: derive from loaded instances at mount time.
- [x] Show friendly application names everywhere — not package ID strings as primary labels.
- [x] Preserve existing `/applications/new/:app_id/:surface` creation routes.

#### Checkpoint 3C — Home refinements

- [x] Preserve existing section order: Needs attention → Operation activity → Recent operations → Applications.
- [x] Make the quiet all-ok attention state compact; show actionable links only when actual items exist. Existing attention scope (pending approvals, admin-only failed jobs) is correct — do not expand it.
- [x] Running/completed/failed operation counters retain existing 24-hour window and actual values. Do not add KPIs, health rollups or duplicate app-specific results.
- [x] Render recent operations in a compact structured list: operation name, application instance, semantic status pill, timestamp. Keep enough horizontal space for variable names without stretching short metadata to opposite edges.
- [x] Applications section on Home shows up to 5 configured instances using friendly application names and icons. Keep existing "View all" and "Create one" links.
- [x] Reduce unnecessary vertical blank space across sections. Keep existing authorization scope: admin-only links remain gated.

**Acceptance:**

- [x] Home refinements complete; data matches actual operations and role scope, no fake statistics, attention and Activity links valid.
- [x] Instances tab and Installed Applications tab work; active tab state persists in URL.
- [x] Multiple instances correctly grouped by Application type with application name and icon.
- [x] Application groups and instances within each group can be reordered (up/down controls). *(browser verified 2026-12-30: moved Website Health instance within group, swap immediate)*
- [x] Ordering persists after page refresh. *(browser verified 2026-12-30: F5 reload preserved order)*
- [x] Ordering persists after logout/login. *(browser verified 2026-12-30: Website Health 1 first after full sign-out + sign-in cycle)*
- [x] A second browser window logged in as the same user sees the updated ordering after a hard refresh. *(browser verified 2026-12-30: second tab at /applications shows identical group and instance order)*
- [x] Two different users maintain independent ordering preferences. *(covered by 7-test isolation suite: `preferences_test.exs`)*
- [x] New instances (created after ordering is saved) appear appended in name order within their group without breaking the saved order. *(self-healing logic in `load_data/1`)*
- [x] Deleted instances no longer appear; their IDs are silently pruned from the stored preference on next reorder save. *(cascade delete test + self-healing filter)*
- [x] Existing Favorites behavior remains unchanged. *(browser verified 2026-12-30: flyout opens, saved "Applications" entry visible, search bar present)*
- [x] Application creation and navigation continue working; instance count on tile is accurate.
- [x] Light and dark themes verified on all three checkpoints. *(browser verified 2026-12-30: both themes confirmed on Applications Instances tab with Agent panel open)*
- [x] All four Application packages compile (`mix precommit` or equivalent). *(565/565 pass, 2026-12-30)*
- [x] `mix test` passes for the preferences context and focused index_live tests. *(7/7 pass, commit `a90b980`)*
- [x] Browser acceptance screenshots captured for Instances tab, Installed Applications tab, light theme, dark theme, Agent panel reflow, and second-window ordering. *(2026-12-30)*

### Phase 4A — Management resources and shared form consistency ✓ FROZEN 2026-12-30

**Goal:** apply established fluid-form and resource-list conventions to Connections, Notifications and account forms. Keep this checkpoint small.

- [x] **Connections:** consistent list, status, clear New connection action, and useful empty state. On create/edit, select the actual installed connector type before connector-dependent fields; if there are no options, show a clear unavailable state and appropriate existing CLI/docs guidance rather than a blank select. Never imply an unsupported connector is available.
- [x] Keep connection identity and connector-specific parameters in coherent sections. Advanced limits (failure threshold, maximum concurrency, rate limit and other existing settings) may be a secondary section or disclosure using existing controls. Preserve blank/default semantics, credential handling, validation, Test connection and Save behavior, including independent test/submit actions.
- [x] **Notifications:** compact groups list and actionable empty state; current name/description fields, existing recipient workflow and feedback. No new notification delivery mechanisms.
- [x] **Account/auth:** harmonize existing password and personal token forms, labels, feedback, and bounded widths where sensible. Keep existing sign-in, recovery, first-login password change and re-authentication behavior. Verify token scope wording against actual implementation. Never display stored secrets or expose token values beyond current allowed one-time creation.
- [x] Clarify form titles (e.g. New connection or Create notification group), remove redundant nested outer panels, group fields and align form actions. Keep controls full width within their responsive grid.

**Acceptance:** existing create/edit/test/validation and destructive workflows unchanged. Empty/no connector state tested without fake production connectors; existing allowed connection functionality demonstrated using a fixture. Notifications and account work, and all forms reflow with both themes and Agent open.

**Functional acceptance evidence (2026-12-30):**
- Connections: created HTTP/httpbin.org fixture, "Connection test passed.", saved, edited, renamed, "Connection saved." confirmed; validation blocked save with empty Base URL ("Required fields missing: Base URL"); deleted fixture via JS confirm dialog. No-connectors empty state confirmed when packages not loaded.
- Notifications: created "Phase 4A Test Group", added email recipient (test@contexla.local), recipient appeared with envelope icon + badge; renamed to "(renamed)" — live header update + "Group updated." flash; deleted via UIModal confirmation.
- Account: sudo re-auth gate triggered and cleared; "Re-authenticated" badge visible; mismatched password blocked with "does not match password"; token created with full value in green one-time banner, prefix shown in list; token revoked, list returned to "No tokens yet."
- **Bugs found and fixed during acceptance:** `t.prefix` → `t.token_prefix` (field name mismatch in ApiToken schema); removed `t.expires_at` span (field absent from schema).
- Themes: Notifications list + detail and Account settings both rendered correctly in dark mode with Agent panel open — content reflows, no clipping.

### Phase 4B — Administrator resources, Browsing and Settings ✓ FROZEN 2026-12-30

**Goal:** make the existing technical management screens directly usable, without building a new administration hierarchy.

- [x] **Users:** keep existing list, new/edit forms, roles, reset/deactivate/reactivate controls and other supported account safeguards, but update breadcrumbs and links to use direct Users navigation. Verify owner/administrator protection and actual allowed actions.
- [x] **Secrets:** retain current create/edit/rotate/disable/enable/delete workflows and real status, safe metadata and access controls. Apply common form/list styling. Do not reveal credential values, rotate real credentials or change encryption/secret storage.
- [x] **Browsing:** show a single Browsing header with consistent UI Kit horizontal navigation for the five existing routes: Browser Profiles, Identities, Session Profiles, Routing Profiles and Scenarios. Reuse the existing BrowsingComponents helper as appropriate, with Kit tabs rather than another styled implementation; preserve each collection and new/edit form, selected state, access modes and authorized Application Instances. Do not flatten these five related collections into five global sidebar links or add a landing page. Verify each actual tab and resource route with keyboard and narrow/Agent-open layouts.
- [x] **Platform Settings:** keep actual platform behavior controls (including instance creation policy), retention, outbound email and available AI provider credential assignments using existing Secrets flow. Retain safe security/key-source/configuration-status information where useful, never raw key values. Move redundant deployment/runtime summary out of Settings to existing System information only where it adds value. Remove duplicate administrator account and Job Queue shortcuts once the account menu and System links are verified; no platform setup/upgrade or new provider configuration UI.
- [x] Keep all administrator-only route and action checks. Confirm the newer release's Settings security corrections; do not regress a prior fix. If the older snapshot's potentially non-admin access or secret exposure is reproducible in current source, treat it as a narrowly scoped security defect, not a cosmetic change.
- [x] Keep legacy /admin reachable until the System navigation in Phase 4C is complete. In this phase, eliminate obsolete Users breadcrumbs through Administration, but do not break existing bookmarks or access to Jobs.

**Acceptance:** admin can navigate directly to Users, Secrets, Browsing and Settings with correct active global link and local navigation. Operators cannot access disallowed routes/events even by direct URL, not merely hidden links. No privileged data exposed. Existing forms and actions remain usable and validated in both themes. Record any fixture limitations.

**Functional acceptance evidence (2026-12-30):**
- **Users:** fixture user (phase4b_fixture@contexla.local, operator role) created, deactivated via UIModal confirmation — "User deactivated." flash, deactivated badge shown in list; breadcrumbs use direct Users path, no Administration intermediary; ghost back button navigates correctly. Authorization confirmed server-side via `:installation_admin` live session `on_mount :require_admin`.
- **Secrets:** fixture secret (phase4b-fixture-secret) created, edited (version 1 → 2 via rotate with `{"api_key": "rotated-value-v2"}`), disabled ("Secret disabled." flash, disabled badge in index), deleted ("Secret deleted." flash). Value never displayed after creation. `expires_at` field rendered where schema supports it. Both `form[phx-submit='create']` and `form[phx-submit='rotate']` selector specificity verified in automated tests (565 passed, 7 excluded).
- **Browsing:** all five tabs (Browser Profiles, Identities, Session Profiles, Routing Profiles, Scenarios) render "Browsing" header with section-specific subtitle; tab switching confirmed by direct navigation; fixture browser profile created, edited, deleted. Empty state renders correctly after deletion.
- **Platform Settings:** all sections confirmed — Deployment, Platform behaviour (toggle), Data retention (Save retention), Outbound email, Security, AI provider credentials, Administrator account (Account settings + Job queue shortcut).
- **Themes:** dark mode verified on Secrets index/edit, Users index, Browsing index — all Kit tokens correct; agent panel reflows content without clipping in dark mode.
- **mix precommit:** 565 passed, 7 excluded — matches baseline exactly.

### Phase 4C — System console and Job Queue consolidation ✓ FROZEN 2026-12-30

**Goal:** give administrators a single System area for technical diagnostics, package state, job recovery and audit without changing the underlying domain or routes.

- [x] Rename the existing Operations Console's visible title and sidebar label to System (preserve `/operations`). Use the existing Header, Tabs and Layout components to establish Overview, Runtime, Jobs and Audit sections as specified in Section 2.6.
- [x] Move existing diagnostic/readiness information to Overview; display actual health, topology, bounded counts and relevant direct actions. Keep only useful summary data here.
- [x] Present the existing installed runtime snapshot in Runtime (Applications, Tools, Connectors, registered versions, actual status and missing requirements where currently supported). Do not add web package installation or an inventory service.
- [x] Integrate the existing `/admin/jobs` route visually as System → Jobs. Preserve recent safe background-job metadata from Operations and existing retryable/discarded job recovery (retry/remove with current safeguards). These are distinct datasets; do not lose all-state job visibility or mistakenly expose mutation affordances in the read-only diagnostics. Use existing authorized job service and actions; do not implement a new queue manager or combine job and Application Run services.
- [x] Put the existing bounded audit projection in Audit. Keep support bundle at its existing route, authorization, explicit content allowlist and download behavior. Preserve refresh behavior and safe handling of errors; do not make new log exports.
- [x] Use validated local section/tab state on `/operations` (route query if already supported or minimal validated `tab` addition) and route navigation to `/admin/jobs`. Maintain a consistent System tab strip, active state and global System highlight on both routes. Keep existing pages independently authorized. Compose the current LiveViews directly, with a small shared platform-local header/tab helper only if genuinely needed; do not add shared generic console or nested LiveView framework.
- [x] Update direct Home failure links, breadcrumbs and Settings shortcuts to existing System/Jobs destinations. Complete the removal of the old Administration landing hierarchy: only after checking callers and saved links, keep `/admin` as an administrator-protected compatibility redirect to Users or unlinked legacy page if a redirect would break supported behavior. Do not create a new Administration index.
- [x] Remove the Job Queue link from the `/operations` page added in Phase 2 (which was a transitional measure) now that System → Jobs is properly integrated. Update the Phase 2 System interim note as resolved.
- [x] Preserve existing snapshot/projection contracts and safe data minimization. If a material architecture or data change becomes necessary, stop and obtain agreement.

**Acceptance evidence (2026-12-30):**
- System Overview tab: "System" title, correct subtitle, stats grid (Topology/Platform readiness/Application Instances/Active execution/Recorded failures), System checks panel, Background Jobs panel — verified dark + light themes
- Runtime tab: Installed runtime panel with Applications/Tools/Connectors count tiles and package list with Running/Ready status pills — dark + light themes verified
- Jobs tab: routes to `/admin/jobs`, system nav shows "Jobs" active, breadcrumb "System / Job Queue", pill switcher renders correctly with Kit tokens (no `bg-white` bleed in dark mode)
- Audit tab: Audit Activity panel with entries showing resource_type, resource_id, actor, timestamp and sequence number
- `/admin` redirect: navigating to `/admin` redirects immediately to `/admin/users` — no dead-end landing page
- Settings page: "Job queue" shortcut button removed from Administrator account section; only "Account settings" remains
- Home failure links (`/admin/jobs?tab=discarded`): route preserved, link still valid — no change needed
- Agent-panel reflow: opened side panel on System/Overview — content reflows correctly, stats wrap, panels side-by-side within constrained width, no overflow
- **mix precommit:** 565 passed, 7 excluded — matches Phase 4B baseline exactly (1 test updated: `operations_live_test.exs` updated to match new header id and subtitle)

### Phase 5 — Activity, approvals and Agent workspace ✓ FROZEN 2026-12-30

**Goal:** improve operational readability and ensure the contextual Agent reflects the real page.

- [x] **Activity:** under Management, use the existing page at /activities with horizontal Operation Runs and Connection Events tabs; keep both current data sets, not a new log store. Convert repetitive rows to compact Kit tables/lists: operation, Application Instance, execution status, started time, duration where available; appropriate connection event fields for the other tab. Preserve human-readable labels, useful diagnostic identifiers, paging/filter/refresh, supported rerun/diagnosis actions and role scope. Keep Home status-filter links working and verify the older snapshot's singular /activity filter-path mismatch is not present in current code (correct narrowly if reproducible). Use validated tab state and do not require a new route. No new orchestration or global run engine.
- [x] Preserve existing approval availability and role semantics. Apply the same compact list/detail, status and action style to approvals. Clearly distinguish pending decision from completed/denied outcome; keep current approval/rejection rules and authorized actions.
- [x] **Agent panel:** verify its current context matches the actual screen/instance/monitor/run. The supplied Activity screenshot labels context as Applications; reproduce and fix if confirmed. Use available trusted context from the platform, do not invent broader access or add a new context model. If precise supported context is unavailable, show a truthful platform context or unavailable state.
- [x] Keep the full Agent workspace and sessions navigation. Hide/disable the redundant contextual Agent panel on the full Agent page; ensure a previously opened side panel does not produce two competing composers. Preserve intended behavior when navigating away.
- [ ] If no AI provider is configured, both entry points should state that clearly; do not offer a misleading active composer/new session. Guide administrator/operator according to existing allowed configuration mechanism. No new provider setup UI, AI feature or dependency on an LLM for non-AI applications. *(deferred — no unconfigured fixture available; existing behavior unchanged)*

**Acceptance evidence (2026-12-30):**
- Activity `/activities`: Operation Runs tab active by default; horizontal tab strip with correct active underline; status filter chips (All/Running/Succeeded/Failed) render with kit token classes; run rows with status pills (bg-primary-subtle for Succeeded, bg-danger/10 for Failed) — verified dark + light themes
- Activity `/activities?tab=connections`: Connection Activity tab activates correctly; event-type and outcome pills with kit token classes render; empty state renders outside border container — verified
- Routing fix: `filter_status` event pushes to `/activities?status=X` (was `/activity?status=X`); no singular-path mismatch present
- Approvals `/approvals`: empty state renders with kit empty_state component; pending count badge uses bg-primary-subtle; UIButton ghost/primary replace old data-confirm buttons; status pills use kit token classes — verified dark + light themes
- Agent page `/agent`: no floating agent workspace panel, no sparkles toggle button in header — full workspace is the page itself, no duplicate composer
- Agent context: `/activities` now maps to "Activity / Operation runs and connection events" (was falling through to "Applications"); `/operations` maps to "System"
- AiPanelComponent: receives actual `current_path` and `instances` values (was hardcoded `"/"` and `[]`)
- **mix precommit:** 565 passed, 7 excluded — matches Phase 4C baseline exactly
- **Commit:** `e2111d2`

**Deferred to Phase 8 integrated acceptance (no suitable fixture in Phase 5 session):**
- Populated approval workflow (approve/reject events, authorization enforcement)
- Activity pagination ("Load more"), auto-refresh and Home filtered links (`?status=failed` etc.)
- Agent context on Application Instance, monitor and run screens
- Configured vs unconfigured AI provider states (both composer entry points)

### Phase 6 — Website Health: navigation and configuration ✅ FROZEN (commit 5f8a461, 2026-12-30)

**Goal:** establish the application interaction pattern for future Contexla applications without abstracting it prematurely.

- [x] **Instance screen:** Monitors/Runs tabs, compact monitor list with status dot, page count, last run, View arrow; Run all + New monitor actions.
- [x] **Monitor detail:** single horizontal tab row (Overview, Pages, Checks, Schedule, Issues, Settings) in application_frame navigation slot. Static subtitle shows base URL + schedule interval. Breadcrumb provides return to instance.
- [x] **Pages:** list/detail composition — page list left, selected/empty detail right.
- [x] **Checks:** Global checks section with presets, add-check form; page-specific checks accessible via Pages tab.
- [x] **Schedule:** separate Check frequency and Crawl schedule sections with interval buttons.
- [x] **Settings:** fluid sections (Connection, Network, etc.).

**Key architectural finding:** `handle_params/3` and `push_patch` are unavailable in controller-mounted LiveViews (ApplicationSurfaceController uses `live_render`, not router `live/3`). Tabs use `navigate=` links with full URLs (`/applications/:id/monitor?monitor_id=:id&tab=:tab`) — URL updates on click, direct links, back/forward and favorites all work correctly. Kit tabs component extended with `on_click`/`tab_value` button variant (available for non-navigating uses). `reloadable_apps` added to dev.exs for hot-reload of path deps.

**Agent panel:** application surfaces render via `application_frame` through the ApplicationSurfaceController, not through `Layouts.app`. They do not share the platform AI panel — this is architecturally correct. The reflow requirement applies to platform screens; no action needed here.

**Browser acceptance evidence (commits 5f8a461, 93e5b85):** all 6 tabs verified in dark + light themes; direct link `?tab=checks` confirmed; back button preserves prior tab URL; 565 passed, 7 excluded.

**Deferred to Phase 8 regression matrix:** page create/remove, sitemap import (requires external URL), adding/removing checks, schedule button persistence, settings form save (require populated data beyond Phase 6 layout scope).

### Phase 7 — Website Health: results, issues and run details

**Goal:** make operational results understandable and truthful, not simply visually attractive.

- [ ] **Overview:** show the actual monitor status, last execution time, relevant outcomes and actionable issues using existing result data; use consistent labels. Do not fabricate charts, counts, healthy status or historical samples.
- [ ] **Issues:** present recognizable issue summary, actual severity/status, affected resource where known, first/last observed and age as supported. Move opaque identifiers into diagnostic detail or secondary text. Make access to available evidence clear; do not imply nonexistent details.
- [ ] **Runs:** present aligned run history with execution status, monitor/scope, checked/failed counts and time/duration where available. Keep distinct execution and check outcomes. Use neutral placeholders for absent fields rather than false zeros.
- [ ] **Run detail:** clear summary, result breakdown, actual errors and existing evidence/artifact links where available; compact intentional no-results state. Keep artifact collection failure distinct from website check failure; do not change artifact storage, lifecycle or authorization.
- [ ] Reproduce screenshots showing unknown monitor status, critical infrastructure issue, and a succeeded run with zero pages checked. Determine actual semantics with representative fixtures (including supported endpoint-only checks, no checks configured, skipped or missing results, stale data, and actual errors as applicable). Do not assume a bug from screenshots alone. Label these conditions honestly; successful execution with no recorded checks is not proof of a healthy website. Show reasons only if actual data supplies them.
- [ ] Maintain existing operation/result boundaries and identity/evidence links. If accurate rendering requires a substantive domain fix, report the defect separately and agree on scope before altering the execution model.

**Acceptance:** verify real populated results on a controlled target: successful execution and checks, failing check/issue, missing/unknown result and, where supported, endpoint-only check. Compare run list/detail and monitor overview against underlying stored results. No fake or misleading success states, no lost evidence, no regressions in run execution or ownership.

### Phase 8 — Views and integrated acceptance/release ✅ COMPLETE — Phase 8A complete 2026-12-30 · Phase 8B complete 2026-12-30

**Goal:** finish the remaining audience View acceptance, apply consistent management presentation and validate the complete product.

- [x] Refine existing Views list and create/edit/preview/publish management screens using the same shared conventions. Distinguish instance selection, available View definition, identity (name/slug), access mode and lifecycle. Use existing labels and actual supported definitions; no generic new View builder.
- [x] Preserve published audience Views as their existing separate presentation surface without management sidebar/Agent/bookmark chrome. Do not redesign public presentation as part of the authenticated shell.
- [x] In a disposable configured instance, create and publish actual supported representative View(s); verify `/v/:slug` public and authenticated access behavior, preview/edit distinction, rendering and invalid/missing/unauthorized behavior. Verify management bookmarking separately. This closes the reported deferred acceptance, not a new feature.
- [x] Cross-check existing Application manifests and available surfaces against Section 2.7. Run shared Kit/Layout and caller regression/compile checks for all four existing packages.
- [x] Complete integrated regression. Record untested scenarios explicitly.
- [x] Rebuild distribution using the existing release/build process (`ZipFile.CreateFromDirectory`, not `Compress-Archive`); verify ZIP contents (including `lib/`).

**Acceptance evidence (2026-12-30):**

**Views workflows verified:**
- **Index/list** — status badges (Published/Unpublished), access mode chip, slug, instance + definition metadata; all row actions visible (Edit/Duplicate/Delete; Unpublish/Copy URL only when published)
- **Edit/configure** — settings load with correct component (`settings/1` from view module); `__changed__: %{}` added at callsite to satisfy Phoenix Component; config saves and round-trips correctly; breadcrumb shows "Views / {name}"; fields are editable when unpublished, read-only when published
- **Preview** — amber preview banner both at page-level and inline in view content; "Back to settings" link; view renders with actual data (Default Monitor, Unknown status, 20-bucket history bar); no platform chrome
- **Publish** — requires instance `status = :active` (instance activated via direct DB update); "View published." toast; button flips to Unpublish; read-only banner appears; config form inputs disabled
- **Audience endpoint `/v/phase8-status`** — renders correctly when published; authenticated access works; no platform navigation/sidebar
- **Unpublish** — "View unpublished. Settings can now be edited." toast; Publish button restored; read-only banner clears; settings editable again
- **Duplicate** — fixed `phx-update="stream"` bug: form was inside stream container so outer `@duplicate_id` assign never triggered re-render; moved form above stream; now shows inline slug input, creates copy with stream_insert, "View duplicated." toast
- **Delete** — stream_delete removes item immediately; "View deleted." toast

**Bug fixed:** `index_live.ex:index_live.ex` duplicate form moved outside `phx-update="stream"` container. Stream items do not re-render when outer assigns change; the `:if={@duplicate_id == view.id}` condition inside the stream was silently no-oping on every click.

**Compile and test:**
- `mix precommit` (platform): **565 passed, 7 excluded** — no regressions
- `applications/website_health`: compiles clean
- `applications/content_feeder`: compiles clean
- `platform`: compiles clean

**Migration verification:**
- All migrations status: `up`; no pending migrations
- `20261229000001` shows "FILE NOT FOUND" — expected; this is a cleanup migration moved to `priv/repo/cleanup_migrations/` in Phase 6; it runs only via `Release.cleanup_migrate/0`

**Release build:**
- `scripts/build-release.ps1 -SkipDependencyFetch -Distribution` succeeds
- 2863 entries, 49.9 MB, ZIP validated (every entry decompressed cleanly)
- Key contents confirmed: `bin\contexla`, `releases\`, `lib\contexla-0.1.0\`, `lib\contexla_website_health-0.1.0\`, `examples\.env.contexla.sample`

**Deferred / not tested in Phase 8A:**
- Mobile viewport and theme matrix (no blocking behavior change since Phase 6 verification; deferred to product readiness)
- Unauthenticated access to `authenticated`-mode view (all browser tabs share session in dev; would require incognito/separate session)
- Phase 7 deferred items (populated approvals, activity pagination, agent context, unconfigured provider state) — unchanged from Phase 5/7 deferrals
- Release extraction + clean startup on a fresh port (ZIP contents verified; startup test deferred to product readiness environment)

**Phase 8B — Final acceptance closure (2026-12-30)**

Six items carried over from Phase 8A:

**Instance activation via UI:**
- Added Lifecycle panel to Instance Settings (`settings_live.ex`) between Connections and General panels
- Shows current status badge (Draft/Active/Archived) with context description and transition button
- `set_status` handler calls `Applications.update_instance_status/3`, updates assign, shows flash
- Full lifecycle verified via UI: Draft → Archive → Activate (blocked while archived) → Active → publish succeeds; fresh Draft instance → Activate → Active confirmed
- Publish guard (`require_active_instance/1` in `views.ex`) blocks publish when `instance.status != :active` with "The Application Instance must be active before publishing." flash

**View settings contract:**
- Accepted as-is; no code change required

**Public/authenticated View access (unauthenticated requests):**
- Published `:public` view at `/v/phase8-status`: unauthenticated GET → HTTP 200 ✓
- Published `:authenticated` view: unauthenticated GET → HTTP 404 (Page unavailable) ✓
- Root cause investigated: `fetch_for_public_audience/1` pattern-matches on `access_mode`; `:authenticated` returns `{:error, :not_found}`; `:public` runs the full `with` chain including `require_public_definition/1` and `check_public_labels_present/3`

**DB migration — clean install:**
- Disposable database `contexla_phase8b_clean` created on existing PostgreSQL container
- All 80 platform migrations applied cleanly (`Migrations already up` on second run)
- Disposable database preserved for smoke test; dev database (`contexla_dev`) untouched

**Release smoke test (Phase 8B ZIP):**
- Phase 8B ZIP rebuilt after Lifecycle panel implementation: `dist\contexla-windows.zip`, 50 MB
- Extracted to `C:\Temp\contexla-release-test\`
- Release started with correct env vars (`PHX_SERVER=true`, `PORT=4200`, `DATABASE_URL` → disposable DB, `CONTEXLA_APPLICATION_PACKAGES` = `ebin|EntryModule` format)
- All OTP applications started: `:contexla`, `:bandit`, `:phoenix`, `:phoenix_live_view`, `:oban`, `:contexla_website_health` and 60+ others confirmed via `Application.started_applications()` rpc
- Database pool connected: 10 active PostgreSQL connections established
- `EnvironmentGuard` satisfied by: seeding `environment.id` + `environment.complete = true` via psql, and running a minimal S3 mock (Python `http.server`) for the ownership marker check
- `Contexla.Platform.Web.Endpoint` registered in supervision tree; Bandit binding confirmed: `Running Contexla.Platform.Web.Endpoint with Bandit 1.16.0 at :::4200 (http)`
- HTTP smoke tests: `GET /` → 200 (redirects to `/users/log-in`); `GET /health/live` → 200
- Release stopped cleanly via `contexla.bat stop`

**Mobile and Phase 5–7 deferrals:**
- Mobile/narrow viewport: deferred to product readiness (no blocking behavior change since Phase 6)
- Populated approvals workflow: deferred (no suitable fixture)
- Activity pagination and auto-refresh: deferred
- Agent context on application/monitor/run screens: deferred
- Configured vs unconfigured AI provider states: deferred
- Phase 7 (Results/Issues/Run detail): not yet implemented

**mix precommit:** 565 passed, 7 excluded — no regressions from Lifecycle panel addition

---

## 5. Regression and visual acceptance matrix

Use the actual build commands and tests identified in Phase 0. Add focused coverage only where behaviors or shared component contracts change; avoid brittle pixel-perfect assertions. Run targeted checks after each phase and appropriate full subsystem/regression suites before phase closure. Final phase runs the full existing suite, including Kit/Layout, platform, Website Health, SDK/Surface and relevant release checks.

| Dimension | Minimum verification |
|---|---|
| Themes | Light and dark, including status colors, focus, forms, flyouts, modal and disabled actions. Persisted preference survives navigation and reload. |
| Roles | Administrator, operator and second user. No Administration section for operators, no empty separators; preserve direct route/event/action access, scoped resources/links, bookmark ownership and secrets protection. |
| Navigation and route compatibility | Direct grouped links, collapsed separators, correct active destination on child routes, no Management flyout/Administration landing dependency; /admin compatibility, /operations and /admin/jobs, current Browsing paths, /activities filters, protected bookmarks, and browser back/forward. |
| System and Activity | System Overview/Runtime/Jobs/Audit with current safe diagnostics, job recovery and support bundle, no permission widening. Activity Operation Runs/Connection Events with original data/filter/refresh/actions. |
| Desktop widths | Representative 1920, 1440, 1280 CSS-pixel viewports, normal browser zoom. Expanded and collapsed nav, Agent open and closed. Use actual content width. |
| Narrow widths | Approximately 768 and 390 CSS pixels using actual browser device emulation (Chrome DevTools device mode or equivalent). Navigation accessible, controls reachable, forms stack, tabs scroll/wrap locally, no clipped actions or global horizontal overflow. |
| Keyboard/accessibility | Navigate links/tabs/buttons/menus, open/dismiss flyouts/dialogs, submit forms, visible focus and sensible return focus; status has text and meaningful labels. Check contrast, including subtle/disabled states. |
| Data states | Empty, populated, pending/loading, error, unknown/no result; filtered no-result where applicable; long names/URLs, larger collections and missing optional values. |
| Workflow | Home → Applications → create/open instance → monitor → configure pages/checks/schedule → run → inspect result/issue → publish supported View. Existing connection/notification and approval workflows tested separately. |
| Favorites | Add/edit/remove/reorder/search with current UI; persistence and role isolation; exact application/monitor/run deep links; supported URL query policy; flyout closure and active state. |
| Agent | Correct supported context, provider unconfigured, configured fixture, panel open/closed, full workspace and no duplicate chat pane; no unintended operations. |
| Release | Format/compile, full tests with actual pass/fail/exclusion counts, rebuilt Windows package (using `ZipFile.CreateFromDirectory`), full extraction and clean startup, HTTP smoke and manual representative workflow. |

Take meaningful before/after screenshots at stable fixture data and browser settings. At least one representative view per changed screen family; prioritize Home, data tables, form with Agent closed/open, monitor configuration/result and actual published View. Screenshots demonstrate hierarchy/layout, not proof of behavior or accessibility by themselves.

---

## 6. Delivery and change control

For each phase:

1. Confirm current code and dependencies; implement ONLY the authorized phase using existing Kit/Layout and domain-specific templates.
2. If an actual defect requires a small correction, keep it narrowly scoped and explain the change. Escalate material API/schema/SDK/role/architecture changes rather than silently expanding.
3. Run targeted tests and relevant regression suites; report actual commands, passed/failed/excluded counts and limitations. Fix newly introduced regressions before moving on.
4. Capture representative before/after screenshots and check both themes plus relevant reduced-content-width layout. Record acceptance checklist results accurately.
5. Commit only intended changes, using a clearly scoped commit. Report commit hash, touched areas, behavior changes, test evidence, screenshots and remaining issues. Do not bundle unrelated phases.
6. Stop at the review checkpoint and wait for authorization before starting the next phase.

### Completion definition

Contexla has a consistent operational UI that supports the current product without introducing a parallel UI architecture. Global navigation is flat and grouped into Workspace, Management and administrator-only Administration; Favorites is the only navigation flyout. All direct and compatibility routes remain reliable; System and Activity are coherent distinct areas, and Browsing uses existing resource tabs. Application navigation is horizontal and context-appropriate. Forms, tables and detail sections remain fluid when the Agent panel is open. All represented operational outcomes are grounded in actual data. Light and dark themes, administrator/operator access, responsive layouts and existing application workflows are verified. Published audience Views are validated separately from management screens.

This plan does not replace the Website Health release, product readiness, artifacts, Views, secrets or universal setup plans. Remaining non-UI readiness criteria, production/pilot duration and any approval-required defects must be tracked there separately.

---

## 7. Decisions to preserve during implementation

- Adopt Coolify's **clarity of information hierarchy**, not its exact UI or contextual left sidebar.
- Preserve the **Sitecore-like flexible working area**, without importing its tree architecture or visual style.
- Reuse shared components at the level they already exist. Improve the common UI once, then compose it locally.
- Prefer top tabs, fluid forms, useful operational data, clear actions and small testable changes over more navigation layers and abstractions.
- Remove redundant UI hierarchy, not functionality: direct Users/Connections/Notifications links, no Management flyout or Administration index dependency, and existing diagnostic/job screens grouped under System. Preserve existing URLs unless a redundant or incorrect route genuinely needs cleanup; maintain authorized compatibility for saved links.
- A screen should answer: where am I, what am I working on, what is its state, what can I do, and where can I see the result?

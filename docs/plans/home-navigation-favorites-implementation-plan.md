# Contexla — Home, Navigation and Favorites Implementation Plan

**Version:** 1.3  
**Status:** Approved for implementation  
**Reviewed baseline:** `origin/main` at `f811900`

## 1. Objective

Make Contexla an operations-first ContentOps platform. When users sign in, they should see what requires action, what is executing and what recently happened, before seeing an inventory of configured resources.

Keep global navigation predictable and allow users to personalize access to their work through Favorites. Do not redesign the whole platform at once.

This plan is the implementation and visual specification. The wireframes use example data; they are not screenshots of an implemented UI and none of their numbers should be hardcoded.

## 2. Non-negotiable boundaries

- Keep the existing Contexla logo, purple accent, light/dark palettes, typography, styling, account footer, account menu, theme controls, sidebar collapse and mobile navigation behavior.
- Reuse `ui/kit` and `ui/layout`. No new UI framework, parallel design system, custom dashboard builder or widget infrastructure.
- The platform owns Home, authorization, the authenticated shell and global navigation. Applications own their operational Surfaces, domain models and Views.
- Keep existing routes and application workflows. Do not rename domains, change the Application SDK or add application-specific APIs merely to populate Home.
- No separate Favorites domain; implement personal bookmarks in Identity. No new resource-type registry.
- Preserve the CLI environment configuration and upgrade responsibilities. No infrastructure setup or upgrade UI.
- Do not redesign application forms, Website Health operational screens, login, password recovery, published Views, Agent functionality or the existing account controls in this plan.
- Prefer small, independently testable commits. Each phase must leave the product usable. Do not start another phase while a regression in the current phase remains.
- Follow the root and applicable package `AGENTS.md` files, check actual current code and preserve unrelated changes. If a material conflict exists, ask rather than silently expand scope.

## 3. Visual direction and final structure

### 3.1 Design principles

1. **Action first:** the first content beneath the Home title is Needs attention.
2. **Operational truth:** distinguish a successful operation from a successful business result. Never show unmeasured website health as healthy.
3. **Navigation, not inventory:** the permanent sidebar is a short list of destinations, not a list of all resources.
4. **Personal shortcuts, not widgets:** Favorites opens existing pages. It is not a second Home or a saved configuration of an application.
5. **Progressive disclosure:** secondary management screens remain reachable, but do not compete with everyday work.
6. **Compact and accessible:** match existing platform spacing, tokens, icons and component sizes. Use text plus color for status. Preserve keyboard navigation, visible focus and accessible names.

### 3.2 Final desktop wireframe (after Phase 3)

```text
┌──────────────────────┬─────────────────────────────────────────────────────────────────┐
│ [C] Contexla      ‹  │ [Home icon]                                      [Agent icon] │
│ Content automation   ├─────────────────────────────────────────────────────────────────┤
│                      │ Home                                             [Refresh]     │
│ ▣ Home               │                                                                 │
│ ★ Favorites       ›  │ Needs attention                                                 │
│ ▦ Applications      │ ┌─────────────────────────────────────────────────────────────┐ │
│ ▤ Views              │ │ !  2 pending approvals                   Review approvals › │ │
│                      │ │ ×  1 failed background job                  Open job queue › │ │
│ ✓ Approvals          │ └─────────────────────────────────────────────────────────────┘ │
│ ≡ Activity           │                                                                 │
│ ✧ Agent              │ Operation activity                                               │
│                      │ ┌────────────────────┬────────────────────┬──────────────────┐ │
│ ⚙ Management      ›  │ │ Running            │ Completed (24h)    │ Failed (24h)     │ │
│                      │ │ 2                  │ 24                 │ 1                │ │
│                      │ └────────────────────┴────────────────────┴──────────────────┘ │
│                      │                                                                 │
│                      │ Recent operations                                      View all │
│                      │ ┌────────────────────────────┬─────────────┬─────────────────┐ │
│                      │ │ Operation / Application    │ Status      │ Started         │ │
│                      │ │ Run monitor                │ Completed   │ Today 10:42     │ │
│                      │ │ Corporate Websites         │             │                 │ │
│                      │ │ Import sitemap             │ Failed      │ Today 10:38     │ │
│                      │ │ Corporate Websites         │             │                 │ │
│                      │ └────────────────────────────┴─────────────┴─────────────────┘ │
│                      │                                                                 │
│                      │ Applications                                           View all │
│                      │ ┌─────────────────────────────────────────────────────────────┐ │
│                      │ │ [globe] Corporate Websites                                   ›│ │
│                      │ │         Website Health                                       │ │
│                      │ └─────────────────────────────────────────────────────────────┘ │
│                      │                                                                 │
│ [Existing account,   │                                                                 │
│ theme and sign out]   │                                                                 │
└──────────────────────┴─────────────────────────────────────────────────────────────────┘
```

The sidebar shown here is the **final** state; retain the current sidebar in Phase 1 and the existing instance links through Phase 2. Favorites and Management each open a single flyout, not separate landing pages. Management contains Resources and Administration as visual section labels only. Do not implement duplicate resources or duplicate favorites on Home.

### 3.3 Layout and styling rules

| Element | Specification |
|---|---|
| Shell | Existing authenticated root shell and sidebar widths (approximately 264 px expanded in supplied desktop screenshots); preserve current compact mode |
| Home header | Existing compact header pattern; one visible Home title, optional Refresh action; avoid a duplicate title in the breadcrumb |
| Content | Left-aligned fluid main column using existing surface gutters (approximately 24 px desktop, 16 px narrow screens); cap Home content at roughly 1280 px to keep rows readable on large displays |
| Sections | Vertical order fixed: Needs attention, Operation activity, Recent operations, Applications. Approximately 24 px between sections |
| Cards | Existing surface background, border, radius and theme tokens; no decorative gradients, illustrations or excessive shadows |
| Attention | Compact rows with status icon, concise actionable text and a destination link. No giant empty-state card |
| Activity counts | Three equal-width cells on desktop; stack at narrow widths. Running is current; terminal counts have an explicit 24-hour window |
| Recent operations | Existing list or table components, readable application and operation names, text status and formatted time; maximum five rows |
| Applications | Compact list, maximum five entries and View all link. Prefer human-readable application name over package ID |
| Color | Purple for navigation and primary actions; semantic existing status colors for warning/error/success; no color-only status |
| Small screens | Existing drawer/sidebar behavior; stacked sections and cards, responsive list or table; no page-level horizontal scrolling |
| Account controls | Exactly as currently implemented; do not consolidate or replace the current footer/theme menu |

These dimensions guide implementation, not a requirement to create new layout abstractions or pixel-identical screenshots.

---

## 4. Phase 1 — Operational Home

**Goal:** introduce a useful Home without changing the existing sidebar structure.

### 4.1 Implementation

- Replace the existing root route's `Applications.IndexLive` with a dedicated platform `HomeLive` in the existing authenticated/password-completed LiveView session. Keep `/applications` and all existing routes unchanged.
- Update the desktop logo, mobile logo, Home breadcrumb and ordinary successful sign-in destination to `/`. Preserve safe return-to behavior, initial/forced password changes, password recovery and authentication guards. Add a Home nav row if needed for immediate discoverability; otherwise keep existing sidebar order, New Instance and instance links.
- Use the existing `Layouts.app`, surface, header, list/table and badge components. Do not create a separate dashboard layout or visual design system.

### 4.2 Sections and data contracts

**Needs attention — first section**

| Item | Query/meaning | Destination |
|---|---|---|
| Pending approvals | Shared count of all pending requests, visible to authenticated administrators and operators under the current approval policy | `/approvals` |
| Failed background jobs | Administrator only: current terminal/discarded Oban jobs that can be reviewed, not jobs still retrying | `/admin/jobs`, opening the discarded/failed tab |

- If a permitted count is zero, show a short neutral state: "No items need your attention" only when all applicable sources were successfully queried; this is not a statement that all websites or systems are healthy.
- A user who cannot access the job queue must not receive its count, details or link.
- If data cannot be loaded, show a compact "Unable to load…" message and a retry/refresh action. Do not display zero/success in place of unavailable data.
- No inline Approve, Retry or Delete actions on Home. Existing destination screens remain responsible for mutations and confirmation.
- **Approval policy for this plan:** preserve the existing shared operational approval queue for both administrators and operators. Approval is human review of an Agent-requested operation, not environment administration. Both roles can see the same pending count and use the existing Approvals page, including approve/reject under existing operation authorization. This deliberately preserves existing global request visibility, including the details shown on that page; it does not add access for anonymous, deactivated or password-change-required users. Keep `/approvals` in the authenticated platform live_session and in Work navigation. Do not implement owner, instance or role-based approval filtering, or change the approval workflow. Use the existing authenticated boundary and a small SQL pending count in `Intelligence.Approvals` (`count_pending/0` using `Repo.aggregate(query, :count)`) rather than loading the entire pending list just for Home. No new permission model.

**Operation activity**

- Use platform `operation_runs` only. Running = all currently running operation records (`:running`). Completed = `:succeeded`; Failed = `:failed`, both counted by `completed_at` during the last 24 hours using UTC query bounds and existing display-time conventions. Both current roles have environment-wide instance/operation visibility: `Applications.list_instances(ctx)` calls `Instances.list_all_unscoped/0`. Keep an authenticated domain API, but use an unconditional aggregate over the visible global run set, with no user membership join, per-user filter or new authorization data model. If the current schema allows orphan runs, preserve the existing Activity visibility semantics rather than counting inaccessible records.
- Label these as **Operation activity**, not website checks, application Runs or total tool executions.
- An async operation may succeed when work is queued, before the application-owned Run finishes. Add a short help label/description where needed: "Operation execution status; application results are available in each application."
- Add a narrowly scoped SQL status aggregate to the existing Operations facade/store, consistent with `Operations.list_recent/2` and the current global visibility policy. Do not materialize run rows, build analytics tables or introduce hypothetical future instance-level permissions.
- Link counts to Activity using matching status and time window if genuinely supported. Existing Activity supports status filtering; if adding a simple time filter, keep it bounded and ensure it matches the count semantics (terminal count by completion time). Otherwise leave count cells informational and provide the existing View all link instead of a misleading drill-down.
- Do not poll `System.snapshot/1` for Home: it runs diagnostics and package checks. Add a small caller-aware discarded-job count in the existing System/job administration boundary if needed; administrators can open Operations for full diagnostics.

**Recent operations**

- Reuse `Operations.list_recent/2` with limit five; show operation display name, instance name, execution status and started time. Resolve names using existing BundleRegistry declarations. Use a neutral fallback if a package is missing.
- Link to the corresponding existing Activity filter/list or instance when appropriate; do not invent a nonexistent run-detail page. Do not show raw inputs, output, errors, credentials, Oban args or stack traces.
- Keep existing Activity Log screen and its rerun behavior unchanged except a narrowly scoped matching drill-down filter if required.

**Applications**

- List up to five accessible configured Application Instances via existing Applications API. Link to each default Surface and provide View all (`/applications`).
- Show the human-readable Application name from BundleRegistry and instance name. Do not put version, manifest ID or package infrastructure details on Home.
- For no instances, show a small localized empty state with "Create application instance" only if the caller is allowed to create instances. Use existing `/applications/new` flow.
- If no applicable applications are installed, provide a short explanation and link to relevant existing documentation/administrative screen as appropriate. No new onboarding wizard, welcome panel or automatically created instance.

### 4.3 Refresh and performance

Load on mount. Reuse the existing Activity/Operations timer pattern: `@refresh_interval 15_000`, `if connected?(socket), do: schedule_refresh()`, then `Process.send_after(self(), :refresh, @refresh_interval)` (or the existing equivalent message name) and schedule exactly one next refresh from the periodic handler. A manual Refresh triggers the same bounded read without starting another timer. No new PubSub subscription or broadcast for operation run changes, background worker, materialized view, polling of external systems or live S3 probe. Update transient states without surprising navigation or focus changes.

### 4.4 Baseline code references

- `platform/lib/web/router.ex`: root and Applications currently share IndexLive.
- `platform/lib/web/user_auth.ex`: login, navigation and authorization hooks.
- `platform/lib/web/components/layouts.ex` and `layouts/root.html.heex`: platform shell, logos, breadcrumb.
- `platform/lib/operations.ex`, `operations/runs.ex`: recent visible platform operations.
- `platform/lib/web/live/platform/activities_live.ex`: accessible operation history and status filter.
- `platform/lib/system/monitoring.ex`: admin-only full operational snapshot, not a Home data API.
- `platform/lib/intelligence/approvals.ex`: pending requests (currently unscoped; `count_pending/0` to be added).
- `applications/website_health/lib/runs.ex`: separate application-owned Runs; do not import into platform.

### 4.5 Acceptance checklist

- [ ] Signed-in root and logos reach Home; unauthenticated users still sign in; required password change and intended return-to still work.
- [ ] Existing Applications page, sidebar, applications and all operational routes work unchanged.
- [ ] Needs attention appears first and correctly distinguishes zero, nonzero, unauthorized and unavailable data.
- [ ] Counts reflect the defined time window/scope; historical failed operation counts are not treated as current unresolved business issues.
- [ ] Admin and operator see the same shared pending-approval count and environment-wide operation activity; both can reach Approvals. Only admin receives the failed-job count/link. Failed-job link opens the correct tab; operator cannot access job-queue routes.
- [ ] Recent list is bounded and displays safe human-readable information.
- [ ] New/empty environment provides a practical next step without showing unsupported data.
- [ ] Home looks consistent in current light/dark themes and narrow viewport.
- [ ] Automated LiveView, domain-query, authorization and regression tests pass.

**Stop and commit.** Home now works before any substantial sidebar change.

---

## 5. Phase 2 — Sidebar and navigation organization

**Goal:** reduce permanent navigation complexity without changing existing screen responsibilities. First land the existing platform Settings authorization correction (section 5.3) as a small independently reviewed commit, then restructure navigation. This is a prerequisite within Phase 2, not an additional phase.

### 5.1 Navigation mapping

| Group/position | UI label | Destination or behavior |
|---|---|---|
| Primary | Home | `/` |
| Primary | Applications | `/applications` |
| Primary | Views | `/views` |
| Work | Approvals | `/approvals` (admin and operator; shared operational queue) |
| Work | Activity | `/activities` (existing Activity Log screen and route) |
| Work | Agent | `/agent` (retain contextual Agent button too) |
| Management | Management | One flyout with permitted Resources and Administration links (see wireframe below) |
| Footer | Existing account | Keep current behavior |

Insert Favorites below Home only in Phase 3. Keep existing New Instance shortcut and existing instance links during Phase 2 so removing them never strands users. Hide the generated instance list and duplicate New Instance sidebar shortcut in Phase 3 after Favorites and Home/Application navigation are usable. Preserve instance creation routes and permission rules.

```text
Expanded                      Collapsed
[C] Contexla      ‹           [C]
Home                          [home]
Applications                  [grid]
Views                         [view]
----------------             ------
Approvals                     [check]
Activity                      [list]
Agent                         [sparkles]
----------------             ------
Management      ›             [settings] → same Management flyout
...
[existing account]            [avatar and existing controls]
```

### 5.2 Management flyout

Use one permanent **Management** navigation item for both reusable resources and environment-wide administration. Resources and Administration are visual headings within the same flyout, not nested menus, separate pages, domains or new resource types.

```text
Management  ›  ┌────────────────────────────┐
               │ Management                 │
               │                            │
               │ RESOURCES                  │
               │ [link] Connections         │
               │ [key]  Secrets             │
               │ [web]  Browsing            │
               │ [bell] Notifications       │
               │ ────────────────────────── │
               │ ADMINISTRATION             │
               │ [user] Users               │
               │ [ops]  Operations          │
               │ [list] Job Queue           │
               │ [cog]  Platform Settings   │
               └────────────────────────────┘
```

| Section | Destination | Visibility |
|---|---|---|
| Resources | Connections | Existing permissions |
| Resources | Secrets | Administrator |
| Resources | Browsing | Administrator |
| Resources | Notifications | Existing permissions |
| Administration | Users | Administrator |
| Administration | Operations | Administrator |
| Administration | Job Queue | Administrator |
| Administration | Platform Settings | Administrator |

- Show Management only when at least one permitted destination exists. Filter individual links by existing authorization; hide a section heading and its separator when it has no visible links. Operators can use their permitted resource pages without seeing administrative destinations.
- One click opens the anchored flyout from the expanded label or collapsed settings icon; in mobile mode use the existing drawer conventions. Do not require users to expand another group to reach a page.
- Flyout width about 240–280 px, bounded by viewport height with internal scrolling when necessary; close on Escape, outside click and destination selection. Restore focus when dismissed. Handle keyboard, mouse and touch.
- Keep the existing Administration landing route and other destinations valid, but do not require an extra navigation step through that landing page.
- No third-level sidebar tree, route changes, forced full-page intermediary hub, or dynamic per-user reordering of permanent navigation.
- Keep active indicators on the exact destination and highlight Management when a contained page is active. In the platform shell, use a small module-level `@management_prefixes` list: `/connections`, `/notifications`, `/settings`, `/operations`, `/admin`, `/browsing`, `/secrets`. Match exact path or `String.starts_with?(path, prefix <> "/")` to recognize descendants without false prefix collisions. Use the existing path-only active navigation assign; do not include query strings. Account `/users/settings` and Application Instance settings are not global Management destinations.
- Retain existing sidebar and theme localStorage persistence; do not add a preferences table for them. Existing account footer stays unchanged.
- Keep breadcrumb paths navigable and human-readable. Standardize only the navigation-related title/context contract needed for Favorites; do not rewrite every page header or form.
- Use existing `ui/layout/lib/components/sidebar_nav.ex` or extend its reusable primitives narrowly. The platform shell in `platform/lib/web/components/layouts.ex` supplies the concrete labels, roles and destinations. UI packages must not depend on platform business domains.

#### 5.2.1 Navigation behavior and tooltips (shared by Management and Favorites)

Both menus are **flyout triggers, not destinations**. Clicking Management or Favorites does not change the current URL or unmount the current page. Do not create `/management` or `/favorites` routes, intermediary overview pages, or links on their section headings. Favorites management opens a dialog from the flyout; it is not a separate page. Keep the existing `/admin` route functional for compatible direct links, but remove it as a permanent sidebar item.

| Sidebar or flyout element | Click or keyboard activation | Tooltip |
|---|---|---|
| Primary navigation link (Home, Applications, Views, Approvals, Activity, Agent) | Navigate to its existing destination | Retain the existing navigation hover/focus tooltip behavior |
| Existing Navigation instance link (until Phase 3 removes the list) | Navigate to its Application Surface | Retain current tooltip behavior |
| Management / Favorites trigger | Toggle its flyout; no navigation | Closed, collapsed icon-only mode: show its name. Expanded mode: no redundant tooltip when the label is fully visible. Suppress while the flyout is open |
| Navigable link inside either flyout | Close flyout and navigate to the permitted destination | Use existing tooltip styling when the label/context is truncated or useful additional context is needed. Do not repeat fully visible labels unnecessarily |
| Resources or Administration heading; decorative separators | No action | None |
| Flyout search field, empty state, visible title | Normal field interaction or no action | No navigation tooltip |
| Manage favorites (when implemented in Phase 3) | Open existing-style management dialog, without navigating | No redundant tooltip on the visible text label |

Tooltips describe navigable items and the two icon-only menu triggers; section labels are never interactive. Existing account, theme and collapse controls are outside this change and retain their current accessible labels and tooltip behavior.

**Interaction and placement**

- Use a real accessible button for each flyout trigger (`aria-expanded`, appropriate relationship to its panel) and normal links for destinations. Hover only shows a tooltip; opening a flyout requires click/tap or keyboard activation (Enter/Space). Do not change the route on hover.
- Allow only one sidebar flyout open at a time. Toggling its trigger, selecting a destination, clicking outside, or pressing Escape closes it; opening the other flyout replaces the first. Opening/closing does not mutate navigation history. Use a click-open panel rather than a hover submenu, so it remains open when the pointer moves from the sidebar to its contents.
- Clear the active trigger tooltip when opening the panel and suppress it while its flyout is open. Keep destination links and their tooltips usable. Other primary navigation remains accessible. Preserve the existing single-tooltip behavior; refine tooltip hiding and focus restoration during Phase 2 testing if overlays conflict.
- Preserve the existing tooltip implementation in `ui/kit/lib/components/tooltip.ex` and document-level overlay in `platform/assets/js/app.js`. The existing `side` placement uses the nearest `.shell-sidebar` boundary; for a flyout destination, position the tooltip relative to the actual flyout row/panel rather than the first-level sidebar edge. Ensure it is visible within the viewport, does not cover its own row, and never intercepts clicks. Avoid introducing a second tooltip system.
- Tooltip text is plain text from the link's permitted display name/context, not a secret, raw URL or inaccessible-resource name. Full accessible names must remain available even if visual labels are truncated or a tooltip is suppressed. Hover is not required on touch devices. Preserve focus and keyboard navigation.
- During Phase 2 UI testing, verify navigation, collapse/expand, mobile drawer dismissal, viewport changes, keyboard focus and interaction with existing account and Agent controls. Fix any stale or obstructive overlay state using the same components; do not pre-build a separate tooltip/flyout state machine or a bespoke suppression rule for every event.
- Extend the existing `ui/layout` sidebar primitives with one small reusable sidebar flyout component for both menus. Implement Management in Phase 2 and reuse that component for Favorites in Phase 3, without building a general-purpose menu hierarchy or navigation engine.

### 5.3 Authorization correction directly encountered in review (first Phase 2 commit)

Land and test this security correction independently before changing the sidebar. Confirm existing route and action access with admin/operator regression tests.

- Move platform-wide `/settings` under the existing admin route/live_session boundary (including event authorization), not merely a hidden link. Existing SettingsLive mutates global retention, notifications and instance creation behavior and conditionally renders a raw encryption key. Remove the key value from render/assigns; display only configuration status/source, not the key. Existing account `/users/settings` remains accessible to its owner.
- Keep Secrets, Browsing, Operations, Users and Job Queue admin-only per the existing router. Preserve Connections/Notifications/Views permissions and their existing mutation guards; do not create extra roles.
- Preserve the explicit shared Approvals policy in Phase 1: admin and operator access remains in the existing authenticated platform session. Do not move Approvals into the admin scope or add a new role. Do not treat hiding a menu entry as authorization. No unrelated security redesign.

### 5.4 Acceptance checklist

- [ ] Both admin and operator see only eligible links and can reach existing screens.
- [ ] Settings security correction is independently committed before the sidebar changes; direct access and crafted events do not bypass admin settings restrictions; raw encryption key is never rendered; personal account settings and shared Approvals remain accessible to both roles.
- [ ] All original platform routes and Application Surface routes remain valid.
- [ ] Expanded/collapsed sidebar, mobile drawer, theme and account controls still work, including navigation between LiveViews and controller-rendered Surfaces.
- [ ] One Management item opens a single keyboard-accessible flyout in both sidebar modes; only permitted links and non-empty headings appear, with no overflow on small screens.
- [ ] Management is a button, not a page; hover never opens it, click opens/closes it without navigation, and its destination links close the panel and navigate. No new intermediary route.
- [ ] Existing primary-link tooltips are preserved; collapsed trigger tooltips identify the menu, are suppressed while it is open, and headings/separators have none. Flyout row tooltips are positioned correctly and never obstruct navigation.
- [ ] Current page/ancestor highlighting and breadcrumbs resolve correctly.
- [ ] Home still works and automatically listed instances remain accessible until Phase 3.

**Stop and commit.** The platform still works without Favorites.

---

## 6. Phase 3 — Personal Favorites

**Goal:** allow personal shortcuts to useful pages without expanding or customizing the permanent sidebar.

### 6.1 Final interaction concept

```text
Sidebar:
  Home
  ★ Favorites  ›  ┌─────────────────────────────────────────────┐
  Applications    │ Favorites                                   │
  Views           │ [Search favorites…                        ] │
                  │                                             │
                  │ [globe] Corporate Websites              ›   │
                  │         Website Health · Monitors           │
                  │ [clock] Daily monitoring results        ›   │
                  │         Corporate Websites · Runs           │
                  │ [globe] Homepage monitor                ›   │
                  │         Corporate Websites · Homepage       │
                  │ [link]  Production CMS                  ›   │
                  │         Management · Connections            │
                  │ … scroll within this menu …                 │
                  │ ------------------------------------------- │
                  │ Manage favorites                            │
                  └─────────────────────────────────────────────┘
```

- One permanent Favorites entry. No automatic inline list, even with many Favorites.
- Open without navigating away from current page; Favorites is a button/flyout trigger, not a route. Same collection when sidebar is collapsed (star icon). Reuse the component and interaction/tooltip rules in Phase 2, section 5.2.1. The Management and Favorites flyouts must not remain open simultaneously.
- Menu width approximately 320–360 px on desktop, with a fixed search field/header and footer, scrollable list capped around 360–420 px or available viewport height. On a narrow viewport, fit within width and height of the existing mobile drawer.
- Display meaningful label plus context below it when necessary; truncate long names with accessible tooltip/full label using the shared navigation tooltip rules in section 5.2.1. Show no raw package ID or internal URL as the primary text.
- Search is case-insensitive over title/context. Empty state explains that eligible pages can be added using the star. No matching results gets a simple message.
- Select a row to navigate. Favorites never executes an operation merely by opening its URL.

### 6.2 Add, edit and manage

Use a star (outline when not bookmarked; filled when bookmarked) beside existing page-header/navigation actions on eligible authenticated pages. Provide accessible label ("Add to favorites" / "Remove from favorites"), focus state and successful/error feedback.

```text
┌────────────────────────────────────────────────┐
│ Add to Favorites                           [×] │
│                                                │
│ Name                                           │
│ [Corporate Websites — Runs                   ] │
│                                                │
│ Applications / Corporate Websites / Runs       │
│                                                │
│                              [Cancel] [Save]   │
└────────────────────────────────────────────────┘
```

- Suggested name uses the meaningful current page title plus sufficient application/instance context. Supporting context is readable from the existing page header and routing metadata; if unavailable, restrict bookmarking to a page with a reliable label rather than guessing.
- User can edit the name before saving and later rename it. Same application can have several bookmarks with different destinations and titles. Example: "Corporate Websites — Monitors", "Corporate Websites — Runs", "Homepage — Corporate Websites".
- A single **Manage favorites** dialog reached from the flyout allows rename, move up/down, and remove. Using accessible buttons is sufficient; drag-and-drop is not a requirement. Search/bounded list must remain usable with many entries.
- Reordering changes one per-user order. Do not add placement flags, folder hierarchy, category editor or separate Home collection.
- Do not put Favorites on Home or add a dedicated Favorites landing page.
- For published Views, provide a bookmark action on eligible published rows in existing Views management (destination `/v/:slug`, not preview); do not add operator chrome to public/authenticated audience layouts.

### 6.3 Persistence and ownership

Introduce a single `user_bookmarks` migration and schema under Identity, following existing UUID, time and naming conventions.

| Field | Required | Purpose |
|---|---|---|
| id | Yes | UUID |
| user_id | Yes | FK to users, delete with owner |
| path | Yes | Canonical, eligible internal read destination |
| title | Yes | User-editable meaningful label |
| context | Optional | Safe display breadcrumb or instance context |
| icon | Optional | Existing supported Kit icon; use star fallback |
| position | Yes | Single per-user sort order |
| inserted_at, updated_at | Yes | Existing timestamp conventions |

- Unique index on `(user_id, path)`; ordering index on `(user_id, position)`. Use deterministic tie-breaker. Validate non-empty titles, length limits and reasonable bounds for labels/paths. A cap such as 200 per user is a recommended guard against unbounded lists; do not add configuration UI.
- Identity owns list/add/rename/reorder/remove functions with existing UserContext and ownership checks. Never accept another user ID as the acting owner. Keep reorder atomic; only owned IDs can be modified.
- Treat canonical destination identity as separate from display name: identical normalized path is one favorite; distinct meaningful resource or page paths may coexist. Handle concurrent duplicates safely.
- Do not persist entire query strings or browser history. Allow only needed, explicitly recognized stable parameters per registered Application and Surface (see table below). Order accepted parameters consistently, drop only explicitly known non-semantic tracking/temporary/filter parameters when safe, and reject unknown/sensitive ones rather than silently bookmark the wrong page.
- Reject external/protocol-relative URLs, schemes, malformed or encoded escape paths, credentials, control characters, arbitrary redirects, downloads, callbacks, API endpoints, action routes, temporary creation/edit forms and preview URLs. A bookmark stores a relative navigation destination, never a command or an access token.
- Only eligible authenticated platform pages and registered instance-role Surfaces should expose the star. Use a small platform-owned eligibility check against existing router and BundleRegistry, not a new registry/domain. Validate instance via current Applications API; enforce recognized navigation parameters with the existing owning Application/route constraints. For future unsupported complex app URLs, omit the star until there is a concrete need; do not add a generic SDK resolver.
- Validate destination eligibility/access on creation and rendering where possible through existing domains. Recheck known role/resource availability; hide names and links for destinations no longer authorized. For nested app-specific objects that can only be checked in their owning Surface, the destination must keep normal access/existence checks. A stale link may fail safely with existing not-found handling and can be removed in Manage; no background global link scanner or cross-domain resource registry.
- Preserve existing View audience authorization and unpublished behavior. Bookmarks never grant authorization or extend a session. Do not issue arbitrary HTTP requests to validate bookmark paths.

#### 6.3.1 Stable Application Surface parameters

The reviewed manifest and `surface_params` consumers at `f811900` use the following stable navigation values. Use a small, explicit route-specific allowlist in the platform web eligibility/canonicalization code, keyed by existing application ID and Surface path. Check current code before implementation; do not introduce SDK declaration changes or a generic URL registry.

| Application | Registered Surface path | Allowed query values |
|---|---|---|
| Website Health | `monitor` | Required `monitor_id`; optional explicitly URL-encoded `tab` — one of `overview`, `pages`, `checks`, `schedule`, `issues`, `settings` |
| Website Health | `runs` | Optional `run_id` (specific Run detail rather than the Runs list) |
| Website Health | `monitor_runs` | Required `monitor_id`; optional `run_id` (specific Run for that monitor) |
| Content Feeder | `runs` | Optional `run_id` |
| Content Integrity Monitor | Existing eligible instance Surfaces | No stable `surface_params` query values identified in the reviewed code; bookmark the registered page path only |
| Other eligible instance Surfaces | Existing registered paths | No arbitrary query parameters; support only confirmed existing stable destinations |

Validate identifier shape (UUID for the reviewed IDs), required keys and any enumerated value; reject duplicate, malformed or unexpected parameters. Retain the owning Surface's existing instance/monitor/Run existence and ownership checks. The reviewed run detail Surfaces already check their Run against the instance or monitor. Do not change those app flows or add resource lookup dependencies in Identity. If a legacy redirect such as Website Health's configuration Surface leads to the Monitor settings tab, use the final eligible Monitor URL rather than adding another bookmarkable alias. The monitor tab parameter is supported only when already present in the actual URL: do not add URL synchronization to internal tab events or persist transient UI state just for Favorites. Content Feeder and Content Integrity Monitor remain optional packages, not new release deliverables.

### 6.4 Implementation notes: shared shell

The authenticated shell currently lives in `platform/lib/web/components/layouts/root.html.heex` outside the page LiveView, with current path assigned via router and LiveView navigation hooks. Application Surfaces are controller-entry pages via `ApplicationSurfaceController`, which calls `Phoenix.LiveView.Controller.live_render/3` for the application-owned LiveView; the shared root shell is outside that LiveView. Account and sidebar behavior already use platform JavaScript.

- Implement the Favorite control/flyout in existing shell/header presentation, with platform-authenticated persistence boundary. For shared root-shell interactions not handled by a platform page LiveView, use a small authenticated, CSRF-protected controller and the existing layout JavaScript. Send same-origin mutation requests with `fetch()`, the session and `x-csrf-token` read from the existing `<meta name="csrf-token">` in root.html.heex (app.js already reads that token). Enforce authentication, password-change and ownership rules server-side. Do not add a new nested LiveView to Application Surface pages, change their SDK callbacks or create a general-purpose UI event bus.
- Ensure the current destination is derived correctly on normal navigations, LiveView transitions and patches. Existing navigation hook records only `URI.parse(url).path`; resource IDs in approved query parameters (e.g. `monitor_id`) must not be lost. Keep a sanitized bookmark destination separately; do not replace the existing active-nav path with raw query contents.
- Shared UI components accept presentation data/callbacks only. They must not depend on Identity or platform web modules. Applications do not need new Favorite callbacks or their own tables.
- As a final step, remove the automatically generated application instance list and duplicate New Instance sidebar shortcut. Keep the Applications page, Home list, existing create routes and context-specific Application navigation. Do not remove instance assigns if the Agent panel or other callers still use them.

### 6.5 Acceptance checklist

- [ ] Migration, DB ownership/unique constraints and user-scoped operations tested.
- [ ] Add/remove works on supported platform screens (e.g. Connections, Activity) and Application instance/monitor/Run list Surfaces.
- [ ] Three different bookmark destinations in one Application show distinguishable labels and open correctly (including monitor_id). Also test distinct Runs list/detail URLs, monitor-specific Runs with both IDs, explicitly URL-encoded known monitor tabs, Content Feeder Run IDs if available, and rejection of invalid/wrong-Surface parameters; verify that controller-entry Surface stars use authenticated CSRF-protected mutations without a nested LiveView.
- [ ] Same destination cannot produce duplicate bookmarks; names can be customized.
- [ ] Favorites persists across refresh, relogin and supported devices; two users have separate lists.
- [ ] Rename/reorder/remove works; rejected ownership attempts make no changes.
- [ ] Reordering is deterministic; 100–200 entries scroll/search without extending the sidebar or obscuring its footer.
- [ ] Flyout and dialog work with keyboard, collapsed sidebar, mobile drawer and both themes. Favorites opens without changing the route; Manage favorites opens its dialog without creating a page. Switching between Favorites and Management closes the other flyout, clears stale trigger tooltips and preserves usable destination-link tooltips.
- [ ] Unauthorized, external, dangerous, malformed and sensitive URLs rejected. Admin's saved admin-only destination is not disclosed after demotion. Deleted/disabled targets fail safely and can be cleaned up.
- [ ] Published View shortcut opens the audience page without admin chrome; unpublished/inaccessible targets fail safely.
- [ ] Applications and instance creation remain accessible from Home/Applications after removing generated instance links; Agent context still works.
- [ ] No changes to application SDK contracts, published View audience UI or app-specific domain data.

**Stop and commit.** Favorites is complete without changing Home into a bookmark dashboard.

---

## 7. Phase 4 — Integration and polish

**Goal:** verify the integrated experience, not to add features.

### Automated acceptance

- [ ] Platform compile, formatting and full existing unit/LiveView tests pass.
- [ ] UI Kit and UI Layout tests pass for changed shared components.
- [ ] Website Health and relevant SDK/Surface regression tests pass.
- [ ] Correct sign-in return path and first-login password change; admin/operator route and event authorization.
- [ ] Shared approvals and environment-wide operation counts for both current roles; administrator-only job count; safe projections, empty/no data state, time bounds and link semantics.
- [ ] Test route compatibility across LiveView and controller-rendered Application Surfaces; bookmark current-path synchronization.
- [ ] Existing public/authenticated published Views continue rendering without platform shell.

### Short Windows manual acceptance (once Phase 4 build is available)

Use an existing disposable configured environment; do not require a fresh infrastructure configuration or an additional domain implementation. Rebuild the same Windows distribution using the established release procedure if needed.

| Step | Action | Expected result |
|---|---|---|
| 1 | Sign in as administrator; open logo and root | Home opens, attention first; current account and appearance unchanged |
| 2 | Review Home with no activity and with existing runs | Neutral no-data state or accurate status/time; no fabricated data |
| 3 | Follow approval/failed-job/Activity links, where data exists | Correct screen, filter and permissions |
| 4 | Open Applications, Website Health and run/monitor screens | Existing functionality and tabs intact |
| 5 | Hover primary links and the collapsed Management icon, then click Management; move into its flyout, hover any truncated link, click Connections, and repeat in both sidebar modes | Existing link tooltips work; hover does not open a menu. Click opens one flyout without changing the page, trigger tooltip disappears, headings have no tooltip, permitted links work, panel closes on navigation/Escape; no overlay clipping or obstruction |
| 6 | Favorite Connections plus monitor and instance Runs pages | Distinct names and correct destinations; persistence after refresh |
| 7 | Switch between Management and Favorites; click Manage favorites, then rename, reorder, search and remove Favorites | At most one flyout, no stale tooltip or route change until destination selection, management dialog works; same order and labels after relogin; sidebar height unchanged |
| 8 | Sign in as operator / second user | Separate favorites; same shared approval and operation counts; no failed-job count, Platform Settings or unauthorized admin entries |
| 9 | Toggle light/dark, collapse sidebar, reduce viewport width | Existing behavior, readable layouts, no clipping |
| 10 | Open a published Status Page and a private Health Dashboard with appropriate identities | Existing audience rendering and authorization intact |

For absent approval/failed-job data, rely on automated seeded tests or a controlled disposable fixture; do not create artificial production failures merely to test the UI. Record screenshot evidence and genuine failures, fix them within the original scope.

---

## 8. Delivery rules and completion gate

For each phase:

1. Read this plan and applicable AGENTS.md files. Confirm reviewed baseline/current code and flag material conflicts before editing.
2. Implement only that phase and direct required corrections. No speculative additions.
3. Run targeted automated tests and relevant full suites; report actual pass/fail counts and commands. If an environment limitation prevents verification, state it plainly.
4. Capture the changed desktop screen and, where relevant, the collapsed sidebar/dark theme or equivalent test evidence. Compare against wireframes for hierarchy, behavior and use of the existing theme, not pixel matching.
5. Update the checklist with actual results and commit only the intended changes. Report commit, changes, tests and known limitations.
6. Keep the next phase unstarted until the user authorizes it.

The implementation is finished when all four phase acceptance checklists are satisfied, the existing platform/app functionality remains working and the operational Home plus navigation plus Favorites can be used in the Windows release. No new domain or redesign phase should be introduced.

## 9. Explicitly deferred

General form/UI redesign; Website Health operational information architecture; public View presentation; global search; recent-visit tracking; personalized landing pages; customizable widgets/section layouts; bookmark folders; team/shared favorites; dashboard analytics; new user roles; CLI/Secrets/Artifacts/Views lifecycle changes. Treat these as separate future decisions, not hidden acceptance requirements.

## 10. Research references (interaction patterns, not visual templates)

- Apache Airflow UI Overview: https://airflow.apache.org/docs/apache-airflow/stable/ui.html — operational landing page, statuses and drill-downs.
- n8n Insights: https://docs.n8n.io/administer/observe-and-log/track-usage-with-insights — execution summaries and detailed views.
- n8n Favorite items: https://docs.n8n.io/build/manage-workflows/favorite-items — personal resource shortcuts, permissions and limits.
- Power Automate Home: https://learn.microsoft.com/en-us/power-automate/getting-started — stable navigation with pinnable destinations.
- Grafana Navigation Bookmarks: https://grafana.com/whats-new/2024-08-23-navigation-bookmarks/ — quick access to useful pages.
- Jira For you: https://support.atlassian.com/jira-software-cloud/docs/what-is-the-for-you-page/ — prioritize user-relevant work and decisions.

The Contexla wireframes and behavior above are original proposals, not copies of those interfaces.

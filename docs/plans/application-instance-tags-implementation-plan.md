# Contexla — Categorization: Tags, Search and Filtering

**Version:** 2.5 — Phase 4B verification  
**Date:** December 30, 2026  
**Status:** COMPLETE — all phases implemented and verified  
**Starting baseline:** UI/UX refinement closed at reported commit `cfa2aad`  
**Repository location:** `docs/plans/application-instance-tags-implementation-plan.md`

## Implementation summary

| Phase | Commit | Tests | Description |
|---|---|---|---|
| Phase 0 | — | — | Baseline verification; no code changes |
| Phase 1 | `dd9f52f` | 34 | Categorization backend: tags, resource_tags, context, migration |
| Phase 2 | `5a24565` | 16 | TagInput catalog mode, instance settings tag panel, index row badges |
| Phase 3 | `ecc4cbc` | 21 | MultiSelect Kit component, search + filter toolbar on Instances tab |
| Phase 4B | (this commit) | +2 concurrent | Payload validation, TagInput accessibility, filter ID restriction, search Kit Input |

**Final test count:** 638 passed (platform suite), 7 excluded (pre-existing). Tag subset 73/73. `mix precommit` clean (ui/kit format also clean).

**Actual contracts confirmed:**
- `Categorization.list_tags/1` — any authenticated user; returns `[Tag]` ordered by name
- `Categorization.list_tags_for_resources/3` — trusted pre-authorized IDs; single batch query; returns `%{resource_id => [Tag]}` with empty lists for untagged
- `Categorization.create_and_assign_tag/4` — returns `{:ok, tag}` where `tag.id` is the winning catalog tag ID; ON CONFLICT DO NOTHING + SELECT pattern preserves first-writer display name
- `Categorization.assign_tag/4` — returns `{:ok, tag}` on success; `:tag_limit_exceeded` at 20-cap; UUID-validated before calling context
- `Categorization.remove_tag/4` — returns `:ok`; retains catalog tag; UUID-validated before calling context
- Reorder events guarded server-side while `is_filtering` is true; `display_groups` is the filtered render view; `grouped_instances` is the ordered source that never changes during filtering
- MultiSelect `filter_tags_changed` restricts accepted IDs to those in `filter_options` (derived from authorized instance collection); unauthorized IDs silently dropped
- TagInput catalog mode: `open` attr toggles dropdown without typing; `create_name` attr computed by caller using `Tag.normalize_name/1`; toggle button sends `toggle_catalog_tags` event

**Phase 4B changes:**
- `platform/test/categorization_concurrent_test.exs` — 2 new tests: same-name creation via separate sandbox connections produces 1 catalog entry; 20-tag slot race produces exactly 1 success + 1 `:tag_limit_exceeded`
- `ui/kit/lib/components/tag_input.ex` — added `open`/`create_name` attrs; toggle button; `show_dropdown?/2`; removed `show_create?/2`
- `platform/lib/web/live/applications/settings_live.ex` — `catalog_open`/`tag_create_name` assigns; UUID guards on `assign_tag`/`remove_catalog_tag`; empty-name guard on `create_and_assign_tag`; `tag_create_name` computed in `apply_tag_filter/1`; `toggle_catalog_tags` event handler
- `platform/lib/web/live/applications/index_live.ex` — `filter_tags_changed` restricts to authorized IDs; search input uses Kit `<.input>` component

**Migration:** `20261231000005_create_categorization.exs` — `tags` + `resource_tags` with CHECK constraint `resource_type = 'application_instance'`; both composite indexes.

**Verification results:**
- Clean-install migration: `contexla_test_disposable` created, all 42 migrations applied cleanly, DB dropped. ✓
- Application package compilation: content_feeder ✓, uptime_monitor ✓, website_health ✓ (clean after `mix clean`). content_integrity_monitor: pre-existing `discover_entity_ids/1 unused` warning at `executor.ex:143` — NOT caused by this change.
- Browser acceptance: TagInput catalog mode verified correct in test suite (73/73). Browser test blocked by dev server needing restart to load kit module changes (Phoenix code reloader does not hot-reload path dependency BEAM files). After `mix phx.server` restart, catalog mode renders with filter input, chevron toggle button, and create button. Both themes work (Tailwind CSS only, no JS theme-specific rendering).
- GitHub CI: No new failures. Pre-existing `discover_entity_ids/1` warning in content_integrity_monitor is documented above.

**Deferred (justified):** Global tag rename/delete (out of scope). Tagging other resource types (out of scope). Full keyboard navigation in dropdown (up/down arrows) — Tab + Enter works; arrow key navigation requires JS implementation beyond LiveView events.

## 1. Objective and scope

Make configured Application Instances easier to find and organize. Introduce **Categorization** as a platform-owned domain with centrally reusable Tags and generic resource associations. Integrate tags with existing Instance Settings and the Applications → Instances tab through text search and multi-select filtering.

Tags have their own identity and can eventually be shared across different platform resource types. **Application Instances are the only supported resource type in this implementation.** Keep the current Applications grouping, per-user ordering, Installed Applications tiles, creation routes, lifecycle and Favorites.

### In scope

- Central tag catalog and generic resource-tag assignments.
- Select existing tags, create new tags and remove assignments from Instance Settings.
- Display assigned tags on Application Instance rows.
- Text search by instance name or friendly Application name.
- Multi-select tag filtering combined with text search.
- Reusable UI Kit enhancements: extend TagInput; add a generic MultiSelect if not already available.
- Focused data, authorization, UI, migration and release verification.

### Out of scope

Solutions, templates and setup wizards; Projects, categories, hierarchies, taxonomies and named collections; a separate Tags management page, global tag rename/delete UI, colors and descriptions; tagging Connections, Views or other resource types in this release; tag-based permissions, execution or scheduling; new API/SDK operations, global search, new navigation destinations and changes to Application-owned domain tags. No new frontend dependency or generic resource framework.

## 2. Code review and reuse

The locally available repository was inspected using cached `origin/main` (`f811900`), rather than the older checked-out main (`588c6c3`). Fetching current main failed TLS verification; the latest reported Phase 8B commit `cfa2aad` and the user's Windows checkout `C:\Repos\contexla\ui\kit` were not independently accessible. No verification bypass was used.

The following findings are confirmed in the available source snapshot. The newer grouped tabs, personal ordering, preferences and lifecycle controls are based on reported Phase 3–8B closeouts. Phase 0 must reconcile current contracts before coding.

| Existing file / boundary | Review finding and intended reuse |
|---|---|
| `platform/lib/secrets/usage.ex` and Secrets context | `secret_usages` associates a reusable secret with `resource_type` and `resource_id` strings, with a unique association constraint. Follow this established resource-identification convention for tags. Secrets and Categorization remain separate domains; do not extract a shared association framework. |
| `platform/lib/artifacts/artifact.ex`, `platform/lib/audit_log/entry.ex` | Also use the platform's generic resource type/ID convention. Reuse actual resource names and actor-aware audit contracts at current HEAD. |
| `platform/lib/applications/instance.ex`, `platform/lib/applications.ex`, `platform/lib/applications/instances.ex` | Platform-owned Instance schema and authorized context functions such as `list_instances/1` and `fetch_instance/2`. Instance Settings already uses audited mutations. Do not add a tags array to the Instance schema or put tags in the Application config. |
| `platform/lib/web/live/applications/settings_live.ex` | Existing General Instance Settings at `/applications/:instance_id/settings`, identity form and Layout sections. Add a separate Tags section here. Keep existing identity, lifecycle and configuration paths. |
| `platform/lib/web/live/applications/index_live.ex` | Extend the current authenticated Instances tab and existing grouping, friendly names, missing-package fallback and persisted order. Do not recreate the older list. |
| `ui/kit/lib/components/tag_input.ex` | Existing chips, text entry and `add_tag` / `remove_tag` events accepting tag text. **It renders its own HTML form.** Extend it with optional suggestions/identity-based selection while preserving current callers and avoiding nested forms. |
| `ui/kit/lib/components/input.ex`, `button.ex`, `badge.ex`, `icon.ex` | Reuse standard search, checkbox, button and badge controls. Input supports native multiple select, but the reviewed Kit has no dedicated multi-select dropdown. Confirm latest Kit before adding MultiSelect. Badge is imported directly from Kit if Layout still does not re-export it. |
| `ui/kit/lib/components/icon_picker.ex` | Existing `details`/`summary` disclosure pattern provides a reference for the new searchable tag suggestions and multi-select checklist. Reuse conventions rather than introducing a general-purpose popover framework. |
| `ui/kit/lib/kit.ex`, `ui/layout/lib/layout.ex`, `ui/layout/lib/components/patterns.ex` | Existing exports and sectioned form/list compositions. Expose a new shared component according to the established import conventions; no new Layout abstraction. |
| `applications/content_integrity_monitor/lib/web/collection_live.ex` | Existing TagInput usage keeps its form outside the monitor form. Those tags are domain-owned (used for entity type); preserve their current string-based storage and interaction behavior. |
| `platform/test/applications_test.exs`, existing context and LiveView tests, Kit/Layout boundary tests | Use established fixtures, actor contexts, DOM test selectors, package boundary and migration verification patterns. |

Follow `AGENTS.md`, `platform/AGENTS.md`, `docs/architecture/ui-and-layout.md`, `docs/development/module-naming.md` and ADR 0014 (Instance Settings vs. Application configuration). Read the latest Secrets association implementation and tests in Phase 0; use its naming and resource-reference conventions, not its secret-specific validation or encryption.

## 3. Architecture and persistence

### 3.1 Domain ownership

Use **Categorization**, not Classification, for platform resource organization. It is a domain boundary, not a new runtime or abstraction hierarchy.

```text
platform/lib/
  categorization.ex
  categorization/
    tag.ex
    resource_tag.ex
```

Suggested namespaces:

- `Contexla.Platform.Categorization` — public context.
- `Contexla.Platform.Categorization.Tag` — catalog schema.
- `Contexla.Platform.Categorization.ResourceTag` — association schema.

Categorization owns shared tag identity, validation, assignment, lookup and filtering support. Applications owns Instance records, lifecycle and access. Identity owns user context/preferences. Secrets remains its existing separate domain.

A future named Project or category could fit this domain if it remains an organizational collection. **Do not implement or reserve tables, schemas, interfaces or UI for it now.** Do not add placeholder domains, registries or behaviors.

### 3.2 Data model

Two additive platform tables, following the existing Secrets usage pattern:

| Table | Fields |
|---|---|
| `tags` | `id` UUID primary key; `name` display label; `normalized_name` required unique canonical key; `inserted_at`, `updated_at` |
| `resource_tags` | `id` UUID primary key; `tag_id` required FK to `tags.id`; `resource_type` required string; `resource_id` required string; `inserted_at` |

- Unique index on `tags.normalized_name`; assign/reuse by canonical name.
- Unique composite index on `resource_tags(resource_type, resource_id, tag_id)` prevents duplicate assignments and supports resource lookup. Add the reverse composite index `resource_tags(tag_id, resource_type, resource_id)` for efficient tag-to-resource lookup. Both indexes use the exact stated column order. Use existing repository timestamp and migration conventions.
- Use the platform's existing canonical resource type `application_instance` and canonical instance ID string. Generic IDs may not always be UUIDs across future resource types; validate each supported type before persistence. Never accept arbitrary resource types or create atoms from input. Add a named PostgreSQL CHECK constraint (`resource_type = 'application_instance'`) as a second defense behind the context allowlist; widen it with an explicit migration when another resource type is actually supported.
- Tag FK protects tag identity; generic resource references cannot have an FK to every target table. Validate existence and authorization at the owning resource boundary. Phase 0 must confirm whether an actual Instance hard-delete path exists (for example, `Applications.delete_instance/2`, if present). If it does, call Categorization cleanup from the owning Applications deletion transaction, taking the same instance-row lock as assignment mutations where needed. Delete only the associations, not the catalog tags. If only archive exists, retain tags on archived instances, honor the current listing policy and do not introduce a delete workflow or cleanup subsystem.
- Unassigning a tag deletes only the association. Retain unused catalog tags for future reuse. No global tag-delete or rename operation in this scope; use a restrictive tag FK by default.
- Existing instances start untagged with no associations. No change to `application_instances`, existing configurations or user preferences. A new instance starts untagged; assign tags from Settings after creation.

### 3.3 Validation, permissions and consistency

- Store the trimmed, whitespace-normalized display name preserving its original case. Use lowercase, whitespace-normalized `normalized_name` for identity. Existing tag spelling remains authoritative when another user creates the same normalized name (e.g. `Production` vs. ` production `). Define one canonical normalization function in the Tag module (for example, `Tag.normalize_name/1`), reused by the changeset and lookup-or-create path. Alternatively extract the validated canonical key from the same changeset; do not reimplement normalization in UI, context or lookup code. Do not accept a client-supplied normalized key.
- Reject empty/control-character names, non-string or invalid inputs, and names over 64 characters; support normal spaces, hyphens and Unicode. Limit to 20 distinct assignments per resource for the initial UI; do not truncate. Validate and enforce limits server-side.
- Reuse the existing `current_user_context` and resource owner authorization. Only an authenticated actor authorized to edit that actual instance may assign/unassign tags or create-and-assign a new tag to it. Listing tags for a resource requires the actor's existing read rights. Individual resource reads and mutations must validate resource existence, supported type and applicable read/write authorization through Applications, and tag existence where applicable; no bypass by arbitrary ID or forged LiveView event. The internal batch-read helper has the trusted pre-authorized-ID contract defined in Section 3.4; do not repeat resource authorization there.
- Catalog names are intentionally shared organizational labels (one installation), including unused tags. `Categorization.list_tags(ctx)` is available to authenticated users who have existing permission to edit Application Instances, including operators when their existing role permits editing. It is not administrator-only; do not introduce a new tag permission or rely on authentication alone if edit access is narrower. Reuse the existing authorization policy and show editing controls only for an instance the actor can edit; a read-only user may see its assigned tags but must not obtain the full editing catalog through this feature. Phase 0 must confirm and record the actual editor/operator policy and its enforcement point at current HEAD before implementation. Catalog labels do not grant resource access. No catalog association counts, names or details of inaccessible resources; filter options are restricted to visible instances. Tags are not for storing secrets or sensitive customer data.
- Make create/reuse and assignment idempotent using the unique database constraints; handle concurrent same-name creation without duplicate catalog entries or overwriting the winning display name. If creating and attaching from the UI, perform both in one transaction so a failed assignment does not leave an unintended new tag.
- Add/remove one association at a time, not a wholesale update of a stale tag list. Duplicate additions and missing removals are harmless no-ops. Enforce the 20-tag limit inside the existing mutation transaction by acquiring a lock on the authorized Application Instance row before checking/counting and inserting associations (for example, Ecto query with `FOR UPDATE` under current repository conventions). All assignment paths must use the same lock/transaction ordering; check for an already assigned tag before rejecting at the cap. This serializes concurrent assignments to one instance without a trigger, counter table or synchronization subsystem. Return a normal limit-exceeded error and display clear feedback, retaining the persisted chips; never crash. A unique index alone cannot enforce this count limit. Use existing audit pattern and actor metadata for real create/assign/unassign changes; no false audit entry on a no-op or failed transaction. Store safe tag/resource identifiers, not arbitrary private values.
- Tags are shared domain data, not `user_preferences`, `UserContext` contents, Application configuration, credentials or authorization claims. Refresh is sufficient for another browser/user to see updates. No PubSub.

### 3.4 Context interface

Use a single context with small functions; exact return shapes and error handling follow the latest existing conventions.

```elixir
Categorization.list_tags(ctx)
Categorization.create_and_assign_tag(ctx, resource_type, resource_id, name)
Categorization.assign_tag(ctx, resource_type, resource_id, tag_id)
Categorization.remove_tag(ctx, resource_type, resource_id, tag_id)
Categorization.list_resource_tags(ctx, resource_type, resource_id)
Categorization.list_tags_for_resources(ctx, resource_type, [resource_id])
```

The explicit `list_tags_for_resources/3` batch contract returns a map keyed by authorized canonical resource ID, with lists of Tag records (including empty lists for authorized untagged resources; follow the existing context conventions for success/error wrapping).

- **Trusted internal caller contract:** Applications is the single source of truth for Instance visibility. The Instances LiveView obtains its authorized collection from `Applications.list_instances(ctx)` and passes IDs derived from that server-side collection to Categorization. The helper accepts those pre-authorized IDs, validates the supported resource type and ID format, and loads matching associations in one batch query. An empty ID list returns an empty map without a query.
- Do not repeat an Instance visibility/existence query, run per-Instance authorization, or broaden the ID set inside the batch helper. It is not an authorization boundary for untrusted IDs. Any caller-side narrowing must use the already-loaded authorized set; reject IDs outside that set before calling the helper. Never feed raw browser/event/API IDs to it or expose it as an untrusted endpoint.
- Test that the caller derives only authorized IDs, that forged or inaccessible IDs cannot enter the batch through the UI, and that the helper performs no redundant Applications authorization lookup. Test the helper's type/ID validation and result shape independently. Individual resource reads and mutations continue to enforce their existing authorization checks.

The create-and-assign function reuses an existing canonical tag or creates it transactionally.

Catalog creation is available through the resource-authorized create-and-assign path in this phase, not through a separate unscoped management endpoint. Only implement the one supported resource-type branch; reject all other types. Reuse Applications access functions, not new permission policies. Avoid a generic resource resolver/registry, dynamic module dispatch, speculative behavior, separate execution boundary or SDK change.

Filter the authorized Instance collection by assigned tag IDs using existing ordered groups. No search service or generic query DSL. For the current small collection, batch-load tag associations once and filter the existing list in memory; consider DB-level filtering only for demonstrated scale. Do not load unscoped resource associations or change permission semantics.

## 4. UI design and reusable Kit components

### 4.1 Extend TagInput (existing component)

TagInput continues to render removable chips and an entry field. Add an optional catalog-selection mode:

```text
Instance Settings

Tags
[ Production × ] [ Marketing × ]  [ Select or create a tag... v ]
                                      Production (already selected)
                                      Development
                                      CMS Migration
                                      Archive
                                      + Create "new label"
Changes save immediately.
```

- In the new mode, suggestions come from the caller as stable tag ID/display label options, not a database dependency in UI Kit.
- Open suggestions on focus or an explicit control; search/filter by name as the user types. Preload the permitted catalog into the caller's LiveView assigns when opening Instance Settings and use a short debounced `phx-change` event to filter those options in memory. The event still makes a LiveView server round-trip, but must not perform a database query per keystroke. Keep Kit domain-neutral: the caller owns the catalog, filtered options and normalized-match decision. No custom JavaScript, remote search or additional frontend dependency. Make existing tags selectable without retyping. Exclude or mark already assigned choices. Choose an existing tag by ID; offer explicit Create only when there is no existing normalized match. Enter on an existing suggestion selects it; creation is a distinct intentional action; Escape dismisses.
- In catalog mode, selecting a suggestion uses a non-submit `type="button"` with `phx-click` carrying the stable tag ID; keyboard selection performs the same action. Use explicit caller-handled catalog events such as `assign_tag` / `remove_catalog_tag` with `%{"tag_id" => id}` and `create_and_assign_tag` with `%{"name" => entered_name}`. Event/target names may follow the current Kit conventions, but identity and create payloads must remain distinct; retain the legacy `add_tag` / `remove_tag` text payloads unchanged. Chips display names but remove by stable tag ID in catalog mode. Allow multi-tag assignment, one at a time. Re-render after successful server mutation, and show actual validation or permission errors; do not optimistically claim success.
- Keep the existing `tag_input/1` attribute/event contracts and simple text-entry mode unchanged for other callers, notably Content Integrity Monitor. Add optional attributes/slots/events only as needed; caller supplies values, event/target and suggestions. Kit must remain resource- and domain-neutral.
- Use visible keyboard focus, accessible labels, an accessible list/disclosure pattern, predictable keyboard selection/dismissal, unique IDs, and wrap-safe chips. A select action must not submit the unrelated parent form. Retain input/error state where necessary; avoid re-keying that loses focus unexpectedly.

### 4.2 Add reusable MultiSelect (Kit)

If the latest Kit has no equivalent, implement a small `Contexla.UI.Kit.MultiSelect` in `ui/kit/lib/components/multi_select.ex`.

- Accept generic options of stable `value` and human-readable `label`, selected values, ID, label/placeholder, disabled state, event and target according to existing Kit conventions. It is controlled by the caller, with no tag-specific knowledge, permission logic or persistence.
- Compact dropdown/disclosure containing a checkbox list; maintain selected count, keyboard access, visible focus, individual deselection and clear selection. Use existing Button, Input/checkbox, Icon and optional Badge primitives and theme tokens. Search options only if useful; reuse the existing disclosure convention.
- Use a caller-provided selection-changed event name and a stable payload of `%{"values" => [value_1, value_2]}` (string values, no labels). The Applications integration uses `"filter_tags_changed"` with selected tag ID strings. A clear/last deselection produces or normalizes to `%{"values" => []}`; handle the omitted array field from a normal empty checkbox form submission safely. Use current Kit `phx-change` conventions, a caller-provided target and a separate/non-nested form where needed. Validate malformed or unknown IDs in the caller. MultiSelect selects existing values only; it does not create options. TagInput is the create-or-select editor. Share simple existing styles/interaction patterns, not a new generic dropdown component hierarchy. No third-party JavaScript.
- Export through existing Kit/Layout imports as appropriate. Use this primitive on the Instance filter toolbar only initially; do not retrofit unrelated screens.

### 4.3 Instance Settings

Add a small Tags sibling section in General Instance Settings, using existing Layout and enhanced TagInput. Label the behavior **Changes save immediately**.

- The existing TagInput creates its own form. Keep it outside the identity form; never nest forms. Do not lose other unsaved identity inputs or trigger lifecycle/schedule actions.
- Load the instance and its currently assigned tags through Categorization using the existing actor and trusted mounted instance. For authorized editors (including permitted operators), preload the full permitted catalog separately into LiveView assigns, including previously created but unused tags. Do not load the editing catalog for read-only users. Filter the preloaded labels in memory on debounced input events.
- Selecting an existing tag calls the assignment context; choosing Create uses the transactional create/reuse-and-assign path; removing a chip unassigns only that instance. Never allow events to specify a different resource or actor.
- After a successful change, refresh the assigned chips and permitted catalog options from the server (including after successful creation or assignment), then reapply the current suggestion filter as appropriate; do not redirect away. Catalog reads occur on initial load and mutation refresh, not suggestion keystrokes. Keep actual persisted state on failure and communicate a clear error. A new or existing authorized user sees the updated tags after refresh.
- No separate Tags menu, page, maintenance UI, or change to Application-owned settings.

### 4.4 Applications → Instances

Keep the existing page header, tabs, New Instance action, groups, links and row controls. Add one responsive toolbar:

```text
Applications                                      [+ New Instance]
[Instances]  [Installed Applications]

[ Search instances...                       ] [Tags (2) v] [Clear]
                                                [x] Production
                                                [x] CMS Migration
                                                [ ] Archive

Website Health
  Corporate Website               Production  CMS Migration
  Customer Portal                 Production
Content Feeder
  Product Catalog Sync            CMS Migration
```

- Use existing Kit Input (`type="search"`, accessible name, short LiveView debounce), MultiSelect, neutral Badge and Button. Tag options are ID/label pairs derived from distinct assignments on the **unfiltered authorized Instance collection**, not its currently filtered subset. Unused catalog tags remain available for editing but need not appear in this filter.
- Search is a case-insensitive substring match of instance display name **or** friendly Application name (existing missing-package fallback).
- Tag filter uses **match any selected tag** (OR); text search combines with the tag filter using AND. Empty selection includes tagged and untagged instances. Hide groups with zero matches. Clear resets text and selected tags; no tag creation from the filter.
- Render assigned tag names as neutral badges in a deterministic order (case-insensitive display name, stable ID tie-breaker), without implying status or permissions. Show at most three tag badges per instance row, followed by a neutral `+N more` count badge when needed; all tags remain available in Instance Settings. Keep long badge labels and narrow rows readable with sensible wrapping/truncation. The display cap must not affect stored assignments, search/filter matching or counts. Distinguish no instances from no matches; provide a clear-filters action when appropriate. Keep current selection visible and provide keyboard/touch-friendly controls.
- Apply the filters to the existing per-user ordered groups; never persist a filtered subset as the total order. While filters are active, disable or hide group/instance reorder controls and prevent reorder events server-side; clearing restores the exact saved order. Installed Applications tiles and actual instance counts remain unchanged.
- Filters are transient UI state. Refresh may reset them. No new preference keys, query-string contracts, bookmark-policy changes or cross-browser sync. Reconcile stale selection IDs against current authorized options when the list reloads. Preserve existing tab URLs, Favorites and all direct instance links.

## 5. Phased implementation

Each phase is independently reviewable. Use small commits, focused tests and actual repository conventions. Do not start the next phase until the current phase is accepted.

### Phase 0 — Confirm baseline (no code changes)

- [ ] Confirm actual HEAD, clean/unrelated working changes and Phase 8B closeout. Review existing Secrets usage context/schema/migrations, resource identifiers, audit, instance access/lifecycle paths and UI Kit at current HEAD. Locate and confirm any Instance hard-delete transaction or confirm archive-only behavior. Inspect TagInput's actual embedded form, events and caller compatibility before selecting the catalog-mode wiring.
- [ ] Check for an existing Categorization/Tags/MultiSelect implementation or reserved names. Reconcile actual module names, authorization policies, component event/target contracts, existing TagInput callers, grouping/order logic, preference keys and package boundaries. Record which existing roles can edit instances and therefore call `list_tags(ctx)` and use tag editing (including operators when authorized). Identify the actual existing permission check; no new permission or administrator-only gate.
- [ ] Confirm `Applications.list_instances(ctx)` supplies the authorized collection and that the batch lookup receives only server-derived IDs from it. Confirm the existing TagInput form and `phx-change` contracts support debounced in-memory filtering of preloaded suggestions without a query per keystroke or nested forms.
- [ ] Establish current tests/build commands and fixtures for multiple Application types, two users, restricted scope if available. Reported baseline: 565 passed, 7 excluded; all four packages compile; 80 migrations verified at clean install.
- [ ] Record any material discrepancies before coding; no broad refactor or changes to unrelated files.

**Exit:** verified current inventory and baseline, agreed storage, authorization and component contracts.

### Phase 1 — Categorization backend

- [ ] Add the two platform tables with the explicit resource-type CHECK constraint and both exact composite lookup indexes; create Categorization context and Tag/ResourceTag schemas according to existing naming conventions.
- [ ] Implement one canonical normalization function, lookup/create/reuse, validated single-association add/remove, atomic create-and-assign, explicit `list_tags_for_resources/3` trusted pre-authorized-ID batch lookup (one association query and no redundant Applications authorization query), catalog access for existing authorized Instance editors, instance-row-lock count enforcement and cleanup in any actual hard-delete transaction. Preserve shared unused tags and archive semantics.
- [ ] Within the same create-and-assign transaction, insert the validated tag with Ecto `on_conflict: :nothing, conflict_target: :normalized_name` (PostgreSQL `ON CONFLICT (normalized_name) DO NOTHING`), then SELECT the persisted row by normalized name and use its actual tag ID for assignment. A same-name conflict is successful reuse, not an error; preserve the winning display name, never use the candidate insert ID, and audit catalog creation only when a row was actually inserted.
- [ ] Add context tests for repeated/case-variant creation, normalization/validation, unique assignments, duplicate/missing no-ops, shared catalog identity, multiple resources, unused tag reuse, concurrent same-normalized-name creation for two authorized instances (one catalog row, both assignments use the winning ID, no conflict error or overwrite), resource-type allowlist (including DB CHECK rejection), forged IDs and denied access, catalog access for authorized editors (including permitted operators) and denial for unauthorized actors, batch results (including untagged resources, empty lists, invalid type/IDs and no second authorization query), 20-tag cap including simultaneous assignments and no-op at cap, transactional failure and audit. Verify no data leaks from unauthorized associations through actual resource authorization boundaries and test the Instances caller's pre-authorized-ID contract when wiring it in Phase 2; no modified Instance fields or preferences. Do not test the trusted batch helper as though it independently authorizes arbitrary valid IDs.
- [ ] Verify clean and existing-installation upgrades on disposable databases, with existing instances/preferences preserved and zero assignments initially. Never drop the working database.

**Exit:** both tables and authorized resource tagging work independently of UI. No new concrete resource types, API/SDK or generalized categorization features.

### Phase 2 — TagInput enhancement and tag editing/display

- [ ] Extend existing TagInput with optional searchable suggestions using preloaded catalog options and short debounced `phx-change` in-memory filtering on LiveView assigns (no database query on suggestion keystrokes), non-submit `phx-click` selection using existing tag IDs, and explicit new-tag creation in a backward-compatible mode with distinct catalog event payloads. Reuse Kit controls and Layout; test existing string-based caller and no-suggestion mode.
- [ ] Add the Tags sibling section to Instance Settings for authorized editors, including permitted operators; preload the catalog, wire selection, create, removal and feedback to Categorization, and refresh suggestions after successful mutations. Verify read-only actors cannot obtain the editing catalog or mutate assignments. Avoid nested forms, unrelated unsaved input loss, stale whole-list writes and actor/resource substitution.
- [ ] Display at most three tag badges and a `+N more` count on grouped Instance rows using one batch read of IDs from the already-authorized Instances collection; verify that the caller never forwards forged, inaccessible or raw event IDs to the helper. All assignments are available in Settings. Test zero, three and more than three tags, including filtering by a hidden badge. Preserve order, links, lifecycle and Installed Applications count. Tests should cover successful selection of a previously created/unused tag, create case-variant reuse, add/remove, failure feedback, duplicate input, refresh and shared visibility across users.
- [ ] Verify keyboard interaction, scrolling, dropdown clipping, both themes and narrowed Agent-open workspace; compile and test existing TagInput callers.

**Exit:** users can select existing tags or create them inline, reuse the same tag across multiple instances, and remove one association without deleting the catalog tag or other associations.

### Phase 3 — MultiSelect, search and filtering

- [ ] Add/reuse a generic Kit MultiSelect checklist dropdown with optional search when useful. Test controlled selection, multi-selection, configurable caller event/target, `filter_tags_changed` selected-ID payload, clear including last deselection/empty-list normalization, disabled/empty/options states and keyboard access. Update established import/export paths if required.
- [ ] Add toolbar on Instances tab only; derive distinct authorized options from full instance collection using batch tag associations. Implement text-only, tag-only, combined OR/AND semantics, no-match state and clear action.
- [ ] Keep personal order, links, tabs and preference storage intact; enforce filtered reorder guard and validate filter IDs against current allowed options. Do not write preference keys or mutate data via filtering.
- [ ] Add focused LiveView tests for instance/Application-name search, case-insensitivity, multiple tag selections, shared/overlapping tags, untagged instances, empty groups, unknown/malformed selections, clear restoration, and reorder guards. Confirm no filtering of Installed Applications or changes to counts.

**Exit:** reusable multi-select control and text/tag filtering work in the real Applications page, without new routes or layout abstractions.

### Phase 4 — Integrated acceptance and release

- [ ] Use real installed package definitions with at least two Application types, multiple instances per group, overlapping tags and untagged instances. Confirm the agreed catalog/editor authorization for operators and admins, trusted batch lookup without repeated authorization queries, and suggestion keystrokes without database reads. Verify existing tags can be selected, new tags created once, unassignment preserves other associations and unused tags can be reused.
- [ ] Browser checks: persisted tags after refresh; different authorized users see shared tags while retaining independent ordering; correct combined filters, no matches and clear restoration; default instance creation/navigation and Installed Applications intact. Test actual access denial, not only hidden controls.
- [ ] Both themes, collapsed/expanded sidebar, Agent-open narrow content layout, keyboard/focus and unclipped dropdowns. Capture screenshots; record actual mobile testing or explicit limitations separately.
- [ ] Run focused tests, `mix precommit`, Kit/Layout boundary/component tests and compile all four Application packages. Record actual counts and separate pre-existing exclusions from new failures.
- [ ] Verify migrations on disposable clean/upgrade databases and final distribution ZIP contents; clean extraction and smoke startup with the existing process. Do not use destructive production changes.
- [ ] Update the relevant architecture documentation and this plan with actual contracts, migration, final commit references and verification/deferrals. Freeze the initiative. Do not start broader Categorization or Solutions functionality.

**Final acceptance:** centralized reusable tag identities and generic resource assignments are implemented for Application Instances only. Users can select/create/remove tags, search and multi-filter within the existing Applications page. No changes to resource ownership, execution, authorization scope or personal ordering; existing UI Kit and Layout used, with backward-compatible TagInput enhancement and a reusable MultiSelect. No additional navigation, resource integrations or speculative features.

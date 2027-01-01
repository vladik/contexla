# Contexla — Agent and MCP Refinement Implementation Plan

**Date:** December 31, 2026  
**Revision:** 1.2 — explicit Phase 0 decision gates  
**Status:** Closed. All six phases and the final corrective amendment are complete. Local release acceptance and verification limits are recorded below.

**Scope:** Roadmap priorities 1 and 3 (unified Agent experience and AI/MCP reliability)  
**Historical review snapshot:** `2d93a12517b2dd41a92d9ed76efc2db0f13b3226` (not the implementation baseline)  
**Suggested repository location:** `docs/plans/agent-mcp-refinement-implementation-plan.md`

## 1. Objective

Make Contexla's Agent a single, useful operator workspace and make its existing Application Operations and Tools safe and reliable to use from both the built-in Agent and external MCP clients.

The platform already has the important foundations: user-owned conversations, an Intelligence Runner, declared Application Operations, Tool packages, an approval context, identity-bound API tokens, and a common execution boundary. Improve these foundations, rather than building a second agent runtime or a new orchestration framework.

### Intended outcome

- One full-page Agent, accessed from the existing platform sidebar. Create or select a conversation explicitly. No duplicate global chat side panel, automatic app-specific sessions, or contextual launch buttons.
- Human approvals appear where the user is working: inside the originating Agent conversation. A small Approvals tab within Agent makes other outstanding requests, including external MCP requests, discoverable.
- A decision executes only the exact requested operation through the existing Operations boundary. The Agent receives the actual decision and execution outcome, not invented success text.
- The Runner and MCP share authorized tool discovery, input validation and dispatch. An agent must select the intended Application Instance instead of silently operating on the first instance.
- External clients authenticate as the actual token owner, can discover and invoke authorized tools, and can check outstanding approval/run results. They do not impersonate an administrator.
- Verify real provider behavior and the existing Application packages' read/query coverage.

### Out of scope

Notification policy, muting, deduplication and delivery-state work (separate priority); Solutions/templates; Projects; tags or search refinements; new application-specific context launchers; a new permissions model; multi-agent collaboration; autonomous/background agent scheduling; a workflow designer; new providers; MCP resources/prompts/tasks/subscriptions or client-side MCP ingestion; a second conversation store; generic event bus, generic approval engine, custom chat protocol, or low-code processor builder. Do not redesign the already-refined platform UI, Application pages, Kit or Layout.

## 2. Existing code review

Main was inspected on GitHub at historical revision `2d93a12`, newer than the reported tags work (`5a48105`). The locally available checkout at `588c6c3` is older; a Git fetch failed certificate verification and no bypass was used. Central Agent, Runner, Tools, MCP and Approvals findings below were checked against the historical review snapshot, not against the implementation HEAD. The subsequent developer review reports structural cleanup in `e506676` (flatten schemas, rename agent modules) and `a467c17` (move agent sessions and approval requests into intelligence). These revisions have not been independently inspected in this plan revision. **Every path, module name, schema/table/FK/column name and signature in the review table is historical evidence, not an implementation instruction.** Phase 0 must resolve the actual current names, call graph and migration history from the current local HEAD before changing or removing anything. If a finding is already fixed, test and record it rather than reimplementing it. No test execution, deployment or code modification was performed as part of this planning review.

| Historical source (verify moved/renamed equivalents at HEAD) | Finding and implementation implication |
|---|---|
| `platform/lib/web/live/intelligence/agent_live.ex` | Existing full-page chat, session sidebar, `/agent/:session_id`, history and Runner integration. Reuse it. The background task sends its completion to the current LiveView; persistence happens only in a matching-session handler. Switching sessions can lose a response; a previous response can clear the wrong session's pending flag. Timeout and late response are not correlated by a unique request. The new-session flow creates a DB row without navigating to its deep link immediately. The archive control is a nested button. |
| `platform/lib/intelligence/sessions.ex`, `session.ex`, `turn.ex`, `turns.ex` | Existing user-owned Sessions and Turns. Session ownership is checked by `get_session(ctx, id)`; turn reads and writes take bare session IDs. Current session has provider/model identity; existing conversation history is primarily user/assistant text. Approval request already has an optional session relationship. Reuse these records, add only the correlation/state actually needed. |
| `platform/lib/web/components/layouts.ex`, `web/live/intelligence/ai_panel_live.ex`, `web/live/intelligence/components/ai_panel_component.ex`, assets | The platform shell hosts the extra AI conversation panel and context affordance. Remove this duplicate experience after inventorying all callers, keeping general-purpose Layout and other panels. |
| `platform/lib/web/live/intelligence/components/ai_explain_component.ex`, Activity | A separate inline explanation feature uses Runner for a bounded read-only explanation in the available snapshot. It is not a second chat workspace. Keep genuinely useful inline explanations, subject to enforcement of no-tool mode, unless current code proves they are simply duplicates. |
| `platform/lib/intelligence/runner.ex` | Already implements the provider loop, system prompt/context assembly and the `:none / :all / [tool_name]` option. The tool list supplied to a provider is filtered, but the returned tool calls are dispatched without checking membership of that exact list. A model response is not an authorization decision. Explicit unavailable provider selection must not silently fall back to another provider. |
| `platform/lib/intelligence/tools.ex` | Shared dispatch and discovery. Uses BundleRegistry definitions, built-ins, Operations and Application Services. `get_approval` does not currently scope the request to the actor, and global connection discovery needs policy review. Tool-package invocation makes instance_id optional and can fall back to the first visible instance even for malformed input. Approval-required responses currently embed an ID in text without linking the request to the originating Agent session. |
| `platform/lib/intelligence/approval_request.ex`, `approvals.ex` | Existing `intelligence_approval_requests` has requester, optional `agent_session_id`, instance, operation, input, status, resolver, timestamp and run ID. Pending and history queries/get are unscoped. Approval invokes the operation before updating the request status; concurrent approvals or approve/reject can race. It records an approved decision even when execution fails. No need for a new approval table. |
| `platform/lib/web/live/intelligence/approvals_live.ex` | Separate approvals page with pending list and history. Move the useful content into Agent and share the local approval rendering/actions with the conversation. Do not delete existing requests/history. |
| `platform/lib/operations.ex`, Operations.Runs, Application Services, SDK | Existing authoritative operation/tool execution boundary, declared schemas, instance lookup, transports, version and approval handling, operation runs and audit. Preserve and strengthen only the relevant checks here; do not call application executors directly or fork execution for MCP. |
| `platform/lib/web/controllers/mcp_controller.ex`, router and runtime config | Existing `/api/mcp` JSON-RPC endpoint only handles tools/list and tools/call. Shared configured key resolves to the first admin, or a `ctx_` token is verified through Identity. Calls must instead use identity-bound tokens exclusively, after providing a migration path. Handle malformed request types, unknown tools, proper protocol lifecycle and HTTP negotiation. |
| Identity, account settings, API token modules | Reuse existing personal API token creation, verification, current actor context, role and revocation. Confirm exact signatures, scopes and status checks at HEAD. Do not implement a parallel identity store or authentication scheme. |
| `intelligence/providers/{sdk,anthropic,ollama}`, ContextAssembler | Preserve current provider package contract and declared configuration. Verify actual supported models, tool-call encoding, credential resolution (including Secrets), no-provider and error paths; do not infer support from a provider name. |
| Application manifests and existing operation handlers | Installed operations are the discovery source. Website Health and Uptime have status queries; Feeder preview was declared as a query in the reviewed inventory but may perform an external fetch; treat it as a command for Agent/MCP discovery and execution policy until the actual implementation and declaration are reconciled; Content Integrity Monitor lacks useful read coverage in the reviewed inventory. Verify current definitions and extend only real gaps. |

Follow current repository and package AGENTS instructions, architecture decisions and SDK boundary tests. The platform must remain independent of concrete Application packages. Application-owned queries and operations stay in their packages.

## 3. Design decisions

### 3.1 Navigation and conversation ownership

Keep the flat sidebar, Favorites, light/dark themes and grouped navigation already accepted. Retain Agent as a single navigation entry; remove Approvals from the sidebar only when the replacement is ready. Keep existing `/agent` and `/agent/:session_id`. Use a small horizontal tab strip in Agent, for example **Conversations | Approvals (n)**, not a new permanent sidebar hierarchy. The existing session list is appropriate within the chat workspace; it is not a second platform navigation.

A conversation belongs to its user and existing provider/model selection. Selecting a session resumes that session. New Session presents an empty composer without inserting a row until the first message is submitted; after successful creation, use the canonical session URL without restarting the run. Moving through the rest of Contexla or clicking Agent must not create a session. It is sufficient to open Agent and choose or start a conversation. Do not introduce per-instance default sessions, automatic context switches, a session-per-page mapping, global session selection preferences, `@` references or app-specific launchers in this release.

Existing discovery tools provide relevant application context. If a user asks the Agent to check a site, it can discover available instances and resolve the intended one, or ask the user to disambiguate. The Agent must not guess an instance. Keep an existing session's intentional `application_instance_id` association if any; it does not override authorization or explicit operation targeting.

Maintain useful history when no provider is configured or a stored provider is unavailable. Disable the composer with a meaningful explanation, not the conversation history or the Approvals tab. User sessions persist through navigation, refresh, logout/login and browser changes.

### 3.2 Shared execution and state

```text
User / Agent (full page)                  External MCP client
        |                                         |
  user-owned Session + Turns             existing personal API token
        |                                         |
 Intelligence.Runner                       McpController
        |                                         |
        +----------> Intelligence.Tools <---------+
                    authorized discovery / dispatch
                          |                 |
                 Operations.invoke     Application Services / Tools
                          |
           declared approval requirement?
                      /       \
                     no        yes
                     |          |
                execute     existing Approvals context
                     |      request (optional session/turn)
                     |          |
                     |     inline approval / Agent Approvals tab
                     |          |
                     +<-- validated one-time approval execution
                     |
              actual run / invocation / result
                     |
           conversation result or MCP status lookup
```

The model is a caller of declared tools, not a trusted decision-maker. The same authorized tool set and authoritative execution boundary serve UI and MCP. Do not use a model's claim of approval, a client-supplied approved flag, or a prompt instruction as authorization. Only the existing human approval decision service may grant approval; retain legitimate existing non-agent/manual approval workflows outside this refinement.

Reuse the existing approval row and its session FK as named at current HEAD; verify both in Phase 0. Add a nullable originating turn reference if needed to render a request at the correct moment in the conversation, supporting more than one approval per turn. An external MCP request has no local conversation and must not create one. Use existing UserContext, run/invocation IDs and audit metadata. If additional persistence is needed for a pending turn, decision result, execution claim, or origin token ID, use small additive fields/indexes on the existing records; no separate messages, agent jobs or approvals framework. Never store provider credentials, raw API tokens, hidden system prompts or arbitrary unredacted execution payloads in chat history or displayed approval summaries. Store the minimum validated input required for execution under existing secret-reference conventions and redact sensitive fields in displays and audit output.

### 3.3 Approval and continuation

1. The shared dispatcher receives an operation requiring approval, validates its instance, operation and input, and persists an actual approval request. Do not execute before authorization.
2. Return explicit application-level result metadata carrying the request ID and pending state. Preserve existing text output for other callers as needed, but do not parse assistant prose or reconstruct approval state from strings. Maintain exact provider tool-use/result pairing if the provider protocol requires it.
3. In Agent, stop the current action sequence at the approval boundary; show an inline card with the operation, instance, safe input summary and Approve/Reject. Do not let the model poll in a tight loop or dispatch further writes while waiting. If the provider returned several calls in one completion, define how unexecuted calls are recorded/deferred; never queue hidden unapproved mutations. A rejected or deferred call must not be replayed automatically.
4. Resolve atomically. Only an authorized user can decide, and only one request resolution can claim execution. Pending → approved/rejected is the decision; execution success/failure/queued/unknown is a separate fact, derived from the real linked run or a minimal persisted outcome. Recheck active user, instance, operation/version, declaration, input and current permission before invocation. A pending request whose originating credential has been revoked must follow an explicit fail-closed policy (Phase 0 confirms how to identify its token without storing raw values). No implicit elevation through an administrator.
5. Use the same Operations invocation once with trusted approval, not a second model call to invoke it again. Claim the request with a single conditional UPDATE (status must still be pending), commit the claim, and invoke only when exactly one row was returned/updated. Both approve and reject use this same predicate. Do not SELECT pending and then unconditionally UPDATE. A zero-row result means no claim was acquired (already resolved, unauthorized or absent); return a safe error without execution. Avoid holding a row lock across external side effects. Record failures including failure before a run exists. If a process crashes after claim or execution may have occurred, show unresolved execution outcome and a link to any existing run; do not silently retry a potentially non-idempotent command. Do not promise exactly-once external side effects across crashes.
6. Persist the decision and actual outcome for the conversation. On approval or rejection, continue in the same session using those facts; a single bounded explanation/continuation may run automatically if safe and the session still owns the pending turn. Persist the outcome so it remains visible on reopening if the browser or provider is unavailable. The implemented bounded continuation has no separate Continue/Resume control. Resuming must never execute an already approved command again. If full provider-transcript resumption would require a new runtime, use a fresh bounded explanatory call composed from the existing conversation plus authoritative stored result, without re-running the operation. Any new operation request still goes through regular authorization. If execution enqueues an Application run, say queued/running, not completed until that run reports a result.

Default minimal policy proposed for this release: the authenticated requester can view and decide on their own requests when they retain operation authorization; an administrator can review/resolve other requests only if the existing policy explicitly grants that authority and preserves requester/approver identity and the original authorized scope. Confirm existing role policy in Phase 0. Do not grant cross-user session access simply because someone may approve. No new RBAC system.

The Approvals tab shows authorized pending requests and a compact recent history, including external MCP and requests from other sessions. Thread cards and list rows use the same backend. Pending count must be scoped and usable without an AI provider. Refresh is sufficient across different browsers; reuse existing PubSub only if already needed for active conversation updates. No global synchronization subsystem.

### 3.4 MCP compatibility

Do not equate MCP with the current two custom JSON-RPC handlers. **Initial target: MCP 2026-07-28, Streamable HTTP with JSON responses, using the official MCP Python SDK v2 Client as the reference external client.** The SDK documents support for the stateless revision and Streamable HTTP. No Claude Desktop, Claude Code or other IDE-specific integration is assumed in this release. Phase 0 pins the exact SDK release and verifies that it can use a personal bearer token against a controlled test server, exercise discovery and send the selected revision metadata. Use a small standalone development/acceptance script, not a new production dependency. MCP Inspector is optional for interactive testing only if its actual version supports this profile. If the reference client cannot satisfy the contract, or a concrete required production client supports only an older revision, record the blocker and agree the scope change before Phase 4B; do not silently implement or advertise two protocols.

- The 2025-11-25 revision has initialization/initialized lifecycle handling, optional HTTP SSE, protocol version header and ping.
- The 2026-07-28 revision is stateless, with `server/discover` and per-request metadata replacing initialization; it removes ping and the older session/GET model.
- The older 2025-11-25 revision has an initialization lifecycle, but SSE responses and server-side session state are not invariably required for a basic JSON-response server; do not introduce them merely because initialization exists. Target the 2026-07-28 stateless profile only. No legacy handshake, SSE, OAuth, stdio bridge or compatibility layer unless a specifically required client justifies an explicitly approved scope change.
- Authentication remains Contexla's existing personal bearer token system for the chosen clients. Do not claim full OAuth or universal MCP-client compatibility. Document clients tested, version support and limitations, bearer token configuration, HTTPS/loopback deployment, and the old shared-key migration.

### 3.5 Tool-name convention (selected plan default)

Use the same simple **double-underscore alias** for exposed Agent provider tools and MCP tools. This is independent of the external MCP client choice: the internal Anthropic adapter still needs compatible tool names. Keep canonical IDs exactly as declared in BundleRegistry, package manifests, Operations, stored approvals, runs, audit and existing Application APIs.

| Canonical internal ID (illustrative) | Exposed tool name |
|---|---|
| `website_health.run_monitor` | `website_health__run_monitor` |
| `content_feeder.sync` | `content_feeder__sync` |
| `example.tool/read` | `example__tool__read` |

- Replace each dot or slash with `__`; retain already-valid letters, digits, hyphens and underscores. Phase 0 inventories the actual catalog and verifies the effective name constraints of both current provider adapters and selected MCP profile (use the restrictive common format, initially ASCII letters/digits/underscore/hyphen, 1–64 characters).
- Construct the alias-to-canonical lookup from the exact authorized tool specs advertised to the caller. Match incoming names exactly against that lookup, then dispatch the canonical ID through existing authorization/validation. Never reverse by blindly replacing underscores with dots, accept an unadvertised canonical name as a fallback, or infer the target from the model's text. Resolve the exact selected provider tool names before dispatch. Rebuild the authorized mapping for each MCP request.
- This mapping can collide (a literal double underscore, or a dot and slash in the same position). Validate uniqueness across the registered exposed catalog, not merely within one user's filtered list, and enforce it on actual discovery. Reject ambiguous or over-length aliases with a safe configuration/registration or discovery error; never pick a winner, truncate, or silently add numeric suffixes. If actual installed IDs conflict or exceed the verified limit, document the specific cases and agree a narrowly scoped deterministic alias rule before implementation. No hashing scheme, persistent alias table or extra registry by default.
- Implement one small pure helper at the shared Intelligence discovery/dispatch boundary if needed. Add tests for all installed names, round trips, collision, unknown alias, unadvertised canonical ID, allowed vs. disallowed names, and invalid length. Provider response/tool-result IDs and message pairing are separate and must be preserved.
- MCP tools/list and tools/call use the same exposed names as the Agent; document old MCP tool-name changes alongside token/protocol migration. Existing direct Application APIs and persisted canonical IDs remain unchanged. Do not expose two aliases for the same operation unless explicitly required in a future compatibility plan.

Official references (reviewed December 31, 2026; re-check when selecting the actual client):
- [MCP 2026-07-28 changes](https://modelcontextprotocol.io/specification/2026-07-28/changelog)
- [MCP 2026-07-28 transports](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports)
- [MCP 2025-11-25 transports](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports)
- [MCP 2025-11-25 tools, schema and error conventions](https://modelcontextprotocol.io/specification/2025-11-25/server/tools)
- [Official MCP Python SDK v2 — protocol revisions](https://py.sdk.modelcontextprotocol.io/whats-new/)
- [Official MCP Python SDK v2 — client transports](https://py.sdk.modelcontextprotocol.io/v2/client/transports/)

## 4. Phased implementation

Complete and freeze each checkpoint before the next. Run shared execution hardening first, **before** any Agent UI cleanup or session refactor. Renumbered from the original proposal: original 2A → 1A, original 1A → 1B, original 1B → 1C, original 2B → 2; subsequent phases retain their numbers. Do not implement these phases in parallel: the shell and both Agent surfaces rely on the same execution contract, and the no-tool gate must be safe before removing a UI path. Record baseline and implementation commit, concrete automated/browser evidence, known limitations and carry-forwards in this file. A reported success or compile alone is not acceptance.

### Phase 0 — Baseline and contract inventory

**No feature changes.**

- [x] Confirm actual local HEAD, clean working tree and latest tags stabilization closeout. Start with the **current tracked file tree** and current repository/SDK/UI instructions, not with the historical paths in Section 2. Inspect the reported `e506676` and `a467c17` commits and any subsequent changes at actual HEAD (e.g. `git log --oneline`, `git ls-files`, `git show --stat`, targeted `rg`, applicable migration/schema inspection). Record which findings still apply and the exact current module/path/API/schema correspondence; identify physical table name, current resolver/requester/session/turn columns and indexes before writing a migration. Do not recreate deleted modules or rename tables based on the old snapshot. Record current tests and package compile baselines, migrations and pre-existing warnings.
- [x] Resolve the actual current equivalents of the Agent LiveView, session/turn/approval schema and migrations, Runner callers, provider settings/Secrets, panel components, shell flags/hooks, CSS, Agent/approval routes, bookmarks and Activity explanations. Classify panel-only versus shared callers. In particular trace the current Activity inline explanation (historical `AiExplainComponent`) through the Runner, confirm whether it sends `:none`, and write a regression fixture where a provider returns a tool call despite no tools advertised. Verify the effect is zero actual executions; if the test exposes a bypass, Phase 1A must close it before Phase 1B starts. Confirm original session and approvals data retention.
- [x] Inventory approvals request schema, current requester/administrator/operation permission policy, audit actor fields, session association, run status/error semantics, token verification and revocation. Confirm whether an existing claim/transaction, task supervisor, durable execution facility or turn metadata can be reused. Identify precisely how a pending request can remain safe after user/token revocation or application version/lifecycle changes.
- [x] Inventory all builtin/application/package tool specs and dispatch paths, actual connection and artifact/read visibility, optional instance requirements, query/command declarations, provider-specific naming, tool-loop behavior and all tests. Explicitly flag Content Feeder preview as a **command, not a read-safe status query**, because it can initiate an external fetch; confirm actual implementation, declaration and callers. A pure stored-data status lookup is different from an active preview/fetch. Preserve legitimate manual preview use. Confirm the complete tool-name inventory for the separate collision audit below. Confirm missing/invalid instance fallback and no-tool bypass with failing regression tests where feasible.
- [x] **Feeder preview scope decision (required before Phase 1A):** inspect the actual declaration, handler and manual/API callers; record which path Phase 1A will implement: (A) exclude preview from Agent/MCP tool discovery and dispatch for this release, preserving the existing manual preview, or (B) narrowly correct the operation to a command and update only affected callers, exposing it only as a command under existing authorization/approval policy. If the declaration and caller contract are already correct, record verification of the existing command behavior as option B with no unnecessary code change. Record affected files, the selected option, reason and acceptance checks; do not leave this choice open for Phase 1A.
- [x] **Tool-alias collision audit (required before Phase 1A):** enumerate canonical IDs for the complete current exposed catalog, including built-ins and all installed Application/Tool package definitions, before actor-specific filtering. Apply the exact Section 3.5 transformation (replace every dot and slash with `__`), group distinct canonical IDs by resulting alias and check length/allowed characters. For example, `a.b_c`, `a/b_c` and `a__b_c` all produce `a__b_c`. Record catalog size, every collision group and invalid/over-length name, or an explicit zero-collision/zero-invalid-name result. If any conflict or limit violation exists, agree and document the final deterministic convention or narrow catalog correction, then re-run the audit before Phase 1A starts. An unresolved collision or invalid exposed name blocks Phase 0 closure; no implementation-time suffix or fallback.
- [x] Confirm the selected reference client: official MCP Python SDK v2 Client, pin its actual installed version, verify 2026-07-28 Streamable HTTP JSON profile, bearer-header configuration, real endpoint URL, required version metadata, supported capability set and token migration instructions. Verify the contract against a controlled sample/fixture rather than expecting the existing incomplete endpoint to pass. No need to build another server or install a new production dependency. Record the exact acceptance script and any additional specifically required client; a different protocol or OAuth requirement must be agreed before Phase 4B. Select deterministic provider fixtures and optional live provider test environment; never need real production credentials.
- [x] Record the specific files/commands and exact acceptance tests required below. Resolve discrepancies before modifying shared contracts; if the existing permission model differs materially, pause and document the proposed narrow policy.

**Acceptance:** Actual HEAD and the renamed/moved modules, physical schemas, migrations and call sites reconciled; role policy, reference MCP client/version and final tool-name mapping validated against real contracts; complete catalog alias audit recorded with zero unresolved conflicts or invalid names; Feeder preview classified as a command and the Phase 1A exclusion versus narrow declaration correction decision, affected callers and acceptance checks recorded; Activity no-tool regression recorded and Phase 1A gate explicit. Tests reproducible; no new schema or framework authorized by this audit itself.

### Phase 1A — Shared Runner and Tool execution hardening

- [x] In the current Runner, derive one allowed set from the actual tool specs passed to the selected provider for that call. Verify the exact exposed name against the lookup in Section 3.5 **before** resolving the canonical ID and dispatching. `:none` means zero calls, including the Activity inline explanation; trace the real explanation caller and fix the bypass if present now, not in Phase 5A. Unknown/disallowed names return a safe tool error or stop without execution. Validate object-shaped inputs, handle malformed provider tool calls and maintain correct tool-result IDs.
  - **Implementation:** `runner.ex` — `handle_completion` builds `allowed_names = MapSet.new(tool_specs, & &1.name)` and guards before every dispatch. `tool_specs == []` branch covers `:none`. `runner_test.exs` covers no-tool bypass, allowlist rejection, known-tool dispatch, provider fallback, max_turns.
- [x] In `Intelligence.Tools`, scope discovery to the authenticated actor and actual registered, accessible application/operation/package definitions. Check authorization again at dispatch, even if tools/list was previously fetched; use Operations and Application Services as authoritative boundaries. Never infer that a registered package grants access.
  - **Implementation:** `tools.ex` rewritten with `specs/1` returning aliased names, `dispatch/3` building alias→canonical map from `raw_specs()`. `get_approval/2` scoped by `req.requested_by_user_id == user.id`. `list_connections/0` is global by design (no user FK on connections). `tools_test.exs` covers approval scoping, cross-user access denial.
- [x] Require explicit valid instance_id for operations and instance-scoped Tool packages; remove `auto_instance_id` fallback for missing or malformed IDs. Reflect requirement in advertised schema. If an existing package operation is deliberately instance-free, prove its scope and invocation contract rather than assigning an arbitrary instance. Check wrong application, inaccessible/archived target and malformed input without a side effect. Respect current declared query/command transport.
  - **Implementation:** `invoke_tool_package` validates UUID before dispatch with `valid_uuid?/1`; rejects nil or non-UUID with friendly error. `invoke_app_operation` now also validates UUID before `Operations.invoke`. `with_instance_id/1` injects required instance_id into every advertised schema. `auto_instance_id/1` and `with_optional_instance_id/1` removed. `tools_test.exs` covers nil instance_id and malformed UUID cases.
- [x] Scope `list_instances`, connection listing (safe metadata only), invocation/run lookup, and approval lookup to current actor and actual allowed resource. Use existing authorized contexts; avoid duplicate policy tables and unscoped Repo reads. No credentials, secret values or sensitive raw payloads in tool responses. Use bounded results and timeouts.
  - **Implementation:** All lookups use `ctx.user.id` for ownership checks. `list_connections` calls `Connections.list_connections()` (global safe metadata only — no credentials, no sensitive fields). `get_invocation` checks `inv.actor_user_id == user.id`. Polling uses `@tool_poll_timeout_ms 45_000` with `@tool_poll_interval_ms 500`.
- [x] Resolve explicit provider/model selections without silent fallback. Implement the simple exposed-name lookup from Section 3.5 using the actual catalog constraints confirmed in Phase 0; no new registry. Cap loop turns and fail closed on unsupported/malformed results.
  - **Implementation:** `runner.ex` — explicit `provider_key` that fails to load returns `nil` → `{:error, :no_provider}` (no silent fallback). `tools.ex` — `to_alias/1` = `String.replace(name, ~r/[.\/]/, "__")`. Alias lookup built fresh per `dispatch/3` call. `runner_test.exs` covers unknown provider_key returning `:no_provider`.
- [x] Implement the Feeder preview choice fixed in the Phase 0 baseline: option A excludes it from Agent/MCP discovery **and dispatch**; option B verifies/corrects the command declaration and only the affected callers and advertises it solely as a command. Do not advertise preview as a read-safe query or select it for a status read. Preserve the normal manual preview workflow and existing authorization/approval policy; do not conflate command classification with automatically imposing human approval. No new scope decision in this phase.
  - **Implementation (Option B):** `applications/content_feeder/application.json` — moved `feeder.feed.preview` from `"queries"` to `"commands"` section with updated description: "Makes an outbound HTTP request to the feed source." `"queries": []` now empty.

**Acceptance — PASSED (2026-12-31):**
- `mix compile` exit 0, zero warnings after `require Logger` cleanup.
- `mix test test/intelligence/runner_test.exs test/intelligence/tools_test.exs` → 22/22 passed.
- Covered: no-tool bypass, allowlist rejection, known-tool dispatch, provider fallback (:no_provider), max_turns exhaustion; unknown alias, canonical-name-as-alias rejection, approval cross-user block, nil/malformed UUID rejection, platform tool dispatch (list_instances, list_connections).
- **Gate cleared: Phase 1B may begin.**

### Phase 1B — Consolidate Agent UI

**Prerequisite: Phase 1A accepted; Activity no-tool regression passes.**

- [x] Keep the current full-page Agent LiveView (actual module/path from Phase 0) and canonical conversation routes. Remove global sparkles/open-panel controls, AI panel mount, duplicate composer and panel-only state from the existing shell, using Kit/Layout conventions.
  - **Implementation:** `layouts.ex` — removed `<.agent_workspace>` from `app/1`; removed sparkles toggle button (`data-agent-workspace-toggle`) from `platform_shell/1` header; removed `agent_workspace/1` function and `agent_context/2`, `platform_agent_context/1`, `instance_area/2`, `instance_active?/2` helpers. `app.css` — removed all `.agent-workspace*` rules (lines 268–342). `app.js` — removed `installAgentWorkspace()` function and call.
- [x] Remove the current duplicate panel modules (historically `AiPanelLive` and `AiPanelComponent`) and panel-only helpers/hooks/styles/routes/tests only if no live callers remain. Preserve the general responsive shell, generic panels and distinct inline Activity explanation feature if still useful. Keep `/approvals` and its sidebar link at this checkpoint; nothing becomes unreachable.
  - **Implementation:** `ai_panel_component.ex` deleted (sole caller was `agent_workspace`, now removed). `AiExplainComponent` retained — distinct inline explain feature. `app.js` — removed `PanelScrollBottom` and `PanelCtrlEnter` hooks (panel-only). `/approvals` route and sidebar link unchanged.
- [x] Reuse existing chat input/list. Fix nested buttons in the session list, use proper accessible names, keyboard navigation and a narrow-screen method to open/select sessions (existing Kit/Layout responsive patterns). Keep one composer per view. No new design system component unless an existing component genuinely cannot serve the small need.
  - **Implementation:** `agent_live.ex` — session list restructured: select button is a `<button>` with full-row click target; archive button is an absolutely-positioned sibling (`group/row` + `opacity-0 group-hover/row:opacity-100 focus:opacity-100`), never nested inside the select button. `aria-label` on archive button names the session. Sessions aside gets `role="list"` with `role="listitem"` rows. Mobile: `@show_mobile_sessions` assign drives `flex`/`hidden` on the aside; a "Sessions" toggle bar (`lg:hidden`) appears above the chat; a close ✕ button inside the sidebar header on mobile closes the panel. No new Kit component.
  - **Known limitation:** The sessions sidebar opens inline (pushes content left) on mobile rather than as an overlay — this is simpler and consistent with the outer sidebar pattern. Recorded; no visual regression introduced.
- [x] No per-page Agent context button, implicit session creation, or app-specific AI UI in this phase.
  - **Implementation:** Sparkles button removed from `platform_shell` header. No new context buttons added anywhere. No session created on navigation.

**Acceptance — PASSED (2026-12-31):**
- `mix compile` exit 0, zero warnings.
- `mix test test/intelligence/` → 25/25 passed (Phase 1A security suite + pre-existing approvals count tests, no regressions).
- No `AiPanelComponent` module, no `agent-workspace` aside, no `data-agent-workspace-toggle` button in any template.
- `AiExplainComponent`, `/approvals` route and sidebar link intact.
- Nested button accessibility violation resolved; archive button keyboard-reachable via Tab.
- Narrow viewport limitation recorded above.

### Phase 1C — Reliable existing sessions and turns

- [x] Keep the existing session creation contract (historically `Sessions.create_session/2`), ownership, archive and provider/model identity. Validate UUIDs, trimmed nonempty text and existing message bounds at the server; authorize session/turn access at the owning context boundary. Archived/read-only states must not accept new work accidentally. Keep old sessions readable.
  - **Implementation:** `agent_live.ex` — guard chain in `handle_event("send")`: trims input, rejects empty, rejects >32 KB, rejects nil provider, rejects archived session. `handle_params` ownership check via `Sessions.get_session(ctx, id)` unchanged. All history readable regardless of provider state. `application.ex` — `{Task.Supervisor, name: Contexla.Platform.AgentTaskSupervisor}` added to both supervision trees.
- [x] After first submission set the existing session's URL. Update recency/title using existing timestamps; do not sort ties ambiguously. Avoid duplicate sends from forged events, double submissions or two browsers. Correlate pending work to a specific persisted user turn/request, not a global socket boolean or session ID alone. Use a narrowly scoped state/atomic claim in existing session/turn records if required.
  - **Implementation:** `agent_live.ex` — `do_send` calls `push_patch(socket, to: ~p"/agent/#{session_id}", replace: true)` on new session creation. Session list sorted by `desc: updated_at` (existing, `set_title` updates it). Server-side pending guard: `handle_event("send", _, %{assigns: %{pending: true}})` clause returns noreply immediately. `pending_turn_id` assign correlates in-flight request to the specific persisted user turn, replacing global `:pending` boolean as the correlation key.
- [x] Ensure completed or failed results are persisted for the originating session independently of the browser being on that session. Use the existing supervised task/execution facility where appropriate; keep completion persistence outside the LiveView UI message handler. A disconnected or switched LiveView should not drop a result or clear another session's busy state. Reload from the DB on navigation and use existing targeted notification mechanism only where needed.
  - **Implementation:** `agent_live.ex` — `Task.Supervisor.async_nolink(AgentTaskSupervisor, fn)` replaces `Task.start`. Task appends assistant turn to DB, then sends `{ref, turn}` to LV. `handle_info({ref, turn})` case-matches pending_task.ref and clears pending state; updates UI only if currently viewing the originating session. `handle_params` reloads turns from DB on session navigation — catches up to any result persisted while the browser was away. Task crash (`{:DOWN, ...}`) appends an error turn if the session is active.
- [x] Define bounded run/timeout semantics. Correlate timeout, response and pending state to the same turn; late completion cannot append a duplicate reply, corrupt another session or misreport an actual side effect. After interruption/restart show genuine unresolved/failed state with safe retry/resume guidance; no automatic replay of writes. Preserve history when providers are missing. Use stable error mapping rather than raw exception/provider internals.
  - **Implementation:** `@llm_timeout_ms 360_000` with `Process.send_after`. `{:llm_timeout, session_id, turn_id}` message includes turn_id; guard: `pending_turn_id == turn_id && pending`. Timeout handler checks `Process.alive?(task.pid)` before firing: if alive, demonitors, terminates child via `Task.Supervisor.terminate_child`, appends timeout turn, reloads UI. If task already finished (not alive), skips timeout and lets the queued `{ref, turn}` message clear pending normally — prevents double append. `format_result/1` maps error tuples to stable user-facing strings; `format_task_error/1` maps crash reasons. Provider missing → `{:error, :no_provider}` → "I encountered an error: …" in DB turn.
  - **Known limitation:** After LV reconnect, in-flight requests show no pending indicator (no durable `:pending` state in DB). The result still lands in DB when the task completes; the user sees it on next page load. Full reconnect-resume would require a session `pending_since` column and is deferred.

**Acceptance — PASSED (2026-12-31):**
- `mix compile` exit 0, zero warnings.
- `mix test test/intelligence/` → 25/25 passed (Phase 1A/1B suite, no regressions).
- `mix test test/web/live/agent_live_test.exs` → 14/14 passed.
- Covered: empty/whitespace input, oversized input, no-provider flash, archived session flash, server-side duplicate send guard, session URL patched on first send, title set from first message, user turn appears immediately, existing session not duplicated, archived sessions hidden, archive clears chat, URL navigation to unknown → redirect, URL navigation to existing → loads turns.
- **Gate cleared: Phase 2 may begin.**

### Phase 2 — Approval backend consistency

- [x] Refine the current approval context and schema (historically `Approvals` and `ApprovalRequest`) rather than replacing them. Require actor-scoped list/count/get/decision functions. Harden ID parsing and enforce Phase 0's policy for requester and any currently authorized approver. Inline approvals, the Agent tab and MCP status lookup use current-actor authorization. The Agent workflow also requires conversation ownership.
- [x] Correlate approval creation from Runner to originating existing session and turn; external requests remain independent. Introduce only necessary additive migration fields/indexes (e.g. nullable turn reference, originating token ID if needed, execution claim/outcome metadata). Preserve historical rows and evaluate unresolved legacy requests conservatively. Use existing audit projection and redact sensitive values without destroying needed invocation input.
- [x] Return structured pending metadata to Runner and MCP. Do not ask the model to infer a decision from chat text. Stop further dispatch at approval boundary; preserve valid provider message/tool result structure. Do not auto-approve or poll.
- [x] Use a **single atomic conditional UPDATE** for approve and reject. Ecto `Repo.update_all/3` returns the affected-row count. Only the winning approval reads the claimed row for execution. The SQL below illustrates the claim predicate:

  ```sql
  UPDATE <current_approval_table>
  SET status = 'approved', <current_resolver_column> = $1,
      <current_resolution_timestamp_column> = $3
  WHERE id = $2 AND status = 'pending'
    AND <authorized_request_predicate>;
  ```

  Use the actual current table and columns from Phase 0, and apply the same pending predicate to rejection. Use the established actor/permission scope; revalidate authorization, current user status, originating token policy, declared instance version and exact persisted input before invocation. Only the winner of the committed one-row update may attempt execution; zero rows means no execution, not a retry. Never SELECT-then-unconditionally-UPDATE or hold the transaction across side effects. Record requester separately from resolver and preserve actor semantics across `Operations.invoke` and audit. Never accept caller-supplied approved=true.
- [x] Store actual decision and separately actual execution outcome, linking existing run/invocation where possible. Explicitly handle rejected, blocked before execution, successful, failed, queued and uncertain execution. Claimed decisions are never automatically replayed. A decision without a Run or explicit execution note is reported without assuming success. The evidence covers competing decisions and recorded outcomes. Process interruption immediately after a winning claim was not separately fault-injected.

**Acceptance:** Concurrent approve/approve and approve/reject from separate DB sessions produce one decision and at most one invocation attempt; rejection produces zero invocations; another user cannot read or decide without established permission; invalid request, archived target, revoked credential and failed run produce truthful outcome; same input cannot be modified by approval payload; durable request, resolver and run links survive refresh. Existing queue still works and no approval is orphaned between phases.

### Phase 3 — Inline approvals and Agent approval tab

- [x] Add lightweight local approval rendering within the existing Agent chronological conversation. Match Kit badge/button/section conventions. Display safe operation, instance, relevant parameters, current decision and real execution state; controls only when pending and authorized. Show approve/reject feedback without relying on unchecked client state.
- [x] After resolution persist the result in the same session and continue from the actual outcome. Run at most one bounded continuation and retain the persisted outcome if the provider is unavailable or times out. Reopening the conversation restores the stored outcome. A separate Continue/Resume control was not implemented. Repeat click/refresh/disconnection must not re-execute, duplicate conversation entries or mark failed work as successful.
- [x] Move existing standalone approvals LiveView content (current equivalent of `ApprovalsLive`) into Agent's Approvals tab: authorized pending list, count and recent resolved history (minimal existing list pattern). Enable cross-session and MCP cases. A link to an originating session is present only if the actor can open it. External approval does not create a local chat. No provider required to view or decide.
- [x] Make `/agent?tab=approvals` directly reachable (validate tab params), retain `/agent/:session_id` and existing chat deep links. Remove standalone sidebar Approvals entry. Preserve old `/approvals` route as a compatibility redirect to Agent's tab once verified, including existing bookmarks, route policy, deep-link refresh and breadcrumbs. Retire the standalone LiveView only after all callers are migrated. Use a small local component/helper if shared rendering is needed.
- [x] Check Home attention, any counts, agent activity and relevant audit links for old route references. No extra approval inbox global navigation, no new notification policy.

**Acceptance:** Browser: request → inline card → approve → actual operation run/outcome → same conversation response; reject → no operation run; refresh while pending and after decision; same request seen correctly in tab; other session/MCP request is discoverable without its own chat; no provider still permits authorized review. Two roles/no foreign visibility; dark/light, keyboard and narrow viewport; /approvals bookmark works. No duplicate controls, no lost requests, no parallel approval service.

### Phase 4A — Personal API tokens for MCP

- [x] Reuse existing Identity token verification/context construction and Account Settings tokens. Verify missing, malformed, revoked, expired (if supported), deactivated user and wrong credential cases. Apply current user permissions for every request, including discovery and status lookups. Never derive actor from request body or substitute the first admin.
- [x] Document transition from `CONTEXLA_MCP_API_KEY` to a named personal API token created using existing Account Settings. Provide endpoint/header configuration with placeholders, a revocation procedure, and explicit upgrade warning. Existing consumers need to update credentials; the shared key must no longer grant access at the end of this phase.
- [x] Remove legacy shared-key authentication and its now-unused config/docs/setup/release references, scoped only to MCP. Verify no privileged fallback and no other API/token workflows broken. Avoid displaying/logging token material. Preserve current authorization model; no new token scopes or OAuth implementation unless already part of Identity's existing contract.
- [x] Test user A/B, administrator/operator, actual audit identity, revocation after first use and pending approval behavior. Use isolated fixtures. Verify credentials are never accepted as URL query params or through an unguarded alternate route.

**Acceptance:** Named token invokes only owner's authorized operations; wrong/missing/revoked credentials are denied; shared key rejected even when environment configured; audit requester is actual user. Account token creation/revoke and existing API routes still work. Auth works without requiring configured AI provider on server.

### Phase 4B — MCP protocol and real-client operation

**Approved compatibility deviation:** use the `2025-11-25` Streamable HTTP
JSON profile with the official Python MCP SDK `2.4.1`. Retain its initialize
handshake and document supported versions in [MCP setup](../development/mcp.md).
Dedicated rate limiting remains deferred to Operational Readiness.

- [x] Serve the approved **2025-11-25 Streamable HTTP JSON-response profile** at `/api/mcp`. Support the initialize handshake, ping and advertised tools with the verified Python SDK. SSE and server-side protocol sessions remain out of scope.
- [x] Return valid UTF-8 JSON-RPC envelopes with correct request IDs/status, method/parameter validation, protocol vs. tool execution errors, notifications without erroneous JSON-RPC replies, and authentication, Origin and version errors. Automated coverage includes duplicate and malformed Origin, an absent Origin for non-browser clients, and exact configured scheme, host and port. The official client verified its normal HTTP headers and JSON response path. An exhaustive Accept and Content-Type error matrix was not verified. Dedicated MCP rate limiting is deferred to Operational Readiness.
- [x] tools/list advertises the shared authorized specs and correct JSON schema; tools/call dispatches through the same allowlist and instance checks. Use actual results and selected revision's supported structured content where applicable, not fabricated success. Approval pending returns an explicit request handle/state (not execution success); existing status tools return real decisions and linked run outcomes. Unknown names and malformed arguments never execute. Use the same Section 3.5 exposed names and authorized lookup on list and call, without a raw canonical-name fallback; document the compatibility impact.
- [x] Exercise the pinned official MCP Python SDK v2 Client over the actual HTTP endpoint, not just curl or custom JSON-RPC mocks: connect/discover, list, select an explicit instance, invoke a real read query, invoke a controlled requires-approval operation, receive pending handle, resolve from Agent Approvals tab, query decision and run. Rejection and denied requests tested as well. Verify no local Agent session is silently created. MCP remains functional if built-in AI provider absent.
- [x] Add short configuration/troubleshooting docs: exact endpoint, headers, token setup, protocol/client/version, supported calls, status lookup, unsupported features and old shared-key migration. Avoid promising generic client compatibility that was not verified.

**Acceptance:** Automated controller/protocol matrix and real external client evidence; actual read and controlled approval-required operation succeed with correct actor/run; invalid transport/JSON/types/IDs/versions/headers/auth are handled without 500 caused by malformed client input, no privilege escalation. No SSE/OAuth/session or event infrastructure unless essential to agreed client; if a new transport or auth model is required, stop and explicitly re-scope.

### Phase 5A — Provider verification

- [x] Verify Anthropic and Ollama adapters, SDK behavior and Secrets precedence. Disabled and expired assigned credentials block the call even when fallback is configured.
- [x] Verify ordinary text, tool-call result pairing, invalid tools, approval pause and continuation, loop limits, timeout, missing provider or credential, unavailable model and malformed responses in deterministic fixtures.
- [x] Classify live-provider cases separately. Prior Ollama text smoke remains recorded. Live Anthropic and Ollama tool calls are unverified.
- [x] Run the Activity no-tool regression against both provider-specific fixtures.

**Acceptance:** Provider tests, all four application packages compile, clear credential/model/provider states, model cannot bypass the allowlist. Live provider cases explicitly classified as passed or not verified (no silent claim).

### Phase 5B — Useful Application read operations

- [x] Confirm every installed application's actual declared public operations, descriptions, inputs and outputs. Test discovery and one useful read from Website Health and Uptime Monitor existing query operations. Do not create aggregate platform-level application queries when a package already owns them.
- [x] For Content Integrity Monitor, if still missing, expose one or two small declared read queries for existing monitor/status/issue summary data. For Content Feeder, reuse its existing real status/query functionality; add a minimal recent run/status query only if absent. Preview is an active command, not the read-safe status query; reuse the classification/guard already established in Phase 1A. Use package-owned services, SDK declarations and existing authorization; no direct platform-to-concrete-app coupling.
- [x] Queries must be read-only, bounded, instance-scoped and return concise structured, safe output with status and identifiers. Use declared output/schema contracts where supported. No bulk export, automatic scans, new package domain entities, generic query engine or refactor of Website Health into several applications in this plan.
- [x] Verify actual discovery and read via both Agent and MCP, including at least one previously missing query, multiple instances of same type and wrong instance. Agent should ask for clarification rather than select first instance when ambiguous. Ensure queries do not accidentally invoke costly writes or change configuration.

**Acceptance:** All four installed packages retain existing behavior; at least Website Health and another package's useful read queried through both entry points. Any added query has focused package tests; zero direct dependencies from platform on concrete packages.

### Phase 6 — Integrated acceptance and release

- [x] Run the complete platform gate and focused Intelligence, Identity, MCP, Operations and LiveView tests. Verify both providers and all four Applications. Record the test relocation and exact counts in the closeout.
- [x] Verify an empty installation and an upgrade from the prior schema in disposable databases, including legacy conversations and pending approvals. Build and start a release, then check health, authentication and real assets.
- [x] Exercise the integrated acceptance matrix. Record Chrome checks at real desktop and narrow viewport widths, and reproduce external approval and concurrency against the running endpoint.
- [x] Update Agent navigation, MCP protocol/authentication and troubleshooting, approval behavior, installation and upgrade documentation.
- [x] Commit the integrated implementation and record evidence and justified deferrals for independent review.

## 5. Integrated acceptance matrix

| Scenario | Required evidence |
|---|---|
| Full page Agent | One entry and one composer; no app side panel; distinct read-only explanation still works if retained. |
| Session ownership and persistence | Two users; two sessions; URL refresh; browser change; switch during response; disconnect; late timeout/completion; archive; no accidental sessions, lost responses or cross-session state. |
| Inactive/unconfigured provider | Past messages readable; clear unavailable state; Approvals tab usable; external MCP server usable. |
| Tool authorization | Forged/unlisted returned call; exact alias round trip/collision/length; no-tool Activity explanation; invalid input; wrong target; explicit instance; Feeder preview command not read-safe; zero unauthorized side effects. |
| Approval success | Request linked to correct turn, pending before execution; approve once; real run/actual result; same conversation continues without duplicate operation. |
| Approval failure and concurrency | Reject, concurrent approve/approve and approve/reject, invalid ID, changed permission/instance/version, failed/ambiguous execution, provider failure after decision; no duplicate execution, truthful status and safe resume. |
| Approval visibility | Context-scoped pending count/list/history/status, other user's request, current authorized roles, old route/bookmark redirect, external request without fake session. |
| MCP authentication | Personal token from Account Settings, actual owner, operator/admin policy, no shared-key admin impersonation, missing/invalid/revoked credentials; sensitive headers not logged. |
| MCP protocol and client | Official Python MCP SDK 2.4.1 against the approved 2025-11-25 profile, with initialize, discovery through tools/list, actual calls, invalid inputs, Origin and protocol version coverage. The Phase 4B entry records the scope of HTTP-header verification. |
| External approval | MCP call returns pending handle; user decides in Agent; external client reads true decision and outcome through existing status tools. |
| Providers | Deterministic full tests for both adapters plus explicitly verified live smoke(s) where possible; no secret leaks or silent provider fallbacks. |
| Application coverage | Existing four packages compile; at least two real useful status queries via both Agent/MCP; targeted tests for query additions. |
| UI regression | Both themes, real narrow width, keyboard/focus, sidebar collapsed/expanded, Favorites, Applications, Views, Activity and System links. |
| Release | Existing migration upgrade/clean install, assets, package compilation, release build/startup/health; all baseline regression gates. |

## 6. Implementation discipline

- Prefer existing domain functions, schemas, SDK contracts, Kit and Layout. Add a small helper only when a second caller actually needs it. Do not introduce generic orchestration, repository wrappers, global locks or a tool registry parallel to BundleRegistry.
- Avoid changing public contracts merely for naming consistency. When extending Runner/Tools metadata, preserve existing callers or migrate them together with tests. Only add persistence when it resolves a demonstrated request/session/approval correctness issue. Keep schema additions backward compatible and verify the migration.
- Treat the authenticated user, exact authorized instance, declared operation schema, persisted approval, real run and invocation state as sources of truth. A model and a browser are not sources of authorization.
- Keep unrelated previous plans frozen. Regressions discovered in this scope should be fixed in the relevant phase; unrelated improvements become separate backlog items.
- After each checkpoint record implementation commit, test commands/results, manual cases and deviation from plan. Do not start the next checkpoint while a critical authorization, execution correctness or data-loss issue remains open.

## 7. Final completion definition

Contexla has one useful Agent workspace for conversational work, inline human approval and a small internal approval queue for outstanding external requests. All requests use existing declared Operations and Tools, a real authenticated actor and a selected instance. External MCP clients can interoperate using a documented tested protocol and personal API token. No second AI chat, no implicit sessions, no shared admin key, no approval execution race, no blind instance selection and no assumed success. Existing platform navigation, application functionality, data and UI Kit/Layout remain intact.

Notifications remains the next independent platform priority. Solutions and broader organization features remain deferred.

---

## Phase 0 Findings

**Investigation date:** December 31, 2026  
**HEAD:** `2d93a12` (Tags stabilization: atomic sync, deferred creation, arrow focus/touch, regression tests)  
**Working tree:** Clean

### Physical tables and schema concordance

The rename migration `20261222000003_rename_tables_to_strategy_c.exs` renamed agent tables to intelligence names. Ecto schemas are consistent with physical DB tables.

| Schema module | Physical table | Renamed from | Migration |
|---|---|---|---|
| `Intelligence.Session` | `intelligence_sessions` | `agent_sessions` | `20261222000003` |
| `Intelligence.Turn` | `intelligence_turns` | `agent_turns` | `20261222000003` |
| `Intelligence.ApprovalRequest` | `intelligence_approval_requests` | `agent_approval_requests` | `20261222000003` |

FK column `agent_session_id` in turns and approval_requests is a column name (not a table reference). Postgres updated the FK constraint automatically on table rename. No mismatch.

**Approval columns:** `id`, `requested_by_user_id`, `agent_session_id` (nullable FK → `intelligence_sessions`), `instance_id`, `operation_id`, `input`, `status` (pending/approved/rejected), `resolved_by_user_id`, `resolved_at`, `run_id`, `inserted_at`, `updated_at`.  
No `token_id` column — Phase 2 migration must add nullable `token_id` for MCP-originating requests.

### Module/path concordance (Section 2 historical paths → HEAD)

| Historical | Current (HEAD) | Module |
|---|---|---|
| `platform/lib/agent_sessions.ex` | `platform/lib/intelligence/sessions.ex` | `Intelligence.Sessions` |
| `platform/lib/agent_sessions/{session,turn}.ex` | `platform/lib/intelligence/{session,turn}.ex` | `Intelligence.{Session,Turn}` |
| `platform/lib/agent_approval_requests.ex` | `platform/lib/intelligence/approvals.ex` | `Intelligence.Approvals` |
| `platform/lib/agent_approval_requests/approval_request.ex` | `platform/lib/intelligence/approval_request.ex` | `Intelligence.ApprovalRequest` |
| `web/live/approvals_live.ex` | `platform/lib/web/live/intelligence/approvals_live.ex` | `ApprovalsLive` |
| `web/live/intelligence/components/ai_panel_component.ex` | unchanged — **still mounted in layouts.ex** | `AiPanelComponent` |
| `web/live/intelligence/components/ai_explain_component.ex` | unchanged | `AiExplainComponent` |

### Confirmed issues by phase

#### Phase 1A blockers — must pass security tests before Phase 1B

1. **Runner dispatch bypass (critical):** `handle_completion` in `runner.ex` calls `Tools.dispatch(ctx, name, input)` for every provider-returned tool call without checking whether `name` was in the allowed set sent to the provider. Affects `:none` mode, named allowlists, and `:all`. A provider hallucinating a tool call when `tools: :none` was sent would still execute.  
   _Test required (Phase 1A gate):_ Call Runner with `tools: :none`; provider fixture returns a `tool_use` block; assert `Tools.dispatch` is never called and no DB side effects occur.

2. **Provider fallback (silent):** `fetch_provider` failure silently falls back to `Intelligence.default_provider()`. Must fail closed with an explicit error.

3. **`auto_instance_id` in tool packages:** `invoke_tool_package` calls `Applications.list_navigation_instances(ctx)` and uses the first result if `instance_id` is nil or not a valid UUID. Must be removed in Phase 1A; all tool packages require explicit valid UUID.

4. **Approval return is text-only:** `Tools.dispatch` for approval-required operations returns a plain string with `approval_request_id=<uuid>` embedded. Phase 2 must return structured pending metadata.

5. **`get_approval` unscoped:** `Tools.get_approval` calls `Approvals.get_request(id)` with no actor check. Any request_id returns any user's approval.

6. **`list_connections` unscoped:** Internal query has no UserContext scoping.

#### Phase 1B/1C

7. **AI panel still live:** `layouts.ex` mounts `AiPanelComponent` with `tools: :all`. Phase 1B removes it after callers confirmed absent.

8. **Unsupervised `Task.start`:** `agent_live.ex` uses `Task.start/1` (not supervised). Session switch during async response → `handle_info` else branch → turn NOT written to DB. Confirmed lost-response bug. Phase 1C.

9. **`tools: :all` unconditional:** AgentLive passes `tools: :all` unconditionally. After Phase 1A adds the dispatch guard this remains appropriate; AiExplainComponent's `tools: :none` is also correct.

10. **Nested button bug:** Session list has `<button phx-click="select_session">` containing `<button phx-click="archive_session">`. Invalid HTML; fix in Phase 1B.

#### Phase 2 — Approval consistency

11. **Approvals completely unscoped:** `count_pending/0`, `list_pending/0`, `list_resolved/1`, `get_request/1` have no actor parameter. Any authenticated user can read any request.

12. **Approve-before-execute race:** `approve/2` calls `Operations.invoke` BEFORE updating status to `"approved"`. Two concurrent approvals can both pass the pending check and both execute.

13. **GET-then-UPDATE:** No atomic conditional UPDATE. Phase 2 replaces with `Repo.update_all ... WHERE status = 'pending' RETURNING id`.

14. **Any user can reject:** `reject/2` accepts any UserContext; no ownership/authorization check.

15. **No originating token on approval row:** After token deletion (revocation = deletion), there is no way to verify the credential from the approval row. Fail-closed policy: treat revoked token as unauthenticated → deny approval. Phase 2 migration adds nullable `token_id`.

#### Phase 4A/4B — MCP

16. **Shared-key admin impersonation:** `CONTEXLA_MCP_API_KEY` / config key `:mcp_api_key` → `Identity.get_first_admin()`. Must be removed in Phase 4A.

17. **`scope: "platform"` elevation:** A `ctx_` token with `scope: "platform"` resolves to `get_first_admin()` — same escalation as the shared key. Phase 4A: reject `"platform"`-scoped tokens for MCP; only `"user:<id>"` scope is per-user.

18. **No allowlist check in MCP controller:** `tools/call` dispatches straight to `Tools.dispatch(ctx, name, args)` without validating `name` against `Tools.specs(ctx)` first.

19. **Protocol incomplete:** Only `tools/list` and `tools/call`. No `server/discover`, no initialization, no version header validation, no Origin check. Phase 4B.

### Tool catalog: complete, zero collisions

51 canonical IDs total across all packages and built-ins:

| Package | Count | Query ops | Notes |
|---|---|---|---|
| Platform built-ins | 5 | — | `contexla.{list_instances,list_connections,get_invocation,get_approval,get_operation_run}` |
| website_health | 14 | 1 (`get_status`) | 4 ops in `package.ex` absent from `application.json` — not discoverable (see below) |
| content_feeder | 8 | 1 (`feeder.feed.preview` — misdeclared, see decision) | — |
| content_integrity_monitor | 4 | **0** | Phase 5B: add 1-2 read queries |
| uptime_monitor | 4 | 1 (`get_status`) | — |
| com.contexla.tool.web-browser | 12 | — | — |
| com.contexla.tool.endpoint-probe | 4 | — | — |

**Alias audit: ZERO collisions.** All 51 aliases are unique. Longest: `com__contexla__tool__endpoint-probe__inspect_certificate` = 56 chars (limit 64 ✓). All characters valid (letters, digits, underscores, hyphens).

**Undeclared website_health operations** (in `package.ex`, absent from `application.json`): `website_health.set_operation_schedule`, `website_health.pause_monitor_operations`, `website_health.resume_monitor_operations`, `website_health.get_health_issues`. Invocable via `Operations.invoke` but not discoverable through BundleRegistry/Agent/MCP. Phase 5B: evaluate whether to declare or document.

### Feeder preview scope decision: Option B

**Finding:** `feeder.feed.preview` is declared in `"queries"` section of `applications/content_feeder/application.json` but its handler calls `Fetcher.fetch(feed)` — an outbound HTTP request. Declaration/implementation mismatch.

**Callers:** Zero manual preview UI callers in `content_feeder/lib/web/`. Zero platform callers. Only `execute_operation` in `package.ex`.

**Transport guard:** `Operations.invoke` defaults to `transport: :command`. `allow_transport(_op, :command) → :ok` passes for any declared operation type. Changing declaration from query to command causes zero functional regression.

**Decision: Option B** — move `feeder.feed.preview` from `"queries"` to `"commands"` in `applications/content_feeder/application.json`. No other files need changing. Phase 1A implements this single-file change, then verifies preview is not advertised in read-safe discovery.

**Affected files:** `applications/content_feeder/application.json` only.  
**Acceptance check:** `feeder__feed__preview` appears in Agent/MCP `tools/list` as a command; it is not included in any read-only/query-scoped discovery path.

### Activity no-tool bypass regression fixture (Phase 1A gate)

`AiExplainComponent` calls `Runner.run(messages, ctx: ctx, tools: :none, system: system)` — correct. But the Runner dispatch bypass (finding #1) means a provider returning a tool_use block would still execute even with `tools: :none`.

**Required fixture (must be written and passing before Phase 1B):**
1. Call `Runner.run` with `tools: :none`, using a deterministic provider fixture that returns a `tool_use` block.
2. Assert: `Tools.dispatch/3` is never called; zero DB writes; Runner returns an error or non-tool result.
3. This test lives in `platform/test/intelligence/runner_test.exs` (file may need to be created).

### MCP reference client (SDK version pending manual verification)

**Selected:** Official MCP Python SDK v2 Client, 2026-07-28 Streamable HTTP JSON-response profile.

**Acceptance script for Phase 4B verification:**
```python
import asyncio
from mcp.client.streamable_http import streamablehttp_client
from mcp import ClientSession

async def verify():
    async with streamablehttp_client(
        "http://localhost:4100/api/mcp",
        headers={"Authorization": "Bearer ctx_<personal_token>"}
    ) as (read, write, _):
        async with ClientSession(read, write) as session:
            await session.initialize()
            tools = await session.list_tools()
            print(f"Tools ({len(tools.tools)}): {[t.name for t in tools.tools]}")

asyncio.run(verify())
```

**Manual step required before Phase 4B:** Run `pip install mcp && python -c "import mcp; print(mcp.__version__)"` in dev environment. Record exact version. Verify SDK changelog confirms 2026-07-28 Streamable HTTP support.



### Phase 5A evidence (2026-12-31, on top of c388921)

- **Provider verification (code):** confirmed Anthropic/Ollama implementations and SDK usage (`Contexla.Intelligence.Providers.*.Provider` implement SDK behaviour). Credential precedence unchanged and verified by code/tests: Runner resolves managed secret via `Secrets.resolve_for_use("intelligence_provider", provider.key, "api_key")`; assigned-but-missing-key/disabled/expired resolve errors return `{:error, {:credential_resolution_failed, ...}}` (no env fallback). Env key is used only when no managed secret is assigned (`:not_found` => `{:ok, []}`), matching existing provider behavior. Explicit provider selected after session creation but removed from registry returns `:no_provider`.
- **Leakage hardening:** provider HTTP/request failures no longer include upstream body/message/reason in returned errors/log strings; Agent error mapping returns stable user-safe messages (no raw provider payload/secret). Malformed provider JSON/tool payloads return safe `invalid_response` errors.
- **Deterministic contract tests (mocked HTTP via Req.Test):** added `platform/test/intelligence/provider_contract_test.exs` covering Anthropic/Ollama success parsing (tool_use/tool_calls), safe error mapping (no leaked secret/body), and request failure mapping. Extended `platform/test/intelligence/runner_test.exs` with provider matrix: ordinary text, one valid tool call, multiple tool calls + paired tool_results, invalid/unknown tool, tool execution error, malformed tool input, max loop turns, explicit provider removal after session creation. Existing Phase 1A no-tool Activity explanation regression remained passing.
- **Targeted verification:** `cd platform && mix test test/intelligence/provider_contract_test.exs test/intelligence/runner_test.exs --seed 0` => 22 passed. `mix test test/intelligence --seed 0` => 114 passed. `mix test test/web/live/agent_live_test.exs --seed 0` => 20 passed. Provider package compile checks: `intelligence/providers/anthropic mix compile`, `.../ollama mix compile`, `.../sdk mix deps.get && mix compile` succeeded; provider package test suites contain no tests (`There are no tests to run`).
- **Live smoke (approved local dev config only):** Ollama local smoke passed (ordinary text) with `llama3.1:latest` via `Provider.complete` (`OLLAMA_OK=OK`); no secrets used. Anthropic live smoke **not verified** (no approved dev API credentials configured in environment/managed secret for this workspace). No additional models installed/downloaded.
### Baseline test coverage

- Intelligence test files at HEAD: `platform/test/intelligence/approvals_count_test.exs` (1 file — minimal)
- Phase 1A must create `platform/test/intelligence/runner_test.exs` and `platform/test/intelligence/tools_test.exs` with the full security suite
- Platform test count at HEAD `2d93a12`: 644 tests, 0 failures (from tags stabilization commit record)


### Phase 4 closure evidence (2026-12-31, HEAD baseline 5d2d4b4)

- **Baseline:** `main...origin/main`, HEAD `5d2d4b4` (`Phase 4 corrective cycle 3: MCP protocol hardening, 809 tests pass`). Working tree had only unrelated untracked `platform/ExAws.request(ex_config)` (0 bytes, untouched). No existing tracked local changes were discarded.
- **Duplicate Origin regression test:** fixed to place two actual `Origin` headers in `conn.req_headers` (Phoenix `put_req_header` replaces). Added configured HTTPS origin acceptance and rejection for wrong scheme/port/malformed origins. (`platform/test/web/controllers/mcp_controller_test.exs`)
- **Targeted verification:** `cd platform && mix test test/web/controllers/mcp_controller_test.exs --seed 0` => 39 passed, 0 failures.
- **Full platform suite (Phase 4 closure checkpoint):** `cd platform && mix test` => 810 passed, 7 excluded, 0 failures.
- **Real external MCP client acceptance (local, actual HTTP endpoint):** official Python MCP SDK `mcp==2.4.1` (`python -m pip show mcp`) with `mcp.client.streamable_http.streamable_http_client` + `mcp.ClientSession` against running Contexla dev endpoint `http://127.0.0.1:4100/api/mcp` (personal `ctx_` token, user-scoped). Negotiated protocol `2025-11-25` (also accepted `2024-11-05/2025-03-26/2025-06-18/2025-11-25` by controller).
  - Evidence (scripted): initialize/list_tools succeeded (`TOOL_COUNT=54` incl. `website_health__get_status`); authorized read query `website_health__get_status` on existing Website Health instance returned real result (`is_error=False`); wrong-instance and missing-arg calls returned tool errors (no execution); approval-required `integrity.demo_setup` returned pending handle with `request_id`; `contexla__get_approval` returned pending then resolved statuses; rejection path resolved to `rejected` with no run; approval path was resolved via Agent approval domain (same admin user context) and MCP status reflected `approved` + `execution_note=execution_failed` (operation execution failed on that dev instance state; no silent success claimed). No local Agent chat session was created.
- **MCP docs/migration:** added `docs/development/mcp.md` (endpoint, headers, personal token setup/migration from removed shared key, supported protocol/capabilities, approval polling, limitations).
- **Rate limiting:** no dedicated MCP-specific rate limiter found; documented as limitation (deferred to operational readiness plan). Existing auth/Origin/protocol/JSON-RPC/body parsing controls remain.
- **Remaining Phase 4 gaps:** real external-client evidence was local (not a third-party hosted client product matrix); live approval execution success not demonstrated because selected dev approval operation failed on instance state (captured as truthful status). Broader rate-limiting infra intentionally deferred.

### Phase 5 closeout (2027-01-01)

- **Commits reviewed:** `5d2d4b4` was the independently reviewed 809-test baseline. `c388921` contains the Phase 4 Origin tests, MCP documentation and external-client evidence. `d0c0dae` contains the Phase 5A provider changes and recorded checks. `24db352` completes the resumed implementation. Phase 6 awaits independent review.
- **Read contracts:** `feeder.get_status` returns the Instance ID, feed counts by status and the latest five stored Runs. `integrity.get_status` returns the Instance ID, non-archived monitor count, open or acknowledged issue count for those monitors and the latest stored Run or null. Both take an empty Application input object and publish output shapes through the SDK. Agent and MCP require `instance_id` at the shared tool boundary. The package queries aggregate counts in SQL and return only selected status fields and identifiers. Feeder preview remains an outbound-fetch command and the read transport rejects it. Existing Website Health and Uptime status queries were reused.
- **Declared catalog:** Website Health has 14 Operations, Content Feeder nine, Content Integrity Monitor five and Uptime Monitor four, with one status query each. Reviewed the registered IDs, types, descriptions and schema maps. Legacy Website Health clauses `set_operation_schedule`, `pause_monitor_operations`, `resume_monitor_operations` and `get_health_issues` have no manifest declarations. The current Operation boundary rejects undeclared IDs before execution and Agent/MCP omit them from discovery.
- **Cross-surface evidence:** Started the four compiled packages through the normal registry on the isolated PostgreSQL test partition `_phase5b_reads`. Applied platform migrations and ran `mix contexla.platform.bundle_registry.migrate` against that partition. The local verification harness ran with `MIX_ENV=test`, package ebin paths in `CONTEXLA_APPLICATION_PACKAGES` and `mix run --no-start .tmp/phase5-env/verify_reads.exs` from `platform`. The Agent Runner used a deterministic provider fixture and the real shared dispatch boundary. The official Python SDK `mcp==2.4.1` used `streamable_http_client` with an `httpx2.AsyncClient` bearer header and `ClientSession` over loopback HTTP. It negotiated `2025-11-25` and called the real endpoint with the server AI providers disabled.
- **Results:** Each surface discovered and read Website Health, Uptime, two distinct Integrity Monitor Instances and Feeder. Stored fixtures exercised open, acknowledged and resolved issues, an archived monitor, an empty Integrity Monitor Instance, an unrelated Feeder Instance and the five-Run cap. Both entry points rejected absent, archived and wrong-package Instance targets. MCP also rejected a malformed UUID. The Agent fixture checked the clarification instruction for an ambiguous request without making an Operation call. Ten successful Invocations were attributed to the authenticated operator. Rejected calls created zero Invocations. Application records, Instance configuration, Oban jobs and Agent Sessions were unchanged.
- **Side effects:** Verification exposed an unconditional webhook dispatch job after every Operation. Declared queries still record Invocations and update Activity. Automatic completion and failure webhooks apply to commands and jobs. A platform regression test checks command enqueue and query suppression. No SDK callback signatures or database migrations changed.
- **Provider follow-up:** Replaced placeholder Runner assertions with checks for tool-result pairing and an actual approval pause with zero Operation Runs. Anthropic and Ollama HTTP fixtures exercise the Activity no-tool boundary and safe errors. Additional tests cover a missing Anthropic key, disabled and expired managed keys with a configured fallback, an unavailable Ollama model and malformed completions. Both adapters reject malformed tool arguments.

| Verification | Result |
|---|---|
| Platform `mix compile` | Passed |
| `mix test test/intelligence/provider_contract_test.exs test/intelligence/runner_test.exs --seed 0` | 27 passed |
| `mix test test/operations_test.exs test/web/controllers/application_operation_controller_test.exs test/intelligence test/web/controllers/mcp_controller_test.exs test/web/live/agent_live_test.exs --seed 0` | 189 passed |
| Platform `mix test` | 828 passed, seven `:s3` exclusions, zero failures |
| Platform `mix precommit` | Passed in a source snapshot with a separate test DB so the formatter leaves unrelated working files alone. 828 passed, seven excluded. |
| `mix compile` and `mix test` in `applications/content_feeder` | Compile passed, 62 tests passed |
| `mix compile` and `mix test` in `applications/content_integrity_monitor` | Compile passed, six tests passed |
| `mix compile` and `mix test` in `applications/uptime_monitor` | Compile passed, no tests defined |
| `mix compile` and `mix test` in `applications/website_health` | Compile passed, 128 tests passed |
| `mix compile` and `mix test` in each of `intelligence/providers/{sdk,anthropic,ollama}` | All compiled. Adapter tests ran from the platform. No standalone tests defined. |

- **Limitations for review:** The prior Ollama text smoke remains recorded. The local server launched for this checkpoint returned HTTP 500 and reported denied access to the installed model files. Live Ollama text and tool behavior were unverified in this run. Anthropic live verification remains unverified. Ambiguity was exercised with a controlled provider, leaving free-form model behavior and production deployment unverified. The Phase 4 protocol deviation, approval smoke limitation and rate-limit deferral remain open review items. The platform already directly depends on Website Health and currently updates drifting Instance version pins on lookup. Phase 5 introduced no new package dependency and used matching versions for the read checks. Existing Playwright availability and sandbox teardown warnings were present during the platform checks.
- **Workspace:** Independent provider builds generated the untracked Ollama and provider SDK lockfiles. CI runs `mix deps.get` for each standalone provider and the platform resolves its provider dependencies from its tracked lockfile. The two generated provider locks remain local. Prior build directories and other unrelated untracked files were excluded from the commits.

### Phase 5 corrective closure

- **Baseline and implementation:** Reviewed `464ec32` with 828 passing
  platform tests. Corrective implementation `c9e0039` adds migration
  `20270101140943`. New requests store the version validated at the Operation
  boundary. Execution requires the recorded version, stored Instance pin and
  installed definition to match. Older unresolved requests remain visible
  and cannot execute without a recorded version. Agent/MCP reads reject
  drift without changing the Instance. Atomic claims, token checks and
  requester/approver identities remain covered.
- **Historical failure:** A read-only inspection found no Invocation linked
  to the old approved demo request and no matching Invocation in its execution
  window. The stored Instance was a draft Integrity Monitor at version
  `0.1.0` with a purpose. The retained data establishes pre-execution
  failure but lacks the specific failed guard. Separately, the actual demo
  insert omitted the schema-required `entity_key`. The package now supplies
  it and its PostgreSQL regression test verifies initial setup and repeat.
- **Actual approval proof:** `MIX_ENV=test`, disposable partition
  `_agent_mcp_proof_review2`, all four package registrations, platform and
  package migrations, then `mix run --no-start ../scripts/run-local-agent-mcp-proof.exs`.
  Official Python MCP SDK `2.4.1` negotiated `2025-11-25` over loopback HTTP
  and received two structured pending handles. An actual Chrome browser
  signed in as a different administrator and resolved both in
  `/agent?tab=approvals`. MCP returned an approved request with a linked
  successful `integrity.demo_setup` Invocation and a rejection with no
  Invocation. PostgreSQL confirmed one successful Invocation and Monitor,
  separate requester and approver, and no Agent Sessions created. The legacy
  `/approvals` route redirects to the Agent tab.
- **Origin and providers:** Origin checks reject URI components outside the
  scheme, host and port and reject two independently valid headers. Requests
  without Origin remain supported. Both adapters reject invalid text,
  malformed or duplicate tool identities and invalid arguments. Model
  unavailability, timeout and invalid response have sanitized failure states.
  Dedicated rate limiting and unverified optional live tool calls remain
  deferred under the review decision.
- **Stored data:** The two new package PostgreSQL tests verify Instance
  isolation, empty results, counts, excluded archived and resolved records,
  and the Feeder five-Run cap. Platform tests verify Invocation persistence,
  an Activity event, suppressed query webhook jobs, and the command webhook.

| Corrective verification | Result |
|---|---|
| Platform `mix compile --warnings-as-errors` | Passed |
| `mix test test/operations_test.exs test/intelligence test/web/controllers/mcp_controller_test.exs test/web/controllers/application_operation_controller_test.exs test/web/live/agent_live_test.exs test/web/live/approvals_live_test.exs --seed 0` | 204 passed |
| Platform `mix test` and snapshot `mix precommit` | 835 passed each, seven S3 exclusions, zero failures |
| `mix compile` and `mix test` in the four Application packages | All compiled. Feeder 63, Integrity Monitor eight, Website Health 128, Uptime Monitor no tests. PostgreSQL tests enabled with a disposable `CONTEXLA_PACKAGE_TEST_DATABASE_URL`. |
| `mix compile --warnings-as-errors` and `mix test` in provider SDK, Anthropic and Ollama | All compiled. No standalone tests. Adapter fixtures ran in the platform suite. |

### Phase 6 closeout

Phase 5 closure `3858f9e` was the starting point for Phase 6. Implementation
commit `ceee7e8` fixes response lifecycle and separates release dependencies.
Commit `25905dc` enables on-demand code loading for separately registered
packages in serving releases. The working development database was only read during the
historical failure investigation. All fixtures, migration writes and release
checks used disposable PostgreSQL databases and a separate local S3 bucket.

| Acceptance | Evidence |
|---|---|
| Agent and Session lifecycle | The supervised response owns its original assistant turn and its deadline, independent of the originating browser. Session switching preserves both active responses. The focused LiveView suite covered disconnect, reconnect, two owners, a provider timeout, and recovery of a stale pending turn without replay. Existing pending uniqueness and terminal update tests covered concurrent response creation and late completion. A real inline approval created one successful Invocation and persisted its outcome even though the provider continuation timed out. |
| Approvals and Activity | The Chrome Approvals tab exercised pending, approved, rejected and resolved history with providers disabled. It also verified the legacy redirect and the approved Operation in Activity. Shared boundary tests covered Activity publication, authorized visibility, token revocation, changed actor, archived targets, version drift and historical approvals. Both competing approve/approve and approve/reject were exercised with the normal PostgreSQL pool, with exactly one decision and at most one Invocation. |
| MCP and Application reads | Re-ran the official Python SDK `2.4.1` against the actual HTTP endpoint with `2025-11-25`. Create, approve, reject and poll verified one successful Invocation, no Invocation for rejection and no Agent Session. Reused the Phase 5 real status reads from all four Applications and the focused package PostgreSQL regressions. |
| Browser and responsive layout | `CONTEXLA_PROOF_PHASE6=1 mix run --no-start ../scripts/run-local-agent-mcp-proof.exs` with disposable partition `_agent_mcp_proof_phase6d`. Chrome `159.0.8154.109` at 1280 px and 390 px with the CSS viewport width measured at 390 px. Verified sessions opened and selected by keyboard, expanded/collapsed shell, light/dark selection, Favorites, Applications, Views, Activity and System navigation, the legacy redirect, reload, ownership from a separate browser context, and archive. |
| Migration | Used `mix ecto.migrate --to 20261231000010` in `contexla_test_phase6_upgrade` to apply the actual prior migration set. Inserted a user conversation, assistant message and a pending versionless approval before applying the released `Contexla.Platform.Release.migrate_all/0`. Verified both messages and the pending approval survived. A subsequent decision recorded `approval_version_unrecorded` and zero Invocations. The released configuration wizard also migrated an empty `contexla_test_phase6_clean` database, paired its disposable S3 bucket and bootstrapped the administrator. |
| Package-neutral release | Removed the platform’s direct Website Health dependency. Moved 25 existing database-backed view tests to the owning package and kept them in the CI PostgreSQL gate. `scripts/build-release.ps1 -SkipDependencyFetch -Distribution` built a Windows BEAM release, deployed and digested its assets, independently compiled Website Health and validated the distribution ZIP. With no package registration the release booted with an empty Application registry and the Website Health module unavailable. With the separate package registered, its migrations applied and the release started Website Health at runtime. |
| Release startup and assets | `start.bat` served the clean release and the final build with separately registered Website Health. Both returned HTTP 200 from `/health/live` and `/health/ready`. Database, Oban, package registry and artifact storage reported `ok`. The signed-in Chrome smoke reached the authenticated password-change screen for the disposable bootstrap account. The released login page served digested CSS and JavaScript, and all four Application bundles built with manifest and content validation. The final archive check read 2858 entries. |

| Final local verification | Result |
|---|---|
| Platform `mix compile --warnings-as-errors` | Passed |
| `mix test test/intelligence test/identity_test.exs test/identity test/operations_test.exs test/web/controllers/mcp_controller_test.exs test/web/controllers/application_operation_controller_test.exs test/web/live/agent_live_test.exs test/web/live/approvals_live_test.exs --seed 0` | 227 passed |
| Platform `mix test` and isolated `mix precommit` | 814 passed each, seven S3 exclusions, zero failures. The 25 relocated Website Health tests passed in the package suite. |
| `mix compile`, `mix test` and `mix contexla.application.package` for the four existing Applications | All compiled and built. Feeder 63 tests, Integrity Monitor eight, Website Health 153, Uptime Monitor no tests. |
| Provider SDK, Anthropic and Ollama `mix compile --warnings-as-errors` and `mix test` | All compiled. No standalone tests. Provider contract fixtures ran in the platform suite. |
| CLI `mix compile --warnings-as-errors` and `mix test` | Compiled, 59 tests passed. |

**Justified deferrals:** Optional live Anthropic and Ollama tool calls remain
unverified. Dedicated MCP rate limiting remains with Operational Readiness.
The verified client profile is intentionally `2025-11-25`. Existing
management lookups that reconcile Instance pins are outside this change.
The full platform run excluded the seven S3-tagged tests, while actual release
readiness checked the disposable S3 bucket. Local verification observed
pre-existing warnings about unused test aliases, variables and optional
arguments, plus asynchronous sandbox teardown messages.
Production rollout and remote CI execution were outside this local acceptance.
No open blocker was found in the required local Phase 6 checks.

### Final corrective amendment

The independent review accepted Phase 5 and Phase 6 at `4053b22`. The final
implementation commit is `ff71220`. This amendment adds no database migration
and changes no MCP protocol or Application package contract.

| Accepted correction | Regression and acceptance evidence |
|---|---|
| Current user authorization | Approval reads, counts, status lookups and atomic decisions use the persisted active user and role. A stale administrator context loses cross-user access after demotion. A deactivated actor cannot view or decide requests. The shared dispatch boundary rereads the actor on each call. An Agent response returning a valid tool call after the actor was deactivated produced an authentication error and no Operation Run. Tests retained requester and approver attribution, version and originating-token guards, and competing decision coverage. |
| Agent approval visibility | The badge counts the requests rendered in the tab. Operators see their own external and conversation requests. Administrators can also decide other users' external requests. Conversation entries and history are shown only to the owner. Regression tests covered both roles, foreign private history, forged decision events and live demotion. Chrome independently exercised the two roles and the live change from three to two pending requests. |
| Archive during a response | Archiving the selected Session clears the composer and pending state, unsubscribes from the old topic and patches to `/agent`. A late completion remains attached to the original Session. LiveView verified the subscription and new response. Chrome verified keyboard archive during a pending response, immediate creation of a new conversation, and isolation from late completion. PostgreSQL confirmed the archived response persisted in its original Session. |

| Verification | Result |
|---|---|
| `mix compile --warnings-as-errors` | Passed. |
| `mix test test/intelligence test/identity_test.exs test/identity test/operations_test.exs test/web/controllers/mcp_controller_test.exs test/web/controllers/application_operation_controller_test.exs test/web/live/agent_live_test.exs test/web/live/approvals_live_test.exs --seed 0` | 233 passed, zero failures or exclusions. |
| `mix test` | 820 passed, seven S3-tagged exclusions, zero failures. |
| `mix precommit` in an isolated source snapshot | Passed, 820 tests passed, seven S3-tagged exclusions, zero failures. |
| Focused Chrome `159.0.8154.109` | Verified the Approvals tab and active Session archive against a running endpoint and disposable PostgreSQL database. A deterministic provider held the archived response until a new conversation started. Automated equivalents are in `agent_live_test.exs` and `approvals_live_test.exs`. |
| Official Python MCP SDK `2.4.1` over HTTP | Ran `mix run --no-start ../scripts/run-local-agent-mcp-proof.exs` with disposable partition `_agent_mcp_proof_final_amend` and Chrome. Structured pending requests were approved and rejected in the Agent tab. MCP status returned the approved decision, its linked Run and `succeeded`. The database confirmed one successful Invocation, none for rejection, no new Agent Sessions, and distinct requester and approver attribution. The rejected status had no Run link. |

The accepted Phase 6 release build, startup, health, package, asset, migration
and broader browser evidence above remains applicable. Those checks were not
repeated for this amendment. The local test run still reports pre-existing
test-code warnings and asynchronous SQL sandbox teardown messages.

Accepted limits remain the verified `2025-11-25` client profile, deferred MCP
rate limiting, optional live Anthropic and Ollama tool calls that remain
unverified, and legacy management lookups outside Agent/MCP that may reconcile
Instance pins. The seven S3-tagged tests were excluded in this amendment.
Phase 6 verified release readiness with a disposable S3 bucket. Production
rollout and remote CI were outside local acceptance. The Phase 2 through 4
entries above distinguish the implemented behavior from unverified scenarios.

All final corrective acceptance criteria are satisfied. No local acceptance
blocker remains. The implementation plan is closed.

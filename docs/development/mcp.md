# MCP (Model Context Protocol)

Contexla exposes Application Operations and Tool package operations over a **stateless MCP Streamable HTTP (JSON response) endpoint** for external clients.

## Endpoint

- **URL:** `POST /api/mcp` (JSON-RPC 2.0)
- **GET `/api/mcp`:** returns `405` (SSE/streaming not supported)
- **Protocol version:** negotiated/returned as `2025-11-25` (`MCP-Protocol-Version` response header). Accepted request versions: `2024-11-05`, `2025-03-26`, `2025-06-18`, `2025-11-25`.
- **Profile:** stateless JSON responses only. No SSE streaming, no OAuth, no server-side MCP sessions.

The independently reviewed compatibility profile retains the tested
`2025-11-25` handshake with the official Python SDK. The original
`2026-07-28` proposal is outside this profile.

## Authentication (personal API tokens)

MCP requires a **personal user API token** (`ctx_...`) created in **Account Settings > API Tokens**.

Send it as:

```http
Authorization: Bearer ctx_<your_token>
Content-Type: application/json
MCP-Protocol-Version: 2025-11-25
```

Notes:
- Only **user-scoped** tokens (`user:<id>`) are accepted. Platform-scoped tokens are rejected.
- The authenticated Contexla user is the actor for authorization, audit, and approval ownership.
- Missing/invalid/revoked credentials return JSON-RPC auth error (`-32001`) with HTTP 401.
- Never pass tokens in URL query params.

### Migration from legacy shared key

The legacy shared `CONTEXLA_MCP_API_KEY`/config `:mcp_api_key` admin-impersonation path is **removed**. Existing MCP consumers must create a personal API token in Account Settings and use `Authorization: Bearer ctx_...`.

## Supported methods/capabilities

- `initialize` (handshake)
- `ping`
- `tools/list` (authorized tool specs; same allowlist/alias naming as Agent tools)
- `tools/call` (executes through the normal platform Operation/Tool boundary)

Tool names use the double-underscore alias form for dots/slashes (e.g. `website_health__get_status`, `com__contexla__tool__web-browser__navigate`). Canonical IDs remain internal.

## Approval-required operations

When an Operation requires approval, `tools/call` returns
`structuredContent: {"status": "pending_approval", "request_id": "..."}`.
The human resolves it in **Agent > Approvals**. External clients poll:

- `contexla__get_approval` with `request_id`
- `contexla__get_operation_run` with `run_id` (after approval/execution)

No local Agent chat session is created for external MCP approval requests.
The request pins the Application version observed during validation. If the
installed version or Instance pin changes, or an older request has no version
recorded, execution is blocked. Submit a new request after checking the target
Instance and version.

## Origin / security checks

For browser-originated requests, a single `Origin` must match the configured
scheme, host and port. Paths, query strings, fragments, user information and
multiple values return `403`. Non-browser clients may omit `Origin`.

## Limitations / troubleshooting

- No SSE streaming, no OAuth, no MCP session persistence.
- No dedicated MCP-specific rate limiter is implemented in this endpoint. Existing auth, JSON/body parsing, and platform controls still apply; broader rate-limiting infrastructure is deferred to the operational readiness plan.
- `406`/content negotiation issues: send `Accept: application/json` (or default JSON).
- `400 Unsupported MCP protocol version`: send a supported `MCP-Protocol-Version` or omit it.
- `401`: token missing/invalid/revoked/not user-scoped.
- `403`: Origin mismatch.

## Local acceptance with Chrome and the Python MCP SDK

Compile the four Applications and use the `CONTEXLA_APPLICATION_PACKAGES`
registrations from `scripts/dev.ps1`. Use the official Python package
`mcp==2.4.1` and the existing Playwright installation for `tools/web_browser`.
The proof starts a loopback endpoint and provisions disposable accounts.

```powershell
# From platform with CONTEXLA_APPLICATION_PACKAGES configured
$env:MIX_ENV = "test"
$env:MIX_TEST_PARTITION = "_agent_mcp_proof_local"
mix ecto.create
mix ecto.migrate
mix contexla.platform.bundle_registry.migrate
mix run --no-start ../scripts/run-local-agent-mcp-proof.exs
```

The proof uses separate requester and approver identities, verifies successful
execution and rejection through MCP, checks both Instance records and counts
Invocations and Sessions. For a separately running disposable server, the
Python client also supports `request`, `verify` and `reads` subcommands. Pass the
personal token through `CONTEXLA_ACCEPTANCE_TOKEN`.

Set `CONTEXLA_PROOF_PHASE6=1` for the additional concurrent approval and
responsive browser checks. Use a fresh disposable partition for each run.
The standalone Feeder and Integrity Monitor status tests use a PostgreSQL
URL in `CONTEXLA_PACKAGE_TEST_DATABASE_URL`. Give them a disposable database
and run `mix test` in each package.

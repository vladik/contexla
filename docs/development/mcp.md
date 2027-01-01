# MCP (Model Context Protocol)

Contexla exposes Application Operations and Tool package operations over a **stateless MCP Streamable HTTP (JSON response) endpoint** for external clients.

## Endpoint

- **URL:** `POST /api/mcp` (JSON-RPC 2.0)
- **GET `/api/mcp`:** returns `405` (SSE/streaming not supported)
- **Protocol version:** negotiated/returned as `2025-11-25` (`MCP-Protocol-Version` response header). Accepted request versions: `2024-11-05`, `2025-03-26`, `2025-06-18`, `2025-11-25`.
- **Profile:** stateless JSON responses only. No SSE streaming, no OAuth, no server-side MCP sessions.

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

When an operation requires approval, `tools/call` returns a structured pending result (not execution success) containing `approval_request_id` and status. The human resolves it in **Agent > Approvals**. External clients poll:

- `contexla__get_approval` with `request_id`
- `contexla__get_operation_run` with `run_id` (after approval/execution)

No local Agent chat session is created for external MCP approval requests.

## Origin / security checks

For browser-originated requests, `Origin` is validated against the configured platform origin. Mismatched/invalid origins are rejected (`403`). Non-browser clients typically omit `Origin`.

## Limitations / troubleshooting

- No SSE streaming, no OAuth, no MCP session persistence.
- No dedicated MCP-specific rate limiter is implemented in this endpoint. Existing auth, JSON/body parsing, and platform controls still apply; broader rate-limiting infrastructure is deferred to the operational readiness plan.
- `406`/content negotiation issues: send `Accept: application/json` (or default JSON).
- `400 Unsupported MCP protocol version`: send a supported `MCP-Protocol-Version` or omit it.
- `401`: token missing/invalid/revoked/not user-scoped.
- `403`: Origin mismatch.

## Local acceptance script (Python MCP SDK)

```powershell
python -m pip show mcp
# Example (adapt token/host/IDs):
python scripts/mcp_acceptance.py --url http://127.0.0.1:4105/api/mcp --token ctx_...
```

Record the exact SDK version, command/script, protocol version, and actual results (including approval resolve and denied/rejection cases).

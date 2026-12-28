# Encrypted secret storage and credential consolidation

Status: Accepted
Date: 2026-12-28

## Context

Before this decision, Contexla used multiple independent encrypted credential
stores: a `Credentials` domain with per-resource encrypted maps, inline
encrypted columns on `connections`, `webhook_endpoints`, and
`notification_recipients`, and literal bearer/basic auth references in browsing
profiles. Each store had a separate rotation model and conflicting authorization
logic. No single authority existed for which credentials existed, who could
read them, or how to rotate them without breaking pending jobs.

Five concrete problems drove this change:

1. **Rotation broke sharing.** Rotating a credential by creating a new UUID
   left any consumer holding the old UUID silently broken.

2. **Resolution was too broad.** DispatchWorker recursively replaced every
   `$secret:` string in Tool input, with no consumer-scoped guard.

3. **Encrypted columns coupled state to schema.** Every fetched Connection
   loaded its encrypted credentials map regardless of whether the caller needed
   them. Columns could not be dropped without migrating all data first.

4. **OAuth and concurrent rotation had no CAS primitive.** Two nodes refreshing
   tokens simultaneously could overwrite each other's result with a stale token.

5. **No fail-closed contract.** An invalid or missing credential silently
   returned an empty map; there was no distinction between "anonymous OK" and
   "invalid credential assigned".

## Decision

Introduce a single installation-level **Secrets domain** with two entities:

- **`secrets`** — a named, versioned, encrypted JSON object. The name is
  non-sensitive metadata; the entire JSON payload (all keys and values) is
  encrypted with AES-256-GCM. No type, schema ID, or provider field.
- **`secret_usages`** — an association linking `(resource_kind, resource_id,
  slot)` to one Secret. Each distinct usage point in the domain model owns one
  row; multiple usages can reference the same Secret.

Resolution is resource-scoped: `resolve_for_use/3` takes a resource kind, ID,
and slot name. No opaque UUID is accepted from application or agent code.

Fail-closed contract:
- `:not_found` — no usage for the slot, treat as anonymous (unless the domain
  forbids anonymous).
- `:disabled` or `:expired` — hard error; never fall back to anonymous or
  environment credentials.

Rotation uses compare-and-swap (CAS): `system_replace_for_use/5` requires the
expected version; `system_replace_for_use/6` additionally requires the expected
secret_id. Both primitives guard against concurrent rotation racing with
slot reassignment.

No new OTP application, Supervisor, GenServer, worker, Oban queue, cache, or
network hop. Plain Ecto functions within existing execution paths. The existing
root encryption key (AES-256-GCM, managed by `EncryptionKey`) is reused; it is
never auto-replaced for a database that already contains ciphertext.

Consumers affected:
- **Connections** — `credentials`, `oauth_client`, `oauth_tokens` slots.
- **Browsing** — `authentication` slot per identity profile.
- **Notifications** — `signing_secret` slot per webhook recipient.
- **Webhooks** — `url` and `signing_secret` slots per outbound endpoint.
- **Intelligence** — optional `anthropic_api_key` slot for provider credential.

Secret values exist in memory only as necessary at trusted management,
validation, and execution boundaries. The platform does not expose a
"read secret" operation to Applications, Tools, Agents, or MCP clients.
No secret value appears in LLM prompts, chat turns, approval input, or
returned Tool results.

## Consequences

**Positive:**
- One rotation point per integration credential regardless of how many domains
  use it. Rotating a Secret atomically updates all consumers on their next
  execution.
- Clear fail-closed semantics. An assigned but invalid credential stops
  execution; it does not silently degrade to anonymous.
- Encrypted columns can be dropped from domain tables after verified backfill
  (Phase 6), reducing memory footprint on Connection fetch and simplifying
  schema.
- OAuth concurrent refresh is safe: the CAS primitive closes the TOCTOU gap
  between reading token identity and writing a refreshed token.
- MCP and agent surfaces cannot resolve or reveal secret payloads.

**Constraints and known gaps (Phase 6):**
- **Instance–Connection scope**: which Application Instances may use a
  Connection at runtime is not yet enforced. `Services.connection_read/write`
  verifies that the actor belongs to the given instance but does not verify
  that the instance is authorized to use the connection. A Phase 6
  `instance_connection_assignments` table or config-based scope is required.
- **Conditional credential validation**: the platform now filters
  `show_when`-conditional fields correctly when validating inline credentials,
  but existing Secret selection (`:assign_existing` path) trusts the admin to
  assign a compatible Secret.
- **MCP error confidentiality**: Tool invocation errors are now sanitized to
  `error_code` before forwarding to MCP clients, but complete suppression of
  all internal error metadata should be verified end-to-end during Phase 6.
- **Cleanup migrations**: four guarded cleanup migrations
  (`20261229000001`–`20261229000004`) drop legacy columns and the
  `platform_credentials` table. Each pre-flight check aborts the migration if
  unprotected data remains. Run after Phase 6 backfill verification.

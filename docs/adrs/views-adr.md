# ADR: Application-Defined Views as a Platform Presentation Primitive

**Status:** Accepted  
**Date:** 2026-12-28  
**Commit range:** `fbc24ef` (Phase 1) → `de1d3b9` (Phase 3) → Phase 4 final

---

## Context

Contexla Applications already own business data, operations and operational Surfaces. Enterprise customers need to present application data to external audiences (customers, management, marketing) without exposing operational UI. Building a separate frontend per engagement is expensive and duplicates infrastructure. Reuse of existing Application Instances was required while keeping audience-facing and operational-facing concerns strictly separated.

## Decision

The platform owns the View record lifecycle (create, publish, audience routing, delete) with row-level locking and transactional audit writes. The Application SDK owns the presentation contract: five callbacks (`settings_data/2`, `validate_config/3`, `settings/1`, `load_data/3`, `render/1`) declared in `ViewDefinition` structs registered through the existing BundleRegistry. Applications declare Views in `application.json` as an optional additive field. The platform enforces:

- Publication requires admin action and server-side validation against the locked row
- Public access requires `allow_public: true` in the manifest; this is a hard gate, not advisory
- `validate_config/3` runs inside the row lock on every mutation (create, update, publish)
- Audit writes participate in the same transaction as mutations; audit failure rolls back the mutation
- `load_data/3` returns explicit audience-safe projections; no Ecto structs, raw evidence or connection details reach the renderer

## Consequences

- Applications control rendering and data loading within the locked lifecycle without touching platform internals
- Public Views require explicit opt-in at the manifest level (`allowPublic: true`) and at the access_mode level — two independent gates
- Audit atomicity is enforced at the store layer; partial writes (mutation without audit) cannot occur
- View config is validated against the locked current row on every write, closing concurrent-update races
- Published View settings are immutable; the unpublish → edit → republish cycle prevents silent changes to live public projections
- The first vertical (Website Health) demonstrates Status Page (public-capable) and Health Dashboard (authenticated-only) with shared Reports domain functions

## Rejected alternatives

**Generic page renderer:** A platform-side template renderer would have required a query DSL, embedded logic and runtime module injection — introducing security surface area and coupling all presentation to platform release cycles; application-owned components reuse the existing SDK/HEEx toolchain instead.

**Hardcoded view types in the platform:** Encoding view types (status page, dashboard) in the platform would have made every new presentation type a platform release, prevented independent application evolution and replicated domain knowledge in the wrong layer.

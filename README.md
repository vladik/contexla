# Contexla

Contexla is an on-premise-first digital-content integration and automation
platform.

It provides a shared runtime for independently useful Applications that help
organizations understand, validate, move, monitor, govern, and preserve digital
content. Applications reuse platform Connectors and Adapters
without being forced into one generic workflow or data model.

Contexla is not a CMS and does not compete with CMS products. It works across
CMSs, websites, APIs, document stores, search indexes, asset systems, and other
content infrastructure.

## Product thesis

Organizations increasingly need to answer questions such as:

- What content and infrastructure do we have?
- What changed?
- Is it complete, correct, accessible, and consistent?
- Is it safe to publish or move forward?
- What should happen next?

Contexla answers those questions through a portfolio of focused Applications.
The portfolio can grow one commercially useful solution at a time while sharing
a reliable BEAM/OTP and Oban foundation.

AI agents have two roles:

1. **Operate the platform** by translating intent into configuration and Runs,
   inspecting evidence, explaining results, and recommending actions.
2. **Extend the platform** by building Application-owned Workers and Tools
   that implement bounded operations within their domain.

AI is optional and is never the source of truth. Deterministic rules,
Connectors, evidence, validation, and auditable execution remain authoritative.
Every core workflow must be usable manually through UI or API when an
installation has no AI access.

## Business direction

Contexla is a portfolio-led product asset for a small CMS-focused agency.
Focused, independently useful Applications provide working demonstrations for
marketing and sales, reusable foundations for client delivery, and a path from
consulting projects to integration, support, managed operation, and future
licensing. An Application may be built as a bounded market hypothesis before a
contract exists; it must still have a clear standalone job, demonstrable value,
and an explicit stop condition.

The initial business model is solution-led, platform-backed, and
service-assisted. Marketing leads with a recognizable customer problem and
outcome. Contexla is the reusable delivery foundation, not initially a generic
Application marketplace. Early deployments are curated for the agreed solution
without creating customer-specific code forks.

The current first serious portfolio hypothesis is
**Content Integrity Monitor**: detect when important facts are missing, stale,
or inconsistent across authoritative sources and delivered representations.

See [business intent and current priorities](docs/product/business-intent-and-priorities.md).

## Architecture vocabulary

- **Application** — an independently useful business use case with its own
  domain, tables, jobs, UI, APIs, and reports.
- **Application Instance** — a configured use of an installed Application, such
  as a Content Integrity Monitor watching one website. One installation may have
  many instances of the same Application.
- **Application Operation** - an Application-owned command exposed to the UI,
  API, agents, or approved triggers. Invoking an Operation may create a Run.
- **Connector** — an optional component installed in or near an external system
  when native access, events, or privileged data collection are needed.
- **Client** — low-level communication with an external API, database, file
  source, or Connector.
- **Adapter** — the Contexla-side implementation of an Application-facing
  contract. It coordinates Clients and translates external data into stable
  structures the Application understands.
- **Run** — one auditable execution of an Application or operation.
- **Artifact/Evidence** — durable output that supports a result, finding, or
  decision.

See [docs/development/getting-started.md](docs/development/getting-started.md) to run the platform.

## Status

Contexla is at the commercial-validation and first architecture-proof stage.

The platform compiles and boots with zero concrete packages. Applications,
Tools, Connectors, and Integrations are independently compiled OTP applications
registered through the bundle registry at startup. Each Application owns its
PostgreSQL schema, migrations, Workers, UI surfaces, and Oban queues. Package builds validate manifest identity against compiled definitions;
Application migrations run through an explicit task; Instances refuse to execute
against a different installed Application version.

Application Operations pass through a declared platform boundary that enforces
structured input, command/read transport, authenticated approval, and Invocation
history before calling Application code.

The `contexla_ui_kit` and `contexla_ui_layout` packages give Applications
route-free components and semantic styling without coupling them to platform web
code. Instance surfaces share a standard Application frame with documented
composition patterns.

The Agent workspace stores user-owned conversations and routes declared
operations through the same authorization and approval boundary used by MCP.
Provider access is optional. Users can review pending approvals without an AI
provider. External MCP clients authenticate with a personal token.

Administrators have a read-only Operations Console showing readiness, registered
package state, recent Invocations, Oban job metadata, and lifecycle audit
events. Payloads, secrets, and exception text are excluded. Administrators can
export a checksummed support bundle; an isolated failure drill verifies that
private markers cannot enter any bundle entry.

**Content Integrity Monitor** is the active portfolio proof: Application-owned
Monitors, Sources, Facts, Runs, Observations, Issues, and Evidence; exact
JSON/HTML extraction processors; synthetic content chain for local demonstration.
This remains a market hypothesis until prospects validate and fund a pilot.


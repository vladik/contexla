# Application portfolio

Applications are durable product modules that support commercial Solutions, not
menu labels for individual operations. Each should answer a recognizable
question and may own its own domain, tables, workers, UI, APIs, policies,
schedules, reports, and Connectors.

Application is primarily an architectural and product-boundary term. Initial
buyers are offered a focused outcome through a curated solution distribution,
not asked to assemble Applications from a marketplace. See the
[solution-led commercial model](solution-led-commercial-model.md).

## Current status and candidate portfolio

### Content Integrity Monitor — current portfolio hypothesis

Are important facts missing, stale, or inconsistent across authoritative
sources, CMS delivery, websites, APIs, search, and other representations?

The first proof is deliberately limited to configured facts across JSON/CSV,
HTTP JSON, and HTML. It detects and preserves evidence; it does not remediate or
synchronize content.

### Digital Estate Assessment — architecture proof, product investment paused

What exists in this content estate, how is it connected, and what creates cost,
risk, or migration complexity?

The implemented slice proved platform mechanics but has not demonstrated enough
standalone customer value to remain the commercial priority.

### Migration Readiness and Verification

What can be migrated, what needs human decisions, and did the target receive the
content correctly?

Requires the write path in the connection layer (Gateway.write) to verify that
content arrived at the destination correctly, not only that it was read from the
source.

### Accessibility Monitor and Gate

Did accessibility regress, and does content satisfy required rules before it is
published?

Covers WCAG compliance monitoring at scale across CMS-delivered pages,
documents, and media. European Accessibility Act enforcement began June 2025;
demand is regulatory and recurring. Tools (PDF text extraction, headless browser
rendering, image analysis) do the heavy processing; the Application owns the
compliance policy, finding lifecycle, and evidence chain.

### Content Transport

How can content be delivered reliably from a source to a controlled destination
with retries, manifests, receipts, and per-item evidence?

Requires the write path in the connection layer. Covers both one-time migration
(source CMS to target CMS) and continuous sync (keep a secondary CMS, search
index, or staging environment current). Evidence of what was transported, in
which state, and whether the destination confirmed receipt is the differentiating
value over raw ETL scripts.

### Content Syndication

How can content from one authoritative source reach multiple downstream
systems automatically and verifiably?

Distinct from Content Transport in that the topology is one-to-many: a DAM
pushes approved assets to multiple CMS instances, a PIM distributes product
descriptions to an e-commerce platform and a web CMS, or a central content
repository feeds regional delivery sites. Each destination has its own schema,
rate limits, and confirmation requirements. Requires the write path and
multi-destination job orchestration in Oban.

Target scenarios: Cloudinary or Bynder → Sitecore and Contentful simultaneously;
Akeneo or Pimcore → Shopify, Contentful, and a print DAM; central brand
repository → country-level CMS instances.

### Translation Workflow

How can content move from authoring through translation and back to delivery
without losing track of what was sent, what returned, and what was published?

Connects a CMS (source), a translation management system (Smartling, Phrase,
Lokalise, or similar), and a destination CMS or the same CMS in a second
language. The Application owns the job scope, per-item translation status,
round-trip evidence, and publishing confirmation. Translation vendors have
native CMS plugins only for the most common platforms; this approach is
source-system agnostic.

Requires the write path and stateful job tracking across the round-trip latency
of professional translation (hours to days per batch).

### Industrial Content Bridge

How can process data from industrial systems reach web or cloud content
platforms without expensive middleware or manual export?

Connects OPC-UA servers, SCADA systems, or industrial historians to CMS,
analytics platforms, or cloud data stores using the stateful session model in
the connection layer. Reads process values on a configured schedule, applies
normalization, and writes structured content to the target system.

This use case is architecturally supported today (stateful session model handles
OPC-UA connections natively). It is a niche with few direct competitors and
meaningful value in manufacturing, utilities, and building automation where
operational data needs to surface on web or mobile dashboards without
cloud-native industrial platforms.

### Web History

What did a public page look like before, and what meaningfully changed?

Covers scheduled archiving of public web pages, detection of meaningful
structural or content changes over time, and evidence-backed history for
compliance, brand governance, or migration reference. The headless browser Tool
does the rendering; the Application owns the archive scope, change detection
policy, and retrieval interface.

Distinct from generic web archiving services in that it is scoped to a
configured set of URLs relevant to a customer's content estate and produces
structured change evidence rather than raw snapshots.

## Platform capabilities that unlock multiple applications

The following are infrastructure investments that are prerequisites for several
candidate applications above, not applications themselves:

**Write path in Gateway** — required by Content Transport, Migration Readiness,
Content Syndication, Translation Workflow, and Industrial Content Bridge. Adds
`Gateway.write/2` with the same Guard protection (separate rate and concurrency
limits for writes, which are typically more restricted than reads by external
APIs).

**Webhook ingestion** — adds event-driven triggering alongside scheduled polling.
Platform exposes `POST /webhooks/:connection_id/:token`; verifies the sender
signature using credentials stored on the Connection record; creates an Oban job
for subscribed Applications. Required for real-time sync use cases. Architecture:
a platform Plug endpoint and a webhook subscription table, not a separate
Application.

**Dedicated connectors** — shared platform packages with system-specific
knowledge baked in (authentication flows, pagination, schema mapping). Each is
reusable across all Applications. Priority candidates: Sitecore, Contentful,
WordPress, Drupal, Cloudinary, Akeneo, Shopify. Build when a customer engagement
justifies the investment, not speculatively.

## Portfolio discipline

An Application should be added only when its standalone job, demonstration,
bounded proof, and commercial relevance are explicit and implementation is
beginning. Evidence may be a paid need or a bounded market hypothesis grounded
in observed problems and agency expertise. Do not create empty OTP Applications
for the entire roadmap.

See [business intent and current priorities](business-intent-and-priorities.md)
for the selection test and current sequence.

Applications can share:

- platform authentication, navigation, scheduling, artifact storage, secrets,
  and observability;
- Clients and Connectors for external systems;
- stable Adapters where an Application-facing contract is genuinely shared;
- versioned Tools for bounded extraction, normalization, comparison,
  validation, transformation, and reporting operations.

They should not share generic domain tables merely to appear configurable.

# Content Feeder

## Product hypothesis

Content Feeder transfers entries from external sources to destination systems
on a schedule. It is a standalone Contexla Application for Automated Content
Distribution.

Its value is a reliable, deduplicating transfer pipeline with per-source
observability and optional editorial control:

> Which sources are active, how many entries arrived, did they reach the
> destination, and did anything fail?

The first likely operators are content operations teams that need RSS feeds,
news wires, job boards, or JSON APIs to flow into a CMS automatically without
manual copy-paste or bespoke scripts.

## Real production scenarios

- A university pulls program listings from an external job board JSON API into
  Sitecore on an hourly schedule.
- A news site aggregates RSS and Atom feeds from wire services into WordPress,
  deduplicating by entry identity key so reruns are safe.
- A manufacturer receives supplier product data via webhook and delivers it to
  a DAM after editorial review.

## Domain model

The Application owns these tables in the `content_feeder` PostgreSQL schema:

```text
content_feeder.sources
content_feeder.entries
content_feeder.runs
```

### Source

A configured endpoint that Content Feeder reads on a schedule or receives data
from via webhook.

Key attributes:

- `name` — human-readable label
- `url` — endpoint URL passed to the connection as the path; not used for webhook sources
- `source_type` — wire format: `rss`, `atom`, `json`, or `webhook`
- `source_connection_id` — optional platform Connection for authenticated or
  circuit-broken fetches; nil for public no-auth sources
- `destination_connection_id` — optional platform Connection for delivery;
  nil means ingest-only (entries accumulate at `:pending`)
- `destination_path` — path on the destination connection (default `/entries`)
- `notification_group_id` — optional platform notification group for failure alerts
- `cron_expression` — Oban-compatible cron string; nil means manual or webhook only
- `require_approval` — when true, entries land at `:pending_review` and must be
  approved before delivery
- `status` — `active` or `paused`
- `entry_count` — running total of entries seen from this source
- `last_fetched_at` — timestamp of the most recent successful fetch or receive

### Entry

One piece of content transferred from a Source toward a destination. Entries
are the unit of deduplication, delivery tracking, and editorial review.

An Entry is identified by an `identity_key` (the source's native ID, guid, or
a SHA-256 hash of the raw element when no stable ID exists). The unique
constraint on `(source_id, identity_key)` makes repeated fetches idempotent.

Key attributes:

- `identity_key` — deduplication key
- `title`, `url`, `author`, `summary` — normalized fields extracted from the wire format
- `published_at` — publication timestamp from the source, if available
- `raw` — full original payload preserved for downstream processing
- `run_id` — the Run that produced this entry (nullable for pre-linkage entries)
- `status` — lifecycle status (see below)
- `fetched_at` — when the entry was ingested
- `delivered_at` — when the entry was written to the destination

#### Entry status lifecycle

```text
pending_review  ← inserted when source.require_approval is true
      │ approve
      ▼
   pending       ← default; inserted when no approval required
      │ DeliveryWorker
      ▼
  delivered      ← gateway_write succeeded
  skipped        ← rejected by reviewer, or delivery not applicable
  failed         ← gateway_write exhausted all retries
```

#### Term rationale

**Entry** is the normative term for one piece of content that enters the system
through a Source. Do not use "item", "record", "article", or "post" as synonyms.

Rationale:
- The Atom syndication spec (`RFC 4287`) uses `<entry>` as its element name.
- Headless CMS platforms (Contentful, Strapi) use "Entry" for a piece of managed content.
- "Item" is avoided: format-specific (the RSS `<item>` element) and collides
  with `Inventory Item` from the Digital Estate Assessment domain.

### Run

One fetch execution for a Source. A Run covers the fetch phase only —
deduplication, insertion, and fan-out to delivery workers. Per-entry delivery
status is tracked on the Entry itself.

Key attributes:

- `status` — `running`, `succeeded`, or `failed`
- `entries_fetched` — total entries returned by the source in this run
- `entries_new` — entries inserted (not already present by identity key)
- `entries_skipped` — entries that already existed and were not re-inserted
- `error` — bounded error map when status is `failed`
- `started_at`, `completed_at`

## Transfer pipeline

Content Feeder follows a two-phase pipeline per entry, analogous to
CourierCMS's PlanRunWorker + RunItemWorker pattern:

```
FetchWorker / WebhookWorker   (fetch phase — one per Source per run)
  → Fetcher.fetch or parse_body
  → dedup against existing identity keys
  → insert_entries (linked to run_id)
  → enqueue DeliveryWorker per new entry
  → complete Run with fetch-phase counts

DeliveryWorker                (delivery phase — one per Entry)
  → gateway_write to destination_connection_id
  → mark entry :delivered | :failed
  → notify on exhaustion (final attempt only)
```

## Scheduling

Each non-webhook Source can declare a cron expression. The platform fires
`feeder.schedule.check` every minute; SchedulerWorker evaluates each active
source's cron expression and enqueues FetchWorker for every due source.

Manual fetch ("Fetch now" in the UI) enqueues FetchWorker directly.

Webhook sources receive data via inbound HTTP requests routed through the
platform HTTP connector's `receive` capability. The platform calls
`feeder.source.receive` which enqueues WebhookWorker.

## Deduplication

Deduplication is insert-time. The Fetcher returns all entries found in the
source response. FetchWorker filters already-known identity keys before
calling `insert_entries`; `insert_entries` applies `on_conflict: :nothing`
as a second safety net. Repeated fetches of the same source are idempotent.

## Connection model

- **Source connection** (`source_connection_id`): optional `http` platform
  Connection. When set, JSON fetches go through `Runtime.gateway_read_all/3`
  (paginated) and RSS/Atom fetches through `Runtime.gateway_read/3`. Both
  paths provide auth headers, circuit breaking, and event logging. When nil,
  the Fetcher makes a direct HTTP call.

- **Destination connection** (`destination_connection_id`): optional platform
  Connection for delivery. DeliveryWorker calls `Runtime.gateway_write/3` with
  the entry payload to `destination_path` (default `/entries`). When nil, the
  entry stays at `:pending` — the Source is ingestion-only until a destination
  is configured.

- **Connection health**: FetchWorker checks `Runtime.connection_health/1`
  before fetching. If the source connection is `:unavailable`, the job fails
  and retries without producing a noisy run record. The notification fires only
  after all retry attempts are exhausted.

## Editorial approval

When `source.require_approval` is true:

1. FetchWorker inserts new entries at `:pending_review` and does not enqueue
   DeliveryWorker.
2. The Sources UI shows a "Pending review" queue for the source.
3. Reviewers approve or reject each entry.
4. Approve: entry moves to `:pending`, DeliveryWorker enqueued.
5. Reject: entry moves to `:skipped`, no delivery.

Approval and rejection are also available as platform operations
(`feeder.entry.approve`, `feeder.entry.reject`).

## Notifications

Notifications use the platform's notification group system. Set
`notification_group_id` on a Source to route alerts to email or webhook
recipients.

Events that trigger a notification (final attempt only, not on each retry):

- Source fetch failed (FetchWorker exhausted)
- Source connection unreachable (FetchWorker health check exhausted)
- Webhook payload processing failed (WebhookWorker exhausted)
- Entry delivery failed (DeliveryWorker exhausted all 5 attempts)

## Observability

The Sources UI shows, per source:

- **Delivery summary** — delivered / pending / in-review / failed counts across
  all entries for the source.
- **Per-run delivery** — for each recent run, the fetch counts
  (`N new · M skipped`) plus delivery outcome (`X delivered · Y failed`) once
  DeliveryWorkers have processed the entries linked to that run.
- **Entry list** — recent entries with individual delivery status badges.
- **Run list** — recent runs with status and counts.

The Overview shows active source count and recent run history with source names.

## Operations

```text
feeder.schedule.check    evaluate cron expressions for all active sources (every minute)
feeder.source.fetch      fetch a source now and fan out to delivery
feeder.source.pause      set source status to paused
feeder.source.resume     set source status to active
feeder.source.preview    fetch a source URL and return entries without storing
feeder.source.receive    process an inbound webhook payload for a webhook source
feeder.entry.approve     approve a pending-review entry and enqueue delivery
feeder.entry.reject      reject a pending-review entry (no delivery)
```

## UI surfaces

- **Overview** — active source count, recent run history with source names
- **Sources** — source list with detail panel: delivery summary, per-run
  delivery counts, pending review queue, recent entries with status badges;
  add/edit/pause/resume/fetch-now actions; source form includes connection
  selection, destination path, notification group, and approval toggle
- **Settings** — instance purpose
- **New** — instance creation

## Not yet implemented

- Pagination for webhook and no-connection JSON sources beyond the first page
- Re-delivery of `:pending` entries when a destination is added after ingestion
- Formats beyond RSS, Atom, and JSON
- Bidirectional sync or update detection (entries are append-only)

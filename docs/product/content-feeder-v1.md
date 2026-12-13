# Content Feeder v1

## Product hypothesis

Content Feeder pulls entries from external sources on a schedule and stores
them for delivery to a destination CMS or API. It is a standalone Contexla
Application for Automated Content Distribution.

Its value is reliable, deduplicating ingestion with run history and per-source
observability:

> Which sources are active, how many entries arrived, and did anything fail?

The first likely buyers and operators are content operations teams that need
RSS feeds, news wires, job boards, or JSON APIs to flow into a CMS
automatically without manual copy-paste or bespoke scripts.

## Real production scenarios

- A university pulls program listings from an external job board JSON API into
  Sitecore on an hourly schedule.
- A news site aggregates RSS and Atom feeds from wire services into WordPress,
  deduplicating by entry identity key so reruns are safe.
- A manufacturer feeds product data from a supplier JSON API into a DAM.

## Domain ownership

The Application owns these concepts and tables in the `content_feeder`
PostgreSQL schema:

```text
content_feeder.sources
content_feeder.entries
content_feeder.runs
```

### Source

A configured external endpoint that Content Feeder reads on a schedule.
A Source declares its URL, wire format, optional connection (for auth and
circuit breaking), optional destination connection, and cron expression.

Key attributes:

- `name` — human-readable label;
- `url` — the endpoint URL (full URL passed to the connection as the path);
- `source_type` — wire format: `rss`, `atom`, or `json`;
- `source_connection_id` — optional platform Connection for authenticated
  or circuit-broken fetches; nil for public no-auth sources;
- `destination_connection_id` — optional platform Connection for delivery;
- `cron_expression` — Oban-compatible cron string; nil means manual only;
- `status` — `active` or `paused`;
- `entry_count` — running total of stored entries;
- `last_fetched_at` — timestamp of the most recent successful fetch.

### Entry

One piece of content ingested from a Source during a Run. An Entry is
identified by an `identity_key` (the source's native ID, guid, or a SHA-256
hash of the raw element when no stable ID exists). The unique constraint on
`(source_id, identity_key)` makes repeated fetches idempotent: re-ingesting
the same entry is a no-op at the database level.

Key attributes:

- `identity_key` — deduplication key derived from the source's native ID;
- `title`, `url`, `author`, `summary` — normalized fields extracted from the
  wire format;
- `published_at` — publication timestamp from the source, if available;
- `raw` — original payload preserved for downstream processing;
- `status` — `pending`, `delivered`, `skipped`, or `failed`;
- `fetched_at` — when this entry arrived;
- `delivered_at` — when this entry was written to the destination.

#### Term rationale

**Entry** is the normative term for one piece of content that enters the
system through a Source. It is used consistently in code, UI, and
documentation. Do not use "item", "record", "article", or "post" as synonyms.

Rationale:
- The Atom syndication spec (`RFC 4287`) uses `<entry>` as its element name
  for a single content object in a feed.
- Headless CMS platforms the Application targets — Contentful, Strapi — use
  "Entry" as their primary term for a piece of managed content.
- "Entry" implies "a thing that entered the system," which describes the
  operation: Content Feeder ingests entries from sources.
- "Item" is avoided because it is format-specific (the RSS `<item>` element)
  and collides with the platform's `Inventory Item` concept from the Digital
  Estate Assessment domain.

### Run

One fetch execution for a Source. A Run records status, timing, entry counts,
and error details. Runs are the observability primitive — from the UI a user
can see how many entries arrived, how many were new vs skipped (already
present), and whether anything failed.

Key attributes:

- `status` — `running`, `succeeded`, or `failed`;
- `entries_fetched` — total entries returned by the source in this run;
- `entries_new` — entries inserted (not already present by identity key);
- `entries_skipped` — entries that already existed and were not re-inserted;
- `error` — bounded error map when status is `failed`;
- `started_at`, `completed_at`.

## Scheduling

Each Source can declare a cron expression. The platform DispatcherWorker fires
`feeder.schedule.check` every minute for each active instance; the
SchedulerWorker evaluates each active source's cron expression against the
current time and enqueues a FetchWorker for every due source.

Manual fetch ("Fetch now" in the UI) enqueues a FetchWorker directly,
bypassing the schedule.

## Deduplication

Deduplication is insert-time, not fetch-time. The Fetcher returns all entries
found in the source response, including duplicates. The FetchWorker checks
existing identity keys and filters; `insert_entries` uses
`on_conflict: :nothing` with `conflict_target: [:source_id, :identity_key]`
as a second safety net. This means the same source URL can be fetched
repeatedly without accumulating duplicate entries.

## Connection model

- **Source connection** (`source_connection_id`): optional `http` platform
  Connection. When set, fetches go through `Runtime.gateway_read/2`, which
  provides auth headers, circuit breaking, and event logging. When nil,
  the Fetcher makes a direct HTTP call — suitable for public no-auth sources.
- **Destination connection** (`destination_connection_id`): optional platform
  Connection for delivery. When set, entries in `pending` status are written
  to the destination via `Runtime.gateway_write/3` after ingestion. Not yet
  implemented in v1.

## Operations

```text
feeder.schedule.check    evaluate cron expressions for all active sources (scheduled, every minute)
feeder.source.fetch      fetch a source now and store new entries
feeder.source.pause      set source status to paused
feeder.source.resume     set source status to active
feeder.source.preview    fetch a source URL and return entries without storing
```

## UI surfaces

- **Overview** — entry counts, active source count, recent runs;
- **Sources** — source list with detail panel: entries, format, schedule,
  recent runs, recent entries; add/pause/resume/fetch-now actions;
- **Settings** — instance purpose and configuration;
- **New** — instance creation.

## v1 exclusions

- delivery to destination connections (entries stay at `pending`);
- approval/editorial gating before delivery;
- notifications and alerting (notification_group_id wired but nil);
- webhook-triggered ingestion;
- formats beyond RSS, Atom, and JSON;
- pagination for JSON sources.

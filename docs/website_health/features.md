# Website Health — Features

## Monitors

A Monitor is the top-level unit of configuration. It owns:

- **base_url** — HTTPS or HTTP root; validated on creation (hostname required)
- **connection_id** — optional platform Connection for authenticated access
- **browser_profile_ids** — explicit profile list; falls back to `execution_config["mode"] == "browser"` with the default profile; empty means HTTP-only
- **execution_config** — `{"mode": "browser" | "http_only"}`
- **health_policy** — failure/recovery thresholds, stale_after_seconds
- **notification_policy** — `{"group_id": "..."}` for issue open/recover alerts
- **location_policy** — multi-region execution (`{"mode": "specific", "locations": [...]}`)
- **operational_state** — `:active` | `:paused`; paused monitors skip RunWorker fan-out

## Pages

A Page is a single URL within a Monitor. Pages have:

- **path** — relative path (e.g. `/blog/post-1`); combined with `base_url` for execution
- **url** — optional override for the full URL (useful for parameterized pages)
- **checks** — per-page assertion list; global_checks from the monitor are merged at run time
- **location_id** — page-level location override; takes precedence over monitor location_policy

Pages can be added manually or discovered from `/sitemap.xml` (up to 500 pages, 512 KB body limit, same-origin URLs only).

## Execution lifecycle

1. **RunWorker** — triggered by Oban schedule or manual operation
   - Checks overlap guard (skips if a run is already `:running` for the monitor)
   - Checks paused state (skips silently)
   - Creates a **Run** tracking all expected jobs
   - Fans out **SnapshotWorker** (browser) × (pages × profiles × locations) + **EndpointCheckWorker** (HTTP/TLS/DNS) per page/hostname
   - HTTP-only monitors skip SnapshotWorker entirely

2. **SnapshotWorker** — runs the browser tool, captures screenshots and assertion results, writes a **CheckResult**

3. **EndpointCheckWorker** — runs the probe tool for `http_check`, `inspect_certificate`, `resolve_dns`; writes a **CheckResult**
   - DNS and certificate results are informational; they do not enter the health state machine

4. **HealthProcessorWorker** — processes each CheckResult through the health state machine
   - Guards: skips if monitor or page no longer exists (stale job after deletion)
   - Upserts a **HealthSlot** per execution dimension (page × operation × profile × location × …)
   - Applies failure/recovery thresholds before transitioning slot state
   - Recomputes page and monitor aggregate health state
   - Opens/updates/recovers **HealthIssues**; sends notifications on open and recovery
   - Runs staleness detection: marks slots past `stale_after` as `:unknown`

## Health state machine

Each **HealthSlot** tracks one execution dimension. States: `:healthy`, `:degraded`, `:failed`, `:unknown`.

- **failure_threshold** (default 1) — consecutive failures required before transitioning to failed/degraded
- **recovery_threshold** (default 1) — consecutive successes required to transition back to healthy
- **stale_after_seconds** — derived from the monitor's cron schedule (`ceil(interval * 1.5)`) when not set explicitly; nil for manual-only monitors

Aggregate health (page and monitor) is the worst state across all active slots: failed > unknown > degraded > healthy. An empty slot list produces `:unknown`.

## Health issues

**HealthIssues** are opened on first failure and recovered on return to healthy. Issue fingerprint is deterministic (monitor/page/operation/category), so duplicate opens from concurrent jobs are idempotent (`on_conflict: :nothing`).

## Views

Two published Views:

- **status_page** (`allowPublic: true`) — read-only health status for external embedding or status pages
- **health_dashboard** (`allowPublic: false`) — full monitor management UI; requires instance membership

## Pause / Resume

`website_health.pause_monitor_operations` / `website_health.resume_monitor_operations` set `operational_state` on the monitor. A paused monitor silently skips RunWorker fan-out but retains all pages, slots, and history. The schedule continues to fire; it just produces no run.

## Sitemap import

`website_health.import_sitemap` fetches `{base_url}/sitemap.xml`, extracts `<loc>` elements, filters to same-origin paths (absolute cross-origin URLs rejected; relative `/path` entries accepted), deduplicates, and returns up to 500 new paths via a platform broadcast event.

Body size limit: 512 KB. Exceeding it returns a `sitemap_too_large` error.

## Notifications

Notifications fire once per issue open and once per recovery. Metadata contains only `issue_id` and `monitor_id` — no credentials, secrets, storage paths, or raw bytes.

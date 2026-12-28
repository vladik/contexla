# Website Health — Demo Script

This script walks through the core Website Health workflow end to end. Run these steps on a development instance with both tools provisioned.

## Setup

1. Open the application instance and navigate to the Website Health app.
2. Confirm both tools are assigned: `com.contexla.tool.web-browser` and `com.contexla.tool.endpoint-probe`.

---

## Step 1: Create a monitor

Operation: `website_health.create_monitor`

```json
{
  "name": "Demo Site",
  "base_url": "https://example.com",
  "execution_config": {"mode": "browser"},
  "health_policy": {"failure_threshold": 2, "recovery_threshold": 1},
  "notification_policy": {"group_id": "<your-notification-group-id>"}
}
```

**Expected result:** `{"monitor_id": "...", "name": "Demo Site"}`

---

## Step 2: Import pages from sitemap

Operation: `website_health.import_sitemap`

```json
{"monitor_id": "<monitor_id>"}
```

This fans out `SitemapWorker`, which fetches `https://example.com/sitemap.xml` and broadcasts discovered pages. Watch the LiveView UI for the `sitemap_discovered` event — the UI will show proposed pages for confirmation.

**What to show:** The page list populates with discovered paths. Cross-origin entries are absent.

---

## Step 3: Add a page manually (alternative)

Operation: `website_health.add_page`

```json
{
  "monitor_id": "<monitor_id>",
  "name": "Home",
  "path": "/"
}
```

---

## Step 4: Run the monitor

Operation: `website_health.run_monitor`

```json
{"monitor_id": "<monitor_id>"}
```

**What happens:**
- RunWorker creates a Run with `jobs_total` = (pages × profiles) + endpoint specs
- SnapshotWorker fires per page (browser captures screenshot + assertions)
- EndpointCheckWorker fires per page URL (HTTP status, TLS certificate, DNS)
- HealthProcessorWorker processes each result through the state machine

**Expected result:** `{"queued": true}`. Monitor transitions to a health state within ~30 seconds.

---

## Step 5: Check status

Operation: `website_health.get_status`

```json
{}
```

**Expected result:** Array of monitors with pages, verdicts, response times, and `last_checked_at`.

---

## Step 6: Demonstrate staleness

1. Set a 5-minute schedule: `website_health.update_schedule` with `"cron_expression": "*/5 * * * *"`.
2. Wait 7+ minutes without triggering a run.
3. Call `get_status` — pages that have not been checked within `ceil(300 * 1.5) = 450 seconds` will show `health_verdict: "unknown"`.

**What to show:** Staleness is detected passively, without requiring a new run to fail.

---

## Step 7: Pause and resume

Operation: `website_health.pause_monitor_operations`

```json
{"monitor_id": "<monitor_id>"}
```

Trigger the schedule. Confirm no new Run appears in the run list.

Resume with `website_health.resume_monitor_operations` — next scheduled fire creates a Run normally.

---

## Step 8: Demonstrate health issues

1. Configure a check that will fail (e.g. point a page to a path that returns 404).
2. Run the monitor twice (failure_threshold is 2 for this demo).
3. After the second run a HealthIssue is opened and a notification fires.
4. Restore the page — after the next successful run the issue recovers and a recovery notification fires.

---

## Step 9: Views

Open the **Health Dashboard** view (requires instance membership). It shows monitor/page health in real time.

Open the **Status Page** view — this is public (`allowPublic: true`). Share the URL to embed a live status indicator on an external site.

---

## Cleanup

```json
{"monitor_id": "<monitor_id>"}
```

Operation: `website_health.delete_monitor` — removes the monitor, all pages, slots, and schedules.

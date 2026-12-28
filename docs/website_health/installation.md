# Website Health — Installation

## Prerequisites

- Contexla platform (platform/), Elixir 1.16+, PostgreSQL 15+
- Two platform tools registered: `com.contexla.tool.web-browser` and `com.contexla.tool.endpoint-probe`
- An application instance slot available

## 1. Register the application

The application package is `contexla_website_health` (defined in `applications/website_health/mix.exs`).

Add it to the platform dependencies and to `config/applications.exs` (or the platform runtime registry), pointing to `Contexla.Applications.WebsiteHealth.Package`.

## 2. Run migrations

Call `Package.migrate_install/1` with the platform repo:

```elixir
Contexla.Applications.WebsiteHealth.Package.migrate_install(YourApp.Repo)
```

This creates the `contexla_website_health` PostgreSQL schema and runs all Ecto migrations under `priv/repo/migrations/`.

Migrations are forward-only. A failure returns `{:error, :migration_failed}` and blocks execution — do not proceed to production with a failed migration.

## 3. Configure Oban queues

The application uses three Oban queues. Add them to your Oban config:

```elixir
queues: [
  website_health_default: 10,
  website_health_snapshot: 5,
  website_health_processor: 20
]
```

Adjust concurrency to match your tool fleet size.

## 4. Register tools

The application requires both platform tools to be provisioned and assigned to the application instance:

- `com.contexla.tool.web-browser` — browser-based snapshot capture
- `com.contexla.tool.endpoint-probe` — HTTP, TLS certificate, and DNS checks

An assigned but invalid or disabled tool is a hard error at execution time.

## 5. Create a monitor

Use the `website_health.create_monitor` operation:

```json
{
  "name": "My Site",
  "base_url": "https://example.com",
  "execution_config": {"mode": "browser"}
}
```

Required: `name`. Optional: `base_url`, `connection_id`, `browser_profile_ids`, `execution_config`, `health_policy`, `notification_policy`.

## 6. Add pages

Use `website_health.add_page` or `website_health.import_sitemap` to populate pages for a monitor. A monitor with no pages will immediately fail its first run.

## 7. Schedule runs

Use `website_health.update_schedule` to set a cron schedule:

```json
{
  "monitor_id": "...",
  "cron_expression": "*/15 * * * *"
}
```

Supported patterns: `*/N * * * *` (every N minutes), `0 */N * * *` (every N hours), `0 * * * *` (hourly), `0 0 * * *` (daily).

## 8. Verify

Trigger a manual run with `website_health.run_monitor`, then call `website_health.get_status` to confirm pages are receiving health verdicts.

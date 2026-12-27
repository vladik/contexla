defmodule Contexla.Platform.Repo.Migrations.SeedRetentionSettings do
  use Ecto.Migration

  def up do
    now = DateTime.utc_now(:second)

    execute("""
    INSERT INTO platform_settings (key, value, updated_at)
    VALUES
      ('retention_runs_days', '90', '#{DateTime.to_iso8601(now)}'),
      ('retention_deliveries_days', '30', '#{DateTime.to_iso8601(now)}'),
      ('retention_events_days', '30', '#{DateTime.to_iso8601(now)}')
    ON CONFLICT (key) DO NOTHING
    """)
  end

  def down do
    execute(
      "DELETE FROM platform_settings WHERE key IN ('retention_runs_days', 'retention_deliveries_days', 'retention_events_days')"
    )
  end
end

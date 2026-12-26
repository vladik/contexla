defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.MigrateLocationIdToString do
  use Ecto.Migration

  def up do
    # All existing location_id values are NULL (the feature was never activated),
    # so the USING clause is a no-op — the type cast is purely structural.

    alter table(:check_results, prefix: "contexla_website_health") do
      modify :location_id, :string, from: :binary_id
      add :actual_location, :string
    end

    alter table(:pages, prefix: "contexla_website_health") do
      modify :location_id, :string, from: :binary_id
    end

    # health_slots has a NULLS NOT DISTINCT unique index on location_id — must
    # drop and recreate around the type change.
    execute "DROP INDEX IF EXISTS contexla_website_health.health_slots_slot_uniq"

    alter table(:health_slots, prefix: "contexla_website_health") do
      modify :location_id, :string, from: :binary_id
    end

    execute """
    CREATE UNIQUE INDEX health_slots_slot_uniq
    ON contexla_website_health.health_slots (
      monitor_id,
      page_id,
      operation,
      browser_profile_id,
      session_profile_id,
      scenario_id,
      identity_id,
      location_id,
      backend_identity
    ) NULLS NOT DISTINCT
    """
  end

  def down do
    execute "DROP INDEX IF EXISTS contexla_website_health.health_slots_slot_uniq"

    alter table(:health_slots, prefix: "contexla_website_health") do
      modify :location_id, :binary_id, from: :string
    end

    execute """
    CREATE UNIQUE INDEX health_slots_slot_uniq
    ON contexla_website_health.health_slots (
      monitor_id,
      page_id,
      operation,
      browser_profile_id,
      session_profile_id,
      scenario_id,
      identity_id,
      location_id,
      backend_identity
    ) NULLS NOT DISTINCT
    """

    alter table(:pages, prefix: "contexla_website_health") do
      modify :location_id, :binary_id, from: :string
    end

    alter table(:check_results, prefix: "contexla_website_health") do
      remove :actual_location
      modify :location_id, :binary_id, from: :string
    end
  end
end

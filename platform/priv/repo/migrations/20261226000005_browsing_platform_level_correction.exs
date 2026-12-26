defmodule Contexla.Platform.Repo.Migrations.BrowsingPlatformLevelCorrection do
  use Ecto.Migration

  @moduledoc """
  Corrective migration for systems that applied the original 20261226000004 migration
  before it was updated to preserve access restrictions for Routing Profiles and
  Browser Scenarios, and before name deduplication was added.

  Original bug: Routing Profiles and Browser Scenarios defaulted to access_mode =
  'shared' regardless of whether they were previously owned by a specific instance.
  The corrected 20261226000004 preserves those restrictions, but only for fresh runs.

  Data recovery limitation: instance_id was already dropped by 20261226000004, so
  the original owning instance cannot be recovered from affected rows. Any Routing
  Profile or Browser Scenario that was silently promoted to 'shared' by the original
  migration must be manually reviewed and re-restricted if needed.

  This migration handles:
  1. Duplicate name collisions — deduplicate before the unique index can reject rows.
  2. No data recovery for routing/scenario access modes (see limitation above).
  """

  def up do
    # Deduplicate names in case the original migration left duplicates that now
    # block the unique index (or a future re-index attempt).
    # Keeps the oldest record (by inserted_at) under its original name;
    # later duplicates get an 8-char ID suffix appended.
    for table <- ~w(browsing_profiles_browser browsing_profiles_identity
                    browsing_profiles_routing browsing_profiles_session
                    browsing_scenarios_browser) do
      execute """
      UPDATE #{table} t
      SET name = t.name || '_' || substring(t.id::text, 1, 8)
      WHERE t.id NOT IN (
        SELECT DISTINCT ON (name) id
        FROM #{table}
        ORDER BY name, inserted_at ASC
      )
      AND EXISTS (
        SELECT 1 FROM #{table} t2
        WHERE t2.name = t.name AND t2.id != t.id
      )
      """
    end
  end

  def down, do: :ok
end

defmodule Contexla.Platform.Repo.Migrations.BrowsingPlatformLevel do
  use Ecto.Migration

  def up do
    # Drop old per-instance unique indexes (index names reflect pre-rename table names)
    drop_if_exists index(:browsing_profiles_browser, [:instance_id, :name],
                     name: :profile_browsers_instance_id_name_index
                   )

    drop_if_exists index(:browsing_profiles_browser, [:instance_id],
                     name: :profile_browsers_instance_id_index
                   )

    drop_if_exists index(:browsing_profiles_identity, [:instance_id, :name],
                     name: :profile_identities_instance_id_name_index
                   )

    drop_if_exists index(:browsing_profiles_identity, [:instance_id],
                     name: :profile_identities_instance_id_index
                   )

    drop_if_exists index(:browsing_profiles_routing, [:instance_id, :name],
                     name: :profile_routings_instance_id_name_index
                   )

    drop_if_exists index(:browsing_profiles_routing, [:instance_id],
                     name: :profile_routings_instance_id_index
                   )

    drop_if_exists index(:browsing_profiles_session, [:instance_id, :name],
                     name: :profile_sessions_instance_id_name_index
                   )

    drop_if_exists index(:browsing_profiles_session, [:instance_id],
                     name: :profile_sessions_instance_id_index
                   )

    drop_if_exists index(:browsing_scenarios_browser, [:instance_id, :name],
                     name: :scenario_browsers_instance_id_name_index
                   )

    drop_if_exists index(:browsing_scenarios_browser, [:instance_id],
                     name: :scenario_browsers_instance_id_index
                   )

    # Add authorization columns to tables that require access control
    alter table(:browsing_profiles_identity) do
      add :access_mode, :text, null: false, default: "restricted"
      add :authorized_instance_ids, {:array, :binary_id}, null: false, default: []
    end

    alter table(:browsing_profiles_session) do
      add :access_mode, :text, null: false, default: "restricted"
      add :authorized_instance_ids, {:array, :binary_id}, null: false, default: []
    end

    alter table(:browsing_profiles_routing) do
      add :access_mode, :text, null: false, default: "shared"
      add :authorized_instance_ids, {:array, :binary_id}, null: false, default: []
    end

    alter table(:browsing_scenarios_browser) do
      add :access_mode, :text, null: false, default: "shared"
      add :authorized_instance_ids, {:array, :binary_id}, null: false, default: []
    end

    # Preserve existing access: copy instance_id into authorized_instance_ids and set
    # access_mode to restricted for all entity types that had a per-instance owner.
    # This ensures no existing record silently gains broader access than it had before.
    execute """
    UPDATE browsing_profiles_identity
    SET authorized_instance_ids = ARRAY[instance_id::uuid],
        access_mode = 'restricted'
    WHERE instance_id IS NOT NULL
    """

    execute """
    UPDATE browsing_profiles_session
    SET authorized_instance_ids = ARRAY[instance_id::uuid],
        access_mode = 'restricted'
    WHERE instance_id IS NOT NULL
    """

    execute """
    UPDATE browsing_profiles_routing
    SET authorized_instance_ids = ARRAY[instance_id::uuid],
        access_mode = 'restricted'
    WHERE instance_id IS NOT NULL
    """

    execute """
    UPDATE browsing_scenarios_browser
    SET authorized_instance_ids = ARRAY[instance_id::uuid],
        access_mode = 'restricted'
    WHERE instance_id IS NOT NULL
    """

    # Deduplicate names before adding global unique constraints.
    # Two Instances could previously have profiles with the same name.
    # Rename duplicates by appending a short ID suffix, keeping the
    # oldest record (by inserted_at) under its original name.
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
      """
    end

    # Drop instance_id from all browsing tables — these are now platform-level resources
    alter table(:browsing_profiles_browser) do
      remove :instance_id
    end

    alter table(:browsing_profiles_identity) do
      remove :instance_id
    end

    alter table(:browsing_profiles_routing) do
      remove :instance_id
    end

    alter table(:browsing_profiles_session) do
      remove :instance_id
    end

    alter table(:browsing_scenarios_browser) do
      remove :instance_id
    end

    # Platform-level unique name constraints
    create unique_index(:browsing_profiles_browser, [:name])
    create unique_index(:browsing_profiles_identity, [:name])
    create unique_index(:browsing_profiles_routing, [:name])
    create unique_index(:browsing_profiles_session, [:name])
    create unique_index(:browsing_scenarios_browser, [:name])
  end

  def down do
    drop index(:browsing_profiles_browser, [:name])
    drop index(:browsing_profiles_identity, [:name])
    drop index(:browsing_profiles_routing, [:name])
    drop index(:browsing_profiles_session, [:name])
    drop index(:browsing_scenarios_browser, [:name])

    alter table(:browsing_profiles_browser) do
      add :instance_id, :binary_id
    end

    alter table(:browsing_profiles_identity) do
      add :instance_id, :binary_id
      remove :access_mode
      remove :authorized_instance_ids
    end

    alter table(:browsing_profiles_routing) do
      add :instance_id, :binary_id
      remove :access_mode
      remove :authorized_instance_ids
    end

    alter table(:browsing_profiles_session) do
      add :instance_id, :binary_id
      remove :access_mode
      remove :authorized_instance_ids
    end

    alter table(:browsing_scenarios_browser) do
      add :instance_id, :binary_id
      remove :access_mode
      remove :authorized_instance_ids
    end

    create index(:browsing_profiles_browser, [:instance_id])
    create unique_index(:browsing_profiles_browser, [:instance_id, :name])
    create index(:browsing_profiles_identity, [:instance_id])
    create unique_index(:browsing_profiles_identity, [:instance_id, :name])
    create index(:browsing_profiles_routing, [:instance_id])
    create unique_index(:browsing_profiles_routing, [:instance_id, :name])
    create index(:browsing_profiles_session, [:instance_id])
    create unique_index(:browsing_profiles_session, [:instance_id, :name])
    create index(:browsing_scenarios_browser, [:instance_id])
    create unique_index(:browsing_scenarios_browser, [:instance_id, :name])
  end
end

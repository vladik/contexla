defmodule Contexla.Platform.Repo.Migrations.CreateNotificationConfiguration do
  use Ecto.Migration

  def change do
    alter table(:notification_groups) do
      add :membership_revision, :bigint, null: false, default: 1
    end

    create table(:notification_policies, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :key, :text
      add :name, :text, null: false
      add :settings, :map, null: false, default: %{}
      add :revision, :bigint, null: false, default: 1
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:notification_policies, [:key])
    create unique_index(:notification_policies, [:name])

    create constraint(:notification_policies, :notification_policy_key,
             check: "key IS NULL OR key = 'default'"
           )

    execute """
            INSERT INTO notification_policies (id, key, name, inserted_at, updated_at)
            VALUES ('4ae6c99a-398f-490d-b7e8-e07dc15478ea', 'default', 'Default', now(), now())
            ON CONFLICT (key) DO NOTHING
            """,
            "DELETE FROM notification_policies WHERE key = 'default'"

    create table(:notification_resources, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :scope, :text, null: false
      add :owner_key, :text, null: false
      add :source_type, :text, null: false
      add :source_id, :text, null: false
      add :instance_id, references(:application_instances, type: :binary_id, on_delete: :restrict)

      add :target_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :nilify_all)

      add :group_id, references(:notification_groups, type: :binary_id, on_delete: :nilify_all)

      add :policy_id, references(:notification_policies, type: :binary_id, on_delete: :restrict),
        null: false

      add :overrides, :map, null: false, default: %{}
      add :capabilities, :map, null: false, default: %{}
      add :authority, :text, null: false, default: "central"
      add :status, :text, null: false, default: "active"
      add :revision, :bigint, null: false, default: 1
      add :routing_revision, :bigint, null: false, default: 1
      add :routing_changed_at, :utc_datetime_usec, null: false
      add :activated_at, :utc_datetime_usec
      add :migration_note, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(
             :notification_resources,
             [:owner_key, :source_type, :source_id, :instance_id],
             name: :notification_resources_application_identity,
             where: "scope = 'application'"
           )

    create unique_index(:notification_resources, [:owner_key, :source_type, :source_id],
             name: :notification_resources_platform_identity,
             where: "scope = 'platform'"
           )

    create constraint(:notification_resources, :notification_resource_scope,
             check:
               "(scope = 'application' AND instance_id IS NOT NULL AND target_instance_id IS NULL AND owner_key <> 'platform') OR (scope = 'platform' AND instance_id IS NULL AND owner_key = 'platform')"
           )

    create constraint(:notification_resources, :notification_resource_lifecycle,
             check: "status IN ('active', 'inactive') AND authority IN ('central', 'legacy')"
           )

    create index(:notification_resources, [:policy_id])
    create index(:notification_resources, [:group_id])
    create index(:notification_resources, [:target_instance_id])
  end
end

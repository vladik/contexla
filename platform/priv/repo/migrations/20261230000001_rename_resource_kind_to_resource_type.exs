defmodule Contexla.Platform.Repo.Migrations.RenameResourceKindToResourceType do
  use Ecto.Migration

  def up do
    rename table(:secret_usages), :resource_kind, to: :resource_type

    execute "DROP INDEX IF EXISTS secret_usages_resource_kind_resource_id_slot_index"
    execute "DROP INDEX IF EXISTS secret_usages_resource_kind_resource_id_index"

    create unique_index(:secret_usages, [:resource_type, :resource_id, :slot])
    create index(:secret_usages, [:resource_type, :resource_id])
  end

  def down do
    drop index(:secret_usages, [:resource_type, :resource_id, :slot])
    drop index(:secret_usages, [:resource_type, :resource_id])

    rename table(:secret_usages), :resource_type, to: :resource_kind

    create unique_index(:secret_usages, [:resource_kind, :resource_id, :slot])
    create index(:secret_usages, [:resource_kind, :resource_id])
  end
end

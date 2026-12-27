defmodule Contexla.Platform.Repo.Migrations.CreateInstanceMemberships do
  use Ecto.Migration

  def change do
    create table(:instance_memberships, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :delete_all),
          null: false

      add :user_id,
          references(:users, type: :binary_id, on_delete: :delete_all),
          null: false

      add :role, :string, null: false, default: "viewer"
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:instance_memberships, [:application_instance_id, :user_id])
    create index(:instance_memberships, [:user_id])
  end
end

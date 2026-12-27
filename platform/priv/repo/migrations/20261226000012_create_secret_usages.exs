defmodule Contexla.Platform.Repo.Migrations.CreateSecretUsages do
  use Ecto.Migration

  def change do
    create table(:secret_usages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :secret_id, references(:secrets, type: :binary_id, on_delete: :restrict), null: false
      add :resource_kind, :text, null: false
      add :resource_id, :text, null: false
      add :slot, :text, null: false
      add :created_by_user_id, :binary_id

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:secret_usages, [:resource_kind, :resource_id, :slot])
    create index(:secret_usages, [:secret_id])
    create index(:secret_usages, [:resource_kind, :resource_id])
  end
end

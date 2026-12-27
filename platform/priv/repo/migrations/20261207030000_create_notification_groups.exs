defmodule Contexla.Platform.Repo.Migrations.CreateNotificationGroups do
  use Ecto.Migration

  def change do
    create table(:notification_groups, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string, null: false
      add :description, :string

      timestamps(type: :utc_datetime)
    end

    create table(:notification_recipients, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :group_id, references(:notification_groups, type: :binary_id, on_delete: :delete_all),
        null: false

      add :channel, :string, null: false
      add :address, :string, null: false
      add :verified_at, :utc_datetime
      add :verification_token, :string

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:notification_recipients, [:group_id])
  end
end

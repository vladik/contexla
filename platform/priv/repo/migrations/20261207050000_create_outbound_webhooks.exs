defmodule Contexla.Platform.Repo.Migrations.CreateOutboundWebhooks do
  use Ecto.Migration

  def change do
    create table(:outbound_webhook_endpoints, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :name, :string
      add :url, :string, null: false
      add :signing_secret, :text, null: false
      add :signing_prefix, :string, null: false
      add :events, {:array, :string}, null: false, default: []
      add :enabled, :boolean, null: false, default: true

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :delete_all),
          null: false

      timestamps(type: :utc_datetime)
    end

    create index(:outbound_webhook_endpoints, [:application_instance_id, :enabled])

    create table(:outbound_webhook_deliveries, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :event_type, :string, null: false
      add :operation_run_id, :binary_id
      add :status, :string, null: false, default: "pending"
      add :attempt_count, :integer, null: false, default: 0
      add :response_status, :integer
      add :error, :string
      add :attempted_at, :utc_datetime

      add :endpoint_id,
          references(:outbound_webhook_endpoints, type: :binary_id, on_delete: :delete_all),
          null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:outbound_webhook_deliveries, [:endpoint_id, :inserted_at])
  end
end

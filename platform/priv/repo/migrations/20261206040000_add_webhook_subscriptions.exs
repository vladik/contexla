defmodule Contexla.Platform.Repo.Migrations.AddWebhookSubscriptions do
  use Ecto.Migration

  def change do
    # Allow system/webhook-triggered runs where no authenticated user is the actor.
    # The table was renamed (application_operation_invocations → operation_runs) so
    # the FK constraint name carries the original table name; use raw DDL to avoid
    # Ecto's auto-generated constraint name assumption.
    execute(
      "ALTER TABLE operation_runs ALTER COLUMN invoked_by_user_id DROP NOT NULL",
      "ALTER TABLE operation_runs ALTER COLUMN invoked_by_user_id SET NOT NULL"
    )

    create table(:webhook_subscriptions, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :connection_id, references(:connections, type: :binary_id, on_delete: :delete_all),
        null: false

      add :application_instance_id,
          references(:application_instances, type: :binary_id, on_delete: :delete_all),
          null: false

      add :operation_id, :string, null: false
      add :enabled, :boolean, default: true, null: false

      timestamps(type: :utc_datetime)
    end

    create index(:webhook_subscriptions, [:connection_id, :enabled])
    create index(:webhook_subscriptions, [:application_instance_id])
  end
end

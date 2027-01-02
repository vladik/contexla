defmodule Contexla.Platform.Repo.Migrations.AddNotificationManualCycleActor do
  use Ecto.Migration

  def change do
    alter table(:notification_deliveries) do
      add :manual_actor_id, references(:users, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:notification_deliveries, [:claim_expires_at], where: "status = 'processing'")
  end
end

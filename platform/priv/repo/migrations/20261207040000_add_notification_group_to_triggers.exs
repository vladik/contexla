defmodule Contexla.Platform.Repo.Migrations.AddNotificationGroupToTriggers do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      add :notification_group_id,
          references(:notification_groups, type: :binary_id, on_delete: :nilify_all)
    end

    alter table(:webhook_subscriptions) do
      add :notification_group_id,
          references(:notification_groups, type: :binary_id, on_delete: :nilify_all)
    end
  end
end

defmodule Contexla.Platform.Repo.Migrations.AddNotificationGroupToRuns do
  use Ecto.Migration

  def change do
    alter table(:operation_runs) do
      add :notification_group_id, :binary_id, null: true
    end
  end
end

defmodule Contexla.Platform.Repo.Migrations.AddNotificationConditionSeverityAndSecretAssignmentRevision do
  use Ecto.Migration

  def change do
    alter table(:notification_states) do
      add :severity, :text
    end

    alter table(:secret_usages) do
      add :assignment_revision, :binary_id
      add :assigned_at, :utc_datetime_usec
    end
  end
end

defmodule Contexla.Platform.Repo.Migrations.AllowRetiredNotificationResources do
  use Ecto.Migration

  def change do
    execute(
      "ALTER TABLE notification_resources DROP CONSTRAINT notification_resource_lifecycle",
      "ALTER TABLE notification_resources ADD CONSTRAINT notification_resource_lifecycle CHECK (status IN ('active', 'inactive') AND authority IN ('central', 'legacy'))"
    )

    execute(
      "ALTER TABLE notification_resources ADD CONSTRAINT notification_resource_lifecycle CHECK (status IN ('active', 'inactive', 'retired') AND authority IN ('central', 'legacy'))",
      "ALTER TABLE notification_resources DROP CONSTRAINT notification_resource_lifecycle"
    )
  end
end

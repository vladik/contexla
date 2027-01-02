defmodule Contexla.Platform.Repo.Migrations.ExtractSharedDelivery do
  use Ecto.Migration

  def up do
    rename table(:notification_deliveries), to: table(:deliveries)
    rename table(:notification_delivery_attempts), to: table(:delivery_attempts)

    alter table(:deliveries) do
      remove :recipient_id
      add :resource_type, :text, null: false, default: "notification_event"
      add :destination_type, :text, null: false, default: "notification_recipient"
    end

    drop index(:deliveries, [:event_id, :recipient_key, :destination_revision],
           name: :notification_deliveries_event_destination
         )

    drop index(:deliveries, [:episode_id, :recipient_key, :destination_revision],
           name: :notification_deliveries_one_opening
         )

    drop constraint(:deliveries, :notification_delivery_episode)

    execute "ALTER TABLE deliveries DROP CONSTRAINT notification_deliveries_event_id_fkey"

    rename table(:deliveries), :event_id, to: :resource_id
    rename table(:deliveries), :recipient_key, to: :destination_id
    rename table(:deliveries), :episode_id, to: :correlation_id
    rename table(:deliveries), :kind, to: :purpose

    execute """
    ALTER TABLE deliveries
      ALTER COLUMN resource_type DROP DEFAULT,
      ALTER COLUMN destination_type DROP DEFAULT,
      ADD COLUMN notification_event_ref uuid GENERATED ALWAYS AS
        (CASE WHEN resource_type = 'notification_event' THEN resource_id END) STORED
        REFERENCES notification_events(id) ON DELETE CASCADE
    """

    create index(:deliveries, [:notification_event_ref])

    create unique_index(
             :deliveries,
             [
               :resource_type,
               :resource_id,
               :purpose,
               :destination_type,
               :destination_id,
               :destination_revision
             ],
             name: :deliveries_resource_destination
           )

    create unique_index(
             :deliveries,
             [
               :resource_type,
               :correlation_id,
               :purpose,
               :destination_type,
               :destination_id,
               :destination_revision
             ],
             where: "resource_type = 'notification_event' AND purpose = 'opening'",
             name: :notification_deliveries_correlated_opening
           )

    create constraint(:deliveries, :notification_delivery_scope,
             check:
               "resource_type <> 'notification_event' OR " <>
                 "(destination_type = 'notification_recipient' AND " <>
                 "(purpose NOT IN ('opening', 'recovery') OR correlation_id IS NOT NULL))"
           )
  end

  def down do
    raise Ecto.MigrationError,
          "restore the stopped pre-cutover backup to downgrade shared Delivery"
  end
end

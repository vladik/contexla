defmodule Contexla.Platform.Repo.Migrations.CreateNotificationDeliveryRecords do
  use Ecto.Migration

  def change do
    create table(:notification_states, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :resource_id,
          references(:notification_resources, type: :binary_id, on_delete: :restrict), null: false

      add :condition_key, :text, null: false
      add :report_id, :text, null: false
      add :report_order, :bigint, null: false
      add :report_fingerprint, :binary, null: false
      add :observed_at, :utc_datetime_usec, null: false
      add :valid_until, :utc_datetime_usec
      add :episode_id, :binary_id
      add :status, :text, null: false
      add :content, :map, null: false, default: %{}
      add :due_at, :utc_datetime_usec
      add :reminder_count, :integer, null: false, default: 0
      add :suppression_count, :bigint, null: false, default: 0
      add :suppression_reason, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:notification_states, [:resource_id, :condition_key])
    create index(:notification_states, [:due_at], where: "status = 'active'")

    create constraint(:notification_states, :notification_state_status,
             check:
               "status IN ('active', 'cleared', 'invalidated') AND report_order > 0 AND (status <> 'active' OR episode_id IS NOT NULL)"
           )

    create table(:notification_events, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :resource_id,
          references(:notification_resources, type: :binary_id, on_delete: :restrict)

      add :routed_key, :text
      add :occurrence_key, :text, null: false
      add :kind, :text, null: false
      add :source_snapshot, :map, null: false
      add :instance_key, :binary_id
      add :group_key, :binary_id
      add :policy_snapshot, :map
      add :episode_id, :binary_id
      add :condition_key, :text
      add :occurred_at, :utc_datetime_usec, null: false
      add :accepted_at, :utc_datetime_usec, null: false
      add :fingerprint, :binary
      add :content, :map
      add :routing_stamp, :map
      add :status, :text, null: false, default: "pending"
      add :reason, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:notification_events, [:resource_id, :occurrence_key],
             where: "resource_id IS NOT NULL"
           )

    create unique_index(:notification_events, [:routed_key, :occurrence_key],
             where: "resource_id IS NULL"
           )

    create unique_index(:notification_events, [:episode_id, :kind],
             name: :notification_events_episode_transition,
             where: "kind IN ('opening', 'recovery')"
           )

    create constraint(:notification_events, :notification_event_route,
             check:
               "(resource_id IS NOT NULL AND routed_key IS NULL) OR (resource_id IS NULL AND routed_key IS NOT NULL AND kind IN ('legacy', 'test'))"
           )

    create constraint(:notification_events, :notification_event_episode,
             check: "kind NOT IN ('opening', 'recovery') OR episode_id IS NOT NULL"
           )

    create index(:notification_events, [:accepted_at, :id], where: "status = 'pending'")
    create index(:notification_events, [:resource_id, :occurred_at, :id])
    create index(:notification_events, [:instance_key, :occurred_at, :id])
    create index(:notification_events, [:group_key, :occurred_at, :id])

    create table(:notification_deliveries, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :event_id, references(:notification_events, type: :binary_id, on_delete: :delete_all),
        null: false

      add :recipient_id,
          references(:notification_recipients, type: :binary_id, on_delete: :nilify_all)

      add :recipient_key, :binary_id, null: false
      add :destination_revision, :text, null: false
      add :destination_label, :text, null: false
      add :episode_id, :binary_id
      add :kind, :text, null: false
      add :status, :text, null: false, default: "pending"
      add :cycle, :integer, null: false, default: 1
      add :attempt_count, :integer, null: false, default: 0
      add :max_attempts, :integer, null: false
      add :retry_snapshot, :map, null: false
      add :claim_id, :binary_id
      add :claim_expires_at, :utc_datetime_usec
      add :next_attempt_at, :utc_datetime_usec
      add :accepted_at, :utc_datetime_usec
      add :last_reason, :text
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(
             :notification_deliveries,
             [:event_id, :recipient_key, :destination_revision],
             name: :notification_deliveries_event_destination
           )

    create unique_index(
             :notification_deliveries,
             [:episode_id, :recipient_key, :destination_revision],
             name: :notification_deliveries_one_opening,
             where: "kind = 'opening'"
           )

    create constraint(:notification_deliveries, :notification_delivery_budget,
             check:
               "cycle > 0 AND max_attempts BETWEEN 1 AND 10 AND attempt_count BETWEEN 0 AND max_attempts"
           )

    create constraint(:notification_deliveries, :notification_delivery_episode,
             check: "kind NOT IN ('opening', 'recovery') OR episode_id IS NOT NULL"
           )

    create index(:notification_deliveries, [:status, :next_attempt_at])
    create index(:notification_deliveries, [:recipient_id])

    create table(:notification_delivery_attempts, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :delivery_id,
          references(:notification_deliveries, type: :binary_id, on_delete: :delete_all),
          null: false

      add :cycle, :integer, null: false
      add :number, :integer, null: false
      add :origin, :text, null: false
      add :actor_user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :claimed_at, :utc_datetime_usec, null: false
      add :finished_at, :utc_datetime_usec
      add :duration_ms, :integer
      add :outcome, :text
      add :transport_status, :integer
      add :reason, :text
    end

    create unique_index(:notification_delivery_attempts, [:delivery_id, :cycle, :number],
             name: :notification_attempts_cycle_number
           )

    create constraint(:notification_delivery_attempts, :notification_attempt_bounds,
             check: "cycle > 0 AND number BETWEEN 1 AND 10 AND origin IN ('automatic', 'manual')"
           )
  end
end

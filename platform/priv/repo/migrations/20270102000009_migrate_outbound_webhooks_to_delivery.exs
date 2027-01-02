defmodule Contexla.Platform.Repo.Migrations.MigrateOutboundWebhooksToDelivery do
  use Ecto.Migration

  def up do
    alter table(:deliveries) do
      add :message_at, :utc_datetime
      add :legacy_attempt_count, :integer
      add :last_transport_status, :integer
    end

    create unique_index(:deliveries, [:resource_id, :purpose, :destination_id],
             where: "resource_type = 'webhook_event'",
             name: :deliveries_webhook_occurrence
           )

    create index(:deliveries, [:destination_id, :inserted_at, :id],
             where: "resource_type = 'webhook_event'",
             name: :deliveries_webhook_history
           )

    create constraint(:deliveries, :webhook_delivery_scope,
             check:
               "resource_type <> 'webhook_event' OR " <>
                 "(destination_type = 'webhook_endpoint' AND message_at IS NOT NULL)"
           )

    # Run the cutover with all nodes and queue processors stopped. Legacy rows
    # lacked an attempt journal and a destination snapshot. Keep recorded
    # evidence and only resume an attempt where both facts can be established.
    execute """
    WITH job_evidence AS (
      SELECT args->>'delivery_id' AS id, max(attempt) AS job_attempt,
        bool_or(state IN ('available', 'scheduled', 'retryable')) AS has_retry,
        max(scheduled_at) FILTER (WHERE state IN ('available', 'scheduled', 'retryable')) AS next_at
      FROM oban_jobs
      WHERE worker = 'Contexla.Platform.Webhooks.DeliveryWorker'
      GROUP BY args->>'delivery_id'
    ), legacy AS (
      SELECT d.*, j.job_attempt, j.has_retry, j.next_at,
        row_number() OVER (
          PARTITION BY coalesce(d.operation_run_id, d.id), d.event_type, d.endpoint_id
          ORDER BY CASE WHEN d.status = 'delivered' THEN 0 WHEN d.attempt_count > 0 THEN 1 ELSE 2 END,
            d.inserted_at, d.id
        ) AS occurrence_rank,
        e.enabled AND d.event_type = ANY(e.events)
          AND s.version = 1 AND s.disabled_at IS NULL
          AND coalesce(u.assigned_at, u.inserted_at) <= d.inserted_at AS eligible_destination,
        coalesce(s.id::text || ':' || s.version::text || ':' ||
          coalesce(u.assignment_revision::text, ''), 'legacy_unavailable') AS revision
      FROM webhook_deliveries d
      JOIN webhook_endpoints e ON e.id = d.endpoint_id
      LEFT JOIN job_evidence j ON j.id = d.id::text
      LEFT JOIN secret_usages u ON u.resource_type = 'webhook_endpoint'
        AND u.resource_id = d.endpoint_id::text AND u.slot = 'url'
      LEFT JOIN secrets s ON s.id = u.secret_id
    ), classified AS (
      SELECT *,
        CASE
          WHEN status = 'delivered' THEN 'accepted'
          WHEN coalesce(job_attempt, 0) > attempt_count THEN 'uncertain'
          WHEN status = 'failed' AND coalesce(response_status, 0) = 0 THEN 'uncertain'
          WHEN occurrence_rank <> 1 AND status = 'pending' THEN 'suppressed'
          WHEN status = 'pending' AND attempt_count = 0 AND eligible_destination THEN 'pending'
          WHEN status = 'failed' AND attempt_count < 5 AND occurrence_rank = 1
            AND eligible_destination AND has_retry AND
              (response_status IN (408, 429) OR response_status BETWEEN 500 AND 599)
            THEN 'retrying'
          WHEN status = 'pending' THEN 'suppressed'
          ELSE 'failed'
        END AS new_status
      FROM legacy
    )
    INSERT INTO deliveries (
      id, resource_type, resource_id, destination_type, destination_id, destination_revision,
      destination_label, correlation_id, purpose, message_at, status, cycle, attempt_count,
      legacy_attempt_count, last_transport_status, max_attempts, retry_snapshot, next_attempt_at,
      accepted_at, last_reason, inserted_at, updated_at
    )
    SELECT id, 'webhook_event',
      CASE WHEN occurrence_rank = 1 THEN coalesce(operation_run_id, id) ELSE id END,
      'webhook_endpoint', endpoint_id,
      CASE WHEN eligible_destination THEN revision ELSE 'legacy_unverified' END,
      'webhook', operation_run_id, event_type, coalesce(attempted_at, inserted_at),
      new_status, 1, least(5, greatest(attempt_count, coalesce(job_attempt, 0))),
      greatest(attempt_count, coalesce(job_attempt, 0)),
      CASE WHEN coalesce(job_attempt, 0) <= attempt_count OR new_status = 'accepted'
        THEN response_status END,
      5,
      '{"initial_seconds":30,"cap_seconds":900}'::jsonb,
      CASE WHEN new_status = 'retrying' THEN next_at END,
      CASE WHEN new_status = 'accepted' THEN coalesce(attempted_at, inserted_at) END,
      CASE new_status
        WHEN 'uncertain' THEN 'legacy_transport_unknown'
        WHEN 'suppressed' THEN
          CASE WHEN occurrence_rank <> 1 THEN 'legacy_duplicate' ELSE 'legacy_destination_unverified' END
        WHEN 'failed' THEN 'legacy_webhook_failed'
        WHEN 'retrying' THEN 'webhook_temporary_failure'
      END,
      inserted_at, coalesce(attempted_at, inserted_at)
    FROM classified
    """

    execute """
    INSERT INTO delivery_attempts (
      id, delivery_id, cycle, number, origin, claimed_at, finished_at, outcome, transport_status, reason
    )
    SELECT gen_random_uuid(), d.id, 1, least(5, old.attempt_count), 'automatic',
      d.message_at, d.message_at,
      CASE
        WHEN old.status = 'delivered' THEN 'accepted'
        WHEN old.response_status IS NULL THEN 'uncertain'
        WHEN old.response_status IN (408, 429) OR old.response_status BETWEEN 500 AND 599
          THEN 'transient_failure'
        ELSE 'permanent_failure'
      END,
      old.response_status,
      CASE
        WHEN old.status = 'delivered' THEN NULL
        WHEN old.response_status IS NULL THEN 'legacy_transport_unknown'
        WHEN old.response_status IN (408, 429) OR old.response_status BETWEEN 500 AND 599
          THEN 'webhook_temporary_failure'
        ELSE 'legacy_webhook_failed'
      END
    FROM webhook_deliveries old JOIN deliveries d ON old.id = d.id
    WHERE d.resource_type = 'webhook_event' AND old.attempt_count > 0
    """

    execute """
    WITH job_evidence AS (
      SELECT args->>'delivery_id' AS id, max(attempted_at) AS attempted_at
      FROM oban_jobs
      WHERE worker = 'Contexla.Platform.Webhooks.DeliveryWorker'
      GROUP BY args->>'delivery_id'
    )
    INSERT INTO delivery_attempts (
      id, delivery_id, cycle, number, origin, claimed_at, finished_at, outcome, reason
    )
    SELECT gen_random_uuid(), d.id, 1, d.attempt_count, 'automatic',
      coalesce(j.attempted_at, d.message_at), coalesce(j.attempted_at, d.message_at),
      'uncertain', 'legacy_transport_unknown'
    FROM webhook_deliveries old JOIN deliveries d ON old.id = d.id
    LEFT JOIN job_evidence j ON j.id = d.id::text
    WHERE d.resource_type = 'webhook_event' AND d.status = 'uncertain'
      AND d.attempt_count > old.attempt_count
    """

    execute """
    UPDATE oban_jobs
    SET errors = '{}'
    WHERE worker = 'Contexla.Platform.Webhooks.DeliveryWorker' AND cardinality(errors) > 0
    """

    execute """
    UPDATE oban_jobs j
    SET worker = 'Contexla.Platform.Delivery.SendWorker',
        args = j.args || '{"cycle":1}'::jsonb,
        max_attempts = 10
    FROM deliveries d
    WHERE j.worker = 'Contexla.Platform.Webhooks.DeliveryWorker'
      AND j.args->>'delivery_id' = d.id::text
      AND d.resource_type = 'webhook_event'
      AND j.state IN ('available', 'scheduled', 'retryable', 'executing')
    """

    rename table(:webhook_deliveries), to: table(:webhook_deliveries_legacy)
    # Keep original rows for controlled upgrade review. Raw legacy transport
    # errors are neither needed for rollback evidence nor safe diagnostics.
    execute "UPDATE webhook_deliveries_legacy SET error = NULL WHERE error IS NOT NULL"
  end

  def down do
    raise Ecto.MigrationError,
          "restore the stopped pre-cutover backup to downgrade outbound Webhooks"
  end
end

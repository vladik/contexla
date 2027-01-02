defmodule Contexla.Platform.Repo.Migrations.StageLegacyNotificationAssignments do
  use Ecto.Migration

  def up do
    stage("scheduled_operations", "platform.schedule")
    stage("connection_subscriptions", "platform.subscription")
  end

  def down do
    execute """
    DELETE FROM notification_resources
    WHERE authority = 'legacy' AND source_type IN ('platform.schedule', 'platform.subscription')
    """
  end

  defp stage(table, type) do
    execute """
    INSERT INTO notification_resources
      (id, scope, owner_key, source_type, source_id, target_instance_id, group_id, policy_id,
       authority, status, routing_changed_at, migration_note, inserted_at, updated_at)
    SELECT gen_random_uuid(), 'platform', 'platform', '#{type}', source.id::text,
      instance.id, group_record.id, policy.id, 'legacy',
      CASE WHEN NOT source.enabled OR instance.id IS NULL OR instance.status = 'archived'
                OR (source.notification_group_id IS NOT NULL AND group_record.id IS NULL)
           THEN 'inactive' ELSE 'active' END,
      now(),
      CASE WHEN source.notification_group_id IS NOT NULL AND group_record.id IS NULL
           THEN 'missing_group'
           WHEN instance.id IS NULL THEN 'missing_instance' END,
      now(), now()
    FROM #{table} source
    LEFT JOIN application_instances instance ON instance.id = source.application_instance_id
    LEFT JOIN notification_groups group_record ON group_record.id = source.notification_group_id
    JOIN notification_policies policy ON policy.key = 'default'
    ON CONFLICT DO NOTHING
    """
  end
end

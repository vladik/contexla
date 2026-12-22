defmodule Contexla.Platform.Repo.Migrations.RenameTablestoStrategyC do
  use Ecto.Migration

  def change do
    rename table(:users_tokens), to: table(:session_tokens)
    rename table(:instance_memberships), to: table(:application_memberships)
    rename table(:audit_log), to: table(:audit_log_entries)
    rename table(:webhook_subscriptions), to: table(:connection_subscriptions)
    rename table(:agent_sessions), to: table(:intelligence_sessions)
    rename table(:agent_turns), to: table(:intelligence_turns)
    rename table(:agent_approval_requests), to: table(:intelligence_approval_requests)
    rename table(:scheduled_maintenance), to: table(:scheduling_maintenance_windows)
    rename table(:outbound_webhook_deliveries), to: table(:webhook_deliveries)
    rename table(:outbound_webhook_endpoints), to: table(:webhook_endpoints)
  end
end

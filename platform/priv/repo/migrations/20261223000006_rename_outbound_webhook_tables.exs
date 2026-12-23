defmodule Contexla.Platform.Repo.Migrations.RenameOutboundWebhookTables do
  use Ecto.Migration

  def change do
    rename table(:outbound_webhook_endpoints), to: table(:webhook_endpoints)
    rename table(:outbound_webhook_deliveries), to: table(:webhook_deliveries)
  end
end

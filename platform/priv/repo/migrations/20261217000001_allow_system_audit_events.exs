defmodule Contexla.Platform.Repo.Migrations.AllowSystemAuditEvents do
  use Ecto.Migration

  def up do
    execute "ALTER TABLE audit_log ALTER COLUMN actor_user_id DROP NOT NULL"
  end

  def down do
    execute "ALTER TABLE audit_log ALTER COLUMN actor_user_id SET NOT NULL"
  end
end

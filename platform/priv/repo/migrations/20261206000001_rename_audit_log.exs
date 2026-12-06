defmodule Contexla.Platform.Repo.Migrations.RenameAuditLog do
  use Ecto.Migration

  def change do
    rename table(:audit_events), to: table(:audit_log)
    rename table(:audit_log), :subject_type, to: :resource_type
    rename table(:audit_log), :subject_id, to: :resource_id
  end
end

defmodule Contexla.Platform.Repo.Migrations.RenameOperationRuns do
  use Ecto.Migration

  def change do
    rename table(:application_operation_invocations), to: table(:operation_runs)
  end
end

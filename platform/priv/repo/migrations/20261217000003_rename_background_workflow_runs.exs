defmodule Contexla.Platform.Repo.Migrations.RenameBackgroundWorkflowRuns do
  use Ecto.Migration

  def change do
    rename table(:background_workflow_runs), to: table(:workflow_runs)
  end
end

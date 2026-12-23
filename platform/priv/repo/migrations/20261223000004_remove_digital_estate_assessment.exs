defmodule Contexla.Platform.Repo.Migrations.RemoveDigitalEstateAssessment do
  use Ecto.Migration

  def up do
    # Drop the schema first — this removes estate_assessment_runs and its FK
    # back to application_instances, allowing the instance rows to be deleted next.
    execute "DROP SCHEMA IF EXISTS contexla_estate CASCADE"

    execute """
    DELETE FROM application_instances
    WHERE application_id = 'com.contexla.application.digital-estate-assessment'
    """
  end

  def down, do: :ok
end

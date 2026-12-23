defmodule Contexla.Platform.Repo.Migrations.RemoveDigitalEstateAssessment do
  use Ecto.Migration

  def up do
    execute """
    DELETE FROM application_instances
    WHERE application_id = 'com.contexla.application.digital-estate-assessment'
    """

    execute "DROP SCHEMA IF EXISTS contexla_estate CASCADE"
  end

  def down, do: :ok
end

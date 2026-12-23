defmodule Contexla.Platform.Repo.Migrations.RemoveDigitalEstateAssessment do
  use Ecto.Migration

  def up do
    # estate_evidence_items has a FK referencing public.artifacts, which was
    # already dropped in a previous migration. That broken cross-schema dependency
    # prevents DROP SCHEMA CASCADE from resolving cleanly, so drop it explicitly first.
    execute """
    DO $$
    BEGIN
      IF EXISTS (
        SELECT 1 FROM information_schema.schemata
        WHERE schema_name = 'contexla_estate'
      ) THEN
        ALTER TABLE IF EXISTS contexla_estate.estate_evidence_items
          DROP CONSTRAINT IF EXISTS estate_evidence_items_artifact_id_fkey;
      END IF;
    END $$;
    """

    execute """
    DELETE FROM application_instances
    WHERE application_id = 'com.contexla.application.digital-estate-assessment'
    """

    execute "DROP SCHEMA IF EXISTS contexla_estate CASCADE"
  end

  def down, do: :ok
end

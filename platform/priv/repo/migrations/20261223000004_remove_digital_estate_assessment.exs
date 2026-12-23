defmodule Contexla.Platform.Repo.Migrations.RemoveDigitalEstateAssessment do
  use Ecto.Migration

  def up do
    # Drop the app schema first — removes cross-schema FKs pointing back to platform tables.
    execute "DROP SCHEMA IF EXISTS contexla_estate CASCADE"

    # Dynamically delete from every table that has a RESTRICT/NO ACTION FK to
    # application_instances. Tables with ON DELETE CASCADE handle themselves;
    # tables with ON DELETE SET NULL just nullify. Only RESTRICT blocks the delete.
    execute """
    DO $$
    DECLARE
      r   record;
      iid uuid;
    BEGIN
      FOR iid IN
        SELECT id FROM application_instances
        WHERE application_id = 'com.contexla.application.digital-estate-assessment'
      LOOP
        FOR r IN
          SELECT kcu.table_schema, kcu.table_name, kcu.column_name
          FROM information_schema.referential_constraints rc
          JOIN information_schema.key_column_usage kcu
            ON kcu.constraint_name = rc.constraint_name
           AND kcu.table_schema    = rc.constraint_schema
          JOIN information_schema.key_column_usage ccu
            ON ccu.constraint_name = rc.unique_constraint_name
           AND ccu.table_schema    = rc.unique_constraint_schema
          WHERE ccu.table_name  = 'application_instances'
            AND ccu.column_name = 'id'
            AND rc.delete_rule IN ('RESTRICT', 'NO ACTION')
        LOOP
          EXECUTE format(
            'DELETE FROM %I.%I WHERE %I = $1',
            r.table_schema, r.table_name, r.column_name
          ) USING iid;
        END LOOP;
      END LOOP;
    END $$;
    """

    execute """
    DELETE FROM application_instances
    WHERE application_id = 'com.contexla.application.digital-estate-assessment'
    """
  end

  def down, do: :ok
end

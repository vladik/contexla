defmodule Contexla.Platform.Repo.Migrations.MoveEndpointToSettings do
  use Ecto.Migration

  def up do
    execute """
    UPDATE connections
    SET settings = jsonb_set(
      COALESCE(settings, '{}')::jsonb,
      '{endpoint}',
      to_jsonb(endpoint)
    )
    WHERE endpoint IS NOT NULL AND endpoint != ''
    """

    alter table(:connections) do
      remove :endpoint
    end
  end

  def down do
    alter table(:connections) do
      add :endpoint, :string
    end

    execute """
    UPDATE connections
    SET endpoint = settings->>'endpoint'
    WHERE settings ? 'endpoint'
    """
  end
end

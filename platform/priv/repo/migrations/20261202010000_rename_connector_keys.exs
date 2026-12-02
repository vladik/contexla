defmodule Contexla.Platform.Repo.Migrations.RenameConnectorKeys do
  use Ecto.Migration

  def up do
    execute """
    UPDATE connections
    SET connector_key = 'http',
        settings = jsonb_set(settings::jsonb, '{format}', '"json"')
    WHERE connector_key = 'generic_http_json'
    """

    execute """
    UPDATE connections
    SET connector_key = 'http',
        settings = jsonb_set(settings::jsonb, '{format}', '"html"')
    WHERE connector_key = 'generic_http_html'
    """

    execute """
    UPDATE connections
    SET connector_key = 'file'
    WHERE connector_key = 'csv'
    """
  end

  def down do
    execute """
    UPDATE connections
    SET connector_key = 'generic_http_json',
        settings = settings::jsonb - 'format'
    WHERE connector_key = 'http' AND settings->>'format' = 'json'
    """

    execute """
    UPDATE connections
    SET connector_key = 'generic_http_html',
        settings = settings::jsonb - 'format'
    WHERE connector_key = 'http' AND settings->>'format' = 'html'
    """

    execute """
    UPDATE connections
    SET connector_key = 'csv'
    WHERE connector_key = 'file'
    """
  end
end

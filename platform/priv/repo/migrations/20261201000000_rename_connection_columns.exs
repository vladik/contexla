defmodule Contexla.Platform.Repo.Migrations.RenameConnectionColumns do
  use Ecto.Migration

  def change do
    rename table(:connections), :adapter_key, to: :connector_key
    rename table(:connections), :base_url, to: :endpoint

    drop index(:connections, [:adapter_key], name: :connections_adapter_key_index)
    create index(:connections, [:connector_key])
  end
end

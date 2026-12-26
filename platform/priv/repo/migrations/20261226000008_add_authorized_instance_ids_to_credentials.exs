defmodule Contexla.Platform.Repo.Migrations.AddAuthorizedInstanceIdsToCredentials do
  use Ecto.Migration

  def change do
    alter table(:platform_credentials) do
      add :authorized_instance_ids, {:array, :binary_id}, default: []
    end
  end
end

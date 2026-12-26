defmodule Contexla.Platform.Repo.Migrations.AddAccessModeToCredentials do
  use Ecto.Migration

  def change do
    alter table(:platform_credentials) do
      add :access_mode, :string, null: false, default: "restricted"
    end
  end
end

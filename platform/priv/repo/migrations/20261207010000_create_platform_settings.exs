defmodule Contexla.Platform.Repo.Migrations.CreatePlatformSettings do
  use Ecto.Migration

  def change do
    create table(:platform_settings, primary_key: false) do
      add :key, :string, null: false, primary_key: true
      add :value, :string, null: false
      add :updated_at, :utc_datetime, null: false
    end

    execute(
      "INSERT INTO platform_settings (key, value, updated_at) VALUES ('allow_user_instance_creation', 'true', NOW())",
      "DELETE FROM platform_settings WHERE key = 'allow_user_instance_creation'"
    )
  end
end

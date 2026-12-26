defmodule Contexla.Platform.Repo.Migrations.CreatePlatformCredentials do
  use Ecto.Migration

  def change do
    create table(:platform_credentials, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :resource_type, :string, null: false
      add :resource_id, :binary_id
      add :key, :string, null: false
      # Encrypted map — EctoEncryptedMap stores as base64 text via AES-256-GCM
      add :value, :text, null: false
      add :expires_at, :utc_datetime

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:platform_credentials, [:resource_type, :resource_id])
    create index(:platform_credentials, [:expires_at])
  end
end

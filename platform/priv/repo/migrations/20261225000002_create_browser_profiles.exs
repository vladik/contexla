defmodule Contexla.Platform.Repo.Migrations.CreateBrowserProfiles do
  use Ecto.Migration

  def change do
    create table(:profile_browsers, primary_key: false) do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      # nil = workspace-wide preset available to all instances
      add :instance_id, :binary_id
      add :name, :text, null: false
      # "desktop" | "mobile" | "tablet" | nil (fully custom)
      add :preset, :text
      # config: schema_version, viewport_width/height, device_pixel_ratio,
      #         touch, user_agent, locale, timezone, device_emulation
      add :config, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create index(:profile_browsers, [:instance_id])
    create unique_index(:profile_browsers, [:instance_id, :name])
  end
end

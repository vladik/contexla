defmodule Contexla.Platform.Browsing.Profiles.Browser do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # config keys (schema_version 1):
  #   viewport_width, viewport_height, device_pixel_ratio,
  #   touch, user_agent, locale, timezone, device_emulation

  schema "browsing_profiles_browser" do
    field :instance_id, :binary_id
    field :name, :string
    field :preset, :string
    field :config, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:instance_id, :name, :preset, :config])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_inclusion(:preset, ["desktop", "mobile", "tablet"], message: "must be desktop, mobile, tablet, or nil")
    |> unique_constraint([:instance_id, :name])
  end
end

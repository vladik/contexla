defmodule Contexla.Platform.Browsing.Profiles.Identity do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # How the executing agent identifies itself to the target.
  #
  # config keys (schema_version 1):
  #   headers: %{},
  #   auth_cookies: [],
  #   basic_auth: %{username: _, password_ref: _},
  #   bearer_token_ref,
  #   client_cert_ref,
  #   oauth_config: %{},
  #   authorized_origins: []  -- scheme + hostname + port, e.g. "https://api.example.com:443"
  #
  # Credential values are opaque references resolved at execution time — never stored inline.

  schema "browsing_profiles_identity" do
    field :name, :string
    field :mode, Ecto.Enum, values: [:visitor, :trusted], default: :visitor
    field :access_mode, Ecto.Enum, values: [:shared, :restricted], default: :restricted
    field :authorized_instance_ids, {:array, :binary_id}, default: []
    field :config, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(identity, attrs) do
    identity
    |> cast(attrs, [:name, :mode, :access_mode, :authorized_instance_ids, :config])
    |> validate_required([:name, :mode])
    |> validate_length(:name, min: 1, max: 200)
    |> unique_constraint(:name)
  end
end

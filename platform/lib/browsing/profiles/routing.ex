defmodule Contexla.Platform.Browsing.Profiles.Routing do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Data model only. Wired to execution in a future phase (backend discovery).
  #
  # config keys (schema_version 1):
  #   identity:   %{strategy: "response_header", header: "X-Backend-ID"}
  #   inventory:  %{strategy: "discovery" | "fixed" | "provider_api", connection_id: nil}
  #   affinity:   %{strategy: "cookie", cookie_name: "ARRAffinity"}
  #   discovery:  %{max_attempts: 30, stop_after_no_new: 10}

  schema "browsing_profiles_routing" do
    field :name, :string
    field :access_mode, Ecto.Enum, values: [:shared, :restricted], default: :shared
    field :authorized_instance_ids, {:array, :binary_id}, default: []
    field :config, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(profile, attrs) do
    profile
    |> cast(attrs, [:name, :access_mode, :authorized_instance_ids, :config])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 200)
    |> unique_constraint(:name)
  end
end

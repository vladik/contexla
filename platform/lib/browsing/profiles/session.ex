defmodule Contexla.Platform.Browsing.Profiles.Session do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Composes an Identity + a BrowserScenario into a reusable session context.
  # Captures visitor state: login flow, consent cookies, localStorage, session lifecycle.
  #
  # config keys (schema_version 1):
  #   consent_cookies: [],
  #   local_storage: %{},
  #   session_storage: %{},
  #   session_lifetime_seconds: integer,
  #   isolation: "shared" | "per_run"

  schema "browsing_profiles_session" do
    field :name, :string
    field :identity_id, :binary_id
    field :browser_scenario_id, :binary_id
    field :access_mode, Ecto.Enum, values: [:shared, :restricted], default: :restricted
    field :authorized_instance_ids, {:array, :binary_id}, default: []
    field :config, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(session, attrs) do
    session
    |> cast(attrs, [
      :name,
      :identity_id,
      :browser_scenario_id,
      :access_mode,
      :authorized_instance_ids,
      :config
    ])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 200)
    |> unique_constraint(:name)
  end
end

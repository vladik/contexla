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
    field :instance_id, :binary_id, null: false
    field :name, :string
    field :identity_id, :binary_id
    field :browser_scenario_id, :binary_id
    field :config, :map, default: %{}

    timestamps(type: :utc_datetime)
  end

  def changeset(session, attrs) do
    session
    |> cast(attrs, [:instance_id, :name, :identity_id, :browser_scenario_id, :config])
    |> validate_required([:instance_id, :name])
    |> validate_length(:name, min: 1, max: 200)
    |> unique_constraint([:instance_id, :name])
  end
end

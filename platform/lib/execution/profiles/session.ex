defmodule Contexla.Platform.Execution.Profiles.Session do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Visitor state: session establishment, maintenance, and renewal.
  # Distinct from Identity (credentials) — Session composes an Identity
  # for credentials and a BrowserScenario for the login/init flow.
  #
  # config keys (schema_version 1):
  #   consent_cookies: [{name, value, domain, path}]
  #   local_storage: %{key => value}
  #   session_storage: %{key => value}
  #   expiration_seconds: integer    (default: 3600)
  #   isolate_per_run: boolean       (default: false — reuse cached state)
  #   renewal_scenario_id: uuid      (scenario to run when session expires)
  #   verify_selector: text          (CSS selector present after successful login)
  #   verify_url_pattern: text       (URL pattern that confirms login succeeded)
  #
  # Actual session state (cookies, tokens) is encrypted by the platform runtime.
  # This record holds configuration only — no credentials are stored here.

  schema "profile_sessions" do
    field :instance_id, :binary_id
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

defmodule Contexla.Platform.Repo.Migrations.CreateSessionProfiles do
  use Ecto.Migration

  def change do
    # Session Profiles manage visitor state: session establishment, maintenance, renewal.
    # Distinct from Identity (credentials) — a Session references an Identity for auth
    # and an optional Scenario for the login/init flow.
    #
    # config keys (schema_version 1):
    #   consent_cookies: []           — cookie name/value pairs for consent/personalisation
    #   local_storage: %{}            — key/value pairs to inject into localStorage
    #   session_storage: %{}          — key/value pairs to inject into sessionStorage
    #   expiration_seconds: integer   — how long cached session state is considered valid
    #   isolate_per_run: boolean      — start a fresh session on every execution
    #   renewal_scenario_id: uuid     — optional scenario to run when session expires
    #   verify_selector: text         — CSS selector that must be present after login
    #   verify_url_pattern: text      — URL pattern that must match after login
    #
    # Encrypted state storage (cookies, tokens) is managed by the platform runtime,
    # not stored in this table. This table holds configuration only.
    create table(:profile_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :name, :text, null: false
      add :identity_id, :binary_id
      add :browser_scenario_id, :binary_id
      add :config, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create index(:profile_sessions, [:instance_id])
    create unique_index(:profile_sessions, [:instance_id, :name])
  end
end

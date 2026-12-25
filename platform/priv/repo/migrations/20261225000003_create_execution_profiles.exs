defmodule Contexla.Platform.Repo.Migrations.CreateExecutionProfiles do
  use Ecto.Migration

  def change do
    # Execution Identities: how the executing agent authenticates against target websites.
    # Parallel to Identity.User (platform user) — this is the execution-side identity.
    # Distinct from Connections (external system integrations).
    # mode: "visitor" = normal public experience
    #        "trusted" = explicitly authorized auth channel (headers, cookies, certs)
    # config keys: schema_version, headers, auth_cookies, basic_auth,
    #              bearer_token_ref, login_scenario_id, client_cert_ref,
    #              oauth_config, authorized_origins (scheme + hostname + port)
    create table(:execution_identities, primary_key: false) do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :name, :text, null: false
      add :mode, :text, null: false, default: "visitor"
      add :config, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create index(:execution_identities, [:instance_id])
    create unique_index(:execution_identities, [:instance_id, :name])

    # Routing Profiles: data model only in Phase 0.
    # Wired to execution in Phase 3 (backend discovery).
    # config keys: schema_version, identity, inventory, affinity, discovery
    create table(:routing_profiles, primary_key: false) do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :name, :text, null: false
      add :config, :map, null: false, default: %{}

      timestamps(type: :utc_datetime)
    end

    create index(:routing_profiles, [:instance_id])
    create unique_index(:routing_profiles, [:instance_id, :name])
  end
end

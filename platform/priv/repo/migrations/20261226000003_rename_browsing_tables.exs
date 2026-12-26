defmodule Contexla.Platform.Repo.Migrations.RenameBrowsingTables do
  use Ecto.Migration

  def change do
    rename table(:profile_browsers), to: table(:browsing_profiles_browser)
    rename table(:profile_identities), to: table(:browsing_profiles_identity)
    rename table(:profile_routings), to: table(:browsing_profiles_routing)
    rename table(:profile_sessions), to: table(:browsing_profiles_session)
    rename table(:scenario_browsers), to: table(:browsing_scenarios_browser)
  end
end

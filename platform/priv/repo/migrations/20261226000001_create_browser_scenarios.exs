defmodule Contexla.Platform.Repo.Migrations.CreateBrowserScenarios do
  use Ecto.Migration

  def change do
    # Reusable, versioned sequences of browser actions.
    # Referenced by ID from Session Profiles, Pages, and other configurations.
    # steps: array of step maps (type, selector, value, url, etc.)
    # variables: default variable values, overridable at reference site
    # version: incremented on each update for auditability; execution records snapshot
    create table(:scenario_browsers, primary_key: false) do
      add :id, :binary_id, primary_key: true, default: fragment("gen_random_uuid()")
      add :instance_id, :binary_id, null: false
      add :name, :text, null: false
      add :description, :text
      add :steps, {:array, :map}, null: false, default: []
      add :variables, :map, null: false, default: %{}
      add :version, :integer, null: false, default: 1

      timestamps(type: :utc_datetime)
    end

    create index(:scenario_browsers, [:instance_id])
    create unique_index(:scenario_browsers, [:instance_id, :name])
  end
end

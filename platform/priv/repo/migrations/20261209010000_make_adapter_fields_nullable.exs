defmodule Contexla.Platform.Repo.Migrations.MakeAdapterFieldsNullable do
  use Ecto.Migration

  def change do
    alter table(:estate_assessment_runs, prefix: "contexla_estate") do
      modify :adapter_id, :string, null: true
      modify :adapter_version, :string, null: true
    end

    alter table(:estate_snapshots, prefix: "contexla_estate") do
      modify :adapter_id, :string, null: true
      modify :adapter_version, :string, null: true
    end
  end
end

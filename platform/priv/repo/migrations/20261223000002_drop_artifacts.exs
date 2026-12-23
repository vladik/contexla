defmodule Contexla.Platform.Repo.Migrations.DropArtifacts do
  use Ecto.Migration

  def up do
    drop_if_exists index(:artifacts, [:application_instance_id, :kind, :sha256])
    drop_if_exists index(:artifacts, [:application_instance_id])
    drop_if_exists index(:artifacts, [:created_by_user_id])
    drop_if_exists index(:artifacts, [:sha256])
    # CASCADE drops FK constraints in contexla_estate tables that reference artifacts
    execute "DROP TABLE IF EXISTS artifacts CASCADE"
  end

  def down, do: :ok
end

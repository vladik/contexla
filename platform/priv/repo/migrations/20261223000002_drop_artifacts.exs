defmodule Contexla.Platform.Repo.Migrations.DropArtifacts do
  use Ecto.Migration

  def change do
    drop_if_exists index(:artifacts, [:application_instance_id, :kind, :sha256])
    drop_if_exists index(:artifacts, [:application_instance_id])
    drop_if_exists index(:artifacts, [:created_by_user_id])
    drop_if_exists index(:artifacts, [:sha256])
    drop_if_exists table(:artifacts)
  end
end

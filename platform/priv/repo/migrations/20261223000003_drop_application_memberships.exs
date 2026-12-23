defmodule Contexla.Platform.Repo.Migrations.DropApplicationMemberships do
  use Ecto.Migration

  def change do
    drop_if_exists index(:application_memberships, [:application_instance_id, :user_id])
    drop_if_exists index(:application_memberships, [:user_id])
    drop_if_exists table(:application_memberships)
  end
end

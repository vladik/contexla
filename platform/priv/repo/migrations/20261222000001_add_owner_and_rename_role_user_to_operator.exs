defmodule Contexla.Platform.Repo.Migrations.AddOwnerAndRenameRoleUserToOperator do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :is_owner, :boolean, default: false, null: false
    end

    execute(
      "UPDATE users SET role = 'operator' WHERE role = 'user'",
      "UPDATE users SET role = 'user' WHERE role = 'operator'"
    )
  end
end

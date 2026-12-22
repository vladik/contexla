defmodule Contexla.Platform.Repo.Migrations.DropDeadIdentityColumns do
  use Ecto.Migration

  def change do
    alter table(:users) do
      remove :confirmed_at, :utc_datetime
    end

    alter table(:session_tokens) do
      remove :sent_to, :string
    end
  end
end

defmodule Contexla.Platform.Repo.Migrations.AllowNullTurnContent do
  use Ecto.Migration

  def change do
    alter table(:intelligence_turns) do
      modify :content, :text, null: true, from: {:text, null: false}
    end
  end
end

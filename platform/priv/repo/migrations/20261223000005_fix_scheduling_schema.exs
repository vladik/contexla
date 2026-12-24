defmodule Contexla.Platform.Repo.Migrations.FixSchedulingSchema do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      remove :last_run_at, :utc_datetime
    end
  end
end

defmodule Contexla.Platform.Repo.Migrations.AddRetryPolicyToSchedules do
  use Ecto.Migration

  def change do
    alter table(:scheduled_operations) do
      add :max_attempts, :integer, default: 3, null: false
    end
  end
end

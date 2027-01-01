defmodule Contexla.Platform.Repo.Migrations.AddApiTokenIdToApprovalRequests do
  use Ecto.Migration

  def change do
    alter table(:intelligence_approval_requests) do
      add :api_token_id, :binary_id, null: true
    end
  end
end

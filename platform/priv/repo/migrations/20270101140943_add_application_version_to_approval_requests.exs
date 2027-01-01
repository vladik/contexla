defmodule Contexla.Platform.Repo.Migrations.AddApplicationVersionToApprovalRequests do
  use Ecto.Migration

  def change do
    alter table(:intelligence_approval_requests) do
      add :application_version, :string
    end
  end
end

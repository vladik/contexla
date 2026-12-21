defmodule Contexla.Platform.Repo.Migrations.RemoveRecipientVerificationFields do
  use Ecto.Migration

  def change do
    alter table(:notification_recipients) do
      remove :verified_at, :utc_datetime
      remove :verification_token, :string
    end
  end
end

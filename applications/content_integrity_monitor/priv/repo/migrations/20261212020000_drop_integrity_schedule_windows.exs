defmodule Contexla.Applications.ContentIntegrityMonitor.Repo.Migrations.DropIntegrityScheduleWindows do
  use Ecto.Migration

  def change do
    drop table(:integrity_schedule_windows, prefix: "contexla_integrity")
  end
end

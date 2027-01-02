defmodule Contexla.Platform.Notifications.DeliveryWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.Notifications.Intake

  @impl true
  def perform(%Job{id: id} = job) when is_integer(id) do
    case Intake.import_legacy(job) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :legacy_notification_intake_failed}
    end
  end

  def perform(_job), do: {:discard, :invalid_legacy_notification_job}
end

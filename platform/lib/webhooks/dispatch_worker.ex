defmodule Contexla.Platform.Webhooks.DispatchWorker do
  @moduledoc false
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.Operations.Runs
  alias Contexla.Platform.Webhooks
  alias Contexla.Platform.Webhooks.Deliveries

  @impl true
  def perform(%Job{
        inserted_at: queued_at,
        args:
          %{"instance_id" => instance_id, "event_type" => event_type, "run_id" => run_id} = args
      }) do
    with {:ok, run_id} <- Ecto.UUID.cast(run_id),
         %{application_instance_id: ^instance_id, status: status, completed_at: occurred_at}
         when not is_nil(occurred_at) <- Runs.get_by_id(run_id),
         true <- Webhooks.event_type(status) == event_type do
      cutoff = acceptance_time(args["accepted_at"], queued_at || occurred_at)

      case Deliveries.fan_out(instance_id, run_id, event_type, occurred_at, cutoff) do
        {:ok, _} -> :ok
        {:error, _} -> {:error, :webhook_fan_out_failed}
      end
    else
      _ -> :ok
    end
  rescue
    _ in [Ecto.ConstraintError, Postgrex.Error, DBConnection.ConnectionError] ->
      {:error, :webhook_fan_out_failed}
  end

  defp acceptance_time(nil, fallback), do: fallback

  defp acceptance_time(value, fallback) do
    case DateTime.from_iso8601(value) do
      {:ok, at, 0} -> at
      _ -> fallback
    end
  end
end

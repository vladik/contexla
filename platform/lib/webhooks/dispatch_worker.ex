defmodule Contexla.Platform.Webhooks.DispatchWorker do
  @moduledoc """
  Fans out a single webhook event to all matching endpoints on an instance.

  Enqueued by `Webhooks.dispatch_event/3` as a single job, so the operation
  completion path always does exactly one DB insert regardless of how many
  endpoints are configured. The fan-out — one DeliveryWorker job per endpoint
  — happens here inside the worker.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.Webhooks.{Deliveries, DeliveryWorker, Endpoints}

  @impl true
  def perform(%Job{
        args: %{
          "instance_id" => instance_id,
          "event_type" => event_type,
          "run_id" => run_id
        }
      }) do
    Endpoints.list_enabled_for_instance(instance_id)
    |> Enum.filter(&(event_type in (&1.events || [])))
    |> Enum.each(fn endpoint ->
      case Deliveries.insert(%{
             endpoint_id: endpoint.id,
             event_type: event_type,
             operation_run_id: run_id
           }) do
        {:ok, delivery} -> DeliveryWorker.new(%{delivery_id: delivery.id}) |> Queue.enqueue()
        _ -> :ok
      end
    end)
  end
end

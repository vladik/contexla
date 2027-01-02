defmodule Contexla.Platform.Webhooks.DeliveryWorker do
  @moduledoc false
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 5

  @impl true
  def perform(%Job{args: %{"delivery_id" => id}}),
    do: Contexla.Platform.Delivery.send(id, 1)
end

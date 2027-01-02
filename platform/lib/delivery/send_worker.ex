defmodule Contexla.Platform.Delivery.SendWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 10

  alias Contexla.Platform.Delivery
  alias Contexla.Platform.Delivery.Engine

  @impl true
  def perform(%Job{args: %{"delivery_id" => id, "cycle" => cycle}}),
    do: Delivery.send(id, cycle)

  @impl true
  def timeout(_job), do: 20_000

  @impl true
  def backoff(%Job{attempt: attempt, args: %{"delivery_id" => id}}),
    do: Engine.delay(id, attempt)
end

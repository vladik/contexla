defmodule Contexla.Platform.Notifications.SendWorker do
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 10

  alias Contexla.Platform.Notifications.{Configuration, Dispatch}

  @impl true
  def perform(%Job{args: %{"delivery_id" => id, "cycle" => cycle}}),
    do: Dispatch.send(id, cycle, Configuration.database_now())

  @impl true
  def timeout(_job), do: 20_000

  @impl true
  def backoff(%Job{attempt: attempt, args: %{"delivery_id" => id}}),
    do: Dispatch.delay(id, attempt)
end

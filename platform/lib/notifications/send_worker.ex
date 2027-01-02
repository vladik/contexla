defmodule Contexla.Platform.Notifications.SendWorker do
  @moduledoc false
  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 10

  alias Contexla.Platform.Delivery.SendWorker

  @impl true
  defdelegate perform(job), to: SendWorker

  @impl true
  defdelegate timeout(job), to: SendWorker

  @impl true
  defdelegate backoff(job), to: SendWorker
end

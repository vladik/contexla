defmodule Contexla.Platform.ScheduledOperations.DispatcherWorker do
  @moduledoc """
  Oban worker that fires Operations for all due scheduled_operations entries.

  Registered in the Oban Cron plugin as `* * * * *` so it runs at the start
  of every minute. Each due entry is dispatched as an independent Oban job.
  """

  use Oban.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.Connections.WebhookSubscriptions.DispatchWorker
  alias Contexla.Platform.ScheduledOperations

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    ScheduledOperations.due_now()
    |> Enum.each(fn sched ->
      DispatchWorker.new(%{
        "application_instance_id" => sched.application_instance_id,
        "operation_id" => sched.operation_id,
        "input" => %{}
      })
      |> Oban.insert()
    end)

    :ok
  end
end

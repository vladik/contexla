defmodule Contexla.Platform.Scheduling.Operations.DispatcherWorker do
  @moduledoc """
  Worker that fires operations for all due scheduled_operations entries.

  Registered in the Oban Cron plugin as `* * * * *` so it runs at the start
  of every minute. Each due entry is dispatched as an independent background job.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.OperationRuns.RerunWorker
  alias Contexla.Platform.Scheduling.Operations

  @impl true
  def perform(%Job{}) do
    Operations.due_now()
    |> Enum.each(fn sched ->
      args = %{
        "instance_id" => sched.application_instance_id,
        "operation_id" => sched.operation_id,
        "input" => %{},
        "notification_group_id" => sched.notification_group_id,
        "max_concurrent" => sched.max_concurrent,
        "triggers_operation_id" => sched.triggers_operation_id,
        "triggers_input_mapping" => sched.triggers_input_mapping
      }

      RerunWorker.new(args, max_attempts: sched.max_attempts || 3)
      |> Queue.enqueue()
    end)

    :ok
  end
end

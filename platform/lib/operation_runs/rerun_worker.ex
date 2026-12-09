defmodule Contexla.Platform.OperationRuns.RerunWorker do
  use Oban.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.OperationRuns

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"instance_id" => iid, "operation_id" => oid, "input" => input}}) do
    OperationRuns.invoke_system(iid, oid, input)
    :ok
  end
end

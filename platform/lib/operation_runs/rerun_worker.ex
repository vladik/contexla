defmodule Contexla.Platform.OperationRuns.RerunWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.OperationRuns

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    instance_id = args["instance_id"]
    operation_id = args["operation_id"]
    input = args["input"] || %{}

    opts =
      []
      |> maybe_put(:notification_group_id, args["notification_group_id"])
      |> maybe_put(:max_concurrent, args["max_concurrent"])
      |> maybe_put(:triggers_operation_id, args["triggers_operation_id"])
      |> maybe_put(:triggers_input_mapping, args["triggers_input_mapping"])

    case OperationRuns.invoke_system(instance_id, operation_id, input, opts) do
      {:ok, _, _} -> :ok
      {:error, :concurrency_limit} -> :discard
      {:error, reason, _} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end

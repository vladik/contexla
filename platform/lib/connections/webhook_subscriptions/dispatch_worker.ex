defmodule Contexla.Platform.Connections.WebhookSubscriptions.DispatchWorker do
  @moduledoc """
  Oban worker that fires a single Operation triggered by an inbound webhook.

  One job is inserted per enabled WebhookSubscription when a webhook arrives.
  Running the operations asynchronously keeps the HTTP response fast and
  prevents a slow or failing operation from blocking the acknowledgement.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.OperationRuns

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    instance_id = args["application_instance_id"]
    operation_id = args["operation_id"]
    input = args["input"] || %{}

    opts =
      if args["notification_group_id"],
        do: [notification_group_id: args["notification_group_id"]],
        else: []

    case OperationRuns.invoke_system(instance_id, operation_id, input, opts) do
      {:ok, _result, _run} -> :ok
      {:error, reason, _run} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end
end

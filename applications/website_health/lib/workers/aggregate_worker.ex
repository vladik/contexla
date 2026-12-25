defmodule Contexla.Applications.WebsiteHealth.Workers.AggregateWorker do
  @moduledoc "Collects all snapshot results for a run and inserts AnalyzeWorker."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  alias Contexla.Applications.Sdk.{Runtime, Worker}
  alias Contexla.Applications.WebsiteHealth.Workers.AnalyzeWorker

  @impl true
  def perform(%Job{
        args: %{"run_id" => run_id, "instance_id" => instance_id, "actor_id" => actor_id} = args
      }) do
    analyze_args =
      %{"run_id" => run_id, "instance_id" => instance_id, "actor_id" => actor_id}
      |> maybe_put("monitor_id", Map.get(args, "monitor_id"))

    Ecto.Multi.new()
    |> Queue.in_multi(:analyze, AnalyzeWorker.new(analyze_args))
    |> Runtime.repo!().transaction()
    |> Worker.normalize_transaction()
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end

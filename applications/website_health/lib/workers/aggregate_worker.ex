defmodule Contexla.Applications.WebsiteHealth.Workers.AggregateWorker do
  @moduledoc "Collects all snapshot results for a run and inserts AnalyzeWorker."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  alias Contexla.Platform.Background.Queue
  alias Contexla.Applications.Sdk.{Runtime, Worker}
  alias Contexla.Applications.WebsiteHealth.Workers.AnalyzeWorker

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"run_id" => run_id, "instance_id" => instance_id, "actor_id" => actor_id}
      }) do
    Ecto.Multi.new()
    |> Queue.in_multi(
      :analyze,
      AnalyzeWorker.new(%{"run_id" => run_id, "instance_id" => instance_id, "actor_id" => actor_id})
    )
    |> Runtime.repo!().transaction()
    |> Worker.normalize_transaction()
  end
end

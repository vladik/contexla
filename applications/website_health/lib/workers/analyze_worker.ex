defmodule Contexla.Applications.WebsiteHealth.Workers.AnalyzeWorker do
  @moduledoc "Finalizes a run: computes summary, marks succeeded, broadcasts completion."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}

  @impl true
  def perform(%Job{
        args: %{"run_id" => run_id, "instance_id" => instance_id, "actor_id" => actor_id} = args
      }) do
    results = Pages.checks_for_run(run_id)
    monitor_id = Map.get(args, "monitor_id")

    summary = %{
      "pages_checked" => results |> Enum.map(& &1.page_id) |> Enum.uniq() |> length(),
      "results_total" => length(results),
      "failed" => Enum.count(results, &(&1.health_verdict in [:failed, :unknown]))
    }

    Runs.mark_succeeded(run_id, summary)

    Runtime.record_audit_event(actor_id, instance_id, %{
      action: "website_health.run.completed",
      resource_type: "run",
      resource_id: run_id,
      metadata: %{
        "monitor_id" => monitor_id,
        "pages_checked" => summary["pages_checked"],
        "failed" => summary["failed"]
      }
    })

    Runtime.broadcast("website_health:#{instance_id}", {:run_completed, run_id})
    :ok
  end
end

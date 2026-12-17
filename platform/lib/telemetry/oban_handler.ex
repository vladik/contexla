defmodule Contexla.Platform.Telemetry.ObanHandler do
  @moduledoc """
  Records platform-level events for Oban job lifecycle.

  On permanent failure (`:discard` state):
  - Writes a `job.discarded` audit entry if the job carries an `instance_id`.
  - Marks the parent workflow run as failed if the job carries a `workflow_run_id`.

  Successful completions produce no noise here — domain events cover those.
  """

  require Logger

  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.Background.Workflows

  @handler_id "contexla-oban-job-discard"

  @events [
    [:oban, :job, :stop],
    [:oban, :job, :exception]
  ]

  def attach do
    :telemetry.attach_many(@handler_id, @events, &__MODULE__.handle_event/4, nil)
  end

  def handle_event(_, _measurements, %{job: job, state: :discard}, _config) do
    record_discard(job)
  end

  def handle_event(_, _, _, _), do: :ok

  defp record_discard(%Oban.Job{args: args} = job) do
    if wf_id = args["workflow_run_id"] do
      case Workflows.step_failed(wf_id, "job_discarded") do
        {:ok, _} -> :ok
        {:error, reason} -> Logger.warning("ObanHandler: failed to mark workflow run failed — #{inspect(reason)}")
      end
    end

    if instance_id = args["instance_id"] do
      result =
        AuditLog.record_system(%{
          action: "job.discarded",
          resource_type: "job",
          resource_id: job.worker,
          application_instance_id: instance_id,
          metadata: %{
            "queue" => to_string(job.queue),
            "attempt" => job.attempt,
            "worker" => job.worker
          }
        })

      case result do
        {:ok, _} -> :ok
        {:error, reason} -> Logger.warning("ObanHandler: failed to record discard — #{inspect(reason)}")
      end
    end

    :ok
  end
end

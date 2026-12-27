defmodule Contexla.Platform.Execution.Jobs do
  @moduledoc """
  Reacts to job lifecycle events.

  On permanent failure (`:discard` state):
  - Marks the parent workflow run as failed if the job carries a `workflow_run_id`.
  - Writes a `job.discarded` audit entry if the job carries an `instance_id`.

  Successful completions produce no noise here — domain events cover those.
  """

  require Logger

  alias Oban.Job
  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.Execution.Workflows

  @handler_id "contexla-job-discard"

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

  defp record_discard(%Job{args: args} = job) do
    if wf_id = args["workflow_run_id"] do
      Workflows.step_failed(wf_id, "job_discarded")
    end

    if instance_id = args["instance_id"] do
      case AuditLog.record_system(%{
             action: "job.discarded",
             resource_type: "job",
             resource_id: job.worker,
             application_instance_id: instance_id,
             metadata: %{
               "queue" => to_string(job.queue),
               "attempt" => job.attempt,
               "worker" => job.worker
             }
           }) do
        {:ok, _} ->
          :ok

        {:error, reason} ->
          Logger.warning("Execution.Jobs: failed to record discard — #{inspect(reason)}")
      end
    end

    :ok
  end
end

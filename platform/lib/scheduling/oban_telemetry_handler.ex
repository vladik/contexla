defmodule Contexla.Platform.Scheduling.ObanTelemetryHandler do
  @moduledoc """
  Records a `job.discarded` audit entry when an Oban worker exhausts its retry
  budget and the job has an `instance_id` in its args.

  This provides a structural guarantee: even if an application worker forgets to
  record a domain event, any permanent failure still lands in the audit log.
  Successful completions produce no noise here — domain events cover those.
  """

  require Logger

  alias Contexla.Platform.AuditLog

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

  defp record_discard(%Oban.Job{args: %{"instance_id" => instance_id}} = job) do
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
      {:error, reason} -> Logger.warning("ObanTelemetryHandler: failed to record discard — #{inspect(reason)}")
    end
  end

  defp record_discard(_), do: :ok
end

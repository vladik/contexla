defmodule Contexla.Platform.System.Monitoring do
  @moduledoc """
  Read-only operational visibility for an installation administrator.

  The projection intentionally excludes invocation payloads, Oban arguments,
  exception text, and artifact contents. Application-owned Run details remain
  in the owning Application.
  """

  import Ecto.Query, warn: false

  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Operations.Run, as: OperationRun
  alias Contexla.Platform.AuditLog.Entry, as: AuditEntry
  alias Contexla.Platform.System.Diagnostics
  alias Contexla.Platform.{BundleRegistry, Repo, Topology}

  @recent_limit 20

  @spec snapshot(UserContext.t()) :: {:ok, map()} | {:error, :forbidden}
  def snapshot(%UserContext{role: :admin}) do
    {:ok,
     %{
       captured_at: DateTime.utc_now(:second),
       topology: Topology.current(),
       diagnostics: Diagnostics.check(),
       counts: counts(),
       packages: packages(),
       operation_runs: operation_runs(),
       jobs: jobs(),
       audit_entries: audit_entries()
     }}
  end

  def snapshot(%UserContext{}), do: {:error, :forbidden}

  @doc "Returns the explicitly allow-listed projection used in support bundles."
  @spec support_snapshot(UserContext.t()) :: {:ok, map()} | {:error, :forbidden}
  def support_snapshot(%UserContext{role: :admin} = ctx) do
    with {:ok, snapshot} <- snapshot(ctx) do
      {:ok,
       %{
         captured_at: iso8601(snapshot.captured_at),
         topology: to_string(snapshot.topology),
         diagnostics: %{
           status: to_string(snapshot.diagnostics.status),
           checks: stringify_values(snapshot.diagnostics.checks)
         },
         counts: snapshot.counts,
         packages: support_packages(snapshot.packages),
         operation_runs:
           Enum.map(snapshot.operation_runs, &support_operation_run/1),
         jobs: Enum.map(snapshot.jobs, &support_job/1),
         audit_entries: Enum.map(snapshot.audit_entries, &support_audit_entry/1)
       }}
    end
  end

  def support_snapshot(%UserContext{}), do: {:error, :forbidden}

  defp counts do
    %{
      instances: Repo.aggregate(Instance, :count),
      running_operations: invocation_count(OperationRun, :running),
      failed_operations: invocation_count(OperationRun, :failed),
      active_jobs: job_count(["available", "executing", "retryable", "scheduled"]),
      failed_jobs: job_count(["discarded"])
    }
  end

  defp invocation_count(schema, statuses) do
    statuses = List.wrap(statuses)
    Repo.aggregate(from(run in schema, where: run.status in ^statuses), :count)
  end

  defp job_count(states) do
    Repo.aggregate(from(job in Oban.Job, where: job.state in ^states), :count)
  end

  defp packages do
    %{
      applications:
        Enum.map(safe_registry(&BundleRegistry.applications/0), fn definition ->
          %{
            id: definition.id,
            name: definition.name,
            version: definition.version,
            database_schema: definition.database_schema,
            otp_application: definition.otp_application,
            running: otp_running?(definition.otp_application)
          }
        end),
      tools:
        Enum.map(safe_registry(&BundleRegistry.tools/0), fn definition ->
          checks =
            case safe_registry(fn -> BundleRegistry.tool_checks(definition.id) end) do
              {:ok, c} -> c
              _ -> %{system_requirements: [], health: :skipped}
            end

          all_sys_ok = Enum.all?(checks.system_requirements, &(&1.status == :ok))

          status =
            cond do
              checks.system_requirements == [] and checks.health == :skipped -> :ready
              not all_sys_ok -> :missing_requirements
              match?({:error, _}, checks.health) -> :unhealthy
              true -> :ready
            end

          %{
            id: definition.id,
            name: definition.name,
            version: definition.version,
            otp_application: definition.otp_application,
            operations: definition.operations,
            system_requirements: checks.system_requirements,
            health_error: health_error(checks.health),
            status: status,
            running: otp_running?(definition.otp_application)
          }
        end),
      connectors:
        Enum.map(safe_registry(&BundleRegistry.connectors/0), fn definition ->
          %{
            id: definition.id,
            connector_key: definition.connector_key,
            name: definition.name,
            version: definition.version,
            otp_application: definition.otp_application,
            running: otp_running?(definition.otp_application)
          }
        end)
    }
  end

  defp health_error({:error, reason}) when is_binary(reason), do: reason
  defp health_error({:error, reason}), do: inspect(reason)
  defp health_error(_), do: nil

  defp safe_registry(fun) do
    fun.()
  catch
    :exit, _reason -> []
  end

  defp otp_running?(otp_application) do
    Enum.any?(Application.started_applications(), fn {application, _description, _version} ->
      application == otp_application
    end)
  end

  defp operation_runs do
    OperationRun
    |> order_by([run], desc: run.started_at)
    |> limit(@recent_limit)
    |> preload([:application_instance, :invoked_by_user])
    |> Repo.all()
  end

  defp jobs do
    Oban.Job
    |> order_by([job], desc: job.inserted_at)
    |> limit(@recent_limit)
    |> select([job], %{
      id: job.id,
      state: job.state,
      queue: job.queue,
      worker: job.worker,
      attempt: job.attempt,
      max_attempts: job.max_attempts,
      inserted_at: job.inserted_at,
      scheduled_at: job.scheduled_at,
      attempted_at: job.attempted_at,
      completed_at: job.completed_at,
      discarded_at: job.discarded_at,
      cancelled_at: job.cancelled_at
    })
    |> Repo.all()
  end

  defp audit_entries do
    AuditEntry
    |> order_by([entry], desc: entry.sequence)
    |> limit(@recent_limit)
    |> preload([:actor_user, :application_instance])
    |> Repo.all()
  end

  defp support_packages(packages) do
    %{
      applications:
        Enum.map(packages.applications, fn package ->
          %{
            id: package.id,
            name: package.name,
            version: package.version,
            database_schema: package.database_schema,
            otp_application: to_string(package.otp_application),
            running: package.running
          }
        end),
      tools:
        Enum.map(packages.tools, fn package ->
          %{
            id: package.id,
            name: package.name,
            version: package.version,
            otp_application: to_string(package.otp_application),
            operations: package.operations,
            health_error: package.health_error,
            status: to_string(package.status),
            running: package.running
          }
        end),
      connectors:
        Enum.map(packages.connectors, fn package ->
          %{
            id: package.id,
            connector_key: package.connector_key,
            name: package.name,
            version: package.version,
            otp_application: to_string(package.otp_application),
            running: package.running
          }
        end)
    }
  end

  defp support_operation_run(run) do
    %{
      id: run.id,
      application_instance_id: run.application_instance_id,
      application_id: run.application_id,
      application_version: run.application_version,
      operation_id: run.operation_id,
      status: to_string(run.status),
      run_id: run.run_id,
      error_code: error_code(run.error),
      started_at: iso8601(run.started_at),
      completed_at: iso8601(run.completed_at)
    }
  end

  defp support_job(job) do
    %{
      id: job.id,
      state: job.state,
      queue: job.queue,
      worker: job.worker,
      attempt: job.attempt,
      max_attempts: job.max_attempts,
      inserted_at: iso8601(job.inserted_at),
      scheduled_at: iso8601(job.scheduled_at),
      attempted_at: iso8601(job.attempted_at),
      completed_at: iso8601(job.completed_at),
      discarded_at: iso8601(job.discarded_at),
      cancelled_at: iso8601(job.cancelled_at)
    }
  end

  defp support_audit_entry(entry) do
    %{
      sequence: entry.sequence,
      action: entry.action,
      resource_type: entry.resource_type,
      application_instance_id: entry.application_instance_id,
      occurred_at: iso8601(entry.inserted_at)
    }
  end

  defp stringify_values(map), do: Map.new(map, fn {key, value} -> {key, to_string(value)} end)

  defp error_code(nil), do: nil
  defp error_code(%{"code" => code}) when is_binary(code), do: code
  defp error_code(%{code: code}) when is_binary(code), do: code
  defp error_code(_error), do: "operation_failed"

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = datetime), do: DateTime.to_iso8601(datetime)

  defp iso8601(%NaiveDateTime{} = datetime),
    do: datetime |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_iso8601()
end

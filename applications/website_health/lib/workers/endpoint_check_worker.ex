defmodule Contexla.Applications.WebsiteHealth.Workers.EndpointCheckWorker do
  @moduledoc """
  Runs one Endpoint Probe check for a single (monitor, page, operation) combination.

  Supports operations: http_check, inspect_certificate, resolve_dns.

  Uses the async request_tool → poll pattern:
  - First run (no invocation_id): requests the tool, reschedules.
  - Subsequent runs: polls the invocation, then saves a CheckResult and (for
    non-informational operations) enqueues HealthProcessorWorker to run the state machine.

  DNS (resolve_dns) and certificate (inspect_certificate) results are saved as evidence
  but are informational — they do not enter the health state machine and do not open
  health issues or affect website health state.

  Worker failure on the final attempt (invocation failed/timed_out/cancelled) saves
  a CheckResult with health_verdict: :unknown so the state machine treats it as an
  infrastructure failure rather than a successful passing check.

  When a run_id is present in job args, this worker atomically increments
  jobs_completed on the Run and enqueues AggregateWorker when it is the last job.
  """

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  require Logger

  alias Contexla.Applications.Sdk.{Runtime, Worker}
  alias Contexla.Applications.WebsiteHealth.{CheckResult, Runs}
  alias Contexla.Applications.WebsiteHealth.Workers.{AggregateWorker, HealthProcessorWorker}

  @tool_id "com.contexla.tool.endpoint-probe"
  @tool_version "0.1.0"
  @poll_delay_seconds 5
  @queue_timeout_seconds 60

  # Operations whose results are saved for evidence but do not enter the health
  # state machine (no slots, no issues, no health state changes).
  @informational_operations ~w(resolve_dns inspect_certificate)

  # --- Poll leg (invocation_id present) ---

  @impl true
  def perform(%Job{args: %{"invocation_id" => inv_id} = args}) do
    run_id = args["run_id"]
    execution_cycle_id = args["execution_cycle_id"]

    # Guard: skip if this step was already completed on a prior attempt to prevent
    # double-counting jobs_completed and duplicate HealthProcessor enqueues.
    if is_binary(run_id) && is_binary(execution_cycle_id) &&
         Runs.step_status(run_id, execution_cycle_id) in ["done", "failed"] do
      :ok
    else
      base = extract_base(args)

      case Runtime.get_tool_invocation(base.actor_id, base.instance_id, inv_id) do
        {:ok, %{status: :succeeded, output: output} = inv} ->
          save_and_process(base, {:ok, output}, args, Map.get(inv, :location_tag))

        {:ok, %{status: status} = inv} when status in [:failed, :timed_out, :cancelled] ->
          error_reason = inv.execution_status || status
          save_and_process(base, {:error, error_reason}, args, Map.get(inv, :location_tag))

        {:ok, _} ->
          Runtime.enqueue(__MODULE__, args, schedule_in: @poll_delay_seconds)
          :ok

        {:error, reason} ->
          Logger.warning("EndpointCheckWorker: get_tool_invocation failed: #{inspect(reason)}")
          save_and_process(base, {:error, :invocation_lookup_failed}, args, nil)
      end
    end
  end

  # --- First leg: request the tool ---

  def perform(%Job{args: args}) do
    base = extract_base(args)
    input = build_tool_input(base)

    tool_opts =
      [queue_timeout_seconds: @queue_timeout_seconds]
      |> then(fn opts ->
        if base[:requested_location],
          do: Keyword.put(opts, :location, base[:requested_location]),
          else: opts
      end)

    case Runtime.request_tool(
           base.actor_id,
           base.instance_id,
           @tool_id,
           @tool_version,
           input,
           tool_opts
         ) do
      {:ok, invocation} ->
        new_args = Map.put(args, "invocation_id", invocation.id)
        Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, :location_unavailable} ->
        save_and_process(base, {:error, :worker_unavailable}, args, nil)

      {:error, reason} ->
        Logger.warning("EndpointCheckWorker: request_tool failed: #{inspect(reason)}")
        save_and_process(base, {:error, :request_failed}, args, nil)
    end
  end

  # --- Tool input builders ---

  defp build_tool_input(%{operation: "http_check", url: url} = base) do
    %{
      "operation" => "http_check",
      "url" => url,
      "method" => "GET",
      "follow_redirects" => true,
      "response_capture" => "none"
    }
    |> maybe_put("timeout_ms", base[:timeout_ms])
  end

  defp build_tool_input(%{operation: "inspect_certificate", hostname: hostname} = base) do
    %{
      "operation" => "inspect_certificate",
      "hostname" => hostname,
      "port" => base[:port] || 443
    }
  end

  defp build_tool_input(%{operation: "resolve_dns", hostname: hostname} = base) do
    %{
      "operation" => "resolve_dns",
      "hostname" => hostname,
      "record_type" => base[:record_type] || "A"
    }
  end

  # --- Result interpretation: probe output → health_verdict ---

  @doc false
  def interpret_result("http_check", {:ok, %{"status_code" => code, "response_time_ms" => rt}}) do
    verdict = if code in 200..299, do: :healthy, else: :failed
    {verdict, rt, nil}
  end

  def interpret_result("http_check", {:ok, %{"status_code" => code}}) do
    verdict = if code in 200..299, do: :healthy, else: :failed
    {verdict, nil, if(verdict == :failed, do: "HTTP #{code}")}
  end

  def interpret_result("inspect_certificate", {:ok, %{"days_until_expiry" => days}}) do
    verdict =
      cond do
        days <= 7 -> :failed
        days <= 30 -> :degraded
        true -> :healthy
      end

    {verdict, nil, nil}
  end

  def interpret_result("resolve_dns", {:ok, %{"count" => count}}) do
    if count > 0, do: {:healthy, nil, nil}, else: {:failed, nil, "No DNS records found"}
  end

  def interpret_result(_op, {:ok, _output}), do: {:healthy, nil, nil}
  def interpret_result(_op, {:error, :timed_out}), do: {:unknown, nil, "check_timeout"}
  def interpret_result(_op, {:error, :cancelled}), do: {:unknown, nil, "check_cancelled"}
  def interpret_result(_op, {:error, reason}), do: {:unknown, nil, to_string(reason)}

  # --- Save check result + enqueue health processor ---

  defp save_and_process(base, result, args, actual_location) do
    execution_cycle_id =
      args["execution_cycle_id"] ||
        "#{base.monitor_id}:#{base[:page_id] || "monitor"}:#{base[:requested_location] || "any"}:#{base.operation}:#{System.system_time(:second)}"

    {health_verdict, response_time_ms, _error_msg} = interpret_result(base.operation, result)

    execution_status = map_execution_status(result)
    ssl_expiry_date = extract_ssl_expiry_date(base.operation, result)

    check_attrs = %{
      instance_id: base.instance_id,
      monitor_id: base.monitor_id,
      page_id: base[:page_id],
      operation: base.operation,
      health_verdict: health_verdict,
      execution_status: execution_status,
      execution_cycle_id: execution_cycle_id,
      invocation_id: args["invocation_id"],
      identity_id: base[:identity_id],
      location_id: base[:requested_location],
      actual_location: actual_location,
      backend_identity: base[:backend_identity],
      effective_config: build_effective_config(base),
      evidence: build_evidence(base.operation, result),
      response_time_ms: response_time_ms,
      ssl_expiry_date: ssl_expiry_date,
      checked_at: DateTime.utc_now(:second)
    }

    case %CheckResult{}
         |> CheckResult.changeset(check_attrs)
         |> Runtime.repo!().insert() do
      {:ok, check_result} ->
        run_id = args["run_id"]

        if run_id do
          step_status = if health_verdict == :healthy, do: :done, else: :failed
          Runs.update_step(run_id, execution_cycle_id, step_status)
        end

        enqueue_processor(check_result, base)

        if run_id do
          complete_endpoint_step(run_id, base.instance_id, base.actor_id)
        else
          :ok
        end

      {:error, reason} ->
        Logger.error("EndpointCheckWorker: failed to record check: #{inspect(reason)}")
        {:error, reason}
    end
  end

  defp extract_ssl_expiry_date("inspect_certificate", {:ok, %{"not_after" => not_after}})
       when is_binary(not_after) do
    case DateTime.from_iso8601(not_after) do
      {:ok, dt, _offset} -> dt
      _ -> nil
    end
  end

  defp extract_ssl_expiry_date(_, _), do: nil

  defp build_effective_config(base) do
    %{"operation" => base.operation}
    |> maybe_put("url", base[:url])
    |> maybe_put("hostname", base[:hostname])
    |> maybe_put("port", base[:port])
  end

  # DNS and certificate results are informational: saved as evidence, not health state.
  defp enqueue_processor(_check_result, %{operation: op}) when op in @informational_operations do
    :ok
  end

  defp enqueue_processor(check_result, base) do
    Runtime.enqueue(HealthProcessorWorker, %{
      "check_result_id" => check_result.id,
      "instance_id" => base.instance_id,
      "actor_id" => base.actor_id,
      "monitor_id" => base.monitor_id,
      "page_id" => base[:page_id],
      "operation" => base.operation
    })

    :ok
  end

  # Atomically increments jobs_completed on the Run and enqueues AggregateWorker
  # when this is the last endpoint job to complete.
  defp complete_endpoint_step(run_id, instance_id, actor_id) do
    repo = Runtime.repo!()
    run_schema = Contexla.Applications.WebsiteHealth.Run

    Ecto.Multi.new()
    |> Ecto.Multi.run(:run, fn repo, _ ->
      import Ecto.Query, only: [from: 2]
      repo.update_all(from(r in run_schema, where: r.id == ^run_id), inc: [jobs_completed: 1])

      case repo.get(run_schema, run_id) do
        nil -> {:error, :run_not_found}
        run -> {:ok, run}
      end
    end)
    |> Ecto.Multi.run(:maybe_aggregate, fn _repo, %{run: run} ->
      if run.jobs_completed >= run.jobs_total do
        Queue.enqueue(
          AggregateWorker.new(%{
            "run_id" => run_id,
            "instance_id" => instance_id,
            "actor_id" => actor_id,
            "monitor_id" => run.monitor_id
          })
        )
      else
        {:ok, :not_last}
      end
    end)
    |> repo.transaction()
    |> Worker.normalize_transaction()
  end

  defp extract_base(args) do
    %{
      instance_id: args["instance_id"],
      actor_id: args["actor_id"],
      monitor_id: args["monitor_id"],
      page_id: args["page_id"],
      operation: args["operation"],
      url: args["url"],
      hostname: args["hostname"],
      port: args["port"],
      record_type: args["record_type"],
      timeout_ms: args["timeout_ms"],
      identity_id: args["identity_id"],
      requested_location: args["requested_location"],
      backend_identity: args["backend_identity"]
    }
  end

  defp map_execution_status({:ok, _}), do: "completed"
  defp map_execution_status({:error, :timed_out}), do: "target_timeout"
  defp map_execution_status({:error, :cancelled}), do: "cancelled"
  defp map_execution_status({:error, :worker_unavailable}), do: "worker_unavailable"
  defp map_execution_status({:error, :request_failed}), do: "worker_unavailable"
  defp map_execution_status({:error, :invocation_lookup_failed}), do: "worker_crashed"

  defp map_execution_status({:error, s})
       when s in [:queue_timeout, :target_timeout, :worker_crashed, :credential_error],
       do: to_string(s)

  defp map_execution_status({:error, _}), do: "worker_crashed"

  defp build_evidence(_op, {:ok, output}) do
    %{"schema_version" => 1}
    |> maybe_put("status_code", output["status_code"])
    |> maybe_put("response_time_ms", output["response_time_ms"])
    |> maybe_put("final_url", output["final_url"])
    |> maybe_put("redirect_count", output["redirect_count"])
    |> maybe_put("ssl_expiry_days", output["days_until_expiry"])
    |> maybe_put("dns_records", output["records"])
  end

  defp build_evidence(_op, {:error, reason}) do
    %{"schema_version" => 1, "failure_reason" => to_string(reason)}
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end

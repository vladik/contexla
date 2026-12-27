defmodule Contexla.Platform.Tools.DispatchWorker do
  @moduledoc """
  Worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.

  Before calling execute, the worker resolves all "$secret:<uuid>" credential
  references found anywhere in the invocation input. Resolved values exist only
  in memory for the duration of the execute call and are never persisted.

  Authorization is enforced: the credential's authorized_instance_ids is checked
  against the invocation's application_instance_id. If any reference cannot be
  resolved (not found, expired, or unauthorized), the invocation is marked failed
  immediately — execution never proceeds with an unresolved ref.
  """

  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  require Logger

  alias Contexla.Platform.{AuditLog, BundleRegistry, Credentials, Tools}

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id} = args,
        attempt: attempt,
        max_attempts: max_attempts,
        queue: job_queue
      }) do
    instance_id = Map.get(args, "instance_id")

    with {:ok, inv} <- Tools.fetch_by_id(inv_id),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         {:ok, inv} <-
           Tools.mark_running(inv,
             worker_node: to_string(node()),
             location_tag: extract_location_tag(job_queue, definition.queue_name)
           ),
         {:ok, execution_input, resolved_refs} <-
           resolve_all_refs(inv.input, inv.application_instance_id) do
      Enum.each(resolved_refs, fn ref ->
        AuditLog.record_system(%{
          action: "credential.access.resolved",
          resource_type: "credential",
          resource_id: ref,
          metadata: %{"tool_id" => tool_id, "invocation_id" => inv_id},
          application_instance_id: instance_id
        })
      end)

      result =
        try do
          case definition.entry_module.execute(execution_input, []) do
            {:ok, output} when is_map(output) -> {:ok, output}
            {:ok, _} -> {:error, :invalid_tool_result}
            {:error, _} = error -> error
            other -> {:error, {:unexpected_result, other}}
          end
        rescue
          e -> {:error, {:tool_exception, Exception.message(e)}}
        catch
          kind, reason -> {:error, {kind, reason}}
        end

      case {result, attempt >= max_attempts} do
        {{:ok, _} = ok, _} ->
          Tools.complete(inv_id, ok)
          :ok

        {{:error, _} = error, true} ->
          Tools.complete(inv_id, error)
          error

        {{:error, _} = error, false} ->
          # Reset to pending so the next Oban attempt can claim it; invocation
          # stays :running otherwise and mark_running_if_pending discards the retry.
          Tools.reset_for_retry(inv_id)
          error
      end
    else
      {:error, :not_found} ->
        {:error, :invocation_not_found}

      {:error, :not_pending} ->
        # Invocation was already completed or expired by QueueTimeoutSweeper before
        # this worker could start it. Discard so Oban does not retry.
        {:discard, :invocation_not_pending}

      {:error, {:credential_error, ref, reason}} ->
        Logger.warning(
          "DispatchWorker: credential resolution failed for #{inspect(ref)}: #{reason}"
        )

        AuditLog.record_system(%{
          action: "credential.access.unauthorized",
          resource_type: "credential",
          resource_id: ref,
          metadata: %{
            "tool_id" => tool_id,
            "invocation_id" => inv_id,
            "reason" => to_string(reason)
          },
          application_instance_id: instance_id
        })

        Tools.complete(
          inv_id,
          {:error,
           %{
             "reason" => "credential_resolution_failed",
             "ref" => ref,
             "detail" => to_string(reason)
           }}
        )

        # Discard rather than retry — the credential won't become accessible on
        # the next attempt (not_found, expired, and unauthorized don't self-heal).
        {:discard, :credential_resolution_failed}

      error ->
        error
    end
  end

  # Strips the base queue prefix from the job queue name to recover the location tag.
  # e.g. job_queue="endpoint_probe_toronto", base_queue=:endpoint_probe → "toronto"
  # When the job ran on the unrestricted base queue, falls back to the single configured
  # node location (if exactly one is set) so the invocation's location_tag is populated.
  defp extract_location_tag(job_queue, base_queue_name) do
    prefix = to_string(base_queue_name) <> "_"

    if String.starts_with?(job_queue, prefix) do
      String.replace_leading(job_queue, prefix, "")
    else
      case BundleRegistry.this_node_locations() do
        [single] -> single
        _ -> nil
      end
    end
  end

  # Recursively walks the input replacing "$secret:<uuid>" strings with their
  # actual values. Returns {:ok, resolved_input, [resolved_refs]} or
  # {:error, {:credential_error, ref, reason}}.
  # Uses throw to propagate failures and Process to collect successful resolves.
  defp resolve_all_refs(input, instance_id) do
    Process.put({__MODULE__, :resolved_refs}, [])

    try do
      resolved = do_resolve(input, instance_id)
      refs = Process.get({__MODULE__, :resolved_refs}, [])
      {:ok, resolved, refs}
    catch
      :throw, {:credential_error, _ref, _reason} = err -> {:error, err}
    after
      Process.delete({__MODULE__, :resolved_refs})
    end
  end

  defp do_resolve(value, instance_id) when is_map(value) do
    Map.new(value, fn {k, v} -> {k, do_resolve(v, instance_id)} end)
  end

  defp do_resolve(value, instance_id) when is_list(value) do
    Enum.map(value, &do_resolve(&1, instance_id))
  end

  defp do_resolve(value, instance_id) when is_binary(value) do
    if Credentials.ref?(value) do
      case Credentials.resolve(value, instance_id) do
        {:ok, actual} ->
          refs = Process.get({__MODULE__, :resolved_refs}, [])
          Process.put({__MODULE__, :resolved_refs}, [value | refs])
          actual

        {:error, reason} ->
          throw({:credential_error, value, reason})
      end
    else
      value
    end
  end

  defp do_resolve(value, _instance_id), do: value
end

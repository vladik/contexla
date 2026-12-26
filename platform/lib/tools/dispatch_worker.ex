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

  alias Contexla.Platform.{BundleRegistry, Credentials, Tools}

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id},
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    with {:ok, inv} <- Tools.fetch_by_id(inv_id),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         {:ok, inv} <- Tools.mark_running(inv),
         {:ok, execution_input} <- resolve_all_refs(inv.input, inv.application_instance_id) do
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
          error
      end
    else
      {:error, :not_found} ->
        {:error, :invocation_not_found}

      {:error, {:credential_error, ref, reason}} ->
        Logger.warning(
          "DispatchWorker: credential resolution failed for #{inspect(ref)}: #{reason}"
        )

        Tools.complete(inv_id, {:error, %{
          "reason" => "credential_resolution_failed",
          "ref" => ref,
          "detail" => to_string(reason)
        }})

        # Discard rather than retry — the credential won't become accessible on
        # the next attempt (not_found, expired, and unauthorized don't self-heal).
        {:discard, :credential_resolution_failed}

      error ->
        error
    end
  end

  # Recursively walks the input replacing "$secret:<uuid>" strings with their
  # actual values. Returns {:ok, resolved_input} or {:error, {:credential_error, ref, reason}}.
  # Uses throw to propagate failures through nested map/list traversal.
  defp resolve_all_refs(input, instance_id) do
    try do
      {:ok, do_resolve(input, instance_id)}
    catch
      :throw, {:credential_error, _ref, _reason} = err -> {:error, err}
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
        {:ok, actual} -> actual
        {:error, reason} -> throw({:credential_error, value, reason})
      end
    else
      value
    end
  end

  defp do_resolve(value, _instance_id), do: value
end

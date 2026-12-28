defmodule Contexla.Platform.Tools do
  @moduledoc """
  Public facade for tool invocation lifecycle management.

  Tools are registered packages that execute discrete tasks on behalf of
  Application Instances. Each invocation is tracked through its lifecycle:
  pending → running → succeeded | failed.
  """

  alias Contexla.Platform.Tools.{Invocation, Invocations}
  alias Contexla.Platform.Artifacts

  def create(attrs), do: Invocations.insert(attrs)

  def fetch_by_id(id), do: Invocations.get_by_id(id)

  @doc """
  Atomically transitions a pending invocation to running. Accepts `:worker_node`
  and `:location_tag` options which are recorded on the invocation row.

  Returns `{:error, :not_pending}` if the invocation was already claimed or
  expired — DispatchWorker should discard the Oban job in that case.
  """
  def mark_running(%Invocation{} = inv, opts \\ []) do
    Invocations.mark_running_if_pending(inv,
      worker_node: opts[:worker_node],
      location_tag: opts[:location_tag]
    )
  end

  def complete(id, {:ok, output, files}) when is_map(output) and is_list(files) do
    max_files = Application.get_env(:contexla, :artifacts, [])[:max_files_per_invocation] || 10

    max_agg =
      Application.get_env(:contexla, :artifacts, [])[:max_file_size_bytes] || 32 * 1024 * 1024

    cond do
      length(files) > max_files ->
        complete(
          id,
          {:error, %{"reason" => "too_many_files", "count" => length(files), "max" => max_files}}
        )

      aggregate_size(files) > max_agg ->
        complete(
          id,
          {:error,
           %{
             "reason" => "aggregate_size_exceeded",
             "size" => aggregate_size(files),
             "max" => max_agg
           }}
        )

      true ->
        case fetch_by_id(id) do
          {:ok, inv} ->
            instance_id = inv.application_instance_id
            {refs, failed} = store_files(files, id, instance_id)

            if failed == [] do
              enriched =
                if map_size(refs) > 0, do: Map.put(output, "artifacts", refs), else: output

              complete(id, {:ok, enriched})
            else
              names = Enum.map(failed, fn {name, _} -> name end)
              complete(id, {:error, %{"reason" => "artifact_storage_failed", "files" => names}})
            end

          {:error, :not_found} ->
            {:error, :not_found}
        end
    end
  end

  def complete(id, {:ok, output}) when is_map(output) do
    Invocations.mark_completed_if_running(id,
      status: :succeeded,
      output: output,
      execution_status: :completed
    )
  end

  def complete(id, {:error, reason}) do
    Invocations.mark_completed_if_running(id,
      status: :failed,
      error: %{"reason" => inspect(reason)},
      execution_status: execution_status_for(reason)
    )
  end

  @doc """
  Resets a running invocation back to pending before Oban retries the DispatchWorker job.
  Idempotent — no-op if the sweeper already finalized the invocation.
  """
  def reset_for_retry(id), do: Invocations.reset_to_pending(id)

  @doc "Expires all pending invocations past their queue_timeout_seconds."
  def expire_timed_out, do: Invocations.expire_timed_out()

  @doc "Marks running invocations stuck for longer than `threshold_seconds` (default 1800) as failed. Recovers from unexpected worker node crashes."
  def expire_abandoned(threshold_seconds \\ 1800),
    do: Invocations.expire_abandoned(threshold_seconds)

  defp execution_status_for({:exit, :timeout}), do: :target_timeout
  defp execution_status_for(%{"reason" => "credential_resolution_failed"}), do: :credential_error
  defp execution_status_for(_), do: :worker_crashed

  defp store_files(files, invocation_id, instance_id) do
    Enum.reduce(files, {%{}, []}, fn file, {refs, errs} ->
      name = file[:name] || file["name"]
      filename = file[:filename] || file["filename"]
      content_type = file[:content_type] || file["content_type"]
      bytes = file[:bytes] || file["bytes"]

      case Artifacts.create_trusted(
             "tool_invocation",
             invocation_id,
             instance_id,
             filename,
             content_type,
             bytes
           ) do
        {:ok, artifact} ->
          ref = %{
            "id" => artifact.id,
            "filename" => artifact.filename,
            "content_type" => artifact.content_type,
            "size_bytes" => artifact.size_bytes
          }

          {Map.put(refs, name, ref), errs}

        {:error, reason} ->
          {refs, [{name, reason} | errs]}
      end
    end)
  end

  defp aggregate_size(files) do
    Enum.reduce(files, 0, fn file, acc ->
      bytes = file[:bytes] || file["bytes"] || ""
      acc + byte_size(bytes)
    end)
  end
end

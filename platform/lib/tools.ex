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

    with :ok <- check_file_limits(files, max_files, max_agg),
         :ok <- validate_file_entries(files),
         {:ok, inv} <- fetch_by_id(id),
         :ok <- require_running(inv) do
      instance_id = inv.application_instance_id

      case store_all_or_compensate(files, id, instance_id) do
        {:ok, refs, artifact_ids} ->
          enriched = if map_size(refs) > 0, do: Map.put(output, "artifacts", refs), else: output

          try do
            case Invocations.mark_completed_if_running(id,
                   status: :succeeded,
                   output: enriched,
                   execution_status: :completed
                 ) do
              {:ok, :completed} ->
                {:ok, :completed}

              {:ok, :already_resolved} ->
                delete_artifacts(artifact_ids)
                {:ok, :already_resolved}
            end
          rescue
            _ ->
              delete_artifacts(artifact_ids)
              {:error, :completion_failed}
          end

        {:error, partial_ids, failed_name} ->
          delete_artifacts(partial_ids)

          Invocations.mark_completed_if_running(id,
            status: :failed,
            error: %{"reason" => "artifact_storage_failed", "files" => [failed_name]},
            execution_status: :worker_crashed
          )
      end
    else
      {:error, {:file_count_exceeded, _, _}} ->
        Invocations.mark_completed_if_running(id,
          status: :failed,
          error: %{"reason" => "too_many_files"},
          execution_status: :worker_crashed
        )

      {:error, {:aggregate_size_exceeded, _, _}} ->
        Invocations.mark_completed_if_running(id,
          status: :failed,
          error: %{"reason" => "aggregate_size_exceeded"},
          execution_status: :worker_crashed
        )

      {:error, {:validation_failed, detail}} ->
        Invocations.mark_completed_if_running(id,
          status: :failed,
          error: %{"reason" => "invalid_file_entry", "detail" => detail},
          execution_status: :worker_crashed
        )

      {:error, :not_running} = err ->
        err

      {:error, :not_found} = err ->
        err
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

  defp require_running(%Invocation{status: :running}), do: :ok
  defp require_running(_), do: {:error, :not_running}

  defp check_file_limits(files, max_files, max_agg) do
    count = length(files)

    if count > max_files do
      {:error, {:file_count_exceeded, count, max_files}}
    else
      total =
        Enum.reduce(files, 0, fn f, acc ->
          b = if is_map(f), do: f[:bytes] || f["bytes"], else: nil
          if is_binary(b), do: acc + byte_size(b), else: acc
        end)

      if total > max_agg,
        do: {:error, {:aggregate_size_exceeded, total, max_agg}},
        else: :ok
    end
  end

  defp validate_file_entries(files) do
    if Enum.any?(files, fn f -> not is_map(f) end) do
      {:error, {:validation_failed, "file entries must be maps"}}
    else
      names = Enum.map(files, fn f -> f[:name] || f["name"] end)

      cond do
        Enum.any?(names, fn n -> not (is_binary(n) or is_nil(n)) end) ->
          {:error, {:validation_failed, "file name must be a string"}}

        Enum.any?(names, &is_nil/1) ->
          {:error, {:validation_failed, "file name is required"}}

        length(Enum.uniq(names)) != length(names) ->
          dup =
            names
            |> Enum.sort()
            |> Enum.chunk_by(& &1)
            |> Enum.find(fn g -> length(g) > 1 end)
            |> hd()

          {:error, {:validation_failed, "duplicate file name: #{dup}"}}

        true ->
          validate_file_binaries(files)
      end
    end
  end

  defp validate_file_binaries(files) do
    Enum.reduce_while(files, :ok, fn file, :ok ->
      name = file[:name] || file["name"]
      bytes = file[:bytes] || file["bytes"]
      filename = file[:filename] || file["filename"]
      content_type = file[:content_type] || file["content_type"]

      cond do
        not is_binary(bytes) ->
          {:halt, {:error, {:validation_failed, "file '#{name}': bytes must be a binary"}}}

        not is_binary(filename) or filename == "" ->
          {:halt, {:error, {:validation_failed, "file '#{name}': filename is required"}}}

        not is_binary(content_type) or content_type == "" ->
          {:halt, {:error, {:validation_failed, "file '#{name}': content_type is required"}}}

        true ->
          {:cont, :ok}
      end
    end)
  end

  defp store_all_or_compensate(files, invocation_id, instance_id) do
    Enum.reduce_while(files, {:ok, %{}, []}, fn file, {:ok, refs, stored_ids} ->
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

          {:cont, {:ok, Map.put(refs, name, ref), [artifact.id | stored_ids]}}

        {:error, _reason} ->
          {:halt, {:error, stored_ids, name}}
      end
    end)
  end

  defp delete_artifacts(ids) do
    Enum.each(ids, fn artifact_id ->
      _ = Artifacts.delete_trusted(artifact_id)
    end)
  end
end

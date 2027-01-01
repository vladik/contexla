defmodule Contexla.Platform.Operations do
  @moduledoc """
  Authoritative invocation boundary for Application-declared Operations.

  UI, API, schedules, and future agents use this service so declaration,
  version, input, Tool, approval, and audit rules cannot be bypassed.
  """

  require Logger

  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Execution.Queue
  alias Contexla.Platform.Operations.{Runs, RerunWorker}
  alias Contexla.Applications.Sdk.Error
  alias Contexla.Applications.Sdk.Instance, as: SDKInstance
  alias Contexla.Platform.{Applications, Notifications, BundleRegistry, Webhooks}
  alias Contexla.Platform.Validators.JsonSchema

  @doc "Returns %{running: N, completed_24h: N, failed_24h: N} over the global run set."
  def status_summary, do: Runs.status_summary()

  @doc "Lists recent runs visible to the given ctx, optionally scoped to one instance."
  def list_recent(%UserContext{} = ctx, opts \\ []) do
    instances = Applications.list_instances(ctx)
    visible_ids = MapSet.new(instances, & &1.id)
    Runs.list_recent(visible_ids, opts)
  end

  @doc "Fetches a single Run by ID, returning it only if visible to the given ctx."
  def fetch_run(%UserContext{} = ctx, run_id) do
    instances = Applications.list_instances(ctx)
    visible_ids = MapSet.new(instances, & &1.id)

    case Runs.get_by_id(run_id) do
      nil ->
        {:error, :not_found}

      run ->
        if MapSet.member?(visible_ids, run.application_instance_id),
          do: {:ok, run},
          else: {:error, :not_found}
    end
  end

  @doc "Enqueues an async re-run of a previous operation via Oban, returning immediately."
  def enqueue_rerun(instance_id, operation_id, input, opts \\ []) when is_map(input) do
    args =
      %{
        "instance_id" => instance_id,
        "operation_id" => operation_id,
        "input" => input
      }
      |> maybe_put_arg("notification_group_id", opts[:notification_group_id])
      |> maybe_put_arg("max_concurrent", opts[:max_concurrent])

    RerunWorker.new(args)
    |> Queue.enqueue()
  end

  defp maybe_put_arg(map, _key, nil), do: map
  defp maybe_put_arg(map, key, value), do: Map.put(map, key, value)

  @doc "Invokes an operation on behalf of a system actor (no authenticated user)."
  def invoke_system(instance_id, operation_id, input, opts \\ []) when is_map(input) do
    notification_group_id = Keyword.get(opts, :notification_group_id)
    max_concurrent = Keyword.get(opts, :max_concurrent)
    triggers_operation_id = Keyword.get(opts, :triggers_operation_id)
    triggers_input_mapping = Keyword.get(opts, :triggers_input_mapping)

    with {:ok, instance} <- Applications.fetch_instance_by_id(instance_id),
         {:ok, {entry, definition}} <-
           BundleRegistry.fetch_application_entry(instance.application_id),
         operation when not is_nil(operation) <-
           Enum.find(definition.operations, &(&1.id == operation_id)),
         true <- function_exported?(entry, :execute_operation, 3),
         :ok <- JsonSchema.validate(input, operation.input_schema),
         :ok <- check_concurrency(instance_id, operation_id, max_concurrent),
         {:ok, run} <-
           start_system_run(instance, operation, input,
             notification_group_id: notification_group_id,
             triggers_operation_id: triggers_operation_id,
             triggers_input_mapping: triggers_input_mapping
           ) do
      execute(entry, operation, instance, nil, input, run)
    else
      nil -> {:error, :operation_not_declared}
      false -> {:error, :operation_not_executable}
      {:error, _reason} = error -> error
    end
  end

  def invoke(%UserContext{} = ctx, instance_id, operation_id, input, opts \\ [])
      when is_binary(operation_id) and is_map(input) do
    transport = Keyword.get(opts, :transport, :command)
    approved? = Keyword.get(opts, :approved, false)
    approver_id = Keyword.get(opts, :approver_id)

    with {:ok, instance} <- Applications.fetch_stored_instance(ctx, instance_id),
         :ok <- reject_archived(instance),
         {:ok, {entry, definition}} <-
           BundleRegistry.fetch_application_entry(instance.application_id),
         :ok <- verify_version(instance, definition, Keyword.get(opts, :expected_version)),
         operation when not is_nil(operation) <-
           Enum.find(definition.operations, &(&1.id == operation_id)),
         :ok <- allow_transport(operation, transport),
         true <- function_exported?(entry, :execute_operation, 3),
         :ok <- JsonSchema.validate(input, operation.input_schema),
         :ok <- require_approval(operation, approved?, definition.version),
         {:ok, run} <- start_run(ctx, instance, operation, input, approved?, approver_id) do
      execute(entry, operation, instance, ctx, input, run)
    else
      nil -> {:error, :operation_not_declared}
      false -> {:error, :operation_not_executable}
      {:error, _reason} = error -> error
    end
  end

  defp reject_archived(%{status: :archived}), do: {:error, :instance_archived}
  defp reject_archived(_instance), do: :ok

  defp verify_version(%{application_version: version}, %{version: version}, expected)
       when is_nil(expected) or expected == version,
       do: :ok

  defp verify_version(_instance, _definition, _expected),
    do: {:error, :application_version_changed}

  defp allow_transport(%{type: :query}, :read), do: :ok
  defp allow_transport(_operation, :command), do: :ok
  defp allow_transport(_operation, :read), do: {:error, :operation_requires_post}

  defp require_approval(%{requires_approval: true, id: id}, false, version),
    do: {:error, {:approval_required, id, version}}

  defp require_approval(_operation, _approved?, _version), do: :ok

  defp start_system_run(instance, operation, input, opts) do
    now = DateTime.utc_now(:second)

    attrs = %{
      application_instance_id: instance.id,
      invoked_by_user_id: nil,
      application_id: instance.application_id,
      application_version: instance.application_version,
      operation_id: operation.id,
      status: :running,
      approval_required: false,
      input: JsonSchema.audit_projection(input, operation.input_schema),
      notification_group_id: Keyword.get(opts, :notification_group_id),
      triggers_operation_id: Keyword.get(opts, :triggers_operation_id),
      triggers_input_mapping: Keyword.get(opts, :triggers_input_mapping),
      started_at: now
    }

    Runs.insert(attrs)
  end

  defp check_concurrency(_instance_id, _operation_id, nil), do: :ok

  defp check_concurrency(instance_id, operation_id, max_concurrent) do
    running = Runs.count_running(instance_id, operation_id)
    if running >= max_concurrent, do: {:error, :concurrency_limit}, else: :ok
  end

  defp start_run(ctx, instance, operation, input, approved?, approver_id) do
    now = DateTime.utc_now(:second)

    approved_by_user_id =
      if operation.requires_approval and approved?, do: approver_id || ctx.user.id, else: nil

    approved_at =
      if operation.requires_approval and approved?, do: now, else: nil

    attrs = %{
      application_instance_id: instance.id,
      invoked_by_user_id: ctx.user.id,
      approved_by_user_id: approved_by_user_id,
      application_id: instance.application_id,
      application_version: instance.application_version,
      operation_id: operation.id,
      status: :running,
      approval_required: operation.requires_approval,
      approved_at: approved_at,
      input: JsonSchema.audit_projection(input, operation.input_schema),
      started_at: now
    }

    Runs.insert(attrs)
  end

  defp execute(entry, operation, instance, ctx, input, run) do
    actor_id = if ctx, do: ctx.user.id, else: nil
    context = instance_context(instance, actor_id)

    result =
      try do
        entry.execute_operation(operation.id, context, input)
      rescue
        error -> {:raised, error, __STACKTRACE__}
      catch
        kind, reason -> {:caught, kind, reason}
      end

    completed_result = complete_result(result, run)

    if operation.type != :query do
      event_type =
        if match?({:error, _, _}, completed_result),
          do: "operation.failed",
          else: "operation.completed"

      Task.start(fn ->
        Webhooks.dispatch_event(instance.id, event_type, %{run_id: run.id})
      end)
    end

    completed_result
  end

  defp complete_result({:ok, result}, run) do
    completed = complete!(run, :succeeded, %{"type" => "result"}, nil, nil)
    {:ok, result, completed}
  end

  defp complete_result({:ok, result, metadata}, run) when is_list(metadata) do
    output = Map.merge(%{"type" => "result"}, Map.new(Keyword.get(metadata, :audit, [])))
    completed = complete!(run, :succeeded, output, nil, metadata[:run_id])
    {:ok, result, completed}
  end

  defp complete_result({:download, contents, options}, run)
       when is_binary(contents) and is_list(options) do
    output = %{
      "type" => "download",
      "filename" => options[:filename],
      "content_type" => options[:content_type]
    }

    completed = complete!(run, :succeeded, output, nil, options[:run_id])
    {:download, contents, Keyword.drop(options, [:run_id, :audit]), completed}
  end

  defp complete_result({:error, reason}, run) do
    completed = fail!(run, reason)
    {:error, reason, completed}
  end

  defp complete_result({:raised, error, stacktrace}, run) do
    {module, location} =
      case stacktrace do
        [{m, _, _, loc} | _] -> {m, loc}
        _ -> {nil, []}
      end

    Logger.error(
      "Application Operation failed run_id=#{run.id} " <>
        "exception=#{inspect(error.__struct__)} location=#{inspect({module, location})}"
    )

    completed = fail!(run, :operation_exception)
    {:error, :operation_failed, completed}
  end

  defp complete_result({:caught, kind, reason}, run) do
    Logger.error("Application Operation failed run_id=#{run.id} kind=#{kind}")

    _ = reason

    completed = fail!(run, :operation_exception)
    {:error, :operation_failed, completed}
  end

  defp complete_result(_unexpected, run) do
    completed = fail!(run, :invalid_operation_result)
    {:error, :invalid_operation_result, completed}
  end

  defp fail!(run, reason) do
    complete!(run, :failed, nil, Error.map(reason), nil)
  end

  defp complete!(run, status, output, error, run_id) do
    completed =
      Runs.update!(run, %{
        status: status,
        output: output,
        error: error,
        run_id: run_id,
        completed_at: DateTime.utc_now(:second)
      })

    instance_id = completed.application_instance_id

    Phoenix.PubSub.broadcast(
      Contexla.PubSub,
      "activity:instance:#{instance_id}",
      {:invocation_completed, completed}
    )

    Phoenix.PubSub.broadcast(
      Contexla.PubSub,
      "activity:platform",
      {:invocation_completed, completed}
    )

    if completed.notification_group_id do
      subject = "Operation #{status}: #{completed.operation_id}"
      body = "Run #{completed.id} completed with status #{status}."

      Task.start(fn ->
        Notifications.notify(completed.notification_group_id, subject, body, %{
          run_id: completed.id
        })
      end)
    end

    if status == :succeeded and completed.triggers_operation_id do
      mapping = completed.triggers_input_mapping || %{}
      downstream_input = apply_input_mapping(output || %{}, mapping)

      Task.start(fn ->
        enqueue_rerun(instance_id, completed.triggers_operation_id, downstream_input)
      end)
    end

    completed
  end

  defp apply_input_mapping(output, mapping) when map_size(mapping) == 0, do: output

  defp apply_input_mapping(output, mapping) do
    Map.new(mapping, fn {target_key, source_key} ->
      {target_key, Map.get(output, source_key)}
    end)
  end

  defp instance_context(instance, actor_id) do
    %SDKInstance{
      id: instance.id,
      application_id: instance.application_id,
      application_version: instance.application_version,
      name: instance.name,
      description: instance.description,
      status: instance.status,
      config: instance.config,
      actor_id: actor_id
    }
  end
end

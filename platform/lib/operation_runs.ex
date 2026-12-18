defmodule Contexla.Platform.OperationRuns do
  @moduledoc """
  Authoritative invocation boundary for Application-declared Operations.

  UI, API, schedules, and future agents use this service so declaration,
  version, input, Tool, approval, and audit rules cannot be bypassed.
  """

  require Logger

  import Ecto.Query, warn: false

  alias Contexla.Platform.Accounts.Scope
  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.OperationRuns.{RerunWorker, Run}
  alias Contexla.Applications.Sdk.Error
  alias Contexla.Applications.Sdk.Instance, as: SDKInstance
  alias Contexla.Platform.{Applications, Notifications, Repo}
  alias Contexla.Platform.Packages.Registry
  alias Contexla.Platform.JsonSchema

  @doc "Lists recent runs visible to the given scope, optionally scoped to one instance."
  def list_recent(%Scope{} = scope, opts \\ []) do
    instance_id = Keyword.get(opts, :instance_id)
    limit = Keyword.get(opts, :limit, 20)
    filter_status = Keyword.get(opts, :status)
    before_started_at = Keyword.get(opts, :before_started_at)
    before_id = Keyword.get(opts, :before_id)

    instances = Applications.list_instances(scope)
    visible_ids = MapSet.new(instances, & &1.id)

    base =
      Run
      |> order_by([run], [desc: run.started_at, desc: run.id])
      |> limit(^(limit + 1))
      |> preload(:application_instance)

    base =
      if instance_id && MapSet.member?(visible_ids, instance_id) do
        where(base, [run], run.application_instance_id == ^instance_id)
      else
        where(base, [run], run.application_instance_id in ^MapSet.to_list(visible_ids))
      end

    base =
      if filter_status do
        where(base, [run], run.status == ^filter_status)
      else
        base
      end

    base =
      if before_started_at && before_id do
        where(
          base,
          [run],
          run.started_at < ^before_started_at or
            (run.started_at == ^before_started_at and run.id < ^before_id)
        )
      else
        base
      end

    rows = Repo.all(base)
    has_more = length(rows) > limit
    {Enum.take(rows, limit), has_more}
  end

  @doc "Fetches a single Run by ID, returning it only if visible to the given scope."
  def fetch_run(%Scope{} = scope, run_id) do
    instances = Applications.list_instances(scope)
    visible_ids = MapSet.new(instances, & &1.id)

    case Repo.get(Run, run_id) do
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

  @doc """
  Invokes an operation on behalf of a system actor (no authenticated user).

  Used by webhook dispatch and scheduled operations. The run is created with
  `invoked_by_user_id: nil`. All other validation and execution rules apply.
  """
  def invoke_system(instance_id, operation_id, input, opts \\ []) when is_map(input) do
    notification_group_id = Keyword.get(opts, :notification_group_id)
    max_concurrent = Keyword.get(opts, :max_concurrent)
    triggers_operation_id = Keyword.get(opts, :triggers_operation_id)
    triggers_input_mapping = Keyword.get(opts, :triggers_input_mapping)

    with {:ok, instance} <- Applications.fetch_instance_by_id(instance_id),
         {:ok, {entry, definition}} <- Registry.fetch_application_entry(instance.application_id),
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

  def invoke(%Scope{} = scope, instance_id, operation_id, input, opts \\ [])
      when is_binary(operation_id) and is_map(input) do
    transport = Keyword.get(opts, :transport, :command)
    approved? = Keyword.get(opts, :approved, false)

    with {:ok, instance} <- Applications.fetch_instance(scope, instance_id),
         {:ok, {entry, definition}} <- Registry.fetch_application_entry(instance.application_id),
         operation when not is_nil(operation) <-
           Enum.find(definition.operations, &(&1.id == operation_id)),
         :ok <- allow_transport(operation, transport),
         true <- function_exported?(entry, :execute_operation, 3),
         :ok <- JsonSchema.validate(input, operation.input_schema),
         :ok <- require_approval(operation, approved?),
         {:ok, run} <- start_run(scope, instance, operation, input, approved?) do
      execute(entry, operation, instance, scope, input, run)
    else
      nil -> {:error, :operation_not_declared}
      false -> {:error, :operation_not_executable}
      {:error, _reason} = error -> error
    end
  end

  defp allow_transport(%{type: :query}, :read), do: :ok
  defp allow_transport(_operation, :command), do: :ok
  defp allow_transport(_operation, :read), do: {:error, :operation_requires_post}

  defp require_approval(%{requires_approval: true, id: id}, false),
    do: {:error, {:approval_required, id}}

  defp require_approval(_operation, _approved?), do: :ok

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

    %Run{}
    |> Run.start_changeset(attrs)
    |> Repo.insert()
  end

  defp check_concurrency(_instance_id, _operation_id, nil), do: :ok

  defp check_concurrency(instance_id, operation_id, max_concurrent) do
    running =
      Run
      |> where(
        [r],
        r.application_instance_id == ^instance_id and r.operation_id == ^operation_id and
          r.status == :running
      )
      |> Repo.aggregate(:count)

    if running >= max_concurrent, do: {:error, :concurrency_limit}, else: :ok
  end

  defp start_run(scope, instance, operation, input, approved?) do
    now = DateTime.utc_now(:second)

    approved_by_user_id =
      if operation.requires_approval and approved?, do: scope.user.id, else: nil

    approved_at =
      if operation.requires_approval and approved?, do: now, else: nil

    attrs = %{
      application_instance_id: instance.id,
      invoked_by_user_id: scope.user.id,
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

    %Run{}
    |> Run.start_changeset(attrs)
    |> Repo.insert()
  end

  defp execute(entry, operation, instance, scope, input, run) do
    actor_id = if scope, do: scope.user.id, else: nil
    context = instance_context(instance, actor_id)

    result =
      try do
        entry.execute_operation(operation.id, context, input)
      rescue
        error -> {:raised, error, __STACKTRACE__}
      catch
        kind, reason -> {:caught, kind, reason}
      end

    complete_result(result, run)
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
    {module, _function, _arity, location} = List.first(stacktrace)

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
      run
      |> Run.complete_changeset(%{
        status: status,
        output: output,
        error: error,
        run_id: run_id,
        completed_at: DateTime.utc_now(:second)
      })
      |> Repo.update!()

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
      Task.start(fn -> Notifications.notify(completed.notification_group_id, subject, body, %{run_id: completed.id}) end)
    end

    if status == :succeeded and completed.triggers_operation_id do
      mapping = completed.triggers_input_mapping || %{}
      downstream_input = apply_input_mapping(output || %{}, mapping)
      Task.start(fn -> enqueue_rerun(instance_id, completed.triggers_operation_id, downstream_input) end)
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

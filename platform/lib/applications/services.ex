defmodule Contexla.Platform.Applications.Services do
  @moduledoc "Platform services exposed to trusted Applications through the SDK."

  @behaviour Contexla.Applications.Sdk.PlatformServices

  alias Contexla.Platform.Identity.{UserContext, User}

  alias Contexla.Platform.{
    AuditLog,
    Artifacts,
    Connections,
    Notifications,
    Operations,
    Applications,
    BundleRegistry,
    Repo
  }

  alias Contexla.Platform.Applications.InstanceConnections

  alias Contexla.Platform.Execution.Queue
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Scheduling

  def create_instance(actor_id, attrs) do
    with {:ok, ctx} <- ctx(actor_id), do: Applications.create_instance(ctx, attrs)
  end

  def get_instance(actor_id, id) do
    with {:ok, ctx} <- ctx(actor_id), do: Applications.fetch_instance(ctx, id)
  end

  def update_instance_config(actor_id, id, config) do
    with {:ok, ctx} <- ctx(actor_id), do: Applications.update_instance_config(ctx, id, config)
  end

  def invoke_operation(actor_id, instance_id, operation_id, input, options \\ []) do
    with {:ok, ctx} <- ctx(actor_id) do
      Operations.invoke(ctx, instance_id, operation_id, input, options)
    end
  end

  def enqueue(worker, args, options) when is_atom(worker) and is_map(args) and is_list(options) do
    worker.new(args, options) |> Queue.enqueue()
  end

  def workflow_start(type, opts) do
    alias Contexla.Platform.Execution.Workflows
    Workflows.start_run(type, opts)
  end

  def workflow_fan_out(run_id, jobs) do
    alias Contexla.Platform.Execution.Workflows
    Workflows.fan_out(run_id, jobs)
  end

  def workflow_step_done(run_id) do
    alias Contexla.Platform.Execution.Workflows
    Workflows.step_completed(run_id)
  end

  def workflow_step_failed(run_id, reason) do
    alias Contexla.Platform.Execution.Workflows
    Workflows.step_failed(run_id, reason)
  end

  def list_connections do
    Connections.list_connections()
    |> Enum.map(fn conn -> %{id: conn.id, name: conn.name, connector_key: conn.connector_key} end)
  end

  def connection_health(connection_id) do
    alias Contexla.Platform.Connections.Gateway
    Gateway.connection_health(connection_id)
  end

  def connection_write(connection_id, path_template, params, actor_id \\ nil, instance_id \\ nil) do
    alias Contexla.Platform.Connections.Gateway

    with :ok <- verify_actor_context(actor_id, instance_id),
         {:ok, connection} <- fetch_connection_for_instance(connection_id, instance_id) do
      resource = build_gateway_endpoint(connection, path_template, nil)
      method = Map.get(params, :method, Map.get(params, "method", :post))

      payload =
        Map.get(
          params,
          :payload,
          Map.get(params, "payload", Map.get(params, :body, Map.get(params, "body", %{})))
        )

      Gateway.write(%{resource: resource, method: method, payload: payload}, connection)
    end
  end

  def connection_read(
        connection_id,
        path_template,
        entity_ref,
        actor_id \\ nil,
        instance_id \\ nil
      ) do
    alias Contexla.Platform.Connections.Gateway

    with :ok <- verify_actor_context(actor_id, instance_id),
         {:ok, connection} <- fetch_connection_for_instance(connection_id, instance_id) do
      resource = build_gateway_endpoint(connection, path_template, entity_ref)
      Gateway.read(%{resource: resource, ref: entity_ref, options: %{}}, connection)
    end
  end

  def connection_read_all(connection_id, path_template, opts, actor_id \\ nil, instance_id \\ nil) do
    alias Contexla.Platform.Connections.Gateway

    with :ok <- verify_actor_context(actor_id, instance_id),
         {:ok, connection} <- fetch_connection_for_instance(connection_id, instance_id) do
      resource = build_gateway_endpoint(connection, path_template, nil)
      Gateway.read_all(%{resource: resource, options: %{}}, connection, opts)
    end
  end

  @web_browser_tool_id "com.contexla.tool.web-browser"
  @auth_header_names ~w[authorization proxy-authorization x-api-key x-auth-token]

  def request_tool(actor_id, instance_id, tool_id, tool_version, input, opts \\ []) do
    alias Contexla.Platform.Tools
    alias Contexla.Platform.Tools.DispatchWorker

    location = Keyword.get(opts, :location)
    queue_timeout_seconds = Keyword.get(opts, :queue_timeout_seconds)

    with :ok <- verify_actor_context(actor_id, instance_id),
         :ok <- validate_tool_input(tool_id, input),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         :ok <- check_tool_version(definition, tool_version),
         :ok <- check_location(location, tool_id),
         {:ok, inv} <-
           Tools.create(%{
             tool_id: tool_id,
             tool_version: tool_version,
             actor_user_id: actor_id,
             application_instance_id: instance_id,
             input: input,
             queue_timeout_seconds: queue_timeout_seconds
           }) do
      queue = location_queue(definition.queue_name, location)

      DispatchWorker.new(
        %{"invocation_id" => inv.id, "tool_id" => tool_id, "instance_id" => instance_id},
        queue: queue,
        max_attempts: definition.max_attempts || 3
      )
      |> Queue.enqueue()

      {:ok, inv}
    end
  end

  def get_tool_invocation(actor_id, instance_id, invocation_id) do
    alias Contexla.Platform.Tools

    with :ok <- verify_actor_context(actor_id, instance_id),
         {:ok, inv} <- Tools.fetch_by_id(invocation_id) do
      if inv.application_instance_id == instance_id do
        {:ok, inv}
      else
        {:error, :not_found}
      end
    end
  end

  def create_schedule(actor_id, instance_id, attrs) do
    with {:ok, ctx} <- ctx(actor_id), do: Scheduling.create_operation(ctx, instance_id, attrs)
  end

  def list_schedules(instance_id, nil), do: Scheduling.list_operations(instance_id)

  def list_schedules(instance_id, resource_id),
    do: Scheduling.list_operations_for_resource(instance_id, resource_id)

  def update_schedule(actor_id, instance_id, schedule_id, attrs) do
    with {:ok, ctx} <- ctx(actor_id),
         do: Scheduling.update_operation(ctx, schedule_id, instance_id, attrs)
  end

  def delete_schedule(actor_id, instance_id, schedule_id) do
    with {:ok, ctx} <- ctx(actor_id),
         do: Scheduling.delete_operation(ctx, schedule_id, instance_id)
  end

  def create_maintenance_window(actor_id, instance_id, resource_id, attrs) do
    with {:ok, ctx} <- ctx(actor_id),
         do:
           Scheduling.create_maintenance_window(
             ctx,
             instance_id,
             Map.put(attrs, :resource_id, resource_id)
           )
  end

  def list_maintenance_windows(instance_id, resource_id) do
    Scheduling.list_maintenance_windows_for_resource(instance_id, resource_id)
  end

  def delete_maintenance_window(actor_id, instance_id, window_id) do
    with {:ok, ctx} <- ctx(actor_id),
         do: Scheduling.delete_maintenance_window(ctx, window_id, instance_id)
  end

  def in_maintenance?(instance_id, resource_id) do
    Scheduling.in_maintenance?(instance_id, resource_id)
  end

  def record_audit_event(actor_id, instance_id, attrs) do
    with {:ok, ctx} <- ctx(actor_id) do
      AuditLog.record(ctx, %{
        action: attrs[:action] || attrs["action"],
        resource_type: attrs[:resource_type] || attrs["resource_type"],
        resource_id: attrs[:resource_id] || attrs["resource_id"],
        metadata: attrs[:metadata] || attrs["metadata"] || %{},
        application_instance_id: instance_id
      })
    end
  end

  def notify(group_id, subject, body, metadata) do
    Notifications.notify(group_id, subject, body, metadata)
  end

  defdelegate notification_assignment(instance, source), to: Notifications
  defdelegate put_notification_assignment(instance, source, attrs), to: Notifications
  defdelegate deactivate_notification_resource(instance, source), to: Notifications
  defdelegate reactivate_notification_resource(instance, source), to: Notifications
  defdelegate retire_notification_resource(instance, source), to: Notifications
  defdelegate publish_notification_event(instance, source, event), to: Notifications
  defdelegate report_notification_condition(instance, source, report), to: Notifications
  defdelegate capture_notification_routing(instance, source), to: Notifications

  def list_connection_events(connection_id, opts) do
    ConnectionEvents.list_for_connection(connection_id, opts)
  end

  def connection_summary(connection_id) do
    ConnectionEvents.connection_summary(connection_id)
  end

  def connector_schema(connection_id) do
    with {:ok, connection} <- fetch_connection(connection_id),
         {:ok, definition} <- BundleRegistry.fetch_connector(connection.connector_key) do
      module = definition.entry_module

      if function_exported?(module, :discover_schema, 1) do
        module.discover_schema(connection.settings || %{})
      else
        :not_supported
      end
    else
      {:error, :connection_not_found} = e -> e
      {:error, :not_found} -> {:error, :connector_not_installed}
      error -> error
    end
  end

  def broadcast(topic, message) do
    Phoenix.PubSub.broadcast(Contexla.PubSub, topic, message)
  end

  def subscribe(topic) do
    Phoenix.PubSub.subscribe(Contexla.PubSub, topic)
  end

  def topology do
    Contexla.Platform.Topology.current()
  end

  def run_intelligence(messages, opts) do
    alias Contexla.Platform.Intelligence.Runner
    Runner.run(messages, opts)
  end

  def list_available_locations(tool_id) do
    BundleRegistry.available_locations_for_tool(tool_id)
  end

  def get_artifact(_actor_id, nil, _artifact_id), do: {:error, :instance_id_required}

  def get_artifact(actor_id, instance_id, artifact_id) do
    with {:ok, ctx} <- ctx(actor_id) do
      case Artifacts.get(ctx, artifact_id) do
        {:ok, artifact} when artifact.application_instance_id == instance_id ->
          {:ok, to_artifact_map(artifact)}

        {:ok, _} ->
          {:error, :not_found}

        {:error, _} = err ->
          err
      end
    end
  end

  def list_artifacts(_actor_id, nil, _resource_type, _resource_id),
    do: {:error, :instance_id_required}

  def list_artifacts(actor_id, instance_id, resource_type, resource_id) do
    with {:ok, ctx} <- ctx(actor_id),
         {:ok, artifacts} <- Artifacts.list_for_resource(ctx, resource_type, resource_id) do
      scoped = Enum.filter(artifacts, &(&1.application_instance_id == instance_id))
      {:ok, Enum.map(scoped, &to_artifact_map/1)}
    end
  end

  def download_artifact(_actor_id, nil, _artifact_id), do: {:error, :instance_id_required}

  def download_artifact(actor_id, instance_id, artifact_id) do
    with {:ok, ctx} <- ctx(actor_id) do
      case Artifacts.get(ctx, artifact_id) do
        {:ok, artifact} when artifact.application_instance_id == instance_id ->
          case Artifacts.download(ctx, artifact_id) do
            {:ok, bytes, downloaded} -> {:ok, bytes, to_artifact_map(downloaded)}
            error -> error
          end

        {:ok, _} ->
          {:error, :not_found}

        {:error, _} = err ->
          err
      end
    end
  end

  def store_artifact(_actor_id, nil, _resource_type, _resource_id, _attrs),
    do: {:error, :instance_id_required}

  def store_artifact(actor_id, instance_id, resource_type, resource_id, attrs) do
    with {:ok, ctx} <- ctx(actor_id),
         {:ok, instance} <- Applications.fetch_instance(ctx, instance_id),
         :ok <- verify_resource_type_namespace(resource_type, instance.application_id) do
      attrs_with_instance = Map.put(attrs, :instance_id, instance_id)

      case Artifacts.create(ctx, resource_type, resource_id, attrs_with_instance) do
        {:ok, artifact} -> {:ok, to_artifact_map(artifact)}
        error -> error
      end
    end
  end

  defp to_artifact_map(artifact) do
    %{
      id: artifact.id,
      filename: artifact.filename,
      content_type: artifact.content_type,
      size_bytes: artifact.size_bytes,
      sha256: artifact.sha256,
      resource_type: artifact.resource_type,
      resource_id: artifact.resource_id,
      application_instance_id: artifact.application_instance_id,
      inserted_at: artifact.inserted_at
    }
  end

  defp build_gateway_endpoint(connection, path_template, entity_ref) do
    [
      String.trim_trailing(connection.settings["endpoint"] || "", "/"),
      String.trim_leading(path_template || "", "/")
    ]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("/")
    |> then(fn u -> if entity_ref, do: String.replace(u, ":ref", entity_ref), else: u end)
  end

  # Rejects tool input that is known to be insecure before persisting the invocation.
  # For the web-browser tool:
  #   - direct auth field submission is not permitted — authentication must be configured
  #     via an identity profile and injected by DispatchWorker.
  #   - raw authentication headers in params.headers are not permitted regardless of whether
  #     params.auth is present, so credentials never reach the invocations table in plain text.
  defp validate_tool_input(@web_browser_tool_id, input) when is_map(input) do
    cond do
      Map.has_key?(input, "auth") ->
        {:error, :direct_auth_not_permitted}

      has_raw_auth_headers?(Map.get(input, "headers")) ->
        {:error, :raw_auth_headers_not_permitted}

      true ->
        :ok
    end
  end

  defp validate_tool_input(_tool_id, _input), do: :ok

  defp has_raw_auth_headers?(nil), do: false

  defp has_raw_auth_headers?(headers) when is_map(headers) do
    Enum.any?(headers, fn {k, _} -> String.downcase(to_string(k)) in @auth_header_names end)
  end

  defp has_raw_auth_headers?(_), do: false

  defp check_tool_version(definition, requested_version) do
    if definition.version == requested_version do
      :ok
    else
      {:error, {:version_mismatch, definition.version, requested_version}}
    end
  end

  defp check_location(nil, _tool_id), do: :ok

  defp check_location(location, tool_id) do
    available = BundleRegistry.available_locations_for_tool(tool_id)
    if location in available, do: :ok, else: {:error, :location_unavailable}
  end

  defp location_queue(base, nil), do: base
  defp location_queue(base, location), do: :"#{base}_#{location}"

  defp fetch_connection(id) do
    case Connections.fetch_connection(id) do
      {:ok, _} = ok -> ok
      {:error, :not_found} -> {:error, :connection_not_found}
    end
  end

  # When called from an Instance context, the Instance must have an explicit
  # assignment for the Connection before dispatching to the Gateway.
  # System/background calls (nil instance_id) bypass this check.
  defp fetch_connection_for_instance(connection_id, nil) do
    fetch_connection(connection_id)
  end

  defp fetch_connection_for_instance(connection_id, instance_id) do
    if InstanceConnections.assigned?(instance_id, connection_id) do
      fetch_connection(connection_id)
    else
      {:error, :connection_not_assigned}
    end
  end

  defp verify_resource_type_namespace(resource_type, application_id) do
    if String.starts_with?(resource_type, application_id <> "/"),
      do: :ok,
      else: {:error, :resource_type_not_in_namespace}
  end

  # Verifies actor and instance both exist when provided, and that the actor
  # is a member of the instance when both are supplied. nil means system/background.
  defp verify_actor_context(nil, nil), do: :ok

  defp verify_actor_context(nil, instance_id) when is_binary(instance_id) do
    case Applications.fetch_instance_by_id(instance_id) do
      {:ok, _} -> :ok
      {:error, _} -> {:error, :instance_not_found}
    end
  end

  defp verify_actor_context(actor_id, instance_id) when is_binary(actor_id) do
    case Repo.get(User, actor_id) do
      nil ->
        {:error, :actor_not_found}

      %User{deactivated_at: da} when not is_nil(da) ->
        {:error, :actor_deactivated}

      user ->
        if is_binary(instance_id) do
          ctx = UserContext.for_user(user)

          case Applications.fetch_instance(ctx, instance_id) do
            {:ok, _} -> :ok
            {:error, _} -> {:error, :instance_access_denied}
          end
        else
          :ok
        end
    end
  end

  defp ctx(actor_id) do
    case Repo.get(User, actor_id) do
      nil -> {:error, :actor_not_found}
      %User{deactivated_at: da} when not is_nil(da) -> {:error, :actor_deactivated}
      user -> {:ok, UserContext.for_user(user)}
    end
  end
end

defmodule Contexla.Platform.Applications.Services do
  @moduledoc "Platform services exposed to trusted Applications through the SDK."

  @behaviour Contexla.Applications.Sdk.PlatformServices

  alias Contexla.Platform.Identity.{UserContext, User}

  alias Contexla.Platform.{
    AuditLog,
    Connections,
    Notifications,
    Operations,
    Applications,
    BundleRegistry,
    Repo
  }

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

  def connection_write(connection_id, path_template, params) do
    alias Contexla.Platform.Connections.Gateway

    with {:ok, connection} <- fetch_connection(connection_id) do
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

  def connection_read(connection_id, path_template, entity_ref) do
    alias Contexla.Platform.Connections.Gateway

    with {:ok, connection} <- fetch_connection(connection_id) do
      resource = build_gateway_endpoint(connection, path_template, entity_ref)
      Gateway.read(%{resource: resource, ref: entity_ref, options: %{}}, connection)
    end
  end

  def connection_read_all(connection_id, path_template, opts) do
    alias Contexla.Platform.Connections.Gateway

    with {:ok, connection} <- fetch_connection(connection_id) do
      resource = build_gateway_endpoint(connection, path_template, nil)
      Gateway.read_all(%{resource: resource, options: %{}}, connection, opts)
    end
  end

  def request_tool(actor_id, instance_id, tool_id, tool_version, input, opts \\ []) do
    alias Contexla.Platform.Tools
    alias Contexla.Platform.Tools.DispatchWorker

    location = Keyword.get(opts, :location)

    with {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         :ok <- check_tool_version(definition, tool_version),
         :ok <- check_location(location, definition.queue_name),
         {:ok, inv} <-
           Tools.create(%{
             tool_id: tool_id,
             tool_version: tool_version,
             actor_user_id: actor_id,
             application_instance_id: instance_id,
             input: input
           }) do
      queue = location_queue(definition.queue_name, location)

      DispatchWorker.new(
        %{"invocation_id" => inv.id, "tool_id" => tool_id},
        queue: queue,
        max_attempts: definition.max_attempts || 3
      )
      |> Queue.enqueue()

      {:ok, inv}
    end
  end

  def get_tool_invocation(_actor_id, _instance_id, invocation_id) do
    alias Contexla.Platform.Tools
    Tools.fetch_by_id(invocation_id)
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
      do: Scheduling.create_maintenance_window(ctx, instance_id, Map.put(attrs, :resource_id, resource_id))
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

  def list_identity_profiles(instance_id) do
    alias Contexla.Platform.Execution.Profiles.Identities
    Identities.list(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, mode: &1.mode, config: &1.config})
  end

  def get_identity_profile(_instance_id, identity_id) do
    alias Contexla.Platform.Execution.Profiles.Identities
    case Identities.get(identity_id) do
      {:ok, p} -> {:ok, %{id: p.id, name: p.name, mode: p.mode, config: p.config}}
      {:error, :not_found} = err -> err
    end
  end

  def list_session_profiles(instance_id) do
    alias Contexla.Platform.Execution.Profiles.Sessions
    Sessions.list(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, identity_id: &1.identity_id,
                   browser_scenario_id: &1.browser_scenario_id, config: &1.config})
  end

  def get_session_profile(_instance_id, session_id) do
    alias Contexla.Platform.Execution.Profiles.Sessions
    case Sessions.get(session_id) do
      {:ok, s} ->
        {:ok, %{id: s.id, name: s.name, identity_id: s.identity_id,
                browser_scenario_id: s.browser_scenario_id, config: s.config}}
      {:error, :not_found} = err -> err
    end
  end

  def list_browser_scenarios(instance_id) do
    alias Contexla.Platform.Execution.Scenarios.Browsers
    Browsers.list(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, description: &1.description,
                   steps: &1.steps, variables: &1.variables, version: &1.version})
  end

  def get_browser_scenario(instance_id, scenario_id) do
    alias Contexla.Platform.Execution.Scenarios.Browsers
    case Browsers.get(instance_id, scenario_id) do
      {:ok, s} ->
        {:ok, %{id: s.id, name: s.name, description: s.description,
                steps: s.steps, variables: s.variables, version: s.version}}
      {:error, :not_found} = err -> err
    end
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

  defp check_tool_version(definition, requested_version) do
    if definition.version == requested_version do
      :ok
    else
      {:error, {:version_mismatch, definition.version, requested_version}}
    end
  end

  defp check_location(nil, _base_queue), do: :ok

  defp check_location(location, base_queue) do
    target = to_string(:"#{base_queue}_#{location}")

    active =
      case Oban.check_all_queues() do
        queues when is_list(queues) -> Enum.any?(queues, fn q -> to_string(q.queue) == target end)
        _ -> false
      end

    if active, do: :ok, else: {:error, :location_unavailable}
  end

  defp location_queue(base, nil), do: base
  defp location_queue(base, location), do: :"#{base}_#{location}"

  defp fetch_connection(id) do
    case Connections.fetch_connection(id) do
      {:ok, _} = ok -> ok
      {:error, :not_found} -> {:error, :connection_not_found}
    end
  end

  defp ctx(actor_id) do
    case Repo.get(User, actor_id) do
      nil -> {:error, :actor_not_found}
      user -> {:ok, UserContext.for_user(user)}
    end
  end
end

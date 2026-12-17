defmodule Contexla.Platform.ApplicationServices do
  @moduledoc "Platform services exposed to trusted Applications through the SDK."

  @behaviour Contexla.Applications.Sdk.PlatformServices

  alias Contexla.Platform.Accounts.{Scope, User}

  alias Contexla.Platform.{
    AuditLog,
    Connections,
    Notifications,
    OperationRuns,
    Applications,
    Artifacts,
    Repo
  }

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Scheduling.{Maintenance, Operations}

  def create_instance(actor_id, attrs), do: Applications.create_instance(scope!(actor_id), attrs)
  def get_instance(actor_id, id), do: Applications.fetch_instance(scope!(actor_id), id)

  def update_instance_config(actor_id, id, config),
    do: Applications.update_instance_config(scope!(actor_id), id, config)

  def get_artifact(actor_id, id), do: Artifacts.fetch(scope!(actor_id), id)

  def list_artifacts(actor_id, instance_id),
    do: Artifacts.list_for_instance(scope!(actor_id), instance_id)

  def artifact_path(artifact), do: Artifacts.local_path(artifact)

  def invoke_operation(actor_id, instance_id, operation_id, input, options \\ []) do
    OperationRuns.invoke(
      scope!(actor_id),
      instance_id,
      operation_id,
      input,
      options
    )
  end

  def enqueue(worker, args, options) when is_atom(worker) and is_map(args) and is_list(options) do
    worker.new(args, options) |> Queue.enqueue()
  end

  def list_connections do
    alias Contexla.Platform.Connections
    Connections.list_connections()
    |> Enum.map(fn conn -> %{id: conn.id, name: conn.name, connector_key: conn.connector_key} end)
  end

  def connection_health(connection_id) do
    alias Contexla.Platform.Connections.Gateway
    Gateway.connection_health(connection_id)
  end

  def import_source(actor_id, instance_id, contract, path, opts) do
    scope = scope!(actor_id)

    with {:ok, instance} <- Applications.fetch_instance_by_id(instance_id),
         {:ok, contents} <- File.read(path) do
      sha256 = :crypto.hash(:sha256, contents) |> Base.encode16(case: :lower)
      byte_size_val = byte_size(contents)
      validation = %{sha256: sha256, byte_size: byte_size_val, source_type: "file"}

      attrs = %{
        kind: "source_snapshot",
        filename: Keyword.get(opts, :filename, Path.basename(path)),
        metadata: %{"adapter_contract" => contract}
      }

      Artifacts.store_validated_source(scope, instance, path, validation, attrs)
    end
  end

  def gateway_write(connection_id, path_template, params) do
    alias Contexla.Platform.Connections
    alias Contexla.Platform.Connections.Gateway

    connection = Connections.get_connection!(connection_id)
    endpoint = build_gateway_endpoint(connection, path_template, nil)
    method = Map.get(params, :method, Map.get(params, "method", :post))
    payload = Map.get(params, :payload, Map.get(params, "payload", Map.get(params, :body, Map.get(params, "body", %{}))))
    Gateway.write(%{endpoint: endpoint, method: method, payload: payload}, connection)
  end

  def gateway_read(connection_id, path_template, entity_ref) do
    alias Contexla.Platform.Connections
    alias Contexla.Platform.Connections.Gateway

    connection = Connections.get_connection!(connection_id)
    endpoint = build_gateway_endpoint(connection, path_template, entity_ref)
    Gateway.read(%{endpoint: endpoint, ref: entity_ref, options: %{}}, connection)
  end

  def gateway_read_all(connection_id, path_template, opts) do
    alias Contexla.Platform.Connections
    alias Contexla.Platform.Connections.Gateway

    connection = Connections.get_connection!(connection_id)
    endpoint = build_gateway_endpoint(connection, path_template, nil)
    Gateway.read_all(%{endpoint: endpoint, options: %{}}, connection, opts)
  end

  def request_tool(actor_id, instance_id, tool_id, tool_version, input, opts \\ []) do
    alias Contexla.Platform.Packages.Registry
    alias Contexla.Platform.ToolInvocations
    alias Contexla.Platform.ToolInvocations.ToolDispatchWorker

    location = Keyword.get(opts, :location)

    with {:ok, definition} <- Registry.fetch_tool(tool_id),
         :ok <- check_tool_version(definition, tool_version),
         :ok <- check_location(location, definition.queue_name),
         {:ok, inv} <-
           ToolInvocations.create(%{
             tool_id: tool_id,
             tool_version: tool_version,
             actor_user_id: actor_id,
             application_instance_id: instance_id,
             input: input
           }) do
      queue = location_queue(definition.queue_name, location)

      ToolDispatchWorker.new(
        %{"invocation_id" => inv.id, "tool_id" => tool_id},
        queue: queue,
        max_attempts: definition.max_attempts || 3
      )
      |> Queue.enqueue()

      {:ok, inv}
    end
  end

  def get_tool_invocation(_actor_id, _instance_id, invocation_id) do
    alias Contexla.Platform.ToolInvocations
    ToolInvocations.fetch_by_id(invocation_id)
  end

  def create_schedule(actor_id, instance_id, attrs) do
    Operations.create(scope!(actor_id), instance_id, attrs)
  end

  def list_schedules(instance_id, nil), do: Operations.list_for_instance(instance_id)
  def list_schedules(instance_id, resource_id), do: Operations.list_for_resource(instance_id, resource_id)

  def update_schedule(actor_id, instance_id, schedule_id, attrs) do
    Operations.update(scope!(actor_id), schedule_id, instance_id, attrs)
  end

  def delete_schedule(actor_id, instance_id, schedule_id) do
    Operations.delete(scope!(actor_id), schedule_id, instance_id)
  end

  def create_maintenance_window(actor_id, instance_id, resource_id, attrs) do
    Maintenance.create(scope!(actor_id), instance_id, Map.put(attrs, :resource_id, resource_id))
  end

  def list_maintenance_windows(instance_id, resource_id) do
    Maintenance.list_for_resource(instance_id, resource_id)
  end

  def delete_maintenance_window(actor_id, instance_id, window_id) do
    Maintenance.delete(scope!(actor_id), window_id, instance_id)
  end

  def in_maintenance?(instance_id, resource_id) do
    Maintenance.in_maintenance?(instance_id, resource_id)
  end

  def record_audit_event(actor_id, instance_id, attrs) do
    AuditLog.record(scope!(actor_id), %{
      action: attrs[:action] || attrs["action"],
      resource_type: attrs[:resource_type] || attrs["resource_type"],
      resource_id: attrs[:resource_id] || attrs["resource_id"],
      metadata: attrs[:metadata] || attrs["metadata"] || %{},
      application_instance_id: instance_id
    })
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
    alias Contexla.Platform.Packages.Registry

    with {:ok, connection} <- Connections.fetch_connection(connection_id),
         {:ok, definition} <- Registry.fetch_connector(connection.connector_key) do
      module = definition.entry_module

      if function_exported?(module, :discover_schema, 1) do
        module.discover_schema(connection.settings || %{})
      else
        :not_supported
      end
    else
      _ -> {:error, :connection_not_found}
    end
  end

  def broadcast(topic, message) do
    Phoenix.PubSub.broadcast(Contexla.PubSub, topic, message)
  end

  def subscribe(topic) do
    Phoenix.PubSub.subscribe(Contexla.PubSub, topic)
  end

  defp build_gateway_endpoint(connection, path_template, entity_ref) do
    [String.trim_trailing(connection.settings["endpoint"] || "", "/"), String.trim_leading(path_template || "", "/")]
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

  defp scope!(actor_id), do: Scope.for_user(Repo.get!(User, actor_id))
end

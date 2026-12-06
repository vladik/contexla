defmodule Contexla.Platform.ApplicationServices do
  @moduledoc "Platform services exposed to trusted Applications through the SDK."

  @behaviour Contexla.Applications.Sdk.PlatformServices

  alias Contexla.Platform.Accounts.{Scope, User}

  alias Contexla.Platform.{
    OperationRuns,
    Applications,
    Artifacts,
    Repo
  }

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
    worker.new(args, options) |> Oban.insert()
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

  def gateway_read(connection_id, path_template, entity_ref) do
    alias Contexla.Platform.Connections
    alias Contexla.Platform.Connections.Gateway

    connection = Connections.get_connection!(connection_id)

    endpoint =
      [String.trim_trailing(connection.settings["endpoint"] || "", "/"), String.trim_leading(path_template || "", "/")]
      |> Enum.reject(&(&1 == ""))
      |> Enum.join("/")
      |> then(fn u -> if entity_ref, do: String.replace(u, ":ref", entity_ref), else: u end)

    Gateway.read(%{endpoint: endpoint, ref: entity_ref, options: %{}}, connection)
  end

  def request_tool(_actor_id, _instance_id, _tool_id, _tool_version, _input, _opts \\ []),
    do: {:error, :not_implemented}

  def get_tool_invocation(_actor_id, _instance_id, _invocation_id),
    do: {:error, :not_implemented}

  defp scope!(actor_id), do: Scope.for_user(Repo.get!(User, actor_id))
end

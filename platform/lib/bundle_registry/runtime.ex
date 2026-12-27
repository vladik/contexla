defmodule Contexla.Platform.BundleRegistry.Runtime do
  @moduledoc """
  Runtime queries for active platform capabilities — node state, available
  locations, and per-resource topology info.

  All public functions perform at most one Oban queue introspection call.
  Calls Store directly to avoid a circular dependency through the BundleRegistry
  facade.
  """

  alias Contexla.Platform.BundleRegistry.Store
  alias Contexla.Platform.Topology

  # --- this node ---

  @doc "Returns this node's configured roles. `:all` means no role restriction."
  @spec this_node_roles() :: :all | [String.t()]
  def this_node_roles do
    case System.get_env("CONTEXLA_NODE_ROLES") do
      nil ->
        :all

      "" ->
        :all

      value ->
        roles = value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
        if roles == [], do: :all, else: roles
    end
  end

  @doc "Returns this node's configured location tags."
  @spec this_node_locations() :: [String.t()]
  def this_node_locations do
    case System.get_env("CONTEXLA_NODE_LOCATIONS") do
      nil -> []
      "" -> []
      value -> value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
    end
  end

  # --- available locations ---

  @doc """
  Returns all active location tags across every registered tool and application
  queue. Uses prefix matching against live Oban queues — works for any location
  tag format, including multi-word tags.

  Returns `[]` on a standalone single-node install.
  """
  @spec available_locations() :: [String.t()]
  def available_locations do
    running = running_queue_names()
    base_queues = all_base_queue_names()

    base_queues
    |> Enum.flat_map(&locations_from_queue(&1, running))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Returns active location tags for a specific tool by tool ID."
  @spec available_locations_for_tool(String.t()) :: [String.t()]
  def available_locations_for_tool(tool_id) do
    case Store.fetch_tool(tool_id) do
      {:ok, definition} ->
        running = running_queue_names()
        locations_from_queue(definition.queue_name, running)

      {:error, :not_found} ->
        []
    end
  end

  @doc "Returns active location tags for a specific application by app ID."
  @spec available_locations_for_app(String.t()) :: [String.t()]
  def available_locations_for_app(app_id) do
    case Store.fetch_application(app_id) do
      {:ok, definition} ->
        running = running_queue_names()

        definition.queues
        |> Enum.flat_map(fn q ->
          queue_name = :"#{definition.otp_application}_#{q.name}"
          locations_from_queue(queue_name, running)
        end)
        |> Enum.uniq()
        |> Enum.sort()

      {:error, :not_found} ->
        []
    end
  end

  @doc """
  Returns active location tags for a connector. Connectors do not provision
  location-aware queues today, so this always returns `[]`. Exists for API
  symmetry.
  """
  @spec available_locations_for_connector(String.t()) :: [String.t()]
  def available_locations_for_connector(_connector_key), do: []

  # --- per-resource query ---

  @doc """
  Returns topology info for any registered resource by ID (tool ID, app ID, or
  connector key). Tries tool → application → connector in order.

  Returns `{:ok, entry}` or `{:error, :not_found}`.
  """
  @spec for_resource(String.t()) :: {:ok, map()} | {:error, :not_found}
  def for_resource(id) do
    running = running_queue_names()
    roles = this_node_roles()

    cond do
      match?({:ok, _}, Store.fetch_tool(id)) ->
        {:ok, definition} = Store.fetch_tool(id)
        {:ok, build_tool_entry(definition, running, roles)}

      match?({:ok, _}, Store.fetch_application(id)) ->
        {:ok, definition} = Store.fetch_application(id)
        {:ok, build_app_entry(definition, running)}

      match?({:ok, _}, Store.fetch_connector(id)) ->
        {:ok, definition} = Store.fetch_connector(id)
        {:ok, build_connector_entry(definition)}

      true ->
        {:error, :not_found}
    end
  end

  # --- full snapshot ---

  @doc """
  Returns a full topology snapshot: deployment mode, this node's state, and
  an entry for every registered tool, application, and connector.
  """
  @spec snapshot() :: map()
  def snapshot do
    running = running_queue_names()
    roles = this_node_roles()

    %{
      topology: Topology.current(),
      this_node: %{
        roles: roles,
        locations: this_node_locations()
      },
      tools:
        Store.tools()
        |> Enum.map(&build_tool_entry(&1, running, roles)),
      applications:
        Store.applications()
        |> Enum.map(&build_app_entry(&1, running)),
      connectors:
        Store.connectors()
        |> Enum.map(&build_connector_entry/1)
    }
  end

  # --- private ---

  defp build_tool_entry(definition, running, node_roles) do
    %{
      kind: :tool,
      id: definition.id,
      name: definition.name,
      queue: definition.queue_name,
      required_node_roles: definition.node_roles,
      topology: definition.topology,
      active_locations: locations_from_queue(definition.queue_name, running),
      running_on_this_node: node_eligible?(definition.node_roles, node_roles)
    }
  end

  defp build_app_entry(definition, running) do
    locations =
      definition.queues
      |> Enum.flat_map(fn q ->
        queue_name = :"#{definition.otp_application}_#{q.name}"
        locations_from_queue(queue_name, running)
      end)
      |> Enum.uniq()
      |> Enum.sort()

    %{
      kind: :application,
      id: definition.id,
      name: definition.name,
      topology: definition.topology,
      active_locations: locations
    }
  end

  defp build_connector_entry(definition) do
    %{
      kind: :connector,
      key: definition.connector_key,
      name: definition.name,
      topology: definition.topology,
      active_locations: []
    }
  end

  defp locations_from_queue(queue_name, running_set) do
    prefix = to_string(queue_name) <> "_"

    running_set
    |> Enum.filter(&String.starts_with?(&1, prefix))
    |> Enum.map(&String.replace_leading(&1, prefix, ""))
    |> Enum.sort()
  end

  # Aggregates running queue names from every connected BEAM node. Without this,
  # available_locations() would only see queues on the current node — a web node
  # would always report no locations even in a distributed cluster.
  defp running_queue_names do
    remote =
      Node.list()
      |> Enum.flat_map(fn node ->
        try do
          case :erpc.call(node, Oban, :check_all_queues, [], 5_000) do
            queues when is_list(queues) -> Enum.map(queues, fn q -> to_string(q.queue) end)
            _ -> []
          end
        catch
          _, _ -> []
        end
      end)
      |> MapSet.new()

    MapSet.union(local_running_queue_names(), remote)
  end

  defp local_running_queue_names do
    case Oban.check_all_queues() do
      queues when is_list(queues) -> MapSet.new(queues, fn q -> to_string(q.queue) end)
      _ -> MapSet.new()
    end
  end

  defp all_base_queue_names do
    tool_queues = Store.tools() |> Enum.map(& &1.queue_name)

    app_queues =
      Store.applications()
      |> Enum.flat_map(fn definition ->
        Enum.map(definition.queues, fn q -> :"#{definition.otp_application}_#{q.name}" end)
      end)

    tool_queues ++ app_queues
  end

  defp node_eligible?(_required_roles, :all), do: true
  defp node_eligible?([], _node_roles), do: true

  defp node_eligible?(required_roles, node_roles),
    do: Enum.any?(required_roles, &(&1 in node_roles))
end

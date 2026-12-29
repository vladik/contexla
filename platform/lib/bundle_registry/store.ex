defmodule Contexla.Platform.BundleRegistry.Store do
  @moduledoc """
  Runtime registry for independently compiled trusted packages.

  Loads Applications, Connectors, and Tools from config-registered metadata.
  Bundle-based packages are pre-extracted by `BundleRegistry.Installer` before this
  store starts; the store reads ebin paths from app env and never touches
  bundle files directly.

  Development registrations (atom modules) and installed packages (ebin maps)
  go through the same validators — the platform never compiles against any
  concrete Application, Connector, or Tool module.
  """

  use GenServer
  require Logger

  alias Contexla.Connectors.Sdk.Validator, as: ConnectorSDK
  alias Contexla.Applications.Sdk.Validator, as: ApplicationSDK
  alias Contexla.Tools.Sdk.Validator, as: ToolSDK

  @type package_id :: String.t()

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec applications() :: [ApplicationSDK.Definition.t()]
  def applications, do: GenServer.call(__MODULE__, :applications)

  @spec application_entries() :: [{module(), ApplicationSDK.Definition.t()}]
  def application_entries, do: GenServer.call(__MODULE__, :application_entries)

  @spec fetch_application(package_id()) ::
          {:ok, ApplicationSDK.Definition.t()} | {:error, :not_found}
  def fetch_application(id), do: GenServer.call(__MODULE__, {:fetch_application, id})

  def fetch_application_entry(id), do: GenServer.call(__MODULE__, {:fetch_application_entry, id})

  def fetch_surface(id, path, role \\ nil) do
    GenServer.call(__MODULE__, {:fetch_surface, id, path, role})
  end

  def fetch_default_surface(id) do
    GenServer.call(__MODULE__, {:fetch_default_surface, id})
  end

  def fetch_settings_surface(id) do
    GenServer.call(__MODULE__, {:fetch_settings_surface, id})
  end

  def list_view_definitions(id) do
    GenServer.call(__MODULE__, {:list_view_definitions, id})
  end

  def fetch_view_definition(id, view_definition_id) do
    GenServer.call(__MODULE__, {:fetch_view_definition, id, view_definition_id})
  end

  @spec tools() :: [Contexla.Tools.Sdk.Definition.t()]
  def tools, do: GenServer.call(__MODULE__, :tools)

  @spec fetch_tool(package_id()) ::
          {:ok, Contexla.Tools.Sdk.Definition.t()} | {:error, :not_found}
  def fetch_tool(id), do: GenServer.call(__MODULE__, {:fetch_tool, id})

  @spec tool_checks(package_id()) :: {:ok, map()} | {:error, :not_found}
  def tool_checks(id), do: GenServer.call(__MODULE__, {:tool_checks, id})

  @spec connectors() :: [Contexla.Connectors.Sdk.Definition.t()]
  def connectors, do: GenServer.call(__MODULE__, :connectors)

  @spec fetch_connector(String.t()) ::
          {:ok, Contexla.Connectors.Sdk.Definition.t()} | {:error, :not_found}
  def fetch_connector(key), do: GenServer.call(__MODULE__, {:fetch_connector, key})

  @impl true
  def init(_opts) do
    with {:ok, applications} <- load_applications(),
         {:ok, tools} <- load_tools(),
         {:ok, connectors} <- load_connectors() do
      unless System.get_env("CONTEXLA_CLI") == "1" do
        provision_queues(applications)
        provision_tool_queues(tools)
      end

      warn_topology_mismatches(applications, tools, connectors)
      {:ok, %{applications: applications, tools: tools, connectors: connectors}}
    else
      {:error, reason} ->
        Logger.error("BundleRegistry.Store failed to load: #{inspect(reason)}")
        {:stop, reason}
    end
  end

  @impl true
  def handle_call(:applications, _from, state) do
    {:reply, definitions(state.applications), state}
  end

  def handle_call(:application_entries, _from, state) do
    entries =
      state.applications
      |> Map.values()
      |> Enum.sort_by(fn {_module, definition} -> definition.id end)

    {:reply, entries, state}
  end

  def handle_call(:tools, _from, state) do
    defs =
      state.tools
      |> Map.values()
      |> Enum.map(fn {_m, d, _c} -> d end)
      |> Enum.sort_by(& &1.name)

    {:reply, defs, state}
  end

  def handle_call(:connectors, _from, state) do
    defs =
      state.connectors
      |> Map.values()
      |> Enum.map(fn {_m, d} -> d end)
      |> Enum.sort_by(& &1.name)

    {:reply, defs, state}
  end

  def handle_call({:fetch_connector, key}, _from, state) do
    result =
      case Map.fetch(state.connectors, key) do
        {:ok, {_m, d}} -> {:ok, d}
        :error -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:fetch_tool, id}, _from, state) do
    result =
      case Map.fetch(state.tools, id) do
        {:ok, {_m, d, _c}} -> {:ok, d}
        :error -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:tool_checks, id}, _from, state) do
    result =
      case Map.fetch(state.tools, id) do
        {:ok, {_m, _d, checks}} -> {:ok, checks}
        :error -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:fetch_application, id}, _from, state) do
    {:reply, fetch_definition(state.applications, id), state}
  end

  def handle_call({:fetch_application_entry, id}, _from, state) do
    result =
      case Map.fetch(state.applications, id) do
        {:ok, {module, definition}} -> {:ok, {module, definition}}
        :error -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:fetch_surface, id, path, role}, _from, state) do
    result =
      with {:ok, {_module, definition}} <- Map.fetch(state.applications, id),
           surface when not is_nil(surface) <-
             Enum.find(definition.surfaces, fn surface ->
               surface.path == path and (is_nil(role) or surface.role == role)
             end),
           true <- Code.ensure_loaded?(surface.module) do
        {:ok, surface}
      else
        _ -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:fetch_default_surface, id}, _from, state) do
    result =
      with {:ok, {_module, definition}} <- Map.fetch(state.applications, id),
           surface when not is_nil(surface) <-
             Enum.find(definition.surfaces, &(&1.role == :instance and &1.default)),
           true <- Code.ensure_loaded?(surface.module) do
        {:ok, surface}
      else
        _ -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:fetch_settings_surface, id}, _from, state) do
    result =
      with {:ok, {_module, definition}} <- Map.fetch(state.applications, id),
           surface when not is_nil(surface) <-
             Enum.find(definition.surfaces, &(&1.role == :instance and &1.kind == :settings)),
           true <- Code.ensure_loaded?(surface.module) do
        {:ok, surface}
      else
        _ -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:list_view_definitions, id}, _from, state) do
    result =
      case Map.fetch(state.applications, id) do
        {:ok, {_module, definition}} -> {:ok, definition.views}
        :error -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  def handle_call({:fetch_view_definition, id, view_definition_id}, _from, state) do
    result =
      with {:ok, {_module, definition}} <- Map.fetch(state.applications, id),
           view when not is_nil(view) <-
             Enum.find(definition.views, &(&1.id == view_definition_id)) do
        {:ok, view}
      else
        _ -> {:error, :not_found}
      end

    {:reply, result, state}
  end

  defp load_applications do
    :contexla
    |> Application.get_env(:application_packages, [])
    |> load_packages(&load_application/1)
  end

  defp load_tools do
    :contexla
    |> Application.get_env(:tool_packages, [])
    |> Enum.reduce_while({:ok, %{}}, fn registration, {:ok, tools} ->
      case load_tool(registration) do
        {:ok, definition, check_results} ->
          if Map.has_key?(tools, definition.id) do
            {:halt, {:error, {:duplicate_package_id, definition.id}}}
          else
            module = definition.entry_module
            {:cont, {:ok, Map.put(tools, definition.id, {module, definition, check_results})}}
          end

        {:error, reason} ->
          {:halt, {:error, {:invalid_package, registration, reason}}}
      end
    end)
  end

  defp load_connectors do
    :contexla
    |> Application.get_env(:connector_packages, [])
    |> Enum.reduce_while({:ok, %{}}, fn registration, {:ok, connectors} ->
      case load_gateway_connector(registration) do
        {:ok, definition} ->
          if Map.has_key?(connectors, definition.connector_key) do
            {:halt, {:error, {:duplicate_connector_key, definition.connector_key}}}
          else
            {:cont,
             {:ok,
              Map.put(connectors, definition.connector_key, {definition.entry_module, definition})}}
          end

        {:error, reason} ->
          {:halt, {:error, {:invalid_connector, registration, reason}}}
      end
    end)
  end

  defp load_packages(modules, validator) do
    Enum.reduce_while(modules, {:ok, %{}}, fn registration, {:ok, packages} ->
      case validator.(registration) do
        {:ok, definition} ->
          if Map.has_key?(packages, definition.id) do
            {:halt, {:error, {:duplicate_package_id, definition.id}}}
          else
            module = definition.entry_module
            {:cont, {:ok, Map.put(packages, definition.id, {module, definition})}}
          end

        {:error, reason} ->
          {:halt, {:error, {:invalid_package, registration, reason}}}
      end
    end)
  end

  defp load_application(module) when is_atom(module) do
    with {:ok, definition} <- ApplicationSDK.validate_module(module),
         :ok <- maybe_start_registered_application(definition.otp_application) do
      {:ok, definition}
    end
  end

  defp load_application(%{ebin: ebin, entry_module: entry_module}) do
    module = Module.concat([entry_module])
    load_package_dep_ebins(ebin)

    with true <- Code.append_path(String.to_charlist(ebin)),
         true <- Code.ensure_loaded?(module),
         {:ok, definition} <- ApplicationSDK.validate_module(module),
         :ok <- load_otp_application(definition.otp_application),
         :ok <- start_otp_application(definition.otp_application) do
      {:ok, definition}
    else
      false -> {:error, :entry_module_not_loaded}
      {:error, reason} -> {:error, reason}
    end
  end

  defp load_gateway_connector(module) when is_atom(module) do
    with {:ok, definition} <- ConnectorSDK.validate_module(module),
         :ok <- maybe_start_registered_application(definition.otp_application) do
      {:ok, definition}
    end
  end

  defp load_gateway_connector(%{ebin: ebin, entry_module: entry_module}) do
    module = Module.concat([entry_module])
    load_package_dep_ebins(ebin)

    with true <- Code.append_path(String.to_charlist(ebin)),
         true <- Code.ensure_loaded?(module),
         {:ok, definition} <- ConnectorSDK.validate_module(module),
         :ok <- load_otp_application(definition.otp_application),
         :ok <- start_otp_application(definition.otp_application) do
      {:ok, definition}
    else
      false -> {:error, :entry_module_not_loaded}
      {:error, reason} -> {:error, reason}
    end
  end

  defp load_tool(module) when is_atom(module) do
    with {:ok, definition} <- ToolSDK.validate_module(module),
         :ok <- maybe_start_registered_application(definition.otp_application) do
      {:ok, definition, run_tool_checks(definition, module)}
    end
  end

  defp load_tool(%{ebin: ebin, entry_module: entry_module}) do
    module = Module.concat([entry_module])
    load_package_dep_ebins(ebin)

    with true <- Code.append_path(String.to_charlist(ebin)),
         true <- Code.ensure_loaded?(module),
         {:ok, definition} <- ToolSDK.validate_module(module),
         :ok <- load_otp_application(definition.otp_application),
         :ok <- start_otp_application(definition.otp_application) do
      {:ok, definition, run_tool_checks(definition, module)}
    else
      false -> {:error, :entry_module_not_loaded}
      {:error, reason} -> {:error, reason}
    end
  end

  defp run_tool_checks(definition, module) do
    alias Contexla.Platform.BundleRegistry.Dependencies

    sys_results =
      case Dependencies.check(definition.system_requirements) do
        {:ok, results} -> results
        {:error, results} -> results
      end

    health =
      if function_exported?(module, :health_check, 0) and
           Enum.all?(sys_results, &(&1.status == :ok)) do
        try do
          case module.health_check() do
            :ok -> :ok
            {:error, reason} -> {:error, reason}
          end
        rescue
          e -> {:error, {:health_check_exception, Exception.message(e)}}
        catch
          kind, reason -> {:error, {kind, reason}}
        end
      else
        :skipped
      end

    %{system_requirements: sys_results, health: health}
  end

  defp load_otp_application(application) do
    case Application.load(application) do
      :ok -> :ok
      {:error, {:already_loaded, ^application}} -> :ok
      {:error, reason} -> {:error, {:application_load_failed, reason}}
    end
  end

  defp start_otp_application(application) do
    if Application.get_env(:contexla, :start_registered_packages, true) do
      case Application.ensure_all_started(application) do
        {:ok, _started} -> :ok
        {:error, reason} -> {:error, {:application_start_failed, reason}}
      end
    else
      :ok
    end
  end

  # Test fixtures and code compiled directly into the host may use the host OTP
  # Application. It is already being started while this store initializes.
  defp maybe_start_registered_application(:contexla), do: :ok

  defp maybe_start_registered_application(application) do
    with :ok <- load_otp_application(application) do
      start_otp_application(application)
    end
  end

  defp load_package_dep_ebins(package_ebin) do
    lib_dir = package_ebin |> Path.dirname() |> Path.dirname()

    case File.ls(lib_dir) do
      {:ok, entries} ->
        Enum.each(entries, fn entry ->
          dep_ebin = Path.join([lib_dir, entry, "ebin"])
          if File.dir?(dep_ebin), do: Code.append_path(String.to_charlist(dep_ebin))
        end)

      _ ->
        :ok
    end
  end

  defp definitions(packages) do
    packages
    |> Map.values()
    |> Enum.map(fn {_module, definition} -> definition end)
    |> Enum.sort_by(& &1.name)
  end

  defp fetch_definition(packages, id) do
    case Map.fetch(packages, id) do
      {:ok, {_module, definition}} -> {:ok, definition}
      :error -> {:error, :not_found}
    end
  end

  defp provision_queues(applications) do
    locations = node_locations()

    Enum.each(applications, fn {_id, {_module, definition}} ->
      Enum.each(definition.queues, fn queue ->
        queue_name = :"#{definition.otp_application}_#{queue.name}"
        start_queue_with_locations(queue_name, queue.concurrency, locations)
      end)
    end)
  end

  defp provision_tool_queues(tools) do
    roles = node_roles()
    locations = node_locations()

    Enum.each(tools, fn {_id, {_module, definition, _checks}} ->
      if node_eligible?(definition.node_roles, roles) do
        start_queue_with_locations(definition.queue_name, definition.queue_concurrency, locations)
      end
    end)
  end

  # Starts the base queue and one suffixed variant per location, restricted to
  # this node only. Without local_only: true, Oban's global mode would let any
  # connected node pick up jobs from these queues, defeating location routing.
  defp start_queue_with_locations(queue_name, concurrency, locations) do
    Oban.start_queue(queue: queue_name, limit: concurrency, local_only: true)

    Enum.each(locations, fn loc ->
      Oban.start_queue(queue: :"#{queue_name}_#{loc}", limit: concurrency, local_only: true)
    end)
  end

  # A node is eligible for a tool when the tool declares no roles (runs anywhere)
  # or the node's role set overlaps with the tool's declared roles.
  defp node_eligible?(_tool_roles, :all), do: true
  defp node_eligible?([], _node_roles), do: true
  defp node_eligible?(tool_roles, node_roles), do: Enum.any?(tool_roles, &(&1 in node_roles))

  # Returns :all when CONTEXLA_NODE_ROLES is unset/empty; otherwise a list of role strings.
  defp node_roles do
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

  defp warn_topology_mismatches(applications, tools, connectors) do
    alias Contexla.Platform.Topology
    topology = Topology.current()

    Enum.each(applications, fn {_id, {_module, definition}} ->
      unless Topology.compatible?(definition.topology) do
        Logger.warning(
          "Application #{definition.id} requires topology :#{definition.topology} " <>
            "but current topology is :#{topology} — it may not function correctly"
        )
      end
    end)

    Enum.each(tools, fn {_id, {_module, definition, _checks}} ->
      unless Topology.compatible?(definition.topology) do
        Logger.warning(
          "Tool #{definition.id} requires topology :#{definition.topology} " <>
            "but current topology is :#{topology} — it may not function correctly"
        )
      end
    end)

    Enum.each(connectors, fn {_key, {_module, definition}} ->
      unless Topology.compatible?(definition.topology) do
        Logger.warning(
          "Connector #{definition.connector_key} requires topology :#{definition.topology} " <>
            "but current topology is :#{topology} — it may not function correctly"
        )
      end
    end)
  end

  # Returns the list of location tags this node serves, e.g. ["nyc", "eu_west"].
  defp node_locations do
    case System.get_env("CONTEXLA_NODE_LOCATIONS") do
      nil -> []
      "" -> []
      value -> value |> String.split(",") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
    end
  end
end

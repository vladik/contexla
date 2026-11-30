defmodule Contexla.Platform.Packages.Registry do
  @moduledoc """
  Runtime registry for independently compiled trusted packages.

  Loads Applications, Integrations, and Tools from config-registered metadata.
  Archive-based packages are pre-extracted by `Packages.Installer` before this
  registry starts; the registry reads ebin paths from app env and never touches
  archive files directly.

  Development registrations (atom modules) and installed packages (ebin maps)
  go through the same validators — the platform never compiles against any
  concrete Application, Integration, or Tool module.
  """

  use GenServer

  alias Contexla.Adapters.Sdk.Validator, as: AdapterSDK
  alias Contexla.Applications.Sdk.Validator, as: ApplicationSDK
  alias Contexla.Integrations.Sdk.Validator, as: IntegrationSDK
  alias Contexla.Tools.Sdk.Validator, as: ToolSDK

  @type package_id :: String.t()

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec applications() :: [ApplicationSDK.Definition.t()]
  def applications, do: GenServer.call(__MODULE__, :applications)

  @spec application_entries() :: [{module(), ApplicationSDK.Definition.t()}]
  def application_entries, do: GenServer.call(__MODULE__, :application_entries)

  @spec integrations() :: [IntegrationSDK.Definition.t()]
  def integrations, do: GenServer.call(__MODULE__, :integrations)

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

  @spec tools() :: [Contexla.Tools.Sdk.Definition.t()]
  def tools, do: GenServer.call(__MODULE__, :tools)

  @spec fetch_tool(package_id()) ::
          {:ok, Contexla.Tools.Sdk.Definition.t()} | {:error, :not_found}
  def fetch_tool(id), do: GenServer.call(__MODULE__, {:fetch_tool, id})

  @spec tool_checks(package_id()) :: {:ok, map()} | {:error, :not_found}
  def tool_checks(id), do: GenServer.call(__MODULE__, {:tool_checks, id})

  @spec gateway_adapters() :: [Contexla.Adapters.Sdk.Definition.t()]
  def gateway_adapters, do: GenServer.call(__MODULE__, :gateway_adapters)

  @spec fetch_gateway_adapter(String.t()) ::
          {:ok, Contexla.Adapters.Sdk.Definition.t()} | {:error, :not_found}
  def fetch_gateway_adapter(key), do: GenServer.call(__MODULE__, {:fetch_gateway_adapter, key})

  @spec fetch_integration(package_id()) ::
          {:ok, IntegrationSDK.Definition.t()} | {:error, :not_found}
  def fetch_integration(id), do: GenServer.call(__MODULE__, {:fetch_integration, id})

  @spec fetch_adapter(String.t()) ::
          {:ok, {IntegrationSDK.Definition.t(), IntegrationSDK.Adapter.t()}}
          | {:error, :not_found}
  def fetch_adapter(id), do: GenServer.call(__MODULE__, {:fetch_adapter, id})

  @impl true
  def init(_opts) do
    with {:ok, applications} <- load_applications(),
         {:ok, integrations} <- load_integrations(),
         {:ok, tools} <- load_tools(),
         {:ok, adapters} <- load_adapters() do
      provision_queues(applications)
      provision_tool_queues(tools)
      {:ok, %{applications: applications, integrations: integrations, tools: tools, adapters: adapters}}
    else
      {:error, reason} -> {:stop, reason}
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

  def handle_call(:integrations, _from, state) do
    {:reply, definitions(state.integrations), state}
  end

  def handle_call(:tools, _from, state) do
    defs =
      state.tools
      |> Map.values()
      |> Enum.map(fn {_m, d, _c} -> d end)
      |> Enum.sort_by(& &1.name)

    {:reply, defs, state}
  end

  def handle_call(:gateway_adapters, _from, state) do
    defs =
      state.adapters
      |> Map.values()
      |> Enum.map(fn {_m, d} -> d end)
      |> Enum.sort_by(& &1.name)

    {:reply, defs, state}
  end

  def handle_call({:fetch_gateway_adapter, key}, _from, state) do
    result =
      case Map.fetch(state.adapters, key) do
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

  def handle_call({:fetch_integration, id}, _from, state) do
    {:reply, fetch_definition(state.integrations, id), state}
  end

  def handle_call({:fetch_adapter, id}, _from, state) do
    result =
      state.integrations
      |> Map.values()
      |> Enum.find_value(fn {_module, definition} ->
        case Enum.find(definition.adapters, &(&1.id == id)) do
          nil -> nil
          adapter -> {:ok, {definition, adapter}}
        end
      end)
      |> then(&(&1 || {:error, :not_found}))

    {:reply, result, state}
  end

  defp load_applications do
    :contexla
    |> Application.get_env(:application_packages, [])
    |> load_packages(&load_application/1)
  end

  defp load_integrations do
    :contexla
    |> Application.get_env(:integration_packages, [])
    |> load_packages(&load_integration/1)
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

  defp load_adapters do
    :contexla
    |> Application.get_env(:adapter_packages, [])
    |> Enum.reduce_while({:ok, %{}}, fn registration, {:ok, adapters} ->
      case load_gateway_adapter(registration) do
        {:ok, definition} ->
          if Map.has_key?(adapters, definition.adapter_key) do
            {:halt, {:error, {:duplicate_adapter_key, definition.adapter_key}}}
          else
            {:cont, {:ok, Map.put(adapters, definition.adapter_key, {definition.entry_module, definition})}}
          end

        {:error, reason} ->
          {:halt, {:error, {:invalid_adapter, registration, reason}}}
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

  defp load_gateway_adapter(module) when is_atom(module) do
    with {:ok, definition} <- AdapterSDK.validate_module(module),
         :ok <- maybe_start_registered_application(definition.otp_application) do
      {:ok, definition}
    end
  end

  defp load_gateway_adapter(%{ebin: ebin, entry_module: entry_module}) do
    module = Module.concat([entry_module])
    load_package_dep_ebins(ebin)

    with true <- Code.append_path(String.to_charlist(ebin)),
         true <- Code.ensure_loaded?(module),
         {:ok, definition} <- AdapterSDK.validate_module(module),
         :ok <- load_otp_application(definition.otp_application),
         :ok <- start_otp_application(definition.otp_application) do
      {:ok, definition}
    else
      false -> {:error, :entry_module_not_loaded}
      {:error, reason} -> {:error, reason}
    end
  end

  defp load_integration(module) when is_atom(module) do
    with {:ok, definition} <- IntegrationSDK.validate_module(module),
         :ok <- maybe_start_registered_application(definition.otp_application) do
      {:ok, definition}
    end
  end

  defp load_integration(%{ebin: ebin, entry_module: entry_module}) do
    module = Module.concat([entry_module])
    load_package_dep_ebins(ebin)

    with true <- Code.append_path(String.to_charlist(ebin)),
         true <- Code.ensure_loaded?(module),
         {:ok, definition} <- IntegrationSDK.validate_module(module),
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
    alias Contexla.Platform.Packages.SystemRequirements

    sys_results =
      case SystemRequirements.check(definition.system_requirements) do
        {:ok, results} -> results
        {:error, results} -> results
      end

    health =
      if function_exported?(module, :health_check, 0) and
           Enum.all?(sys_results, &(&1.status == :ok)) do
        case module.health_check() do
          :ok -> :ok
          {:error, reason} -> {:error, reason}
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
  # Application. It is already being started while this registry initializes.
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
    if Application.get_env(:contexla, :node_role, :all) in [:worker, :all] do
      Enum.each(applications, fn {_id, {_module, definition}} ->
        Enum.each(definition.queues, fn queue ->
          queue_name = :"#{definition.otp_application}_#{queue.name}"
          Oban.start_queue(queue: queue_name, limit: queue.concurrency)
        end)
      end)
    end
  end

  defp provision_tool_queues(tools) do
    if Application.get_env(:contexla, :node_role, :all) in [:worker, :all] do
      Enum.each(tools, fn {_id, {_module, definition, _checks}} ->
        Oban.start_queue(queue: definition.queue_name, limit: definition.queue_concurrency)
      end)
    end
  end
end

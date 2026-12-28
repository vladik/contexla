defmodule Contexla.Platform.BundleRegistry do
  @moduledoc "Public facade for the bundle registry and runtime capabilities."

  alias Contexla.Platform.BundleRegistry.{Store, Runtime}

  defdelegate applications(), to: Store
  defdelegate fetch_application(id), to: Store
  defdelegate fetch_application_entry(id), to: Store
  def fetch_surface(id, path, role \\ nil), do: Store.fetch_surface(id, path, role)
  defdelegate fetch_default_surface(id), to: Store
  defdelegate fetch_settings_surface(id), to: Store
  defdelegate list_view_definitions(id), to: Store
  defdelegate fetch_view_definition(id, view_definition_id), to: Store

  defdelegate tools(), to: Store
  defdelegate fetch_tool(id), to: Store
  defdelegate tool_checks(id), to: Store

  defdelegate connectors(), to: Store
  defdelegate fetch_connector(key), to: Store

  @doc "Returns `[{connector_key, label}]` sorted by label — for use in UI selectors."
  def available_connectors do
    connectors()
    |> Enum.map(fn definition -> {definition.connector_key, definition.name} end)
    |> Enum.sort_by(&elem(&1, 1))
  end

  @doc "Returns the settings field specs for a connector key, or `[]` if not found."
  def settings_fields(connector_key) do
    case fetch_connector(connector_key) do
      {:ok, definition} -> definition.entry_module.settings_fields()
      {:error, :not_found} -> []
    end
  end

  @doc "Returns the manifest capacity defaults for a connector key, or `%{}` if not found."
  def connector_manifest_defaults(connector_key) do
    case fetch_connector(connector_key) do
      {:ok, definition} ->
        %{
          failure_threshold: definition.failure_threshold,
          max_concurrency: definition.max_concurrency,
          rate_limit_per_minute: definition.rate_limit_per_minute,
          health_check_interval_ms: definition.health_check_interval_ms
        }

      {:error, :not_found} ->
        %{}
    end
  end

  defdelegate available_locations(), to: Runtime
  defdelegate available_locations_for_tool(tool_id), to: Runtime
  defdelegate available_locations_for_app(app_id), to: Runtime
  defdelegate available_locations_for_connector(connector_key), to: Runtime
  defdelegate this_node_roles(), to: Runtime
  defdelegate this_node_locations(), to: Runtime
  defdelegate for_resource(id), to: Runtime
  defdelegate snapshot(), to: Runtime
end

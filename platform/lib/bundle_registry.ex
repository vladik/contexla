defmodule Contexla.Platform.BundleRegistry do
  @moduledoc "Public facade for the bundle registry and runtime capabilities."

  alias Contexla.Platform.BundleRegistry.{Store, Runtime}

  defdelegate applications(), to: Store
  defdelegate fetch_application(id), to: Store
  defdelegate fetch_application_entry(id), to: Store
  def fetch_surface(id, path, role \\ nil), do: Store.fetch_surface(id, path, role)
  defdelegate fetch_default_surface(id), to: Store
  defdelegate fetch_settings_surface(id), to: Store

  defdelegate tools(), to: Store
  defdelegate fetch_tool(id), to: Store
  defdelegate tool_checks(id), to: Store

  defdelegate connectors(), to: Store
  defdelegate fetch_connector(key), to: Store

  defdelegate available_locations(), to: Runtime
end

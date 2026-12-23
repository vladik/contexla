defmodule Contexla.Platform.Packages do
  @moduledoc "Public facade for the package registry and runtime capabilities."

  alias Contexla.Platform.Packages.{Registry, Runtime}

  defdelegate applications(), to: Registry
  defdelegate fetch_application(id), to: Registry
  defdelegate fetch_application_entry(id), to: Registry
  def fetch_surface(id, path, role \\ nil), do: Registry.fetch_surface(id, path, role)
  defdelegate fetch_default_surface(id), to: Registry
  defdelegate fetch_settings_surface(id), to: Registry

  defdelegate tools(), to: Registry
  defdelegate fetch_tool(id), to: Registry
  defdelegate tool_checks(id), to: Registry

  defdelegate connectors(), to: Registry
  defdelegate fetch_connector(key), to: Registry

  defdelegate available_locations(), to: Runtime
end

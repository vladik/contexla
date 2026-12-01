defmodule Contexla.Platform.Gateway do
  @moduledoc false
  # Deprecated — use Contexla.Platform.Connections.Gateway.

  defdelegate read(params, connection), to: Contexla.Platform.Connections.Gateway
  defdelegate available_connectors(), to: Contexla.Platform.Connections.Gateway
  defdelegate connection_fields(connector_key), to: Contexla.Platform.Connections.Gateway
  defdelegate test_connection(connection), to: Contexla.Platform.Connections.Gateway
end

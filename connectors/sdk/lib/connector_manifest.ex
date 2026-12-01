defmodule Contexla.Connectors.Sdk.ConnectorManifest do
  @moduledoc """
  Reads `connector.json` at compile time and injects `connector_key/0` and `connector_version/0`.

  Use this in your Package module to keep the manifest the single source of
  truth for the connector's identity — no duplication between `connector.json` and code.

      defmodule MyConnector.Package do
        @behaviour Contexla.Connectors.Sdk.Connector
        use Contexla.Connectors.Sdk.ConnectorManifest

        @impl true
        def label, do: "My Connector"

        @impl true
        def capabilities, do: [:read]

        @impl true
        def connection_fields, do: []

        @impl true
        def read(params, _state) do
          ...
        end
      end

  `connector.json` must be at the project root — one level above the `lib/`
  directory containing this module.
  """

  defmacro __using__(_opts) do
    manifest_path =
      __CALLER__.file
      |> Path.expand()
      |> Path.dirname()
      |> Path.join("../connector.json")
      |> Path.expand()

    manifest =
      manifest_path
      |> File.read!()
      |> Jason.decode!()

    connector_key = manifest["connectorKey"]
    connector_version = manifest["version"]

    quote do
      @external_resource unquote(manifest_path)

      @impl true
      def connector_key, do: unquote(connector_key)

      @impl true
      def connector_version, do: unquote(connector_version)

      def __manifest__, do: unquote(Macro.escape(manifest))
    end
  end
end

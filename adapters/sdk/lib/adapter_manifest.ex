defmodule Contexla.Adapters.Sdk.AdapterManifest do
  @moduledoc """
  Reads `adapter.json` at compile time and injects `adapter_key/0` and `adapter_version/0`.

  Use this in your Package module to keep the manifest the single source of
  truth for the adapter's identity — no duplication between `adapter.json` and code.

      defmodule MyAdapter.Package do
        @behaviour Contexla.Adapters.Sdk.Adapter
        use Contexla.Adapters.Sdk.AdapterManifest

        @impl true
        def label, do: "My Adapter"

        @impl true
        def connection_fields, do: []

        @impl true
        def fetch(url, connection) do
          ...
        end
      end

  `adapter.json` must be at the project root — one level above the `lib/`
  directory containing this module.
  """

  defmacro __using__(_opts) do
    manifest_path =
      __CALLER__.file
      |> Path.expand()
      |> Path.dirname()
      |> Path.join("../adapter.json")
      |> Path.expand()

    manifest =
      manifest_path
      |> File.read!()
      |> Jason.decode!()

    adapter_key = manifest["adapterKey"]
    adapter_version = manifest["version"]

    quote do
      @external_resource unquote(manifest_path)

      @impl true
      def adapter_key, do: unquote(adapter_key)

      @impl true
      def adapter_version, do: unquote(adapter_version)

      def __manifest__, do: unquote(Macro.escape(manifest))
    end
  end
end

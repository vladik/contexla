defmodule Contexla.Tools.Sdk.ToolManifest do
  @moduledoc """
  Reads `tool.json` at compile time and injects `tool_id/0` and `tool_version/0`.

  Use this in your Package module to keep the manifest the single source of
  truth for the tool's identity — no duplication between `tool.json` and code.

      defmodule MyTool.Package do
        @behaviour Contexla.Tools.Sdk.Tool
        use Contexla.Tools.Sdk.ToolManifest

        @impl true
        def execute(input, _opts) do
          ...
        end
      end

  `tool.json` must be at the project root — one level above the `lib/`
  directory containing this module.
  """

  defmacro __using__(_opts) do
    manifest_path =
      __CALLER__.file
      |> Path.expand()
      |> Path.dirname()
      |> Path.join("../tool.json")
      |> Path.expand()

    manifest =
      manifest_path
      |> File.read!()
      |> Jason.decode!()

    tool_id = manifest["toolId"]
    tool_version = manifest["version"]

    quote do
      @external_resource unquote(manifest_path)

      @impl true
      def tool_id, do: unquote(tool_id)

      @impl true
      def tool_version, do: unquote(tool_version)

      def __manifest__, do: unquote(Macro.escape(manifest))
    end
  end
end

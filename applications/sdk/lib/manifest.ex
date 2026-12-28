defmodule Contexla.Applications.Sdk.Manifest do
  @moduledoc """
  Reads application.json at compile time and derives the Application
  definition. Use this in your Package module to eliminate duplication between
  the manifest and compiled code.

      defmodule MyApp.Package do
        @behaviour Contexla.Applications.Sdk.Application
        use Contexla.Applications.Sdk.Manifest

        @impl true
        def validate_instance_config(config), do: ...

        @impl true
        def execute_operation(op, instance, input), do: ...
      end

  The manifest must be at `application.json` relative to the project
  root (one level above the `lib/` directory containing this module).
  """

  alias Contexla.Applications.Sdk.{Definition, Operation, QueueSpec, Surface, ViewDefinition}

  defmacro __using__(_opts) do
    manifest_path =
      __CALLER__.file
      |> Path.expand()
      |> Path.dirname()
      |> Path.join("../application.json")
      |> Path.expand()

    manifest =
      manifest_path
      |> File.read!()
      |> Jason.decode!()

    escaped = Macro.escape(manifest)

    quote do
      @external_resource unquote(manifest_path)

      @impl true
      def definition do
        Contexla.Applications.Sdk.Manifest.to_definition(unquote(escaped), __MODULE__)
      end

      @impl true
      def available_operations do
        Contexla.Applications.Sdk.Manifest.to_operations(unquote(escaped))
      end
    end
  end

  @doc "Converts a decoded manifest map to a Definition struct."
  @spec to_definition(map(), module()) :: Definition.t()
  def to_definition(manifest, entry_module) do
    %Definition{
      id: manifest["applicationId"],
      name: manifest["name"],
      icon: manifest["icon"],
      version: manifest["version"],
      otp_application: String.to_atom(manifest["otpApplication"]),
      entry_module: entry_module,
      description: Map.get(manifest, "description", ""),
      skills: Map.get(manifest, "skills", ""),
      database_schema: Map.get(manifest, "databaseSchema"),
      config_schema: Map.get(manifest, "configSchema", %{}),
      queues: to_queues(manifest),
      operations: to_operations(manifest),
      surfaces: to_surfaces(manifest),
      views: to_views(manifest),
      topology: parse_topology(Map.get(manifest, "topology"))
    }
  end

  defp parse_topology("standalone"), do: :standalone
  defp parse_topology("distributed"), do: :distributed
  defp parse_topology(_), do: :any

  @doc "Converts the manifest operations object to Operation structs."
  @spec to_operations(map()) :: [Operation.t()]
  def to_operations(manifest) do
    ops = Map.get(manifest, "operations", %{})

    jobs = ops |> Map.get("jobs", []) |> Enum.map(&to_job/1)
    commands = ops |> Map.get("commands", []) |> Enum.map(&to_command/1)
    queries = ops |> Map.get("queries", []) |> Enum.map(&to_query/1)

    jobs ++ commands ++ queries
  end

  defp to_job(op) when is_map(op) do
    %Operation{
      id: op["id"],
      name: Map.get(op, "name", op["id"]),
      type: :job,
      description: Map.get(op, "description", ""),
      queue: op |> Map.get("queue", "default") |> String.to_atom(),
      max_attempts: Map.get(op, "maxAttempts", 3),
      timeout_seconds: Map.get(op, "timeoutSeconds", 60),
      requires_approval: Map.get(op, "requiresApproval", false),
      input_schema: Map.get(op, "inputSchema", %{"type" => "object", "properties" => %{}}),
      output_schema: Map.get(op, "outputSchema", %{})
    }
  end

  defp to_command(op) when is_map(op) do
    %Operation{
      id: op["id"],
      name: Map.get(op, "name", op["id"]),
      type: :command,
      description: Map.get(op, "description", ""),
      requires_approval: Map.get(op, "requiresApproval", false),
      input_schema: Map.get(op, "inputSchema", %{"type" => "object", "properties" => %{}}),
      output_schema: Map.get(op, "outputSchema", %{})
    }
  end

  defp to_query(op) when is_map(op) do
    %Operation{
      id: op["id"],
      name: Map.get(op, "name", op["id"]),
      type: :query,
      description: Map.get(op, "description", ""),
      input_schema: Map.get(op, "inputSchema", %{"type" => "object", "properties" => %{}}),
      output_schema: Map.get(op, "outputSchema", %{})
    }
  end

  defp to_queues(manifest) do
    manifest
    |> Map.get("queues", [%{"name" => "default", "concurrency" => 10}])
    |> Enum.map(fn q ->
      %QueueSpec{
        name: q["name"] |> String.to_atom(),
        concurrency: q["concurrency"]
      }
    end)
  end

  defp to_surfaces(manifest) do
    manifest
    |> Map.get("surfaces", [])
    |> Enum.map(fn s ->
      %Surface{
        id: s["id"] |> String.to_atom(),
        path: s["path"],
        module: Module.concat([s["module"]]),
        role: s["role"] |> String.to_atom(),
        label: Map.get(s, "label"),
        default: Map.get(s, "default", false),
        kind: s |> Map.get("kind", "page") |> String.to_atom()
      }
    end)
  end

  defp to_views(manifest) do
    manifest
    |> Map.get("views", [])
    |> Enum.map(fn v ->
      %ViewDefinition{
        id: v["id"],
        label: v["label"],
        module: Module.concat([v["module"]]),
        description: Map.get(v, "description", ""),
        allow_public: Map.get(v, "allowPublic", false)
      }
    end)
  end
end

defmodule Contexla.Tools.Sdk.Validator do
  @moduledoc "Validates that a module correctly implements the Tool behaviour."

  alias Contexla.Tools.Sdk.Definition

  @spec validate_module(module()) :: {:ok, Definition.t()} | {:error, term()}
  def validate_module(module) when is_atom(module) do
    with true <- Code.ensure_loaded?(module),
         true <- function_exported?(module, :tool_id, 0),
         true <- function_exported?(module, :tool_version, 0),
         true <- function_exported?(module, :execute, 2),
         true <- function_exported?(module, :__manifest__, 0) do
      build_definition(module, module.__manifest__())
    else
      false -> {:error, :invalid_tool_module}
    end
  end

  defp build_definition(module, manifest) do
    with {:ok, otp_app} <- parse_otp_application(manifest["otpApplication"]),
         {:ok, queue_name, queue_concurrency} <- parse_queue(manifest["queue"]) do
      {:ok,
       %Definition{
         id: module.tool_id(),
         name: manifest["name"] || module.tool_id(),
         version: module.tool_version(),
         otp_application: otp_app,
         entry_module: module,
         queue_name: queue_name,
         queue_concurrency: queue_concurrency,
         max_attempts: manifest["maxAttempts"],
         timeout_seconds: manifest["timeoutSeconds"],
         description: Map.get(manifest, "description", ""),
         skills: Map.get(manifest, "skills", ""),
         operations: manifest["operations"] || [],
         operation_schemas: parse_operation_schemas(manifest["operationSchemas"] || %{}),
         system_requirements: parse_system_requirements(manifest["systemRequirements"] || []),
         node_roles: parse_node_roles(manifest["nodeRoles"]),
         topology: parse_topology(manifest["topology"])
       }}
    end
  end

  defp parse_otp_application(nil), do: {:error, :missing_otp_application}

  defp parse_otp_application(name) when is_binary(name) do
    {:ok, String.to_atom(name)}
  end

  defp parse_queue(%{"name" => name, "concurrency" => concurrency})
       when is_binary(name) and name != "" and is_integer(concurrency) and concurrency > 0 do
    {:ok, String.to_atom(name), concurrency}
  end

  defp parse_queue(_), do: {:error, :invalid_queue}

  defp parse_operation_schemas(schemas) when is_map(schemas) do
    Map.new(schemas, fn {op, schema} ->
      {op,
       %{
         description: schema["description"],
         input_schema: schema["inputSchema"] || %{},
         output_schema: schema["outputSchema"] || %{}
       }}
    end)
  end

  defp parse_operation_schemas(_), do: %{}

  defp parse_system_requirements(reqs) when is_list(reqs) do
    Enum.map(reqs, fn %{"name" => name, "check" => check} = req ->
      %{name: name, check: check, install_hint: req["installHint"]}
    end)
  end

  defp parse_system_requirements(_), do: []

  defp parse_node_roles(nil), do: []
  defp parse_node_roles(roles) when is_list(roles), do: Enum.filter(roles, &is_binary/1)
  defp parse_node_roles(_), do: []

  defp parse_topology("standalone"), do: :standalone
  defp parse_topology("distributed"), do: :distributed
  defp parse_topology(_), do: :any
end

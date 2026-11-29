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
         timeout_seconds: manifest["timeoutSeconds"]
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
end

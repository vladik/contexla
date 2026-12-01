defmodule Contexla.Connectors.Sdk.Validator do
  @moduledoc "Validates that a module correctly implements the Connector behaviour."

  alias Contexla.Connectors.Sdk.Definition

  @spec validate_module(module()) :: {:ok, Definition.t()} | {:error, term()}
  def validate_module(module) when is_atom(module) do
    with true <- Code.ensure_loaded?(module),
         true <- function_exported?(module, :connector_key, 0),
         true <- function_exported?(module, :connector_version, 0),
         true <- function_exported?(module, :label, 0),
         true <- function_exported?(module, :capabilities, 0),
         true <- function_exported?(module, :connection_fields, 0),
         true <- function_exported?(module, :read, 2),
         true <- function_exported?(module, :__manifest__, 0) do
      build_definition(module, module.__manifest__())
    else
      false -> {:error, :invalid_connector_module}
    end
  end

  defp build_definition(module, manifest) do
    with {:ok, otp_app} <- parse_otp_application(manifest["otpApplication"]) do
      {:ok,
       %Definition{
         id: manifest["connectorId"],
         connector_key: module.connector_key(),
         name: manifest["name"] || module.connector_key(),
         version: module.connector_version(),
         otp_application: otp_app,
         entry_module: module,
         max_concurrency: manifest["maxConcurrency"],
         rate_limit_per_minute: manifest["rateLimitPerMinute"],
         failure_threshold: manifest["failureThreshold"],
         health_check_interval_ms: manifest["healthCheckIntervalMs"] || 60_000
       }}
    end
  end

  defp parse_otp_application(nil), do: {:error, :missing_otp_application}

  defp parse_otp_application(name) when is_binary(name) do
    {:ok, String.to_atom(name)}
  end
end

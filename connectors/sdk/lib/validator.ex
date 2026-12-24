defmodule Contexla.Connectors.Sdk.Validator do
  @moduledoc "Validates that a module correctly implements the Connector behaviour."

  alias Contexla.Connectors.Sdk.Definition

  @spec validate_module(module()) :: {:ok, Definition.t()} | {:error, term()}
  def validate_module(module) when is_atom(module) do
    with :ok <- ensure_loaded(module),
         :ok <- require_callback(module, :connector_key, 0),
         :ok <- require_callback(module, :connector_version, 0),
         :ok <- require_callback(module, :label, 0),
         :ok <- require_callback(module, :capabilities, 0),
         :ok <- require_callback(module, :settings_fields, 0),
         :ok <- require_callback(module, :__manifest__, 0),
         caps <- module.capabilities(),
         :ok <- require_capabilities(caps),
         :ok <- capabilities_implemented?(module, caps) do
      build_definition(module, module.__manifest__())
    end
  end

  defp ensure_loaded(module) do
    if Code.ensure_loaded?(module), do: :ok, else: {:error, {:module_not_loaded, module}}
  end

  defp require_callback(module, fun, arity) do
    if function_exported?(module, fun, arity),
      do: :ok,
      else: {:error, {:missing_callback, fun, arity}}
  end

  defp require_capabilities([]), do: {:error, :empty_capabilities}
  defp require_capabilities(_), do: :ok

  defp capabilities_implemented?(module, caps) do
    missing =
      Enum.reject(caps, fn
        :read -> function_exported?(module, :read, 2)
        :write -> function_exported?(module, :write, 2)
        :receive -> function_exported?(module, :validate_webhook, 2)
        :subscribe -> function_exported?(module, :subscribe, 3)
        _ -> true
      end)

    case missing do
      [] -> :ok
      _ -> {:error, {:missing_callbacks_for_capabilities, missing}}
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
         description: Map.get(manifest, "description", ""),
         skills: Map.get(manifest, "skills", ""),
         capabilities: module.capabilities(),
         max_concurrency: manifest["maxConcurrency"],
         rate_limit_per_minute: manifest["rateLimitPerMinute"],
         failure_threshold: manifest["failureThreshold"],
         health_check_interval_ms: manifest["healthCheckIntervalMs"] || 60_000,
         topology: parse_topology(manifest["topology"])
       }}
    end
  end

  defp parse_otp_application(nil), do: {:error, :missing_otp_application}

  defp parse_otp_application(name) when is_binary(name) do
    {:ok, String.to_atom(name)}
  end

  defp parse_topology("standalone"), do: :standalone
  defp parse_topology("distributed"), do: :distributed
  defp parse_topology(_), do: :any
end

defmodule Contexla.Adapters.Sdk.Validator do
  @moduledoc "Validates that a module correctly implements the Adapter behaviour."

  alias Contexla.Adapters.Sdk.Definition

  @spec validate_module(module()) :: {:ok, Definition.t()} | {:error, term()}
  def validate_module(module) when is_atom(module) do
    with true <- Code.ensure_loaded?(module),
         true <- function_exported?(module, :adapter_key, 0),
         true <- function_exported?(module, :adapter_version, 0),
         true <- function_exported?(module, :label, 0),
         true <- function_exported?(module, :connection_fields, 0),
         true <- function_exported?(module, :fetch, 2),
         true <- function_exported?(module, :__manifest__, 0) do
      build_definition(module, module.__manifest__())
    else
      false -> {:error, :invalid_adapter_module}
    end
  end

  defp build_definition(module, manifest) do
    with {:ok, otp_app} <- parse_otp_application(manifest["otpApplication"]) do
      {:ok,
       %Definition{
         id: manifest["adapterId"],
         adapter_key: module.adapter_key(),
         name: manifest["name"] || module.adapter_key(),
         version: module.adapter_version(),
         otp_application: otp_app,
         entry_module: module
       }}
    end
  end

  defp parse_otp_application(nil), do: {:error, :missing_otp_application}

  defp parse_otp_application(name) when is_binary(name) do
    {:ok, String.to_atom(name)}
  end
end

defmodule Contexla.Applications.Sdk.Validator do
  @moduledoc """
  Validates a compiled Application package module against its Definition.
  The Definition is derived from the manifest, so only the entry_module
  identity and runtime callbacks are checked here.
  """

  alias Contexla.Applications.Sdk.Definition

  @required_callbacks [
    definition: 0,
    validate_instance_config: 1,
    available_operations: 0
  ]

  @view_callbacks [
    settings_data: 2,
    validate_config: 3,
    settings: 1,
    load_data: 3,
    render: 1
  ]

  @spec validate_module(module()) :: {:ok, Definition.t()} | {:error, term()}
  def validate_module(module) when is_atom(module) do
    with :ok <- ensure_loaded(module),
         :ok <- ensure_callbacks(module),
         %Definition{} = definition <- module.definition(),
         :ok <- Definition.validate(definition),
         :ok <- validate_view_modules(definition.views) do
      {:ok, definition}
    else
      {:error, _reason} = error -> error
      value -> {:error, {:invalid_definition, value}}
    end
  end

  defp ensure_loaded(module) do
    case Code.ensure_loaded(module) do
      {:module, ^module} -> :ok
      {:error, reason} -> {:error, {:module_not_loaded, reason}}
    end
  end

  defp ensure_callbacks(module) do
    case Enum.reject(@required_callbacks, fn {name, arity} ->
           function_exported?(module, name, arity)
         end) do
      [] -> :ok
      missing -> {:error, {:missing_callbacks, missing}}
    end
  end

  defp validate_view_modules(views) do
    Enum.reduce_while(views, :ok, fn view, :ok ->
      case Code.ensure_loaded(view.module) do
        {:module, _} ->
          missing =
            Enum.reject(@view_callbacks, fn {name, arity} ->
              function_exported?(view.module, name, arity)
            end)

          if missing == [] do
            {:cont, :ok}
          else
            {:halt, {:error, {:view_missing_callbacks, view.id, missing}}}
          end

        {:error, reason} ->
          {:halt, {:error, {:view_module_not_loaded, view.id, reason}}}
      end
    end)
  end
end

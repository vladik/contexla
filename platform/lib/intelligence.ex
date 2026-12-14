defmodule Contexla.Platform.Intelligence do
  @moduledoc """
  Runtime access to registered intelligence providers.

  Providers are registered via config:

      config :contexla, intelligence_providers: [
        Contexla.Intelligence.Providers.Anthropic.Provider
      ]

  Each entry must implement `Contexla.Intelligence.Providers.Sdk.Provider`.
  """

  @doc "Returns all registered provider modules with their metadata."
  def providers do
    :contexla
    |> Application.get_env(:intelligence_providers, [])
    |> Enum.map(fn module ->
      %{
        key: module.provider_key(),
        label: module.label(),
        models: module.models(),
        module: module
      }
    end)
  end

  @doc "Fetches a provider by its key string."
  @spec fetch_provider(String.t()) :: {:ok, map()} | {:error, :not_found}
  def fetch_provider(key) do
    case Enum.find(providers(), &(&1.key == key)) do
      nil -> {:error, :not_found}
      provider -> {:ok, provider}
    end
  end

  @doc "Returns the first registered provider, or nil."
  @spec default_provider() :: map() | nil
  def default_provider do
    List.first(providers())
  end
end

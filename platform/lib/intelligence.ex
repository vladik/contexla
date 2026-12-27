defmodule Contexla.Platform.Intelligence do
  @moduledoc """
  Runtime access to registered intelligence providers.

  Providers are registered via config:

      config :contexla, intelligence_providers: [
        Contexla.Intelligence.Providers.Anthropic.Provider
      ]

  Each entry must implement `Contexla.Intelligence.Providers.Sdk.Provider`.
  """

  alias Contexla.Platform.Secrets
  alias Contexla.Platform.Identity.UserContext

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

  # ── Provider credential management ──────────────────────────────────────────

  @doc "Assigns an API key Secret to a provider. Requires admin context."
  def assign_provider_credential(%UserContext{} = ctx, provider_key, secret_id) do
    Secrets.assign(ctx, secret_id, "intelligence_provider", provider_key, "api_key")
  end

  @doc "Removes the API key Secret assignment for a provider. Requires admin context."
  def unassign_provider_credential(%UserContext{} = ctx, provider_key) do
    Secrets.unassign(ctx, "intelligence_provider", provider_key, "api_key")
  end

  @doc "Returns :assigned or :unassigned for a provider's api_key slot."
  @spec get_provider_credential_status(String.t()) :: :assigned | :unassigned
  def get_provider_credential_status(provider_key) do
    case Secrets.get_usage_for_slot("intelligence_provider", provider_key, "api_key") do
      {:ok, _} -> :assigned
      {:error, :not_found} -> :unassigned
    end
  end
end

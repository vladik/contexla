defmodule Contexla.Applications.Sdk.BrowsingServices do
  @moduledoc """
  Optional browsing-domain service contract for Applications that use browser-based execution.

  Injected separately from `PlatformServices` so Applications without browser
  requirements remain completely unaware of this interface.
  """

  @callback list_browser_profiles(instance_id :: binary()) :: [map()]
  @callback get_browser_profile(instance_id :: binary(), profile_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_identity_profiles(instance_id :: binary()) :: [map()]
  @callback get_identity_profile(instance_id :: binary(), identity_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_session_profiles(instance_id :: binary()) :: [map()]
  @callback get_session_profile(instance_id :: binary(), session_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_browser_scenarios(instance_id :: binary()) :: [map()]
  @callback get_browser_scenario(instance_id :: binary(), scenario_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_routing_profiles(instance_id :: binary()) :: [map()]
  @callback get_routing_profile(instance_id :: binary(), routing_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}
end

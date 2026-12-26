defmodule Contexla.Applications.Sdk.BrowsingServices do
  @moduledoc """
  Optional browsing-domain service contract for Applications that use browser-based execution.

  Injected separately from `PlatformServices` so Applications without browser
  requirements remain completely unaware of this interface.

  All `get_*` functions enforce authorization for the requesting instance.
  Unauthorized access returns `{:error, :unauthorized}` — never a silent fallback.
  `get_session_profile` additionally cascades authorization checks to the
  referenced Identity and BrowserScenario.
  """

  @callback list_browser_profiles(instance_id :: binary()) :: [map()]
  @callback get_browser_profile(instance_id :: binary(), profile_id :: binary()) ::
              {:ok, map()} | {:error, :not_found}

  @callback list_identity_profiles(instance_id :: binary()) :: [map()]
  @callback get_identity_profile(instance_id :: binary(), identity_id :: binary()) ::
              {:ok, map()} | {:error, :not_found | :unauthorized}

  @callback list_session_profiles(instance_id :: binary()) :: [map()]
  @callback get_session_profile(instance_id :: binary(), session_id :: binary()) ::
              {:ok, map()} | {:error, :not_found | :unauthorized}

  @callback list_browser_scenarios(instance_id :: binary()) :: [map()]
  @callback get_browser_scenario(instance_id :: binary(), scenario_id :: binary()) ::
              {:ok, map()} | {:error, :not_found | :unauthorized}

  @callback list_routing_profiles(instance_id :: binary()) :: [map()]
  @callback get_routing_profile(instance_id :: binary(), routing_id :: binary()) ::
              {:ok, map()} | {:error, :not_found | :unauthorized}

  @doc """
  Resolves an opaque credential reference to its actual value.

  `ref` is an opaque string stored in an IdentityProfile config field (e.g.
  `bearer_token_ref`, `basic_auth.password_ref`). The platform resolves it
  against its credential store (initially an identity transform; future
  implementations may resolve against a vault).

  Returns `{:ok, value}` on success or `{:error, :unresolvable}` if the
  reference cannot be resolved.
  """
  @callback resolve_credential_ref(instance_id :: binary(), ref :: String.t()) ::
              {:ok, String.t()} | {:error, :unresolvable}

  @optional_callbacks resolve_credential_ref: 2
end

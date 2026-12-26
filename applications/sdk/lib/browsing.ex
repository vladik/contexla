defmodule Contexla.Applications.Sdk.Browsing do
  @moduledoc """
  Typed access to the browsing-domain services supplied by the Contexla host.

  Applications that use browser-based execution call these functions instead of
  depending on platform modules directly. Requires `:browsing` to be configured
  in the `contexla_application_sdk` services map.
  """

  @otp_app :contexla_application_sdk

  @spec list_browser_profiles(binary()) :: [map()]
  def list_browser_profiles(instance_id), do: browsing().list_browser_profiles(instance_id)

  @spec get_browser_profile(binary(), binary()) :: {:ok, map()} | {:error, :not_found}
  def get_browser_profile(instance_id, profile_id),
    do: browsing().get_browser_profile(instance_id, profile_id)

  @spec list_identity_profiles(binary()) :: [map()]
  def list_identity_profiles(instance_id), do: browsing().list_identity_profiles(instance_id)

  @spec get_identity_profile(binary(), binary()) ::
          {:ok, map()} | {:error, :not_found | :unauthorized}
  def get_identity_profile(instance_id, identity_id),
    do: browsing().get_identity_profile(instance_id, identity_id)

  @spec list_session_profiles(binary()) :: [map()]
  def list_session_profiles(instance_id), do: browsing().list_session_profiles(instance_id)

  @spec get_session_profile(binary(), binary()) ::
          {:ok, map()} | {:error, :not_found | :unauthorized}
  def get_session_profile(instance_id, session_id),
    do: browsing().get_session_profile(instance_id, session_id)

  @spec list_browser_scenarios(binary()) :: [map()]
  def list_browser_scenarios(instance_id), do: browsing().list_browser_scenarios(instance_id)

  @spec get_browser_scenario(binary(), binary()) ::
          {:ok, map()} | {:error, :not_found | :unauthorized}
  def get_browser_scenario(instance_id, scenario_id),
    do: browsing().get_browser_scenario(instance_id, scenario_id)

  @spec list_routing_profiles(binary()) :: [map()]
  def list_routing_profiles(instance_id), do: browsing().list_routing_profiles(instance_id)

  @spec get_routing_profile(binary(), binary()) ::
          {:ok, map()} | {:error, :not_found | :unauthorized}
  def get_routing_profile(instance_id, routing_id),
    do: browsing().get_routing_profile(instance_id, routing_id)

  defp browsing do
    @otp_app
    |> Application.fetch_env!(:services)
    |> Map.fetch!(:browsing)
  end
end

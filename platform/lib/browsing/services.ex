defmodule Contexla.Platform.Browsing.Services do
  @moduledoc "Browsing-domain services exposed to Applications through the Browsing SDK."

  @behaviour Contexla.Applications.Sdk.BrowsingServices

  alias Contexla.Platform.Browsing

  @impl true
  def list_browser_profiles(instance_id) do
    Browsing.list_browser_profiles(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, preset: &1.preset, config: &1.config})
  end

  @impl true
  def get_browser_profile(_instance_id, profile_id) do
    case Browsing.get_browser_profile(profile_id) do
      {:ok, p} -> {:ok, %{id: p.id, name: p.name, preset: p.preset, config: p.config}}
      {:error, :not_found} = err -> err
    end
  end

  @impl true
  def list_identity_profiles(instance_id) do
    Browsing.list_identity_profiles(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, mode: &1.mode, config: &1.config})
  end

  @impl true
  def get_identity_profile(_instance_id, identity_id) do
    case Browsing.get_identity_profile(identity_id) do
      {:ok, p} -> {:ok, %{id: p.id, name: p.name, mode: p.mode, config: p.config}}
      {:error, :not_found} = err -> err
    end
  end

  @impl true
  def list_session_profiles(instance_id) do
    Browsing.list_session_profiles(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, identity_id: &1.identity_id,
                   browser_scenario_id: &1.browser_scenario_id, config: &1.config})
  end

  @impl true
  def get_session_profile(_instance_id, session_id) do
    case Browsing.get_session_profile(session_id) do
      {:ok, s} ->
        {:ok, %{id: s.id, name: s.name, identity_id: s.identity_id,
                browser_scenario_id: s.browser_scenario_id, config: s.config}}
      {:error, :not_found} = err -> err
    end
  end

  @impl true
  def list_browser_scenarios(instance_id) do
    Browsing.list_browser_scenarios(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, description: &1.description,
                   steps: &1.steps, variables: &1.variables, version: &1.version})
  end

  @impl true
  def get_browser_scenario(instance_id, scenario_id) do
    case Browsing.get_browser_scenario(instance_id, scenario_id) do
      {:ok, s} ->
        {:ok, %{id: s.id, name: s.name, description: s.description,
                steps: s.steps, variables: s.variables, version: s.version}}
      {:error, :not_found} = err -> err
    end
  end

  @impl true
  def list_routing_profiles(instance_id) do
    Browsing.list_routing_profiles(instance_id)
    |> Enum.map(&%{id: &1.id, name: &1.name, config: &1.config})
  end

  @impl true
  def get_routing_profile(_instance_id, routing_id) do
    case Browsing.get_routing_profile(routing_id) do
      {:ok, p} -> {:ok, %{id: p.id, name: p.name, config: p.config}}
      {:error, :not_found} = err -> err
    end
  end
end

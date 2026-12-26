defmodule Contexla.Platform.Browsing.Services do
  @moduledoc "Browsing-domain services exposed to Applications through the Browsing SDK."

  @behaviour Contexla.Applications.Sdk.BrowsingServices

  alias Contexla.Platform.Browsing

  # ── Browser profiles (always shared — no authorization check needed) ────────

  @impl true
  def list_browser_profiles(_instance_id) do
    Browsing.list_browser_profiles()
    |> Enum.map(&browser_map/1)
  end

  @impl true
  def get_browser_profile(_instance_id, profile_id) do
    case Browsing.get_browser_profile(profile_id) do
      {:ok, p} -> {:ok, browser_map(p)}
      {:error, :not_found} = err -> err
    end
  end

  # ── Identity profiles (default: restricted) ─────────────────────────────────

  @impl true
  def list_identity_profiles(instance_id) do
    Browsing.list_identity_profiles()
    |> Enum.filter(&authorized?(&1, instance_id))
    |> Enum.map(&identity_map/1)
  end

  @impl true
  def get_identity_profile(instance_id, identity_id) do
    with {:ok, p} <- Browsing.get_identity_profile(identity_id),
         :ok <- require_authorized(p, instance_id) do
      {:ok, identity_map(p)}
    end
  end

  # ── Session profiles (default: restricted; cascades to identity + scenario) ─

  @impl true
  def list_session_profiles(instance_id) do
    Browsing.list_session_profiles()
    |> Enum.filter(fn s ->
      authorized?(s, instance_id) and
        identity_accessible?(s.identity_id, instance_id) and
        scenario_accessible?(s.browser_scenario_id, instance_id)
    end)
    |> Enum.map(&session_map/1)
  end

  @impl true
  def get_session_profile(instance_id, session_id) do
    with {:ok, s} <- Browsing.get_session_profile(session_id),
         :ok <- require_authorized(s, instance_id),
         :ok <- check_identity_authorized(s.identity_id, instance_id),
         :ok <- check_scenario_authorized(s.browser_scenario_id, instance_id) do
      {:ok, session_map(s)}
    end
  end

  # ── Browser scenarios (default: shared) ─────────────────────────────────────

  @impl true
  def list_browser_scenarios(instance_id) do
    Browsing.list_browser_scenarios()
    |> Enum.filter(&authorized?(&1, instance_id))
    |> Enum.map(&scenario_map/1)
  end

  @impl true
  def get_browser_scenario(instance_id, scenario_id) do
    with {:ok, s} <- Browsing.get_browser_scenario(scenario_id),
         :ok <- require_authorized(s, instance_id) do
      {:ok, scenario_map(s)}
    end
  end

  # ── Routing profiles (default: shared) ──────────────────────────────────────

  @impl true
  def list_routing_profiles(instance_id) do
    Browsing.list_routing_profiles()
    |> Enum.filter(&authorized?(&1, instance_id))
    |> Enum.map(&routing_map/1)
  end

  @impl true
  def get_routing_profile(instance_id, routing_id) do
    with {:ok, p} <- Browsing.get_routing_profile(routing_id),
         :ok <- require_authorized(p, instance_id) do
      {:ok, routing_map(p)}
    end
  end

  @impl true
  def resolve_credential_ref(_instance_id, ref) when is_binary(ref) and ref != "" do
    alias Contexla.Platform.Credentials

    if Credentials.ref?(ref) do
      case Credentials.resolve(ref) do
        {:ok, _} = ok -> ok
        {:error, _} -> {:error, :unresolvable}
      end
    else
      # Ref is a literal value (identity profiles created before the credentials
      # store was introduced). Return as-is — a future migration can backfill these.
      {:ok, ref}
    end
  end

  def resolve_credential_ref(_instance_id, _ref), do: {:error, :unresolvable}

  # ── Authorization helpers ────────────────────────────────────────────────────

  # Browser profiles have no access_mode — always shared.
  defp authorized?(%{access_mode: :shared}, _instance_id), do: true
  defp authorized?(%{access_mode: :restricted, authorized_instance_ids: []}, _instance_id), do: false
  defp authorized?(%{access_mode: :restricted, authorized_instance_ids: ids}, instance_id),
    do: instance_id in ids

  defp require_authorized(resource, instance_id) do
    if authorized?(resource, instance_id), do: :ok, else: {:error, :unauthorized}
  end

  defp check_identity_authorized(nil, _instance_id), do: :ok
  defp check_identity_authorized(identity_id, instance_id) do
    case Browsing.get_identity_profile(identity_id) do
      {:ok, identity} -> require_authorized(identity, instance_id)
      {:error, :not_found} = err -> err
    end
  end

  defp check_scenario_authorized(nil, _instance_id), do: :ok
  defp check_scenario_authorized(scenario_id, instance_id) do
    case Browsing.get_browser_scenario(scenario_id) do
      {:ok, scenario} -> require_authorized(scenario, instance_id)
      {:error, :not_found} = err -> err
    end
  end

  # Boolean versions for list filtering (missing referenced resources exclude the session)
  defp identity_accessible?(nil, _instance_id), do: true
  defp identity_accessible?(identity_id, instance_id) do
    case Browsing.get_identity_profile(identity_id) do
      {:ok, identity} -> authorized?(identity, instance_id)
      {:error, :not_found} -> false
    end
  end

  defp scenario_accessible?(nil, _instance_id), do: true
  defp scenario_accessible?(scenario_id, instance_id) do
    case Browsing.get_browser_scenario(scenario_id) do
      {:ok, scenario} -> authorized?(scenario, instance_id)
      {:error, :not_found} -> false
    end
  end

  # ── Map projections (platform structs → plain maps for the SDK boundary) ────

  defp browser_map(p), do: %{id: p.id, name: p.name, preset: p.preset, config: p.config}

  defp identity_map(p),
    do: %{id: p.id, name: p.name, mode: p.mode, config: p.config}

  defp session_map(s),
    do: %{id: s.id, name: s.name, identity_id: s.identity_id,
          browser_scenario_id: s.browser_scenario_id, config: s.config}

  defp scenario_map(s),
    do: %{id: s.id, name: s.name, description: s.description,
          steps: s.steps, variables: s.variables, version: s.version}

  defp routing_map(p), do: %{id: p.id, name: p.name, config: p.config}
end

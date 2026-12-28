defmodule Contexla.Platform.Browsing do
  @moduledoc """
  Public facade for the Browsing domain.

  Manages browser configuration, authentication identities, session state,
  routing profiles, and reusable navigation scenarios used by browser-based
  execution across all Applications.

  ## Profiles

  - **Browser** — device and viewport configuration (width, height, user agent,
    locale, touch). Platform-wide; always shared.
  - **Identity** — how the browser identifies itself to target systems: HTTP
    headers, auth cookies, bearer tokens, basic auth, authorized origins.
    Authentication credentials are stored as Secrets and resolved by the
    DispatchWorker at execution time. Default access: restricted.
  - **Session** — composes an Identity and a BrowserScenario into a reusable
    visitor state context. Captures consent cookies, localStorage, session
    lifecycle, and isolation policy. Default access: restricted.
  - **Routing** — backend discovery and affinity configuration for load-balanced
    targets. Data model only; wired to execution in a future phase.
    Default access: shared.

  ## Scenarios

  - **Browser** — versioned, reusable sequences of browser actions (navigate,
    fill, click, assert, execute_js, etc.). Version is incremented on each
    update; execution records the version used for auditability.
    Default access: shared.

  ## Authorization

  All entities are platform-level (no instance ownership). Access is controlled
  by `access_mode` (`:shared` | `:restricted`) and `authorized_instance_ids`.
  This facade returns raw structs without filtering — authorization is enforced
  by `Browsing.Services` at the SDK boundary.

  ## Identity credential lifecycle

  Identity Profile authentication secrets (bearer tokens, basic auth credentials) are
  stored in `Contexla.Platform.Secrets` and assigned to the profile's
  `"browsing_identity"` / `profile_id` / `"authentication"` usage slot.

  Admin context (`UserContext` with `role: :admin`) is required for all credential
  management operations. Credential resolution at execution time happens in the
  DispatchWorker via `Secrets.resolve_for_use/3`.
  """

  alias Contexla.Platform.{Repo, Secrets}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Browsing.Profiles.{Browsers, Identities, Sessions, Routings}
  alias Contexla.Platform.Browsing.Scenarios.Browsers, as: BrowserScenarios

  # ── Browser profiles ────────────────────────────────────────────────────────

  def list_browser_profiles, do: Browsers.list()

  def get_browser_profile(id), do: Browsers.get(id)

  def create_browser_profile(attrs), do: Browsers.create(attrs)

  def update_browser_profile(profile, attrs), do: Browsers.update(profile, attrs)

  def delete_browser_profile(profile), do: Browsers.delete(profile)

  # ── Identity profiles ────────────────────────────────────────────────────────

  def list_identity_profiles, do: Identities.list()

  def get_identity_profile(id), do: Identities.get(id)

  def create_identity_profile(%UserContext{role: :admin} = ctx, attrs) do
    {attrs, auth_input} = extract_auth_input(attrs)

    Repo.transaction(fn ->
      with {:ok, identity} <- Identities.create(attrs),
           :ok <- assign_auth_secret(ctx, identity, auth_input) do
        identity
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def create_identity_profile(%UserContext{}, _attrs), do: {:error, :unauthorized}

  def update_identity_profile(%UserContext{role: :admin} = ctx, identity, attrs) do
    {attrs, auth_input} = extract_auth_input(attrs)

    Repo.transaction(fn ->
      with {:ok, identity} <- Identities.update(identity, attrs),
           :ok <- assign_auth_secret(ctx, identity, auth_input) do
        identity
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def update_identity_profile(%UserContext{}, _identity, _attrs), do: {:error, :unauthorized}

  def delete_identity_profile(profile) do
    Repo.transaction(fn ->
      case Secrets.unassign_resource("browsing_identity", profile.id) do
        :ok -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end

      case Identities.delete(profile) do
        {:ok, _} -> profile
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def resolve_identity_auth(profile_id) do
    Secrets.resolve_for_use("browsing_identity", profile_id, "authentication")
  end

  # ── Session profiles ─────────────────────────────────────────────────────────

  def list_session_profiles, do: Sessions.list()

  def get_session_profile(id), do: Sessions.get(id)

  def create_session_profile(attrs), do: Sessions.create(attrs)

  def update_session_profile(session, attrs), do: Sessions.update(session, attrs)

  def delete_session_profile(session), do: Sessions.delete(session)

  # ── Routing profiles ─────────────────────────────────────────────────────────

  def list_routing_profiles, do: Routings.list()

  def get_routing_profile(id), do: Routings.get(id)

  def create_routing_profile(attrs), do: Routings.create(attrs)

  def update_routing_profile(profile, attrs), do: Routings.update(profile, attrs)

  def delete_routing_profile(profile), do: Routings.delete(profile)

  # ── Browser scenarios ────────────────────────────────────────────────────────

  def list_browser_scenarios, do: BrowserScenarios.list()

  def get_browser_scenario(id), do: BrowserScenarios.get(id)

  def create_browser_scenario(attrs), do: BrowserScenarios.create(attrs)

  def update_browser_scenario(scenario, attrs), do: BrowserScenarios.update(scenario, attrs)

  def delete_browser_scenario(scenario), do: BrowserScenarios.delete(scenario)

  # ── Auth secret helpers (private) ────────────────────────────────────────────

  # Extracts inline credential create fields from attrs, returning cleaned attrs
  # and an auth_input descriptor for assign_auth_secret/3.
  defp extract_auth_input(attrs) do
    config = Map.get(attrs, "config") || Map.get(attrs, :config)

    if is_nil(config) do
      {attrs, {:keep}}
    else
      config = normalize_config_keys(config)

      auth_secret_id = Map.get(attrs, "auth_secret_id") || Map.get(attrs, :auth_secret_id)

      bearer_token = Map.get(config, "bearer_token")
      basic_auth = normalize_config_keys(Map.get(config, "basic_auth") || %{})
      basic_username = Map.get(basic_auth, "username")
      basic_password = Map.get(basic_auth, "password")

      clean_basic_auth =
        basic_auth
        |> Map.delete("password")
        |> Map.delete("username")

      clean_config =
        config
        |> Map.delete("bearer_token")
        |> then(fn c ->
          if map_size(clean_basic_auth) == 0,
            do: Map.delete(c, "basic_auth"),
            else: Map.put(c, "basic_auth", clean_basic_auth)
        end)
        |> normalize_authorized_origins()

      config_key = if Map.has_key?(attrs, "config"), do: "config", else: :config

      clean_attrs =
        attrs
        |> Map.put(config_key, clean_config)
        |> Map.delete("auth_secret_id")
        |> Map.delete(:auth_secret_id)

      auth_mode_from_config = Map.get(clean_config, "auth_mode")

      auth_input =
        cond do
          # Inline create always wins — most explicit signal from the form.
          is_binary(bearer_token) && bearer_token != "" ->
            {:new_bearer, bearer_token}

          is_binary(basic_password) && basic_password != "" ->
            {:new_basic, basic_username || "", basic_password}

          # Explicit "none" mode from the auth_mode select — clears all credentials.
          # Checked before picker so selecting auth_mode:none with a preloaded picker
          # value still results in a clear.
          auth_mode_from_config == "none" ->
            {:clear}

          # Specific secret selected from picker — assign it.
          is_binary(auth_secret_id) && auth_secret_id not in ["", "none"] ->
            {:secret_id, auth_secret_id}

          # Picker set to "none" explicitly — clear the assignment.
          auth_secret_id == "none" ->
            {:clear}

          true ->
            {:keep}
        end

      # Keep auth_mode in config for {:secret_id} and {:keep} — the form's auth_mode select
      # is preserved as-is in clean_config (not stripped above). Only override for inline
      # create or clear so the UI summary and DispatchWorker stay in sync.
      clean_attrs =
        case auth_input do
          {:clear} ->
            Map.update!(clean_attrs, config_key, &Map.delete(&1, "auth_mode"))

          {:new_bearer, _} ->
            Map.update!(clean_attrs, config_key, &Map.put(&1, "auth_mode", "bearer"))

          {:new_basic, _, _} ->
            Map.update!(clean_attrs, config_key, &Map.put(&1, "auth_mode", "basic"))

          _ ->
            clean_attrs
        end

      {clean_attrs, auth_input}
    end
  end

  defp assign_auth_secret(_ctx, _identity, {:keep}), do: :ok

  defp assign_auth_secret(ctx, identity, {:clear}) do
    case Secrets.unassign(ctx, "browsing_identity", identity.id, "authentication") do
      :ok -> :ok
      {:error, :not_found} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp assign_auth_secret(ctx, identity, {:secret_id, id}) do
    case Secrets.assign(ctx, id, "browsing_identity", identity.id, "authentication") do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp assign_auth_secret(ctx, identity, {:new_bearer, token}) do
    create_and_assign_auth_secret(ctx, identity, %{"auth_mode" => "bearer", "token" => token})
  end

  defp assign_auth_secret(ctx, identity, {:new_basic, username, password}) do
    create_and_assign_auth_secret(ctx, identity, %{
      "auth_mode" => "basic",
      "username" => username,
      "password" => password
    })
  end

  defp create_and_assign_auth_secret(ctx, identity, payload) do
    suffix = System.unique_integer([:positive, :monotonic])
    secret_name = "identity-#{identity.id}-auth-#{suffix}"

    with {:ok, meta} <- Secrets.create(ctx, %{name: secret_name}, payload),
         {:ok, _} <-
           Secrets.assign(ctx, meta.id, "browsing_identity", identity.id, "authentication") do
      :ok
    end
  end

  # Normalizes the authorized_origins value from a textarea newline-separated string to a
  # list of trimmed, non-empty origin strings. Already-a-list values are passed through.
  defp normalize_authorized_origins(config) do
    case Map.get(config, "authorized_origins") do
      s when is_binary(s) ->
        origins =
          s
          |> String.split("\n", trim: true)
          |> Enum.map(&String.trim/1)
          |> Enum.reject(&(&1 == ""))

        Map.put(config, "authorized_origins", origins)

      _ ->
        config
    end
  end

  defp normalize_config_keys(config) when is_map(config) do
    Map.new(config, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end
end

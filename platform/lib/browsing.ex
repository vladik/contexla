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
    headers, auth cookies, basic auth, bearer tokens, authorized origins.
    Credentials are stored as opaque references resolved at execution time.
    Default access: restricted.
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

  Identity Profile credentials (bearer tokens, basic auth passwords) are stored
  in `Contexla.Platform.Credentials` as encrypted, opaque references. The
  `create_identity_profile/1`, `update_identity_profile/2`, and
  `delete_identity_profile/1` functions manage credential persistence within a
  database transaction so that profile creation and credential storage are always
  atomic. Credential `access_mode` and `authorized_instance_ids` are always kept
  in sync with the owning Identity Profile's access control settings.
  """

  require Logger

  alias Contexla.Platform.{Repo, Credentials}
  alias Contexla.Platform.Browsing.Profiles.{Browsers, Identities, Sessions, Routings}
  alias Contexla.Platform.Browsing.Scenarios.Browsers, as: BrowserScenarios

  # ── Browser profiles ────────────────────────────────────────────────────────

  def list_browser_profiles, do: Browsers.list()

  def get_browser_profile(id), do: Browsers.get(id)

  def create_browser_profile(attrs), do: Browsers.create(attrs)

  def update_browser_profile(profile, attrs), do: Browsers.update(profile, attrs)

  def delete_browser_profile(profile), do: Browsers.delete(profile)

  # ── Identity profiles ────────────────────────────────────────────────────────
  #
  # Credential values in `attrs["config"]["bearer_token_ref"]` and
  # `attrs["config"]["basic_auth"]["password_ref"]` are intercepted here:
  # - Non-empty non-ref string → store via Credentials.replace; config gets ref.
  # - Existing "$secret:<uuid>" ref or blank → keep the existing ref unchanged.
  # - Legacy plaintext in existing config → auto-migrated to credential store.
  #
  # All DB writes (profile insert/update + credential insert/delete) are wrapped
  # in a single Repo.transaction so failures roll back atomically.

  def list_identity_profiles, do: Identities.list()

  def get_identity_profile(id), do: Identities.get(id)

  def create_identity_profile(attrs) do
    {attrs, cred_inputs} = extract_cred_inputs(attrs, %{})

    Repo.transaction(fn ->
      with {:ok, identity} <- Identities.create(attrs),
           {:ok, identity} <- store_and_link_credentials(identity, cred_inputs) do
        identity
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def update_identity_profile(identity, attrs) do
    {attrs, cred_inputs} = extract_cred_inputs(attrs, identity.config || %{})

    Repo.transaction(fn ->
      with {:ok, identity} <- Identities.update(identity, attrs),
           _ <-
             Credentials.update_authorization_for_resource(
               "identity_profile",
               identity.id,
               identity.authorized_instance_ids || [],
               identity.access_mode || :restricted
             ),
           {:ok, identity} <- store_and_link_credentials(identity, cred_inputs) do
        identity
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def delete_identity_profile(profile) do
    Repo.transaction(fn ->
      Credentials.delete_for_resource("identity_profile", profile.id)

      case Identities.delete(profile) do
        {:ok, _} -> profile
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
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

  # ── Credential helpers (private) ─────────────────────────────────────────────

  # Separates raw credential values from the config attrs.
  #
  # Returns {cleaned_attrs, cred_inputs} where:
  # - cleaned_attrs has credential config fields set to their existing refs (or nil)
  # - cred_inputs has {:keep, ref}, {:new, plaintext}, or {:migrate, legacy_literal}
  #   for bearer_token and basic_auth_password
  #
  # When no config key is present in attrs (e.g. a name-only or authorization-only
  # update), attrs is returned unchanged and both cred_inputs entries are {:keep, ...}
  # so existing credential refs are preserved and no additional DB write is issued.
  # Both string and atom config keys are supported.
  defp extract_cred_inputs(attrs, existing_config) do
    {config, config_key} =
      cond do
        Map.has_key?(attrs, "config") -> {attrs["config"] || %{}, "config"}
        Map.has_key?(attrs, :config) -> {attrs[:config] || %{}, :config}
        true -> {nil, nil}
      end

    config = normalize_cred_keys(config)

    existing_bearer = Map.get(existing_config, "bearer_token_ref")
    existing_password = get_in(existing_config, ["basic_auth", "password_ref"])

    if is_nil(config_key) do
      # No config in attrs — leave attrs unchanged; keep all existing credential refs.
      cred_inputs = %{
        "bearer_token" => {:keep, existing_bearer},
        "basic_auth_password" => {:keep, existing_password}
      }

      {attrs, cred_inputs}
    else
      bearer_input = Map.get(config, "bearer_token_ref")
      password_input = get_in(config, ["basic_auth", "password_ref"])

      bearer_cred = classify_cred(bearer_input, existing_bearer)
      password_cred = classify_cred(password_input, existing_password)

      # Normalize config: set credential fields to their appropriate placeholder
      # so the initial identity insert stores a clean config (refs restored after).
      config =
        config
        |> set_config_cred("bearer_token_ref", bearer_cred, existing_bearer)
        |> set_nested_config_cred(
          ["basic_auth", "password_ref"],
          password_cred,
          existing_password
        )

      cred_inputs = %{"bearer_token" => bearer_cred, "basic_auth_password" => password_cred}

      {Map.put(attrs, config_key, config), cred_inputs}
    end
  end

  # :keep — no change needed; :new/:migrate — clear the field (ref assigned after insert)
  defp set_config_cred(config, field, {:keep, nil}, _), do: Map.delete(config, field)
  defp set_config_cred(config, field, {:keep, ref}, _), do: Map.put(config, field, ref)
  defp set_config_cred(config, field, _, _), do: Map.put(config, field, nil)

  defp set_nested_config_cred(config, [parent, field], {:keep, nil}, _) do
    case Map.get(config, parent) do
      nil -> config
      ba -> Map.put(config, parent, Map.delete(ba, field))
    end
  end

  defp set_nested_config_cred(config, [parent, field], {:keep, ref}, _) do
    Map.update(config, parent, %{field => ref}, fn ba -> Map.put(ba || %{}, field, ref) end)
  end

  defp set_nested_config_cred(config, [parent, field], _, _) do
    Map.update(config, parent, %{field => nil}, fn ba -> Map.put(ba || %{}, field, nil) end)
  end

  defp classify_cred(input, existing_ref) do
    cond do
      # New plaintext value entered by the user
      is_binary(input) and input != "" and not Credentials.ref?(input) ->
        {:new, input}

      # Existing ref passed through (defensive — password fields always submit "")
      is_binary(input) and Credentials.ref?(input) ->
        {:keep, input}

      # Blank input — check what exists in the database
      is_nil(existing_ref) or existing_ref == "" ->
        {:keep, nil}

      Credentials.ref?(existing_ref) ->
        {:keep, existing_ref}

      # Legacy literal value in the database config — migrate it on next save
      true ->
        {:migrate, existing_ref}
    end
  end

  # Stores new credentials (if any) with the identity's ID as resource_id,
  # then updates the identity config with the resulting refs.
  defp store_and_link_credentials(identity, cred_inputs) do
    cred_opts = [
      access_mode: identity.access_mode || :restricted,
      authorized_instance_ids: identity.authorized_instance_ids || []
    ]

    config = identity.config || %{}

    with {:ok, bearer_ref} <-
           apply_cred(
             "identity_profile",
             identity.id,
             "bearer_token",
             Map.get(cred_inputs, "bearer_token"),
             cred_opts
           ),
         {:ok, password_ref} <-
           apply_cred(
             "identity_profile",
             identity.id,
             "basic_auth_password",
             Map.get(cred_inputs, "basic_auth_password"),
             cred_opts
           ) do
      new_config =
        config
        |> put_cred_ref("bearer_token_ref", bearer_ref)
        |> put_nested_cred_ref("basic_auth", "password_ref", password_ref)

      if new_config == config do
        {:ok, identity}
      else
        identity |> Ecto.Changeset.change(config: new_config) |> Repo.update()
      end
    end
  end

  defp apply_cred(_resource_type, _resource_id, _key, {:keep, ref}, _opts) do
    {:ok, ref}
  end

  defp apply_cred(resource_type, resource_id, key, {:new, value}, opts) do
    case Credentials.replace(resource_type, resource_id, key, value, opts) do
      {:ok, _} = ok ->
        ok

      {:error, reason} ->
        Logger.warning("Browsing: failed to store credential #{key}: #{inspect(reason)}")
        {:error, :credential_store_failed}
    end
  end

  defp apply_cred(resource_type, resource_id, key, {:migrate, literal}, opts) do
    # Migrate legacy plaintext credential to secure storage
    apply_cred(resource_type, resource_id, key, {:new, literal}, opts)
  end

  defp put_cred_ref(config, _field, nil), do: config
  defp put_cred_ref(config, field, ref), do: Map.put(config, field, ref)

  defp put_nested_cred_ref(config, _parent, _field, nil), do: config

  defp put_nested_cred_ref(config, parent, field, ref) do
    Map.update(config, parent, %{field => ref}, fn ba -> Map.put(ba || %{}, field, ref) end)
  end

  # Normalizes atom-keyed credential fields to string keys so that callers
  # using atom maps (e.g. %{config: %{bearer_token_ref: "value"}}) are handled
  # identically to the string-keyed form used by HTML forms and DB reads.
  defp normalize_cred_keys(nil), do: nil

  defp normalize_cred_keys(config) when is_map(config) do
    config
    |> move_to_string_key(:bearer_token_ref, "bearer_token_ref")
    |> move_to_string_key(:basic_auth, "basic_auth")
    |> then(fn c ->
      case Map.get(c, "basic_auth") do
        ba when is_map(ba) ->
          Map.put(
            c,
            "basic_auth",
            ba
            |> move_to_string_key(:password_ref, "password_ref")
            |> move_to_string_key(:username, "username")
          )

        _ ->
          c
      end
    end)
  end

  # Moves an atom key to its string equivalent; string key takes precedence when both exist.
  defp move_to_string_key(map, atom_key, string_key) do
    case Map.pop(map, atom_key) do
      {nil, _} -> map
      {value, rest} -> Map.put_new(rest, string_key, value)
    end
  end
end

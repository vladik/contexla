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
  """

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

  def create_identity_profile(attrs), do: Identities.create(attrs)

  def update_identity_profile(profile, attrs), do: Identities.update(profile, attrs)

  def delete_identity_profile(profile), do: Identities.delete(profile)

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
end

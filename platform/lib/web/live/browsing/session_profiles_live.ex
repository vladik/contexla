defmodule Contexla.Platform.Web.Browsing.SessionProfilesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Browsing}
  alias Contexla.Platform.Browsing.Profiles.Session
  alias Contexla.Platform.Web.Browsing.BrowsingComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> assign(:identity_options, identity_options())
     |> assign(:scenario_options, scenario_options())
     |> assign(:instances, Applications.list_instances_unscoped())
     |> load_sessions()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Session Profiles")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Session Profiles", href: nil}
          ])
          |> assign(:editing, nil)
          |> assign(:form, nil)
          |> load_sessions()

        :new ->
          socket
          |> assign(:page_title, "New Session Profile")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Session Profiles", href: "/browsing/session-profiles"},
            %{label: "New", href: nil}
          ])
          |> assign(:editing, %Session{})
          |> assign(:form, to_form(Session.changeset(%Session{}, %{})))

        :edit ->
          case Browsing.get_session_profile(params["id"]) do
            {:ok, session} ->
              socket
              |> assign(:page_title, session.name)
              |> assign(:breadcrumbs, [
                %{label: "Browsing", href: "/browsing/browser-profiles"},
                %{label: "Session Profiles", href: "/browsing/session-profiles"},
                %{label: session.name, href: nil}
              ])
              |> assign(:editing, session)
              |> assign(:form, to_form(Session.changeset(session, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/browsing/session-profiles")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"session" => attrs} = params, socket) do
    attrs =
      Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))

    cs = Session.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"session" => attrs} = params, socket) do
    attrs =
      Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))

    result =
      case socket.assigns.editing do
        %Session{id: nil} -> Browsing.create_session_profile(attrs)
        session -> Browsing.update_session_profile(session, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Session profile saved.")
         |> push_navigate(to: "/browsing/session-profiles")}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_session_profile(id) do
      {:ok, session} ->
        Browsing.delete_session_profile(session)

        {:noreply,
         socket
         |> put_flash(:success, "Session profile deleted.")
         |> load_sessions()}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user_context={@current_user_context}
      current_path={@current_path}
      instances={@navigation_instances}
    >
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="session-profiles-header" icon="hero-user-circle">
            Session Profiles
            <:subtitle>Reusable visitor state: identity, scenario, cookies, and storage</:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate="/browsing/session-profiles/new"
              >
                <.icon name="hero-plus" class="size-4" /> New session profile
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="ghost"
                size="sm"
                navigate="/browsing/session-profiles"
              >
                <.icon name="hero-arrow-left" class="size-4" /> All session profiles
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <BrowsingComponents.browsing_nav current_path={@current_path} />

        <div :if={@live_action == :index}>
          <div
            :if={@sessions == []}
            class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted"
          >
            No session profiles yet. Create one to compose an identity and scenario into reusable visitor state.
          </div>

          <div :if={@sessions != []} class="divide-y divide-border rounded-lg border border-border">
            <div :for={session <- @sessions} class="flex items-center justify-between gap-3 px-4 py-3">
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{session.name}</span>
                  <span class={[
                    "rounded px-1.5 py-0.5 text-xs",
                    if(session.access_mode == :shared,
                      do: "bg-green-50 text-green-700",
                      else: "bg-surface-raised text-text-muted"
                    )
                  ]}>
                    {session.access_mode}
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {session_summary(session)}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  navigate={"/browsing/session-profiles/#{session.id}/edit"}
                >
                  Edit
                </UIButton.button>
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  phx-click="delete"
                  phx-value-id={session.id}
                  data-confirm="Delete this session profile?"
                >
                  Delete
                </UIButton.button>
              </div>
            </div>
          </div>
        </div>

        <div :if={@live_action in [:new, :edit]} class="max-w-lg">
          <.form for={@form} phx-change="validate" phx-submit="save" class="space-y-4">
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Name</label>
              <.input field={@form[:name]} placeholder="e.g. Staging logged-in user" />
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Identity</label>
              <.input
                type="select"
                field={@form[:identity_id]}
                options={[{"None", ""} | @identity_options]}
              />
              <p class="mt-1 text-xs text-text-muted">
                Authentication credentials to use for this session.
              </p>
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Login scenario</label>
              <.input
                type="select"
                field={@form[:browser_scenario_id]}
                options={[{"None", ""} | @scenario_options]}
              />
              <p class="mt-1 text-xs text-text-muted">
                Browser scenario to run to establish session state (e.g. login flow).
              </p>
            </div>
            <BrowsingComponents.access_control form={@form} instances={@instances} />
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save session profile</UIButton.button>
              <UIButton.button
                type="button"
                variant="ghost"
                size="sm"
                navigate="/browsing/session-profiles"
              >Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp load_sessions(socket) do
    assign(socket, :sessions, Browsing.list_session_profiles())
  end

  defp identity_options do
    Browsing.list_identity_profiles()
    |> Enum.map(&{&1.name, &1.id})
  end

  defp scenario_options do
    Browsing.list_browser_scenarios()
    |> Enum.map(&{&1.name, &1.id})
  end

  defp session_summary(%{identity_id: nil, browser_scenario_id: nil}),
    do: "No identity or scenario"

  defp session_summary(%{identity_id: id, browser_scenario_id: nil}) when not is_nil(id),
    do: "Identity only"

  defp session_summary(%{identity_id: nil, browser_scenario_id: id}) when not is_nil(id),
    do: "Scenario only"

  defp session_summary(_), do: "Identity + scenario"
end

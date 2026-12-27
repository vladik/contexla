defmodule Contexla.Platform.Web.Browsing.RoutingProfilesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Browsing}
  alias Contexla.Platform.Browsing.Profiles.Routing
  alias Contexla.Platform.Web.Browsing.BrowsingComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> assign(:instances, Applications.list_instances_unscoped())
     |> load_profiles()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Routing Profiles")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Routing Profiles", href: nil}
          ])
          |> assign(:editing, nil)
          |> assign(:form, nil)
          |> load_profiles()

        :new ->
          socket
          |> assign(:page_title, "New Routing Profile")
          |> assign(:breadcrumbs, [
            %{label: "Browsing", href: "/browsing/browser-profiles"},
            %{label: "Routing Profiles", href: "/browsing/routing-profiles"},
            %{label: "New", href: nil}
          ])
          |> assign(:editing, %Routing{})
          |> assign(:form, to_form(Routing.changeset(%Routing{}, %{})))

        :edit ->
          case Browsing.get_routing_profile(params["id"]) do
            {:ok, profile} ->
              socket
              |> assign(:page_title, profile.name)
              |> assign(:breadcrumbs, [
                %{label: "Browsing", href: "/browsing/browser-profiles"},
                %{label: "Routing Profiles", href: "/browsing/routing-profiles"},
                %{label: profile.name, href: nil}
              ])
              |> assign(:editing, profile)
              |> assign(:form, to_form(Routing.changeset(profile, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/browsing/routing-profiles")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"routing" => attrs} = params, socket) do
    attrs =
      Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))

    cs = Routing.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"routing" => attrs} = params, socket) do
    attrs =
      Map.put(attrs, "authorized_instance_ids", Map.get(params, "authorized_instance_ids", []))

    result =
      case socket.assigns.editing do
        %Routing{id: nil} -> Browsing.create_routing_profile(attrs)
        profile -> Browsing.update_routing_profile(profile, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Routing profile saved.")
         |> push_navigate(to: "/browsing/routing-profiles")}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_routing_profile(id) do
      {:ok, profile} ->
        Browsing.delete_routing_profile(profile)

        {:noreply,
         socket
         |> put_flash(:success, "Routing profile deleted.")
         |> load_profiles()}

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
          <.header id="routing-profiles-header" icon="hero-arrows-right-left">
            Routing Profiles
            <:subtitle>
              Backend discovery and affinity configuration for load-balanced targets
            </:subtitle>
            <:actions>
              <UIButton.button
                :if={@live_action == :index}
                variant="primary"
                size="sm"
                navigate="/browsing/routing-profiles/new"
              >
                <.icon name="hero-plus" class="size-4" /> New routing profile
              </UIButton.button>
              <UIButton.button
                :if={@live_action != :index}
                variant="ghost"
                size="sm"
                navigate="/browsing/routing-profiles"
              >
                <.icon name="hero-arrow-left" class="size-4" /> All routing profiles
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <BrowsingComponents.browsing_nav current_path={@current_path} />

        <div :if={@live_action == :index}>
          <div
            :if={@profiles == []}
            class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted"
          >
            No routing profiles yet. Create one to configure backend discovery and affinity strategies.
          </div>

          <div :if={@profiles != []} class="divide-y divide-border rounded-lg border border-border">
            <div :for={profile <- @profiles} class="flex items-center justify-between gap-3 px-4 py-3">
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{profile.name}</span>
                  <span class={[
                    "rounded px-1.5 py-0.5 text-xs",
                    if(profile.access_mode == :shared,
                      do: "bg-green-50 text-green-700",
                      else: "bg-surface-raised text-text-muted"
                    )
                  ]}>
                    {profile.access_mode}
                  </span>
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  navigate={"/browsing/routing-profiles/#{profile.id}/edit"}
                >
                  Edit
                </UIButton.button>
                <UIButton.button
                  variant="ghost"
                  size="sm"
                  phx-click="delete"
                  phx-value-id={profile.id}
                  data-confirm="Delete this routing profile?"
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
              <.input field={@form[:name]} placeholder="e.g. Production load balancer" />
            </div>
            <BrowsingComponents.access_control form={@form} instances={@instances} />
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save routing profile</UIButton.button>
              <UIButton.button
                type="button"
                variant="ghost"
                size="sm"
                navigate="/browsing/routing-profiles"
              >Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp load_profiles(socket) do
    assign(socket, :profiles, Browsing.list_routing_profiles())
  end
end

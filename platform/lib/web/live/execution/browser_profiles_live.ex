defmodule Contexla.Platform.Web.Execution.BrowserProfilesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Browsing
  alias Contexla.Platform.Browsing.Profiles.Browser

  @impl true
  def mount(%{"instance_id" => instance_id}, _session, socket) do
    ctx = socket.assigns.current_user_context
    instance = Applications.get_instance!(ctx, instance_id)

    {:ok,
     socket
     |> assign(:instance, instance)
     |> assign(:editing, nil)
     |> assign(:form, nil)
     |> load_profiles()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    instance = socket.assigns.instance

    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:page_title, "Browser Profiles")
          |> assign(:breadcrumbs, [
            %{label: "Applications", href: "/applications"},
            %{label: instance.name, href: "/applications/#{instance.id}"},
            %{label: "Settings", href: "/applications/#{instance.id}/settings"},
            %{label: "Browser Profiles", href: nil}
          ])
          |> assign(:editing, nil)
          |> assign(:form, nil)
          |> load_profiles()

        :new ->
          socket
          |> assign(:page_title, "New Browser Profile")
          |> assign(:breadcrumbs, [
            %{label: "Applications", href: "/applications"},
            %{label: instance.name, href: "/applications/#{instance.id}"},
            %{label: "Settings", href: "/applications/#{instance.id}/settings"},
            %{label: "Browser Profiles", href: "/applications/#{instance.id}/execution/browser-profiles"},
            %{label: "New", href: nil}
          ])
          |> assign(:editing, %Browser{instance_id: instance.id})
          |> assign(:form, to_form(Browser.changeset(%Browser{}, %{})))

        :edit ->
          case Browsing.get_browser_profile(params["id"]) do
            {:ok, profile} ->
              socket
              |> assign(:page_title, profile.name)
              |> assign(:breadcrumbs, [
                %{label: "Applications", href: "/applications"},
                %{label: instance.name, href: "/applications/#{instance.id}"},
                %{label: "Settings", href: "/applications/#{instance.id}/settings"},
                %{label: "Browser Profiles", href: "/applications/#{instance.id}/execution/browser-profiles"},
                %{label: profile.name, href: nil}
              ])
              |> assign(:editing, profile)
              |> assign(:form, to_form(Browser.changeset(profile, %{})))

            {:error, _} ->
              push_navigate(socket, to: "/applications/#{instance.id}/execution/browser-profiles")
          end
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("validate", %{"browser" => attrs}, socket) do
    cs = Browser.changeset(socket.assigns.editing, attrs)
    {:noreply, assign(socket, :form, to_form(%{cs | action: :validate}))}
  end

  def handle_event("save", %{"browser" => attrs}, socket) do
    instance = socket.assigns.instance
    attrs = Map.put(attrs, "instance_id", instance.id)

    result =
      case socket.assigns.editing do
        %Browser{id: nil} -> Browsing.create_browser_profile(attrs)
        profile -> Browsing.update_browser_profile(profile, attrs)
      end

    case result do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:success, "Browser profile saved.")
         |> push_navigate(to: "/applications/#{instance.id}/execution/browser-profiles")}

      {:error, cs} ->
        {:noreply, assign(socket, :form, to_form(cs))}
    end
  end

  def handle_event("delete", %{"id" => id}, socket) do
    case Browsing.get_browser_profile(id) do
      {:ok, profile} ->
        Browsing.delete_browser_profile(profile)

        {:noreply,
         socket
         |> put_flash(:success, "Browser profile deleted.")
         |> load_profiles()}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="browser-profiles-header" icon="hero-device-phone-mobile">
            Browser Profiles
            <:subtitle>Device and viewport configurations for monitoring executions</:subtitle>
            <:actions>
              <UIButton.button :if={@live_action == :index} variant="primary" size="sm" navigate={"/applications/#{@instance.id}/execution/browser-profiles/new"}>
                <.icon name="hero-plus" class="size-4" /> New profile
              </UIButton.button>
              <UIButton.button :if={@live_action != :index} variant="ghost" size="sm" navigate={"/applications/#{@instance.id}/execution/browser-profiles"}>
                <.icon name="hero-arrow-left" class="size-4" /> All profiles
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <div :if={@live_action == :index}>
          <div :if={@profiles == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
            No browser profiles yet. Create one to define device/viewport settings for monitoring.
          </div>

          <div :if={@profiles != []} class="divide-y divide-border rounded-lg border border-border">
            <div :for={profile <- @profiles} class="flex items-center justify-between gap-3 px-4 py-3">
              <div class="min-w-0">
                <div class="flex items-center gap-2">
                  <span class="font-medium text-text">{profile.name}</span>
                  <span :if={profile.preset} class="rounded bg-surface-raised px-1.5 py-0.5 text-xs text-text-muted">{profile.preset}</span>
                  <span :if={is_nil(profile.instance_id)} class="rounded bg-primary/10 px-1.5 py-0.5 text-xs text-primary">workspace preset</span>
                </div>
                <div class="mt-0.5 text-xs text-text-muted">
                  {viewport_summary(profile)}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button variant="ghost" size="xs" navigate={"/applications/#{@instance.id}/execution/browser-profiles/#{profile.id}/edit"}>
                  Edit
                </UIButton.button>
                <UIButton.button :if={profile.instance_id} variant="ghost" size="xs" phx-click="delete" phx-value-id={profile.id} data-confirm="Delete this browser profile?">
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
              <.input field={@form[:name]} placeholder="e.g. Mobile Safari" />
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Preset</label>
              <.input type="select" field={@form[:preset]}
                options={[{"None (custom)", ""}, {"Desktop", "desktop"}, {"Mobile", "mobile"}, {"Tablet", "tablet"}]} />
            </div>
            <fieldset class="rounded-lg border border-border p-4">
              <legend class="px-1 text-xs font-medium text-text-muted">Viewport</legend>
              <div class="grid grid-cols-2 gap-3">
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Width (px)</label>
                  <input type="number" name="browser[config][viewport_width]" value={get_in(@form.data.config, ["viewport_width"])} placeholder="1280"
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                </div>
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Height (px)</label>
                  <input type="number" name="browser[config][viewport_height]" value={get_in(@form.data.config, ["viewport_height"])} placeholder="800"
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                </div>
              </div>
              <div class="mt-3 grid grid-cols-2 gap-3">
                <div>
                  <label class="mb-1 block text-xs text-text-muted">User Agent</label>
                  <input type="text" name="browser[config][user_agent]" value={get_in(@form.data.config, ["user_agent"])} placeholder="Leave blank to use browser default"
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                </div>
                <div>
                  <label class="mb-1 block text-xs text-text-muted">Locale</label>
                  <input type="text" name="browser[config][locale]" value={get_in(@form.data.config, ["locale"])} placeholder="e.g. en-US"
                    class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                </div>
              </div>
              <div class="mt-3 flex items-center gap-3">
                <label class="flex items-center gap-2 text-sm text-text-muted">
                  <input type="checkbox" name="browser[config][touch]" value="true"
                    checked={get_in(@form.data.config, ["touch"]) == true}
                    class="rounded border-border" />
                  Touch enabled
                </label>
              </div>
            </fieldset>
            <div class="flex gap-2">
              <UIButton.button type="submit" variant="primary" size="sm">Save profile</UIButton.button>
              <UIButton.button type="button" variant="ghost" size="sm" navigate={"/applications/#{@instance.id}/execution/browser-profiles"}>Cancel</UIButton.button>
            </div>
          </.form>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp load_profiles(socket) do
    assign(socket, :profiles, Browsing.list_browser_profiles(socket.assigns.instance.id))
  end

  defp viewport_summary(%{config: config}) when is_map(config) do
    w = config["viewport_width"]
    h = config["viewport_height"]
    if w && h, do: "#{w} × #{h}", else: "No viewport configured"
  end

  defp viewport_summary(_), do: "No viewport configured"
end

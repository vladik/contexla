defmodule Contexla.Platform.Web.PlatformSettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, PlatformSettings}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Settings")
     |> assign(
       :application_count,
       length(Applications.list_installed_applications(socket.assigns.current_scope))
     )
     |> assign(
       :allow_user_instance_creation,
       PlatformSettings.get("allow_user_instance_creation") == "true"
     )}
  end

  @impl true
  def handle_event("toggle_instance_creation", _params, socket) do
    new_value = if socket.assigns.allow_user_instance_creation, do: "false", else: "true"
    PlatformSettings.set("allow_user_instance_creation", new_value)
    {:noreply, assign(socket, :allow_user_instance_creation, new_value == "true")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.surface>
        <:header>
          <.header id="platform-settings-header" icon="hero-cog-6-tooth">
            Settings
            <:subtitle>Installation-level configuration and administration</:subtitle>
          </.header>
        </:header>

        <div class="grid content-start gap-4 lg:grid-cols-2">
          <.panel
            title="Platform behaviour"
            description="Controls available to all users of this installation."
            icon="hero-adjustments-horizontal"
          >
            <div class="flex items-center justify-between gap-4 text-sm">
              <div>
                <p class="font-medium text-text">Allow users to create instances</p>
                <p class="text-text-muted">When off, only administrators can create new application instances.</p>
              </div>
              <button
                phx-click="toggle_instance_creation"
                class={"relative inline-flex h-6 w-11 shrink-0 cursor-pointer rounded-full border-2 border-transparent transition-colors duration-200 ease-in-out focus:outline-none #{if @allow_user_instance_creation, do: "bg-primary", else: "bg-border"}"}
                role="switch"
                aria-checked={to_string(@allow_user_instance_creation)}
              >
                <span class={"inline-block h-5 w-5 transform rounded-full bg-white shadow ring-0 transition duration-200 ease-in-out #{if @allow_user_instance_creation, do: "translate-x-5", else: "translate-x-0"}"} />
              </button>
            </div>
          </.panel>
          <.panel
            title="Deployment"
            description="This installation represents one organization."
            icon="hero-server-stack"
          >
            <dl class="space-y-3 text-sm">
              <div class="flex items-center justify-between gap-4">
                <dt class="text-text-muted">Tenancy model</dt>
                <dd class="font-medium text-text">Single organization</dd>
              </div>
              <div class="flex items-center justify-between gap-4">
                <dt class="text-text-muted">Installed Applications</dt>
                <dd class="font-medium text-text">{@application_count}</dd>
              </div>
            </dl>
          </.panel>

          <.panel
            title="Administrator account"
            description="Manage the administrator identity and credentials."
            icon="hero-user-circle"
          >
            <p class="text-sm text-text-muted">{@current_scope.user.email}</p>
            <div class="mt-4 flex flex-wrap gap-2">
              <UIButton.button href="/users/settings" size="sm">
                Account settings
              </UIButton.button>
              <UIButton.button href="/admin/jobs" size="sm" variant="soft">
                <.icon name="hero-queue-list" class="size-4" /> Job queue
              </UIButton.button>
            </div>
          </.panel>
        </div>
      </.surface>
    </Layouts.app>
    """
  end
end

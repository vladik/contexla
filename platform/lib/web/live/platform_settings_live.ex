defmodule Contexla.Platform.Web.PlatformSettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.System

  @retention_keys ~w(retention_runs_days retention_deliveries_days retention_events_days)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Settings")
     |> assign(
       :application_count,
       length(Applications.list_installed_applications(socket.assigns.current_user_context))
     )
     |> assign(
       :allow_user_instance_creation,
       System.get_setting("allow_user_instance_creation") == "true"
     )
     |> assign(:retention_runs_days, System.get_setting("retention_runs_days") || "90")
     |> assign(:retention_deliveries_days, System.get_setting("retention_deliveries_days") || "30")
     |> assign(:retention_events_days, System.get_setting("retention_events_days") || "30")
     |> assign(:notification_from_email, System.get_setting("notification_from_email") || "")}
  end

  @impl true
  def handle_event("save_retention", params, socket) do
    Enum.each(@retention_keys, fn key ->
      value = Map.get(params, key, "")
      case Integer.parse(value) do
        {n, ""} when n > 0 -> System.set_setting(key, to_string(n))
        _ -> :ok
      end
    end)

    {:noreply,
     socket
     |> assign(:retention_runs_days, System.get_setting("retention_runs_days") || "90")
     |> assign(:retention_deliveries_days, System.get_setting("retention_deliveries_days") || "30")
     |> assign(:retention_events_days, System.get_setting("retention_events_days") || "30")
     |> put_flash(:info, "Retention settings saved.")}
  end

  @impl true
  def handle_event("save_notifications", %{"notification_from_email" => email}, socket) do
    email = String.trim(email)
    System.set_setting("notification_from_email", email)
    {:noreply,
     socket
     |> assign(:notification_from_email, email)
     |> put_flash(:info, "Notification settings saved.")}
  end

  @impl true
  def handle_event("toggle_instance_creation", _params, socket) do
    new_value = if socket.assigns.allow_user_instance_creation, do: "false", else: "true"
    System.set_setting("allow_user_instance_creation", new_value)
    {:noreply, assign(socket, :allow_user_instance_creation, new_value == "true")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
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
            title="Data retention"
            description="Automatically prune old records to control database growth. Changes take effect at 02:00 UTC."
            icon="hero-trash"
          >
            <form phx-submit="save_retention" class="space-y-3">
              <div class="flex items-center justify-between gap-4 text-sm">
                <div>
                  <p class="font-medium text-text">Operation Runs</p>
                  <p class="text-xs text-text-muted">Keep runs for this many days.</p>
                </div>
                <input
                  type="number"
                  name="retention_runs_days"
                  value={@retention_runs_days}
                  min="1"
                  class="w-20 rounded-lg border border-border bg-surface px-2 py-1 text-sm text-text focus:border-primary focus:outline-none"
                />
              </div>
              <div class="flex items-center justify-between gap-4 text-sm">
                <div>
                  <p class="font-medium text-text">Webhook Deliveries</p>
                  <p class="text-xs text-text-muted">Keep delivery records for this many days.</p>
                </div>
                <input
                  type="number"
                  name="retention_deliveries_days"
                  value={@retention_deliveries_days}
                  min="1"
                  class="w-20 rounded-lg border border-border bg-surface px-2 py-1 text-sm text-text focus:border-primary focus:outline-none"
                />
              </div>
              <div class="flex items-center justify-between gap-4 text-sm">
                <div>
                  <p class="font-medium text-text">Connection Events</p>
                  <p class="text-xs text-text-muted">Keep connection event records for this many days.</p>
                </div>
                <input
                  type="number"
                  name="retention_events_days"
                  value={@retention_events_days}
                  min="1"
                  class="w-20 rounded-lg border border-border bg-surface px-2 py-1 text-sm text-text focus:border-primary focus:outline-none"
                />
              </div>
              <div class="flex justify-end">
                <UIButton.button type="submit" variant="soft" size="sm">Save retention</UIButton.button>
              </div>
            </form>
          </.panel>

          <.panel
            title="Notifications"
            description="Configure the sender address for outbound notification emails."
            icon="hero-envelope"
          >
            <form phx-submit="save_notifications" class="space-y-3">
              <div class="flex items-center justify-between gap-4 text-sm">
                <div>
                  <p class="font-medium text-text">From address</p>
                  <p class="text-xs text-text-muted">Used as the sender for all notification emails.</p>
                </div>
                <input
                  type="email"
                  name="notification_from_email"
                  value={@notification_from_email}
                  placeholder="noreply@example.com"
                  class="w-56 rounded-lg border border-border bg-surface px-2 py-1 text-sm text-text focus:border-primary focus:outline-none"
                />
              </div>
              <div class="flex justify-end">
                <UIButton.button type="submit" variant="soft" size="sm">Save</UIButton.button>
              </div>
            </form>
          </.panel>

          <.panel
            title="Administrator account"
            description="Manage the administrator identity and credentials."
            icon="hero-user-circle"
          >
            <p class="text-sm text-text-muted">{@current_user_context.user.email}</p>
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

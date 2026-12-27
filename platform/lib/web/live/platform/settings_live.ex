defmodule Contexla.Platform.Web.Platform.SettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.System
  alias Contexla.Platform.System.DataDir
  alias Contexla.Platform.Secrets.EncryptionKey

  @retention_keys ~w(retention_runs_days retention_deliveries_days retention_events_days)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Settings")
     |> assign(:breadcrumbs, [%{label: "Settings", href: nil}])
     |> assign(
       :application_count,
       length(Applications.list_installed_applications(socket.assigns.current_user_context))
     )
     |> assign(
       :allow_user_instance_creation,
       System.get_setting("allow_user_instance_creation") == "true"
     )
     |> assign(:retention_runs_days, System.get_setting("retention_runs_days") || "90")
     |> assign(
       :retention_deliveries_days,
       System.get_setting("retention_deliveries_days") || "30"
     )
     |> assign(:retention_events_days, System.get_setting("retention_events_days") || "30")
     |> assign(:notification_from_email, System.get_setting("notification_from_email") || "")
     |> assign(:data_dir, DataDir.path())
     |> assign(:encryption_key, Application.get_env(:contexla, :encryption_key))
     |> assign(:encryption_key_source, EncryptionKey.source())}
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
     |> assign(
       :retention_deliveries_days,
       System.get_setting("retention_deliveries_days") || "30"
     )
     |> assign(:retention_events_days, System.get_setting("retention_events_days") || "30")
     |> put_flash(:success, "Retention settings saved.")}
  end

  @impl true
  def handle_event("save_notifications", %{"notification_from_email" => email}, socket) do
    email = String.trim(email)
    System.set_setting("notification_from_email", email)

    {:noreply,
     socket
     |> assign(:notification_from_email, email)
     |> put_flash(:success, "Notification settings saved.")}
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
    <Layouts.app
      flash={@flash}
      current_user_context={@current_user_context}
      current_path={@current_path}
      instances={@navigation_instances}
    >
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="platform-settings-header" icon="hero-cog-6-tooth">
            Settings
            <:subtitle>Installation-level configuration and administration</:subtitle>
          </.header>
        </:header>

        <div class="mx-auto max-w-2xl space-y-5">
          <%!-- Deployment info --%>
          <.form_section
            title="Deployment"
            description="Summary of this installation's configuration."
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
          </.form_section>

          <%!-- Platform behaviour --%>
          <.form_section
            title="Platform behaviour"
            description="Controls available to all users of this installation."
          >
            <div class="flex items-center justify-between gap-4">
              <div>
                <p class="text-sm font-medium text-text">Allow users to create instances</p>
                <p class="mt-0.5 text-xs text-text-muted">
                  When off, only administrators can create new application instances.
                </p>
              </div>
              <button
                phx-click="toggle_instance_creation"
                class={[
                  "relative inline-flex h-6 w-11 shrink-0 cursor-pointer rounded-full border-2 border-transparent transition-colors duration-200 ease-in-out focus:outline-none",
                  @allow_user_instance_creation && "bg-primary",
                  !@allow_user_instance_creation && "bg-border"
                ]}
                role="switch"
                aria-checked={to_string(@allow_user_instance_creation)}
              >
                <span class={[
                  "inline-block h-5 w-5 transform rounded-full bg-white shadow ring-0 transition duration-200 ease-in-out",
                  @allow_user_instance_creation && "translate-x-5",
                  !@allow_user_instance_creation && "translate-x-0"
                ]} />
              </button>
            </div>
          </.form_section>

          <%!-- Data retention --%>
          <form phx-submit="save_retention">
            <.form_section
              title="Data retention"
              description="Automatically prune old records to control database growth. Changes take effect at 02:00 UTC."
            >
              <div class="space-y-4">
                <.retention_row
                  label="Operation Runs"
                  hint="Keep completed runs for this many days."
                  name="retention_runs_days"
                  value={@retention_runs_days}
                />
                <.retention_row
                  label="Webhook Deliveries"
                  hint="Keep delivery records for this many days."
                  name="retention_deliveries_days"
                  value={@retention_deliveries_days}
                />
                <.retention_row
                  label="Connection Events"
                  hint="Keep connection event records for this many days."
                  name="retention_events_days"
                  value={@retention_events_days}
                />
              </div>
              <:actions>
                <UIButton.button type="submit" variant="primary" size="sm">Save retention</UIButton.button>
              </:actions>
            </.form_section>
          </form>

          <%!-- Email notifications --%>
          <form phx-submit="save_notifications">
            <.form_section
              title="Outbound email"
              description="Configure the sender address for notification and system emails."
            >
              <div class="flex items-center justify-between gap-4">
                <div>
                  <p class="text-sm font-medium text-text">From address</p>
                  <p class="mt-0.5 text-xs text-text-muted">
                    Used as the sender for all notification emails.
                  </p>
                </div>
                <input
                  type="email"
                  name="notification_from_email"
                  value={@notification_from_email}
                  placeholder="noreply@example.com"
                  class="w-56 rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
                />
              </div>
              <:actions>
                <UIButton.button type="submit" variant="primary" size="sm">Save</UIButton.button>
              </:actions>
            </.form_section>
          </form>

          <%!-- Security --%>
          <.form_section
            title="Security"
            description="Encryption key used to protect connection credentials stored in the database."
          >
            <dl class="space-y-4 text-sm">
              <div>
                <dt class="mb-1 text-xs font-medium text-text-muted">Data directory</dt>
                <dd class="font-mono text-xs text-text">{@data_dir}</dd>
              </div>
              <div>
                <dt class="mb-1 text-xs font-medium text-text-muted">Key source</dt>
                <dd class="text-text">
                  {case @encryption_key_source do
                    :env_var -> "Environment variable (CONTEXLA_ENCRYPTION_KEY)"
                    {:file, path} -> "File: #{path}"
                    :config -> "Application config (dev/test)"
                    _ -> "Unknown"
                  end}
                </dd>
              </div>
              <div :if={@encryption_key_source != :env_var}>
                <dt class="mb-1 text-xs font-medium text-text-muted">
                  Encryption key
                  <span class="ml-1 font-normal text-text-muted">(back this up — losing it makes all connection credentials unrecoverable)</span>
                </dt>
                <input
                  type="text"
                  readonly
                  value={@encryption_key}
                  class="block w-full rounded-lg border border-border bg-surface-raised px-3 py-2 font-mono text-xs text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
                  onclick="this.select()"
                />
              </div>
              <div :if={@encryption_key_source == :env_var}>
                <dt class="mb-1 text-xs font-medium text-text-muted">Encryption key</dt>
                <dd class="text-xs text-text-muted">
                  Managed via environment variable — not shown here.
                </dd>
              </div>
            </dl>
          </.form_section>

          <%!-- Administrator account --%>
          <.form_section
            title="Administrator account"
            description="Manage the administrator identity and credentials."
          >
            <div class="flex items-center justify-between gap-4">
              <div>
                <p class="text-sm font-medium text-text">{@current_user_context.user.email}</p>
                <p class="mt-0.5 text-xs text-text-muted">
                  {if @current_user_context.is_owner,
                    do: "Installation owner",
                    else: @current_user_context.user.role}
                </p>
              </div>
              <div class="flex flex-wrap gap-2">
                <UIButton.button href={~p"/users/settings"} size="sm">
                  Account settings
                </UIButton.button>
                <UIButton.button href={~p"/admin/jobs"} size="sm" variant="soft">
                  <.icon name="hero-queue-list" class="size-4" /> Job queue
                </UIButton.button>
              </div>
            </div>
          </.form_section>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :hint, :string, required: true
  attr :name, :string, required: true
  attr :value, :string, required: true

  defp retention_row(assigns) do
    ~H"""
    <div class="flex items-center justify-between gap-4">
      <div>
        <p class="text-sm font-medium text-text">{@label}</p>
        <p class="mt-0.5 text-xs text-text-muted">{@hint}</p>
      </div>
      <div class="flex items-center gap-2">
        <input
          type="number"
          name={@name}
          value={@value}
          min="1"
          class="w-20 rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:border-primary focus:outline-none"
        />
        <span class="text-xs text-text-muted">days</span>
      </div>
    </div>
    """
  end
end

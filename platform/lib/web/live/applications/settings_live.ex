defmodule Contexla.Platform.Web.Applications.SettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Applications.Memberships
  alias Contexla.Platform.Notifications
  alias Contexla.Platform.Webhooks
  alias Contexla.Platform.Packages
  alias Contexla.Platform.Scheduling

  @impl true
  def mount(%{"instance_id" => instance_id}, _session, socket) do
    ctx = socket.assigns.current_user_context
    instance = Applications.get_instance!(ctx, instance_id)
    {:ok, definition} = Packages.fetch_application(instance.application_id)
    {:ok, settings_surface} = Packages.fetch_settings_surface(instance.application_id)
    {:ok, changeset} = Applications.change_instance_settings(ctx, instance.id)

    {:ok,
     socket
     |> assign(:page_title, "#{instance.name} Settings")
     |> assign(:breadcrumbs, [
       %{label: "Applications", href: "/applications"},
       %{label: instance.name, href: "/applications/#{instance.id}"},
       %{label: "Settings", href: nil}
     ])
     |> assign(:instance, instance)
     |> assign(:definition, definition)
     |> assign(:application_settings_path, settings_surface.path)
     |> assign(:form, to_form(changeset, as: :instance))
     |> assign(:schedules, Scheduling.list_operations(instance_id))
     |> assign(:sched_form_operation_id, "")
     |> assign(:sched_form_cron, "")
     |> assign(:sched_form_notification_group_id, "")
     |> assign(:sched_form_max_attempts, "3")
     |> assign(:sched_form_max_concurrent, "")
     |> assign(:sched_form_triggers_operation_id, "")
     |> assign(:memberships, Memberships.list_for_instance(instance_id))
     |> assign(:member_invite_email, "")
     |> assign(:member_invite_role, "viewer")
     |> assign(:outbound_endpoints, Webhooks.list_endpoints(instance_id))
     |> assign(:selected_endpoint_id, nil)
     |> assign(:endpoint_deliveries, [])
     |> assign(:new_endpoint_secret, nil)
     |> assign(:notification_groups_select, Notifications.list_for_select())}
  end

  @impl true
  def handle_event("validate", %{"instance" => attrs}, socket) do
    {:ok, changeset} =
      Applications.change_instance_settings(
        socket.assigns.current_user_context,
        socket.assigns.instance.id,
        attrs
      )

    {:noreply, assign(socket, :form, to_form(%{changeset | action: :validate}, as: :instance))}
  end

  @impl true
  def handle_event("invite_member", %{"email" => email, "role" => role}, socket) do
    instance = socket.assigns.instance

    case Memberships.invite(instance.id, email, role) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:memberships, Memberships.list_for_instance(instance.id))
         |> assign(:member_invite_email, "")
         |> assign(:member_invite_role, "viewer")}

      {:error, :user_not_found} ->
        {:noreply, put_flash(socket, :error, "No user with that email address.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not add member.")}
    end
  end

  @impl true
  def handle_event("update_member_role", %{"id" => id, "role" => role}, socket) do
    instance = socket.assigns.instance
    Memberships.update_role(id, instance.id, role)
    {:noreply, assign(socket, :memberships, Memberships.list_for_instance(instance.id))}
  end

  @impl true
  def handle_event("remove_member", %{"id" => id}, socket) do
    instance = socket.assigns.instance
    Memberships.remove(id, instance.id)
    {:noreply, assign(socket, :memberships, Memberships.list_for_instance(instance.id))}
  end

  @impl true
  def handle_event("add_schedule", params, socket) do
    instance = socket.assigns.instance

    max_attempts = parse_int(params["max_attempts"], 3)
    max_concurrent = parse_int_nullable(params["max_concurrent"])

    triggers_operation_id =
      case params["triggers_operation_id"] do
        "" -> nil
        nil -> nil
        v -> v
      end

    attrs = %{
      operation_id: params["operation_id"],
      cron_expression: params["cron"],
      notification_group_id: nullify(params["notification_group_id"]),
      max_attempts: max_attempts,
      max_concurrent: max_concurrent,
      triggers_operation_id: triggers_operation_id
    }

    case Scheduling.create_operation(socket.assigns.current_user_context, instance.id, attrs) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:schedules, Scheduling.list_operations(instance.id))
         |> assign(:sched_form_operation_id, "")
         |> assign(:sched_form_cron, "")
         |> assign(:sched_form_notification_group_id, "")
         |> assign(:sched_form_max_attempts, "3")
         |> assign(:sched_form_max_concurrent, "")
         |> assign(:sched_form_triggers_operation_id, "")}

      {:error, changeset} ->
        error =
          Enum.map_join(changeset.errors, ", ", fn {field, {msg, _}} -> "#{field}: #{msg}" end)

        {:noreply, put_flash(socket, :error, "Could not add schedule: #{error}")}
    end
  end

  @impl true
  def handle_event("delete_schedule", %{"id" => id}, socket) do
    instance = socket.assigns.instance
    Scheduling.delete_operation(socket.assigns.current_user_context, id, instance.id)
    {:noreply, assign(socket, :schedules, Scheduling.list_operations(instance.id))}
  end

  @impl true
  def handle_event("toggle_schedule", %{"id" => id, "enabled" => enabled}, socket) do
    instance = socket.assigns.instance
    Scheduling.toggle_operation(socket.assigns.current_user_context, id, instance.id, enabled == "true")
    {:noreply, assign(socket, :schedules, Scheduling.list_operations(instance.id))}
  end

  @impl true
  def handle_event("add_endpoint", params, socket) do
    instance = socket.assigns.instance
    attrs = Map.take(params, ["url", "events"])

    case Webhooks.create_endpoint(instance.id, attrs) do
      {:ok, raw_secret, _endpoint} ->
        {:noreply,
         socket
         |> assign(:outbound_endpoints, Webhooks.list_endpoints(instance.id))
         |> assign(:new_endpoint_secret, raw_secret)}

      {:error, changeset} ->
        error =
          Enum.map_join(changeset.errors, ", ", fn {field, {msg, _}} -> "#{field}: #{msg}" end)

        {:noreply, put_flash(socket, :error, "Could not add endpoint: #{error}")}
    end
  end

  @impl true
  def handle_event("delete_endpoint", %{"id" => id}, socket) do
    instance = socket.assigns.instance
    Webhooks.delete_endpoint(id, instance.id)

    selected =
      if socket.assigns.selected_endpoint_id == id, do: nil, else: socket.assigns.selected_endpoint_id

    {:noreply,
     socket
     |> assign(:outbound_endpoints, Webhooks.list_endpoints(instance.id))
     |> assign(:selected_endpoint_id, selected)
     |> assign(:endpoint_deliveries, if(selected, do: socket.assigns.endpoint_deliveries, else: []))
     |> assign(:new_endpoint_secret, nil)}
  end

  @impl true
  def handle_event("toggle_endpoint", %{"id" => id, "enabled" => enabled}, socket) do
    instance = socket.assigns.instance
    Webhooks.toggle_endpoint(id, instance.id, enabled == "true")
    {:noreply, assign(socket, :outbound_endpoints, Webhooks.list_endpoints(instance.id))}
  end

  @impl true
  def handle_event("select_endpoint", %{"id" => id}, socket) do
    deliveries = Webhooks.list_deliveries(id)

    {:noreply,
     socket
     |> assign(:selected_endpoint_id, id)
     |> assign(:endpoint_deliveries, deliveries)}
  end

  @impl true
  def handle_event("redeliver_delivery", %{"id" => id}, socket) do
    Webhooks.redeliver(id)
    deliveries = Webhooks.list_deliveries(socket.assigns.selected_endpoint_id)
    {:noreply, assign(socket, :endpoint_deliveries, deliveries)}
  end

  @impl true
  def handle_event("dismiss_endpoint_secret", _params, socket) do
    {:noreply, assign(socket, :new_endpoint_secret, nil)}
  end

  @impl true
  def handle_event("save", %{"instance" => attrs}, socket) do
    case Applications.update_instance_settings(
           socket.assigns.current_user_context,
           socket.assigns.instance.id,
           attrs
         ) do
      {:ok, instance} ->
        {:noreply,
         socket
         |> put_flash(:success, "Instance settings updated.")
         |> redirect(to: "/applications/#{instance.id}/settings")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :instance))}
    end
  end

  defp parse_int(nil, default), do: default
  defp parse_int("", default), do: default

  defp parse_int(str, default) do
    case Integer.parse(str) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end

  defp parse_int_nullable(nil), do: nil
  defp parse_int_nullable(""), do: nil

  defp parse_int_nullable(str) do
    case Integer.parse(str) do
      {n, ""} when n > 0 -> n
      _ -> nil
    end
  end

  defp nullify(nil), do: nil
  defp nullify(""), do: nil
  defp nullify(v), do: v

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.application_frame
        id="instance-settings-header"
        icon="hero-cog-6-tooth"
        title="Instance settings"
        subtitle={@instance.name}
      >
        <:navigation>
          <.tabs id="instance-settings-tabs" label="Instance settings sections">
            <:tab
              label="General"
              icon="hero-adjustments-horizontal"
              navigate={"/applications/#{@instance.id}/settings"}
              selected
            />
            <:tab
              label="Application"
              icon={@definition.icon}
              navigate={"/applications/#{@instance.id}/#{@application_settings_path}"}
            />
          </.tabs>
        </:navigation>

        <%!-- Members panel --%>
        <.panel
          title="Members"
          description="Users who can access this Application Instance."
          icon="hero-users"
        >
          <div :if={@memberships == []} class="text-sm text-text-muted">
            No members yet.
          </div>

          <div :if={@memberships != []} class="mb-4 divide-y divide-border rounded-xl border border-border">
            <div
              :for={m <- @memberships}
              class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm"
            >
              <div class="min-w-0">
                <span class="font-medium text-text">{m.user.email}</span>
                <span class="ml-2 text-xs text-text-muted">{m.role}</span>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <select
                  phx-change="update_member_role"
                  name="role"
                  data-id={m.id}
                  phx-value-id={m.id}
                  class="rounded border border-border bg-surface px-2 py-1 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                >
                  <option value="owner" selected={m.role == :owner}>owner</option>
                  <option value="editor" selected={m.role == :editor}>editor</option>
                  <option value="viewer" selected={m.role == :viewer}>viewer</option>
                </select>
                <UIButton.button
                  type="button"
                  phx-click="remove_member"
                  phx-value-id={m.id}
                  variant="ghost"
                  size="sm"
                >
                  Remove
                </UIButton.button>
              </div>
            </div>
          </div>

          <form phx-submit="invite_member" class="flex flex-wrap items-end gap-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Email</label>
              <input
                type="email"
                name="email"
                value={@member_invite_email}
                placeholder="user@example.com"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Role</label>
              <select
                name="role"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option value="viewer" selected={@member_invite_role == "viewer"}>viewer</option>
                <option value="editor" selected={@member_invite_role == "editor"}>editor</option>
                <option value="owner" selected={@member_invite_role == "owner"}>owner</option>
              </select>
            </div>
            <UIButton.button type="submit" variant="primary" size="sm">Add member</UIButton.button>
          </form>
        </.panel>

        <%!-- Schedules panel --%>
        <.panel
          title="Schedules"
          description="Run operations automatically on a cron schedule."
          icon="hero-clock"
        >
          <div :if={@schedules == []} class="text-sm text-text-muted">
            No schedules configured.
          </div>

          <div :if={@schedules != []} class="mb-4 divide-y divide-border rounded-xl border border-border">
            <div
              :for={sched <- @schedules}
              class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm"
            >
              <div class="min-w-0">
                <span class={["inline-block rounded-full px-2 py-0.5 text-xs font-medium mr-2", if(sched.enabled, do: "bg-primary-subtle text-primary", else: "bg-surface-raised text-text-muted")]}>
                  {if sched.enabled, do: "enabled", else: "disabled"}
                </span>
                <span class="font-mono text-xs">{sched.cron_expression}</span>
                <span class="ml-2 text-text-muted">→</span>
                <span class="ml-2 text-text">{sched.operation_id}</span>
                <span :if={sched.max_attempts != 3} class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted">
                  {sched.max_attempts} attempts
                </span>
                <span :if={sched.max_concurrent} class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted">
                  max {sched.max_concurrent} concurrent
                </span>
                <span :if={sched.triggers_operation_id} class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted">
                  → {sched.triggers_operation_id}
                </span>
              </div>
              <div class="flex shrink-0 gap-1">
                <UIButton.button
                  type="button"
                  phx-click="toggle_schedule"
                  phx-value-id={sched.id}
                  phx-value-enabled={to_string(!sched.enabled)}
                  variant="ghost"
                  size="sm"
                >
                  {if sched.enabled, do: "Disable", else: "Enable"}
                </UIButton.button>
                <UIButton.button
                  type="button"
                  phx-click="delete_schedule"
                  phx-value-id={sched.id}
                  variant="ghost"
                  size="sm"
                >
                  Remove
                </UIButton.button>
              </div>
            </div>
          </div>

          <form phx-submit="add_schedule" class="flex flex-wrap items-end gap-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Operation</label>
              <select
                name="operation_id"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option value="">Select operation…</option>
                <option
                  :for={op <- @definition.operations}
                  value={op.id}
                  selected={@sched_form_operation_id == op.id}
                >
                  {op.name || op.id}
                </option>
              </select>
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Cron expression</label>
              <input
                type="text"
                name="cron"
                value={@sched_form_cron}
                placeholder="*/15 * * * *"
                class="block w-44 rounded-lg border border-border bg-surface px-3 py-2 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
              <p class="mt-1 text-xs text-text-muted">minute hour day month weekday</p>
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Max retries</label>
              <select
                name="max_attempts"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option value="1" selected={@sched_form_max_attempts == "1"}>1</option>
                <option value="3" selected={@sched_form_max_attempts == "3"}>3 (default)</option>
                <option value="5" selected={@sched_form_max_attempts == "5"}>5</option>
                <option value="10" selected={@sched_form_max_attempts == "10"}>10</option>
              </select>
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Max concurrent</label>
              <input
                type="number"
                name="max_concurrent"
                value={@sched_form_max_concurrent}
                placeholder="unlimited"
                min="1"
                class="block w-28 rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">On success, trigger</label>
              <select
                name="triggers_operation_id"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option value="">None</option>
                <option
                  :for={op <- @definition.operations}
                  value={op.id}
                  selected={@sched_form_triggers_operation_id == op.id}
                >
                  {op.name || op.id}
                </option>
              </select>
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Notify group</label>
              <select
                name="notification_group_id"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option value="">None</option>
                <option
                  :for={{name, id} <- @notification_groups_select}
                  value={id}
                  selected={@sched_form_notification_group_id == id}
                >
                  {name}
                </option>
              </select>
            </div>
            <UIButton.button type="submit" variant="primary" size="sm">Add schedule</UIButton.button>
          </form>
        </.panel>

        <.panel
          title="Outbound Webhooks"
          description="Register HTTP endpoints to receive events when operations complete or fail."
          icon="hero-arrow-up-right"
        >
          <div :if={@new_endpoint_secret} class="mb-4 flex items-start gap-3 rounded-lg border border-emerald-300 bg-emerald-50 p-3 dark:border-emerald-700 dark:bg-emerald-950">
            <.icon name="hero-check-circle" class="mt-0.5 size-5 shrink-0 text-emerald-600" />
            <div class="min-w-0 flex-1">
              <p class="text-sm font-medium text-emerald-800 dark:text-emerald-200">Signing secret — copy it now, it won't be shown again.</p>
              <code class="mt-1 block break-all rounded bg-emerald-100 px-2 py-1 font-mono text-xs text-emerald-900 dark:bg-emerald-900 dark:text-emerald-100">{@new_endpoint_secret}</code>
              <p class="mt-1 text-xs text-emerald-700 dark:text-emerald-300">Decode the hex string to bytes, then compute <code>HMAC-SHA256(key, body)</code> to verify <code>X-Contexla-Signature: sha256=&lt;hex&gt;</code> on incoming requests.</p>
            </div>
            <button phx-click="dismiss_endpoint_secret" class="shrink-0 text-emerald-600 hover:text-emerald-800">
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>

          <div :if={@outbound_endpoints != []} class="mb-4 divide-y divide-border rounded-xl border border-border">
            <div :for={ep <- @outbound_endpoints} class="flex items-center gap-3 px-3 py-2.5 text-sm">
              <button phx-click="select_endpoint" phx-value-id={ep.id} class="min-w-0 flex-1 text-left">
                <span class={"block truncate font-mono text-xs #{if @selected_endpoint_id == ep.id, do: "text-primary font-medium", else: "text-text"}"}>{ep.url}</span>
                <div class="mt-0.5 flex flex-wrap gap-1">
                  <span :for={ev <- ep.events} class="rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted">{ev}</span>
                </div>
              </button>
              <select
                phx-change="toggle_endpoint"
                phx-value-id={ep.id}
                name="enabled"
                class="rounded border border-border bg-surface px-2 py-1 text-xs text-text"
              >
                <option value="true" selected={ep.enabled}>Enabled</option>
                <option value="false" selected={not ep.enabled}>Disabled</option>
              </select>
              <button phx-click="delete_endpoint" phx-value-id={ep.id} class="shrink-0 text-red-600 hover:text-red-700">
                <.icon name="hero-trash" class="size-4" />
              </button>
            </div>
          </div>
          <p :if={@outbound_endpoints == []} class="mb-4 text-sm text-text-muted">No endpoints configured.</p>

          <div :if={@selected_endpoint_id} class="mb-4">
            <p class="mb-2 text-xs font-medium uppercase tracking-wide text-text-muted">Recent deliveries</p>
            <div :if={@endpoint_deliveries != []} class="divide-y divide-border rounded-xl border border-border">
              <div :for={d <- @endpoint_deliveries} class="flex items-center gap-3 px-3 py-2 text-xs">
                <span class={"size-2 shrink-0 rounded-full #{case d.status do "delivered" -> "bg-emerald-500"; "failed" -> "bg-red-500"; _ -> "bg-amber-400" end}"} />
                <span class="flex-1 truncate text-text-muted">{d.event_type}</span>
                <span :if={d.response_status} class="text-text-muted">HTTP {d.response_status}</span>
                <button phx-click="redeliver_delivery" phx-value-id={d.id} class="font-medium text-primary hover:underline">Redeliver</button>
              </div>
            </div>
            <p :if={@endpoint_deliveries == []} class="text-xs text-text-muted">No deliveries yet.</p>
          </div>

          <form phx-submit="add_endpoint" class="flex flex-wrap items-end gap-3">
            <div class="flex-1">
              <label class="mb-1.5 block text-sm font-medium text-text-muted">URL</label>
              <input type="url" name="url" placeholder="https://..." required class="w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none" />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Events</label>
              <div class="flex gap-3">
                <label class="flex items-center gap-1.5 text-sm">
                  <input type="checkbox" name="events[]" value="operation.completed" checked /> Completed
                </label>
                <label class="flex items-center gap-1.5 text-sm">
                  <input type="checkbox" name="events[]" value="operation.failed" /> Failed
                </label>
              </div>
            </div>
            <UIButton.button type="submit" variant="primary" size="sm">Add endpoint</UIButton.button>
          </form>
        </.panel>

        <.panel
          title="General"
          description="Control how this Instance appears in platform navigation."
          icon="hero-identification"
        >
          <.form
            for={@form}
            id="instance-settings-form"
            phx-change="validate"
            phx-submit="save"
            class="block"
          >
            <.form_layout>
              <.form_section
                title="Instance identity"
                description="Choose the icon, name, and description used throughout Contexla."
              >
                <.icon_picker
                  id="instance-icon"
                  name={@form[:icon].name}
                  value={@form[:icon].value}
                  default_icon={@definition.icon}
                />
                <.input field={@form[:name]} label="Instance name" required />
                <.input
                  field={@form[:description]}
                  type="textarea"
                  label="Description"
                  placeholder="A short description of this Application Instance"
                  rows="2"
                />
              </.form_section>
              <:actions>
                <UIButton.button type="submit" variant="primary">Save settings</UIButton.button>
              </:actions>
            </.form_layout>
          </.form>
        </.panel>
      </.application_frame>
    </Layouts.app>
    """
  end
end

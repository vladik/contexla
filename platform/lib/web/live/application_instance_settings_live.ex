defmodule Contexla.Platform.Web.ApplicationInstanceSettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Packages.Registry
  alias Contexla.Platform.ScheduledOperations

  @impl true
  def mount(%{"instance_id" => instance_id}, _session, socket) do
    scope = socket.assigns.current_scope
    instance = Applications.get_instance!(scope, instance_id)
    {:ok, definition} = Registry.fetch_application(instance.application_id)
    {:ok, settings_surface} = Registry.fetch_settings_surface(instance.application_id)
    {:ok, changeset} = Applications.change_instance_settings(scope, instance.id)

    {:ok,
     socket
     |> assign(:page_title, "#{instance.name} Settings")
     |> assign(:instance, instance)
     |> assign(:definition, definition)
     |> assign(:application_settings_path, settings_surface.path)
     |> assign(:form, to_form(changeset, as: :instance))
     |> assign(:schedules, ScheduledOperations.list_for_instance(instance_id))
     |> assign(:sched_form_operation_id, "")
     |> assign(:sched_form_cron, "")}
  end

  @impl true
  def handle_event("validate", %{"instance" => attrs}, socket) do
    {:ok, changeset} =
      Applications.change_instance_settings(
        socket.assigns.current_scope,
        socket.assigns.instance.id,
        attrs
      )

    {:noreply, assign(socket, :form, to_form(%{changeset | action: :validate}, as: :instance))}
  end

  def handle_event("add_schedule", %{"operation_id" => op_id, "cron" => cron}, socket) do
    instance = socket.assigns.instance

    case ScheduledOperations.create(instance.id, %{operation_id: op_id, cron_expression: cron}) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:schedules, ScheduledOperations.list_for_instance(instance.id))
         |> assign(:sched_form_operation_id, "")
         |> assign(:sched_form_cron, "")}

      {:error, changeset} ->
        error =
          Enum.map_join(changeset.errors, ", ", fn {field, {msg, _}} -> "#{field}: #{msg}" end)

        {:noreply, put_flash(socket, :error, "Could not add schedule: #{error}")}
    end
  end

  def handle_event("delete_schedule", %{"id" => id}, socket) do
    instance = socket.assigns.instance
    ScheduledOperations.delete(id, instance.id)
    {:noreply, assign(socket, :schedules, ScheduledOperations.list_for_instance(instance.id))}
  end

  def handle_event("toggle_schedule", %{"id" => id, "enabled" => enabled}, socket) do
    instance = socket.assigns.instance
    ScheduledOperations.update(id, instance.id, %{enabled: enabled == "true"})
    {:noreply, assign(socket, :schedules, ScheduledOperations.list_for_instance(instance.id))}
  end

  def handle_event("save", %{"instance" => attrs}, socket) do
    case Applications.update_instance_settings(
           socket.assigns.current_scope,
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

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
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

        <%!-- Schedules panel --%>
        <.panel
          title="Schedules"
          description="Run operations automatically on a cron schedule."
          icon="hero-clock"
        >
          <div :if={@schedules == []} class="text-sm text-text-muted">
            No schedules configured.
          </div>

          <div :if={@schedules != []} class="mb-4 divide-y divide-border rounded-lg border border-border">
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
            <UIButton.button type="submit" variant="soft" size="sm">Add schedule</UIButton.button>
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

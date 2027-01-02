defmodule Contexla.Platform.Web.Applications.SettingsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Categorization
  alias Contexla.Platform.Connections
  alias Contexla.Platform.Notifications
  alias Contexla.Platform.Webhooks
  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Scheduling

  @impl true
  def mount(%{"instance_id" => instance_id}, _session, socket) do
    ctx = socket.assigns.current_user_context
    instance = Applications.get_instance!(ctx, instance_id)
    {:ok, definition} = BundleRegistry.fetch_application(instance.application_id)
    {:ok, settings_surface} = BundleRegistry.fetch_settings_surface(instance.application_id)
    {:ok, changeset} = Applications.change_instance_settings(ctx, instance.id)

    is_admin = ctx.role == :admin

    {assigned_connection_ids, all_connections} =
      if is_admin do
        ids = Applications.list_assigned_connections(ctx, instance_id)
        conns = Connections.list_connections()
        {ids, conns}
      else
        {[], []}
      end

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
     |> assign(:outbound_endpoints, Webhooks.list_endpoints(instance_id))
     |> assign(:selected_endpoint_id, nil)
     |> assign(:endpoint_deliveries, [])
     |> assign(:new_endpoint_secret, nil)
     |> assign(:notification_groups_select, Notifications.list_for_select())
     |> assign(:is_admin, is_admin)
     |> assign(:assigned_connection_ids, assigned_connection_ids)
     |> assign(:all_connections, all_connections)
     |> assign(:conn_assign_id, "")
     |> assign(:tag_filter, "")
     |> assign(:catalog_open, false)
     |> assign(:tag_create_name, nil)
     |> assign(:pending_tags, %{})
     |> load_tags()
     |> apply_tag_filter()}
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

    Scheduling.toggle_operation(
      socket.assigns.current_user_context,
      id,
      instance.id,
      enabled == "true"
    )

    {:noreply, assign(socket, :schedules, Scheduling.list_operations(instance.id))}
  end

  @impl true
  def handle_event("add_endpoint", params, socket) do
    instance = socket.assigns.instance
    attrs = Map.take(params, ["url", "events"])

    case Webhooks.create_endpoint(socket.assigns.current_user_context, instance.id, attrs) do
      {:ok, raw_secret, _endpoint} ->
        {:noreply,
         socket
         |> assign(:outbound_endpoints, Webhooks.list_endpoints(instance.id))
         |> assign(:new_endpoint_secret, raw_secret)}

      {:error, %Ecto.Changeset{} = changeset} ->
        error =
          Enum.map_join(changeset.errors, ", ", fn {field, {msg, _}} -> "#{field}: #{msg}" end)

        {:noreply, put_flash(socket, :error, "Could not add endpoint: #{error}")}

      {:error, :invalid_webhook_url} ->
        {:noreply, put_flash(socket, :error, "Enter a valid HTTP or HTTPS endpoint URL.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Could not add endpoint.")}
    end
  end

  @impl true
  def handle_event("delete_endpoint", %{"id" => id}, socket) do
    instance = socket.assigns.instance
    Webhooks.delete_endpoint(socket.assigns.current_user_context, id, instance.id)

    selected =
      if socket.assigns.selected_endpoint_id == id,
        do: nil,
        else: socket.assigns.selected_endpoint_id

    {:noreply,
     socket
     |> assign(:outbound_endpoints, Webhooks.list_endpoints(instance.id))
     |> assign(:selected_endpoint_id, selected)
     |> assign(
       :endpoint_deliveries,
       if(selected, do: socket.assigns.endpoint_deliveries, else: [])
     )
     |> assign(:new_endpoint_secret, nil)}
  end

  @impl true
  def handle_event("toggle_endpoint", %{"id" => id, "enabled" => enabled}, socket) do
    instance = socket.assigns.instance

    Webhooks.toggle_endpoint(
      socket.assigns.current_user_context,
      id,
      instance.id,
      enabled == "true"
    )

    {:noreply, assign(socket, :outbound_endpoints, Webhooks.list_endpoints(instance.id))}
  end

  @impl true
  def handle_event("select_endpoint", %{"id" => id}, socket) do
    case endpoint_history(socket, id) do
      {:ok, %{entries: deliveries}} ->
        {:noreply,
         socket |> assign(:selected_endpoint_id, id) |> assign(:endpoint_deliveries, deliveries)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Endpoint history is unavailable.")}
    end
  end

  @impl true
  def handle_event("redeliver_delivery", %{"id" => id}, socket) do
    endpoint_id = socket.assigns.selected_endpoint_id

    result =
      Webhooks.redeliver(
        socket.assigns.current_user_context,
        socket.assigns.instance.id,
        endpoint_id,
        id
      )

    case {result, endpoint_history(socket, endpoint_id)} do
      {{:ok, _}, {:ok, %{entries: deliveries}}} ->
        {:noreply,
         socket
         |> assign(:endpoint_deliveries, deliveries)
         |> put_flash(:info, "Redelivery queued.")}

      _ ->
        {:noreply, put_flash(socket, :error, "Redelivery is unavailable.")}
    end
  end

  @impl true
  def handle_event("dismiss_endpoint_secret", _params, socket) do
    {:noreply, assign(socket, :new_endpoint_secret, nil)}
  end

  @impl true
  def handle_event("assign_connection", %{"connection_id" => ""}, socket) do
    {:noreply, socket}
  end

  def handle_event("assign_connection", %{"connection_id" => connection_id}, socket) do
    ctx = socket.assigns.current_user_context
    instance = socket.assigns.instance

    case Applications.assign_connection(ctx, instance.id, connection_id) do
      :ok ->
        ids = Applications.list_assigned_connections(ctx, instance.id)

        {:noreply,
         socket
         |> assign(:assigned_connection_ids, ids)
         |> assign(:conn_assign_id, "")}

      {:error, :unauthorized} ->
        {:noreply,
         put_flash(socket, :error, "Only administrators can manage Connection assignments.")}
    end
  end

  @impl true
  def handle_event("unassign_connection", %{"id" => connection_id}, socket) do
    ctx = socket.assigns.current_user_context
    instance = socket.assigns.instance

    case Applications.unassign_connection(ctx, instance.id, connection_id) do
      :ok ->
        ids = Applications.list_assigned_connections(ctx, instance.id)
        {:noreply, assign(socket, :assigned_connection_ids, ids)}

      {:error, :unauthorized} ->
        {:noreply,
         put_flash(socket, :error, "Only administrators can manage Connection assignments.")}
    end
  end

  @impl true
  def handle_event("set_status", %{"status" => raw_status}, socket) do
    if socket.assigns.is_admin do
      ctx = socket.assigns.current_user_context
      instance = socket.assigns.instance
      status = String.to_existing_atom(raw_status)

      case Applications.update_instance_status(ctx, instance.id, status) do
        {:ok, updated} ->
          {:noreply,
           socket
           |> assign(:instance, updated)
           |> put_flash(:success, "Instance status changed to #{status}.")}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Could not update instance status.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Only administrators can change instance status.")}
    end
  end

  @impl true
  def handle_event("save", %{"instance" => attrs}, socket) do
    ctx = socket.assigns.current_user_context

    case Applications.update_instance_settings(ctx, socket.assigns.instance.id, attrs) do
      {:ok, instance} ->
        current_ids = MapSet.new(socket.assigns.assigned_tags, & &1.id)
        original_ids = socket.assigns.original_tag_ids
        pending = socket.assigns.pending_tags

        remove_ids = original_ids |> MapSet.difference(current_ids) |> MapSet.to_list()

        {pending_new_ids, real_assign_ids} =
          current_ids
          |> MapSet.difference(original_ids)
          |> MapSet.to_list()
          |> Enum.split_with(&Map.has_key?(pending, &1))

        create_names = Enum.map(pending_new_ids, &pending[&1])

        tag_result =
          if remove_ids == [] and real_assign_ids == [] and create_names == [] do
            {:ok, :no_changes}
          else
            Categorization.sync_instance_tags(
              ctx,
              "application_instance",
              instance.id,
              remove_ids,
              real_assign_ids,
              create_names
            )
          end

        socket =
          case tag_result do
            {:ok, _} ->
              put_flash(socket, :success, "Instance settings updated.")

            {:error, _} ->
              put_flash(socket, :error, "Settings saved but some tag changes failed.")
          end

        {:noreply, redirect(socket, to: "/applications/#{instance.id}/settings")}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :instance))}
    end
  end

  @impl true
  def handle_event("filter_catalog_tags", %{"filter" => text}, socket) do
    {:noreply, assign(socket, :tag_filter, text) |> apply_tag_filter()}
  end

  @impl true
  def handle_event("toggle_catalog_tags", _params, socket) do
    {:noreply, assign(socket, :catalog_open, not socket.assigns.catalog_open)}
  end

  @impl true
  def handle_event("dismiss_catalog_tags", _params, socket) do
    {:noreply,
     socket |> assign(:tag_filter, "") |> assign(:catalog_open, false) |> apply_tag_filter()}
  end

  @impl true
  def handle_event("assign_tag", %{"tag_id" => tag_id}, socket) do
    case Ecto.UUID.cast(tag_id) do
      {:ok, _} ->
        if length(socket.assigns.assigned_tags) >= 20 do
          {:noreply, put_flash(socket, :error, "This instance already has 20 tags.")}
        else
          case Enum.find(socket.assigns.catalog_tags, &(&1.id == tag_id)) do
            nil ->
              {:noreply, socket}

            tag ->
              updated = socket.assigns.assigned_tags ++ [tag]

              {:noreply,
               socket
               |> assign(:assigned_tags, updated)
               |> assign(:catalog_open, false)
               |> assign(:tag_filter, "")
               |> apply_tag_filter()}
          end
        end

      :error ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("remove_catalog_tag", %{"tag_id" => tag_id}, socket) do
    case Ecto.UUID.cast(tag_id) do
      {:ok, _} ->
        is_pending = Map.has_key?(socket.assigns.pending_tags, tag_id)

        updated_catalog =
          if is_pending,
            do: Enum.reject(socket.assigns.catalog_tags, &(&1.id == tag_id)),
            else: socket.assigns.catalog_tags

        {:noreply,
         socket
         |> assign(:assigned_tags, Enum.reject(socket.assigns.assigned_tags, &(&1.id == tag_id)))
         |> assign(:catalog_tags, updated_catalog)
         |> assign(:pending_tags, Map.delete(socket.assigns.pending_tags, tag_id))
         |> assign(:tag_filter, "")
         |> apply_tag_filter()}

      :error ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("create_and_assign_tag", %{"name" => name}, socket) do
    case String.trim(name) do
      "" ->
        {:noreply, socket}

      trimmed ->
        if length(socket.assigns.assigned_tags) >= 20 do
          {:noreply, put_flash(socket, :error, "This instance already has 20 tags.")}
        else
          normalized = Categorization.Tag.normalize_name(trimmed)

          case Enum.find(
                 socket.assigns.catalog_tags,
                 &(Categorization.Tag.normalize_name(&1.name) == normalized)
               ) do
            %{} = existing ->
              already_assigned = Enum.any?(socket.assigns.assigned_tags, &(&1.id == existing.id))

              updated =
                if already_assigned,
                  do: socket.assigns.assigned_tags,
                  else: socket.assigns.assigned_tags ++ [existing]

              {:noreply,
               socket
               |> assign(:assigned_tags, updated)
               |> assign(:catalog_open, false)
               |> assign(:tag_filter, "")
               |> apply_tag_filter()}

            nil ->
              temp_id = Ecto.UUID.generate()
              pending_tag = %Categorization.Tag{id: temp_id, name: trimmed}

              {:noreply,
               socket
               |> assign(:pending_tags, Map.put(socket.assigns.pending_tags, temp_id, trimmed))
               |> assign(:catalog_tags, socket.assigns.catalog_tags ++ [pending_tag])
               |> assign(:assigned_tags, socket.assigns.assigned_tags ++ [pending_tag])
               |> assign(:catalog_open, false)
               |> assign(:tag_filter, "")
               |> apply_tag_filter()}
          end
        end
    end
  end

  @impl true
  def handle_event("submit_catalog_tag", _params, socket) do
    cond do
      socket.assigns.tag_create_name != nil ->
        handle_event(
          "create_and_assign_tag",
          %{"name" => socket.assigns.tag_create_name},
          socket
        )

      socket.assigns.filtered_catalog_tags != [] ->
        first = hd(socket.assigns.filtered_catalog_tags)
        handle_event("assign_tag", %{"tag_id" => first.id}, socket)

      true ->
        {:noreply, socket}
    end
  end

  defp load_tags(socket) do
    ctx = socket.assigns.current_user_context
    instance = socket.assigns.instance

    {:ok, assigned} = Categorization.list_resource_tags(ctx, "application_instance", instance.id)
    catalog = Categorization.list_tags(ctx)

    socket
    |> assign(:assigned_tags, assigned)
    |> assign(:original_tag_ids, MapSet.new(assigned, & &1.id))
    |> assign(:catalog_tags, catalog)
  end

  defp apply_tag_filter(socket) do
    filter = socket.assigns[:tag_filter] || ""
    catalog = socket.assigns.catalog_tags
    assigned_ids = MapSet.new(socket.assigns.assigned_tags, & &1.id)

    filtered =
      catalog
      |> Enum.reject(&MapSet.member?(assigned_ids, &1.id))
      |> filter_by_text(filter)

    create_name =
      if String.trim(filter) != "" do
        normalized = Categorization.Tag.normalize_name(String.trim(filter))

        if Enum.any?(catalog, &(Categorization.Tag.normalize_name(&1.name) == normalized)),
          do: nil,
          else: String.trim(filter)
      else
        nil
      end

    socket
    |> assign(:filtered_catalog_tags, filtered)
    |> assign(:tag_create_name, create_name)
  end

  defp filter_by_text(tags, ""), do: tags

  defp filter_by_text(tags, text) do
    lower = String.downcase(text)
    Enum.filter(tags, &String.contains?(String.downcase(&1.name), lower))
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

  defp endpoint_history(socket, endpoint_id) do
    Webhooks.list_deliveries(
      socket.assigns.current_user_context,
      socket.assigns.instance.id,
      endpoint_id
    )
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

          <div
            :if={@schedules != []}
            class="mb-4 divide-y divide-border rounded-xl border border-border"
          >
            <div
              :for={sched <- @schedules}
              class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm"
            >
              <div class="min-w-0">
                <span class={[
                  "inline-block rounded-full px-2 py-0.5 text-xs font-medium mr-2",
                  if(sched.enabled,
                    do: "bg-primary-subtle text-primary",
                    else: "bg-surface-raised text-text-muted"
                  )
                ]}>
                  {if sched.enabled, do: "enabled", else: "disabled"}
                </span>
                <span class="font-mono text-xs">{sched.cron_expression}</span>
                <span class="ml-2 text-text-muted">→</span>
                <span class="ml-2 text-text">{sched.operation_id}</span>
                <span
                  :if={sched.max_attempts != 3}
                  class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted"
                >
                  {sched.max_attempts} attempts
                </span>
                <span
                  :if={sched.max_concurrent}
                  class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted"
                >
                  max {sched.max_concurrent} concurrent
                </span>
                <span
                  :if={sched.triggers_operation_id}
                  class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted"
                >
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
          <div
            :if={@new_endpoint_secret}
            class="mb-4 flex items-start gap-3 rounded-lg border border-emerald-300 bg-emerald-50 p-3 dark:border-emerald-700 dark:bg-emerald-950"
          >
            <.icon name="hero-check-circle" class="mt-0.5 size-5 shrink-0 text-emerald-600" />
            <div class="min-w-0 flex-1">
              <p class="text-sm font-medium text-emerald-800 dark:text-emerald-200">
                Signing secret — copy it now, it won't be shown again.
              </p>
              <code class="mt-1 block break-all rounded bg-emerald-100 px-2 py-1 font-mono text-xs text-emerald-900 dark:bg-emerald-900 dark:text-emerald-100">{@new_endpoint_secret}</code>
              <p class="mt-1 text-xs text-emerald-700 dark:text-emerald-300">
                Decode the hex string to bytes, then compute <code>HMAC-SHA256(key, body)</code>
                to verify <code>X-Contexla-Signature: sha256=&lt;hex&gt;</code> on incoming requests.
              </p>
            </div>
            <button
              phx-click="dismiss_endpoint_secret"
              class="shrink-0 text-emerald-600 hover:text-emerald-800"
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>

          <div
            :if={@outbound_endpoints != []}
            class="mb-4 divide-y divide-border rounded-xl border border-border"
          >
            <div :for={ep <- @outbound_endpoints} class="flex items-center gap-3 px-3 py-2.5 text-sm">
              <button
                phx-click="select_endpoint"
                phx-value-id={ep.id}
                class="min-w-0 flex-1 text-left"
              >
                <span class={"block truncate font-mono text-xs #{if @selected_endpoint_id == ep.id, do: "text-primary font-medium", else: "text-text"}"}>{ep.name ||
                  "Webhook #{ep.signing_prefix}"}</span>
                <div class="mt-0.5 flex flex-wrap gap-1">
                  <span
                    :for={ev <- ep.events}
                    class="rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted"
                  >{ev}</span>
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
              <button
                phx-click="delete_endpoint"
                phx-value-id={ep.id}
                class="shrink-0 text-red-600 hover:text-red-700"
              >
                <.icon name="hero-trash" class="size-4" />
              </button>
            </div>
          </div>
          <p :if={@outbound_endpoints == []} class="mb-4 text-sm text-text-muted">
            No endpoints configured.
          </p>

          <div :if={@selected_endpoint_id} class="mb-4">
            <p class="mb-2 text-xs font-medium uppercase tracking-wide text-text-muted">
              Recent deliveries
            </p>
            <div
              :if={@endpoint_deliveries != []}
              class="divide-y divide-border rounded-xl border border-border"
            >
              <div :for={d <- @endpoint_deliveries} class="flex items-center gap-3 px-3 py-2 text-xs">
                <span class={"size-2 shrink-0 rounded-full #{case d.status do :accepted -> "bg-emerald-500"; status when status in [:failed, :exhausted, :uncertain] -> "bg-red-500"; _ -> "bg-amber-400" end}"} />
                <span class="flex-1 truncate text-text-muted">{d.purpose}</span>
                <span class="text-text-muted">{d.status}</span>
                <span :if={d.last_transport_status} class="text-text-muted">HTTP {d.last_transport_status}</span>
                <button
                  :if={d.status in [:failed, :exhausted, :uncertain]}
                  phx-click="redeliver_delivery"
                  phx-value-id={d.id}
                  class="font-medium text-primary hover:underline"
                >Redeliver</button>
              </div>
            </div>
            <p :if={@endpoint_deliveries == []} class="text-xs text-text-muted">No deliveries yet.</p>
          </div>

          <form :if={@is_admin} phx-submit="add_endpoint" class="flex flex-wrap items-end gap-3">
            <div class="flex-1">
              <label class="mb-1.5 block text-sm font-medium text-text-muted">URL</label>
              <input
                type="url"
                name="url"
                placeholder="https://..."
                required
                class="w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:border-primary focus:outline-none"
              />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Events</label>
              <div class="flex gap-3">
                <label class="flex items-center gap-1.5 text-sm">
                  <input type="checkbox" name="events[]" value="operation.completed" checked />
                  Completed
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
          :if={@is_admin}
          title="Connections"
          description="Authorize which Connections this Instance may access. Workers will reject any Connection not listed here."
          icon="hero-link"
        >
          <div
            :if={@assigned_connection_ids != []}
            class="mb-4 divide-y divide-border rounded-xl border border-border"
          >
            <div
              :for={conn_id <- @assigned_connection_ids}
              class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm"
            >
              <% conn = Enum.find(@all_connections, &(&1.id == conn_id)) %>
              <div class="min-w-0 flex-1">
                <span class="font-medium text-text">
                  {if conn, do: conn.name, else: conn_id}
                </span>
                <span
                  :if={conn}
                  class="ml-2 rounded bg-surface-muted px-1.5 py-0.5 text-xs text-text-muted"
                >
                  {conn.connector_key}
                </span>
              </div>
              <UIButton.button
                type="button"
                phx-click="unassign_connection"
                phx-value-id={conn_id}
                variant="ghost"
                size="sm"
              >
                Remove
              </UIButton.button>
            </div>
          </div>
          <p :if={@assigned_connection_ids == []} class="mb-4 text-sm text-text-muted">
            No Connections assigned. Workers for this Instance cannot access any Connection.
          </p>

          <form phx-submit="assign_connection" class="flex items-end gap-3">
            <div class="flex-1">
              <label class="mb-1.5 block text-sm font-medium text-text-muted">
                Add Connection
              </label>
              <select
                name="connection_id"
                class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option value="">Select a Connection…</option>
                <option
                  :for={conn <- @all_connections}
                  :if={conn.id not in @assigned_connection_ids}
                  value={conn.id}
                >
                  {conn.name} ({conn.connector_key})
                </option>
              </select>
            </div>
            <UIButton.button type="submit" variant="primary" size="sm">Assign</UIButton.button>
          </form>
        </.panel>

        <.panel
          :if={@is_admin}
          title="Lifecycle"
          description="Control whether this Instance can serve published Views and accept new operations."
          icon="hero-power"
        >
          <div class="flex items-center justify-between gap-4">
            <div class="flex items-center gap-3">
              <span class={[
                "inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium",
                case @instance.status do
                  :draft -> "bg-surface-raised text-text-muted"
                  :active -> "bg-primary-subtle text-primary"
                  :archived -> "bg-danger/10 text-danger"
                end
              ]}>
                {String.capitalize(to_string(@instance.status))}
              </span>
              <span class="text-sm text-text-muted">
                {case @instance.status do
                  :draft ->
                    "Draft — cannot serve published Views. Activate to allow publishing."

                  :active ->
                    "Active — Views can be published and served. Archive to decommission."

                  :archived ->
                    "Archived — View publishing and serving is disabled."
                end}
              </span>
            </div>
            <div class="flex shrink-0 gap-2">
              <UIButton.button
                :if={@instance.status == :draft}
                type="button"
                phx-click="set_status"
                phx-value-status="active"
                variant="primary"
                size="sm"
              >
                Activate
              </UIButton.button>
              <UIButton.button
                :if={@instance.status == :active}
                type="button"
                phx-click="set_status"
                phx-value-status="archived"
                variant="ghost"
                size="sm"
                class="text-danger hover:text-danger"
              >
                Archive
              </UIButton.button>
              <UIButton.button
                :if={@instance.status == :archived}
                type="button"
                phx-click="set_status"
                phx-value-status="active"
                variant="ghost"
                size="sm"
              >
                Reactivate
              </UIButton.button>
            </div>
          </div>
        </.panel>

        <.panel
          title="Tags"
          description="Assign shared organizational tags to this Instance."
          icon="hero-tag"
        >
          <.tag_input
            id="instance-tags"
            assigned_tags={@assigned_tags}
            suggestions={@filtered_catalog_tags}
            filter_value={@tag_filter}
            open={@catalog_open}
            create_name={@tag_create_name}
            placeholder="Select or create a tag…"
          />
          <p class="mt-2 text-xs text-text-muted">
            Changes are saved when you click Save settings below.
          </p>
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

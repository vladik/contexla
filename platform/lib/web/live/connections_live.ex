defmodule Contexla.Platform.Web.ConnectionsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Connections.{Gateway, OAuth}
  alias Contexla.Platform.Connections.WebhookSubscriptions
  alias Contexla.Platform.Packages

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Connections")
     |> assign(:conn_form_state, nil)
     |> assign(:conn_editing, nil)
     |> assign(:conn_form, nil)
     |> assign(:conn_connector_key, "http")
     |> assign(:conn_field_values, %{})
     |> assign(:conn_test_result, nil)
     |> assign(:conn_manifest_defaults, %{})
     |> assign(:conn_events, [])
     |> assign(:conn_supports_receive, false)
     |> assign(:conn_webhook_url, nil)
     |> assign(:conn_subscriptions, [])
     |> assign(:conn_all_instances, [])
     |> assign(:conn_sub_instance_id, "")
     |> assign(:conn_sub_operations, [])
     |> assign(:conn_sub_operation_id, "")
     |> load_connections()}
  end

  @impl true
  def handle_event("new_conn", _, socket) do
    {:noreply,
     socket
     |> assign(:conn_form_state, :new)
     |> assign(:conn_connector_key, "http")
     |> assign(:conn_field_values, %{})
     |> assign(:conn_test_result, nil)
     |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults("http"))
     |> assign(:conn_editing, %Connection{})
     |> assign(:conn_form, to_form(Connection.changeset(%Connection{}, %{})))
     |> assign(:conn_supports_receive, connector_supports_receive?("http"))
     |> assign(:conn_webhook_url, nil)}
  end

  def handle_event("edit_conn", %{"id" => id}, socket) do
    connection = Connections.get_connection!(id)

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Contexla.PubSub, "oauth:#{id}")
    end

    {:noreply,
     socket
     |> assign(:conn_form_state, :edit)
     |> assign(:conn_connector_key, connection.connector_key)
     |> assign(:conn_field_values, initial_field_values(connection))
     |> assign(:conn_test_result, nil)
     |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults(connection.connector_key))
     |> assign(:conn_editing, connection)
     |> assign(:conn_form, to_form(Connection.changeset(connection, %{})))
     |> assign(:conn_events, ConnectionEvents.list_for_connection(connection.id, limit: 20))
     |> assign(:conn_supports_receive, connector_supports_receive?(connection.connector_key))
     |> assign(:conn_webhook_url, webhook_url(connection.id))
     |> assign(:conn_subscriptions, WebhookSubscriptions.list_all_for_connection(connection.id))
     |> assign(:conn_all_instances, load_all_instances())
     |> assign(:conn_sub_instance_id, "")
     |> assign(:conn_sub_operations, [])
     |> assign(:conn_sub_operation_id, "")}
  end

  def handle_event("cancel_conn", _, socket) do
    {:noreply, close_form(socket)}
  end

  def handle_event("set_conn_connector", %{"connector_key" => key}, socket) do
    {:noreply,
     socket
     |> assign(:conn_connector_key, key)
     |> assign(:conn_field_values, %{})
     |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults(key))
     |> assign(:conn_supports_receive, connector_supports_receive?(key))}
  end

  def handle_event("validate_conn", %{"connection" => params}, socket) do
    field_values = Map.merge(params["settings"] || %{}, params["credentials"] || %{})

    changeset =
      socket.assigns.conn_editing
      |> Connection.changeset(params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:conn_form, to_form(changeset))
     |> assign(:conn_editing, Ecto.Changeset.apply_changes(changeset))
     |> assign(:conn_field_values, field_values)}
  end

  def handle_event("save_conn", %{"connection" => params}, socket) do
    params = maybe_merge_credentials(socket.assigns.conn_form_state, socket.assigns.conn_editing, params)

    scope = socket.assigns.current_user_context

    result =
      case socket.assigns.conn_form_state do
        :new -> Connections.create_connection(scope, params)
        :edit -> Connections.update_connection(scope, socket.assigns.conn_editing, params)
      end

    case result do
      {:ok, _connection} ->
        {:noreply,
         socket
         |> load_connections()
         |> close_form()}

      {:error, changeset} ->
        {:noreply, assign(socket, :conn_form, to_form(changeset))}
    end
  end

  def handle_event("test_conn", _, socket) do
    connection =
      case socket.assigns.conn_form_state do
        :edit ->
          Connections.get_connection!(socket.assigns.conn_editing.id)

        :new ->
          %Connection{
            connector_key: socket.assigns.conn_connector_key,
            credentials: socket.assigns.conn_editing.credentials || %{},
            settings: socket.assigns.conn_editing.settings || %{}
          }
      end

    test_result =
      case Gateway.test_connection(connection) do
        :ok -> {:ok, "Connection successful"}
        {:error, reason} -> {:error, format_test_error(reason)}
      end

    {:noreply, assign(socket, :conn_test_result, test_result)}
  end

  def handle_event("delete_conn", %{"id" => id}, socket) do
    connection = Connections.get_connection!(id)
    {:ok, _} = Connections.delete_connection(socket.assigns.current_user_context, connection)
    {:noreply, load_connections(socket)}
  end

  def handle_event("oauth2_authorize", _, socket) do
    connection = socket.assigns.conn_editing
    connector_key = socket.assigns.conn_connector_key
    user_id = socket.assigns.current_user_context.user.id
    redirect_uri = url(~p"/oauth2/callback")

    result =
      with {:ok, definition} <- Gateway.connector_definition(connector_key),
           {:ok, auth_url} <- OAuth.build_authorization_url(connection, definition, redirect_uri, user_id) do
        {:ok, auth_url}
      end

    case result do
      {:ok, auth_url} -> {:noreply, push_event(socket, "open_oauth_window", %{url: auth_url})}
      _ -> {:noreply, socket}
    end
  end

  def handle_event("sub_select_instance", %{"instance_id" => instance_id}, socket) do
    operations = operations_for_instance(instance_id)
    first_op = List.first(operations)

    {:noreply,
     socket
     |> assign(:conn_sub_instance_id, instance_id)
     |> assign(:conn_sub_operations, operations)
     |> assign(:conn_sub_operation_id, if(first_op, do: first_op.id, else: ""))}
  end

  def handle_event("sub_select_operation", %{"operation_id" => op_id}, socket) do
    {:noreply, assign(socket, :conn_sub_operation_id, op_id)}
  end

  def handle_event("add_webhook_sub", _params, socket) do
    %{
      conn_editing: connection,
      conn_sub_instance_id: instance_id,
      conn_sub_operation_id: operation_id
    } = socket.assigns

    if instance_id != "" and operation_id != "" do
      WebhookSubscriptions.create(connection.id, %{
        application_instance_id: instance_id,
        operation_id: operation_id,
        enabled: true
      })
    end

    subscriptions = WebhookSubscriptions.list_all_for_connection(connection.id)
    {:noreply, assign(socket, :conn_subscriptions, subscriptions)}
  end

  def handle_event("delete_webhook_sub", %{"id" => sub_id}, socket) do
    connection = socket.assigns.conn_editing
    WebhookSubscriptions.delete(sub_id, connection.id)
    subscriptions = WebhookSubscriptions.list_all_for_connection(connection.id)
    {:noreply, assign(socket, :conn_subscriptions, subscriptions)}
  end

  def handle_event("toggle_webhook_sub", %{"id" => sub_id, "enabled" => enabled}, socket) do
    connection = socket.assigns.conn_editing
    WebhookSubscriptions.toggle(sub_id, connection.id, enabled == "true")
    subscriptions = WebhookSubscriptions.list_all_for_connection(connection.id)
    {:noreply, assign(socket, :conn_subscriptions, subscriptions)}
  end

  @impl true
  def handle_info(:oauth_complete, socket) do
    updated_editing =
      case socket.assigns.conn_editing do
        %{id: id} when not is_nil(id) -> Connections.get_connection!(id)
        other -> other
      end

    {:noreply,
     socket
     |> assign(:conn_editing, updated_editing)
     |> load_connections()}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user_context={@current_user_context} current_path={@current_path} instances={@navigation_instances}>
      <.surface>
        <:header>
          <.header id="connections-page-header" icon="hero-link">
            Connections
            <:subtitle>Configured access to external systems, shared across all Application Instances</:subtitle>
            <:actions>
              <UIButton.button phx-click="new_conn" variant="primary" size="sm">
                <.icon name="hero-plus" class="size-4" /> New Connection
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <%!-- Form panel --%>
        <div
          :if={@conn_form_state != nil}
          id="conn-form-panel"
          phx-hook="OAuthPopup"
          class="mb-5 rounded-2xl border border-border bg-surface p-5"
        >
          <h2 class="mb-4 text-sm font-semibold text-text">
            {if @conn_form_state == :new, do: "New connection", else: "Edit: #{@conn_editing.name}"}
          </h2>

          <%!-- Connector selector (outside main form — resets field values) --%>
          <form phx-change="set_conn_connector" class="mb-5">
            <label class="mb-1.5 block text-sm font-medium text-text-muted">System type</label>
            <select
              name="connector_key"
              class="block w-full max-w-sm rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text outline-none focus:border-primary"
            >
              <option
                :for={{key, label} <- Gateway.available_connectors()}
                value={key}
                selected={@conn_connector_key == key}
              >
                {label}
              </option>
            </select>
          </form>

          <.form
            for={@conn_form}
            phx-change="validate_conn"
            phx-submit="save_conn"
            class="space-y-4"
          >
            <input type="hidden" name="connection[connector_key]" value={@conn_connector_key} />

            <div class="grid gap-4 sm:grid-cols-2">
              <.input field={@conn_form[:name]} label="Name" placeholder="ERP Production" />
              <.input
                field={@conn_form[:description]}
                label="Description"
                placeholder="Optional notes about this connection"
              />
            </div>

            <%!-- Connector-declared fields grouped by section --%>
            <div :for={{section, fields} <- grouped_visible_fields(@conn_connector_key, @conn_field_values)}>
              <%!-- Section header (Connection / Authentication) --%>
              <div :if={section != nil} class="flex items-center gap-3 pb-1 pt-2">
                <p class="shrink-0 text-xs font-semibold uppercase tracking-wide text-text-muted">
                  {section_label(section)}
                </p>
                <div class="flex-1 border-t border-border"></div>
              </div>
              <%!-- Fields in this section (all visible — filtering done in grouped_visible_fields) --%>
              <div :for={field <- fields} class="mt-3 first:mt-0">
                <label class="mb-1.5 block text-sm font-medium text-text-muted">
                  {field.label}
                  <span :if={field_required?(field)} class="ml-0.5 text-red-500" title="Required">*</span>
                </label>
                <select
                  :if={field.type == :select}
                  name={conn_field_name(field)}
                  class="block w-full max-w-sm rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text outline-none focus:border-primary"
                >
                  <option
                    :for={{opt_label, opt_value} <- field.options}
                    value={opt_value}
                    selected={field_current_value(field, @conn_editing, @conn_field_values) == opt_value}
                  >
                    {opt_label}
                  </option>
                </select>
                <div :if={field.type == :oauth2} class="mt-1">
                  <div :if={OAuth.connected?(@conn_editing)} class="flex items-center gap-3">
                    <span class="text-sm text-green-600">
                      <.icon name="hero-check-circle" class="inline size-4" /> Connected
                    </span>
                    <UIButton.button type="button" phx-click="oauth2_authorize" variant="ghost" size="sm">
                      Re-authorize
                    </UIButton.button>
                  </div>
                  <div :if={not OAuth.connected?(@conn_editing)}>
                    <UIButton.button
                      type="button"
                      phx-click="oauth2_authorize"
                      variant="soft"
                      size="sm"
                      disabled={@conn_form_state == :new}
                    >
                      Authorize access
                    </UIButton.button>
                    <p :if={@conn_form_state == :new} class="mt-1 text-xs text-text-muted">
                      Save the connection first, then authorize.
                    </p>
                  </div>
                </div>
                <input
                  :if={field.type != :select and field.type != :oauth2}
                  type={conn_input_type(field.type)}
                  name={conn_field_name(field)}
                  value={if field.secret, do: "", else: field_current_value(field, @conn_editing, @conn_field_values)}
                  placeholder={conn_field_placeholder(field, @conn_form_state)}
                  autocomplete={if field.secret, do: "off", else: "on"}
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
                <p :if={field_hint(field)} class="mt-1 text-xs text-text-muted">{field_hint(field)}</p>
              </div>
            </div>

            <%!-- Advanced settings --%>
            <details class="rounded-lg border border-border">
              <summary class="cursor-pointer select-none px-4 py-2.5 text-sm font-medium text-text-muted hover:text-text">
                Advanced settings
              </summary>
              <div class="border-t border-border px-4 py-4">
                <p class="mb-3 text-xs text-text-muted">
                  Override connector defaults for this connection. Leave blank to use the connector manifest value.
                </p>
                <div class="grid gap-4 sm:grid-cols-3">
                  <div>
                    <label class="mb-1.5 block text-sm font-medium text-text-muted">
                      Failure threshold
                    </label>
                    <input
                      type="number"
                      name="connection[settings][failure_threshold]"
                      value={settings_value(@conn_editing, "failure_threshold")}
                      placeholder={placeholder_int(@conn_manifest_defaults[:failure_threshold], "5")}
                      min="1"
                      class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                    />
                  </div>
                  <div>
                    <label class="mb-1.5 block text-sm font-medium text-text-muted">
                      Max concurrency
                    </label>
                    <input
                      type="number"
                      name="connection[settings][max_concurrency]"
                      value={settings_value(@conn_editing, "max_concurrency")}
                      placeholder={placeholder_int(@conn_manifest_defaults[:max_concurrency], "unlimited")}
                      min="1"
                      class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                    />
                  </div>
                  <div>
                    <label class="mb-1.5 block text-sm font-medium text-text-muted">
                      Rate limit / minute
                    </label>
                    <input
                      type="number"
                      name="connection[settings][rate_limit_per_minute]"
                      value={settings_value(@conn_editing, "rate_limit_per_minute")}
                      placeholder={placeholder_int(@conn_manifest_defaults[:rate_limit_per_minute], "unlimited")}
                      min="1"
                      class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                    />
                  </div>
                </div>
              </div>
            </details>

            <div class="flex items-center gap-3 pt-1">
              <UIButton.button type="submit" variant="primary" size="sm">Save</UIButton.button>
              <UIButton.button
                type="button"
                phx-click="test_conn"
                variant="soft"
                size="sm"
              >
                Test connection
              </UIButton.button>
              <UIButton.button type="button" phx-click="cancel_conn" variant="ghost" size="sm">
                Cancel
              </UIButton.button>
            </div>

            <div :if={@conn_test_result != nil} class="mt-2 text-sm">
              <span :if={elem(@conn_test_result, 0) == :ok} class="text-green-600">
                <.icon name="hero-check-circle" class="inline size-4" />
                {elem(@conn_test_result, 1)}
              </span>
              <span :if={elem(@conn_test_result, 0) == :error} class="text-red-600">
                <.icon name="hero-x-circle" class="inline size-4" />
                {elem(@conn_test_result, 1)}
              </span>
            </div>
          </.form>

          <%!-- Webhook URL (edit mode, receive-capable connectors only) --%>
          <div
            :if={@conn_form_state == :edit and @conn_supports_receive}
            class="mt-4 rounded-lg border border-border p-4"
          >
            <p class="mb-1 text-sm font-medium text-text">Webhook URL</p>
            <p class="mb-2 text-xs text-text-muted">
              Paste this URL into the external service to send events to this connection.
            </p>
            <input
              type="text"
              readonly
              value={@conn_webhook_url}
              class="block w-full rounded-lg border border-border bg-surface-raised px-3 py-2 font-mono text-xs text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              onclick="this.select()"
            />
          </div>

          <%!-- Webhook triggers (edit mode, receive-capable connectors only) --%>
          <details
            :if={@conn_form_state == :edit and @conn_supports_receive}
            class="mt-4 rounded-lg border border-border"
          >
            <summary class="cursor-pointer select-none px-4 py-2.5 text-sm font-medium text-text-muted hover:text-text">
              Webhook triggers
            </summary>
            <div class="border-t border-border px-4 py-4 space-y-3">
              <p class="text-xs text-text-muted">
                Operations to run when this connection receives a webhook. Each incoming webhook dispatches all enabled triggers.
              </p>

              <%!-- Existing subscriptions --%>
              <div :if={@conn_subscriptions != []} class="divide-y divide-border rounded-lg border border-border">
                <div
                  :for={sub <- @conn_subscriptions}
                  class="flex items-center justify-between gap-3 px-3 py-2 text-xs"
                >
                  <div class="min-w-0">
                    <span class={["inline-block rounded-full px-2 py-0.5 font-medium text-[11px]", if(sub.enabled, do: "bg-primary-subtle text-primary", else: "bg-surface-raised text-text-muted")]}>
                      {if sub.enabled, do: "enabled", else: "disabled"}
                    </span>
                    <span class="ml-2 truncate text-text">{sub.operation_id}</span>
                    <span class="ml-1 text-text-muted">on {short_id(sub.application_instance_id)}</span>
                  </div>
                  <div class="flex shrink-0 gap-1">
                    <UIButton.button
                      type="button"
                      phx-click="toggle_webhook_sub"
                      phx-value-id={sub.id}
                      phx-value-enabled={to_string(!sub.enabled)}
                      variant="ghost"
                      size="sm"
                    >
                      {if sub.enabled, do: "Disable", else: "Enable"}
                    </UIButton.button>
                    <UIButton.button
                      type="button"
                      phx-click="delete_webhook_sub"
                      phx-value-id={sub.id}
                      variant="ghost"
                      size="sm"
                    >
                      Remove
                    </UIButton.button>
                  </div>
                </div>
              </div>

              <%!-- Add subscription form --%>
              <div class="rounded-lg border border-border px-3 py-3 space-y-2">
                <p class="text-xs font-medium text-text-muted">Add trigger</p>
                <div class="flex flex-wrap gap-2 items-end">
                  <div>
                    <label class="mb-1 block text-xs text-text-muted">Instance</label>
                    <form phx-change="sub_select_instance">
                      <select
                        name="instance_id"
                        class="block rounded-lg border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary"
                      >
                        <option value="">Select instance…</option>
                        <option
                          :for={inst <- @conn_all_instances}
                          value={inst.id}
                          selected={@conn_sub_instance_id == inst.id}
                        >
                          {inst.name}
                        </option>
                      </select>
                    </form>
                  </div>
                  <div :if={@conn_sub_instance_id != "" and @conn_sub_operations != []}>
                    <label class="mb-1 block text-xs text-text-muted">Operation</label>
                    <form phx-change="sub_select_operation">
                      <select
                        name="operation_id"
                        class="block rounded-lg border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary"
                      >
                        <option
                          :for={op <- @conn_sub_operations}
                          value={op.id}
                          selected={@conn_sub_operation_id == op.id}
                        >
                          {op.name || op.id}
                        </option>
                      </select>
                    </form>
                  </div>
                  <UIButton.button
                    :if={@conn_sub_instance_id != "" and @conn_sub_operation_id != ""}
                    type="button"
                    phx-click="add_webhook_sub"
                    variant="soft"
                    size="sm"
                  >
                    Add
                  </UIButton.button>
                </div>
              </div>
            </div>
          </details>

          <%!-- Recent connection activity (edit mode only) --%>
          <details :if={@conn_form_state == :edit} class="mt-4 rounded-lg border border-border">
            <summary class="cursor-pointer select-none px-4 py-2.5 text-sm font-medium text-text-muted hover:text-text">
              Recent activity (last 20)
            </summary>
            <div class="border-t border-border">
              <div :if={@conn_events == []} class="px-4 py-4 text-sm text-text-muted">
                No activity recorded yet.
              </div>
              <div :if={@conn_events != []} class="divide-y divide-border">
                <div
                  :for={event <- @conn_events}
                  class="flex items-center justify-between gap-3 px-4 py-2.5 text-xs"
                >
                  <div class="flex min-w-0 items-center gap-2">
                    <span class={["inline-flex rounded-full px-2 py-0.5 font-medium", event_type_class(event.event_type)]}>
                      {event.event_type}
                    </span>
                    <span :if={event.outcome} class={["inline-flex rounded-full px-2 py-0.5 font-medium", outcome_class(event.outcome)]}>
                      {event.outcome}
                    </span>
                    <span :if={event.error_code} class="truncate text-danger">{event.error_code}</span>
                  </div>
                  <div class="shrink-0 text-end text-text-muted">
                    <span :if={event.duration_ms}>
                      {if event.duration_ms < 1000, do: "#{event.duration_ms}ms", else: "#{Float.round(event.duration_ms / 1000, 1)}s"}
                      ·
                    </span>
                    <span>{format_event_time(event.inserted_at)}</span>
                  </div>
                </div>
              </div>
            </div>
          </details>
        </div>

        <%!-- Connections list --%>
        <div class="overflow-hidden rounded-2xl border border-border bg-surface">
          <div class="border-b border-border px-4 py-3 sm:px-5">
            <h2 class="text-sm font-semibold text-text">Connected Systems</h2>
            <p class="mt-0.5 text-xs text-text-muted">
              Reusable connections referenced by Sources and Targets in any monitor
            </p>
          </div>
          <div class="divide-y divide-border">
            <div
              :for={conn <- @connections}
              class="flex items-center justify-between gap-4 px-4 py-3 sm:px-5"
            >
              <div class="flex min-w-0 items-center gap-3">
                <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
                  <.icon name="hero-link" class="size-4" />
                </span>
                <div class="min-w-0">
                  <div class="flex items-center gap-2">
                    <p class="truncate text-sm font-semibold text-text">{conn.name}</p>
                    <.health_dot health={Map.get(@conn_healths, conn.id, {:healthy, nil})} />
                  </div>
                  <p class="mt-0.5 truncate text-xs text-text-muted">
                    {connector_label(conn.connector_key)}{if e = conn.settings["endpoint"], do: " · #{e}", else: ""}
                  </p>
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-2">
                <UIButton.button
                  phx-click="edit_conn"
                  phx-value-id={conn.id}
                  variant="ghost"
                  size="sm"
                >
                  Edit
                </UIButton.button>
                <UIButton.button
                  phx-click="delete_conn"
                  phx-value-id={conn.id}
                  variant="ghost"
                  size="sm"
                  data-confirm="Delete this connection? Sources using it will stop working."
                >
                  Delete
                </UIButton.button>
              </div>
            </div>
            <div :if={@connections == []} class="py-12 text-center">
              <.icon name="hero-link-slash" class="mx-auto mb-3 size-8 text-text-muted/50" />
              <p class="text-sm font-medium text-text">No connections yet</p>
              <p class="mt-1 text-xs text-text-muted">
                Add a connection to let monitors reach external systems.
              </p>
            </div>
          </div>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  attr :health, :any, required: true

  defp health_dot(assigns) do
    {dot_class, dot_title} =
      case assigns.health do
        {:healthy, _} -> {"bg-green-500", "Healthy"}
        {:degraded, %{failure_count: n}} -> {"bg-amber-400", "Degraded (#{n} recent failures)"}
        {:degraded, _} -> {"bg-amber-400", "Degraded"}
        {:unavailable, reason} -> {"bg-red-500", "Unavailable: #{reason}"}
      end

    assigns = assign(assigns, dot_class: dot_class, dot_title: dot_title)

    ~H"""
    <span class={"size-2 rounded-full #{@dot_class}"} title={@dot_title}></span>
    """
  end

  defp load_connections(socket) do
    connections = Connections.list_connections()
    healths = Map.new(connections, fn c -> {c.id, Gateway.connection_health(c.id)} end)
    socket |> assign(:connections, connections) |> assign(:conn_healths, healths)
  end

  defp close_form(socket) do
    socket
    |> assign(:conn_form_state, nil)
    |> assign(:conn_editing, nil)
    |> assign(:conn_form, nil)
    |> assign(:conn_connector_key, "http")
    |> assign(:conn_field_values, %{})
    |> assign(:conn_test_result, nil)
    |> assign(:conn_manifest_defaults, %{})
    |> assign(:conn_events, [])
    |> assign(:conn_supports_receive, false)
    |> assign(:conn_webhook_url, nil)
    |> assign(:conn_subscriptions, [])
    |> assign(:conn_all_instances, [])
    |> assign(:conn_sub_instance_id, "")
    |> assign(:conn_sub_operations, [])
    |> assign(:conn_sub_operation_id, "")
  end

  defp initial_field_values(connection) do
    settings = Map.new(connection.settings || %{}, fn {k, v} -> {k, to_string(v)} end)
    creds = Map.new(connection.credentials || %{}, fn {k, v} -> {k, to_string(v)} end)
    Map.merge(settings, creds)
  end

  defp grouped_visible_fields(connector_key, field_values) do
    connector_key
    |> Gateway.settings_fields()
    |> Enum.chunk_by(& &1.section)
    |> Enum.map(fn [first | _] = group ->
      visible = Enum.filter(group, &show_field?(&1, field_values))
      {first.section, visible}
    end)
    |> Enum.reject(fn {_section, fields} -> fields == [] end)
  end

  defp show_field?(%{show_when: nil}, _field_values), do: true

  defp show_field?(%{show_when: {dep_key, dep_value}}, field_values) do
    (field_values[to_string(dep_key)] || "") == dep_value
  end

  defp section_label(:connection), do: "Connection"
  defp section_label(:authentication), do: "Authentication"
  defp section_label(_), do: ""

  defp field_store(%{store: store}), do: store
  defp field_store(%{secret: true}), do: :credentials
  defp field_store(_), do: :settings

  defp conn_field_name(field) do
    namespace = field_store(field)
    "connection[#{namespace}][#{field.key}]"
  end

  defp conn_input_type(:url), do: "url"
  defp conn_input_type(:number), do: "number"
  defp conn_input_type(:password), do: "password"
  defp conn_input_type(_), do: "text"

  defp field_current_value(_field, nil, _field_values), do: ""

  defp field_current_value(%{type: :select} = field, _conn_editing, field_values) do
    field_values[to_string(field.key)] || ""
  end

  defp field_current_value(%{secret: true}, _conn_editing, _field_values), do: ""

  defp field_current_value(field, conn_editing, _field_values) do
    if field_store(field) == :credentials do
      (conn_editing.credentials || %{})[to_string(field.key)] || ""
    else
      (conn_editing.settings || %{})[to_string(field.key)] || ""
    end
  end

  defp conn_field_placeholder(%{placeholder: p}, _form_state) when is_binary(p) and p != "", do: p
  defp conn_field_placeholder(%{secret: true}, :edit), do: "Leave blank to keep existing"
  defp conn_field_placeholder(_field, _form_state), do: ""

  defp field_required?(%{required: true}), do: true
  defp field_required?(_), do: false

  defp field_hint(%{hint: hint}) when is_binary(hint) and hint != "", do: hint
  defp field_hint(_), do: nil

  defp connector_label(connector_key) do
    Gateway.available_connectors()
    |> Enum.find(fn {key, _} -> key == connector_key end)
    |> case do
      {_, label} -> label
      nil -> connector_key
    end
  end

  defp settings_value(nil, _key), do: ""

  defp settings_value(connection, key) do
    (connection.settings || %{})[key] || ""
  end

  defp placeholder_int(nil, default), do: default
  defp placeholder_int(value, _default), do: "#{value} (connector default)"

  defp format_test_error({:unknown_connector, key}), do: "Unknown connector: #{key}"
  defp format_test_error(reason), do: "Connection failed: #{inspect(reason)}"

  defp maybe_merge_credentials(:new, _, params), do: params

  defp maybe_merge_credentials(:edit, existing_conn, params) do
    existing_creds = existing_conn.credentials || %{}
    new_creds = params["credentials"] || %{}

    merged =
      Map.merge(existing_creds, Map.reject(new_creds, fn {_k, v} -> v == "" end))

    Map.put(params, "credentials", merged)
  end

  defp event_type_class("read"), do: "bg-primary-subtle text-primary"
  defp event_type_class("write"), do: "bg-primary-subtle text-primary"
  defp event_type_class("circuit_open"), do: "bg-danger/10 text-danger"
  defp event_type_class("circuit_close"), do: "bg-primary-subtle text-primary"
  defp event_type_class("rate_limited"), do: "bg-amber-100 text-amber-700"
  defp event_type_class(_), do: "bg-surface-raised text-text-muted"

  defp outcome_class("ok"), do: "bg-primary-subtle text-primary"
  defp outcome_class("error"), do: "bg-danger/10 text-danger"
  defp outcome_class(_), do: "bg-surface-raised text-text-muted"

  defp format_event_time(nil), do: "—"
  defp format_event_time(%DateTime{} = dt), do: Calendar.strftime(dt, "%H:%M:%S")

  defp load_all_instances do
    Applications.list_instances_unscoped()
  rescue
    _ -> []
  end

  defp operations_for_instance(""), do: []

  defp operations_for_instance(instance_id) do
    with {:ok, instance} <- Applications.fetch_instance_by_id(instance_id),
         {:ok, definition} <- Packages.fetch_application(instance.application_id) do
      definition.operations
    else
      _ -> []
    end
  end

  defp short_id(id) when is_binary(id), do: String.slice(id, 0, 8)
  defp short_id(_), do: "?"

  defp connector_supports_receive?(connector_key) do
    case Gateway.connector_definition(connector_key) do
      {:ok, definition} -> :receive in definition.entry_module.capabilities()
      _ -> false
    end
  end

  defp webhook_url(connection_id) do
    Contexla.Platform.Web.Endpoint.url() <> ~p"/webhooks/#{connection_id}"
  end
end

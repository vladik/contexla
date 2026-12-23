defmodule Contexla.Platform.Web.Connections.ConnectionsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Connections.{Gateway, OAuth}
  alias Contexla.Platform.Connections.WebhookSubscriptions
  alias Contexla.Platform.BundleRegistry

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Connections")
     |> assign(:breadcrumbs, [%{label: "Connections", href: nil}])
     |> assign(:conn_editing, nil)
     |> assign(:conn_form, nil)
     |> assign(:conn_connector_key, "http")
     |> assign(:conn_field_values, %{})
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
  def handle_params(params, _uri, socket) do
    socket =
      case socket.assigns.live_action do
        :index ->
          socket
          |> assign(:conn_editing, nil)
          |> assign(:conn_form, nil)
          |> assign(:conn_connector_key, "http")
          |> assign(:conn_field_values, %{})
          |> assign(:conn_manifest_defaults, %{})
          |> assign(:conn_events, [])
          |> assign(:conn_supports_receive, false)
          |> assign(:conn_webhook_url, nil)
          |> assign(:conn_subscriptions, [])

        :new ->
          socket
          |> assign(:conn_connector_key, "http")
          |> assign(:conn_field_values, %{})
          |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults("http"))
          |> assign(:conn_editing, %Connection{})
          |> assign(:conn_form, to_form(Connection.changeset(%Connection{}, %{})))
          |> assign(:conn_supports_receive, false)
          |> assign(:conn_webhook_url, nil)
          |> assign(:conn_events, [])
          |> assign(:conn_subscriptions, [])

        :edit ->
          connection = Connections.get_connection!(params["id"])

          if connected?(socket) do
            Phoenix.PubSub.subscribe(Contexla.PubSub, "oauth:#{connection.id}")
          end

          socket
          |> assign(:conn_connector_key, connection.connector_key)
          |> assign(:conn_field_values, initial_field_values(connection))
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
          |> assign(:conn_sub_operation_id, "")
      end

    {:noreply, socket}
  end

  @impl true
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
    params = maybe_merge_credentials(socket.assigns.live_action, socket.assigns.conn_editing, params)
    ctx = socket.assigns.current_user_context

    result =
      case socket.assigns.live_action do
        :new -> Connections.create_connection(ctx, params)
        :edit -> Connections.update_connection(ctx, socket.assigns.conn_editing, params)
      end

    case result do
      {:ok, _connection} ->
        {:noreply,
         socket
         |> load_connections()
         |> put_flash(:success, "Connection saved.")
         |> push_navigate(to: ~p"/connections")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> assign(:conn_form, to_form(changeset))
         |> put_flash(:error, "Could not save connection.")}
    end
  end

  def handle_event("test_conn", _, socket) do
    connection =
      case socket.assigns.live_action do
        :edit ->
          Connections.get_connection!(socket.assigns.conn_editing.id)

        :new ->
          %Connection{
            connector_key: socket.assigns.conn_connector_key,
            credentials: socket.assigns.conn_editing.credentials || %{},
            settings: socket.assigns.conn_editing.settings || %{}
          }
      end

    case Gateway.test_connection(connection) do
      :ok ->
        {:noreply, put_flash(socket, :success, "Connection test passed.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, format_test_error(reason))}
    end
  end

  def handle_event("delete_conn", %{"id" => id}, socket) do
    connection = Connections.get_connection!(id)
    {:ok, _} = Connections.delete_connection(socket.assigns.current_user_context, connection)

    socket = load_connections(socket)
    {:noreply, push_navigate(socket, to: ~p"/connections")}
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
      <.surface flash={assigns[:flash]}>
        <:header>
          <.header id="connections-page-header" icon="hero-link">
            Connections
            <:subtitle>Configured access to external systems, shared across all Application Instances</:subtitle>
            <:actions>
              <UIButton.button :if={@live_action == :index} navigate={~p"/connections/new"} variant="primary" size="sm">
                <.icon name="hero-plus" class="size-4" /> New connection
              </UIButton.button>
              <UIButton.button :if={@live_action != :index} navigate={~p"/connections"} variant="primary" size="sm">
                <.icon name="hero-arrow-left" class="size-4" /> All connections
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <%= case @live_action do %>
          <% :index -> %>
            <.index_view connections={@connections} conn_healths={@conn_healths} />
          <% :new -> %>
            <.new_view
              conn_form={@conn_form}
              conn_editing={@conn_editing}
              conn_connector_key={@conn_connector_key}
              conn_field_values={@conn_field_values}
              conn_manifest_defaults={@conn_manifest_defaults}
            />
          <% :edit -> %>
            <.edit_view
              conn_form={@conn_form}
              conn_editing={@conn_editing}
              conn_connector_key={@conn_connector_key}
              conn_field_values={@conn_field_values}
              conn_manifest_defaults={@conn_manifest_defaults}
              conn_supports_receive={@conn_supports_receive}
              conn_webhook_url={@conn_webhook_url}
              conn_subscriptions={@conn_subscriptions}
              conn_all_instances={@conn_all_instances}
              conn_sub_instance_id={@conn_sub_instance_id}
              conn_sub_operations={@conn_sub_operations}
              conn_sub_operation_id={@conn_sub_operation_id}
              conn_events={@conn_events}
              conn_healths={@conn_healths}
            />
        <% end %>
      </.surface>
    </Layouts.app>
    """
  end

  attr :connections, :list, required: true
  attr :conn_healths, :map, required: true

  defp index_view(assigns) do
    ~H"""
    <div>
      <.empty_state
        :if={@connections == []}
        icon="hero-link-slash"
        title="No connections yet"
        description="Add a connection to let operations reach external systems."
      />
      <div :if={@connections != []} class="overflow-hidden rounded-xl border border-border bg-surface">
        <div class="divide-y divide-border">
          <.conn_row
            :for={conn <- @connections}
            conn={conn}
            health={Map.get(@conn_healths, conn.id, {:healthy, nil})}
          />
        </div>
      </div>
    </div>
    """
  end

  attr :conn_form, :any, required: true
  attr :conn_editing, :any, required: true
  attr :conn_connector_key, :string, required: true
  attr :conn_field_values, :map, required: true
  attr :conn_manifest_defaults, :map, required: true

  defp new_view(assigns) do
    ~H"""
    <div id="conn-new-panel" phx-hook="OAuthPopup" class="space-y-5">
      <.form_section title="System type" description="Choose the type of external system to connect to.">
        <form phx-change="set_conn_connector">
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
      </.form_section>

      <.form for={@conn_form} phx-change="validate_conn" phx-submit="save_conn" class="space-y-5">
        <input type="hidden" name="connection[connector_key]" value={@conn_connector_key} />

        <.form_section title="Details">
          <div class="grid gap-4 sm:grid-cols-2">
            <.input field={@conn_form[:name]} label="Name" placeholder="ERP Production" />
            <.input field={@conn_form[:description]} label="Description" placeholder="Optional notes" />
          </div>
        </.form_section>

        <.form_section
          :if={grouped_visible_fields(@conn_connector_key, @conn_field_values) != []}
          title="Configuration"
          description="Configure the connector-specific settings and credentials."
        >
          <div :for={{section, fields} <- grouped_visible_fields(@conn_connector_key, @conn_field_values)}>
            <div :if={section != nil} class="flex items-center gap-3 pb-1 pt-2 first:pt-0">
              <p class="shrink-0 text-xs font-semibold uppercase tracking-wide text-text-muted">
                {section_label(section)}
              </p>
              <div class="flex-1 border-t border-border"></div>
            </div>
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
                <UIButton.button type="button" phx-click="oauth2_authorize" variant="soft" size="sm" disabled={true}>
                  Authorize access
                </UIButton.button>
                <p class="mt-1 text-xs text-text-muted">Save the connection first, then authorize.</p>
              </div>
              <input
                :if={field.type != :select and field.type != :oauth2}
                type={conn_input_type(field.type)}
                name={conn_field_name(field)}
                value={if field.secret, do: "", else: field_current_value(field, @conn_editing, @conn_field_values)}
                placeholder={conn_field_placeholder(field, :new)}
                autocomplete={if field.secret, do: "off", else: "on"}
                class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
              <p :if={field_hint(field)} class="mt-1 text-xs text-text-muted">{field_hint(field)}</p>
            </div>
          </div>
        </.form_section>

        <.form_section
          title="Advanced settings"
          description="Override connector defaults. Leave blank to use the connector manifest value."
        >
          <div class="grid gap-4 sm:grid-cols-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Failure threshold</label>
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
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Max concurrency</label>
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
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Rate limit / minute</label>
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
          <:actions>
            <UIButton.button navigate={~p"/connections"} variant="ghost" size="sm">Cancel</UIButton.button>
            <UIButton.button type="button" phx-click="test_conn" variant="ghost" size="sm">
              Test connection
            </UIButton.button>
            <UIButton.button type="submit" variant="primary" size="sm">Save</UIButton.button>
          </:actions>
        </.form_section>
      </.form>
    </div>
    """
  end

  attr :conn_form, :any, required: true
  attr :conn_editing, :any, required: true
  attr :conn_connector_key, :string, required: true
  attr :conn_field_values, :map, required: true
  attr :conn_manifest_defaults, :map, required: true
  attr :conn_supports_receive, :boolean, required: true
  attr :conn_webhook_url, :any, required: true
  attr :conn_subscriptions, :list, required: true
  attr :conn_all_instances, :list, required: true
  attr :conn_sub_instance_id, :string, required: true
  attr :conn_sub_operations, :list, required: true
  attr :conn_sub_operation_id, :string, required: true
  attr :conn_events, :list, required: true
  attr :conn_healths, :map, required: true

  defp edit_view(assigns) do
    ~H"""
    <div id="conn-edit-panel" phx-hook="OAuthPopup" class="space-y-5">
      <div class="flex items-center gap-3">
        <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-surface-raised text-text-muted">
          <.icon name="hero-link" class="size-5" />
        </span>
        <div>
          <div class="flex flex-wrap items-center gap-1.5">
            <span class="font-semibold text-text">{@conn_editing.name}</span>
            <.badge variant="default">{connector_label(@conn_editing.connector_key)}</.badge>
            <.health_dot health={Map.get(@conn_healths, @conn_editing.id, {:healthy, nil})} />
          </div>
          <p :if={@conn_editing.settings["endpoint"]} class="mt-0.5 text-xs text-text-muted">
            {@conn_editing.settings["endpoint"]}
          </p>
        </div>
      </div>

      <.form_section title="System type" description="Choose the type of external system to connect to.">
        <form phx-change="set_conn_connector">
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
      </.form_section>

      <.form for={@conn_form} phx-change="validate_conn" phx-submit="save_conn" class="space-y-5">
        <input type="hidden" name="connection[connector_key]" value={@conn_connector_key} />

        <.form_section title="Details">
          <div class="grid gap-4 sm:grid-cols-2">
            <.input field={@conn_form[:name]} label="Name" placeholder="ERP Production" />
            <.input field={@conn_form[:description]} label="Description" placeholder="Optional notes" />
          </div>
        </.form_section>

        <.form_section
          :if={grouped_visible_fields(@conn_connector_key, @conn_field_values) != []}
          title="Configuration"
          description="Configure the connector-specific settings and credentials."
        >
          <div :for={{section, fields} <- grouped_visible_fields(@conn_connector_key, @conn_field_values)}>
            <div :if={section != nil} class="flex items-center gap-3 pb-1 pt-2 first:pt-0">
              <p class="shrink-0 text-xs font-semibold uppercase tracking-wide text-text-muted">
                {section_label(section)}
              </p>
              <div class="flex-1 border-t border-border"></div>
            </div>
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
                  <UIButton.button type="button" phx-click="oauth2_authorize" variant="soft" size="sm">
                    Authorize access
                  </UIButton.button>
                </div>
              </div>
              <input
                :if={field.type != :select and field.type != :oauth2}
                type={conn_input_type(field.type)}
                name={conn_field_name(field)}
                value={if field.secret, do: "", else: field_current_value(field, @conn_editing, @conn_field_values)}
                placeholder={conn_field_placeholder(field, :edit)}
                autocomplete={if field.secret, do: "off", else: "on"}
                class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
              <p :if={field_hint(field)} class="mt-1 text-xs text-text-muted">{field_hint(field)}</p>
            </div>
          </div>
        </.form_section>

        <.form_section
          title="Advanced settings"
          description="Override connector defaults. Leave blank to use the connector manifest value."
        >
          <div class="grid gap-4 sm:grid-cols-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Failure threshold</label>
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
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Max concurrency</label>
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
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Rate limit / minute</label>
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
          <:actions>
            <UIButton.button navigate={~p"/connections"} variant="ghost" size="sm">Cancel</UIButton.button>
            <UIButton.button type="button" phx-click="test_conn" variant="ghost" size="sm">
              Test connection
            </UIButton.button>
            <UIButton.button type="submit" variant="primary" size="sm">Save</UIButton.button>
          </:actions>
        </.form_section>
      </.form>

      <.form_section
        :if={@conn_supports_receive}
        title="Webhook URL"
        description="Paste this URL into the external service to send events to this connection."
      >
        <input
          type="text"
          readonly
          value={@conn_webhook_url}
          class="block w-full rounded-lg border border-border bg-surface-raised px-3 py-2 font-mono text-xs text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
          onclick="this.select()"
        />
      </.form_section>

      <.form_section
        :if={@conn_supports_receive}
        title="Webhook triggers"
        description="Operations to run when this connection receives a webhook. Each incoming webhook dispatches all enabled triggers."
      >
        <div :if={@conn_subscriptions != []} class="divide-y divide-border rounded-xl border border-border">
          <div
            :for={sub <- @conn_subscriptions}
            class="flex items-center justify-between gap-3 px-3 py-2 text-xs"
          >
            <div class="min-w-0">
              <span class={[
                "inline-block rounded-full px-2 py-0.5 font-medium text-[11px]",
                if(sub.enabled, do: "bg-primary-subtle text-primary", else: "bg-surface-raised text-text-muted")
              ]}>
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
        <div class="space-y-2 rounded-lg border border-border px-3 py-3">
          <p class="text-xs font-medium text-text-muted">Add trigger</p>
          <div class="flex flex-wrap items-end gap-2">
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
      </.form_section>

      <.form_section title="Recent activity" description="Last 20 events for this connection.">
        <p :if={@conn_events == []} class="text-sm text-text-muted">No activity recorded yet.</p>
        <div :if={@conn_events != []} class="divide-y divide-border rounded-xl border border-border">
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
      </.form_section>

      <div class="flex items-center justify-between gap-4 rounded-xl border border-border bg-surface px-5 py-4">
        <div>
          <p class="text-sm font-semibold text-text">Delete connection</p>
          <p class="mt-0.5 text-xs text-text-muted">
            Permanently remove this connection. Operations using it will stop working.
          </p>
        </div>
        <UIButton.button
          phx-click="delete_conn"
          phx-value-id={@conn_editing.id}
          variant="danger"
          size="sm"
          data-confirm={"Delete \"#{@conn_editing.name}\"? Operations using this connection will stop working."}
        >
          Delete
        </UIButton.button>
      </div>
    </div>
    """
  end

  attr :conn, :map, required: true
  attr :health, :any, required: true

  defp conn_row(assigns) do
    ~H"""
    <.link
      navigate={~p"/connections/#{@conn.id}/edit"}
      class="flex items-center gap-3 px-4 py-3 transition-colors hover:bg-surface-muted"
    >
      <span class="grid size-8 shrink-0 place-items-center rounded-lg bg-surface-raised text-text-muted">
        <.icon name="hero-link" class="size-4" />
      </span>
      <div class="min-w-0 flex-1">
        <div class="flex items-center gap-2">
          <p class="truncate text-sm font-medium text-text">{@conn.name}</p>
          <.health_dot health={@health} />
        </div>
        <p class="mt-0.5 truncate text-xs text-text-muted">
          {connector_label(@conn.connector_key)}{if e = @conn.settings["endpoint"], do: " · #{e}", else: ""}
        </p>
      </div>
      <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
    </.link>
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

  defp conn_field_placeholder(%{placeholder: p}, _action) when is_binary(p) and p != "", do: p
  defp conn_field_placeholder(%{secret: true}, :edit), do: "Leave blank to keep existing"
  defp conn_field_placeholder(_field, _action), do: ""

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
         {:ok, definition} <- BundleRegistry.fetch_application(instance.application_id) do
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

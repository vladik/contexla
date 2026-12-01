defmodule Contexla.Platform.Web.ConnectionLive.Index do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Connection
  alias Contexla.Platform.Connections.Gateway

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Connections")
     |> assign(:conn_form_state, nil)
     |> assign(:conn_editing, nil)
     |> assign(:conn_form, nil)
     |> assign(:conn_connector_key, "generic_http_json")
     |> assign(:conn_auth_type, "none")
     |> assign(:conn_test_result, nil)
     |> assign(:conn_manifest_defaults, %{})
     |> load_connections()}
  end

  @impl true
  def handle_event("new_conn", _, socket) do
    {:noreply,
     socket
     |> assign(:conn_form_state, :new)
     |> assign(:conn_connector_key, "generic_http_json")
     |> assign(:conn_auth_type, "none")
     |> assign(:conn_test_result, nil)
     |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults("generic_http_json"))
     |> assign(:conn_editing, %Connection{})
     |> assign(:conn_form, to_form(Connection.changeset(%Connection{}, %{})))}
  end

  def handle_event("edit_conn", %{"id" => id}, socket) do
    connection = Connections.get_connection!(id)
    auth_type = (connection.credentials || %{})["auth_type"] || "none"

    {:noreply,
     socket
     |> assign(:conn_form_state, :edit)
     |> assign(:conn_connector_key, connection.connector_key)
     |> assign(:conn_auth_type, auth_type)
     |> assign(:conn_test_result, nil)
     |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults(connection.connector_key))
     |> assign(:conn_editing, connection)
     |> assign(:conn_form, to_form(Connection.changeset(connection, %{})))}
  end

  def handle_event("cancel_conn", _, socket) do
    {:noreply, close_form(socket)}
  end

  def handle_event("set_conn_connector", %{"connector_key" => key}, socket) do
    {:noreply,
     socket
     |> assign(:conn_connector_key, key)
     |> assign(:conn_auth_type, "none")
     |> assign(:conn_manifest_defaults, Gateway.connector_manifest_defaults(key))}
  end

  def handle_event("validate_conn", %{"connection" => params}, socket) do
    auth_type = get_in(params, ["credentials", "auth_type"]) || "none"

    changeset =
      socket.assigns.conn_editing
      |> Connection.changeset(params)
      |> Map.put(:action, :validate)

    {:noreply,
     socket
     |> assign(:conn_form, to_form(changeset))
     |> assign(:conn_editing, Ecto.Changeset.apply_changes(changeset))
     |> assign(:conn_auth_type, auth_type)}
  end

  def handle_event("save_conn", %{"connection" => params}, socket) do
    params = maybe_merge_credentials(socket.assigns.conn_form_state, socket.assigns.conn_editing, params)

    result =
      case socket.assigns.conn_form_state do
        :new -> Connections.create_connection(params)
        :edit -> Connections.update_connection(socket.assigns.conn_editing, params)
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
            endpoint: socket.assigns.conn_editing.endpoint || "",
            credentials: socket.assigns.conn_editing.credentials || %{},
            settings: %{}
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
    {:ok, _} = Connections.delete_connection(connection)
    {:noreply, load_connections(socket)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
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
          class="mb-5 rounded-2xl border border-border bg-surface p-5"
        >
          <h2 class="mb-4 text-sm font-semibold text-text">
            {if @conn_form_state == :new, do: "New connection", else: "Edit: #{@conn_editing.name}"}
          </h2>

          <%!-- Connector selector (outside main form — resets credential fields) --%>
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

            <.input
              field={@conn_form[:endpoint]}
              label="Endpoint"
              placeholder="https://api.example.com"
            />

            <%!-- Auth type selector --%>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Authentication</label>
              <select
                name="connection[credentials][auth_type]"
                class="block w-full max-w-sm rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text outline-none focus:border-primary"
              >
                <option
                  :for={{label, value} <- auth_type_options(@conn_connector_key)}
                  value={value}
                  selected={@conn_auth_type == value}
                >
                  {label}
                </option>
              </select>
            </div>

            <%!-- Bearer token --%>
            <div :if={@conn_auth_type == "bearer"}>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Token</label>
              <input
                type="password"
                name="connection[credentials][token]"
                value=""
                placeholder={if @conn_form_state == :edit, do: "Leave blank to keep existing", else: "Bearer token value"}
                autocomplete="off"
                class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>

            <%!-- Basic auth --%>
            <div :if={@conn_auth_type == "basic"} class="grid gap-4 sm:grid-cols-2">
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Username</label>
                <input
                  type="text"
                  name="connection[credentials][username]"
                  value={existing_credential(@conn_editing, @conn_form_state, "username")}
                  placeholder="Username"
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
              </div>
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Password</label>
                <input
                  type="password"
                  name="connection[credentials][password]"
                  value=""
                  placeholder={if @conn_form_state == :edit, do: "Leave blank to keep existing", else: "Password"}
                  autocomplete="off"
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
              </div>
            </div>

            <%!-- API key — header --%>
            <div :if={@conn_auth_type == "api_key_header"} class="grid gap-4 sm:grid-cols-2">
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Header name</label>
                <input
                  type="text"
                  name="connection[credentials][header_name]"
                  value={existing_credential(@conn_editing, @conn_form_state, "header_name")}
                  placeholder="X-API-Key"
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
              </div>
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Header value</label>
                <input
                  type="password"
                  name="connection[credentials][header_value]"
                  value=""
                  placeholder={if @conn_form_state == :edit, do: "Leave blank to keep existing", else: "Key value"}
                  autocomplete="off"
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
              </div>
            </div>

            <%!-- API key — query param --%>
            <div :if={@conn_auth_type == "api_key_query"} class="grid gap-4 sm:grid-cols-2">
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Parameter name</label>
                <input
                  type="text"
                  name="connection[credentials][param_name]"
                  value={existing_credential(@conn_editing, @conn_form_state, "param_name")}
                  placeholder="api_key"
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
              </div>
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Parameter value</label>
                <input
                  type="password"
                  name="connection[credentials][param_value]"
                  value=""
                  placeholder={if @conn_form_state == :edit, do: "Leave blank to keep existing", else: "Key value"}
                  autocomplete="off"
                  class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
                />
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
                      Max concurrent reads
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
                    {connector_label(conn.connector_key)} · {conn.endpoint}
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
    |> assign(:conn_connector_key, "generic_http_json")
    |> assign(:conn_auth_type, "none")
    |> assign(:conn_test_result, nil)
    |> assign(:conn_manifest_defaults, %{})
  end

  defp auth_type_options(connector_key) do
    Gateway.connection_fields(connector_key)
    |> Enum.find(&(&1.key == :auth_type))
    |> case do
      nil -> [{"None", "none"}]
      field -> field.options
    end
  end

  defp connector_label(connector_key) do
    Gateway.available_connectors()
    |> Enum.find(fn {key, _} -> key == connector_key end)
    |> case do
      {_, label} -> label
      nil -> connector_key
    end
  end

  defp existing_credential(nil, _, _), do: ""
  defp existing_credential(_, :new, _), do: ""

  defp existing_credential(connection, :edit, key) do
    (connection.credentials || %{})[key] || ""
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
end

defmodule Contexla.Applications.UptimeMonitor.Web.SettingsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.UptimeMonitor.Targets

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    connections = Runtime.list_connections()

    {:ok,
     socket
     |> assign(:instance, instance)
     |> assign(:breadcrumbs, [
       %{label: "Applications", href: "/applications"},
       %{label: instance.name, href: "/applications/#{instance.id}"},
       %{label: "Targets", href: nil}
     ])
     |> assign(:connections, connections)
     |> assign(:form_name, "")
     |> assign(:form_connection_id, first_connection_id(connections))
     |> assign(:form_path, "/")
     |> load_targets()}
  end

  @impl true
  def handle_event(
        "add_target",
        %{"name" => name, "connection_id" => cid, "path" => path},
        socket
      ) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "uptime.add_target",
           %{"name" => name, "connection_id" => cid, "path" => path},
           approved: true
         ) do
      {:ok, _result, _inv} ->
        {:noreply,
         socket
         |> assign(:form_name, "")
         |> assign(:form_path, "/")
         |> load_targets()
         |> put_flash(:info, "Target added.")}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Could not add target: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(reason)}")}
    end
  end

  def handle_event("remove_target", %{"id" => target_id}, socket) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "uptime.remove_target",
           %{"target_id" => target_id},
           approved: true
         ) do
      {:ok, _, _inv} ->
        {:noreply, socket |> load_targets() |> put_flash(:info, "Target removed.")}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Remove failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(reason)}")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="uptime-settings-header"
      icon="hero-cog-6-tooth"
      title={@instance.name}
      subtitle="Target configuration"
      flash={assigns[:flash]}
    >
      <div class="space-y-6">
        <div>
          <h3 class="mb-3 text-sm font-semibold text-text">Monitored targets</h3>

          <div :if={@targets == []} class="text-sm text-text-muted">
            No targets yet.
          </div>

          <div :if={@targets != []} class="mb-4 divide-y divide-border rounded-lg border border-border">
            <div
              :for={target <- @targets}
              class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm"
            >
              <div class="min-w-0">
                <span class="font-medium text-text">{target.name}</span>
                <span class="ml-2 font-mono text-xs text-text-muted">{target.path}</span>
              </div>
              <.button
                phx-click="remove_target"
                phx-value-id={target.id}
                variant="ghost"
                size="sm"
              >
                Remove
              </.button>
            </div>
          </div>
        </div>

        <div>
          <h3 class="mb-3 text-sm font-semibold text-text">Add target</h3>

          <div :if={@connections == []} class="text-sm text-text-muted">
            No HTTP connections configured. Add one in Connections first.
          </div>

          <form :if={@connections != []} phx-submit="add_target" class="flex flex-wrap items-end gap-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Name</label>
              <input
                type="text"
                name="name"
                value={@form_name}
                placeholder="Production API"
                required
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Connection</label>
              <select
                name="connection_id"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option :for={conn <- @connections} value={conn.id}>
                  {conn.name}
                </option>
              </select>
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Path</label>
              <input
                type="text"
                name="path"
                value={@form_path}
                placeholder="/health"
                required
                class="block w-36 rounded-lg border border-border bg-surface px-3 py-2 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <.button type="submit" variant="soft" size="sm">Add target</.button>
          </form>
        </div>
      </div>
    </.application_frame>
    """
  end

  defp load_targets(socket) do
    assign(socket, :targets, Targets.list(socket.assigns.instance.id))
  end

  defp first_connection_id([%{id: id} | _]), do: id
  defp first_connection_id([]), do: nil
end

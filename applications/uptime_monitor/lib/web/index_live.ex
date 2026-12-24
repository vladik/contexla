defmodule Contexla.Applications.UptimeMonitor.Web.IndexLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.UptimeMonitor.Targets

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)

    {:ok,
     socket
     |> assign(:instance, instance)
     |> assign(:breadcrumbs, [
       %{label: "Applications", href: "/applications"},
       %{label: instance.name, href: nil}
     ])
     |> load_state()}
  end

  @impl true
  def handle_event("run_check", _params, socket) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "uptime.run_check",
           %{},
           approved: true
         ) do
      {:ok, %{"checked" => n}, _inv} ->
        {:noreply,
         socket
         |> put_flash(:info, "Checked #{n} target(s).")
         |> load_state()}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Check failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not start: #{inspect(reason)}")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="uptime-index-header"
      icon="hero-signal"
      title={@instance.name}
      subtitle="Status dashboard"
      flash={assigns[:flash]}
    >
      <:actions>
        <.button phx-click="run_check" variant="soft" size="sm">Run checks now</.button>
      </:actions>

      <div :if={@targets == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
        No targets configured. Add targets in
        <strong>Target configuration</strong>.
      </div>

      <div :if={@targets != []} class="divide-y divide-border rounded-lg border border-border">
        <div
          :for={target <- @targets}
          class="flex items-center gap-4 px-4 py-3"
        >
          <span class={[
            "h-2.5 w-2.5 flex-shrink-0 rounded-full",
            case Map.get(@latest, target.id) do
              %{status: :up} -> "bg-green-500"
              %{status: :down} -> "bg-red-500"
              _ -> "bg-gray-300"
            end
          ]} />
          <div class="min-w-0 flex-1">
            <div class="font-medium text-text">{target.name}</div>
            <div class="text-xs text-text-muted">{target.path}</div>
          </div>
          <div class="shrink-0 text-right text-sm">
            {case Map.get(@latest, target.id) do
              nil ->
                "Never checked"
              %{status: :up, response_time_ms: ms, checked_at: at} ->
                "#{ms} ms · #{format_dt(at)}"
              %{status: :down, error: err, checked_at: at} ->
                "#{err || "down"} · #{format_dt(at)}"
            end}
          </div>
        </div>
      </div>
    </.application_frame>
    """
  end

  defp load_state(socket) do
    instance = socket.assigns.instance
    targets = Targets.list(instance.id)
    latest = Targets.latest_results(instance.id)
    socket |> assign(:targets, targets) |> assign(:latest, latest)
  end

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")
end

defmodule Contexla.Applications.WebsiteHealth.Web.IndexLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.WebsiteHealth.{HealthSlots, Monitors, Runs}

  @creation_intervals [
    {"Manual only (no schedule)", "off"},
    {"Every hour", "1h"},
    {"Every 6 hours", "6h"},
    {"Every 12 hours", "12h"},
    {"Daily", "24h"}
  ]

  @creation_interval_to_cron %{
    "1h" => "0 * * * *",
    "6h" => "0 */6 * * *",
    "12h" => "0 */12 * * *",
    "24h" => "0 0 * * *"
  }

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:page_title, instance.name)
      |> assign(:breadcrumbs, [
        %{label: "Applications", href: "/applications"},
        %{label: instance.name, href: nil}
      ])
      |> assign(:show_new_monitor_form, false)
      |> assign(:connections, [])
      |> assign(:health_counts, %{})
      |> assign(:creation_intervals, @creation_intervals)
      |> load_state()

    if Phoenix.LiveView.connected?(socket) do
      Runtime.subscribe("website_health:#{instance.id}")
      connections = Runtime.list_connections()
      socket = assign(socket, :connections, connections)
      {:ok, socket}
    else
      {:ok, socket}
    end
  end

  @impl true
  def handle_event("clear-flash", %{"key" => key}, socket) do
    {:noreply, clear_flash(socket, key)}
  end

  def handle_event("run_all", _params, socket) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.run_all_monitors",
           %{},
           approved: true
         ) do
      {:ok, _, _} ->
        {:noreply, put_flash(socket, :info, "All monitors queued.")}

      {:error, reason, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not start: #{inspect(reason)}")}
    end
  end

  def handle_event("show_new_monitor_form", _params, socket) do
    {:noreply, assign(socket, :show_new_monitor_form, true)}
  end

  def handle_event("hide_new_monitor_form", _params, socket) do
    {:noreply, assign(socket, :show_new_monitor_form, false)}
  end

  def handle_event("create_monitor", %{"name" => name, "base_url" => base_url} = params, socket) do
    instance = socket.assigns.instance
    connection_id = Map.get(params, "connection_id", "")
    mode = Map.get(params, "mode", "http")
    interval = Map.get(params, "interval", "off")
    trimmed_url = String.trim(base_url)

    cond do
      String.trim(name) == "" ->
        {:noreply, put_flash(socket, :error, "Name is required.")}

      trimmed_url != "" and
          not (String.starts_with?(trimmed_url, "https://") or
                   String.starts_with?(trimmed_url, "http://")) ->
        {:noreply, put_flash(socket, :error, "Base URL must start with http:// or https://")}

      true ->
        execution_config = if mode == "browser", do: %{"mode" => "browser"}, else: %{}

        monitor_attrs =
          %{"name" => name, "base_url" => trimmed_url, "execution_config" => execution_config}
          |> then(fn a ->
            if connection_id == "", do: a, else: Map.put(a, "connection_id", connection_id)
          end)

        case Runtime.invoke_operation(
               instance.actor_id,
               instance.id,
               "website_health.create_monitor",
               monitor_attrs,
               approved: true
             ) do
          {:ok, %{"monitor_id" => monitor_id}, _} ->
            cron = Map.get(@creation_interval_to_cron, interval)

            if cron do
              Runtime.invoke_operation(
                instance.actor_id,
                instance.id,
                "website_health.update_schedule",
                %{"monitor_id" => monitor_id, "cron_expression" => cron},
                approved: true
              )
            end

            socket =
              socket
              |> assign(:show_new_monitor_form, false)
              |> load_state()
              |> put_flash(:info, "Monitor created.")

            {:noreply,
             push_navigate(socket,
               to: "/applications/#{instance.id}/monitor?monitor_id=#{monitor_id}"
             )}

          {:error, reason, _} ->
            {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Could not create: #{inspect(reason)}")}
        end
    end
  end

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    {:noreply, load_state(socket)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="website-health-index"
      icon="hero-globe-alt"
      title={@instance.name}
      subtitle="Monitors"
      flash={assigns[:flash]}
    >
      <:actions>
        <.button phx-click="run_all" variant="soft" size="sm" disabled={@monitors == []}>
          Run all
        </.button>
        <.button phx-click="show_new_monitor_form" size="sm">
          New monitor
        </.button>
      </:actions>
      <:navigation>
        <.tabs id="website-health-navigation">
          <:tab label="Monitors" icon="hero-globe-alt" navigate={"/applications/#{@instance.id}"} selected />
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} />
        </.tabs>
      </:navigation>

      <div class="space-y-4">
        <div :if={@show_new_monitor_form} class="rounded-lg border border-border bg-surface p-4">
          <h3 class="mb-3 text-sm font-semibold text-text">New Monitor</h3>
          <form phx-submit="create_monitor" class="flex flex-col gap-3">
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Name</label>
              <input
                type="text"
                name="name"
                placeholder="e.g. Homepage checks"
                class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                required
              />
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Base URL</label>
              <input
                type="url"
                name="base_url"
                placeholder="https://example.com"
                class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
              />
            </div>
            <div :if={@connections != []}>
              <label class="mb-1 block text-xs font-medium text-text-muted">HTTP Connection (optional — for auth headers)</label>
              <select name="connection_id" class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                <option value="">None</option>
                <option :for={conn <- @connections} value={conn.id}>{conn.name}</option>
              </select>
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Check mode</label>
              <div class="flex gap-5">
                <label class="flex cursor-pointer items-center gap-1.5 text-sm text-text">
                  <input type="radio" name="mode" value="http" checked class="accent-primary" />
                  HTTP checks
                </label>
                <label class="flex cursor-pointer items-center gap-1.5 text-sm text-text">
                  <input type="radio" name="mode" value="browser" class="accent-primary" />
                  Browser checks
                </label>
              </div>
            </div>
            <div>
              <label class="mb-1 block text-xs font-medium text-text-muted">Check interval</label>
              <select name="interval" class="w-full rounded border border-border bg-surface-raised px-3 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                <option :for={{label, val} <- @creation_intervals} value={val}>{label}</option>
              </select>
            </div>
            <div class="flex gap-2 justify-end">
              <.button type="button" phx-click="hide_new_monitor_form" variant="ghost" size="sm">
                Cancel
              </.button>
              <.button type="submit" size="sm">
                Create
              </.button>
            </div>
          </form>
        </div>

        <div :if={@monitors == [] and not @show_new_monitor_form} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          No monitors yet. Create one to start monitoring web pages.
        </div>

        <div :if={@monitors != []}>
          <div class="mb-1 grid grid-cols-[1.5rem_1fr_8rem_7rem_5rem] gap-3 px-3 py-1.5 text-xs font-medium uppercase tracking-wide text-text-muted">
            <span />
            <span>Monitor</span>
            <span>Pages</span>
            <span>Last run</span>
            <span />
          </div>

          <div class="divide-y divide-border rounded-lg border border-border">
            <.link
              :for={monitor <- @monitors}
              navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{monitor.id}"}
              class="grid grid-cols-[1.5rem_1fr_8rem_7rem_5rem] items-center gap-3 px-3 py-3 hover:bg-surface-raised"
            >
              <span class={["h-2.5 w-2.5 rounded-full", monitor_dot(monitor)]} />
              <div class="min-w-0">
                <div class="flex items-center gap-1.5 font-medium text-text">
                  {monitor.name}
                  <span
                    :if={monitor.operational_state == :paused}
                    class="inline-flex items-center rounded-full bg-amber-100 px-1.5 py-0.5 text-xs font-medium text-amber-700 dark:bg-amber-900/30 dark:text-amber-400"
                  >
                    Paused
                  </span>
                </div>
                <div :if={monitor_summary_text(@health_counts, monitor.id)} class="text-xs text-text-muted">
                  {monitor_summary_text(@health_counts, monitor.id)}
                </div>
              </div>
              <div class="text-sm text-text-muted">
                {Map.get(@page_counts, monitor.id, 0)} pages
              </div>
              <div class="text-xs text-text-muted">
                {case Map.get(@latest_runs, monitor.id) do
                  nil -> "Never"
                  run -> format_dt(run.started_at)
                end}
              </div>
              <div class="text-right text-xs text-primary">
                View →
              </div>
            </.link>
          </div>
        </div>
      </div>
    </.application_frame>
    """
  end

  defp load_state(socket) do
    instance = socket.assigns.instance

    monitors =
      instance.id
      |> Monitors.list()
      |> Enum.map(fn m ->
        Map.put(m, :health_state, HealthSlots.compute_monitor_health_state(m.id))
      end)

    page_counts = Monitors.page_counts(instance.id)
    health_counts = Monitors.page_health_counts(instance.id)

    latest_runs =
      monitors
      |> Enum.map(fn m -> {m.id, Runs.latest_for_monitor(m.id)} end)
      |> Enum.reject(fn {_, run} -> is_nil(run) end)
      |> Map.new()

    socket
    |> assign(:monitors, monitors)
    |> assign(:health_counts, health_counts)
    |> assign(:page_counts, page_counts)
    |> assign(:latest_runs, latest_runs)
  end

  defp monitor_dot(monitor) do
    case monitor.health_state do
      :failed -> "bg-red-500"
      :degraded -> "bg-amber-400"
      :healthy -> "bg-emerald-500"
      _ -> "bg-gray-300"
    end
  end

  defp monitor_summary_text(health_counts, monitor_id) do
    counts = Map.get(health_counts, monitor_id, %{})
    h = Map.get(counts, :healthy, 0)
    d = Map.get(counts, :degraded, 0)
    f = Map.get(counts, :failed, 0)
    u = Map.get(counts, :unknown, 0)

    parts =
      []
      |> then(fn p -> if h > 0, do: ["#{h} healthy" | p], else: p end)
      |> then(fn p -> if d > 0, do: ["#{d} degraded" | p], else: p end)
      |> then(fn p -> if f > 0, do: ["#{f} failing" | p], else: p end)
      |> then(fn p -> if u > 0, do: ["#{u} unknown" | p], else: p end)

    if parts == [], do: nil, else: Enum.join(Enum.reverse(parts), " · ")
  end

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")
end

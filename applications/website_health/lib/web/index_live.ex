defmodule Contexla.Applications.WebsiteHealth.Web.IndexLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}

  @poll_interval 2_000

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:breadcrumbs, [
        %{label: "Applications", href: "/applications"},
        %{label: instance.name, href: nil}
      ])
      |> load_state()

    if Phoenix.LiveView.connected?(socket) do
      Runtime.subscribe("website_health:#{instance.id}")

      if run_active?(socket.assigns.latest_run) do
        Process.send_after(self(), :poll, @poll_interval)
      end
    end

    {:ok, socket}
  end

  @impl true
  def handle_event("run_checks", _params, socket) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.run_checks",
           %{},
           approved: true
         ) do
      {:ok, _, _inv} ->
        socket = socket |> load_state() |> put_flash(:info, "Run queued.")

        if run_active?(socket.assigns.latest_run) do
          Process.send_after(self(), :poll, @poll_interval)
        end

        {:noreply, socket}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not start: #{inspect(reason)}")}
    end
  end

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    {:noreply, load_state(socket)}
  end

  def handle_info(:poll, socket) do
    socket = load_state(socket)

    if run_active?(socket.assigns.latest_run) do
      Process.send_after(self(), :poll, @poll_interval)
    end

    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="website-health-index-header"
      icon="hero-globe-alt"
      title={@instance.name}
      subtitle="Health dashboard"
      flash={assigns[:flash]}
    >
      <:actions>
        <.button phx-click="run_checks" variant="soft" size="sm" disabled={run_active?(@latest_run)}>
          Run checks now
        </.button>
      </:actions>
      <:navigation>
        <.tabs id="website-health-navigation">
          <:tab label="Health dashboard" icon="hero-globe-alt" navigate={"/applications/#{@instance.id}"} selected />
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} />
          <:tab label="Configuration" icon="hero-cog-6-tooth" navigate={"/applications/#{@instance.id}/configuration"} />
        </.tabs>
      </:navigation>

      <div class="space-y-6">
        <div :if={run_active?(@latest_run)} class="rounded-lg border border-border bg-surface p-4">
          <div class="mb-2 flex items-center justify-between text-sm">
            <span class="font-medium text-text">Run in progress</span>
            <span class="text-text-muted">
              {@latest_run.jobs_completed || 0} / {@latest_run.jobs_total || 0}
            </span>
          </div>
          <div class="h-2 w-full overflow-hidden rounded-full bg-surface-raised">
            <div
              class="h-2 rounded-full bg-primary transition-all"
              style={"width: #{progress_pct(@latest_run)}%"}
            />
          </div>
        </div>

        <div :if={@pages == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          No pages configured. Add pages in
          <.link navigate={"/applications/#{@instance.id}/configuration"} class="font-medium text-primary hover:underline">
            Configuration
          </.link>.
        </div>

        <div :if={@pages != []}>
          <div class="mb-1 grid grid-cols-[1.5rem_1fr_6rem_7rem] gap-3 px-3 py-1.5 text-xs font-medium uppercase tracking-wide text-text-muted">
            <span />
            <span>Page</span>
            <span class="text-right">Response</span>
            <span class="text-right">Last checked</span>
          </div>

          <div class="divide-y divide-border rounded-lg border border-border">
            <div :for={page <- @pages} class="grid grid-cols-[1.5rem_1fr_6rem_7rem] items-center gap-3 px-3 py-3">
              <span class={[
                "h-2.5 w-2.5 rounded-full",
                case Map.get(@latest, page.id) do
                  %{status: :healthy} -> "bg-green-500"
                  %{status: :failing} -> "bg-red-500"
                  _ -> "bg-gray-300"
                end
              ]} />
              <div class="min-w-0">
                <div class="font-medium text-text">{page.name}</div>
                <div class="font-mono text-xs text-text-muted">{page.path}</div>
              </div>
              <div class="text-right text-sm text-text-muted">
                {case Map.get(@latest, page.id) do
                  %{response_time_ms: ms} when is_integer(ms) -> "#{ms} ms"
                  _ -> "—"
                end}
              </div>
              <div class="text-right text-xs text-text-muted">
                {case Map.get(@latest, page.id) do
                  %{checked_at: at} -> format_dt(at)
                  _ -> "Never"
                end}
              </div>
            </div>
          </div>
        </div>

        <div :if={@recent != []}>
          <h3 class="mb-3 text-sm font-semibold text-text">Recent checks</h3>
          <div class="divide-y divide-border rounded-lg border border-border">
            <div
              :for={result <- @recent}
              class="flex items-center justify-between gap-3 px-3 py-2 text-sm"
            >
              <div class="flex items-center gap-2.5 min-w-0">
                <span class={[
                  "h-2 w-2 shrink-0 rounded-full",
                  if(result.status == :healthy, do: "bg-green-500", else: "bg-red-500")
                ]} />
                <span class="truncate font-medium text-text">
                  {page_name(@page_index, result.page_id)}
                </span>
                <span :if={result.profile_name} class="shrink-0 rounded bg-surface-raised px-1.5 py-0.5 font-mono text-xs text-text-muted">
                  {result.profile_name}
                </span>
                <span :if={result.error} class="truncate text-xs text-red-500">{result.error}</span>
              </div>
              <div class="shrink-0 flex items-center gap-3 text-xs text-text-muted">
                <span :if={result.accessibility_violations_count && result.accessibility_violations_count > 0} class="text-amber-500">
                  a11y: {result.accessibility_violations_count}
                </span>
                <span :if={result.broken_links_count && result.broken_links_count > 0} class="text-red-500">
                  links: {result.broken_links_count}
                </span>
                <span :if={result.console_errors_present} class="text-red-500">console errors</span>
                <span :if={result.response_time_ms}>{result.response_time_ms} ms</span>
                <span :if={result.screenshot_s3_key} class="rounded bg-surface-raised px-1.5 py-0.5 text-xs text-text-muted" title={result.screenshot_s3_key}>screenshot</span>
                <span>{format_dt(result.checked_at)}</span>
              </div>
            </div>
          </div>
        </div>

        <div :if={@recent_runs != []}>
          <h3 class="mb-3 text-sm font-semibold text-text">Recent runs</h3>
          <div class="divide-y divide-border rounded-lg border border-border">
            <.link
              :for={run <- @recent_runs}
              navigate={"/applications/#{@instance.id}/runs?run_id=#{run.id}"}
              class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm hover:bg-surface-raised"
            >
              <div class="flex items-center gap-2.5">
                <span class={["h-2 w-2 rounded-full", run_dot(run.status)]} />
                <span class="text-text">{run_label(run.status)}</span>
                <span :if={run.summary} class="text-xs text-text-muted">
                  {get_in(run.summary, ["pages_checked"]) || 0} pages,
                  {get_in(run.summary, ["violations"]) |> length_or_zero()} violation(s)
                </span>
              </div>
              <span class="text-xs text-text-muted">{format_dt(run.started_at)}</span>
            </.link>
          </div>
        </div>
      </div>
    </.application_frame>
    """
  end

  defp load_state(socket) do
    instance = socket.assigns.instance
    pages = Pages.list(instance.id)
    latest = Pages.latest_results(instance.id)
    recent = Pages.recent_checks(instance.id, 20)
    page_index = Map.new(pages, &{&1.id, &1.name})
    recent_runs = Runs.list_recent(instance.id, 5)
    latest_run = Runs.latest(instance.id)

    socket
    |> assign(:pages, pages)
    |> assign(:latest, latest)
    |> assign(:recent, recent)
    |> assign(:page_index, page_index)
    |> assign(:recent_runs, recent_runs)
    |> assign(:latest_run, latest_run)
  end

  defp run_active?(nil), do: false
  defp run_active?(%{status: status}), do: status in [:queued, :running]

  defp progress_pct(%{jobs_total: total, jobs_completed: done})
       when is_integer(total) and total > 0,
       do: round(done / total * 100)

  defp progress_pct(_), do: 0

  defp run_dot(:succeeded), do: "bg-green-500"
  defp run_dot(:failed), do: "bg-red-500"
  defp run_dot(:running), do: "bg-blue-500 animate-pulse"
  defp run_dot(_), do: "bg-gray-300"

  defp run_label(:succeeded), do: "Succeeded"
  defp run_label(:failed), do: "Failed"
  defp run_label(:running), do: "Running"
  defp run_label(:queued), do: "Queued"
  defp run_label(_), do: "Unknown"

  defp page_name(index, page_id), do: Map.get(index, page_id, "Unknown")

  defp length_or_zero(nil), do: 0
  defp length_or_zero(list) when is_list(list), do: length(list)
  defp length_or_zero(_), do: 0

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")
end

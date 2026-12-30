defmodule Contexla.Applications.WebsiteHealth.Web.RunsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.WebsiteHealth.{Pages, Runs}

  @poll_interval 2_000

  @impl true
  def mount(_params, session, socket) do
    instance = Instance.from_session!(session["instance"])
    run_id = get_in(session, ["surface_params", "run_id"])

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:page_title, "#{instance.name} Runs")
      |> assign(:breadcrumbs, [
        %{label: "Applications", href: "/applications"},
        %{label: instance.name, href: "/applications/#{instance.id}"},
        %{label: "Runs", href: nil}
      ])
      |> load_state(run_id)

    if Phoenix.LiveView.connected?(socket) do
      Runtime.subscribe("website_health:#{instance.id}")

      if run_id && run_active?(socket.assigns[:current_run]) do
        Process.send_after(self(), :poll, @poll_interval)
      end
    end

    {:ok, socket}
  end

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    {:noreply, load_state(socket, socket.assigns.run_id)}
  end

  def handle_info(:poll, socket) do
    socket = load_state(socket, socket.assigns.run_id)

    if socket.assigns.run_id && run_active?(socket.assigns[:current_run]) do
      Process.send_after(self(), :poll, @poll_interval)
    end

    {:noreply, socket}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="website-health-runs"
      icon="hero-globe-alt"
      title={@instance.name}
      subtitle="Runs"
      flash={assigns[:flash]}
    >
      <:navigation>
        <.tabs id="website-health-navigation">
          <:tab label="Monitors" icon="hero-squares-2x2" navigate={"/applications/#{@instance.id}"} />
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} selected />
        </.tabs>
      </:navigation>

      <div :if={is_nil(@run_id)}>
        <div :if={@runs == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          No runs yet. Trigger a run from the
          <.link navigate={"/applications/#{@instance.id}"} class="font-medium text-primary hover:underline">
            Health dashboard
          </.link>.
        </div>

        <div :if={@runs != []}>
          <div class="mb-1 grid grid-cols-[1.5rem_1fr_6rem_5rem_7rem_6rem] gap-3 px-3 py-1.5 text-xs font-medium uppercase tracking-wide text-text-muted">
            <span />
            <span>Run</span>
            <span class="text-right">Pages</span>
            <span class="text-right">Failed</span>
            <span class="text-right">Started</span>
            <span class="text-right">Duration</span>
          </div>
          <div class="divide-y divide-border rounded-lg border border-border">
            <.link
              :for={run <- @runs}
              navigate={"/applications/#{@instance.id}/runs?run_id=#{run.id}"}
              class="grid grid-cols-[1.5rem_1fr_6rem_5rem_7rem_6rem] items-center gap-3 px-3 py-2.5 text-sm hover:bg-surface-raised"
            >
              <span class={["h-2 w-2 rounded-full", run_dot(run.status)]} />
              <span class="text-text">{run_label(run.status)}</span>
              <span class="text-right text-text-muted">
                {get_in(run.summary, ["pages_checked"]) || run.jobs_total || "—"}
              </span>
              <span class="text-right text-text-muted">
                {get_in(run.summary, ["failed"]) || "—"}
              </span>
              <span class="text-right text-xs text-text-muted">{format_dt(run.started_at)}</span>
              <span class="text-right text-xs text-text-muted">{run_duration(run)}</span>
            </.link>
          </div>
        </div>
      </div>

      <div :if={@run_id && @current_run}>
        <div class="mb-4 flex items-center gap-2">
          <.link
            navigate={"/applications/#{@instance.id}/runs"}
            class="flex items-center gap-1 text-sm text-text-muted hover:text-text"
          >
            <.icon name="hero-arrow-left" class="h-3.5 w-3.5" />
            All runs
          </.link>
        </div>

        <div class="mb-6 rounded-lg border border-border bg-surface p-4">
          <div class="flex items-center justify-between">
            <div class="flex items-center gap-3">
              <span class={["h-2.5 w-2.5 rounded-full", run_dot(@current_run.status)]} />
              <span class="font-medium text-text">{run_label(@current_run.status)}</span>
              <span :if={@current_run.summary} class="text-sm text-text-muted">
                {get_in(@current_run.summary, ["pages_checked"]) || 0} pages checked,
                {get_in(@current_run.summary, ["failed"]) || 0} failed
              </span>
            </div>
            <div class="text-xs text-text-muted">
              {format_dt(@current_run.started_at)}
              <span :if={@current_run.completed_at}>
                → {format_dt(@current_run.completed_at)}
              </span>
            </div>
          </div>

          <div :if={run_active?(@current_run)} class="mt-3">
            <div class="mb-1 flex justify-between text-xs text-text-muted">
              <span>Checking pages…</span>
              <span>{@current_run.jobs_completed || 0} / {@current_run.jobs_total || 0}</span>
            </div>
            <div class="h-1.5 w-full overflow-hidden rounded-full bg-surface-raised">
              <div
                class="h-1.5 rounded-full bg-primary transition-all"
                style={"width: #{progress_pct(@current_run)}%"}
              />
            </div>
          </div>
        </div>

        <div :if={@checks == [] && run_active?(@current_run)} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          Checks are running…
        </div>

        <div :if={@checks != []}>
          <div class="mb-1 grid grid-cols-[1.5rem_1fr_5rem_5rem_5rem_1fr] gap-3 px-3 py-1.5 text-xs font-medium uppercase tracking-wide text-text-muted">
            <span />
            <span>Page</span>
            <span>Profile</span>
            <span class="text-right">Load time</span>
            <span class="text-right">Assertions</span>
            <span>Error</span>
          </div>
          <div class="divide-y divide-border rounded-lg border border-border">
            <div
              :for={check <- @checks}
              class="grid grid-cols-[1.5rem_1fr_5rem_5rem_5rem_1fr] items-start gap-3 px-3 py-2.5 text-sm"
            >
              <span class={[
                "mt-0.5 h-2 w-2 shrink-0 rounded-full",
                if(check.health_verdict == :healthy, do: "bg-green-500", else: "bg-red-500")
              ]} />
              <div class="min-w-0">
                <span class="font-medium text-text truncate block">
                  {Map.get(@page_index, check.page_id, "Unknown")}
                </span>
                <% perf = get_in(check.evidence || %{}, ["performance"]) || %{} %>
                <span :if={map_size(perf) > 0} class="text-xs text-text-muted">
                  {perf_summary(perf)}
                </span>
                <% artifacts = get_in(check.evidence || %{}, ["artifacts"]) || %{} %>
                <div :if={map_size(artifacts) > 0} class="mt-1 flex flex-wrap gap-2">
                  <a
                    :if={get_in(artifacts, ["screenshot", "id"])}
                    href={"/artifacts/#{get_in(artifacts, ["screenshot", "id"])}/download?disposition=inline"}
                    target="_blank"
                    class="text-xs text-primary hover:underline"
                  >Screenshot</a>
                  <a
                    :if={get_in(artifacts, ["inspected_links", "id"])}
                    href={"/artifacts/#{get_in(artifacts, ["inspected_links", "id"])}/download"}
                    class="text-xs text-primary hover:underline"
                  >Link report</a>
                </div>
              </div>
              <span class="font-mono text-xs text-text-muted">{check.browser_profile_id || "default"}</span>
              <span class="text-right text-xs text-text-muted">
                {if check.response_time_ms, do: "#{check.response_time_ms} ms", else: "—"}
              </span>
              <span class="text-right text-xs text-text-muted">
                {assertion_summary(get_in(check.evidence || %{}, ["assertion_results"]))}
              </span>
              <span class="truncate text-xs text-red-500">{get_in(check.evidence || %{}, ["failure_reason"]) || ""}</span>
            </div>
          </div>
        </div>

        <div :if={@checks == [] && !run_active?(@current_run)} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          No check results recorded for this run.
        </div>
      </div>

      <div :if={@run_id && is_nil(@current_run)} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
        Run not found.
      </div>
    </.application_frame>
    """
  end

  defp load_state(socket, nil) do
    runs = Runs.list_recent(socket.assigns.instance.id, 50)
    pages = Pages.list(socket.assigns.instance.id)
    page_index = Map.new(pages, &{&1.id, &1.name})

    socket
    |> assign(:run_id, nil)
    |> assign(:current_run, nil)
    |> assign(:checks, [])
    |> assign(:runs, runs)
    |> assign(:page_index, page_index)
  end

  defp load_state(socket, run_id) do
    run = Runs.get(run_id)

    if run && run.instance_id == socket.assigns.instance.id do
      checks = run_id |> Pages.checks_for_run() |> sort_checks()
      pages = Pages.list(socket.assigns.instance.id)
      page_index = Map.new(pages, &{&1.id, &1.name})

      socket
      |> assign(:run_id, run_id)
      |> assign(:current_run, run)
      |> assign(:checks, checks)
      |> assign(:runs, [])
      |> assign(:page_index, page_index)
    else
      load_state(socket, nil)
    end
  end

  defp sort_checks(checks) do
    Enum.sort_by(checks, fn c ->
      {if(c.health_verdict in [:failed, :unknown], do: 0, else: 1), c.page_id,
       c.browser_profile_id || ""}
    end)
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

  defp run_label(:succeeded), do: "Completed"
  defp run_label(:failed), do: "Errored"
  defp run_label(:running), do: "Running"
  defp run_label(:queued), do: "Queued"
  defp run_label(_), do: "Unknown"

  defp run_duration(%{started_at: s, completed_at: f}) when not is_nil(s) and not is_nil(f) do
    secs = DateTime.diff(f, s, :second)
    if secs < 60, do: "#{secs}s", else: "#{div(secs, 60)}m #{rem(secs, 60)}s"
  end

  defp run_duration(_), do: "—"

  defp assertion_summary([]), do: "—"
  defp assertion_summary(nil), do: "—"

  defp assertion_summary(results) do
    total = length(results)
    passed = Enum.count(results, fn r -> Map.get(r, "passed") == true end)
    if passed == total, do: "#{total}/#{total}", else: "#{passed}/#{total}"
  end

  defp perf_summary(perf) do
    [
      perf["ttfb_ms"] && "TTFB #{perf["ttfb_ms"]}ms",
      perf["lcp_ms"] && "LCP #{perf["lcp_ms"]}ms",
      perf["cls"] && "CLS #{perf["cls"]}"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")
end

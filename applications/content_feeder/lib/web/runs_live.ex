defmodule Contexla.Applications.ContentFeeder.Web.RunsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.ContentFeeder.Feeds

  @poll_interval 2_000

  @impl true
  def mount(_params, session, socket) do
    instance = Instance.from_session!(session["instance"])
    run_id = get_in(session, ["surface_params", "run_id"])

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:breadcrumbs, [
        %{label: "Applications", href: "/applications"},
        %{label: instance.name, href: "/applications/#{instance.id}"},
        %{label: "Runs", href: nil}
      ])
      |> load_state(run_id)

    if Phoenix.LiveView.connected?(socket) do
      Runtime.subscribe("content_feeder:#{instance.id}")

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
      id="content-feeder-runs"
      icon="hero-arrow-down-tray"
      title={@instance.name}
      subtitle="Runs"
      flash={assigns[:flash]}
    >
      <:navigation>
        <.tabs id="content-feeder-runs-navigation">
          <:tab label="Overview" icon="hero-home" navigate={"/applications/#{@instance.id}"} />
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} selected />
          <:tab label="Feeds" icon="hero-rss" navigate={"/applications/#{@instance.id}/feeds"} />
          <:tab label="Settings" icon="hero-cog-6-tooth" navigate={"/applications/#{@instance.id}/configuration"} />
        </.tabs>
      </:navigation>

      <div :if={is_nil(@run_id)}>
        <div :if={@runs == []} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          No runs yet. Fetch a feed to get started.
        </div>

        <div :if={@runs != []}>
          <div class="mb-1 grid grid-cols-[1.5rem_1fr_5rem_5rem_5rem_6rem] gap-3 px-3 py-1.5 text-xs font-medium uppercase tracking-wide text-text-muted">
            <span />
            <span>Feed</span>
            <span class="text-right">Fetched</span>
            <span class="text-right">New</span>
            <span class="text-right">Skipped</span>
            <span class="text-right">Started</span>
          </div>
          <div class="divide-y divide-border rounded-lg border border-border">
            <.link
              :for={run <- @runs}
              navigate={"/applications/#{@instance.id}/runs?run_id=#{run.id}"}
              class="grid grid-cols-[1.5rem_1fr_5rem_5rem_5rem_6rem] items-center gap-3 px-3 py-2.5 text-sm hover:bg-surface-raised"
            >
              <span class={["h-2 w-2 rounded-full", run_dot(run.status)]} />
              <span class="font-medium text-text truncate">{run.feed && run.feed.name || "—"}</span>
              <span class="text-right text-text-muted">{run.entries_fetched || "—"}</span>
              <span class="text-right text-text-muted">{run.entries_new || "—"}</span>
              <span class="text-right text-text-muted">{run.entries_skipped || "—"}</span>
              <span class="text-right text-xs text-text-muted">{format_dt(run.started_at)}</span>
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
              <span class="font-medium text-text">
                {@current_run.feed && @current_run.feed.name || "Run"}
              </span>
              <span class="text-sm text-text-muted">{run_label(@current_run.status)}</span>
            </div>
            <div class="text-xs text-text-muted">
              {format_dt(@current_run.started_at)}
              <span :if={@current_run.completed_at}>
                → {format_dt(@current_run.completed_at)}
              </span>
            </div>
          </div>

          <div :if={!run_active?(@current_run)} class="mt-3 flex gap-4 text-sm">
            <span class="text-text-muted">
              <span class="font-medium text-text">{@current_run.entries_fetched}</span> fetched
            </span>
            <span class="text-text-muted">
              <span class="font-medium text-green-600">{@current_run.entries_new}</span> new
            </span>
            <span class="text-text-muted">
              <span class="font-medium text-text">{@current_run.entries_skipped}</span> skipped
            </span>
          </div>

          <div :if={@current_run.error} class="mt-3 rounded bg-red-50 px-3 py-2 text-xs text-red-700">
            {inspect(@current_run.error)}
          </div>

          <div :if={run_active?(@current_run)} class="mt-3 text-sm text-text-muted">
            Fetching entries…
          </div>
        </div>

        <div :if={@status_counts != %{}} class="mb-4 flex flex-wrap gap-2">
          <span
            :for={{status, count} <- status_order(@status_counts)}
            class={["rounded-full px-3 py-1 text-xs font-medium", status_pill_class(status)]}
          >
            {status_label(status)} {count}
          </span>
        </div>

        <div :if={@entries == [] && run_active?(@current_run)} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          Waiting for entries…
        </div>

        <div :if={@entries != []}>
          <div class="mb-1 grid grid-cols-[1.5rem_1fr_7rem_7rem] gap-3 px-3 py-1.5 text-xs font-medium uppercase tracking-wide text-text-muted">
            <span />
            <span>Entry</span>
            <span class="text-right">Status</span>
            <span class="text-right">Delivered</span>
          </div>
          <div class="divide-y divide-border rounded-lg border border-border">
            <div
              :for={entry <- @entries}
              class="grid grid-cols-[1.5rem_1fr_7rem_7rem] items-start gap-3 px-3 py-2.5 text-sm"
            >
              <span class={["mt-0.5 h-2 w-2 shrink-0 rounded-full", entry_dot(entry.status)]} />
              <div class="min-w-0">
                <div class="truncate font-medium text-text">{entry.title || entry.identity_key}</div>
                <div :if={entry.url} class="truncate text-xs text-text-muted">{entry.url}</div>
              </div>
              <div class="text-right">
                <span class={["rounded px-1.5 py-0.5 text-xs font-medium", status_badge_class(entry.status)]}>
                  {status_label(entry.status)}
                </span>
              </div>
              <span class="text-right text-xs text-text-muted">
                {if entry.delivered_at, do: format_dt(entry.delivered_at), else: "—"}
              </span>
            </div>
          </div>
        </div>

        <div :if={@entries == [] && !run_active?(@current_run)} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
          No entries recorded for this run.
        </div>
      </div>

      <div :if={@run_id && is_nil(@current_run)} class="rounded-lg border border-border bg-surface p-8 text-center text-sm text-text-muted">
        Run not found.
      </div>
    </.application_frame>
    """
  end

  defp load_state(socket, nil) do
    runs = Feeds.recent_runs(socket.assigns.instance.id, limit: 20)

    socket
    |> assign(:run_id, nil)
    |> assign(:current_run, nil)
    |> assign(:entries, [])
    |> assign(:status_counts, %{})
    |> assign(:runs, runs)
  end

  defp load_state(socket, run_id) do
    run = Feeds.get_run(run_id)

    if run && run.application_instance_id == socket.assigns.instance.id do
      entries = Feeds.entries_for_run(run_id)
      status_counts = count_by_status(entries)

      socket
      |> assign(:run_id, run_id)
      |> assign(:current_run, run)
      |> assign(:entries, entries)
      |> assign(:status_counts, status_counts)
      |> assign(:runs, [])
    else
      load_state(socket, nil)
    end
  end

  defp count_by_status(entries) do
    Enum.reduce(entries, %{}, fn entry, acc ->
      Map.update(acc, entry.status, 1, &(&1 + 1))
    end)
  end

  defp status_order(counts) do
    order = [:failed, :pending_review, :pending, :delivered, :skipped]

    Enum.flat_map(order, fn status ->
      case Map.get(counts, status) do
        nil -> []
        count -> [{status, count}]
      end
    end)
  end

  defp run_active?(nil), do: false
  defp run_active?(%{status: :running}), do: true
  defp run_active?(_), do: false

  defp run_dot(:succeeded), do: "bg-green-500"
  defp run_dot(:failed), do: "bg-red-500"
  defp run_dot(:running), do: "bg-blue-500 animate-pulse"
  defp run_dot(_), do: "bg-gray-300"

  defp run_label(:succeeded), do: "Succeeded"
  defp run_label(:failed), do: "Failed"
  defp run_label(:running), do: "Running"
  defp run_label(_), do: "Unknown"

  defp entry_dot(:failed), do: "bg-red-500"
  defp entry_dot(:delivered), do: "bg-green-500"
  defp entry_dot(:pending_review), do: "bg-yellow-400"
  defp entry_dot(:pending), do: "bg-blue-400 animate-pulse"
  defp entry_dot(:skipped), do: "bg-gray-300"
  defp entry_dot(_), do: "bg-gray-300"

  defp status_label(:delivered), do: "Delivered"
  defp status_label(:failed), do: "Failed"
  defp status_label(:skipped), do: "Skipped"
  defp status_label(:pending), do: "Pending"
  defp status_label(:pending_review), do: "Pending review"
  defp status_label(_), do: "Unknown"

  defp status_pill_class(:failed), do: "bg-red-50 text-red-700"
  defp status_pill_class(:delivered), do: "bg-green-50 text-green-700"
  defp status_pill_class(:pending_review), do: "bg-yellow-50 text-yellow-700"
  defp status_pill_class(:pending), do: "bg-blue-50 text-blue-700"
  defp status_pill_class(:skipped), do: "bg-surface-raised text-text-muted"
  defp status_pill_class(_), do: "bg-surface-raised text-text-muted"

  defp status_badge_class(:failed), do: "bg-red-50 text-red-700"
  defp status_badge_class(:delivered), do: "bg-green-50 text-green-700"
  defp status_badge_class(:pending_review), do: "bg-yellow-50 text-yellow-700"
  defp status_badge_class(:pending), do: "bg-blue-50 text-blue-700"
  defp status_badge_class(:skipped), do: "bg-surface-raised text-text-muted"
  defp status_badge_class(_), do: "bg-surface-raised text-text-muted"

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")
end

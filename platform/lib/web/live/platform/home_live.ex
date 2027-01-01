defmodule Contexla.Platform.Web.Platform.HomeLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Applications, Operations, BundleRegistry}
  alias Contexla.Platform.Intelligence.Approvals
  alias Contexla.Platform.Web.Admin.JobAdmin

  @refresh_interval 15_000

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: schedule_refresh()

    {:ok,
     socket
     |> assign(:page_title, "Home")
     |> assign(:breadcrumbs, [])
     |> load_data()}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply, load_data(socket)}
  end

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()
    {:noreply, load_data(socket)}
  end

  defp load_data(socket) do
    ctx = socket.assigns.current_user_context
    admin? = ctx.role == :admin

    pending_approvals =
      try do
        {:ok, Approvals.count_pending_sessions(ctx)}
      rescue
        _ -> :error
      end

    external_approvals =
      try do
        {:ok, Approvals.count_pending_external(ctx)}
      rescue
        _ -> :error
      end

    failed_jobs =
      if admin? do
        try do
          {:ok, JobAdmin.count_terminal()}
        rescue
          _ -> :error
        end
      else
        :not_applicable
      end

    activity_summary =
      try do
        {:ok, Operations.status_summary()}
      rescue
        _ -> :error
      end

    {recent_runs, _has_more} =
      try do
        Operations.list_recent(ctx, limit: 5)
      rescue
        _ -> {[], false}
      end

    home_instances =
      try do
        app_names = Map.new(BundleRegistry.applications(), &{&1.id, &1.name})

        ctx
        |> Applications.list_navigation_instances()
        |> Enum.take(5)
        |> Enum.map(fn i ->
          Map.put(i, :application_name, Map.get(app_names, i.application_id, i.application_id))
        end)
      rescue
        _ -> []
      end

    operation_names =
      try do
        BundleRegistry.applications()
        |> Enum.flat_map(fn d -> Enum.map(d.operations, &{&1.id, &1.name}) end)
        |> Map.new()
      rescue
        _ -> %{}
      end

    socket
    |> assign(:pending_approvals, pending_approvals)
    |> assign(:external_approvals, external_approvals)
    |> assign(:failed_jobs, failed_jobs)
    |> assign(:activity_summary, activity_summary)
    |> assign(:recent_runs, recent_runs)
    |> assign(:home_instances, home_instances)
    |> assign(:operation_names, operation_names)
  end

  defp schedule_refresh, do: Process.send_after(self(), :refresh, @refresh_interval)

  defp attention_all_ok?(pending_approvals, failed_jobs, external_approvals) do
    pa_ok = match?({:ok, _}, pending_approvals)
    fj_ok = failed_jobs == :not_applicable or match?({:ok, _}, failed_jobs)
    ea_ok = match?({:ok, _}, external_approvals)
    pa_ok and fj_ok and ea_ok
  end

  defp attention_any_nonzero?(pending_approvals, failed_jobs, external_approvals) do
    pa_nonzero = match?({:ok, n} when n > 0, pending_approvals)
    fj_nonzero = match?({:ok, n} when n > 0, failed_jobs)
    ea_nonzero = match?({:ok, n} when n > 0, external_approvals)
    pa_nonzero or fj_nonzero or ea_nonzero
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
      <.surface>
        <:header>
          <.header id="home-header" icon="hero-home">
            Home
            <:actions>
              <UIButton.button phx-click="refresh" size="sm">
                <.icon name="hero-arrow-path" class="size-4" /> Refresh
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <div class="space-y-6">
          <.panel title="Needs attention" icon="hero-exclamation-triangle">
            <p
              :if={
                attention_all_ok?(@pending_approvals, @failed_jobs, @external_approvals) and
                  not attention_any_nonzero?(@pending_approvals, @failed_jobs, @external_approvals)
              }
              class="text-xs text-text-muted"
            >
              No items need your attention right now.
            </p>

            <p
              :if={
                not attention_all_ok?(@pending_approvals, @failed_jobs, @external_approvals) and
                  not attention_any_nonzero?(@pending_approvals, @failed_jobs, @external_approvals)
              }
              class="text-xs text-warning"
            >
              Unable to load attention data. Try refreshing.
            </p>

            <div class="divide-y divide-border">
              <div
                :if={match?({:ok, n} when n > 0, @pending_approvals)}
                class="flex items-center justify-between gap-4 py-2.5 first:pt-0 last:pb-0"
              >
                <div class="flex items-center gap-2 text-sm">
                  <.icon name="hero-clock" class="size-4 shrink-0 text-warning" />
                  <span>{format_count(
                    elem(@pending_approvals, 1),
                    "pending approval",
                    "pending approvals"
                  )}</span>
                </div>
                <a href="/agent" class="text-xs font-medium text-primary hover:underline">
                  Review approvals &rsaquo;
                </a>
              </div>

              <div
                :if={@pending_approvals == :error}
                class="flex items-center gap-2 py-2.5 text-sm text-text-muted first:pt-0 last:pb-0"
              >
                <.icon name="hero-exclamation-circle" class="size-4 shrink-0 text-danger" />
                <span>Unable to load pending approvals.</span>
              </div>

              <div
                :if={match?({:ok, n} when n > 0, @external_approvals)}
                class="flex items-center justify-between gap-4 py-2.5 first:pt-0 last:pb-0"
              >
                <div class="flex items-center gap-2 text-sm">
                  <.icon name="hero-clock" class="size-4 shrink-0 text-warning" />
                  <span>{format_count(
                    elem(@external_approvals, 1),
                    "pending external approval",
                    "pending external approvals"
                  )}</span>
                </div>
                <a
                  href={~p"/agent?tab=approvals"}
                  class="text-xs font-medium text-primary hover:underline"
                >
                  Review &rsaquo;
                </a>
              </div>

              <div
                :if={match?({:ok, n} when n > 0, @failed_jobs)}
                class="flex items-center justify-between gap-4 py-2.5 first:pt-0 last:pb-0"
              >
                <div class="flex items-center gap-2 text-sm">
                  <.icon name="hero-exclamation-circle" class="size-4 shrink-0 text-danger" />
                  <span>{format_count(
                    elem(@failed_jobs, 1),
                    "failed background job",
                    "failed background jobs"
                  )}</span>
                </div>
                <a
                  href="/admin/jobs?tab=discarded"
                  class="text-xs font-medium text-primary hover:underline"
                >
                  Open job queue &rsaquo;
                </a>
              </div>

              <div
                :if={@failed_jobs == :error}
                class="flex items-center gap-2 py-2.5 text-sm text-text-muted first:pt-0 last:pb-0"
              >
                <.icon name="hero-exclamation-circle" class="size-4 shrink-0 text-danger" />
                <span>Unable to load job queue status.</span>
              </div>
            </div>
          </.panel>

          <section class="overflow-hidden rounded-2xl border border-border bg-surface">
            <div class="border-b border-border px-4 py-3 sm:px-5">
              <h2 class="text-sm font-semibold text-text">Operation activity</h2>
              <p class="mt-0.5 text-xs text-text-muted">
                Operation execution status; application results are available in each application.
              </p>
            </div>
            <div :if={@activity_summary == :error} class="px-4 py-4 text-sm text-text-muted sm:px-5">
              Unable to load operation activity. Try refreshing.
            </div>
            <div
              :if={match?({:ok, _}, @activity_summary)}
              class="grid grid-cols-3 divide-x divide-border"
            >
              <div class="px-4 py-4 sm:px-5">
                <p class="text-xs text-text-muted">Running</p>
                <p class="mt-1 text-2xl font-semibold text-text">
                  {elem(@activity_summary, 1).running}
                </p>
              </div>
              <div class="px-4 py-4 sm:px-5">
                <p class="text-xs text-text-muted">Completed (24h)</p>
                <p class="mt-1 text-2xl font-semibold text-text">
                  {elem(@activity_summary, 1).completed_24h}
                </p>
              </div>
              <div class="px-4 py-4 sm:px-5">
                <p class="text-xs text-text-muted">Failed (24h)</p>
                <p class={[
                  "mt-1 text-2xl font-semibold",
                  if(elem(@activity_summary, 1).failed_24h > 0,
                    do: "text-danger",
                    else: "text-text"
                  )
                ]}>
                  {elem(@activity_summary, 1).failed_24h}
                </p>
              </div>
            </div>
          </section>

          <section class="overflow-hidden rounded-2xl border border-border bg-surface">
            <div class="flex items-center justify-between border-b border-border px-4 py-3 sm:px-5">
              <h2 class="text-sm font-semibold text-text">Recent operations</h2>
              <a href="/activities" class="text-xs font-medium text-primary hover:underline">
                View all
              </a>
            </div>
            <div :if={@recent_runs == []} class="px-4 py-4 text-sm text-text-muted sm:px-5">
              No operation runs recorded yet.
            </div>
            <div :if={@recent_runs != []} class="divide-y divide-border">
              <div
                :for={run <- @recent_runs}
                class="flex items-center justify-between gap-4 px-4 py-3 text-sm sm:px-5"
              >
                <div class="min-w-0">
                  <p class="truncate font-medium text-text">
                    {Map.get(@operation_names, run.operation_id, run.operation_id)}
                  </p>
                  <p class="mt-0.5 truncate text-xs text-text-muted">
                    {run.application_instance && run.application_instance.name}
                  </p>
                </div>
                <div class="shrink-0 text-right">
                  <.status_pill status={run.status} />
                  <p class="mt-1 text-xs text-text-muted" title={format_full_time(run.started_at)}>
                    {format_time(run.started_at)}
                  </p>
                </div>
              </div>
            </div>
          </section>

          <section class="overflow-hidden rounded-2xl border border-border bg-surface">
            <div class="flex items-center justify-between border-b border-border px-4 py-3 sm:px-5">
              <h2 class="text-sm font-semibold text-text">Applications</h2>
              <a href="/applications" class="text-xs font-medium text-primary hover:underline">
                View all
              </a>
            </div>
            <div :if={@home_instances == []} class="px-4 py-4 text-sm text-text-muted sm:px-5">
              No Application Instances configured yet.
              <a href="/applications/new" class="ml-1 font-medium text-primary hover:underline">
                Create one
              </a>
            </div>
            <div :if={@home_instances != []} class="divide-y divide-border">
              <a
                :for={instance <- @home_instances}
                href={"/applications/#{instance.id}"}
                class="flex items-center justify-between gap-4 px-4 py-3 transition hover:bg-surface-raised sm:px-5"
              >
                <div class="flex min-w-0 items-center gap-3">
                  <span class="grid size-8 shrink-0 place-items-center rounded-lg bg-primary-subtle text-primary">
                    <.icon name={instance.icon} class="size-4" />
                  </span>
                  <div class="min-w-0">
                    <p class="truncate text-sm font-medium text-text">{instance.name}</p>
                    <p class="mt-0.5 truncate text-xs text-text-muted">
                      {instance.application_name}
                    </p>
                  </div>
                </div>
                <.icon name="hero-chevron-right" class="size-4 shrink-0 text-text-muted" />
              </a>
            </div>
          </section>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  attr :status, :any, required: true

  defp status_pill(assigns) do
    ~H"""
    <span class={[
      "inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium",
      status_class(@status)
    ]}>
      {@status |> to_string() |> String.replace("_", " ") |> String.capitalize()}
    </span>
    """
  end

  defp format_count(1, singular, _plural), do: "1 #{singular}"
  defp format_count(n, _singular, plural), do: "#{n} #{plural}"

  defp status_class(:succeeded), do: "bg-primary-subtle text-primary"
  defp status_class(:running), do: "bg-surface-raised text-text-muted"
  defp status_class(:failed), do: "bg-danger/10 text-danger"
  defp status_class(_), do: "bg-surface-raised text-text-muted"

  defp format_time(nil), do: "—"

  defp format_time(%DateTime{} = dt) do
    diff = DateTime.diff(DateTime.utc_now(), dt, :second)

    cond do
      diff < 60 -> "just now"
      diff < 3600 -> "#{div(diff, 60)}m ago"
      diff < 86_400 -> "#{div(diff, 3600)}h ago"
      true -> Calendar.strftime(dt, "%Y-%m-%d %H:%M UTC")
    end
  end

  defp format_full_time(nil), do: ""
  defp format_full_time(%DateTime{} = dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S UTC")
end

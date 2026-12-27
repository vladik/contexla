defmodule Contexla.Platform.Web.Platform.ActivitiesLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Intelligence.Runner
  alias Contexla.Platform.Operations
  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Web.Intelligence.AiExplainComponent

  @refresh_interval 15_000
  @page_size 25

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      schedule_refresh()
      Phoenix.PubSub.subscribe(Contexla.PubSub, "activity:platform")
    end

    {:ok,
     socket
     |> assign(:page_title, "Activity Log")
     |> assign(:breadcrumbs, [%{label: "Activity Log", href: nil}])
     |> assign(:operation_names, load_operation_names())
     |> assign(:filter_status, nil)
     |> assign(:cursor, nil)
     |> assign(:has_more, false)
     |> assign(:operation_runs, [])
     |> assign(:connection_events, [])
     |> assign(:diagnoses, %{})}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    status =
      case params["status"] do
        "running" -> :running
        "succeeded" -> :succeeded
        "failed" -> :failed
        _ -> nil
      end

    {:noreply,
     socket
     |> assign(:filter_status, status)
     |> assign(:cursor, nil)
     |> assign(:operation_runs, [])
     |> load_activity()}
  end

  @impl true
  def handle_event("refresh", _params, socket) do
    {:noreply,
     socket
     |> assign(:cursor, nil)
     |> assign(:operation_runs, [])
     |> load_activity()}
  end

  @impl true
  def handle_event("filter_status", %{"status" => status}, socket) do
    path =
      if status == "" do
        "/activities"
      else
        "/activity?status=#{status}"
      end

    {:noreply, push_patch(socket, to: path)}
  end

  @impl true
  def handle_event("load_more", _params, socket) do
    {:noreply, load_activity(socket)}
  end

  @impl true
  def handle_event("rerun", %{"run_id" => run_id}, socket) do
    case Enum.find(socket.assigns.operation_runs, &(&1.id == run_id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Run not found")}

      run ->
        case Operations.enqueue_rerun(run.application_instance_id, run.operation_id, run.input) do
          {:ok, _job} ->
            {:noreply,
             socket
             |> put_flash(:info, "Re-run enqueued")
             |> assign(:cursor, nil)
             |> assign(:operation_runs, [])
             |> load_activity()}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, "Could not enqueue re-run: #{inspect(reason)}")}
        end
    end
  end

  @impl true
  def handle_info(:refresh, socket) do
    schedule_refresh()

    {:noreply,
     socket
     |> assign(:cursor, nil)
     |> assign(:operation_runs, [])
     |> load_activity()}
  end

  def handle_info({:invocation_completed, run}, socket) do
    if run.status == :failed do
      ctx = socket.assigns.current_user_context
      lv_pid = self()

      Task.start(fn ->
        result =
          Runner.run(
            [%{role: :user, content: diagnosis_prompt(run)}],
            ctx: ctx,
            tools: :none,
            system: diagnosis_system()
          )

        send(lv_pid, {:ai_diagnosis, run.id, result})
      end)
    end

    {:noreply, socket}
  end

  def handle_info({:ai_diagnosis, run_id, {:ok, text}}, socket) do
    {:noreply, update(socket, :diagnoses, &Map.put(&1, run_id, text))}
  end

  def handle_info({:ai_diagnosis, _run_id, _error}, socket) do
    {:noreply, socket}
  end

  defp load_activity(socket) do
    cursor = socket.assigns.cursor
    filter_status = socket.assigns.filter_status

    opts =
      [limit: @page_size, status: filter_status]
      |> maybe_add_cursor(cursor)

    {new_runs, has_more} = Operations.list_recent(socket.assigns.current_user_context, opts)

    next_cursor =
      case List.last(new_runs) do
        nil -> nil
        last -> {last.started_at, last.id}
      end

    socket
    |> assign(:operation_runs, socket.assigns.operation_runs ++ new_runs)
    |> assign(:cursor, next_cursor)
    |> assign(:has_more, has_more)
    |> assign(:connection_events, ConnectionEvents.list_recent(50))
  end

  defp maybe_add_cursor(opts, nil), do: opts

  defp maybe_add_cursor(opts, {started_at, id}) do
    opts ++ [before_started_at: started_at, before_id: id]
  end

  defp load_operation_names do
    BundleRegistry.applications()
    |> Enum.flat_map(fn definition ->
      Enum.map(definition.operations, fn op -> {op.id, op.name} end)
    end)
    |> Map.new()
  rescue
    _ -> %{}
  end

  defp schedule_refresh, do: Process.send_after(self(), :refresh, @refresh_interval)

  defp diagnosis_system do
    """
    You are an expert at diagnosing issues in content automation and integration pipelines.
    Explain what went wrong in this operation run in 2-4 sentences. Be specific about the cause.
    If you can suggest a concrete fix, include it briefly.
    Write in plain language, not technical jargon.
    """
  end

  defp diagnosis_prompt(run) do
    error_text =
      case run.error do
        nil -> "No error details recorded."
        err when is_map(err) -> Jason.encode!(err, pretty: true)
        err -> inspect(err)
      end

    """
    Why did this operation fail?

    Operation: #{run.operation_id}
    Status: #{run.status}
    Started: #{run.started_at}
    Error: #{error_text}
    """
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
          <.header id="activities-header" icon="hero-queue-list">
            Activity Log
            <:subtitle>
              Recent Operation Runs and Connection Activity across your installation
            </:subtitle>
            <:actions>
              <UIButton.button phx-click="refresh" size="sm">
                <.icon name="hero-arrow-path" class="size-4" /> Refresh
              </UIButton.button>
            </:actions>
          </.header>
        </:header>

        <div class="space-y-4">
          <.panel
            title="Operation Runs"
            description="Each entry is one call through the platform Operation boundary."
            icon="hero-play-circle"
          >
            <div class="mb-3 flex flex-wrap gap-1">
              <button
                :for={
                  {label, value} <- [
                    {"All", ""},
                    {"Running", "running"},
                    {"Succeeded", "succeeded"},
                    {"Failed", "failed"}
                  ]
                }
                phx-click="filter_status"
                phx-value-status={value}
                class={"rounded-full px-3 py-1 text-xs font-medium transition-colors #{if status_active?(@filter_status, value), do: "bg-primary text-white", else: "bg-surface-raised text-text-muted hover:text-text"}"}
              >
                {label}
              </button>
            </div>

            <div :if={@operation_runs == []} class="text-sm text-text-muted">
              No runs recorded yet. Invoke an Operation from an Application Instance to see activity here.
            </div>

            <div :if={@operation_runs != []} class="divide-y divide-border">
              <div
                :for={run <- @operation_runs}
                class="flex items-start justify-between gap-4 py-3 text-sm"
              >
                <div class="min-w-0">
                  <div class="flex flex-wrap items-center gap-2">
                    <span class="font-medium text-text">
                      {Map.get(@operation_names, run.operation_id, run.operation_id)}
                    </span>
                    <.status_pill status={run.status} />
                  </div>
                  <p class="mt-1 truncate text-xs text-text-muted">
                    {run.operation_id}
                    <span :if={run.run_id}> · Run {short_id(run.run_id)}</span>
                  </p>
                </div>
                <div class="shrink-0 text-end">
                  <a
                    href={"/applications/#{run.application_instance_id}"}
                    class="block max-w-48 truncate text-xs font-medium text-primary hover:underline"
                  >
                    {run.application_instance && run.application_instance.name}
                  </a>
                  <span class="mt-1 block text-xs text-text-muted">
                    {format_time(run.started_at)}
                    <span :if={run.completed_at}>
                      · {duration(run.started_at, run.completed_at)}
                    </span>
                  </span>
                  <UIButton.button
                    :if={run.status == :failed}
                    phx-click="rerun"
                    phx-value-run_id={run.id}
                    size="sm"
                    class="mt-2"
                  >
                    Re-run
                  </UIButton.button>
                  <.live_component
                    :if={run.status == :failed}
                    module={AiExplainComponent}
                    id={"explain-#{run.id}"}
                    run={run}
                    ctx={@current_user_context}
                    preloaded={Map.get(@diagnoses, run.id)}
                  />
                </div>
              </div>
            </div>

            <div :if={@has_more} class="mt-3 flex justify-center">
              <UIButton.button phx-click="load_more" variant="soft" size="sm">
                Load more
              </UIButton.button>
            </div>
          </.panel>

          <.panel
            title="Connection Activity"
            description="Recent reads and circuit state changes across all connections."
            icon="hero-link"
          >
            <div :if={@connection_events == []} class="text-sm text-text-muted">
              No connection activity recorded yet. Gateway reads will appear here.
            </div>

            <div :if={@connection_events != []} class="divide-y divide-border">
              <div
                :for={event <- @connection_events}
                class="flex items-center justify-between gap-4 py-2.5 text-sm"
              >
                <div class="flex min-w-0 items-center gap-2">
                  <span class={[
                    "inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium",
                    event_type_class(event.event_type)
                  ]}>
                    {event.event_type}
                  </span>
                  <span
                    :if={event.outcome}
                    class={[
                      "inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium",
                      outcome_class(event.outcome)
                    ]}
                  >
                    {event.outcome}
                  </span>
                  <span class="truncate text-xs text-text-muted">{event.connector_key}</span>
                  <span :if={event.error_code} class="truncate text-xs text-danger">{event.error_code}</span>
                </div>
                <div class="shrink-0 text-end text-xs text-text-muted">
                  <span :if={event.duration_ms}>
                    {if event.duration_ms < 1000,
                      do: "#{event.duration_ms}ms",
                      else: "#{Float.round(event.duration_ms / 1000, 1)}s"} ·
                  </span>
                  <span>{format_time(event.inserted_at)}</span>
                </div>
              </div>
            </div>
          </.panel>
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

  defp status_active?(nil, ""), do: true
  defp status_active?(nil, _), do: false
  defp status_active?(status, value), do: to_string(status) == value

  defp status_class(s) when s in [:succeeded], do: "bg-primary-subtle text-primary"
  defp status_class(s) when s in [:running], do: "bg-surface-raised text-text-muted"
  defp status_class(s) when s in [:failed], do: "bg-danger/10 text-danger"
  defp status_class(_), do: "bg-surface-raised text-text-muted"

  defp event_type_class("read"), do: "bg-primary-subtle text-primary"
  defp event_type_class("write"), do: "bg-primary-subtle text-primary"
  defp event_type_class("circuit_open"), do: "bg-danger/10 text-danger"
  defp event_type_class("circuit_close"), do: "bg-primary-subtle text-primary"
  defp event_type_class("rate_limited"), do: "bg-amber-100 text-amber-700"
  defp event_type_class("webhook_received"), do: "bg-surface-raised text-text"
  defp event_type_class(_), do: "bg-surface-raised text-text-muted"

  defp outcome_class("ok"), do: "bg-primary-subtle text-primary"
  defp outcome_class("error"), do: "bg-danger/10 text-danger"
  defp outcome_class(_), do: "bg-surface-raised text-text-muted"

  defp format_time(nil), do: "—"

  defp format_time(%DateTime{} = dt),
    do: Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S UTC")

  defp short_id(id), do: id |> to_string() |> String.slice(0, 8)

  defp duration(started_at, completed_at) do
    ms = DateTime.diff(completed_at, started_at, :millisecond)
    if ms < 1000, do: "#{ms}ms", else: "#{Float.round(ms / 1000, 1)}s"
  end
end

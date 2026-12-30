defmodule Contexla.Platform.Web.Admin.JobsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Web.Admin.JobAdmin
  alias Contexla.Platform.Web.Admin.SystemComponents

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Job Queue")
     |> assign(:breadcrumbs, [
       %{label: "System", href: "/operations"},
       %{label: "Job Queue", href: nil}
     ])
     |> assign(:tab, :retryable)
     |> load_jobs()}
  end

  @impl true
  def handle_params(%{"tab" => "discarded"}, _uri, socket) do
    {:noreply, socket |> assign(:tab, :discarded) |> load_jobs()}
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  @impl true
  def handle_event("switch_tab", %{"tab" => "retryable"}, socket) do
    {:noreply, socket |> assign(:tab, :retryable) |> load_jobs()}
  end

  def handle_event("switch_tab", %{"tab" => "discarded"}, socket) do
    {:noreply, socket |> assign(:tab, :discarded) |> load_jobs()}
  end

  @impl true
  def handle_event("retry_job", %{"id" => id}, socket) do
    case JobAdmin.get_job(String.to_integer(id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Job not found")}

      job ->
        JobAdmin.retry_job(job)
        {:noreply, socket |> put_flash(:info, "Job queued for retry") |> load_jobs()}
    end
  end

  @impl true
  def handle_event("delete_job", %{"id" => id}, socket) do
    case JobAdmin.get_job(String.to_integer(id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "Job not found")}

      job ->
        JobAdmin.delete_job(job)
        {:noreply, socket |> put_flash(:info, "Job deleted") |> load_jobs()}
    end
  end

  defp load_jobs(socket) do
    state = if socket.assigns.tab == :retryable, do: "retryable", else: "discarded"
    assign(socket, :jobs, JobAdmin.list_jobs(state))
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
          <.header id="jobs-header" icon="hero-queue-list">
            Job Queue
            <:subtitle>
              Inspect and recover failed background jobs without touching the database
            </:subtitle>
          </.header>
        </:header>

        <SystemComponents.system_nav active_tab="jobs" />

        <div class="space-y-4">
          <div class="flex gap-1 rounded-xl bg-surface-raised p-1 w-fit">
            <button
              phx-click="switch_tab"
              phx-value-tab="retryable"
              class={"rounded-lg px-4 py-1.5 text-sm font-medium transition-colors #{if @tab == :retryable, do: "bg-surface shadow-sm text-text", else: "text-text-muted hover:text-text"}"}
            >
              Retryable
            </button>
            <button
              phx-click="switch_tab"
              phx-value-tab="discarded"
              class={"rounded-lg px-4 py-1.5 text-sm font-medium transition-colors #{if @tab == :discarded, do: "bg-surface shadow-sm text-text", else: "text-text-muted hover:text-text"}"}
            >
              Dead (discarded)
            </button>
          </div>

          <.panel
            title={if @tab == :retryable, do: "Retryable jobs", else: "Discarded jobs"}
            description={tab_description(@tab)}
            icon="hero-exclamation-triangle"
          >
            <div :if={@jobs == []} class="py-2 text-sm text-text-muted">
              No {Atom.to_string(@tab)} jobs.
            </div>

            <div :if={@jobs != []} class="divide-y divide-border">
              <div
                :for={job <- @jobs}
                class="flex items-start justify-between gap-4 py-3 text-sm"
              >
                <div class="min-w-0 flex-1">
                  <div class="flex flex-wrap items-center gap-2">
                    <span class="font-medium text-text">{worker_name(job.worker)}</span>
                    <span class="inline-flex rounded-full bg-surface-raised px-2 py-0.5 text-[11px] font-medium text-text-muted">
                      {job.queue}
                    </span>
                  </div>
                  <p class="mt-1 text-xs text-text-muted">
                    Attempt {job.attempt}/{job.max_attempts}
                    <span :if={job.attempted_at}> · Last tried {format_time(job.attempted_at)}</span>
                    · Job #{job.id}
                  </p>
                  <p
                    :if={error_excerpt(job) != "—"}
                    class="mt-1 max-w-xl truncate text-xs text-danger"
                  >
                    {error_excerpt(job)}
                  </p>
                </div>
                <div class="flex shrink-0 items-center gap-2">
                  <UIButton.button
                    phx-click="retry_job"
                    phx-value-id={job.id}
                    size="sm"
                  >
                    Retry
                  </UIButton.button>
                  <UIButton.button
                    phx-click="delete_job"
                    phx-value-id={job.id}
                    size="sm"
                    variant="soft"
                  >
                    Delete
                  </UIButton.button>
                </div>
              </div>
            </div>
          </.panel>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  defp tab_description(:retryable),
    do: "Jobs scheduled for another attempt after a transient failure."

  defp tab_description(:discarded),
    do: "Jobs that exhausted all retry attempts and will not run again."

  defp worker_name(worker), do: worker |> String.split(".") |> List.last()

  defp error_excerpt(job) do
    case List.last(job.errors || []) do
      %{"error" => error} when is_binary(error) -> String.slice(error, 0, 120)
      _ -> "—"
    end
  end

  defp format_time(%DateTime{} = dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S UTC")
  defp format_time(%NaiveDateTime{} = dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M:%S")
end

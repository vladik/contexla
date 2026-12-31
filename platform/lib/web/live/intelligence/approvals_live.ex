defmodule Contexla.Platform.Web.Intelligence.ApprovalsLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Repo}
  alias Contexla.Platform.Intelligence.Approvals

  @pubsub Contexla.PubSub
  @approvals_topic "approvals:pending_changed"

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(@pubsub, @approvals_topic)
    end

    {:ok,
     socket
     |> assign(:page_title, "Approvals")
     |> assign(:breadcrumbs, [%{label: "Approvals", href: nil}])
     |> reload_requests()}
  end

  @impl true
  def handle_info(:approvals_changed, socket) do
    {:noreply, reload_requests(socket)}
  end

  @impl true
  def handle_event("approve", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    case Approvals.approve(ctx, id) do
      {:ok, _req} ->
        {:noreply,
         socket
         |> put_flash(:info, "Operation approved and queued for execution.")
         |> reload_requests()}

      {:error, {:already_resolved, status}} ->
        {:noreply, put_flash(socket, :error, "Request was already #{status}.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to approve: #{inspect(reason)}")}
    end
  end

  def handle_event("reject", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    case Approvals.reject(ctx, id) do
      {:ok, _req} ->
        {:noreply,
         socket
         |> put_flash(:info, "Request rejected.")
         |> reload_requests()}

      {:error, {:already_resolved, status}} ->
        {:noreply, put_flash(socket, :error, "Request was already #{status}.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to reject: #{inspect(reason)}")}
    end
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
          <.header id="approvals-header" icon="hero-check-circle">
            Approvals
            <:subtitle>Review and approve operations requested by agents</:subtitle>
          </.header>
        </:header>

        <div class="mb-8">
          <h2 class="mb-3 text-sm font-semibold text-text">
            Pending
            <span class="ml-1 rounded-full bg-primary-subtle px-2 py-0.5 text-xs font-medium text-primary">
              {length(@pending)}
            </span>
          </h2>

          <.empty_state
            :if={@pending == []}
            icon="hero-check-circle"
            title="No pending approvals"
            description="Operations that require human approval will appear here."
          />

          <div :if={@pending != []} class="divide-y divide-border rounded-xl border border-border">
            <div :for={req <- @pending} class="p-4">
              <.approval_row req={req} show_actions={true} />
            </div>
          </div>
        </div>

        <div :if={@resolved != []}>
          <h2 class="mb-3 text-sm font-semibold text-text">Recent history</h2>
          <div class="divide-y divide-border rounded-xl border border-border">
            <div :for={req <- @resolved} class="p-4">
              <.approval_row req={req} show_actions={false} />
            </div>
          </div>
        </div>
      </.surface>
    </Layouts.app>
    """
  end

  attr :req, :map, required: true
  attr :show_actions, :boolean, default: false

  defp approval_row(assigns) do
    ~H"""
    <div class="flex items-start justify-between gap-4">
      <div class="min-w-0 flex-1">
        <div class="flex items-center gap-2">
          <span class={[
            "inline-flex items-center rounded-full px-2 py-0.5 text-[10px] font-semibold uppercase tracking-wide",
            @req.status == "pending" &&
              "bg-amber-100 text-amber-700 dark:bg-amber-900/30 dark:text-amber-400",
            @req.status == "approved" && "bg-primary-subtle text-primary",
            @req.status == "rejected" && "bg-danger/10 text-danger"
          ]}>
            {@req.status}
          </span>
          <code class="font-mono text-xs text-text">{@req.operation_id}</code>
        </div>
        <p class="mt-1 text-xs text-text-muted">
          Requested {@req.inserted_at |> Calendar.strftime("%b %d, %Y at %H:%M UTC")}
          <span :if={@req.agent_session}>
            · via Agent
            <span :if={@req.agent_session.title}>· {@req.agent_session.title}</span>
          </span>
        </p>
        <div
          :if={@req.input != %{}}
          class="mt-2 max-h-24 overflow-y-auto rounded-lg bg-surface-raised p-2"
        >
          <code class="whitespace-pre-wrap font-mono text-[11px] text-text-muted">
            {Jason.encode!(@req.input, pretty: true)}
          </code>
        </div>
        <p :if={@req.run_id} class="mt-1 text-xs text-text-muted">
          Run: <code class="font-mono">{@req.run_id}</code>
        </p>
      </div>
      <div :if={@show_actions} class="flex shrink-0 items-center gap-2">
        <UIButton.button
          phx-click="reject"
          phx-value-id={@req.id}
          size="sm"
          variant="ghost"
        >
          Reject
        </UIButton.button>
        <UIButton.button
          phx-click="approve"
          phx-value-id={@req.id}
          size="sm"
          variant="primary"
        >
          Approve
        </UIButton.button>
      </div>
    </div>
    """
  end

  defp reload_requests(socket) do
    ctx = socket.assigns.current_user_context
    pending = Approvals.list_pending(ctx) |> Repo.preload(:agent_session)
    resolved = Approvals.list_resolved(ctx, limit: 20) |> Repo.preload(:agent_session)

    socket
    |> assign(:pending, pending)
    |> assign(:resolved, resolved)
  end
end

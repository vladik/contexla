defmodule Contexla.Platform.Web.Intelligence.Components.ApprovalsComponent do
  use Contexla.Platform.Web, :live_component

  alias Contexla.Platform.{Repo}
  alias Contexla.Platform.Intelligence.Approvals

  @safe_param_names ~w[count format id interval kind limit method mode name operation queue role scope size table type]

  @impl true
  def update(assigns, socket) do
    {:ok, socket |> assign(assigns) |> load_approvals()}
  end

  @impl true
  def handle_event("approve_external", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    with {:ok, req} <- Approvals.get_request(ctx, id),
         :ok <- require_external(req) do
      case Approvals.approve(ctx, id) do
        {:ok, %{run_id: run_id}} when not is_nil(run_id) ->
          {:noreply,
           socket
           |> notify(:info, "Approved. View the execution outcome in Recent decisions.")
           |> load_approvals()}

        {:ok, %{execution_note: note}} when not is_nil(note) ->
          {:noreply,
           socket
           |> notify(:error, "Approved, but execution did not complete: #{note}.")
           |> load_approvals()}

        {:ok, _req} ->
          {:noreply, socket |> notify(:info, "Approved.") |> load_approvals()}

        {:error, {:already_resolved, status}} ->
          {:noreply,
           socket
           |> notify(:error, "Request was already #{status}.")
           |> load_approvals()}

        {:error, _} ->
          {:noreply, notify(socket, :error, "Could not approve.")}
      end
    else
      {:error, :not_found} ->
        {:noreply, notify(socket, :error, "Approval request not found.")}

      {:error, :session_approval} ->
        {:noreply, notify(socket, :error, "This approval belongs to an Agent conversation.")}
    end
  end

  @impl true
  def handle_event("reject_external", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context

    with {:ok, req} <- Approvals.get_request(ctx, id),
         :ok <- require_external(req) do
      case Approvals.reject(ctx, id) do
        {:ok, _req} ->
          {:noreply, socket |> notify(:info, "Request rejected.") |> load_approvals()}

        {:error, {:already_resolved, status}} ->
          {:noreply,
           socket
           |> notify(:error, "Request was already #{status}.")
           |> load_approvals()}

        {:error, _} ->
          {:noreply, notify(socket, :error, "Could not reject.")}
      end
    else
      {:error, :not_found} ->
        {:noreply, notify(socket, :error, "Approval request not found.")}

      {:error, :session_approval} ->
        {:noreply, notify(socket, :error, "This approval belongs to an Agent conversation.")}
    end
  end

  defp require_external(%{agent_session_id: nil}), do: :ok
  defp require_external(_), do: {:error, :session_approval}

  defp notify(socket, kind, message) do
    send(self(), {:approval_flash, kind, message})
    socket
  end

  defp load_approvals(socket) do
    ctx = socket.assigns.current_user_context

    approvals =
      ctx
      |> Approvals.list_pending_external()
      |> Repo.preload(:instance)

    conversation_requests =
      ctx
      |> Approvals.list_pending()
      |> Enum.filter(&(&1.agent_session_id && &1.requested_by_user_id == ctx.user.id))
      |> Repo.preload(:instance)

    history =
      ctx |> Approvals.list_resolved(limit: 10) |> Repo.preload([:instance, :operation_run])

    assign(socket,
      approvals: approvals,
      conversation_requests: conversation_requests,
      history: history
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="min-h-0 flex-1 overflow-y-auto">
      <.surface>
        <:header>
          <.header id="approvals-header" icon="hero-check-circle">
            External Approvals
          </.header>
        </:header>

        <div :if={@approvals == []} class="text-sm text-text-muted">
          No pending external approvals.
        </div>

        <div :if={@approvals != []} class="space-y-3">
          <p class="text-sm text-text-muted">
            These operations were requested by an external AI agent and require your approval before they can execute.
          </p>

          <div
            :for={req <- @approvals}
            class="rounded-xl border border-amber-200 bg-amber-50 p-4 dark:border-amber-800/40 dark:bg-amber-900/10"
          >
            <div class="flex items-start justify-between gap-4">
              <div class="min-w-0 flex-1 space-y-1">
                <div class="flex items-center gap-1.5">
                  <.icon
                    name="hero-clock"
                    class="size-3.5 shrink-0 text-amber-600 dark:text-amber-400"
                  />
                  <span class="text-sm font-medium text-text">
                    <span :if={req.instance}>{req.instance.name} · </span>
                    <code class="font-mono">{req.operation_id}</code>
                  </span>
                </div>

                <div :if={map_size(req.input) > 0} class="pl-5 space-y-0.5">
                  <p :for={{key, value} <- Enum.sort(req.input)} class="text-[11px] text-text-muted">
                    <span class="font-medium">{key}:</span>
                    {param_display_value(key, value)}
                  </p>
                </div>

                <p class="pl-5 text-[11px] text-text-muted">
                  Requested {Calendar.strftime(req.inserted_at, "%Y-%m-%d %H:%M UTC")}
                </p>
              </div>

              <div class="flex shrink-0 items-center gap-1.5">
                <UIButton.button
                  phx-click="reject_external"
                  phx-target={@myself}
                  phx-value-id={req.id}
                  size="sm"
                  variant="ghost"
                >
                  Reject
                </UIButton.button>
                <UIButton.button
                  phx-click="approve_external"
                  phx-target={@myself}
                  phx-value-id={req.id}
                  size="sm"
                  variant="primary"
                >
                  Approve
                </UIButton.button>
              </div>
            </div>
          </div>
        </div>

        <section :if={@conversation_requests != []} class="mt-5 space-y-2">
          <h2 class="text-sm font-semibold text-text">Conversation approvals</h2>
          <p :for={req <- @conversation_requests} class="text-sm">
            <.link patch={~p"/agent/#{req.agent_session_id}"} class="text-primary hover:underline">
              {req.operation_id}
            </.link>
          </p>
        </section>

        <section :if={@history != []} id="approval-history" class="mt-5 space-y-2">
          <h2 class="text-sm font-semibold text-text">Recent decisions</h2>
          <ul class="divide-y divide-border">
            <li :for={req <- @history} id={"approval-decision-#{req.id}"} class="py-2 text-sm">
              <span :if={req.instance}>{req.instance.name} · </span>
              <code>{req.operation_id}</code>
              <span class="ml-2 text-text-muted">{String.capitalize(req.status)}</span>
              <span :if={req.operation_run} class="ml-2 text-text-muted">{req.operation_run.status}</span>
              <span :if={req.execution_note} class="ml-2 text-text-muted">Execution blocked</span>
            </li>
          </ul>
        </section>
      </.surface>
    </div>
    """
  end

  defp param_display_value(key, _value) when key not in @safe_param_names, do: "[redacted]"

  defp param_display_value(_key, v) when is_binary(v) and byte_size(v) > 120,
    do: "#{String.slice(v, 0, 60)}…"

  defp param_display_value(_key, v) when is_binary(v), do: v
  defp param_display_value(_key, v) when is_integer(v), do: Integer.to_string(v)
  defp param_display_value(_key, v) when is_float(v), do: Float.to_string(v)
  defp param_display_value(_key, true), do: "true"
  defp param_display_value(_key, false), do: "false"
  defp param_display_value(_key, nil), do: "null"
  defp param_display_value(_key, v) when is_list(v), do: "[#{length(v)} item(s)]"
  defp param_display_value(_key, v) when is_map(v), do: "[#{map_size(v)} field(s)]"
  defp param_display_value(_key, _), do: "…"
end

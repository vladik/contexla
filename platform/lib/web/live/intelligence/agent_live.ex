defmodule Contexla.Platform.Web.Intelligence.AgentLive do
  use Contexla.Platform.Web, :live_view

  require Logger

  alias Contexla.Platform.{Repo}
  alias Contexla.Platform.Intelligence
  alias Contexla.Platform.Intelligence.{Approvals, Runner, Sessions, Tools}
  alias Contexla.Platform.Web.Intelligence.Components.ApprovalsComponent

  @pubsub Contexla.PubSub
  @session_topic_prefix "agent:session:"
  @approvals_topic "approvals:pending_changed"

  @max_content_bytes 32_000
  @llm_timeout_ms 360_000

  @impl true
  def mount(_params, _session, socket) do
    ctx = socket.assigns.current_user_context

    if connected?(socket) do
      Phoenix.PubSub.subscribe(@pubsub, @approvals_topic)
    end

    {:ok,
     socket
     |> assign(:page_title, "Agent")
     |> assign(:breadcrumbs, [%{label: "Agent", href: nil}])
     |> assign(:sessions, Sessions.list_sessions(ctx))
     |> assign(:session, nil)
     |> assign(:tab, :conversations)
     |> assign(:turns, [])
     |> assign(:input, "")
     |> assign(:pending, false)
     |> assign(:pending_turn_id, nil)
     |> assign(:pending_assistant_turn_id, nil)
     |> assign(:pending_task, nil)
     |> assign(:tool_steps, [])
     |> assign(:show_mobile_sessions, false)
     |> assign(:provider, Intelligence.default_provider())
     |> assign(:session_approvals, [])
     |> assign(:sessions_with_pending, MapSet.new())
     |> reload_approvals()}
  end

  @impl true
  def handle_params(_params, _uri, %{assigns: %{live_action: :legacy_approvals}} = socket) do
    {:noreply, push_navigate(socket, to: ~p"/agent?tab=approvals")}
  end

  def handle_params(%{"session_id" => session_id} = params, _uri, socket) do
    ctx = socket.assigns.current_user_context

    case Sessions.get_session(ctx, session_id) do
      {:ok, session} ->
        turns = Sessions.list_turns(session.id)

        # Subscribe to this session's PubSub topic for cross-browser/refresh updates.
        if connected?(socket) do
          Phoenix.PubSub.subscribe(@pubsub, @session_topic_prefix <> session.id)
        end

        # Detect a pending assistant turn that survived a page refresh or crash.
        {pending, pending_turn_id} =
          case Sessions.get_pending_assistant_turn(session.id) do
            nil -> {false, nil}
            turn -> {true, turn.id}
          end

        socket =
          socket
          |> assign(:tab, selected_tab(params))
          |> assign(:session, session)
          |> assign(:turns, turns)
          |> assign(:pending, pending)
          |> assign(:pending_turn_id, pending_turn_id)
          |> reload_approvals()

        {:noreply, socket}

      {:error, :not_found} ->
        {:noreply, push_navigate(socket, to: ~p"/agent")}
    end
  end

  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(:tab, selected_tab(params))
     |> assign(:session, nil)
     |> assign(:turns, [])
     |> assign(:pending, false)
     |> assign(:pending_turn_id, nil)
     |> reload_approvals()}
  end

  defp selected_tab(%{"tab" => "approvals"}), do: :approvals
  defp selected_tab(_), do: :conversations

  @impl true
  def handle_event("select_session", %{"id" => id}, socket) do
    {:noreply, push_patch(socket, to: ~p"/agent/#{id}")}
  end

  def handle_event("new_session", _params, socket) do
    {:noreply, push_patch(socket, to: ~p"/agent")}
  end

  def handle_event("toggle_mobile_sessions", _params, socket) do
    {:noreply, assign(socket, :show_mobile_sessions, not socket.assigns.show_mobile_sessions)}
  end

  def handle_event("archive_session", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context
    Sessions.archive_session(ctx, id)
    sessions = Sessions.list_sessions(ctx)

    socket =
      if socket.assigns.session && socket.assigns.session.id == id do
        socket |> assign(:session, nil) |> assign(:turns, [])
      else
        socket
      end

    {:noreply, socket |> assign(:sessions, sessions)}
  end

  def handle_event("approve_inline", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context
    session_id = socket.assigns.session && socket.assigns.session.id

    with {:ok, req} <- Approvals.get_request(ctx, id),
         :ok <- require_session_match(req, session_id),
         {:ok, resolved} <- Approvals.approve(ctx, id) do
      resolved = Repo.preload(resolved, :operation_run)

      {:ok, appended_turn} =
        Sessions.append_turn(session_id, "assistant", approval_continuation(resolved))

      turns = Sessions.list_turns(session_id)

      socket =
        socket
        |> assign(:turns, turns)
        |> maybe_continue_after_approve(turns, appended_turn, resolved.operation_id)
        |> push_event("scroll_bottom", %{})

      {:noreply, reload_approvals(socket)}
    else
      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Approval request not found.")}

      {:error, :wrong_session} ->
        {:noreply,
         put_flash(socket, :error, "Approval request does not belong to this conversation.")}

      {:error, {:already_resolved, status}} ->
        {:noreply,
         socket |> put_flash(:error, "Request was already #{status}.") |> reload_approvals()}
    end
  end

  def handle_event("reject_inline", %{"id" => id}, socket) do
    ctx = socket.assigns.current_user_context
    session_id = socket.assigns.session && socket.assigns.session.id

    with {:ok, req} <- Approvals.get_request(ctx, id),
         :ok <- require_session_match(req, session_id),
         {:ok, _resolved} <- Approvals.reject(ctx, id) do
      {:ok, _} =
        Sessions.append_turn(
          session_id,
          "assistant",
          "Operation `#{req.operation_id}` was rejected and will not be executed."
        )

      turns = Sessions.list_turns(session_id)

      {:noreply,
       socket
       |> assign(:turns, turns)
       |> push_event("scroll_bottom", %{})
       |> reload_approvals()}
    else
      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "Approval request not found.")}

      {:error, :wrong_session} ->
        {:noreply,
         put_flash(socket, :error, "Approval request does not belong to this conversation.")}

      {:error, {:already_resolved, status}} ->
        {:noreply,
         socket |> put_flash(:error, "Request was already #{status}.") |> reload_approvals()}
    end
  end

  # Server-side guard: reject duplicate sends while a request is in flight
  def handle_event("send", _params, %{assigns: %{pending: true}} = socket) do
    {:noreply, socket}
  end

  def handle_event("send", %{"content" => content}, socket) do
    content = String.trim(content)

    cond do
      content == "" ->
        {:noreply, socket}

      byte_size(content) > @max_content_bytes ->
        {:noreply, put_flash(socket, :error, "Message is too long.")}

      is_nil(socket.assigns.provider) ->
        {:noreply, put_flash(socket, :error, "No AI provider configured.")}

      match?(%{status: "archived"}, socket.assigns.session) ->
        {:noreply, put_flash(socket, :error, "This session is archived.")}

      true ->
        do_send(content, socket)
    end
  end

  defp do_send(content, socket) do
    ctx = socket.assigns.current_user_context
    provider = socket.assigns.provider

    {session, is_new} =
      case socket.assigns.session do
        nil ->
          {:ok, s} =
            Sessions.create_session(ctx, %{
              provider_key: provider.key,
              model: List.first(provider.models)
            })

          {s, true}

        s ->
          {s, false}
      end

    case Sessions.begin_response(session.id, content) do
      {:error, :already_pending} ->
        {:noreply, put_flash(socket, :error, "Another request is already in progress.")}

      {:ok, {user_turn, assistant_turn}} ->
        session =
          if is_nil(session.title) do
            {:ok, s} = Sessions.set_title(session, String.slice(content, 0, 60))
            s
          else
            session
          end

        sessions =
          if is_new,
            do: Sessions.list_sessions(ctx),
            else: update_session_in_list(socket.assigns.sessions, session)

        turns = socket.assigns.turns ++ [user_turn]
        history = build_message_history(turns)

        lv_pid = self()
        turn_id = user_turn.id
        assistant_turn_id = assistant_turn.id
        session_id = session.id

        on_tool_call = fn name, _input ->
          send(lv_pid, {:agent_tool_step, session_id, turn_id, name})
        end

        task =
          Task.Supervisor.async_nolink(
            Contexla.Platform.AgentTaskSupervisor,
            fn ->
              try do
                result =
                  Runner.run(history,
                    ctx: ctx,
                    tools: :all,
                    provider_key: session.provider_key,
                    model: session.model,
                    on_tool_call: on_tool_call,
                    max_turns: 6,
                    session_id: session_id,
                    turn_id: turn_id
                  )

                text = format_result(result)

                case Sessions.complete_turn(assistant_turn_id, text) do
                  {:ok, completed_turn} ->
                    Phoenix.PubSub.broadcast(
                      @pubsub,
                      @session_topic_prefix <> session_id,
                      {:turn_completed, session_id, completed_turn}
                    )

                    completed_turn

                  {:error, _} ->
                    nil
                end
              rescue
                e ->
                  Logger.error(
                    "Agent task failed for turn #{assistant_turn_id}: #{inspect(e.__struct__)}"
                  )

                  case Sessions.interrupt_turn(
                         assistant_turn_id,
                         "An unexpected error occurred. Please try again."
                       ) do
                    {:ok, interrupted_turn} ->
                      Phoenix.PubSub.broadcast(
                        @pubsub,
                        @session_topic_prefix <> session_id,
                        {:turn_completed, session_id, interrupted_turn}
                      )

                    _ ->
                      :ok
                  end

                  reraise e, __STACKTRACE__
              end
            end
          )

        Process.send_after(self(), {:llm_timeout, session_id, turn_id}, @llm_timeout_ms)

        socket =
          socket
          |> assign(:session, session)
          |> assign(:sessions, sessions)
          |> assign(:turns, turns)
          |> assign(:tool_steps, [])
          |> assign(:input, "")
          |> assign(:pending, true)
          |> assign(:pending_turn_id, turn_id)
          |> assign(:pending_assistant_turn_id, assistant_turn_id)
          |> assign(:pending_task, task)
          |> push_event("scroll_bottom", %{})

        if is_new do
          {:noreply, push_patch(socket, to: ~p"/agent/#{session_id}", replace: true)}
        else
          {:noreply, socket}
        end
    end
  end

  def handle_info(:approvals_changed, socket) do
    {:noreply, reload_approvals(socket)}
  end

  def handle_info({:approval_flash, kind, message}, socket) do
    {:noreply, socket |> put_flash(kind, message) |> reload_approvals()}
  end

  @impl true
  def handle_info({:agent_tool_step, session_id, turn_id, name}, socket) do
    if socket.assigns.pending_turn_id == turn_id &&
         socket.assigns.session && socket.assigns.session.id == session_id do
      {:noreply, assign(socket, :tool_steps, socket.assigns.tool_steps ++ [name])}
    else
      {:noreply, socket}
    end
  end

  # Task completed: turn already persisted and PubSub broadcast fired inside the task.
  # Reload turns from DB to avoid duplicates when the socket already has a pending turn loaded.
  def handle_info({ref, _turn}, socket) when is_reference(ref) do
    case socket.assigns.pending_task do
      %{ref: ^ref} ->
        Process.demonitor(ref, [:flush])
        session_id = socket.assigns.session && socket.assigns.session.id

        socket =
          socket
          |> assign(:pending, false)
          |> assign(:pending_turn_id, nil)
          |> assign(:pending_assistant_turn_id, nil)
          |> assign(:pending_task, nil)
          |> assign(:tool_steps, [])

        if session_id do
          turns = Sessions.list_turns(session_id)
          {:noreply, socket |> assign(:turns, turns) |> push_event("scroll_bottom", %{})}
        else
          {:noreply, socket}
        end

      _ ->
        {:noreply, socket}
    end
  end

  # Cross-browser/page-refresh completion: reload from DB so all browsers converge on the
  # same turn list regardless of their prior pending state.
  def handle_info({:turn_completed, session_id, _turn}, socket) do
    if socket.assigns.session && socket.assigns.session.id == session_id do
      turns = Sessions.list_turns(session_id)
      pending_turn = Sessions.get_pending_assistant_turn(session_id)

      socket =
        socket
        |> assign(:turns, turns)
        |> assign(:pending, pending_turn != nil)
        |> assign(:pending_turn_id, if(pending_turn, do: pending_turn.id, else: nil))
        |> assign(:pending_assistant_turn_id, if(pending_turn, do: pending_turn.id, else: nil))
        |> assign(:pending_task, nil)
        |> assign(:tool_steps, [])

      {:noreply, socket |> push_event("scroll_bottom", %{})}
    else
      {:noreply, socket}
    end
  end

  # Task crashed: interrupt the pending assistant turn and clear pending state.
  def handle_info({:DOWN, ref, :process, _pid, reason}, socket) when is_reference(ref) do
    case socket.assigns.pending_task do
      %{ref: ^ref} ->
        assistant_turn_id = socket.assigns.pending_assistant_turn_id
        session_id = socket.assigns.session && socket.assigns.session.id
        message = "I encountered an error: #{format_task_error(reason)}"

        if assistant_turn_id do
          case Sessions.interrupt_turn(assistant_turn_id, message) do
            {:ok, interrupted_turn} ->
              if session_id,
                do:
                  Phoenix.PubSub.broadcast(
                    @pubsub,
                    @session_topic_prefix <> session_id,
                    {:turn_completed, session_id, interrupted_turn}
                  )

            {:error, _} ->
              :ok
          end
        end

        socket =
          if session_id do
            turns = Sessions.list_turns(session_id)
            assign(socket, :turns, turns)
          else
            socket
          end

        {:noreply,
         socket
         |> assign(:pending, false)
         |> assign(:pending_turn_id, nil)
         |> assign(:pending_assistant_turn_id, nil)
         |> assign(:pending_task, nil)
         |> assign(:tool_steps, [])}

      _ ->
        {:noreply, socket}
    end
  end

  def handle_info({:llm_timeout, session_id, turn_id}, socket) do
    if socket.assigns.pending_turn_id == turn_id && socket.assigns.pending do
      task = socket.assigns.pending_task

      # Only fire timeout if the task is still alive; if it already completed, its
      # {ref, turn} message is in the mailbox and will clear pending state momentarily.
      if task && Process.alive?(task.pid) do
        Process.demonitor(task.ref, [:flush])
        Task.Supervisor.terminate_child(Contexla.Platform.AgentTaskSupervisor, task.pid)

        assistant_turn_id = socket.assigns.pending_assistant_turn_id
        timeout_msg = "The request timed out. Please try a more specific question."

        if assistant_turn_id do
          case Sessions.interrupt_turn(assistant_turn_id, timeout_msg) do
            {:ok, interrupted_turn} ->
              Phoenix.PubSub.broadcast(
                @pubsub,
                @session_topic_prefix <> session_id,
                {:turn_completed, session_id, interrupted_turn}
              )

            {:error, _} ->
              :ok
          end
        end

        socket =
          if socket.assigns.session && socket.assigns.session.id == session_id do
            turns = Sessions.list_turns(session_id)
            assign(socket, :turns, turns)
          else
            socket
          end

        {:noreply,
         socket
         |> assign(:pending, false)
         |> assign(:pending_turn_id, nil)
         |> assign(:pending_assistant_turn_id, nil)
         |> assign(:pending_task, nil)
         |> assign(:tool_steps, [])}
      else
        {:noreply, socket}
      end
    else
      {:noreply, socket}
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
      <div class="flex h-full min-h-0 flex-col overflow-hidden">
        <.tabs
          id="agent-tabs"
          label="Agent sections"
          class="shrink-0 border-b border-border px-3 py-2"
        >
          <:tab
            label="Conversations"
            icon="hero-chat-bubble-left-right"
            patch={if @session, do: ~p"/agent/#{@session.id}", else: ~p"/agent"}
            selected={@tab == :conversations}
          />
          <:tab
            label="Approvals"
            icon="hero-check-circle"
            patch={
              if @session, do: ~p"/agent/#{@session.id}?tab=approvals", else: ~p"/agent?tab=approvals"
            }
            selected={@tab == :approvals}
            badge={if @pending_approval_count > 0, do: Integer.to_string(@pending_approval_count)}
          />
        </.tabs>
        <.live_component
          :if={@tab == :approvals}
          module={ApprovalsComponent}
          id="agent-approvals"
          current_user_context={@current_user_context}
          pending_approval_count={@pending_approval_count}
        />
        <div :if={@tab == :conversations} class="flex min-h-0 flex-1 overflow-hidden">
          <%!-- Sessions sidebar — hidden on mobile unless toggled, always shown on lg+ --%>
          <aside
            id="sessions-sidebar"
            class={[
              "w-56 shrink-0 flex-col overflow-hidden border-r border-border bg-surface lg:flex",
              if(@show_mobile_sessions, do: "flex", else: "hidden")
            ]}
            aria-label="Conversation sessions"
          >
            <div class="flex shrink-0 items-center justify-between gap-2 border-b border-border px-3 py-3">
              <h2 class="text-xs font-semibold text-text">Sessions</h2>
              <div class="flex items-center gap-1">
                <button
                  phx-click="new_session"
                  class="grid size-6 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface-raised hover:text-primary"
                  aria-label="New session"
                >
                  <.icon name="hero-plus" class="size-3.5" />
                </button>
                <button
                  phx-click="toggle_mobile_sessions"
                  class="grid size-6 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface-raised hover:text-text lg:hidden"
                  aria-label="Close sessions panel"
                >
                  <.icon name="hero-x-mark" class="size-3.5" />
                </button>
              </div>
            </div>
            <div class="flex-1 overflow-y-auto py-1" role="list" aria-label="Sessions">
              <p :if={@sessions == []} class="px-3 py-4 text-xs text-text-muted">
                No sessions yet.
              </p>
              <div :for={s <- @sessions} class="group/row relative" role="listitem">
                <button
                  phx-click="select_session"
                  phx-value-id={s.id}
                  class={[
                    "flex w-full items-center px-3 py-2 pr-8 text-left text-xs transition-colors hover:bg-surface-raised",
                    @session && @session.id == s.id && "bg-primary-subtle text-primary font-medium"
                  ]}
                >
                  <span class="min-w-0 flex-1 truncate">
                    {s.title || "New session"}
                  </span>
                  <span
                    :if={MapSet.member?(@sessions_with_pending, s.id)}
                    class="ml-1.5 size-1.5 shrink-0 rounded-full bg-amber-500"
                    aria-label="pending approval"
                  />
                </button>
                <button
                  phx-click="archive_session"
                  phx-value-id={s.id}
                  class="absolute right-2 top-1/2 -translate-y-1/2 opacity-0 transition-opacity group-hover/row:opacity-100 focus:opacity-100 text-text-muted hover:text-red-500"
                  aria-label={"Archive #{s.title || "session"}"}
                >
                  <.icon name="hero-x-mark" class="size-3" />
                </button>
              </div>
            </div>
          </aside>

          <%!-- Main area --%>
          <div class="flex flex-1 flex-col overflow-hidden">
            <%!-- Mobile sessions toggle bar (hidden on lg+) --%>
            <div class="flex shrink-0 items-center gap-2 border-b border-border px-3 py-2 lg:hidden">
              <button
                phx-click="toggle_mobile_sessions"
                class="flex items-center gap-1.5 rounded-lg px-2.5 py-1.5 text-xs text-text-muted transition-colors hover:bg-surface-raised hover:text-text"
                aria-expanded={to_string(@show_mobile_sessions)}
                aria-controls="sessions-sidebar"
              >
                <.icon name="hero-bars-3" class="size-3.5" /> Sessions
              </button>
            </div>

            <%!-- Active session: always show conversation history regardless of provider --%>
            <div :if={@session} class="flex flex-1 flex-col overflow-hidden">
              <div
                id="agent-messages"
                class="flex-1 overflow-y-auto p-4"
                phx-hook="ScrollBottom"
              >
                <div class="mx-auto max-w-2xl space-y-4">
                  <%= for {turn, idx} <- Enum.with_index(@turns) do %>
                    <.turn turn={turn} />
                    <%= if turn.role == "assistant" && idx > 0 do %>
                      <% prev = Enum.at(@turns, idx - 1) %>
                      <.approval_card
                        :for={req <- approvals_for_turn(@session_approvals, prev.id)}
                        req={req}
                      />
                    <% end %>
                  <% end %>
                  <div :if={@pending} class="flex items-start gap-3">
                    <span class="mt-0.5 grid size-7 shrink-0 place-items-center rounded-lg bg-primary-subtle text-primary">
                      <.icon name="hero-sparkles" class="size-3.5" />
                    </span>
                    <div class="mt-1 min-w-0">
                      <div :if={@tool_steps == []} class="mt-0.5 flex gap-1">
                        <span class="size-1.5 animate-bounce rounded-full bg-text-muted [animation-delay:0ms]" />
                        <span class="size-1.5 animate-bounce rounded-full bg-text-muted [animation-delay:150ms]" />
                        <span class="size-1.5 animate-bounce rounded-full bg-text-muted [animation-delay:300ms]" />
                      </div>
                      <div :if={@tool_steps != []} class="space-y-0.5">
                        <div
                          :for={step <- @tool_steps}
                          class="flex items-center gap-1.5 text-xs text-text-muted"
                        >
                          <.icon name="hero-wrench-screwdriver" class="size-3 shrink-0 text-primary" />
                          <code class="font-mono">{step}</code>
                        </div>
                        <div class="flex gap-1 pt-0.5">
                          <span class="size-1.5 animate-bounce rounded-full bg-text-muted [animation-delay:0ms]" />
                          <span class="size-1.5 animate-bounce rounded-full bg-text-muted [animation-delay:150ms]" />
                          <span class="size-1.5 animate-bounce rounded-full bg-text-muted [animation-delay:300ms]" />
                        </div>
                      </div>
                    </div>
                  </div>
                </div>
              </div>
              <div class="shrink-0 border-t border-border p-3">
                <div class="mx-auto max-w-2xl">
                  <.chat_input :if={@provider} pending={@pending} input={@input} />
                  <div
                    :if={is_nil(@provider)}
                    class="flex items-center gap-2 rounded-xl border border-border bg-surface px-3 py-2.5 text-xs text-text-muted"
                  >
                    <.icon name="hero-cpu-chip" class="size-4 shrink-0" />
                    No AI provider configured — configure one to continue this conversation.
                  </div>
                </div>
              </div>
            </div>

            <%!-- Welcome screen: provider available, no session selected --%>
            <div
              :if={@provider && is_nil(@session)}
              class="flex flex-1 flex-col items-center justify-center gap-4 p-6"
            >
              <span class="grid size-12 place-items-center rounded-2xl bg-primary-subtle text-primary">
                <.icon name="hero-sparkles" class="size-6" />
              </span>
              <div class="text-center">
                <h3 class="text-sm font-semibold text-text">Contexla Agent</h3>
                <p class="mt-1.5 text-xs leading-5 text-text-muted">
                  Ask questions, delegate tasks, and operate your platform by conversation.
                </p>
              </div>
              <div class="w-full max-w-xl">
                <.chat_input pending={@pending} input={@input} />
              </div>
            </div>

            <%!-- No provider, no session: explain what's missing --%>
            <div
              :if={is_nil(@provider) && is_nil(@session)}
              class="flex flex-1 items-center justify-center p-6"
            >
              <div class="max-w-xs text-center">
                <span class="mx-auto grid size-12 place-items-center rounded-2xl border border-border bg-surface-raised text-text-muted">
                  <.icon name="hero-cpu-chip" class="size-6" />
                </span>
                <h3 class="mt-4 text-sm font-semibold text-text">No AI provider configured</h3>
                <p class="mt-2 text-xs leading-5 text-text-muted">
                  Add an intelligence provider to your platform configuration to enable the Agent workspace.
                </p>
              </div>
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :turn, :map, required: true

  defp turn(assigns) do
    ~H"""
    <div class={[
      "flex gap-3",
      @turn.role == "user" && "flex-row-reverse"
    ]}>
      <span class={[
        "mt-0.5 grid size-7 shrink-0 place-items-center rounded-lg text-xs font-semibold",
        @turn.role == "user" && "bg-surface-raised text-text-muted",
        @turn.role == "assistant" && "bg-primary-subtle text-primary"
      ]}>
        <%= if @turn.role == "assistant" do %>
          <.icon name="hero-sparkles" class="size-3.5" />
        <% else %>
          <.icon name="hero-user" class="size-3.5" />
        <% end %>
      </span>
      <div class={[
        "max-w-[80%] whitespace-pre-wrap rounded-xl px-3.5 py-2.5 text-sm leading-6",
        @turn.role == "user" && "bg-primary text-white",
        @turn.role == "assistant" && "bg-surface border border-border text-text"
      ]}>
        {@turn.content}
      </div>
    </div>
    """
  end

  attr :req, :map, required: true

  defp approval_card(assigns) do
    {_kind, outcome_text, outcome_class} = run_outcome(assigns.req)
    assigns = assign(assigns, outcome_text: outcome_text, outcome_class: outcome_class)

    ~H"""
    <div class={[
      "rounded-xl border p-3",
      @req.status == "pending" &&
        "border-amber-200 bg-amber-50 dark:border-amber-800/40 dark:bg-amber-900/10",
      @req.status == "approved" &&
        "border-green-200 bg-green-50/60 dark:border-green-800/40 dark:bg-green-900/10",
      @req.status == "rejected" && "border-border bg-surface"
    ]}>
      <div class="flex items-start justify-between gap-3">
        <div class="min-w-0 flex-1 space-y-0.5">
          <div class="flex items-center gap-1.5">
            <.icon
              name={approval_status_icon(@req.status)}
              class={[
                "size-3.5 shrink-0",
                @req.status == "pending" && "text-amber-600 dark:text-amber-400",
                @req.status == "approved" && "text-green-600 dark:text-green-400",
                @req.status == "rejected" && "text-text-muted"
              ]}
            />
            <span class="text-xs font-medium text-text">
              <span :if={@req.instance}>{@req.instance.name} · </span>
              <code class="font-mono">{@req.operation_id}</code>
            </span>
          </div>
          <div :if={map_size(@req.input) > 0} class="mt-1 pl-5 space-y-0.5">
            <p :for={{key, value} <- Enum.sort(@req.input)} class="text-[11px] text-text-muted">
              <span class="font-medium">{key}:</span>
              {param_display_value(key, value)}
            </p>
          </div>
          <p :if={@outcome_text && @req.status != "pending"} class={@outcome_class}>
            {@outcome_text}
          </p>
        </div>
        <div :if={@req.status == "pending"} class="flex shrink-0 items-center gap-1.5">
          <UIButton.button
            phx-click="reject_inline"
            phx-value-id={@req.id}
            size="sm"
            variant="ghost"
          >
            Reject
          </UIButton.button>
          <UIButton.button
            phx-click="approve_inline"
            phx-value-id={@req.id}
            size="sm"
            variant="primary"
          >
            Approve
          </UIButton.button>
        </div>
      </div>
    </div>
    """
  end

  attr :pending, :boolean, required: true
  attr :input, :string, required: true

  defp chat_input(assigns) do
    ~H"""
    <form phx-submit="send" class="rounded-xl border border-border bg-surface-raised p-2">
      <textarea
        id="agent-input"
        name="content"
        rows="3"
        disabled={@pending}
        placeholder="Ask a question or describe a task..."
        class="block w-full resize-none border-0 bg-transparent px-1.5 py-1 text-sm text-text outline-none placeholder:text-text-muted disabled:cursor-not-allowed disabled:opacity-60"
        phx-hook="CtrlEnterSubmit"
      >{@input}</textarea>
      <div class="mt-1 flex items-center justify-end gap-2">
        <button
          type="submit"
          disabled={@pending}
          class="grid size-8 place-items-center rounded-lg bg-primary text-white transition-opacity disabled:opacity-45"
          aria-label="Send"
        >
          <.icon name="hero-arrow-up" class="size-4" />
        </button>
      </div>
    </form>
    """
  end

  defp build_message_history(turns) do
    # Exclude pending turns from the LLM history — they have no settled content.
    turns
    |> Enum.reject(&(&1.status == "pending"))
    |> Enum.map(fn turn -> %{role: String.to_atom(turn.role), content: turn.content} end)
  end

  defp format_result({:ok, text}) when is_binary(text), do: text

  defp format_result({:pending_approval, _request_id}) do
    "I've submitted a request for human approval. " <>
      "An approval card will appear below — approve or reject it to continue."
  end

  defp format_result({:error, reason}), do: "I encountered an error: #{format_error(reason)}"

  defp format_error({:api_error, _status, _msg}), do: "Provider request failed."
  defp format_error({:request_failed, _reason}), do: "Provider request failed."
  defp format_error(:provider_timeout), do: "The provider did not respond in time."

  defp format_error(:model_unavailable),
    do: "The selected model is unavailable from this provider."

  defp format_error(:api_key_not_configured), do: "API key not configured."

  defp format_error({:credential_resolution_failed, _reason}),
    do: "Provider credentials are unavailable."

  defp format_error({:ollama_not_running, _}), do: "Ollama is not running."
  defp format_error({:invalid_response, _}), do: "Provider returned an invalid response."
  defp format_error(:no_provider), do: "No AI provider is configured."
  defp format_error(:max_turns), do: "The request took too many steps."
  defp format_error(_other), do: "Unexpected error."

  defp format_task_error(:killed), do: "The request was interrupted."
  defp format_task_error(:timeout), do: "The request timed out."
  defp format_task_error(_reason), do: "Unexpected error."

  defp approval_status_icon("approved"), do: "hero-check"
  defp approval_status_icon("rejected"), do: "hero-x-mark"
  defp approval_status_icon(_), do: "hero-clock"

  defp human_note("requester_not_found"), do: "requester no longer exists"
  defp human_note("requester_deactivated"), do: "requester has been deactivated"
  defp human_note("execution_failed"), do: "execution failed"
  defp human_note("application_version_changed"), do: "the Application version changed"

  defp human_note("approval_version_unrecorded"),
    do: "the request has no recorded Application version"

  defp human_note(note) when is_binary(note), do: note
  defp human_note(_), do: "unknown outcome"

  defp run_outcome(%{status: "approved", operation_run: %{status: :succeeded}}) do
    {:ok, "Executed", "pl-5 text-[11px] text-green-700 dark:text-green-400"}
  end

  defp run_outcome(%{status: "approved", operation_run: %{status: :failed}}) do
    {:error, "Execution failed", "pl-5 text-[11px] text-red-700 dark:text-red-400"}
  end

  defp run_outcome(%{status: "approved", operation_run: %{status: :running}}) do
    {:running, "Running…", "pl-5 text-[11px] text-text-muted"}
  end

  defp run_outcome(%{status: "approved", execution_note: note}) when not is_nil(note) do
    {:skipped, human_note(note), "pl-5 text-[11px] text-amber-700 dark:text-amber-400"}
  end

  defp run_outcome(%{status: "approved"}) do
    {:dispatched, "Approved", "pl-5 text-[11px] text-text-muted"}
  end

  defp run_outcome(%{status: "rejected"}) do
    {:rejected, "Rejected", "pl-5 text-[11px] text-text-muted"}
  end

  defp run_outcome(_), do: {:pending, nil, ""}

  defp approval_continuation(%{operation_id: op_id, operation_run: %{status: :succeeded}}) do
    "Operation `#{op_id}` was approved and executed successfully. Continue with any remaining work."
  end

  defp approval_continuation(%{operation_id: op_id, operation_run: %{status: :failed}}) do
    "Operation `#{op_id}` was approved, but the execution failed. Check the Activity page for details. Continue with any remaining work."
  end

  defp approval_continuation(%{operation_id: op_id, operation_run: %{status: :running}}) do
    "Operation `#{op_id}` was approved and is now running."
  end

  defp approval_continuation(%{operation_id: op_id, execution_note: note})
       when not is_nil(note) do
    "Operation `#{op_id}` was approved, but could not be executed: #{human_note(note)}."
  end

  defp approval_continuation(%{operation_id: op_id}), do: "Operation `#{op_id}` was approved."

  # Conservative allowlist: only structural/metadata fields whose values cannot
  # plausibly contain credentials, tokens, signed URLs, or personal data.
  @safe_param_names ~w[count format id interval kind limit method mode name operation queue role scope size table type]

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

  defp require_session_match(%{agent_session_id: req_sid}, session_id) do
    if session_id && req_sid == session_id, do: :ok, else: {:error, :wrong_session}
  end

  # continuation_turn is the outcome turn appended before this call. Its ID is used as
  # turn_id so that any subsequent approval requests raised during continuation are
  # correlated with this turn and their cards appear after the continuation response.
  defp maybe_continue_after_approve(socket, turns, continuation_turn, excluded_op_id) do
    provider = socket.assigns.provider
    session = socket.assigns.session

    if is_nil(provider) || is_nil(session) || socket.assigns.pending do
      socket
    else
      session_id = session.id
      ctx = socket.assigns.current_user_context
      lv_pid = self()
      history = build_message_history(turns)
      turn_id = continuation_turn.id

      excluded_alias = Tools.to_alias(excluded_op_id)

      restricted_tools =
        ctx
        |> Tools.specs()
        |> Enum.map(& &1.name)
        |> Enum.reject(&(&1 == excluded_alias))

      case Sessions.begin_turn(session_id, "assistant") do
        {:error, _} ->
          socket

        {:ok, assistant_turn} ->
          assistant_turn_id = assistant_turn.id

          task =
            Task.Supervisor.async_nolink(
              Contexla.Platform.AgentTaskSupervisor,
              fn ->
                try do
                  result =
                    Runner.run(history,
                      ctx: ctx,
                      tools: restricted_tools,
                      provider_key: session.provider_key,
                      model: session.model,
                      on_tool_call: fn name, _input ->
                        send(lv_pid, {:agent_tool_step, session_id, assistant_turn_id, name})
                      end,
                      max_turns: 6,
                      session_id: session_id,
                      turn_id: turn_id
                    )

                  text = format_result(result)

                  case Sessions.complete_turn(assistant_turn_id, text) do
                    {:ok, completed_turn} ->
                      Phoenix.PubSub.broadcast(
                        @pubsub,
                        @session_topic_prefix <> session_id,
                        {:turn_completed, session_id, completed_turn}
                      )

                      completed_turn

                    {:error, _} ->
                      nil
                  end
                rescue
                  e ->
                    Logger.error(
                      "Agent continuation failed for turn #{assistant_turn_id}: #{inspect(e.__struct__)}"
                    )

                    case Sessions.interrupt_turn(
                           assistant_turn_id,
                           "An unexpected error occurred. Please try again."
                         ) do
                      {:ok, interrupted_turn} ->
                        Phoenix.PubSub.broadcast(
                          @pubsub,
                          @session_topic_prefix <> session_id,
                          {:turn_completed, session_id, interrupted_turn}
                        )

                      _ ->
                        :ok
                    end

                    reraise e, __STACKTRACE__
                end
              end
            )

          Process.send_after(
            self(),
            {:llm_timeout, session_id, assistant_turn_id},
            @llm_timeout_ms
          )

          socket
          |> assign(:pending, true)
          |> assign(:pending_turn_id, assistant_turn_id)
          |> assign(:pending_assistant_turn_id, assistant_turn_id)
          |> assign(:pending_task, task)
          |> assign(:tool_steps, [])
      end
    end
  end

  defp reload_approvals(socket) do
    ctx = socket.assigns.current_user_context
    session_id = socket.assigns.session && socket.assigns.session.id

    session_approvals =
      if session_id,
        do:
          Approvals.list_for_session(ctx, session_id)
          |> Repo.preload([:instance, :operation_run]),
        else: []

    all_pending = Approvals.list_pending(ctx)

    sessions_with_pending =
      all_pending
      |> Enum.map(& &1.agent_session_id)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    socket
    |> assign(:session_approvals, session_approvals)
    |> assign(:pending_approval_count, length(all_pending))
    |> assign(:sessions_with_pending, sessions_with_pending)
  end

  defp approvals_for_turn(session_approvals, turn_id) do
    Enum.filter(session_approvals, &(&1.turn_id == turn_id))
  end

  defp update_session_in_list(sessions, session) do
    if Enum.any?(sessions, &(&1.id == session.id)) do
      Enum.map(sessions, fn s -> if s.id == session.id, do: session, else: s end)
    else
      [session | sessions]
    end
  end
end

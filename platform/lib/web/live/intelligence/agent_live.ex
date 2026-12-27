defmodule Contexla.Platform.Web.Intelligence.AgentLive do
  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.Intelligence
  alias Contexla.Platform.Intelligence.{Runner, Sessions}

  @impl true
  def mount(_params, _session, socket) do
    ctx = socket.assigns.current_user_context

    {:ok,
     socket
     |> assign(:page_title, "Agent")
     |> assign(:breadcrumbs, [%{label: "Agent", href: nil}])
     |> assign(:sessions, Sessions.list_sessions(ctx))
     |> assign(:session, nil)
     |> assign(:turns, [])
     |> assign(:input, "")
     |> assign(:pending, false)
     |> assign(:tool_steps, [])
     |> assign(:provider, Intelligence.default_provider())}
  end

  @impl true
  def handle_params(%{"session_id" => session_id}, _uri, socket) do
    ctx = socket.assigns.current_user_context

    case Sessions.get_session(ctx, session_id) do
      {:ok, session} ->
        turns = Sessions.list_turns(session.id)
        {:noreply, socket |> assign(:session, session) |> assign(:turns, turns)}

      {:error, :not_found} ->
        {:noreply, push_navigate(socket, to: ~p"/agent")}
    end
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, socket |> assign(:session, nil) |> assign(:turns, [])}
  end

  @impl true
  def handle_event("select_session", %{"id" => id}, socket) do
    {:noreply, push_patch(socket, to: ~p"/agent/#{id}")}
  end

  def handle_event("new_session", _params, socket) do
    {:noreply, push_patch(socket, to: ~p"/agent")}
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

  def handle_event("send", %{"content" => content}, socket)
      when content == "" or content == "\n" do
    {:noreply, socket}
  end

  def handle_event("send", %{"content" => content}, socket) do
    ctx = socket.assigns.current_user_context
    provider = socket.assigns.provider

    if is_nil(provider) do
      {:noreply, put_flash(socket, :error, "No AI provider configured.")}
    else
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

      {:ok, user_turn} = Sessions.append_turn(session.id, "user", content)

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

      lv_pid = self()
      history = build_message_history(turns)

      on_tool_call = fn name, _input ->
        send(lv_pid, {:agent_tool_step, session.id, name})
      end

      Task.start(fn ->
        result =
          Runner.run(history,
            ctx: ctx,
            tools: :all,
            provider_key: session.provider_key,
            model: session.model,
            on_tool_call: on_tool_call,
            max_turns: 6
          )

        send(lv_pid, {:llm_response, session.id, result})
      end)

      Process.send_after(self(), {:llm_timeout, session.id}, 360_000)

      {:noreply,
       socket
       |> assign(:session, session)
       |> assign(:sessions, sessions)
       |> assign(:turns, turns)
       |> assign(:tool_steps, [])
       |> assign(:input, "")
       |> assign(:pending, true)
       |> push_event("scroll_bottom", %{})}
    end
  end

  @impl true
  def handle_info({:agent_tool_step, session_id, name}, socket) do
    if socket.assigns.session && socket.assigns.session.id == session_id do
      steps = socket.assigns.tool_steps ++ [name]
      {:noreply, assign(socket, :tool_steps, steps)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:llm_timeout, session_id}, socket) do
    if socket.assigns.session && socket.assigns.session.id == session_id &&
         socket.assigns.pending do
      {:ok, turn} =
        Sessions.append_turn(
          session_id,
          "assistant",
          "The request timed out. Please try a more specific question."
        )

      {:noreply,
       socket
       |> assign(:turns, socket.assigns.turns ++ [turn])
       |> assign(:tool_steps, [])
       |> assign(:pending, false)}
    else
      {:noreply, socket}
    end
  end

  def handle_info({:llm_response, session_id, result}, socket) do
    if socket.assigns.session && socket.assigns.session.id == session_id do
      text =
        case result do
          {:ok, text} when is_binary(text) -> text
          {:error, reason} -> "I encountered an error: #{format_error(reason)}"
        end

      {:ok, turn} = Sessions.append_turn(session_id, "assistant", text)
      turns = socket.assigns.turns ++ [turn]

      {:noreply,
       socket
       |> assign(:turns, turns)
       |> assign(:tool_steps, [])
       |> assign(:pending, false)
       |> push_event("scroll_bottom", %{})}
    else
      {:noreply, assign(socket, :pending, false)}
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
      <div class="flex h-full overflow-hidden">
        <%!-- Sessions sidebar --%>
        <aside class="hidden w-56 shrink-0 flex-col overflow-hidden border-r border-border bg-surface lg:flex">
          <div class="flex shrink-0 items-center justify-between gap-2 border-b border-border px-3 py-3">
            <h2 class="text-xs font-semibold text-text">Sessions</h2>
            <button
              phx-click="new_session"
              class="grid size-6 place-items-center rounded-lg text-text-muted transition-colors hover:bg-surface-raised hover:text-primary"
              title="New session"
            >
              <.icon name="hero-plus" class="size-3.5" />
            </button>
          </div>
          <div class="flex-1 overflow-y-auto py-1">
            <p :if={@sessions == []} class="px-3 py-4 text-xs text-text-muted">
              No sessions yet.
            </p>
            <div :for={s <- @sessions}>
              <button
                phx-click="select_session"
                phx-value-id={s.id}
                class={[
                  "group flex w-full items-center gap-2 px-3 py-2 text-left text-xs transition-colors hover:bg-surface-raised",
                  @session && @session.id == s.id && "bg-primary-subtle text-primary font-medium"
                ]}
              >
                <span class="min-w-0 flex-1 truncate">
                  {s.title || "New session"}
                </span>
                <button
                  phx-click="archive_session"
                  phx-value-id={s.id}
                  class="hidden shrink-0 text-text-muted hover:text-red-500 group-hover:block"
                  title="Archive"
                  onclick="event.stopPropagation()"
                >
                  <.icon name="hero-x-mark" class="size-3" />
                </button>
              </button>
            </div>
          </div>
        </aside>

        <%!-- Main chat area --%>
        <div class="flex flex-1 flex-col overflow-hidden">
          <%!-- No provider --%>
          <div :if={is_nil(@provider)} class="flex flex-1 items-center justify-center p-6">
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

          <%!-- Welcome / no session --%>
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

          <%!-- Active session --%>
          <div :if={@provider && @session} class="flex flex-1 flex-col overflow-hidden">
            <div
              id="agent-messages"
              class="flex-1 overflow-y-auto p-4"
              phx-hook="ScrollBottom"
            >
              <div class="mx-auto max-w-2xl space-y-4">
                <.turn :for={turn <- @turns} turn={turn} />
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
                <.chat_input pending={@pending} input={@input} />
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
    Enum.map(turns, fn turn ->
      %{role: String.to_atom(turn.role), content: turn.content}
    end)
  end

  defp format_error({:api_error, status, msg}), do: "API error #{status}: #{msg}"
  defp format_error({:request_failed, reason}), do: "Request failed: #{inspect(reason)}"
  defp format_error(:api_key_not_configured), do: "API key not configured."
  defp format_error(other), do: inspect(other)

  defp update_session_in_list(sessions, session) do
    if Enum.any?(sessions, &(&1.id == session.id)) do
      Enum.map(sessions, fn s -> if s.id == session.id, do: session, else: s end)
    else
      [session | sessions]
    end
  end
end

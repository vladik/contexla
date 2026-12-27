defmodule Contexla.Platform.Web.Intelligence.AiPanelComponent do
  @moduledoc """
  Interactive AI assistant LiveComponent for the agent workspace panel.

  Renders inside the sparkles panel (always mounted). Knows the current page and
  instance from layout assigns. Full tool calling — the user can ask questions and
  invoke operations without leaving the page they are on.
  """

  use Contexla.Platform.Web, :live_component

  alias Contexla.Platform.Intelligence.Runner

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(:messages, [])
     |> assign(:input, "")
     |> assign(:pending, false)}
  end

  @impl true
  def update(assigns, socket) do
    {:ok, assign(socket, assigns)}
  end

  @impl true
  def handle_event("send", %{"content" => content}, socket)
      when content == "" or content == "\n" do
    {:noreply, socket}
  end

  def handle_event("send", %{"content" => content}, socket) do
    ctx = socket.assigns.current_user_context
    instance = current_instance(socket.assigns.instances, socket.assigns.current_path)

    user_msg = %{role: :user, content: content}
    messages = socket.assigns.messages ++ [user_msg]

    socket =
      start_async(socket, :chat, fn ->
        Runner.run(messages,
          ctx: ctx,
          tools: :all,
          context: %{instance: instance}
        )
      end)

    {:noreply,
     socket
     |> assign(:messages, messages)
     |> assign(:input, "")
     |> assign(:pending, true)}
  end

  def handle_event("clear", _params, socket) do
    {:noreply,
     socket
     |> assign(:messages, [])
     |> assign(:pending, false)}
  end

  @impl true
  def handle_async(:chat, {:ok, {:ok, text}}, socket) do
    messages = socket.assigns.messages ++ [%{role: :assistant, content: text}]

    {:noreply,
     socket
     |> assign(:messages, messages)
     |> assign(:pending, false)
     |> push_event("panel_scroll_bottom", %{})}
  end

  def handle_async(:chat, {:ok, {:error, reason}}, socket) do
    text = format_error(reason)
    messages = socket.assigns.messages ++ [%{role: :assistant, content: text}]
    {:noreply, socket |> assign(:messages, messages) |> assign(:pending, false)}
  end

  def handle_async(:chat, {:exit, _}, socket) do
    {:noreply, assign(socket, :pending, false)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="flex min-h-0 flex-1 flex-col" id={"ai-panel-#{@id}"}>
      <%!-- Welcome state --%>
      <div
        :if={@messages == [] && !@pending}
        class="flex flex-1 items-center justify-center p-6 text-center"
      >
        <div class="max-w-56">
          <p class="text-xs leading-5 text-text-muted">
            Ask questions, run operations, or get help with what you're working on.
          </p>
        </div>
      </div>

      <%!-- Messages --%>
      <div
        :if={@messages != [] || @pending}
        id={"panel-messages-#{@id}"}
        class="flex-1 overflow-y-auto px-3 py-3"
        phx-hook="PanelScrollBottom"
      >
        <div class="space-y-3">
          <.panel_message :for={msg <- @messages} message={msg} />
          <div :if={@pending} class="flex items-start gap-2">
            <span class="mt-0.5 grid size-5 shrink-0 place-items-center rounded-md bg-primary-subtle text-primary">
              <.icon name="hero-sparkles" class="size-3" />
            </span>
            <div class="mt-1 flex gap-1">
              <span class="size-1 animate-bounce rounded-full bg-text-muted [animation-delay:0ms]" />
              <span class="size-1 animate-bounce rounded-full bg-text-muted [animation-delay:150ms]" />
              <span class="size-1 animate-bounce rounded-full bg-text-muted [animation-delay:300ms]" />
            </div>
          </div>
        </div>
      </div>

      <%!-- Input --%>
      <div class="shrink-0 border-t border-border p-3">
        <form phx-submit="send" phx-target={@myself} class="flex items-end gap-2">
          <textarea
            name="content"
            rows="2"
            disabled={@pending}
            placeholder="Ask a question..."
            class="min-h-0 flex-1 resize-none rounded-lg border border-border bg-surface px-2.5 py-2 text-xs text-text outline-none placeholder:text-text-muted focus:border-primary disabled:cursor-not-allowed disabled:opacity-60"
            phx-hook="PanelCtrlEnter"
            id={"panel-input-#{@id}"}
            phx-target={@myself}
          >{@input}</textarea>
          <button
            type="submit"
            disabled={@pending}
            class="grid size-7 shrink-0 place-items-center rounded-lg bg-primary text-white transition-opacity disabled:opacity-45"
          >
            <.icon name="hero-arrow-up" class="size-3.5" />
          </button>
        </form>
        <div :if={@messages != []} class="mt-1.5 flex justify-end">
          <button
            phx-click="clear"
            phx-target={@myself}
            class="text-[10px] text-text-muted hover:text-text"
          >
            Clear
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr :message, :map, required: true

  defp panel_message(assigns) do
    ~H"""
    <div class={["flex gap-2", @message.role == :user && "flex-row-reverse"]}>
      <span class={[
        "mt-0.5 grid size-5 shrink-0 place-items-center rounded-md text-[9px] font-semibold",
        @message.role == :user && "bg-surface-raised text-text-muted",
        @message.role == :assistant && "bg-primary-subtle text-primary"
      ]}>
        <%= if @message.role == :assistant do %>
          <.icon name="hero-sparkles" class="size-3" />
        <% else %>
          <.icon name="hero-user" class="size-3" />
        <% end %>
      </span>
      <div class={[
        "max-w-[85%] whitespace-pre-wrap rounded-lg px-2.5 py-1.5 text-xs leading-5",
        @message.role == :user && "bg-primary text-white",
        @message.role == :assistant && "bg-surface-raised text-text"
      ]}>
        {@message.content}
      </div>
    </div>
    """
  end

  defp current_instance(instances, current_path) do
    Enum.find(instances, fn inst ->
      String.starts_with?(current_path, "/applications/#{inst.id}")
    end)
  end

  defp format_error(:no_provider), do: "No AI provider is configured."
  defp format_error(:max_turns), do: "I hit the turn limit. Try a more specific request."
  defp format_error({:api_error, _status, msg}), do: "API error: #{msg}"
  defp format_error(_), do: "Something went wrong. Please try again."
end

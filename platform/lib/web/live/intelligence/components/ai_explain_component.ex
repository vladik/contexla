defmodule Contexla.Platform.Web.Intelligence.AiExplainComponent do
  @moduledoc """
  Inline AI explain button for failed operation runs.

  Renders a small "Explain" button next to any failed run. On click, calls
  Intelligence.Runner with the run's error context and shows the result inline.
  No navigation required — the explanation appears in place.

  Usage:
      <.live_component
        module={AiExplainComponent}
        id={"explain-\#{run.id}"}
        run={run}
        ctx={@current_user_context}
      />
  """

  use Contexla.Platform.Web, :live_component

  alias Contexla.Platform.Intelligence.Runner

  @impl true
  def mount(socket) do
    {:ok, socket |> assign(:state, :idle) |> assign(:explanation, nil)}
  end

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)

    socket =
      if Map.get(assigns, :preloaded) && socket.assigns.state == :idle do
        socket |> assign(:state, :done) |> assign(:explanation, assigns.preloaded)
      else
        socket
      end

    {:ok, socket}
  end

  @impl true
  def handle_event("explain", _params, socket) do
    run = socket.assigns.run
    ctx = socket.assigns.ctx

    messages = [
      %{
        role: :user,
        content: build_prompt(run)
      }
    ]

    system = """
    You are an expert at diagnosing issues in content automation and integration pipelines.
    Explain what went wrong in this operation run in 2-4 sentences. Be specific about the cause.
    If you can suggest a concrete fix, include it briefly.
    Write in plain language, not technical jargon.
    """

    socket =
      start_async(socket, :explain, fn ->
        Runner.run(messages, ctx: ctx, tools: :none, system: system)
      end)

    {:noreply, assign(socket, :state, :loading)}
  end

  @impl true
  def handle_async(:explain, {:ok, {:ok, text}}, socket) do
    {:noreply, socket |> assign(:state, :done) |> assign(:explanation, text)}
  end

  def handle_async(:explain, {:ok, {:error, _}}, socket) do
    {:noreply,
     socket
     |> assign(:state, :done)
     |> assign(
       :explanation,
       "Could not generate an explanation. Check that an AI provider is configured."
     )}
  end

  def handle_async(:explain, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:state, :idle)
     |> assign(:explanation, nil)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mt-1.5">
      <button
        :if={@state == :idle}
        phx-click="explain"
        phx-target={@myself}
        class="inline-flex items-center gap-1 text-xs text-primary hover:underline"
      >
        <.icon name="hero-sparkles" class="size-3" /> Explain
      </button>

      <span :if={@state == :loading} class="inline-flex items-center gap-1 text-xs text-text-muted">
        <.icon name="hero-sparkles" class="size-3 animate-pulse text-primary" /> Analyzing...
      </span>

      <div
        :if={@state == :done && @explanation}
        class="rounded-lg bg-primary-subtle/40 px-3 py-2 text-xs leading-5 text-text"
      >
        <span class="mr-1 inline-flex size-3.5 items-center justify-center">
          <.icon name="hero-sparkles" class="size-3 text-primary" />
        </span>{@explanation}
      </div>
    </div>
    """
  end

  defp build_prompt(run) do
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
end

defmodule Contexla.Platform.Web.Intelligence.AiPanelLive do
  @moduledoc """
  Child LiveView for the AI assistant panel embedded in the layout via live_render.

  Rendered via `Phoenix.LiveView.live_render/3` from agent_workspace in layouts.ex,
  which is the only way to have a stateful LiveComponent in the root layout.
  Delegates all UI to AiPanelComponent.
  """

  use Contexla.Platform.Web, :live_view

  alias Contexla.Platform.{Identity, Applications}
  alias Contexla.Platform.Identity.UserContext

  @impl true
  def mount(_params, session, socket) do
    socket =
      Phoenix.Component.assign_new(socket, :current_user_context, fn ->
        {user, _} =
          if user_token = session["user_token"] do
            Identity.get_user_by_session_token(user_token)
          end || {nil, nil}

        UserContext.for_user(user)
      end)

    ctx = socket.assigns.current_user_context

    instances =
      if ctx && ctx.user do
        Applications.list_navigation_instances(ctx)
      else
        []
      end

    current_path = session["current_path"] || "/"

    {:ok,
     assign(socket,
       current_path: current_path,
       instances: instances
     ), layout: false}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.live_component
      module={Contexla.Platform.Web.Intelligence.AiPanelComponent}
      id="ai-panel-component"
      current_user_context={@current_user_context}
      current_path={@current_path}
      instances={@instances}
      context={agent_context(@current_path, @instances)}
    />
    """
  end

  defp agent_context(current_path, instances) do
    case Enum.find(instances, fn inst ->
           String.starts_with?(current_path, "/applications/#{inst.id}")
         end) do
      nil ->
        %{
          level: "Platform",
          title: "Platform",
          area: "Platform overview",
          icon: "hero-squares-2x2"
        }

      instance ->
        %{
          level: "Application Instance",
          title: instance.name,
          area: "Application",
          icon: instance.icon
        }
    end
  end
end

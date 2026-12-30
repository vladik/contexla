defmodule Contexla.Platform.Web.SurfaceContainerLive do
  @moduledoc false
  use Contexla.Platform.Web, :live_view

  on_mount {Contexla.Platform.Web.UserAuth, :require_authenticated}
  on_mount {Contexla.Platform.Web.UserAuth, :assign_surface_navigation}

  @impl true
  def mount(_params, session, socket) do
    module = String.to_existing_atom(session["surface_module_name"])
    surface_session = session["surface_session"] || %{}
    instance_name = session["instance_name"] || ""

    {:ok,
     socket
     |> assign(:surface_module, module)
     |> assign(:surface_session, surface_session)
     |> assign(:page_title, instance_name)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <%= live_render(@socket, @surface_module, id: "surface", session: @surface_session) %>
    """
  end
end

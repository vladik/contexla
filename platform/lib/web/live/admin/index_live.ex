defmodule Contexla.Platform.Web.Admin.IndexLive do
  use Contexla.Platform.Web, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, push_navigate(socket, to: "/admin/users")}
  end
end

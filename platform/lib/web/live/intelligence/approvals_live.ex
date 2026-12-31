defmodule Contexla.Platform.Web.Intelligence.ApprovalsLive do
  use Contexla.Platform.Web, :live_view

  @impl true
  def mount(_params, _session, socket) do
    {:ok, push_navigate(socket, to: ~p"/agent")}
  end
end

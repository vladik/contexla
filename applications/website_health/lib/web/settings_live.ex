defmodule Contexla.Applications.WebsiteHealth.Web.SettingsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.Instance

  @impl true
  def mount(_params, %{"instance" => data} = session, socket) do
    instance = Instance.from_session!(data)
    monitor_id = get_in(session, ["surface_params", "monitor_id"])

    target =
      if monitor_id do
        "/applications/#{instance.id}/monitor?monitor_id=#{monitor_id}&tab=settings"
      else
        "/applications/#{instance.id}"
      end

    {:ok, push_navigate(socket, to: target)}
  end

  @impl true
  def render(assigns), do: ~H|<div />|
end

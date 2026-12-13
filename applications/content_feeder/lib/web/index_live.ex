defmodule Contexla.Applications.ContentFeeder.Web.IndexLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.ContentFeeder.Sources

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    sources = Sources.list_sources(instance.id)
    recent_runs = Sources.recent_runs(instance.id, limit: 5)

    Runtime.subscribe("content_feeder:#{instance.id}")

    {:ok, assign(socket, instance: instance, sources: sources, recent_runs: recent_runs)}
  end

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    sources = Sources.list_sources(socket.assigns.instance.id)
    recent_runs = Sources.recent_runs(socket.assigns.instance.id, limit: 5)
    {:noreply, assign(socket, sources: sources, recent_runs: recent_runs)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame id="application-overview" icon="hero-arrow-down-tray" title={@instance.name} subtitle={@instance.config["purpose"]} flash={assigns[:flash]}>
      <:actions>
        <a href={"/applications/#{@instance.id}/settings"} class="grid size-8 place-items-center text-text-muted hover:text-text" aria-label="Settings">
          <.icon name="hero-cog-6-tooth" class="size-4" />
        </a>
      </:actions>
      <:navigation>
        <.tabs id="application-navigation">
          <:tab label="Overview" icon="hero-home" navigate={"/applications/#{@instance.id}"} selected />
          <:tab label="Sources" icon="hero-rss" navigate={"/applications/#{@instance.id}/sources"} />
        </.tabs>
      </:navigation>
      <div class="grid gap-4 sm:grid-cols-3">
        <.stat label="Sources" value={length(@sources)} />
        <.stat label="Active" value={Enum.count(@sources, &(&1.status == :active))} />
        <.stat label="Recent runs" value={length(@recent_runs)} />
      </div>
      <%= if Enum.empty?(@sources) do %>
        <div class="mt-6">
          <.empty_state
            title="No sources configured"
            description="Go to Sources to add your first content source."
          />
        </div>
      <% else %>
        <div class="mt-6 space-y-2">
          <h2 class="text-sm font-medium text-text-muted">Recent runs</h2>
          <%= if Enum.empty?(@recent_runs) do %>
            <p class="text-sm text-text-muted">No runs yet. Fetch a source to get started.</p>
          <% else %>
            <div class="divide-y divide-border text-sm">
              <%= for run <- @recent_runs do %>
                <div class="py-2 flex items-center justify-between">
                  <div>
                    <span class="font-medium"><%= run.source && run.source.name || "—" %></span>
                    <span class="text-text-muted ml-2"><%= run.entries_new %> new · <%= run.entries_skipped %> skipped</span>
                  </div>
                  <span class={"text-xs px-1.5 py-0.5 rounded #{run_badge_class(run.status)}"}><%= run.status %></span>
                </div>
              <% end %>
            </div>
          <% end %>
        </div>
      <% end %>
    </.application_frame>
    """
  end

  defp run_badge_class(:succeeded), do: "text-green-700 bg-green-50"
  defp run_badge_class(:failed), do: "text-red-700 bg-red-50"
  defp run_badge_class(_), do: "text-text-muted bg-surface-raised"
end

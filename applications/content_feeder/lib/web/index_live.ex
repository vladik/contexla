defmodule Contexla.Applications.ContentFeeder.Web.IndexLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.ContentFeeder.Feeds

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    feeds = Feeds.list_feeds(instance.id)
    recent_runs = Feeds.recent_runs(instance.id, limit: 5)

    Runtime.subscribe("content_feeder:#{instance.id}")

    {:ok,
     assign(socket,
       instance: instance,
       breadcrumbs: [
         %{label: "Applications", href: "/applications"},
         %{label: instance.name, href: nil}
       ],
       feeds: feeds,
       recent_runs: recent_runs
     )}
  end

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    feeds = Feeds.list_feeds(socket.assigns.instance.id)
    recent_runs = Feeds.recent_runs(socket.assigns.instance.id, limit: 5)
    {:noreply, assign(socket, feeds: feeds, recent_runs: recent_runs)}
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
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} />
          <:tab label="Feeds" icon="hero-rss" navigate={"/applications/#{@instance.id}/feeds"} />
        </.tabs>
      </:navigation>
      <div class="grid gap-4 sm:grid-cols-3">
        <.stat label="Feeds" value={length(@feeds)} />
        <.stat label="Active" value={Enum.count(@feeds, &(&1.status == :active))} />
        <.stat label="Recent runs" value={length(@recent_runs)} />
      </div>
      <%= if Enum.empty?(@feeds) do %>
        <div class="mt-6">
          <.empty_state
            title="No feeds configured"
            description="Go to Feeds to add your first content feed."
          />
        </div>
      <% else %>
        <div class="mt-6 space-y-2">
          <h2 class="text-sm font-medium text-text-muted">Recent runs</h2>
          <%= if Enum.empty?(@recent_runs) do %>
            <p class="text-sm text-text-muted">No runs yet. Fetch a feed to get started.</p>
          <% else %>
            <div class="divide-y divide-border text-sm">
              <%= for run <- @recent_runs do %>
                <.link
                  navigate={"/applications/#{@instance.id}/runs?run_id=#{run.id}"}
                  class="py-2 flex items-center justify-between hover:bg-surface-raised px-1 -mx-1 rounded"
                >
                  <div>
                    <span class="font-medium"><%= run.feed && run.feed.name || "—" %></span>
                    <span class="text-text-muted ml-2"><%= run.entries_new %> new · <%= run.entries_skipped %> skipped</span>
                  </div>
                  <span class={"text-xs px-1.5 py-0.5 rounded #{run_badge_class(run.status)}"}><%= run.status %></span>
                </.link>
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

defmodule Contexla.Applications.ContentFeeder.Web.FeedsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.Instance
  alias Contexla.Applications.ContentFeeder.{Feeds, Workers.FetchWorker}

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    feeds = Feeds.list_feeds(instance.id)

    {:ok,
     assign(socket,
       instance: instance,
       feeds: feeds,
       selected_feed: nil,
       items: [],
       runs: [],
       show_form: false,
       form: build_form()
     )}
  end

  @impl true
  def handle_event("new", _, socket),
    do: {:noreply, assign(socket, show_form: true, form: build_form())}

  def handle_event("cancel", _, socket),
    do: {:noreply, assign(socket, show_form: false)}

  def handle_event("validate", %{"feed" => params}, socket),
    do: {:noreply, assign(socket, :form, to_form(params, as: :feed))}

  def handle_event("save", %{"feed" => params}, socket) do
    instance = socket.assigns.instance

    case Feeds.create_feed(instance.id, params) do
      {:ok, _feed} ->
        feeds = Feeds.list_feeds(instance.id)
        {:noreply, assign(socket, feeds: feeds, show_form: false)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :feed))}
    end
  end

  def handle_event("select", %{"id" => id}, socket) do
    feed = Enum.find(socket.assigns.feeds, &(&1.id == id))
    items = if feed, do: Feeds.list_items(feed.id, limit: 20), else: []
    runs = if feed, do: Feeds.list_runs(feed.id, limit: 10), else: []
    {:noreply, assign(socket, selected_feed: feed, items: items, runs: runs, show_form: false)}
  end

  def handle_event("fetch", %{"id" => feed_id}, socket) do
    instance = socket.assigns.instance
    feed = Feeds.get_feed!(feed_id)
    FetchWorker.enqueue(feed, instance.id, instance.actor_id)

    {:noreply,
     socket
     |> put_flash(:info, "Fetch queued for \"#{feed.name}\".")
     |> assign(:selected_feed, feed)}
  end

  def handle_event("pause", %{"id" => feed_id}, socket) do
    feed_id |> Feeds.get_feed!() |> Feeds.pause_feed()
    feeds = Feeds.list_feeds(socket.assigns.instance.id)
    selected = Enum.find(feeds, &(&1.id == feed_id))
    {:noreply, assign(socket, feeds: feeds, selected_feed: selected)}
  end

  def handle_event("resume", %{"id" => feed_id}, socket) do
    feed_id |> Feeds.get_feed!() |> Feeds.resume_feed()
    feeds = Feeds.list_feeds(socket.assigns.instance.id)
    selected = Enum.find(feeds, &(&1.id == feed_id))
    {:noreply, assign(socket, feeds: feeds, selected_feed: selected)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame id="application-feeds" icon="hero-arrow-down-tray" title={@instance.name} subtitle="Feeds" flash={assigns[:flash]}>
      <:actions>
        <button phx-click="new" class="grid size-8 place-items-center text-text-muted hover:text-text" aria-label="Add feed">
          <.icon name="hero-plus" class="size-4" />
        </button>
      </:actions>
      <:navigation>
        <.tabs id="application-navigation">
          <:tab label="Overview" icon="hero-home" navigate={"/applications/#{@instance.id}"} />
          <:tab label="Feeds" icon="hero-rss" navigate={"/applications/#{@instance.id}/feeds"} selected />
        </.tabs>
      </:navigation>

      <%= if @show_form do %>
        <.panel title="Add feed" description="Configure a content source to fetch on a schedule.">
          <.form for={@form} id="add-feed-form" phx-change="validate" phx-submit="save">
            <.form_layout>
              <.form_section title="Source">
                <.input field={@form[:name]} label="Name" placeholder="e.g. BBC News" required />
                <.input field={@form[:url]} label="URL" placeholder="https://feeds.bbci.co.uk/news/rss.xml" required />
                <.input field={@form[:source_type]} type="select" label="Type" options={[RSS: "rss", Atom: "atom", JSON: "json"]} />
              </.form_section>
              <.form_section title="Schedule" description="Cron expression for automatic fetching. Leave blank to fetch manually only.">
                <.input field={@form[:cron_expression]} label="Cron expression" placeholder="0 * * * * (every hour)" />
              </.form_section>
              <:actions>
                <.button type="submit" variant="primary">Add feed</.button>
                <.button type="button" phx-click="cancel">Cancel</.button>
              </:actions>
            </.form_layout>
          </.form>
        </.panel>
      <% else %>
        <.list_detail>
          <:list>
            <%= if Enum.empty?(@feeds) do %>
              <.empty_state title="No feeds yet" description="Click + to add your first content source." />
            <% else %>
              <div class="divide-y divide-border">
                <%= for feed <- @feeds do %>
                  <button
                    phx-click="select"
                    phx-value-id={feed.id}
                    class={"w-full text-left px-4 py-3 hover:bg-surface-raised #{if @selected_feed && @selected_feed.id == feed.id, do: "bg-surface-raised"}"}
                  >
                    <div class="flex items-center justify-between">
                      <span class="font-medium text-sm truncate"><%= feed.name %></span>
                      <span class={"text-xs px-1.5 py-0.5 rounded #{status_class(feed.status)}"}><%= feed.status %></span>
                    </div>
                    <div class="text-xs text-text-muted mt-0.5 truncate"><%= feed.url %></div>
                    <div class="text-xs text-text-muted mt-0.5"><%= feed.item_count %> items</div>
                  </button>
                <% end %>
              </div>
            <% end %>
          </:list>
          <:detail>
            <%= if @selected_feed do %>
              <div class="p-4 space-y-4">
                <div class="flex items-start justify-between">
                  <div>
                    <h2 class="text-base font-semibold"><%= @selected_feed.name %></h2>
                    <p class="text-xs text-text-muted break-all mt-0.5"><%= @selected_feed.url %></p>
                  </div>
                  <div class="flex gap-2">
                    <button phx-click="fetch" phx-value-id={@selected_feed.id} class="text-xs px-2 py-1 rounded bg-primary text-white hover:bg-primary/90">
                      Fetch now
                    </button>
                    <%= if @selected_feed.status == :active do %>
                      <button phx-click="pause" phx-value-id={@selected_feed.id} class="text-xs px-2 py-1 rounded border border-border hover:bg-surface-raised">
                        Pause
                      </button>
                    <% else %>
                      <button phx-click="resume" phx-value-id={@selected_feed.id} class="text-xs px-2 py-1 rounded border border-border hover:bg-surface-raised">
                        Resume
                      </button>
                    <% end %>
                  </div>
                </div>

                <div class="grid grid-cols-3 gap-3">
                  <.stat label="Items" value={@selected_feed.item_count} />
                  <.stat label="Type" value={@selected_feed.source_type} />
                  <.stat label="Schedule" value={@selected_feed.cron_expression || "manual"} />
                </div>

                <%= if !Enum.empty?(@runs) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2">Recent runs</h3>
                    <div class="divide-y divide-border text-sm">
                      <%= for run <- @runs do %>
                        <div class="py-2 flex items-center justify-between">
                          <span class="text-text-muted text-xs">
                            <%= run.items_new %> new · <%= run.items_skipped %> skipped
                          </span>
                          <span class={"text-xs px-1.5 py-0.5 rounded #{run_status_class(run.status)}"}><%= run.status %></span>
                        </div>
                      <% end %>
                    </div>
                  </div>
                <% end %>

                <%= if !Enum.empty?(@items) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2">Recent items</h3>
                    <div class="divide-y divide-border text-sm">
                      <%= for item <- @items do %>
                        <div class="py-2">
                          <div class="font-medium truncate"><%= item.title || item.url || item.identity_key %></div>
                          <div class="text-xs text-text-muted"><%= Calendar.strftime(item.fetched_at, "%Y-%m-%d %H:%M") %></div>
                        </div>
                      <% end %>
                    </div>
                  </div>
                <% end %>
              </div>
            <% else %>
              <.empty_state title="Select a feed" description="Choose a feed to see its items and run history." icon="hero-cursor-arrow-rays" />
            <% end %>
          </:detail>
        </.list_detail>
      <% end %>
    </.application_frame>
    """
  end

  defp build_form do
    to_form(%{"name" => "", "url" => "", "source_type" => "rss", "cron_expression" => ""}, as: :feed)
  end

  defp status_class(:active), do: "text-green-700 bg-green-50"
  defp status_class(_), do: "text-text-muted bg-surface-raised"

  defp run_status_class(:succeeded), do: "text-green-700 bg-green-50"
  defp run_status_class(:failed), do: "text-red-700 bg-red-50"
  defp run_status_class(_), do: "text-text-muted bg-surface-raised"
end

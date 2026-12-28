defmodule Contexla.Applications.ContentFeeder.Web.FeedsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}

  alias Contexla.Applications.ContentFeeder.{
    Feed,
    Feeds,
    Package,
    Workers.FetchWorker,
    Workers.DeliveryWorker
  }

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    feeds = Feeds.list_feeds(instance.id)
    connections = Runtime.list_connections()

    Runtime.subscribe("content_feeder:#{instance.id}")

    {:ok,
     assign(socket,
       instance: instance,
       breadcrumbs: [
         %{label: "Applications", href: "/applications"},
         %{label: instance.name, href: "/applications/#{instance.id}"},
         %{label: "Feeds", href: nil}
       ],
       feeds: feeds,
       connections: connections,
       selected_feed: nil,
       entries: [],
       runs: [],
       pending_review: [],
       delivery_counts: %{},
       run_delivery_counts: %{},
       maintenance_windows: [],
       show_form: false,
       show_mw_form: false,
       mw_form: build_mw_form(),
       editing_feed: nil,
       form: build_new_form()
     )}
  end

  # ── PubSub ─────────────────────────────────────────────────────────────

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    feeds = Feeds.list_feeds(socket.assigns.instance.id)
    socket = assign(socket, feeds: feeds)

    socket =
      case socket.assigns.selected_feed do
        nil ->
          socket

        sel ->
          sel = Enum.find(feeds, &(&1.id == sel.id)) || sel
          runs = Feeds.list_runs(sel.id, limit: 10)
          run_delivery_counts = Feeds.delivery_summaries_for_runs(Enum.map(runs, & &1.id))

          assign(socket,
            selected_feed: sel,
            runs: runs,
            run_delivery_counts: run_delivery_counts,
            delivery_counts: Feeds.delivery_summary(sel.id)
          )
      end

    {:noreply, socket}
  end

  def handle_info({:entry_updated, _entry_id}, socket) do
    socket =
      case socket.assigns.selected_feed do
        nil ->
          socket

        sel ->
          entries = Feeds.list_entries(sel.id, limit: 20)

          pending_review =
            if sel.require_approval, do: Feeds.list_pending_review_entries(sel.id), else: []

          assign(socket,
            entries: entries,
            pending_review: pending_review,
            delivery_counts: Feeds.delivery_summary(sel.id)
          )
      end

    {:noreply, socket}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ── Events ─────────────────────────────────────────────────────────────

  @impl true
  def handle_event("new", _, socket) do
    {:noreply, assign(socket, show_form: true, editing_feed: nil, form: build_new_form())}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    feed = Feeds.get_feed!(id)
    {:noreply, assign(socket, show_form: true, editing_feed: feed, form: build_edit_form(feed))}
  end

  def handle_event("cancel", _, socket) do
    {:noreply, assign(socket, show_form: false, editing_feed: nil)}
  end

  def handle_event("validate", %{"feed" => params}, socket) do
    instance = socket.assigns.instance
    params = decode_json_fields(params)

    changeset =
      case socket.assigns.editing_feed do
        nil ->
          %Feed{}
          |> Feed.create_changeset(Map.put(params, "application_instance_id", instance.id))

        feed ->
          Feed.update_changeset(feed, params)
      end

    form = changeset |> Map.put(:action, :validate) |> to_form(as: :feed)
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("save", %{"feed" => params}, socket) do
    instance = socket.assigns.instance
    params = decode_json_fields(params)

    result =
      case socket.assigns.editing_feed do
        nil -> Feeds.create_feed(instance.id, params)
        feed -> Feeds.update_feed(feed, params)
      end

    case result do
      {:ok, saved_feed} ->
        if saved_feed.cron_expression do
          Package.ensure_scheduler_schedule(instance.actor_id, instance.id)
        end

        feeds = Feeds.list_feeds(instance.id)
        {:noreply, assign(socket, feeds: feeds, show_form: false, editing_feed: nil)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :feed))}
    end
  end

  def handle_event("select", %{"id" => id}, socket) do
    feed = Enum.find(socket.assigns.feeds, &(&1.id == id))

    {entries, runs, pending_review, delivery_counts, run_delivery_counts} =
      if feed do
        runs = Feeds.list_runs(feed.id, limit: 10)

        {
          Feeds.list_entries(feed.id, limit: 20),
          runs,
          if(feed.require_approval, do: Feeds.list_pending_review_entries(feed.id), else: []),
          Feeds.delivery_summary(feed.id),
          Feeds.delivery_summaries_for_runs(Enum.map(runs, & &1.id))
        }
      else
        {[], [], [], %{}, %{}}
      end

    maintenance_windows =
      if feed, do: Runtime.list_maintenance_windows(socket.assigns.instance.id, feed.id), else: []

    {:noreply,
     assign(socket,
       selected_feed: feed,
       entries: entries,
       runs: runs,
       pending_review: pending_review,
       delivery_counts: delivery_counts,
       run_delivery_counts: run_delivery_counts,
       maintenance_windows: maintenance_windows,
       show_form: false,
       show_mw_form: false,
       editing_feed: nil
     )}
  end

  def handle_event("fetch", %{"id" => feed_id}, socket) do
    instance = socket.assigns.instance
    feed = Feeds.get_feed!(feed_id)
    Package.ensure_scheduler_schedule(instance.actor_id, instance.id)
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

  def handle_event("approve", %{"id" => entry_id}, socket) do
    entry = Feeds.get_entry!(entry_id)
    {:ok, approved} = Feeds.mark_entry_pending(entry)
    feed = socket.assigns.selected_feed

    DeliveryWorker.enqueue(
      approved,
      feed,
      socket.assigns.instance.id,
      socket.assigns.instance.actor_id
    )

    pending_review = Feeds.list_pending_review_entries(feed.id)
    {:noreply, assign(socket, pending_review: pending_review)}
  end

  def handle_event("reject", %{"id" => entry_id}, socket) do
    entry = Feeds.get_entry!(entry_id)
    Feeds.mark_entry_skipped(entry)
    feed = socket.assigns.selected_feed
    pending_review = Feeds.list_pending_review_entries(feed.id)
    {:noreply, assign(socket, pending_review: pending_review)}
  end

  def handle_event("add_mw", _, socket) do
    {:noreply, assign(socket, show_mw_form: true, mw_form: build_mw_form())}
  end

  def handle_event("cancel_mw", _, socket) do
    {:noreply, assign(socket, show_mw_form: false)}
  end

  def handle_event("save_mw", %{"mw" => params}, socket) do
    instance = socket.assigns.instance
    feed = socket.assigns.selected_feed
    duration = String.to_integer(Map.get(params, "duration_minutes", "60")) * 60

    Runtime.create_maintenance_window(instance.actor_id, instance.id, feed.id, %{
      rrule: params["rrule"],
      duration_seconds: duration
    })

    windows = Runtime.list_maintenance_windows(instance.id, feed.id)
    {:noreply, assign(socket, maintenance_windows: windows, show_mw_form: false)}
  end

  def handle_event("delete_mw", %{"id" => window_id}, socket) do
    instance = socket.assigns.instance
    Runtime.delete_maintenance_window(instance.actor_id, instance.id, window_id)
    feed = socket.assigns.selected_feed
    windows = Runtime.list_maintenance_windows(instance.id, feed.id)
    {:noreply, assign(socket, maintenance_windows: windows)}
  end

  # ── Render ─────────────────────────────────────────────────────────────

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
        <.panel
          title={if @editing_feed, do: "Edit feed", else: "Add feed"}
          description="Configure a content feed to fetch on a schedule."
        >
          <.form for={@form} id="feed-form" phx-change="validate" phx-submit="save">
            <.form_layout>
              <.form_section title="Feed">
                <.input field={@form[:name]} label="Name" placeholder="e.g. BBC News" required />
                <.input
                  field={@form[:source_type]}
                  type="select"
                  label="Format"
                  options={[RSS: "rss", Atom: "atom", JSON: "json", Webhook: "webhook"]}
                />
                <%= if Phoenix.HTML.Form.input_value(@form, :source_type) != "webhook" do %>
                  <.input field={@form[:url]} label="URL" placeholder="https://feeds.bbci.co.uk/news/rss.xml" required />
                <% end %>
              </.form_section>

              <.form_section title="Schedule" description="Cron expression for automatic fetching. Leave blank to fetch manually only. Not used for webhook feeds.">
                <.input field={@form[:cron_expression]} label="Cron expression" placeholder="0 * * * * (every hour)" />
              </.form_section>

              <.form_section title="Connections" description="Optional. Use platform connections for authenticated or circuit-broken requests.">
                <.input
                  field={@form[:source_connection_id]}
                  type="select"
                  label="Source connection"
                  options={connection_options(@connections)}
                  prompt="None (direct HTTP)"
                />
                <.input
                  field={@form[:destination_connection_id]}
                  type="select"
                  label="Destination connection"
                  options={connection_options(@connections)}
                  prompt="None (ingest only)"
                />
                <.input
                  field={@form[:destination_path]}
                  label="Destination path"
                  placeholder="/api/entries (default: /entries)"
                />
              </.form_section>

              <.form_section title="Content Filters" description={"Filter rules (AND logic). Leave empty to ingest all entries. Example: [{\"field\":\"title\",\"op\":\"contains\",\"value\":\"elixir\"}]. Supported ops: contains, not_contains, equals, not_equals, matches."}>
                <.input
                  field={@form[:filter_rules_json]}
                  type="textarea"
                  label="Filter rules (JSON array)"
                  placeholder="[]"
                  rows={4}
                />
              </.form_section>

              <.form_section title="Field Mapping" description={"Remap and transform entry fields before delivery. Leave empty to deliver standard fields. Example: [{\"from\":\"summary\",\"to\":\"content\",\"transform\":\"strip_html\"}]. Transforms: strip_html, truncate_200, lowercase, uppercase, trim."}>
                <.input
                  field={@form[:field_mappings_json]}
                  type="textarea"
                  label="Field mappings (JSON array)"
                  placeholder="[]"
                  rows={4}
                />
              </.form_section>

              <.form_section title="Content Extraction" description={"Extract text from the article page before delivery using CSS selectors. Leave empty to skip. Example: {\"body\":\"article.story-body\",\"related\":\".related-content a\"}. Results are merged into entry.raw and can be mapped to delivery fields."}>
                <.input
                  field={@form[:content_selectors_json]}
                  type="textarea"
                  label="Content selectors (JSON object)"
                  placeholder="{}"
                  rows={3}
                />
              </.form_section>

              <.form_section title="Approval & Notifications">
                <.input
                  field={@form[:require_approval]}
                  type="checkbox"
                  label="Require editorial approval before delivery"
                />
                <.input
                  field={@form[:notification_group_id]}
                  label="Notification group ID"
                  placeholder="Paste group ID to receive failure alerts"
                />
              </.form_section>

              <:actions>
                <.button type="submit" variant="primary">
                  <%= if @editing_feed, do: "Save changes", else: "Add feed" %>
                </.button>
                <.button type="button" phx-click="cancel">Cancel</.button>
              </:actions>
            </.form_layout>
          </.form>
        </.panel>
      <% else %>
        <.list_detail>
          <:list>
            <%= if Enum.empty?(@feeds) do %>
              <.empty_state title="No feeds yet" description="Click + to add your first content feed." />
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
                      <span class={"text-xs px-1.5 py-0.5 rounded #{feed_status_class(feed.status)}"}><%= feed.status %></span>
                    </div>
                    <div class="text-xs text-text-muted mt-0.5 truncate"><%= feed.url || "webhook" %></div>
                    <div class="text-xs text-text-muted mt-0.5"><%= feed.entry_count %> entries · <%= feed.source_type %></div>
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
                    <p class="text-xs text-text-muted break-all mt-0.5"><%= @selected_feed.url || "webhook feed" %></p>
                  </div>
                  <div class="flex gap-2">
                    <%= if @selected_feed.source_type != :webhook do %>
                      <button phx-click="fetch" phx-value-id={@selected_feed.id} class="text-xs px-2 py-1 rounded bg-primary text-white hover:bg-primary/90">
                        Fetch now
                      </button>
                    <% end %>
                    <button phx-click="edit" phx-value-id={@selected_feed.id} class="text-xs px-2 py-1 rounded border border-border hover:bg-surface-raised">
                      Edit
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
                  <.stat label="Total entries" value={@selected_feed.entry_count} />
                  <.stat label="Format" value={@selected_feed.source_type} />
                  <.stat label="Schedule" value={@selected_feed.cron_expression || "manual"} />
                </div>

                <div class="grid grid-cols-4 gap-3 text-xs">
                  <div class="text-center p-2 rounded bg-surface-raised">
                    <div class="font-semibold text-green-700"><%= Map.get(@delivery_counts, :delivered, 0) %></div>
                    <div class="text-text-muted mt-0.5">Delivered</div>
                  </div>
                  <div class="text-center p-2 rounded bg-surface-raised">
                    <div class="font-semibold"><%= Map.get(@delivery_counts, :pending, 0) %></div>
                    <div class="text-text-muted mt-0.5">Pending</div>
                  </div>
                  <%= if Map.get(@delivery_counts, :pending_review, 0) > 0 do %>
                    <div class="text-center p-2 rounded bg-amber-50">
                      <div class="font-semibold text-amber-700"><%= Map.get(@delivery_counts, :pending_review, 0) %></div>
                      <div class="text-text-muted mt-0.5">In review</div>
                    </div>
                  <% end %>
                  <%= if Map.get(@delivery_counts, :failed, 0) > 0 do %>
                    <div class="text-center p-2 rounded bg-red-50">
                      <div class="font-semibold text-red-700"><%= Map.get(@delivery_counts, :failed, 0) %></div>
                      <div class="text-text-muted mt-0.5">Failed</div>
                    </div>
                  <% end %>
                </div>

                <%= if !Enum.empty?(@pending_review) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2 text-amber-700">Pending review (<%= length(@pending_review) %>)</h3>
                    <div class="divide-y divide-border text-sm border border-amber-200 rounded">
                      <%= for entry <- @pending_review do %>
                        <div class="py-2 px-3 flex items-center justify-between">
                          <div class="min-w-0 flex-1">
                            <div class="font-medium truncate"><%= entry.title || entry.url || entry.identity_key %></div>
                            <div class="text-xs text-text-muted"><%= Calendar.strftime(entry.fetched_at, "%Y-%m-%d %H:%M") %></div>
                          </div>
                          <div class="flex gap-1 ml-2 shrink-0">
                            <button phx-click="approve" phx-value-id={entry.id} class="text-xs px-2 py-0.5 rounded bg-green-600 text-white hover:bg-green-700">
                              Approve
                            </button>
                            <button phx-click="reject" phx-value-id={entry.id} class="text-xs px-2 py-0.5 rounded border border-border hover:bg-surface-raised">
                              Reject
                            </button>
                          </div>
                        </div>
                      <% end %>
                    </div>
                  </div>
                <% end %>

                <div>
                  <div class="flex items-center justify-between mb-2">
                    <h3 class="text-sm font-medium">Maintenance windows</h3>
                    <%= unless @show_mw_form do %>
                      <button phx-click="add_mw" class="text-xs px-2 py-0.5 rounded border border-border hover:bg-surface-raised">
                        Add window
                      </button>
                    <% end %>
                  </div>
                  <%= if @show_mw_form do %>
                    <.form for={@mw_form} id="mw-form" phx-submit="save_mw" class="space-y-2 p-3 rounded border border-border bg-surface-raised text-sm">
                      <.input field={@mw_form[:rrule]} label="Recurrence rule (RFC 5545)" placeholder="FREQ=WEEKLY;BYDAY=SU;BYHOUR=2;BYMINUTE=0" />
                      <.input field={@mw_form[:duration_minutes]} type="number" label="Duration (minutes)" placeholder="120" />
                      <div class="flex gap-2">
                        <.button type="submit" variant="primary" size="sm">Save</.button>
                        <.button type="button" phx-click="cancel_mw" size="sm">Cancel</.button>
                      </div>
                    </.form>
                  <% end %>
                  <%= if Enum.empty?(@maintenance_windows) do %>
                    <p class="text-xs text-text-muted">No maintenance windows configured.</p>
                  <% else %>
                    <div class="divide-y divide-border text-xs">
                      <%= for w <- @maintenance_windows do %>
                        <div class="py-1.5 flex items-center justify-between">
                          <div>
                            <span class="font-mono"><%= w.rrule %></span>
                            <span class="text-text-muted ml-2"><%= div(w.duration_seconds, 60) %> min</span>
                          </div>
                          <button phx-click="delete_mw" phx-value-id={w.id} class="text-red-600 hover:text-red-800 ml-2">
                            Remove
                          </button>
                        </div>
                      <% end %>
                    </div>
                  <% end %>
                </div>

                <%= if !Enum.empty?(@runs) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2">Recent runs</h3>
                    <div class="divide-y divide-border text-sm">
                      <%= for run <- @runs do %>
                        <div class="py-2">
                          <div class="flex items-center justify-between">
                            <div class="text-xs text-text-muted">
                              <%= run.entries_new %> new · <%= run.entries_skipped %> skipped
                              <%= if line = delivery_line(Map.get(@run_delivery_counts, run.id, %{})) do %>
                                · <%= line %>
                              <% end %>
                            </div>
                            <span class={"text-xs px-1.5 py-0.5 rounded #{run_status_class(run.status)}"}><%= run.status %></span>
                          </div>
                          <%= if run.status == :failed && run.error do %>
                            <div class="mt-0.5 text-xs text-red-600 font-mono break-all">
                              <%= get_in(run.error, ["reason"]) %>
                            </div>
                          <% end %>
                        </div>
                      <% end %>
                    </div>
                  </div>
                <% end %>

                <%= if !Enum.empty?(@entries) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2">Recent entries</h3>
                    <div class="divide-y divide-border text-sm">
                      <%= for entry <- @entries do %>
                        <div class="py-2 flex items-center justify-between">
                          <div class="min-w-0 flex-1">
                            <div class="font-medium truncate"><%= entry.title || entry.url || entry.identity_key %></div>
                            <div class="text-xs text-text-muted"><%= Calendar.strftime(entry.fetched_at, "%Y-%m-%d %H:%M") %></div>
                          </div>
                          <span class={"ml-2 shrink-0 text-xs px-1.5 py-0.5 rounded #{entry_status_class(entry.status)}"}>
                            <%= entry.status %>
                          </span>
                        </div>
                      <% end %>
                    </div>
                  </div>
                <% end %>
              </div>
            <% else %>
              <.empty_state title="Select a feed" description="Choose a feed to see its entries and run history." icon="hero-cursor-arrow-rays" />
            <% end %>
          </:detail>
        </.list_detail>
      <% end %>
    </.application_frame>
    """
  end

  # ── Helpers ────────────────────────────────────────────────────────────

  defp build_mw_form do
    to_form(%{"rrule" => "", "duration_minutes" => "60"}, as: :mw)
  end

  defp build_new_form do
    to_form(
      %{
        "name" => "",
        "url" => "",
        "source_type" => "rss",
        "cron_expression" => "",
        "source_connection_id" => "",
        "destination_connection_id" => "",
        "destination_path" => "",
        "notification_group_id" => "",
        "require_approval" => false,
        "content_selectors_json" => "{}",
        "filter_rules_json" => "[]",
        "field_mappings_json" => "[]"
      },
      as: :feed
    )
  end

  defp build_edit_form(feed) do
    to_form(
      %{
        "name" => feed.name,
        "url" => feed.url || "",
        "source_type" => to_string(feed.source_type),
        "cron_expression" => feed.cron_expression || "",
        "source_connection_id" => feed.source_connection_id || "",
        "destination_connection_id" => feed.destination_connection_id || "",
        "destination_path" => feed.destination_path || "",
        "notification_group_id" => feed.notification_group_id || "",
        "require_approval" => feed.require_approval,
        "content_selectors_json" => Jason.encode!(feed.content_selectors || %{}),
        "filter_rules_json" => Jason.encode!(feed.filter_rules || []),
        "field_mappings_json" => Jason.encode!(feed.field_mappings || [])
      },
      as: :feed
    )
  end

  defp decode_json_fields(params) do
    params
    |> decode_json_list("filter_rules_json", "filter_rules")
    |> decode_json_list("field_mappings_json", "field_mappings")
    |> decode_json_map("content_selectors_json", "content_selectors")
    |> Map.drop(["filter_rules_json", "field_mappings_json", "content_selectors_json"])
  end

  defp decode_json_list(params, json_key, dest_key) do
    case Jason.decode(Map.get(params, json_key, "[]")) do
      {:ok, list} when is_list(list) -> Map.put(params, dest_key, list)
      _ -> Map.put(params, dest_key, [])
    end
  end

  defp decode_json_map(params, json_key, dest_key) do
    case Jason.decode(Map.get(params, json_key, "{}")) do
      {:ok, map} when is_map(map) -> Map.put(params, dest_key, map)
      _ -> Map.put(params, dest_key, %{})
    end
  end

  defp connection_options(connections) do
    Enum.map(connections, fn c ->
      name = c["name"] || c[:name] || "Connection"
      key = c["connector_key"] || c[:connector_key] || ""
      id = c["id"] || c[:id]
      {"#{name} (#{key})", id}
    end)
  end

  defp feed_status_class(:active), do: "text-green-700 bg-green-50"
  defp feed_status_class(_), do: "text-text-muted bg-surface-raised"

  defp run_status_class(:succeeded), do: "text-green-700 bg-green-50"
  defp run_status_class(:failed), do: "text-red-700 bg-red-50"
  defp run_status_class(_), do: "text-text-muted bg-surface-raised"

  defp entry_status_class(:delivered), do: "text-green-700 bg-green-50"
  defp entry_status_class(:failed), do: "text-red-700 bg-red-50"
  defp entry_status_class(:pending_review), do: "text-amber-700 bg-amber-50"
  defp entry_status_class(:skipped), do: "text-text-muted bg-surface-raised"
  defp entry_status_class(_), do: "text-text-muted bg-surface-raised"

  defp delivery_line(counts) when map_size(counts) == 0, do: nil

  defp delivery_line(counts) do
    [
      if(Map.get(counts, :delivered, 0) > 0, do: "#{Map.get(counts, :delivered)} delivered"),
      if(Map.get(counts, :pending, 0) > 0, do: "#{Map.get(counts, :pending)} pending"),
      if(Map.get(counts, :failed, 0) > 0, do: "#{Map.get(counts, :failed)} failed")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
    |> case do
      "" -> nil
      line -> line
    end
  end
end

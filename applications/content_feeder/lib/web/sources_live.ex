defmodule Contexla.Applications.ContentFeeder.Web.SourcesLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.ContentFeeder.{Source, Sources, Workers.FetchWorker, Workers.DeliveryWorker}

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    sources = Sources.list_sources(instance.id)
    connections = Runtime.list_connections()

    Runtime.subscribe("content_feeder:#{instance.id}")

    {:ok,
     assign(socket,
       instance: instance,
       sources: sources,
       connections: connections,
       selected_source: nil,
       entries: [],
       runs: [],
       pending_review: [],
       delivery_counts: %{},
       run_delivery_counts: %{},
       show_form: false,
       editing_source: nil,
       form: build_new_form()
     )}
  end

  # ── PubSub ─────────────────────────────────────────────────────────────

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    sources = Sources.list_sources(socket.assigns.instance.id)
    socket = assign(socket, sources: sources)

    socket =
      case socket.assigns.selected_source do
        nil ->
          socket

        sel ->
          sel = Enum.find(sources, &(&1.id == sel.id)) || sel
          runs = Sources.list_runs(sel.id, limit: 10)
          run_delivery_counts = Sources.delivery_summaries_for_runs(Enum.map(runs, & &1.id))

          assign(socket,
            selected_source: sel,
            runs: runs,
            run_delivery_counts: run_delivery_counts,
            delivery_counts: Sources.delivery_summary(sel.id)
          )
      end

    {:noreply, socket}
  end

  def handle_info({:entry_updated, _entry_id}, socket) do
    socket =
      case socket.assigns.selected_source do
        nil ->
          socket

        sel ->
          entries = Sources.list_entries(sel.id, limit: 20)
          pending_review = if sel.require_approval, do: Sources.list_pending_review_entries(sel.id), else: []

          assign(socket,
            entries: entries,
            pending_review: pending_review,
            delivery_counts: Sources.delivery_summary(sel.id)
          )
      end

    {:noreply, socket}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ── Events ─────────────────────────────────────────────────────────────

  @impl true
  def handle_event("new", _, socket) do
    {:noreply, assign(socket, show_form: true, editing_source: nil, form: build_new_form())}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    source = Sources.get_source!(id)
    {:noreply, assign(socket, show_form: true, editing_source: source, form: build_edit_form(source))}
  end

  def handle_event("cancel", _, socket) do
    {:noreply, assign(socket, show_form: false, editing_source: nil)}
  end

  def handle_event("validate", %{"source" => params}, socket) do
    instance = socket.assigns.instance

    changeset =
      case socket.assigns.editing_source do
        nil ->
          %Source{}
          |> Source.create_changeset(Map.put(params, "application_instance_id", instance.id))

        source ->
          Source.update_changeset(source, params)
      end

    form = changeset |> Map.put(:action, :validate) |> to_form(as: :source)
    {:noreply, assign(socket, :form, form)}
  end

  def handle_event("save", %{"source" => params}, socket) do
    instance = socket.assigns.instance

    result =
      case socket.assigns.editing_source do
        nil -> Sources.create_source(instance.id, params)
        source -> Sources.update_source(source, params)
      end

    case result do
      {:ok, _} ->
        sources = Sources.list_sources(instance.id)
        {:noreply, assign(socket, sources: sources, show_form: false, editing_source: nil)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :source))}
    end
  end

  def handle_event("select", %{"id" => id}, socket) do
    source = Enum.find(socket.assigns.sources, &(&1.id == id))

    {entries, runs, pending_review, delivery_counts, run_delivery_counts} =
      if source do
        runs = Sources.list_runs(source.id, limit: 10)
        {
          Sources.list_entries(source.id, limit: 20),
          runs,
          if(source.require_approval, do: Sources.list_pending_review_entries(source.id), else: []),
          Sources.delivery_summary(source.id),
          Sources.delivery_summaries_for_runs(Enum.map(runs, & &1.id))
        }
      else
        {[], [], [], %{}, %{}}
      end

    {:noreply,
     assign(socket,
       selected_source: source,
       entries: entries,
       runs: runs,
       pending_review: pending_review,
       delivery_counts: delivery_counts,
       run_delivery_counts: run_delivery_counts,
       show_form: false,
       editing_source: nil
     )}
  end

  def handle_event("fetch", %{"id" => source_id}, socket) do
    instance = socket.assigns.instance
    source = Sources.get_source!(source_id)
    FetchWorker.enqueue(source, instance.id, instance.actor_id)

    {:noreply,
     socket
     |> put_flash(:info, "Fetch queued for \"#{source.name}\".")
     |> assign(:selected_source, source)}
  end

  def handle_event("pause", %{"id" => source_id}, socket) do
    source_id |> Sources.get_source!() |> Sources.pause_source()
    sources = Sources.list_sources(socket.assigns.instance.id)
    selected = Enum.find(sources, &(&1.id == source_id))
    {:noreply, assign(socket, sources: sources, selected_source: selected)}
  end

  def handle_event("resume", %{"id" => source_id}, socket) do
    source_id |> Sources.get_source!() |> Sources.resume_source()
    sources = Sources.list_sources(socket.assigns.instance.id)
    selected = Enum.find(sources, &(&1.id == source_id))
    {:noreply, assign(socket, sources: sources, selected_source: selected)}
  end

  def handle_event("approve", %{"id" => entry_id}, socket) do
    entry = Sources.get_entry!(entry_id)
    {:ok, approved} = Sources.mark_entry_pending(entry)
    source = socket.assigns.selected_source
    DeliveryWorker.enqueue(approved, source, socket.assigns.instance.id, socket.assigns.instance.actor_id)
    pending_review = Sources.list_pending_review_entries(source.id)
    {:noreply, assign(socket, pending_review: pending_review)}
  end

  def handle_event("reject", %{"id" => entry_id}, socket) do
    entry = Sources.get_entry!(entry_id)
    Sources.mark_entry_skipped(entry)
    source = socket.assigns.selected_source
    pending_review = Sources.list_pending_review_entries(source.id)
    {:noreply, assign(socket, pending_review: pending_review)}
  end

  # ── Render ─────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame id="application-sources" icon="hero-arrow-down-tray" title={@instance.name} subtitle="Sources" flash={assigns[:flash]}>
      <:actions>
        <button phx-click="new" class="grid size-8 place-items-center text-text-muted hover:text-text" aria-label="Add source">
          <.icon name="hero-plus" class="size-4" />
        </button>
      </:actions>
      <:navigation>
        <.tabs id="application-navigation">
          <:tab label="Overview" icon="hero-home" navigate={"/applications/#{@instance.id}"} />
          <:tab label="Sources" icon="hero-rss" navigate={"/applications/#{@instance.id}/sources"} selected />
        </.tabs>
      </:navigation>

      <%= if @show_form do %>
        <.panel
          title={if @editing_source, do: "Edit source", else: "Add source"}
          description="Configure a content source to fetch on a schedule."
        >
          <.form for={@form} id="source-form" phx-change="validate" phx-submit="save">
            <.form_layout>
              <.form_section title="Source">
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

              <.form_section title="Schedule" description="Cron expression for automatic fetching. Leave blank to fetch manually only. Not used for webhook sources.">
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
                  <%= if @editing_source, do: "Save changes", else: "Add source" %>
                </.button>
                <.button type="button" phx-click="cancel">Cancel</.button>
              </:actions>
            </.form_layout>
          </.form>
        </.panel>
      <% else %>
        <.list_detail>
          <:list>
            <%= if Enum.empty?(@sources) do %>
              <.empty_state title="No sources yet" description="Click + to add your first content source." />
            <% else %>
              <div class="divide-y divide-border">
                <%= for source <- @sources do %>
                  <button
                    phx-click="select"
                    phx-value-id={source.id}
                    class={"w-full text-left px-4 py-3 hover:bg-surface-raised #{if @selected_source && @selected_source.id == source.id, do: "bg-surface-raised"}"}
                  >
                    <div class="flex items-center justify-between">
                      <span class="font-medium text-sm truncate"><%= source.name %></span>
                      <span class={"text-xs px-1.5 py-0.5 rounded #{source_status_class(source.status)}"}><%= source.status %></span>
                    </div>
                    <div class="text-xs text-text-muted mt-0.5 truncate"><%= source.url || "webhook" %></div>
                    <div class="text-xs text-text-muted mt-0.5"><%= source.entry_count %> entries · <%= source.source_type %></div>
                  </button>
                <% end %>
              </div>
            <% end %>
          </:list>
          <:detail>
            <%= if @selected_source do %>
              <div class="p-4 space-y-4">
                <div class="flex items-start justify-between">
                  <div>
                    <h2 class="text-base font-semibold"><%= @selected_source.name %></h2>
                    <p class="text-xs text-text-muted break-all mt-0.5"><%= @selected_source.url || "webhook source" %></p>
                  </div>
                  <div class="flex gap-2">
                    <%= if @selected_source.source_type != :webhook do %>
                      <button phx-click="fetch" phx-value-id={@selected_source.id} class="text-xs px-2 py-1 rounded bg-primary text-white hover:bg-primary/90">
                        Fetch now
                      </button>
                    <% end %>
                    <button phx-click="edit" phx-value-id={@selected_source.id} class="text-xs px-2 py-1 rounded border border-border hover:bg-surface-raised">
                      Edit
                    </button>
                    <%= if @selected_source.status == :active do %>
                      <button phx-click="pause" phx-value-id={@selected_source.id} class="text-xs px-2 py-1 rounded border border-border hover:bg-surface-raised">
                        Pause
                      </button>
                    <% else %>
                      <button phx-click="resume" phx-value-id={@selected_source.id} class="text-xs px-2 py-1 rounded border border-border hover:bg-surface-raised">
                        Resume
                      </button>
                    <% end %>
                  </div>
                </div>

                <div class="grid grid-cols-3 gap-3">
                  <.stat label="Total entries" value={@selected_source.entry_count} />
                  <.stat label="Format" value={@selected_source.source_type} />
                  <.stat label="Schedule" value={@selected_source.cron_expression || "manual"} />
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

                <%= if !Enum.empty?(@runs) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2">Recent runs</h3>
                    <div class="divide-y divide-border text-sm">
                      <%= for run <- @runs do %>
                        <div class="py-2 flex items-center justify-between">
                          <div class="text-xs text-text-muted">
                            <%= run.entries_new %> new · <%= run.entries_skipped %> skipped
                            <%= if line = delivery_line(Map.get(@run_delivery_counts, run.id, %{})) do %>
                              · <%= line %>
                            <% end %>
                          </div>
                          <span class={"text-xs px-1.5 py-0.5 rounded #{run_status_class(run.status)}"}><%= run.status %></span>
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
              <.empty_state title="Select a source" description="Choose a source to see its entries and run history." icon="hero-cursor-arrow-rays" />
            <% end %>
          </:detail>
        </.list_detail>
      <% end %>
    </.application_frame>
    """
  end

  # ── Helpers ────────────────────────────────────────────────────────────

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
        "require_approval" => false
      },
      as: :source
    )
  end

  defp build_edit_form(source) do
    to_form(
      %{
        "name" => source.name,
        "url" => source.url || "",
        "source_type" => to_string(source.source_type),
        "cron_expression" => source.cron_expression || "",
        "source_connection_id" => source.source_connection_id || "",
        "destination_connection_id" => source.destination_connection_id || "",
        "destination_path" => source.destination_path || "",
        "notification_group_id" => source.notification_group_id || "",
        "require_approval" => source.require_approval
      },
      as: :source
    )
  end

  defp connection_options(connections) do
    Enum.map(connections, fn c ->
      name = c["name"] || c[:name] || "Connection"
      key = c["connector_key"] || c[:connector_key] || ""
      id = c["id"] || c[:id]
      {"#{name} (#{key})", id}
    end)
  end

  defp source_status_class(:active), do: "text-green-700 bg-green-50"
  defp source_status_class(_), do: "text-text-muted bg-surface-raised"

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

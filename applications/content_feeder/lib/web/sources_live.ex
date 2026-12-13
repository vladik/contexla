defmodule Contexla.Applications.ContentFeeder.Web.SourcesLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.Instance
  alias Contexla.Applications.ContentFeeder.{Sources, Workers.FetchWorker}

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    sources = Sources.list_sources(instance.id)

    {:ok,
     assign(socket,
       instance: instance,
       sources: sources,
       selected_source: nil,
       entries: [],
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

  def handle_event("validate", %{"source" => params}, socket),
    do: {:noreply, assign(socket, :form, to_form(params, as: :source))}

  def handle_event("save", %{"source" => params}, socket) do
    instance = socket.assigns.instance

    case Sources.create_source(instance.id, params) do
      {:ok, _source} ->
        sources = Sources.list_sources(instance.id)
        {:noreply, assign(socket, sources: sources, show_form: false)}

      {:error, changeset} ->
        {:noreply, assign(socket, :form, to_form(changeset, as: :source))}
    end
  end

  def handle_event("select", %{"id" => id}, socket) do
    source = Enum.find(socket.assigns.sources, &(&1.id == id))
    entries = if source, do: Sources.list_entries(source.id, limit: 20), else: []
    runs = if source, do: Sources.list_runs(source.id, limit: 10), else: []
    {:noreply, assign(socket, selected_source: source, entries: entries, runs: runs, show_form: false)}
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
        <.panel title="Add source" description="Configure a content source to fetch on a schedule.">
          <.form for={@form} id="add-source-form" phx-change="validate" phx-submit="save">
            <.form_layout>
              <.form_section title="Source">
                <.input field={@form[:name]} label="Name" placeholder="e.g. BBC News" required />
                <.input field={@form[:url]} label="URL" placeholder="https://feeds.bbci.co.uk/news/rss.xml" required />
                <.input field={@form[:source_type]} type="select" label="Format" options={[RSS: "rss", Atom: "atom", JSON: "json"]} />
              </.form_section>
              <.form_section title="Schedule" description="Cron expression for automatic fetching. Leave blank to fetch manually only.">
                <.input field={@form[:cron_expression]} label="Cron expression" placeholder="0 * * * * (every hour)" />
              </.form_section>
              <:actions>
                <.button type="submit" variant="primary">Add source</.button>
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
                      <span class={"text-xs px-1.5 py-0.5 rounded #{status_class(source.status)}"}><%= source.status %></span>
                    </div>
                    <div class="text-xs text-text-muted mt-0.5 truncate"><%= source.url %></div>
                    <div class="text-xs text-text-muted mt-0.5"><%= source.entry_count %> entries</div>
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
                    <p class="text-xs text-text-muted break-all mt-0.5"><%= @selected_source.url %></p>
                  </div>
                  <div class="flex gap-2">
                    <button phx-click="fetch" phx-value-id={@selected_source.id} class="text-xs px-2 py-1 rounded bg-primary text-white hover:bg-primary/90">
                      Fetch now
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
                  <.stat label="Entries" value={@selected_source.entry_count} />
                  <.stat label="Format" value={@selected_source.source_type} />
                  <.stat label="Schedule" value={@selected_source.cron_expression || "manual"} />
                </div>

                <%= if !Enum.empty?(@runs) do %>
                  <div>
                    <h3 class="text-sm font-medium mb-2">Recent runs</h3>
                    <div class="divide-y divide-border text-sm">
                      <%= for run <- @runs do %>
                        <div class="py-2 flex items-center justify-between">
                          <span class="text-text-muted text-xs">
                            <%= run.entries_new %> new · <%= run.entries_skipped %> skipped
                          </span>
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
                        <div class="py-2">
                          <div class="font-medium truncate"><%= entry.title || entry.url || entry.identity_key %></div>
                          <div class="text-xs text-text-muted"><%= Calendar.strftime(entry.fetched_at, "%Y-%m-%d %H:%M") %></div>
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

  defp build_form do
    to_form(%{"name" => "", "url" => "", "source_type" => "rss", "cron_expression" => ""}, as: :source)
  end

  defp status_class(:active), do: "text-green-700 bg-green-50"
  defp status_class(_), do: "text-text-muted bg-surface-raised"

  defp run_status_class(:succeeded), do: "text-green-700 bg-green-50"
  defp run_status_class(:failed), do: "text-red-700 bg-red-50"
  defp run_status_class(_), do: "text-text-muted bg-surface-raised"
end

defmodule Contexla.Applications.WebsiteHealth.Web.SettingsLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.WebsiteHealth.Pages

  @view_profiles ~w[desktop desktop_hd desktop_retina desktop_dark mobile mobile_dark tablet]
  @collect_options ~w[screenshot accessibility inspect_links console_errors]
  @rule_types ~w[selector_exists text_contains element_count wait_for_selector no_js_errors http_status]
  @locations [{"Any", ""}, {"US East", "us-east-1"}, {"EU West", "eu-west-1"}, {"AP Southeast", "ap-southeast-1"}]

  @impl true
  def mount(_params, %{"instance" => data}, socket) do
    instance = Instance.from_session!(data)
    connections = Runtime.list_connections()
    schedules = Runtime.list_schedules(instance.id, instance.id)
    cron = schedule_cron(schedules)

    config = instance.config || %{}
    selected_profiles = Map.get(config, "view_profiles") || ["desktop"]
    selected_collect = Map.get(config, "collect") || ["screenshot", "accessibility"]
    screenshot_storage_conn = Map.get(config, "screenshot_storage_connection_id")
    screenshot_storage_when = Map.get(config, "screenshot_storage_when") || "always"
    view_profile_configs = Map.get(config, "view_profile_configs") || %{}
    proposals = Map.get(config, "page_proposals") || %{}

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:breadcrumbs, [
        %{label: "Applications", href: "/applications"},
        %{label: instance.name, href: "/applications/#{instance.id}"},
        %{label: "Configuration", href: nil}
      ])
      |> assign(:connections, connections)
      |> assign(:tab, "pages")
      |> assign(:form_name, "")
      |> assign(:form_connection_id, first_connection_id(connections))
      |> assign(:form_path, "/")
      |> assign(:form_url, "https://")
      |> assign(:view_profiles, @view_profiles)
      |> assign(:collect_options, @collect_options)
      |> assign(:rule_types, @rule_types)
      |> assign(:locations, @locations)
      |> assign(:selected_profiles, selected_profiles)
      |> assign(:selected_collect, selected_collect)
      |> assign(:screenshot_storage_conn, screenshot_storage_conn)
      |> assign(:screenshot_storage_when, screenshot_storage_when)
      |> assign(:view_profile_configs, view_profile_configs)
      |> assign(:cron, cron)
      |> assign(:expanded_page_id, nil)
      |> assign(:new_rule_type, "selector_exists")
      |> assign(:expanded_profile, nil)
      |> assign(:proposals, proposals)
      |> assign(:proposing_page_ids, MapSet.new())
      |> load_pages()

    if Phoenix.LiveView.connected?(socket) do
      Runtime.subscribe("website_health:#{instance.id}")
    end

    {:ok, socket}
  end

  @impl true
  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, :tab, tab)}
  end

  def handle_event("add_page", params, socket) do
    %{"name" => name, "connection_id" => cid, "path" => path} = params
    url = Map.get(params, "url", "")
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.add_page",
           %{"name" => name, "connection_id" => cid, "path" => path, "url" => url},
           approved: true
         ) do
      {:ok, _result, _inv} ->
        {:noreply,
         socket
         |> assign(:form_name, "")
         |> assign(:form_path, "/")
         |> assign(:form_url, "https://")
         |> load_pages()
         |> put_flash(:info, "Page added.")}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Could not add page: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(reason)}")}
    end
  end

  def handle_event("remove_page", %{"id" => page_id}, socket) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.remove_page",
           %{"page_id" => page_id},
           approved: true
         ) do
      {:ok, _, _inv} ->
        expanded =
          if socket.assigns.expanded_page_id == page_id,
            do: nil,
            else: socket.assigns.expanded_page_id

        {:noreply,
         socket |> assign(:expanded_page_id, expanded) |> load_pages() |> put_flash(:info, "Page removed.")}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Remove failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(reason)}")}
    end
  end

  def handle_event("toggle_page_panel", %{"id" => page_id}, socket) do
    expanded =
      if socket.assigns.expanded_page_id == page_id, do: nil, else: page_id

    {:noreply, assign(socket, :expanded_page_id, expanded)}
  end

  def handle_event("new_rule_type_changed", %{"type" => type}, socket) do
    {:noreply, assign(socket, :new_rule_type, type)}
  end

  def handle_event("add_rule", %{"page_id" => page_id} = params, socket) do
    instance = socket.assigns.instance
    page = Enum.find(socket.assigns.pages, &(&1.id == page_id))
    rule = build_rule(params)

    if rule do
      new_rules = (page.rules || []) ++ [rule]

      case invoke_update_check(instance, page_id, %{"rules" => new_rules}) do
        {:ok, _, _} -> {:noreply, socket |> load_pages() |> put_flash(:info, "Rule added.")}
        {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
        {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
      end
    else
      {:noreply, put_flash(socket, :error, "Invalid rule parameters.")}
    end
  end

  def handle_event("remove_rule", %{"page_id" => page_id, "index" => index_str}, socket) do
    instance = socket.assigns.instance
    page = Enum.find(socket.assigns.pages, &(&1.id == page_id))
    index = String.to_integer(index_str)
    new_rules = List.delete_at(page.rules || [], index)

    case invoke_update_check(instance, page_id, %{"rules" => new_rules}) do
      {:ok, _, _} -> {:noreply, socket |> load_pages() |> put_flash(:info, "Rule removed.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_location", %{"page_id" => page_id, "location" => location}, socket) do
    instance = socket.assigns.instance

    case invoke_update_check(instance, page_id, %{"location" => location}) do
      {:ok, _, _} -> {:noreply, socket |> load_pages() |> put_flash(:info, "Location saved.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_run_config", params, socket) do
    instance = socket.assigns.instance

    profiles = Map.get(params, "view_profiles") || []
    collect = Map.get(params, "collect") || []
    storage_conn = Map.get(params, "screenshot_storage_connection_id")
    storage_when = Map.get(params, "screenshot_storage_when") || "always"

    attrs = %{
      "view_profiles" => profiles,
      "collect" => collect,
      "screenshot_storage_connection_id" => storage_conn,
      "screenshot_storage_when" => storage_when
    }

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.update_config",
           attrs,
           approved: true
         ) do
      {:ok, _, _inv} ->
        {:noreply,
         socket
         |> assign(:selected_profiles, profiles)
         |> assign(:selected_collect, collect)
         |> assign(:screenshot_storage_conn, storage_conn)
         |> assign(:screenshot_storage_when, storage_when)
         |> put_flash(:info, "Run configuration saved.")}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Save failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(reason)}")}
    end
  end

  def handle_event("toggle_profile_panel", %{"profile" => profile}, socket) do
    expanded =
      if socket.assigns.expanded_profile == profile, do: nil, else: profile

    {:noreply, assign(socket, :expanded_profile, expanded)}
  end

  def handle_event("save_view_profile_config", %{"profile" => profile} = params, socket) do
    instance = socket.assigns.instance
    cookies = Map.get(params, "cookies", "")
    locale = Map.get(params, "locale", "")

    headers =
      (Map.get(params, "header_name") || [])
      |> Enum.zip(Map.get(params, "header_value") || [])
      |> Enum.reject(fn {k, _} -> String.trim(k) == "" end)
      |> Map.new()

    profile_config =
      %{}
      |> then(fn c -> if cookies != "", do: Map.put(c, "cookies", cookies), else: c end)
      |> then(fn c -> if headers != %{}, do: Map.put(c, "headers", headers), else: c end)
      |> then(fn c -> if locale != "", do: Map.put(c, "locale", locale), else: c end)

    new_configs = Map.put(socket.assigns.view_profile_configs, profile, profile_config)

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.update_config",
           %{"view_profile_configs" => new_configs},
           approved: true
         ) do
      {:ok, _, _} ->
        {:noreply,
         socket
         |> assign(:view_profile_configs, new_configs)
         |> put_flash(:info, "Profile config saved.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_schedule", %{"cron" => cron}, socket) do
    instance = socket.assigns.instance
    cron = String.trim(cron)

    result =
      if cron == "" do
        Runtime.invoke_operation(
          instance.actor_id,
          instance.id,
          "website_health.delete_schedule",
          %{},
          approved: true
        )
      else
        Runtime.invoke_operation(
          instance.actor_id,
          instance.id,
          "website_health.update_schedule",
          %{"cron_expression" => cron},
          approved: true
        )
      end

    case result do
      {:ok, _, _inv} ->
        msg = if cron == "", do: "Schedule removed.", else: "Schedule saved."
        {:noreply, socket |> assign(:cron, cron) |> put_flash(:info, msg)}

      {:error, reason, _inv} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(reason)}")}
    end
  end

  def handle_event("propose_checks", %{"page_id" => page_id}, socket) do
    instance = socket.assigns.instance

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.propose_checks",
           %{"page_id" => page_id},
           approved: true
         ) do
      {:ok, _, _} ->
        proposing = MapSet.put(socket.assigns.proposing_page_ids, page_id)
        {:noreply, assign(socket, :proposing_page_ids, proposing)}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed to start: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("accept_proposal", %{"page_id" => page_id, "index" => index_str}, socket) do
    instance = socket.assigns.instance
    page = Enum.find(socket.assigns.pages, &(&1.id == page_id))
    page_proposals = Map.get(socket.assigns.proposals, page_id) || []
    index = String.to_integer(index_str)
    rule = Enum.at(page_proposals, index)

    if rule do
      new_rules = (page.rules || []) ++ [Map.drop(rule, ["_note"])]
      new_proposals = Map.put(socket.assigns.proposals, page_id, List.delete_at(page_proposals, index))

      with {:ok, _, _} <- invoke_update_check(instance, page_id, %{"rules" => new_rules}),
           {:ok, _, _} <- update_page_proposals(instance, new_proposals) do
        {:noreply, socket |> assign(:proposals, new_proposals) |> load_pages() |> put_flash(:info, "Rule added.")}
      else
        {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
        {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("dismiss_proposal", %{"page_id" => page_id, "index" => index_str}, socket) do
    instance = socket.assigns.instance
    page_proposals = Map.get(socket.assigns.proposals, page_id) || []
    index = String.to_integer(index_str)
    new_proposals = Map.put(socket.assigns.proposals, page_id, List.delete_at(page_proposals, index))

    case update_page_proposals(instance, new_proposals) do
      {:ok, _, _} -> {:noreply, assign(socket, :proposals, new_proposals)}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  @impl true
  def handle_info({:proposals_ready, page_id}, socket) do
    instance = socket.assigns.instance

    proposals =
      case Runtime.get_instance(instance.actor_id, instance.id) do
        {:ok, fresh} -> get_in(fresh.config || %{}, ["page_proposals"]) || %{}
        _ -> socket.assigns.proposals
      end

    proposing = MapSet.delete(socket.assigns.proposing_page_ids, page_id)
    {:noreply, socket |> assign(:proposals, proposals) |> assign(:proposing_page_ids, proposing)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="website-health-settings-header"
      icon="hero-cog-6-tooth"
      title={@instance.name}
      subtitle="Configuration"
      flash={assigns[:flash]}
    >
      <:navigation>
        <.tabs id="website-health-settings-navigation">
          <:tab label="Health dashboard" icon="hero-globe-alt" navigate={"/applications/#{@instance.id}"} />
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} />
          <:tab label="Configuration" icon="hero-cog-6-tooth" navigate={"/applications/#{@instance.id}/configuration"} selected />
        </.tabs>
      </:navigation>

      <div class="mb-6 flex gap-2 border-b border-border">
        <button
          phx-click="switch_tab"
          phx-value-tab="pages"
          class={[
            "pb-2 text-sm font-medium",
            if(@tab == "pages", do: "border-b-2 border-primary text-primary", else: "text-text-muted hover:text-text")
          ]}
        >
          Health Checks
        </button>
        <button
          phx-click="switch_tab"
          phx-value-tab="run_config"
          class={[
            "pb-2 text-sm font-medium",
            if(@tab == "run_config", do: "border-b-2 border-primary text-primary", else: "text-text-muted hover:text-text")
          ]}
        >
          Run config
        </button>
      </div>

      <div :if={@tab == "pages"} class="space-y-6">
        <div>
          <h3 class="mb-3 text-sm font-semibold text-text">Monitored pages</h3>

          <div :if={@pages == []} class="text-sm text-text-muted">
            No pages yet.
          </div>

          <div :if={@pages != []} class="mb-4 divide-y divide-border rounded-lg border border-border">
            <div :for={page <- @pages} class="text-sm">
              <div class="flex items-center justify-between gap-3 px-3 py-2.5">
                <div class="min-w-0 flex-1">
                  <span class="font-medium text-text">{page.name}</span>
                  <span class="ml-2 font-mono text-xs text-text-muted">{page.path}</span>
                  <span :if={page.url} class="ml-2 font-mono text-xs text-text-muted truncate">{page.url}</span>
                  <span :if={page.rules != []} class="ml-2 text-xs text-primary">
                    {length(page.rules || [])} rule(s)
                  </span>
                </div>
                <div class="flex shrink-0 items-center gap-2">
                  <button
                    phx-click="toggle_page_panel"
                    phx-value-id={page.id}
                    class="text-xs text-primary hover:underline"
                  >
                    {if @expanded_page_id == page.id, do: "Done", else: "Edit rules"}
                  </button>
                  <.button
                    phx-click="remove_page"
                    phx-value-id={page.id}
                    variant="ghost"
                    size="sm"
                  >
                    Remove
                  </.button>
                </div>
              </div>

              <div :if={@expanded_page_id == page.id} class="border-t border-border bg-surface-raised px-4 py-4 space-y-4">
                <div>
                  <h4 class="mb-2 text-xs font-semibold uppercase tracking-wide text-text-muted">Rules</h4>
                  <div :if={page.rules == [] or page.rules == nil} class="text-xs text-text-muted mb-2">
                    No rules — snapshot status is based on tool success only.
                  </div>
                  <div :if={page.rules != [] and page.rules != nil} class="mb-3 space-y-1">
                    <div
                      :for={{rule, idx} <- Enum.with_index(page.rules || [])}
                      class="flex items-center justify-between gap-2 rounded bg-surface px-2.5 py-1.5 text-xs"
                    >
                      <span class="font-mono text-text">{rule_label(rule)}</span>
                      <button
                        phx-click="remove_rule"
                        phx-value-page_id={page.id}
                        phx-value-index={idx}
                        class="text-text-muted hover:text-red-500"
                      >
                        ×
                      </button>
                    </div>
                  </div>

                  <form phx-submit="add_rule" class="space-y-2">
                    <input type="hidden" name="page_id" value={page.id} />
                    <div class="flex flex-wrap items-end gap-2">
                      <div>
                        <label class="mb-1 block text-xs text-text-muted">Rule type</label>
                        <select
                          name="type"
                          phx-change="new_rule_type_changed"
                          class="rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                        >
                          <option
                            :for={rt <- @rule_types}
                            value={rt}
                            selected={rt == @new_rule_type}
                          >
                            {rule_type_label(rt)}
                          </option>
                        </select>
                      </div>

                      <div :if={@new_rule_type in ~w[selector_exists text_contains element_count wait_for_selector]}>
                        <label class="mb-1 block text-xs text-text-muted">CSS selector</label>
                        <input
                          type="text"
                          name="selector"
                          placeholder="#main-nav"
                          class="rounded border border-border bg-surface px-2 py-1.5 font-mono text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                        />
                      </div>

                      <div :if={@new_rule_type == "text_contains"}>
                        <label class="mb-1 block text-xs text-text-muted">Expected text</label>
                        <input
                          type="text"
                          name="text"
                          placeholder="Welcome"
                          class="rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                        />
                      </div>

                      <div :if={@new_rule_type == "element_count"}>
                        <label class="mb-1 block text-xs text-text-muted">Operator</label>
                        <select
                          name="operator"
                          class="rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none"
                        >
                          <option value=">=">&gt;=</option>
                          <option value="==">==</option>
                          <option value="<=">&lt;=</option>
                        </select>
                      </div>

                      <div :if={@new_rule_type == "element_count"}>
                        <label class="mb-1 block text-xs text-text-muted">Count</label>
                        <input
                          type="number"
                          name="count"
                          min="0"
                          value="1"
                          class="w-16 rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                        />
                      </div>

                      <div :if={@new_rule_type == "http_status"}>
                        <label class="mb-1 block text-xs text-text-muted">Expected status</label>
                        <input
                          type="number"
                          name="status_code"
                          value="200"
                          class="w-20 rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                        />
                      </div>

                      <.button type="submit" variant="soft" size="sm">Add rule</.button>
                    </div>
                  </form>
                </div>

                <div>
                  <h4 class="mb-2 text-xs font-semibold uppercase tracking-wide text-text-muted">Location</h4>
                  <form phx-submit="save_location" class="flex items-end gap-2">
                    <input type="hidden" name="page_id" value={page.id} />
                    <div>
                      <label class="mb-1 block text-xs text-text-muted">Check from</label>
                      <select
                        name="location"
                        class="rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                      >
                        <option
                          :for={{loc_label, val} <- @locations}
                          value={val}
                          selected={val == (page.location || "")}
                        >
                          {loc_label}
                        </option>
                      </select>
                    </div>
                    <.button type="submit" variant="soft" size="sm">Save</.button>
                  </form>
                </div>

                <div>
                  <h4 class="mb-2 text-xs font-semibold uppercase tracking-wide text-text-muted">Suggested rules</h4>
                  <div class="mb-3 flex items-center gap-2">
                    <.button
                      :if={not MapSet.member?(@proposing_page_ids, page.id)}
                      phx-click="propose_checks"
                      phx-value-page_id={page.id}
                      variant="ghost"
                      size="sm"
                    >
                      Analyze page
                    </.button>
                    <span :if={MapSet.member?(@proposing_page_ids, page.id)} class="text-xs text-text-muted">
                      Analyzing page…
                    </span>
                  </div>
                  <div
                    :if={(Map.get(@proposals, page.id) || []) != []}
                    class="space-y-1"
                  >
                    <div
                      :for={{proposal, idx} <- Enum.with_index(Map.get(@proposals, page.id) || [])}
                      class="flex items-center justify-between gap-2 rounded border border-dashed border-border bg-surface px-2.5 py-1.5 text-xs"
                    >
                      <div class="min-w-0 flex items-baseline gap-2">
                        <span class="font-mono text-text">{rule_label(proposal)}</span>
                        <span :if={Map.get(proposal, "_note")} class="text-text-muted">{proposal["_note"]}</span>
                      </div>
                      <div class="flex shrink-0 items-center gap-1.5">
                        <button
                          phx-click="accept_proposal"
                          phx-value-page_id={page.id}
                          phx-value-index={idx}
                          class="font-semibold text-green-600 hover:text-green-700"
                          title="Add rule"
                        >+</button>
                        <button
                          phx-click="dismiss_proposal"
                          phx-value-page_id={page.id}
                          phx-value-index={idx}
                          class="text-text-muted hover:text-red-500"
                          title="Dismiss"
                        >×</button>
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </div>

        <div>
          <h3 class="mb-3 text-sm font-semibold text-text">Add page</h3>

          <div :if={@connections == []} class="text-sm text-text-muted">
            No HTTP connections configured. Add one in Connections first.
          </div>

          <form :if={@connections != []} phx-submit="add_page" class="flex flex-wrap items-end gap-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Name</label>
              <input
                type="text"
                name="name"
                value={@form_name}
                placeholder="Homepage"
                required
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Connection</label>
              <select
                name="connection_id"
                class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
              >
                <option :for={conn <- @connections} value={conn.id}>{conn.name}</option>
              </select>
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Path</label>
              <input
                type="text"
                name="path"
                value={@form_path}
                placeholder="/about"
                required
                class="block w-28 rounded-lg border border-border bg-surface px-3 py-2 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Full URL</label>
              <input
                type="url"
                name="url"
                value={@form_url}
                placeholder="https://example.com/about"
                required
                class="block w-64 rounded-lg border border-border bg-surface px-3 py-2 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <.button type="submit" variant="soft" size="sm">Add page</.button>
          </form>
        </div>
      </div>

      <div :if={@tab == "run_config"} class="space-y-8">
        <form phx-submit="save_run_config" class="space-y-6">
          <div>
            <h3 class="mb-3 text-sm font-semibold text-text">View profiles</h3>
            <div class="flex flex-wrap gap-3">
              <label :for={profile <- @view_profiles} class="flex items-center gap-2 text-sm text-text">
                <input
                  type="checkbox"
                  name="view_profiles[]"
                  value={profile}
                  checked={profile in @selected_profiles}
                  class="rounded border-border text-primary focus:ring-primary/50"
                />
                {profile}
              </label>
            </div>
          </div>

          <div>
            <h3 class="mb-3 text-sm font-semibold text-text">Collect</h3>
            <div class="flex flex-wrap gap-3">
              <label :for={opt <- @collect_options} class="flex items-center gap-2 text-sm text-text">
                <input
                  type="checkbox"
                  name="collect[]"
                  value={opt}
                  checked={opt in @selected_collect}
                  class="rounded border-border text-primary focus:ring-primary/50"
                />
                {opt}
              </label>
            </div>
          </div>

          <div>
            <h3 class="mb-3 text-sm font-semibold text-text">Screenshot storage</h3>
            <div class="flex flex-wrap items-end gap-3">
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Connection</label>
                <select
                  name="screenshot_storage_connection_id"
                  class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
                >
                  <option value="">None</option>
                  <option
                    :for={conn <- @connections}
                    value={conn.id}
                    selected={conn.id == @screenshot_storage_conn}
                  >
                    {conn.name}
                  </option>
                </select>
              </div>
              <div>
                <label class="mb-1.5 block text-sm font-medium text-text-muted">Save when</label>
                <select
                  name="screenshot_storage_when"
                  class="block rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
                >
                  <option value="always" selected={@screenshot_storage_when == "always"}>Always</option>
                  <option value="on_failure" selected={@screenshot_storage_when == "on_failure"}>On failure</option>
                  <option value="never" selected={@screenshot_storage_when == "never"}>Never</option>
                </select>
              </div>
            </div>
          </div>

          <.button type="submit" variant="soft" size="sm">Save run config</.button>
        </form>

        <div class="border-t border-border pt-6">
          <h3 class="mb-1 text-sm font-semibold text-text">View profile configuration</h3>
          <p class="mb-4 text-xs text-text-muted">
            Set cookies, headers, and locale per view profile for authenticated monitoring.
          </p>

          <div class="space-y-2">
            <div :for={profile <- @selected_profiles} class="rounded-lg border border-border">
              <button
                phx-click="toggle_profile_panel"
                phx-value-profile={profile}
                class="flex w-full items-center justify-between px-3 py-2.5 text-sm text-left"
              >
                <span class="font-medium text-text">{profile}</span>
                <span class="text-xs text-text-muted">
                  {if Map.get(@view_profile_configs, profile), do: "configured", else: "default"}
                </span>
              </button>

              <div :if={@expanded_profile == profile} class="border-t border-border px-4 py-4">
                <% pc = Map.get(@view_profile_configs, profile) || %{} %>
                <form phx-submit="save_view_profile_config" class="space-y-3">
                  <input type="hidden" name="profile" value={profile} />
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">
                      Cookies (raw Cookie header)
                    </label>
                    <input
                      type="text"
                      name="cookies"
                      value={Map.get(pc, "cookies", "")}
                      placeholder="session=abc; csrf=xyz"
                      class="block w-full rounded border border-border bg-surface px-2.5 py-1.5 font-mono text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                    />
                  </div>
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Locale</label>
                    <input
                      type="text"
                      name="locale"
                      value={Map.get(pc, "locale", "")}
                      placeholder="en-US"
                      class="block w-32 rounded border border-border bg-surface px-2.5 py-1.5 text-xs text-text focus:outline-none focus:ring-1 focus:ring-primary/50"
                    />
                  </div>
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Custom headers</label>
                    <div class="space-y-1">
                      <% headers = Map.get(pc, "headers") || %{} %>
                      <div :for={{k, v} <- headers} class="flex gap-2">
                        <input
                          type="text"
                          name="header_name[]"
                          value={k}
                          placeholder="X-Header"
                          class="w-40 rounded border border-border bg-surface px-2 py-1 font-mono text-xs text-text focus:outline-none"
                        />
                        <input
                          type="text"
                          name="header_value[]"
                          value={v}
                          placeholder="value"
                          class="flex-1 rounded border border-border bg-surface px-2 py-1 font-mono text-xs text-text focus:outline-none"
                        />
                      </div>
                      <div class="flex gap-2">
                        <input
                          type="text"
                          name="header_name[]"
                          placeholder="X-Header"
                          class="w-40 rounded border border-border bg-surface px-2 py-1 font-mono text-xs text-text focus:outline-none"
                        />
                        <input
                          type="text"
                          name="header_value[]"
                          placeholder="value"
                          class="flex-1 rounded border border-border bg-surface px-2 py-1 font-mono text-xs text-text focus:outline-none"
                        />
                      </div>
                    </div>
                  </div>
                  <.button type="submit" variant="soft" size="sm">Save profile config</.button>
                </form>
              </div>
            </div>
          </div>
        </div>

        <div class="border-t border-border pt-6">
          <h3 class="mb-3 text-sm font-semibold text-text">Schedule</h3>
          <form phx-submit="save_schedule" class="flex items-end gap-3">
            <div>
              <label class="mb-1.5 block text-sm font-medium text-text-muted">Cron expression</label>
              <input
                type="text"
                name="cron"
                value={@cron}
                placeholder="0 * * * * (hourly)"
                class="block w-56 rounded-lg border border-border bg-surface px-3 py-2 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
              />
            </div>
            <.button type="submit" variant="soft" size="sm">Save</.button>
            <span :if={@cron != ""} class="text-xs text-text-muted self-center">
              Leave blank to remove schedule.
            </span>
          </form>
        </div>
      </div>
    </.application_frame>
    """
  end

  defp load_pages(socket) do
    assign(socket, :pages, Pages.list(socket.assigns.instance.id))
  end

  defp first_connection_id([%{id: id} | _]), do: id
  defp first_connection_id([]), do: nil

  defp schedule_cron([%{cron_expression: cron} | _]), do: cron
  defp schedule_cron(_), do: ""

  defp invoke_update_check(instance, page_id, attrs) do
    Runtime.invoke_operation(
      instance.actor_id,
      instance.id,
      "website_health.update_check",
      Map.put(attrs, "page_id", page_id),
      approved: true
    )
  end

  defp build_rule(%{"type" => "selector_exists", "selector" => sel}) when sel != "" do
    %{"type" => "selector_exists", "selector" => sel}
  end

  defp build_rule(%{"type" => "text_contains", "selector" => sel, "text" => text})
       when sel != "" and text != "" do
    %{"type" => "text_contains", "selector" => sel, "text" => text}
  end

  defp build_rule(%{
         "type" => "element_count",
         "selector" => sel,
         "operator" => op,
         "count" => count_str
       })
       when sel != "" do
    case Integer.parse(count_str) do
      {count, ""} ->
        %{"type" => "element_count", "selector" => sel, "operator" => op, "value" => count}

      _ ->
        nil
    end
  end

  defp build_rule(%{"type" => "wait_for_selector", "selector" => sel}) when sel != "" do
    %{"type" => "wait_for_selector", "selector" => sel}
  end

  defp build_rule(%{"type" => "no_js_errors"}) do
    %{"type" => "no_js_errors"}
  end

  defp build_rule(%{"type" => "http_status", "status_code" => code_str}) do
    case Integer.parse(code_str) do
      {code, ""} -> %{"type" => "http_status", "expected" => code}
      _ -> nil
    end
  end

  defp build_rule(_), do: nil

  defp rule_label(%{"type" => "selector_exists", "selector" => sel}),
    do: "selector_exists: #{sel}"

  defp rule_label(%{"type" => "text_contains", "selector" => sel, "text" => text}),
    do: ~s|text_contains: #{sel} = "#{text}"|

  defp rule_label(%{"type" => "element_count", "selector" => sel, "operator" => op, "value" => val}),
    do: "element_count: #{sel} #{op} #{val}"

  defp rule_label(%{"type" => "wait_for_selector", "selector" => sel}),
    do: "wait_for_selector: #{sel}"

  defp rule_label(%{"type" => "no_js_errors"}), do: "no_js_errors"
  defp rule_label(%{"type" => "http_status", "expected" => code}), do: "http_status: #{code}"
  defp rule_label(rule), do: inspect(rule)

  defp rule_type_label("selector_exists"), do: "Selector exists"
  defp rule_type_label("text_contains"), do: "Text contains"
  defp rule_type_label("element_count"), do: "Element count"
  defp rule_type_label("wait_for_selector"), do: "Wait for selector"
  defp rule_type_label("no_js_errors"), do: "No JS errors"
  defp rule_type_label("http_status"), do: "HTTP status"
  defp rule_type_label(t), do: t

  defp update_page_proposals(instance, proposals_map) do
    Runtime.invoke_operation(
      instance.actor_id,
      instance.id,
      "website_health.update_config",
      %{"page_proposals" => proposals_map},
      approved: true
    )
  end
end

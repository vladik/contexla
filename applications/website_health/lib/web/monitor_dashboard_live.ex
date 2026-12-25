defmodule Contexla.Applications.WebsiteHealth.Web.MonitorDashboardLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime}
  alias Contexla.Applications.WebsiteHealth.{Monitors, Pages, Runs, HealthIssues}

  @poll_interval 2_000

  @view_profiles ~w[desktop desktop_hd desktop_retina desktop_dark mobile mobile_dark tablet]
  @collect_options ~w[screenshot accessibility inspect_links console_errors]
  @rule_types ~w[selector_exists text_contains element_count wait_for_selector no_js_errors http_status response_time_ms]
  @locations [{"Any (default)", ""}, {"US East", "us-east-1"}, {"EU West", "eu-west-1"}, {"AP Southeast", "ap-southeast-1"}]

  @intervals [
    {"Off (manual only)", "off"},
    {"Every 5 min", "5m"},
    {"Every 15 min", "15m"},
    {"Every 30 min", "30m"},
    {"Every hour", "1h"},
    {"Every 3 hours", "3h"},
    {"Every 6 hours", "6h"},
    {"Every 12 hours", "12h"},
    {"Daily", "24h"}
  ]

  @interval_to_cron %{
    "5m" => "*/5 * * * *",
    "15m" => "*/15 * * * *",
    "30m" => "*/30 * * * *",
    "1h" => "0 * * * *",
    "3h" => "0 */3 * * *",
    "6h" => "0 */6 * * *",
    "12h" => "0 */12 * * *",
    "24h" => "0 0 * * *"
  }

  @cron_to_interval Map.new(@interval_to_cron, fn {k, v} -> {v, k} end)

  @impl true
  def mount(_params, %{"instance" => data} = session, socket) do
    instance = Instance.from_session!(data)
    monitor_id = get_in(session, ["surface_params", "monitor_id"])
    initial_tab = get_in(session, ["surface_params", "tab"]) || "overview"
    connections = Runtime.list_connections()

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:monitor, nil)
      |> assign(:tab, initial_tab)
      |> assign(:interval, "off")
      |> assign(:connections, connections)
      |> assign(:pages, [])
      |> assign(:latest, %{})
      |> assign(:history, %{})
      |> assign(:latest_run, nil)
      |> assign(:recent_runs, [])
      |> assign(:selected_page_id, nil)
      |> assign(:add_page_form_open, false)
      |> assign(:sitemap_importing, false)
      |> assign(:sitemap_entries, nil)
      |> assign(:issues, [])
      |> assign(:endpoint_results, [])
      |> assign(:new_rule_type, "selector_exists")
      |> assign(:new_global_rule_type, "selector_exists")
      |> assign(:view_profiles, @view_profiles)
      |> assign(:collect_options, @collect_options)
      |> assign(:rule_types, @rule_types)
      |> assign(:locations, @locations)
      |> assign(:intervals, @intervals)
      |> assign(:breadcrumbs, [
        %{label: "Applications", href: "/applications"},
        %{label: instance.name, href: "/applications/#{instance.id}"},
        %{label: "Monitor", href: nil}
      ])

    socket =
      case monitor_id && Monitors.get(monitor_id, instance.id) do
        {:ok, monitor} ->
          schedules = Runtime.list_schedules(monitor_id, instance.id)
          cron = schedule_cron(schedules)
          interval = Map.get(@cron_to_interval, String.trim(cron), "off")

          socket
          |> assign(:monitor, monitor)
          |> assign(:interval, interval)
          |> assign(:breadcrumbs, [
            %{label: "Applications", href: "/applications"},
            %{label: instance.name, href: "/applications/#{instance.id}"},
            %{label: monitor.name, href: nil}
          ])
          |> load_state()

        _ ->
          push_navigate(socket, to: "/applications/#{instance.id}")
      end

    if Phoenix.LiveView.connected?(socket) do
      Runtime.subscribe("website_health:#{instance.id}")
      if run_active?(socket.assigns[:latest_run]), do: Process.send_after(self(), :poll, @poll_interval)
    end

    {:ok, socket}
  end

  # ── Events ────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("clear-flash", %{"key" => key}, socket) do
    {:noreply, clear_flash(socket, key)}
  end

  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, :tab, tab)}
  end

  # Overview
  def handle_event("run_monitor", _params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor

    case Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.run_monitor", %{"monitor_id" => monitor.id}, approved: true) do
      {:ok, _, _} ->
        socket = socket |> load_state() |> put_flash(:info, "Run queued.")
        if run_active?(socket.assigns.latest_run), do: Process.send_after(self(), :poll, @poll_interval)
        {:noreply, socket}

      {:error, reason, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}
      {:error, reason}    -> {:noreply, put_flash(socket, :error, "Could not start: #{inspect(reason)}")}
    end
  end

  # Pages tab
  def handle_event("select_page", %{"id" => id}, socket) do
    selected = if socket.assigns.selected_page_id == id, do: nil, else: id
    {:noreply, assign(socket, :selected_page_id, selected)}
  end

  def handle_event("toggle_add_page_form", _params, socket) do
    {:noreply, assign(socket, :add_page_form_open, not socket.assigns.add_page_form_open)}
  end

  def handle_event("add_page", params, socket) do
    %{"name" => name, "path" => path} = params
    url = Map.get(params, "url", "")
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    base = %{"name" => name, "path" => path, "monitor_id" => monitor.id}
    attrs = if url == "", do: base, else: Map.put(base, "url", url)

    case Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.add_page", attrs, approved: true) do
      {:ok, %{"page_id" => page_id}, _} ->
        {:noreply, socket |> assign(:add_page_form_open, false) |> assign(:selected_page_id, page_id) |> load_state() |> put_flash(:info, "Page added.")}
      {:ok, _, _} ->
        {:noreply, socket |> assign(:add_page_form_open, false) |> load_state() |> put_flash(:info, "Page added.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("remove_page", %{"id" => page_id}, socket) do
    instance = socket.assigns.instance
    case Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.remove_page", %{"page_id" => page_id}, approved: true) do
      {:ok, _, _} ->
        selected = if socket.assigns.selected_page_id == page_id, do: nil, else: socket.assigns.selected_page_id
        {:noreply, socket |> assign(:selected_page_id, selected) |> load_state() |> put_flash(:info, "Page removed.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("import_sitemap", _params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    case Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.import_sitemap", %{"monitor_id" => monitor.id}, approved: true) do
      {:ok, _, _}    -> {:noreply, socket |> assign(:sitemap_importing, true) |> assign(:sitemap_entries, nil) |> put_flash(:info, "Fetching sitemap…")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Import failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("toggle_sitemap_entry", %{"path" => path}, socket) do
    entries =
      Enum.map(socket.assigns.sitemap_entries || [], fn e ->
        if e["path"] == path, do: Map.update!(e, "selected", &(!&1)), else: e
      end)
    {:noreply, assign(socket, :sitemap_entries, entries)}
  end

  def handle_event("add_sitemap_pages", _params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    selected = Enum.filter(socket.assigns.sitemap_entries || [], & &1["selected"])

    count =
      Enum.reduce(selected, 0, fn entry, acc ->
        case Runtime.invoke_operation(
               instance.actor_id, instance.id, "website_health.add_page",
               %{"monitor_id" => monitor.id, "name" => entry["name"], "path" => entry["path"]},
               approved: true
             ) do
          {:ok, _, _} -> acc + 1
          _ -> acc
        end
      end)

    msg = if count == 0, do: "No pages added.", else: "#{count} page(s) added."
    {:noreply, socket |> assign(:sitemap_entries, nil) |> load_state() |> put_flash(:info, msg)}
  end

  def handle_event("dismiss_sitemap", _params, socket) do
    {:noreply, assign(socket, :sitemap_entries, nil)}
  end

  # Checks tab — per-page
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
        {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Check added.")}
        {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
        {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
      end
    else
      {:noreply, put_flash(socket, :error, "Invalid check parameters.")}
    end
  end

  def handle_event("remove_rule", %{"page_id" => page_id, "index" => index_str}, socket) do
    instance = socket.assigns.instance
    page = Enum.find(socket.assigns.pages, &(&1.id == page_id))
    new_rules = List.delete_at(page.rules || [], String.to_integer(index_str))
    case invoke_update_check(instance, page_id, %{"rules" => new_rules}) do
      {:ok, _, _}    -> {:noreply, socket |> load_state() |> put_flash(:info, "Check removed.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  # Checks tab — global
  def handle_event("new_global_rule_type_changed", %{"type" => type}, socket) do
    {:noreply, assign(socket, :new_global_rule_type, type)}
  end

  def handle_event("add_global_rule", params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    rule = build_rule(params)
    if rule do
      new_rules = (monitor.global_rules || []) ++ [rule]
      case invoke_update_monitor(instance, monitor.id, %{"global_rules" => new_rules}) do
        {:ok, _, _} ->
          {:ok, fresh} = Monitors.get(monitor.id, instance.id)
          {:noreply, socket |> assign(:monitor, fresh) |> put_flash(:info, "Check added.")}
        {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
        {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
      end
    else
      {:noreply, put_flash(socket, :error, "Invalid check parameters.")}
    end
  end

  def handle_event("remove_global_rule", %{"index" => index_str}, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    new_rules = List.delete_at(monitor.global_rules || [], String.to_integer(index_str))
    case invoke_update_monitor(instance, monitor.id, %{"global_rules" => new_rules}) do
      {:ok, _, _} ->
        {:ok, fresh} = Monitors.get(monitor.id, instance.id)
        {:noreply, socket |> assign(:monitor, fresh) |> put_flash(:info, "Check removed.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_location", %{"page_id" => page_id, "location" => location}, socket) do
    instance = socket.assigns.instance
    case invoke_update_check(instance, page_id, %{"location" => location}) do
      {:ok, _, _}    -> {:noreply, socket |> load_state() |> put_flash(:info, "Location saved.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  # Schedule tab
  def handle_event("save_schedule", %{"interval" => interval}, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    cron = Map.get(@interval_to_cron, interval, "")

    result =
      if cron == "" do
        Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.delete_schedule", %{"monitor_id" => monitor.id}, approved: true)
      else
        Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.update_schedule", %{"monitor_id" => monitor.id, "cron_expression" => cron}, approved: true)
      end

    case result do
      {:ok, _, _} ->
        msg = if cron == "", do: "Schedule disabled.", else: "Schedule saved."
        {:noreply, socket |> assign(:interval, interval) |> put_flash(:info, msg)}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  # Settings tab
  def handle_event("save_monitor_settings", params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    profiles = Map.get(params, "view_profiles") || []
    collect = Map.get(params, "collect") || []
    connection_id = Map.get(params, "connection_id", "")

    notification_group_id = Map.get(params, "notification_group_id", "") |> String.trim()
    raw_configs = Map.get(params, "view_profile_configs", %{})
    view_profile_configs = parse_profile_configs(raw_configs)

    attrs = %{
      "base_url" => Map.get(params, "base_url", monitor.base_url || ""),
      "connection_id" => if(connection_id == "", do: nil, else: connection_id),
      "view_profiles" => profiles,
      "collect" => collect,
      "screenshot_storage_connection_id" => Map.get(params, "screenshot_storage_connection_id"),
      "screenshot_storage_when" => Map.get(params, "screenshot_storage_when") || "always",
      "notification_group_id" => if(notification_group_id == "", do: nil, else: notification_group_id),
      "view_profile_configs" => view_profile_configs
    }

    case invoke_update_monitor(instance, monitor.id, attrs) do
      {:ok, _, _} ->
        {:ok, fresh} = Monitors.get(monitor.id, instance.id)
        {:noreply, socket |> assign(:monitor, fresh) |> put_flash(:info, "Settings saved.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r}    -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  # ── Info ──────────────────────────────────────────────────────────────────

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    {:noreply, load_state(socket)}
  end

  def handle_info(:poll, socket) do
    socket = load_state(socket)
    if run_active?(socket.assigns.latest_run), do: Process.send_after(self(), :poll, @poll_interval)
    {:noreply, socket}
  end

  def handle_info({:sitemap_discovered, _mid, entries}, socket) do
    entries_with_selection = Enum.map(entries, fn e -> Map.put(e, "selected", true) end)
    {:noreply, socket |> assign(:sitemap_importing, false) |> assign(:sitemap_entries, entries_with_selection)}
  end

  def handle_info({:sitemap_error, _mid, msg}, socket) do
    {:noreply, socket |> assign(:sitemap_importing, false) |> put_flash(:error, msg)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ── Render ────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    assigns =
      assigns
      |> assign(:availability_pct, availability_pct(assigns.history))

    ~H"""
    <.application_frame
      id="monitor-dashboard"
      icon="hero-globe-alt"
      title={@monitor.name}
      subtitle={tab_label(@tab)}
      flash={assigns[:flash]}
    >
      <:actions>
        <.button
          phx-click="run_monitor"
          variant="soft"
          size="sm"
          disabled={run_active?(@latest_run)}
        >
          {if run_active?(@latest_run), do: "Running…", else: "Run now"}
        </.button>
      </:actions>
      <:navigation>
        <.tabs id="instance-nav">
          <:tab label="Monitors" icon="hero-squares-2x2" navigate={"/applications/#{@instance.id}"} />
          <:tab label="Runs" icon="hero-queue-list" navigate={"/applications/#{@instance.id}/runs"} />
        </.tabs>
      </:navigation>

      <div class="space-y-5">
        <%!-- Monitor summary line + inner tab bar --%>
        <div class="space-y-3">
          <div class="flex items-center gap-2 text-sm text-text-muted">
            <span class={["inline-block h-2 w-2 rounded-full", overall_dot(@monitor)]} />
            <span :if={@monitor.base_url} class="font-mono">{@monitor.base_url}</span>
            <span :if={!@monitor.base_url} class="italic">No base URL</span>
            <span class="text-text-muted/40">·</span>
            <span>{length(@pages)} page{if length(@pages) == 1, do: "", else: "s"}</span>
            <span class="text-text-muted/40">·</span>
            <span>{interval_label(@interval)}</span>
          </div>

          <div class="flex gap-5 border-b border-border">
            <button :for={{id, label} <- [{"overview","Overview"},{"pages","Pages"},{"checks","Checks"},{"schedule","Schedule"},{"issues","Issues"},{"settings","Settings"}]}
              phx-click="switch_tab" phx-value-tab={id}
              class={inner_tab_cls(@tab, id)}>
              {label}{if id == "issues" and @issues != [], do: " (#{length(@issues)})", else: ""}
            </button>
          </div>
        </div>

        <%!-- ═══ OVERVIEW ═══ --%>
        <div :if={@tab == "overview"} class="space-y-5">
          <div class="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <.stat label="Availability" value={if @availability_pct, do: "#{@availability_pct}%", else: "—"} hint={if(@availability_pct, do: "last 24 h", else: "no data yet")} />
            <.stat label="Pages" value={to_string(length(@pages))} />
            <.stat label="Failing" value={to_string(failing_count(@pages))} hint={if failing_count(@pages) == 0 and @pages != [], do: "all healthy", else: nil} />
            <.stat label="Avg response" value={avg_response(@latest)} hint="last check per page" />
          </div>

          <div :if={run_active?(@latest_run)} class="rounded-lg border border-border bg-surface p-4">
            <div class="mb-2 flex items-center justify-between text-sm">
              <span class="font-medium text-text">Run in progress</span>
              <span class="text-text-muted">{@latest_run.jobs_completed || 0} / {@latest_run.jobs_total || 0} pages</span>
            </div>
            <div class="h-1.5 w-full overflow-hidden rounded-full bg-surface-raised">
              <div class="h-1.5 rounded-full bg-primary transition-all duration-500" style={"width: #{progress_pct(@latest_run)}%"} />
            </div>
          </div>

          <div :if={failing_count(@pages) > 0} class="rounded-lg border border-red-200 bg-red-50 dark:border-red-900/50 dark:bg-red-950/20">
            <div class="border-b border-red-200 px-4 py-2.5 dark:border-red-900/50">
              <span class="text-sm font-semibold text-red-900 dark:text-red-400">Failing pages</span>
            </div>
            <div class="divide-y divide-red-100 dark:divide-red-900/30">
              <div :for={page <- failing_pages(@pages)} class="flex items-center justify-between gap-3 px-4 py-3">
                <div class="flex min-w-0 items-center gap-3">
                  <span class="h-1.5 w-1.5 shrink-0 rounded-full bg-red-500" />
                  <span class="text-sm font-medium text-text">{page.name}</span>
                  <span class="font-mono text-xs text-text-muted">{page.path}</span>
                </div>
                <span class="shrink-0 text-xs text-red-700 dark:text-red-400">
                  {failure_detail(Map.get(@latest, page.id))}
                </span>
              </div>
            </div>
          </div>

          <div :if={@pages == []} class="rounded-lg border border-dashed border-border bg-surface p-8 text-center">
            <p class="text-sm text-text-muted">No pages configured yet.</p>
            <button phx-click="switch_tab" phx-value-tab="pages" class="mt-2 text-sm font-medium text-primary hover:underline">
              Add pages →
            </button>
          </div>

          <div :if={@pages != []}>
            <div class="mb-1.5 grid grid-cols-[1.5rem_1fr_7rem_6rem_7rem] gap-3 px-3 py-1 text-xs font-medium uppercase tracking-wide text-text-muted">
              <span /><span>Page</span><span>24 h</span><span class="text-right">Response</span><span class="text-right">Last checked</span>
            </div>
            <div class="divide-y divide-border rounded-xl border border-border">
              <div :for={page <- @pages} class="grid grid-cols-[1.5rem_1fr_7rem_6rem_7rem] items-center gap-3 px-3 py-3">
                <span class={["h-2 w-2 rounded-full", page_dot(page.health_state)]} />
                <div class="min-w-0">
                  <div class="font-medium text-text">{page.name}</div>
                  <div class="font-mono text-xs text-text-muted">{page.path}</div>
                </div>
                <div class="flex items-center gap-px">
                  <% ph = Map.get(@history, page.id, []) %>
                  <%= if ph == [] do %>
                    <span :for={_i <- 1..20} class="inline-block h-4 w-1 rounded-sm bg-surface-raised" />
                  <% else %>
                    <span :for={check <- Enum.take(ph, -20)}
                      class={["inline-block h-4 w-1 rounded-sm", history_bar_cls(check.verdict)]}
                      title={format_dt(check.checked_at)} />
                  <% end %>
                </div>
                <div class="text-right text-sm text-text-muted">
                  {case Map.get(@latest, page.id) do %{response_time_ms: ms} when is_integer(ms) -> "#{ms} ms"; _ -> "—" end}
                </div>
                <div class="text-right text-xs text-text-muted">
                  {case Map.get(@latest, page.id) do %{checked_at: at} -> format_dt(at); _ -> "Never" end}
                </div>
              </div>
            </div>
          </div>

          <div :if={@recent_runs != []}>
            <h3 class="mb-2 text-xs font-medium uppercase tracking-wide text-text-muted">Recent runs</h3>
            <div class="divide-y divide-border rounded-xl border border-border">
              <.link :for={run <- @recent_runs}
                navigate={"/applications/#{@instance.id}/monitor_runs?monitor_id=#{@monitor.id}&run_id=#{run.id}"}
                class="flex items-center justify-between gap-3 px-3 py-2.5 text-sm hover:bg-surface-raised">
                <div class="flex items-center gap-2.5">
                  <span class={["h-2 w-2 rounded-full", run_dot(run.status)]} />
                  <span class="text-text">{run_label(run.status)}</span>
                  <span :if={run.summary} class="text-xs text-text-muted">· {get_in(run.summary, ["pages_checked"]) || 0} pages</span>
                </div>
                <span class="text-xs text-text-muted">{format_dt(run.started_at)}</span>
              </.link>
            </div>
          </div>

          <div :if={@endpoint_results != []}>
            <h3 class="mb-2 text-xs font-medium uppercase tracking-wide text-text-muted">Endpoint probes</h3>
            <div class="divide-y divide-border rounded-xl border border-border">
              <div :for={result <- @endpoint_results}
                class="grid grid-cols-[1.5rem_1fr_7rem_7rem] items-center gap-3 px-3 py-2.5">
                <span class={["h-2 w-2 rounded-full", verdict_dot(result.health_verdict)]} />
                <div class="min-w-0">
                  <div class="text-sm font-medium text-text">{probe_label(result.operation)}</div>
                  <div class="font-mono text-xs text-text-muted truncate">{result.backend_identity}</div>
                </div>
                <span class={["text-xs font-medium", verdict_text_cls(result.health_verdict)]}>
                  {probe_verdict_label(result.operation, result)}
                </span>
                <span class="text-right text-xs text-text-muted">{format_dt(result.checked_at)}</span>
              </div>
            </div>
          </div>
        </div>

        <%!-- ═══ PAGES ═══ --%>
        <div :if={@tab == "pages"}>
          <.list_detail list_label="Pages" detail_label="Page checks">
            <:list>
              <div class="flex items-center justify-between gap-2 border-b border-border px-4 py-3">
                <span class="text-sm font-semibold text-text">Pages</span>
                <div class="flex items-center gap-2">
                  <.button phx-click="import_sitemap" variant="ghost" size="sm" disabled={@sitemap_importing}>
                    {if @sitemap_importing, do: "Importing…", else: "Import sitemap"}
                  </.button>
                  <.button phx-click="toggle_add_page_form" size="sm">Add page</.button>
                </div>
              </div>

              <div :if={@add_page_form_open} class="border-b border-border bg-surface-raised p-4">
                <form phx-submit="add_page" class="space-y-3">
                  <div class="grid grid-cols-2 gap-3">
                    <div>
                      <label class="mb-1 block text-xs font-medium text-text-muted">Name</label>
                      <input type="text" name="name" placeholder="Homepage" required class="w-full rounded border border-border bg-surface px-2.5 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                    </div>
                    <div>
                      <label class="mb-1 block text-xs font-medium text-text-muted">Path</label>
                      <input type="text" name="path" placeholder="/" class="w-full rounded border border-border bg-surface px-2.5 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                    </div>
                  </div>
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Full URL override <span class="font-normal">(optional)</span></label>
                    <input type="url" name="url" placeholder="https://…" class="w-full rounded border border-border bg-surface px-2.5 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                  </div>
                  <div class="flex justify-end gap-2">
                    <.button type="button" phx-click="toggle_add_page_form" variant="ghost" size="sm">Cancel</.button>
                    <.button type="submit" size="sm">Add page</.button>
                  </div>
                </form>
              </div>

              <div :if={@sitemap_entries != nil} class="border-b border-border bg-amber-50 dark:bg-amber-950/20 p-4">
                <div class="mb-3 flex items-center justify-between">
                  <div>
                    <h4 class="text-sm font-semibold text-text">Sitemap import</h4>
                    <p class="text-xs text-text-muted">{length(@sitemap_entries)} new page(s) found — select to add</p>
                  </div>
                  <div class="flex items-center gap-2">
                    <.button phx-click="dismiss_sitemap" variant="ghost" size="sm">Dismiss</.button>
                    <.button phx-click="add_sitemap_pages" size="sm"
                      disabled={Enum.none?(@sitemap_entries, & &1["selected"])}>
                      Add selected ({Enum.count(@sitemap_entries, & &1["selected"])})
                    </.button>
                  </div>
                </div>
                <div class="max-h-64 overflow-y-auto space-y-1">
                  <label :for={entry <- @sitemap_entries}
                    class="flex cursor-pointer items-center gap-3 rounded px-2 py-1.5 hover:bg-amber-100 dark:hover:bg-amber-900/20">
                    <input
                      type="checkbox"
                      checked={entry["selected"]}
                      phx-click="toggle_sitemap_entry"
                      phx-value-path={entry["path"]}
                      class="rounded border-border text-primary"
                    />
                    <span class="font-mono text-sm text-text">{entry["path"]}</span>
                    <span class="text-xs text-text-muted">{entry["name"]}</span>
                  </label>
                </div>
              </div>

              <div :if={@pages == [] and not @add_page_form_open and is_nil(@sitemap_entries)} class="p-6 text-center text-sm text-text-muted">
                <p>No pages yet.</p>
                <p class="mt-1">Add pages manually or import from your sitemap.</p>
              </div>

              <div class="divide-y divide-border">
                <button :for={page <- @pages} phx-click="select_page" phx-value-id={page.id}
                  class={["group w-full px-4 py-3 text-left transition-colors hover:bg-surface-raised border-l-2",
                    if(@selected_page_id == page.id, do: "border-primary bg-surface-raised", else: "border-transparent")]}>
                  <div class="flex items-center justify-between gap-2">
                    <div class="min-w-0 flex-1">
                      <div class="text-sm font-medium text-text">{page.name}</div>
                      <div class="font-mono text-xs text-text-muted">{page.path}</div>
                    </div>
                    <div class="flex shrink-0 items-center gap-2">
                      <span :if={page.rules != []} class="inline-flex items-center rounded-full bg-primary/10 px-2 py-0.5 text-xs font-medium text-primary">
                        {length(page.rules)} check{if length(page.rules) == 1, do: "", else: "s"}
                      </span>
                      <span :if={page.rules == []} class="text-xs text-text-muted">No checks</span>
                      <button phx-click="remove_page" phx-value-id={page.id} class="invisible text-text-muted hover:text-red-500 group-hover:visible">×</button>
                    </div>
                  </div>
                </button>
              </div>
            </:list>

            <:detail>
              <% sel = Enum.find(@pages, &(&1.id == @selected_page_id)) %>
              <div :if={is_nil(sel)} class="flex h-full min-h-64 items-center justify-center p-8 text-center">
                <div>
                  <p class="text-sm font-medium text-text">Select a page</p>
                  <p class="mt-1 text-xs text-text-muted">Choose a page to configure its checks.</p>
                  <p class="mt-1 text-xs text-text-muted">
                    Checks for every page live in the
                    <button phx-click="switch_tab" phx-value-tab="checks" class="text-primary hover:underline">Checks tab</button>.
                  </p>
                </div>
              </div>
              <div :if={sel} class="space-y-5 p-5">
                <div>
                  <h3 class="font-semibold text-text">{sel.name}</h3>
                  <p class="font-mono text-xs text-text-muted">{sel.path}</p>
                  <p :if={sel.url} class="mt-0.5 font-mono text-xs text-text-muted">URL: {sel.url}</p>
                </div>

                <div>
                  <h4 class="mb-1 text-sm font-semibold text-text">Page-specific checks</h4>
                  <p class="mb-3 text-xs text-text-muted">Only run on this page.</p>
                  <.check_table
                    rules={sel.rules || []}
                    remove_event="remove_rule"
                    remove_extra={%{"page_id" => sel.id}}
                    add_event="add_rule"
                    type_change_event="new_rule_type_changed"
                    selected_type={@new_rule_type}
                    rule_types={@rule_types}
                    extra_hidden={%{"page_id" => sel.id}}
                  />
                </div>

                <.form_section title="Location" description="Run from a specific region (overrides monitor default).">
                  <form phx-submit="save_location" class="flex items-end gap-2">
                    <input type="hidden" name="page_id" value={sel.id} />
                    <select name="location" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                      <option :for={{loc_label, val} <- @locations} value={val} selected={val == (sel.location || "")}>{loc_label}</option>
                    </select>
                    <.button type="submit" variant="soft" size="sm">Save</.button>
                  </form>
                </.form_section>
              </div>
            </:detail>
          </.list_detail>
        </div>

        <%!-- ═══ CHECKS ═══ --%>
        <div :if={@tab == "checks"}>
          <.panel title="Global checks" description="Applied to every page on each run. For page-specific checks, go to the Pages tab and select a page.">
            <.check_table
              rules={@monitor.global_rules || []}
              remove_event="remove_global_rule"
              remove_extra={%{}}
              add_event="add_global_rule"
              type_change_event="new_global_rule_type_changed"
              selected_type={@new_global_rule_type}
              rule_types={@rule_types}
              extra_hidden={%{}}
            />
          </.panel>
        </div>

        <%!-- ═══ SCHEDULE ═══ --%>
        <div :if={@tab == "schedule"} class="max-w-2xl">
          <.panel title="Check frequency" description="How often to run this monitor automatically. Click to change — saves immediately.">
            <div class="flex flex-wrap gap-2">
              <button :for={{label, val} <- @intervals}
                phx-click="save_schedule" phx-value-interval={val}
                class={["rounded-full border px-4 py-1.5 text-sm font-medium transition-colors",
                  if(val == @interval,
                    do: "border-primary bg-primary text-white",
                    else: "border-border text-text-muted hover:border-primary/50 hover:text-text")]}>
                {label}
              </button>
            </div>
            <p :if={@interval != "off"} class="mt-3 text-xs text-text-muted">
              Runs <strong>{Enum.find_value(@intervals, fn {l, v} -> if v == @interval, do: String.downcase(l) end)}</strong>. Click <strong>Off</strong> to disable.
            </p>
          </.panel>
        </div>

        <%!-- ═══ ISSUES ═══ --%>
        <div :if={@tab == "issues"} class="space-y-4">
          <div :if={@issues == []} class="rounded-lg border border-dashed border-border bg-surface p-8 text-center">
            <div class="flex items-center justify-center gap-2">
              <span class="inline-block h-2 w-2 rounded-full bg-emerald-500" />
              <span class="text-sm text-text-muted">No open issues.</span>
            </div>
          </div>

          <div :if={@issues != []}>
            <div class="mb-1 grid grid-cols-[1.5rem_1fr_7rem_7rem_5rem] gap-3 px-3 py-1 text-xs font-medium uppercase tracking-wide text-text-muted">
              <span /><span>Issue</span><span>First seen</span><span>Last failed</span><span class="text-right">Age</span>
            </div>
            <div class="divide-y divide-border rounded-xl border border-border">
              <div :for={issue <- @issues}
                class="grid grid-cols-[1.5rem_1fr_7rem_7rem_5rem] items-center gap-3 px-3 py-3">
                <span class={["h-2 w-2 rounded-full", issue_dot(issue.severity)]} />
                <div class="min-w-0">
                  <div class="text-sm font-medium text-text">{issue_category_label(issue.category)}</div>
                  <div class="font-mono text-xs text-text-muted">{issue_severity_label(issue.severity)} · {String.slice(issue.fingerprint, 0, 12)}</div>
                </div>
                <span class="text-xs text-text-muted">{format_dt(issue.first_observed_at)}</span>
                <span class="text-xs text-text-muted">{format_dt(issue.last_failed_at)}</span>
                <span class="text-right text-xs text-text-muted">{issue_age(issue)}</span>
              </div>
            </div>
          </div>
        </div>

        <%!-- ═══ SETTINGS ═══ --%>
        <div :if={@tab == "settings"} class="space-y-5">
          <form phx-submit="save_monitor_settings">
            <.form_layout>
              <.form_section title="Connection" description="Pages are opened at base URL + path.">
                <div class="space-y-3">
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Base URL</label>
                    <input type="url" name="base_url" value={@monitor.base_url || ""} placeholder="https://example.com"
                      class="block w-full max-w-md rounded border border-border bg-surface px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                  </div>
                  <div :if={@connections != []}>
                    <label class="mb-1 block text-xs font-medium text-text-muted">HTTP connection <span class="font-normal">(optional — for auth headers)</span></label>
                    <select name="connection_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                      <option value="">None</option>
                      <option :for={conn <- @connections} value={conn.id} selected={conn.id == @monitor.connection_id}>{conn.name}</option>
                    </select>
                  </div>
                </div>
              </.form_section>

              <.form_section title="Browser profiles" description="Which viewports to simulate on each run.">
                <div class="flex flex-wrap gap-3">
                  <label :for={profile <- @view_profiles} class="flex cursor-pointer items-center gap-2 text-sm text-text">
                    <input type="checkbox" name="view_profiles[]" value={profile} checked={profile in (@monitor.view_profiles || ["desktop"])} class="rounded border-border text-primary" />
                    {profile}
                  </label>
                </div>
              </.form_section>

              <.form_section title="What to collect" description="Data gathered on each page during a run.">
                <div class="flex flex-wrap gap-3">
                  <label :for={opt <- @collect_options} class="flex cursor-pointer items-center gap-2 text-sm text-text">
                    <input type="checkbox" name="collect[]" value={opt} checked={opt in (@monitor.collect || ["screenshot", "inspect_links", "console_errors"])} class="rounded border-border text-primary" />
                    {collect_label(opt)}
                  </label>
                </div>
              </.form_section>

              <.form_section title="Per-profile config" description="Locale, cookies, and extra headers applied per viewport on each run.">
                <div class="space-y-5">
                  <div :for={profile <- @monitor.view_profiles || ["desktop"]} class="rounded-lg border border-border p-4">
                    <h5 class="mb-3 text-xs font-semibold uppercase tracking-wide text-text-muted">{profile}</h5>
                    <div class="space-y-3">
                      <div>
                        <label class="mb-1 block text-xs font-medium text-text-muted">Locale</label>
                        <input
                          type="text"
                          name={"view_profile_configs[#{profile}][locale]"}
                          value={get_in(@monitor.view_profile_configs, [profile, "locale"]) || ""}
                          placeholder="e.g. en-US, fr-FR"
                          class="w-full max-w-xs rounded border border-border bg-surface px-2.5 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                        />
                      </div>
                      <div>
                        <label class="mb-1 block text-xs font-medium text-text-muted">
                          Cookies <span class="font-normal">(JSON array: <code>[{"name":"x","value":"y"}]</code>)</span>
                        </label>
                        <textarea
                          name={"view_profile_configs[#{profile}][cookies]"}
                          rows="2"
                          placeholder='[{"name": "session", "value": "abc"}]'
                          class="w-full rounded border border-border bg-surface px-2.5 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                        ><%= get_in(@monitor.view_profile_configs, [profile, "cookies"]) || "" %></textarea>
                      </div>
                      <div>
                        <label class="mb-1 block text-xs font-medium text-text-muted">
                          Extra headers <span class="font-normal">(JSON object: <code>{"X-Header": "value"}</code>)</span>
                        </label>
                        <textarea
                          name={"view_profile_configs[#{profile}][headers]"}
                          rows="2"
                          placeholder='{"X-Custom-Header": "value"}'
                          class="w-full rounded border border-border bg-surface px-2.5 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                        ><%= get_in(@monitor.view_profile_configs, [profile, "headers"]) || "" %></textarea>
                      </div>
                    </div>
                  </div>
                </div>
              </.form_section>

              <.form_section title="Screenshot storage" description="Persist screenshots to an external connection.">
                <div class="flex flex-wrap items-end gap-3">
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Connection</label>
                    <select name="screenshot_storage_connection_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none">
                      <option value="">None</option>
                      <option :for={conn <- @connections} value={conn.id} selected={conn.id == @monitor.screenshot_storage_connection_id}>{conn.name}</option>
                    </select>
                  </div>
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Save when</label>
                    <select name="screenshot_storage_when" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none">
                      <option value="always" selected={(@monitor.screenshot_storage_when || "always") == "always"}>Always</option>
                      <option value="on_failure" selected={@monitor.screenshot_storage_when == "on_failure"}>On failure</option>
                      <option value="never" selected={@monitor.screenshot_storage_when == "never"}>Never</option>
                    </select>
                  </div>
                </div>
              </.form_section>

              <.form_section title="Notifications" description="Notification group that receives alerts when issues open or recover.">
                <input
                  type="text"
                  name="notification_group_id"
                  value={@monitor.notification_group_id || ""}
                  placeholder="Group ID"
                  class="block w-full max-w-md rounded border border-border bg-surface px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                />
              </.form_section>

              <:actions>
                <.button type="submit" size="sm">Save settings</.button>
              </:actions>
            </.form_layout>
          </form>
        </div>
      </div>
    </.application_frame>
    """
  end

  # ── Shared check table component ──────────────────────────────────────────

  attr :rules, :list, required: true
  attr :remove_event, :string, required: true
  attr :remove_extra, :map, required: true
  attr :add_event, :string, required: true
  attr :type_change_event, :string, required: true
  attr :selected_type, :string, required: true
  attr :rule_types, :list, required: true
  attr :extra_hidden, :map, required: true

  defp check_table(assigns) do
    ~H"""
    <div class="overflow-hidden rounded-lg border border-border">
      <div class="grid grid-cols-[1fr_1fr_2rem] gap-3 border-b border-border bg-surface-raised px-3 py-2 text-xs font-medium uppercase tracking-wide text-text-muted">
        <span>Check</span><span>Target / Value</span><span />
      </div>
      <div :if={@rules == []} class="px-3 py-4 text-center text-sm text-text-muted">
        No checks yet — add one below.
      </div>
      <div class="divide-y divide-border">
        <div :for={{rule, idx} <- Enum.with_index(@rules)} class="grid grid-cols-[1fr_1fr_2rem] items-center gap-3 px-3 py-2.5">
          <span class="text-sm font-medium text-text">{check_type_label(rule["type"])}</span>
          <span class="font-mono text-sm text-text-muted">{check_value_label(rule)}</span>
          <button
            phx-click={@remove_event}
            {Enum.map(Map.put(@remove_extra, "index", to_string(idx)), fn {k, v} -> {"phx-value-#{k}", v} end)}
            class="text-text-muted/50 hover:text-red-500">×</button>
        </div>
      </div>
      <form phx-submit={@add_event} class="grid grid-cols-[1fr_1fr_auto] items-end gap-3 border-t border-border bg-surface-raised px-3 py-3">
        <%= for {k, v} <- @extra_hidden do %>
          <input type="hidden" name={k} value={v} />
        <% end %>
        <select name="type" phx-change={@type_change_event}
          class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
          <option :for={rt <- @rule_types} value={rt} selected={rt == @selected_type}>{rule_type_label(rt)}</option>
        </select>
        <.check_value_input type={@selected_type} />
        <.button type="submit" size="sm">Add</.button>
      </form>
    </div>
    """
  end

  # Value input — context-aware single cell
  defp check_value_input(%{type: t} = assigns) when t in ~w[no_js_errors console_errors broken_links accessibility_violations] do
    ~H|<span class="py-1.5 text-sm italic text-text-muted">no value needed</span>|
  end

  defp check_value_input(%{type: "selector_exists"} = assigns) do
    ~H|<input type="text" name="selector" placeholder="#nav, .hero" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "wait_for_selector"} = assigns) do
    ~H|<input type="text" name="selector" placeholder="#content" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "text_contains"} = assigns) do
    ~H"""
    <div class="flex gap-1">
      <input type="text" name="selector" placeholder="selector" class="w-1/3 rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none" />
      <input type="text" name="text" placeholder="expected text" class="flex-1 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none" />
    </div>
    """
  end

  defp check_value_input(%{type: "element_count"} = assigns) do
    ~H"""
    <div class="flex gap-1">
      <input type="text" name="selector" placeholder="selector" class="w-1/3 rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none" />
      <select name="operator" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none">
        <option value=">=">≥</option><option value="==">==</option><option value="<=">≤</option>
      </select>
      <input type="number" name="count" value="1" min="0" class="w-16 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none" />
    </div>
    """
  end

  defp check_value_input(%{type: "http_status"} = assigns) do
    ~H|<input type="number" name="status_code" value="200" class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "response_time_ms"} = assigns) do
    ~H"""
    <div class="flex items-center gap-1.5">
      <span class="text-sm text-text-muted">under</span>
      <input type="number" name="threshold" value="2000" min="100" class="w-24 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
      <span class="text-sm text-text-muted">ms</span>
    </div>
    """
  end

  defp check_value_input(assigns) do
    ~H|<input type="text" name="value" placeholder="value" class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  # ── Private helpers ───────────────────────────────────────────────────────

  defp load_state(socket) do
    monitor = socket.assigns.monitor
    pages = Pages.list_for_monitor(monitor.id)
    latest = Pages.latest_results_for_monitor(monitor.id)
    history = Pages.history_per_page(monitor.id, hours: 24)
    latest_run = Runs.latest_for_monitor(monitor.id)
    recent_runs = Runs.list_recent_for_monitor(monitor.id, 5)
    issues = HealthIssues.list_open_for_monitor(monitor.id)
    endpoint_results = Pages.latest_endpoint_results(monitor.id)

    socket
    |> assign(:pages, pages)
    |> assign(:latest, latest)
    |> assign(:history, history)
    |> assign(:latest_run, latest_run)
    |> assign(:recent_runs, recent_runs)
    |> assign(:issues, issues)
    |> assign(:endpoint_results, endpoint_results)
  end

  defp invoke_update_check(instance, page_id, attrs) do
    Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.update_check", Map.put(attrs, "page_id", page_id), approved: true)
  end

  defp invoke_update_monitor(instance, monitor_id, attrs) do
    Runtime.invoke_operation(instance.actor_id, instance.id, "website_health.update_monitor", Map.put(attrs, "monitor_id", monitor_id), approved: true)
  end

  defp availability_pct(history) do
    all = history |> Map.values() |> List.flatten()
    if all == [], do: nil, else: round(Enum.count(all, &(&1.verdict == :healthy)) / length(all) * 100)
  end

  defp failing_pages(pages), do: Enum.filter(pages, fn p -> p.health_state in [:failed, :degraded] end)
  defp failing_count(pages), do: Enum.count(pages, fn p -> p.health_state in [:failed, :degraded] end)
  defp avg_response(latest) do
    times = latest |> Map.values() |> Enum.map(& &1.response_time_ms) |> Enum.reject(&is_nil/1)
    if times == [], do: "—", else: "#{round(Enum.sum(times) / length(times))} ms"
  end

  defp overall_dot(monitor) do
    case monitor.health_state do
      :failed -> "bg-red-500"
      :degraded -> "bg-amber-400"
      :healthy -> "bg-emerald-500"
      _ -> "bg-gray-300"
    end
  end

  defp page_dot(:healthy), do: "bg-emerald-500"
  defp page_dot(:degraded), do: "bg-amber-400"
  defp page_dot(:failed), do: "bg-red-500"
  defp page_dot(_), do: "bg-gray-300"

  defp history_bar_cls(:healthy), do: "bg-emerald-500"
  defp history_bar_cls(:degraded), do: "bg-amber-400"
  defp history_bar_cls(:failed), do: "bg-red-500"
  defp history_bar_cls(_), do: "bg-surface-raised"

  defp verdict_dot(:healthy), do: "bg-emerald-500"
  defp verdict_dot(:degraded), do: "bg-amber-400"
  defp verdict_dot(:failed), do: "bg-red-500"
  defp verdict_dot(_), do: "bg-gray-300"

  defp verdict_text_cls(:healthy), do: "text-emerald-600 dark:text-emerald-400"
  defp verdict_text_cls(:degraded), do: "text-amber-600 dark:text-amber-400"
  defp verdict_text_cls(:failed), do: "text-red-600 dark:text-red-400"
  defp verdict_text_cls(_), do: "text-text-muted"

  defp probe_label("inspect_certificate"), do: "SSL certificate"
  defp probe_label("resolve_dns"), do: "DNS"
  defp probe_label("check_domain_expiry"), do: "Domain expiry"
  defp probe_label(op), do: op

  defp probe_verdict_label("inspect_certificate", %{ssl_expiry_date: date, health_verdict: verdict})
       when not is_nil(date) do
    days = DateTime.diff(date, DateTime.utc_now(:second), :day)

    cond do
      verdict == :failed -> "Expires #{days}d (critical)"
      verdict == :degraded -> "Expires #{days}d (warning)"
      true -> "Valid · expires #{days}d"
    end
  end

  defp probe_verdict_label("inspect_certificate", _), do: "—"

  defp probe_verdict_label("resolve_dns", %{health_verdict: :healthy}), do: "Resolved"
  defp probe_verdict_label("resolve_dns", _), do: "No records"

  defp probe_verdict_label("check_domain_expiry", %{health_verdict: :healthy}), do: "Registered"
  defp probe_verdict_label("check_domain_expiry", %{health_verdict: :degraded}), do: "Expiring soon"
  defp probe_verdict_label("check_domain_expiry", %{health_verdict: :failed}), do: "Expired / unregistered"
  defp probe_verdict_label("check_domain_expiry", _), do: "—"
  defp probe_verdict_label(_, _), do: "—"

  defp issue_dot(:critical), do: "bg-red-500"
  defp issue_dot(:warning), do: "bg-amber-400"
  defp issue_dot(_), do: "bg-gray-300"

  defp issue_severity_label(:critical), do: "Critical"
  defp issue_severity_label(:warning), do: "Warning"
  defp issue_severity_label(s), do: to_string(s)

  defp issue_category_label(:assertion), do: "Assertion failure"
  defp issue_category_label(:ssl), do: "SSL certificate"
  defp issue_category_label(:network), do: "Network error"
  defp issue_category_label(:dns), do: "DNS failure"
  defp issue_category_label(:timeout), do: "Timeout"
  defp issue_category_label(:worker), do: "Infrastructure"
  defp issue_category_label(:performance), do: "Performance"
  defp issue_category_label(c), do: to_string(c)

  defp issue_age(%{first_observed_at: start}) when not is_nil(start) do
    diff = DateTime.diff(DateTime.utc_now(:second), start, :second)

    cond do
      diff < 3600 -> "#{div(diff, 60)}m"
      diff < 86400 -> "#{div(diff, 3600)}h"
      true -> "#{div(diff, 86400)}d"
    end
  end

  defp issue_age(_), do: "—"

  defp failure_detail(%{error: e}) when is_binary(e) and e != "" do
    if String.length(e) > 60, do: String.slice(e, 0, 60) <> "…", else: e
  end
  defp failure_detail(%{assertion_results: results}) when is_list(results) do
    case Enum.find(results, &(&1["passed"] == false)) do
      %{"type" => t} -> "#{t} failed"
      _ -> "Check failed"
    end
  end
  defp failure_detail(_), do: "Check failed"

  defp run_active?(nil), do: false
  defp run_active?(%{status: status}), do: status in [:queued, :running]

  defp progress_pct(%{jobs_total: t, jobs_completed: d}) when is_integer(t) and t > 0, do: round(d / t * 100)
  defp progress_pct(_), do: 0

  defp schedule_cron([%{cron_expression: cron} | _]), do: cron
  defp schedule_cron(_), do: ""

  defp interval_label("5m"), do: "every 5 min"
  defp interval_label("15m"), do: "every 15 min"
  defp interval_label("30m"), do: "every 30 min"
  defp interval_label("1h"), do: "every hour"
  defp interval_label("3h"), do: "every 3 hours"
  defp interval_label("6h"), do: "every 6 hours"
  defp interval_label("12h"), do: "every 12 hours"
  defp interval_label("24h"), do: "daily"
  defp interval_label(_), do: "manual only"

  defp tab_label("overview"), do: "Overview"
  defp tab_label("pages"), do: "Pages"
  defp tab_label("checks"), do: "Checks"
  defp tab_label("schedule"), do: "Schedule"
  defp tab_label("issues"), do: "Issues"
  defp tab_label("settings"), do: "Settings"
  defp tab_label(_), do: ""

  defp inner_tab_cls(current, tab) do
    base = "pb-2 text-sm font-medium border-b-2 "
    if current == tab, do: base <> "border-primary text-primary", else: base <> "border-transparent text-text-muted hover:text-text"
  end

  defp build_rule(%{"type" => "selector_exists", "selector" => s}) when s != "", do: %{"type" => "selector_exists", "selector" => s}
  defp build_rule(%{"type" => "text_contains", "selector" => s, "text" => t}) when s != "" and t != "", do: %{"type" => "text_contains", "selector" => s, "text" => t}
  defp build_rule(%{"type" => "element_count", "selector" => s, "operator" => op, "count" => c}) when s != "" do
    case Integer.parse(c) do
      {n, ""} -> %{"type" => "element_count", "selector" => s, "operator" => op, "value" => n}
      _ -> nil
    end
  end
  defp build_rule(%{"type" => "wait_for_selector", "selector" => s}) when s != "", do: %{"type" => "wait_for_selector", "selector" => s}
  defp build_rule(%{"type" => "no_js_errors"}), do: %{"type" => "no_js_errors"}
  defp build_rule(%{"type" => "http_status", "status_code" => c}) do
    case Integer.parse(c) do
      {n, ""} -> %{"type" => "http_status", "expected" => n}
      _ -> nil
    end
  end
  defp build_rule(%{"type" => "response_time_ms", "threshold" => t}) do
    case Integer.parse(t) do
      {n, ""} -> %{"type" => "response_time_ms", "threshold" => n}
      _ -> nil
    end
  end
  defp build_rule(_), do: nil

  defp check_type_label("selector_exists"), do: "Selector exists"
  defp check_type_label("text_contains"), do: "Text contains"
  defp check_type_label("element_count"), do: "Element count"
  defp check_type_label("wait_for_selector"), do: "Wait for selector"
  defp check_type_label("no_js_errors"), do: "No JS errors"
  defp check_type_label("http_status"), do: "HTTP status"
  defp check_type_label("response_time_ms"), do: "Response time"
  defp check_type_label(t), do: t

  defp check_value_label(%{"type" => "selector_exists", "selector" => s}), do: s
  defp check_value_label(%{"type" => "text_contains", "selector" => s, "text" => t}), do: "#{s} → \"#{t}\""
  defp check_value_label(%{"type" => "element_count", "selector" => s, "operator" => op, "value" => v}), do: "#{s} #{op} #{v}"
  defp check_value_label(%{"type" => "wait_for_selector", "selector" => s}), do: s
  defp check_value_label(%{"type" => "no_js_errors"}), do: "—"
  defp check_value_label(%{"type" => "http_status", "expected" => c}), do: to_string(c)
  defp check_value_label(%{"type" => "response_time_ms", "threshold" => t}), do: "< #{t} ms"
  defp check_value_label(_), do: "—"

  defp rule_type_label("selector_exists"), do: "Selector exists"
  defp rule_type_label("text_contains"), do: "Text contains"
  defp rule_type_label("element_count"), do: "Element count"
  defp rule_type_label("wait_for_selector"), do: "Wait for selector"
  defp rule_type_label("no_js_errors"), do: "No JS errors"
  defp rule_type_label("http_status"), do: "HTTP status"
  defp rule_type_label("response_time_ms"), do: "Response time (ms)"
  defp rule_type_label(t), do: t

  defp collect_label("screenshot"), do: "Screenshots"
  defp collect_label("accessibility"), do: "Accessibility"
  defp collect_label("inspect_links"), do: "Link inspection"
  defp collect_label("console_errors"), do: "Console errors"
  defp collect_label(t), do: t

  defp run_dot(:succeeded), do: "bg-emerald-500"
  defp run_dot(:failed), do: "bg-red-500"
  defp run_dot(:running), do: "bg-blue-400 animate-pulse"
  defp run_dot(_), do: "bg-gray-300"

  defp run_label(:succeeded), do: "Passed"
  defp run_label(:failed), do: "Failed"
  defp run_label(:running), do: "Running"
  defp run_label(:queued), do: "Queued"
  defp run_label(_), do: "Unknown"

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")

  defp parse_profile_configs(raw) when is_map(raw) do
    Map.new(raw, fn {profile, fields} ->
      locale = (fields["locale"] || "") |> String.trim()

      cookies =
        case Jason.decode(String.trim(fields["cookies"] || "")) do
          {:ok, list} when is_list(list) -> list
          _ -> nil
        end

      headers =
        case Jason.decode(String.trim(fields["headers"] || "")) do
          {:ok, map} when is_map(map) -> map
          _ -> nil
        end

      config =
        %{}
        |> then(fn c -> if locale != "", do: Map.put(c, "locale", locale), else: c end)
        |> then(fn c -> if cookies, do: Map.put(c, "cookies", cookies), else: c end)
        |> then(fn c -> if headers, do: Map.put(c, "headers", headers), else: c end)

      {profile, config}
    end)
  end

  defp parse_profile_configs(_), do: %{}
end

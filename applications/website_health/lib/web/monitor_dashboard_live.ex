defmodule Contexla.Applications.WebsiteHealth.Web.MonitorDashboardLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.{Instance, Runtime, Browsing}

  alias Contexla.Applications.WebsiteHealth.{
    HealthSlots,
    Monitors,
    Pages,
    Reports,
    Runs,
    HealthIssues,
    ScheduledOperations
  }

  @poll_interval 2_000

  @rule_types ~w[
    selector_exists selector_not_exists
    element_visible element_hidden element_enabled
    element_attribute element_text element_count
    text_contains text_excludes
    wait_for_selector
    no_js_errors no_error_page horizontal_overflow
    no_mixed_content broken_images broken_pdfs no_failed_requests
    network_response response_time_component
    http_status response_time_ms page_load_time
    lcp_ms cls inp_ms tbt_ms
    noindex_absent canonical_url robots_txt_allows content_freshness
    link_set_changed content_hash content_region
    accessibility_critical
    visual_regression
    custom_js
  ]

  @check_presets [
    {"Basic", "basic"},
    {"SEO", "seo"},
    {"Performance", "performance"},
    {"Content integrity", "content"},
    {"E-commerce", "ecommerce"}
  ]

  @known_location_labels %{
    "us-east-1" => "US East",
    "eu-west-1" => "EU West",
    "ap-southeast-1" => "AP Southeast"
  }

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
    identity_profiles = Browsing.list_identity_profiles(instance.id)
    session_profiles = Browsing.list_session_profiles(instance.id)
    browser_scenarios = Browsing.list_browser_scenarios(instance.id)

    browser_locs = Runtime.list_available_locations("com.contexla.tool.web-browser")
    probe_locs = Runtime.list_available_locations("com.contexla.tool.endpoint-probe")
    available_location_ids = Enum.uniq(browser_locs ++ probe_locs)

    available_locations =
      Enum.map(available_location_ids, fn loc ->
        {Map.get(@known_location_labels, loc, loc), loc}
      end)

    socket =
      socket
      |> assign(:instance, instance)
      |> assign(:monitor, nil)
      |> assign(:tab, initial_tab)
      |> assign(:interval, "off")
      |> assign(:crawl_interval, "off")
      |> assign(:connections, connections)
      |> assign(:identity_profiles, identity_profiles)
      |> assign(:session_profiles, session_profiles)
      |> assign(:browser_scenarios, browser_scenarios)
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
      |> assign(:rule_types, @rule_types)
      |> assign(:check_presets, @check_presets)
      |> assign(:available_locations, available_locations)
      |> assign(:location_mode, "any")
      |> assign(:intervals, @intervals)
      |> assign(:page_title, instance.name)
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
          crawl_sched = ScheduledOperations.get_by_operation(monitor_id, "crawl")
          crawl_cron = (crawl_sched && crawl_sched.cron_expression) || ""
          crawl_interval = Map.get(@cron_to_interval, String.trim(crawl_cron), "off")

          socket
          |> assign(:monitor, monitor)
          |> assign(:page_title, monitor.name)
          |> assign(:interval, interval)
          |> assign(:crawl_interval, crawl_interval)
          |> assign(:location_mode, location_mode(monitor))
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

      if run_active?(socket.assigns[:latest_run]),
        do: Process.send_after(self(), :poll, @poll_interval)
    end

    {:ok, socket}
  end

  # ── Events ────────────────────────────────────────────────────────────────

  @impl true
  def handle_event("clear-flash", %{"key" => key}, socket) do
    {:noreply, clear_flash(socket, key)}
  end

  # Overview
  def handle_event("run_monitor", _params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.run_monitor",
           %{"monitor_id" => monitor.id},
           approved: true
         ) do
      {:ok, _, _} ->
        socket = socket |> load_state() |> put_flash(:info, "Run queued.")

        if run_active?(socket.assigns.latest_run),
          do: Process.send_after(self(), :poll, @poll_interval)

        {:noreply, socket}

      {:error, reason, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Could not start: #{inspect(reason)}")}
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

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.add_page",
           attrs,
           approved: true
         ) do
      {:ok, %{"page_id" => page_id}, _} ->
        {:noreply,
         socket
         |> assign(:add_page_form_open, false)
         |> assign(:selected_page_id, page_id)
         |> load_state()
         |> put_flash(:info, "Page added.")}

      {:ok, _, _} ->
        {:noreply,
         socket
         |> assign(:add_page_form_open, false)
         |> load_state()
         |> put_flash(:info, "Page added.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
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
      {:ok, _, _} ->
        selected =
          if socket.assigns.selected_page_id == page_id,
            do: nil,
            else: socket.assigns.selected_page_id

        {:noreply,
         socket
         |> assign(:selected_page_id, selected)
         |> load_state()
         |> put_flash(:info, "Page removed.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("import_sitemap", _params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.import_sitemap",
           %{"monitor_id" => monitor.id},
           approved: true
         ) do
      {:ok, _, _} ->
        {:noreply,
         socket
         |> assign(:sitemap_importing, true)
         |> assign(:sitemap_entries, nil)
         |> put_flash(:info, "Fetching sitemap…")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Import failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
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
               instance.actor_id,
               instance.id,
               "website_health.add_page",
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
      new_rules = (page.checks || []) ++ [rule]

      case invoke_update_check(instance, page_id, %{"checks" => new_rules}) do
        {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Check added.")}
        {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
        {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
      end
    else
      {:noreply, put_flash(socket, :error, "Invalid check parameters.")}
    end
  end

  def handle_event("remove_rule", %{"page_id" => page_id, "index" => index_str}, socket) do
    instance = socket.assigns.instance
    page = Enum.find(socket.assigns.pages, &(&1.id == page_id))
    new_rules = List.delete_at(page.checks || [], String.to_integer(index_str))

    case invoke_update_check(instance, page_id, %{"checks" => new_rules}) do
      {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Check removed.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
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
      new_rules = (monitor.global_checks || []) ++ [rule]

      case invoke_update_monitor(instance, monitor.id, %{"global_checks" => new_rules}) do
        {:ok, _, _} ->
          {:ok, fresh} = Monitors.get(monitor.id, instance.id)
          {:noreply, socket |> assign(:monitor, fresh) |> put_flash(:info, "Check added.")}

        {:error, r, _} ->
          {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

        {:error, r} ->
          {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
      end
    else
      {:noreply, put_flash(socket, :error, "Invalid check parameters.")}
    end
  end

  def handle_event("remove_global_rule", %{"index" => index_str}, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    new_rules = List.delete_at(monitor.global_checks || [], String.to_integer(index_str))

    case invoke_update_monitor(instance, monitor.id, %{"global_checks" => new_rules}) do
      {:ok, _, _} ->
        {:ok, fresh} = Monitors.get(monitor.id, instance.id)
        {:noreply, socket |> assign(:monitor, fresh) |> put_flash(:info, "Check removed.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("apply_preset", %{"page_id" => page_id, "preset" => preset}, socket) do
    instance = socket.assigns.instance
    page = Enum.find(socket.assigns.pages, &(&1.id == page_id))
    rules = preset_rules(preset)
    new_checks = (page.checks || []) ++ rules

    case invoke_update_check(instance, page_id, %{"checks" => new_checks}) do
      {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Preset applied.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("apply_global_preset", %{"preset" => preset}, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    rules = preset_rules(preset)
    new_checks = (monitor.global_checks || []) ++ rules

    case invoke_update_monitor(instance, monitor.id, %{"global_checks" => new_checks}) do
      {:ok, _, _} ->
        {:ok, fresh} = Monitors.get(monitor.id, instance.id)
        {:noreply, socket |> assign(:monitor, fresh) |> put_flash(:info, "Preset applied.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event(
        "accept_content_change",
        %{
          "page_id" => page_id,
          "check_type" => check_type,
          "check_result_id" => check_result_id
        } = params,
        socket
      ) do
    instance = socket.assigns.instance
    selector = Map.get(params, "selector", "")
    selector = if selector == "", do: nil, else: selector

    input = %{
      "page_id" => page_id,
      "check_type" => check_type,
      "check_result_id" => check_result_id
    }

    input = if selector, do: Map.put(input, "selector", selector), else: input

    case Runtime.invoke_operation(
           instance.actor_id,
           instance.id,
           "website_health.accept_content_change",
           input,
           approved: true
         ) do
      {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Baseline updated.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_location", %{"page_id" => page_id, "location_id" => location_id}, socket) do
    instance = socket.assigns.instance

    case invoke_update_check(instance, page_id, %{"location_id" => location_id}) do
      {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Location saved.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event(
        "save_page_identity",
        %{"page_id" => page_id, "identity_id" => identity_id},
        socket
      ) do
    instance = socket.assigns.instance
    id = if identity_id == "", do: nil, else: identity_id

    case invoke_update_check(instance, page_id, %{"identity_id" => id}) do
      {:ok, _, _} ->
        {:noreply, socket |> load_state() |> put_flash(:info, "Access profile saved.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event(
        "save_page_session",
        %{"page_id" => page_id, "session_profile_id" => sid},
        socket
      ) do
    instance = socket.assigns.instance
    id = if sid == "", do: nil, else: sid

    case invoke_update_check(instance, page_id, %{"session_profile_id" => id}) do
      {:ok, _, _} ->
        {:noreply, socket |> load_state() |> put_flash(:info, "Session profile saved.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_crawl_config", %{"page_id" => page_id} = params, socket) do
    instance = socket.assigns.instance
    enabled = params["enabled"] == "true"
    max_depth = String.to_integer(params["max_depth"] || "2")
    max_urls = String.to_integer(params["max_urls"] || "100")

    exclude_patterns =
      (params["exclude_patterns"] || "")
      |> String.split("\n")
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    crawl_config = %{
      "enabled" => enabled,
      "max_depth" => max_depth,
      "max_urls" => max_urls,
      "exclude_patterns" => exclude_patterns
    }

    case invoke_update_check(instance, page_id, %{"crawl_config" => crawl_config}) do
      {:ok, _, _} -> {:noreply, socket |> load_state() |> put_flash(:info, "Crawl config saved.")}
      {:error, r, _} -> {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}
      {:error, r} -> {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  # Schedule tab
  def handle_event("save_schedule", %{"interval" => interval}, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    cron = Map.get(@interval_to_cron, interval, "")

    result =
      if cron == "" do
        Runtime.invoke_operation(
          instance.actor_id,
          instance.id,
          "website_health.delete_schedule",
          %{"monitor_id" => monitor.id},
          approved: true
        )
      else
        Runtime.invoke_operation(
          instance.actor_id,
          instance.id,
          "website_health.update_schedule",
          %{"monitor_id" => monitor.id, "cron_expression" => cron},
          approved: true
        )
      end

    case result do
      {:ok, _, _} ->
        msg = if cron == "", do: "Schedule disabled.", else: "Schedule saved."
        {:noreply, socket |> assign(:interval, interval) |> put_flash(:info, msg)}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  def handle_event("save_crawl_schedule", %{"crawl_interval" => interval}, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    cron = Map.get(@interval_to_cron, interval, "")

    if cron == "" do
      ScheduledOperations.delete_by_operation(monitor.id, "crawl")

      {:noreply,
       socket |> assign(:crawl_interval, interval) |> put_flash(:info, "Crawl schedule disabled.")}
    else
      case ScheduledOperations.upsert(monitor.id, instance.id, "crawl", %{
             cron_expression: cron,
             enabled: true
           }) do
        {:ok, _} ->
          {:noreply,
           socket
           |> assign(:crawl_interval, interval)
           |> put_flash(:info, "Crawl schedule saved.")}

        {:error, reason} ->
          {:noreply, put_flash(socket, :error, "Failed: #{inspect(reason)}")}
      end
    end
  end

  def handle_event("update_location_mode", %{"mode" => mode}, socket)
      when mode in ~w[any specific] do
    {:noreply, assign(socket, :location_mode, mode)}
  end

  # Settings tab
  def handle_event("save_monitor_settings", params, socket) do
    instance = socket.assigns.instance
    monitor = socket.assigns.monitor
    connection_id = Map.get(params, "connection_id", "")
    notification_group_id = Map.get(params, "notification_group_id", "") |> String.trim()
    identity_id = Map.get(params, "identity_id", "")
    session_profile_id = Map.get(params, "session_profile_id", "")
    proxy_url = Map.get(params, "proxy_url", "") |> String.trim()
    network_layer = Map.get(params, "network_layer", "")
    ca_bundle = Map.get(params, "ca_bundle", "") |> String.trim()
    location_mode_param = Map.get(params, "location_mode", "any")

    location_ids =
      params |> Map.get("location_ids", []) |> List.wrap() |> Enum.reject(&(&1 == ""))

    location_params_present =
      Map.has_key?(params, "location_mode") or Map.has_key?(params, "location_ids")

    location_policy =
      cond do
        not location_params_present ->
          # Section was hidden (all workers offline) — preserve existing policy.
          monitor.location_policy || %{"mode" => "any", "locations" => []}

        location_mode_param == "specific" and location_ids != [] ->
          %{"mode" => "specific", "locations" => location_ids}

        location_mode_param == "specific" ->
          # Specific mode selected but no locations checked (all unavailable).
          monitor.location_policy || %{"mode" => "any", "locations" => []}

        true ->
          %{"mode" => "any", "locations" => []}
      end

    execution_config =
      Map.merge(monitor.execution_config || %{}, %{
        "proxy_url" => if(proxy_url == "", do: nil, else: proxy_url),
        "network_layer" => if(network_layer in ["ipv4", "ipv6"], do: network_layer, else: nil),
        "ca_bundle" => if(ca_bundle == "", do: nil, else: ca_bundle)
      })

    attrs = %{
      "base_url" => Map.get(params, "base_url", monitor.base_url || ""),
      "connection_id" => if(connection_id == "", do: nil, else: connection_id),
      "identity_id" => if(identity_id == "", do: nil, else: identity_id),
      "session_profile_id" => if(session_profile_id == "", do: nil, else: session_profile_id),
      "execution_config" => execution_config,
      "notification_policy" =>
        Map.merge(monitor.notification_policy || %{}, %{
          "group_id" => if(notification_group_id == "", do: nil, else: notification_group_id)
        }),
      "location_policy" => location_policy
    }

    case invoke_update_monitor(instance, monitor.id, attrs) do
      {:ok, _, _} ->
        {:ok, fresh} = Monitors.get(monitor.id, instance.id)

        {:noreply,
         socket
         |> assign(:monitor, fresh)
         |> assign(:location_mode, location_mode(fresh))
         |> put_flash(:info, "Settings saved.")}

      {:error, r, _} ->
        {:noreply, put_flash(socket, :error, "Failed: #{inspect(r)}")}

      {:error, r} ->
        {:noreply, put_flash(socket, :error, "Error: #{inspect(r)}")}
    end
  end

  # ── Info ──────────────────────────────────────────────────────────────────

  @impl true
  def handle_info({:run_completed, _run_id}, socket) do
    {:noreply, load_state(socket)}
  end

  def handle_info(:poll, socket) do
    socket = load_state(socket)

    if run_active?(socket.assigns.latest_run),
      do: Process.send_after(self(), :poll, @poll_interval)

    {:noreply, socket}
  end

  def handle_info({:sitemap_discovered, _mid, entries}, socket) do
    entries_with_selection = Enum.map(entries, fn e -> Map.put(e, "selected", true) end)

    {:noreply,
     socket
     |> assign(:sitemap_importing, false)
     |> assign(:sitemap_entries, entries_with_selection)}
  end

  def handle_info({:sitemap_error, _mid, msg}, socket) do
    {:noreply, socket |> assign(:sitemap_importing, false) |> put_flash(:error, msg)}
  end

  def handle_info(_, socket), do: {:noreply, socket}

  # ── Render ────────────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <.application_frame
      id="monitor-dashboard"
      icon="hero-globe-alt"
      title={@monitor.name}
      subtitle={monitor_subtitle(@monitor, @interval)}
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
        <.tabs id="monitor-tabs">
          <:tab label="Overview" icon="hero-squares-2x2"
            navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=overview"}
            selected={@tab == "overview"} />
          <:tab label="Pages" icon="hero-document-text"
            navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=pages"}
            selected={@tab == "pages"} />
          <:tab label="Checks" icon="hero-check-circle"
            navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=checks"}
            selected={@tab == "checks"} />
          <:tab label="Schedule" icon="hero-clock"
            navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=schedule"}
            selected={@tab == "schedule"} />
          <:tab label="Issues" icon="hero-flag"
            navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=issues"}
            selected={@tab == "issues"}
            badge={if @issues != [], do: to_string(length(@issues))} />
          <:tab label="Settings" icon="hero-cog-6-tooth"
            navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=settings"}
            selected={@tab == "settings"} />
        </.tabs>
      </:navigation>

      <div class="space-y-5">

        <%!-- ═══ OVERVIEW ═══ --%>
        <div :if={@tab == "overview"} class="space-y-5">
          <div class="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-4 xl:grid-cols-8">
            <.stat label="Availability" value={if @availability_pct, do: "#{@availability_pct}%", else: "—"} hint={if(@availability_pct, do: "last 24 h", else: "no data yet")} />
            <.stat label="Outage" value={if @availability_pct, do: format_duration(@outage_secs || 0), else: "—"} hint={if @availability_pct, do: "last 24 h", else: "no data yet"} />
            <.stat label="Failing" value={to_string(failing_count(@pages))} hint={if failing_count(@pages) == 0 and @pages != [] and all_checked?(@pages), do: "all healthy", else: nil} />
            <.stat label="Avg response" value={avg_response(@latest)} hint="last check per page" />
            <.stat label="Net. errors" value={to_string(@broken_counts.failed_requests)} hint="failed requests last check" />
            <.stat label="JS errors" value={to_string(total_js_errors(@latest))} hint="last check per page" />
            <.stat label="Broken images" value={to_string(@broken_counts.images)} hint="pages with broken images" />
            <.stat label="Broken PDFs" value={to_string(@broken_counts.pdfs)} hint="pages with broken PDFs" />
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
            <.link navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=pages"} class="mt-2 inline-block text-sm font-medium text-primary hover:underline">
              Add pages →
            </.link>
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

          <% content_changes = content_change_issues(@pages, @latest) %>
          <div :if={content_changes != []}>
            <h3 class="mb-2 text-xs font-medium uppercase tracking-wide text-text-muted">Content changes</h3>
            <div class="divide-y divide-border rounded-xl border border-amber-300 dark:border-amber-700">
              <div :for={change <- content_changes}
                class="grid grid-cols-[1.5rem_1fr_auto] items-center gap-3 px-3 py-2.5">
                <span class="h-2 w-2 rounded-full bg-amber-400" />
                <div class="min-w-0">
                  <div class="text-sm font-medium text-text">{change.page_name}</div>
                  <div class="text-xs text-text-muted">{content_check_label(change.check_type, change.selector)}</div>
                  <div class="mt-0.5 flex gap-2">
                    <a
                      :if={change[:screenshot_artifact_id]}
                      href={"/artifacts/#{change.screenshot_artifact_id}/download?disposition=inline"}
                      target="_blank"
                      class="text-xs text-primary hover:underline"
                    >View screenshot</a>
                    <a
                      :if={change[:links_artifact_id]}
                      href={"/artifacts/#{change.links_artifact_id}/download"}
                      class="text-xs text-primary hover:underline"
                    >Download links</a>
                  </div>
                </div>
                <button
                  phx-click="accept_content_change"
                  phx-value-page_id={change.page_id}
                  phx-value-check_type={change.check_type}
                  phx-value-check_result_id={change.check_result_id}
                  phx-value-selector={change.selector || ""}
                  class="rounded border border-amber-300 dark:border-amber-700 px-2 py-1 text-xs text-amber-700 dark:text-amber-400 hover:bg-amber-50 dark:hover:bg-amber-950/20">
                  Accept change
                </button>
              </div>
            </div>
          </div>

          <% expiry_rows = expiry_rows(@endpoint_results) %>
          <div :if={expiry_rows != []}>
            <h3 class="mb-2 text-xs font-medium uppercase tracking-wide text-text-muted">Certificates & Domains</h3>
            <div class="divide-y divide-border rounded-xl border border-border">
              <div :for={row <- expiry_rows}
                class="grid grid-cols-[1.5rem_1fr_8rem_7rem] items-center gap-3 px-3 py-2.5">
                <span class={["h-2 w-2 rounded-full", verdict_dot(row.health_verdict)]} />
                <div class="min-w-0">
                  <div class="text-sm font-medium text-text">{row.type_label}</div>
                  <div class="font-mono text-xs text-text-muted truncate">{row.backend_identity}</div>
                </div>
                <span class={["text-xs font-medium", verdict_text_cls(row.health_verdict)]}>
                  {row.expiry_label}
                </span>
                <span class="text-right text-xs text-text-muted">{format_dt(row.checked_at)}</span>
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
                      disabled={not Enum.any?(@sitemap_entries, & &1["selected"])}>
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
                      <span :if={page.checks != []} class="inline-flex items-center rounded-full bg-primary/10 px-2 py-0.5 text-xs font-medium text-primary">
                        {length(page.checks)} check{if length(page.checks) == 1, do: "", else: "s"}
                      </span>
                      <span :if={page.checks == []} class="text-xs text-text-muted">No checks</span>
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
                    <.link navigate={"/applications/#{@instance.id}/monitor?monitor_id=#{@monitor.id}&tab=checks"} class="text-primary hover:underline">Checks tab</.link>.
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
                  <p class="mb-2 text-xs text-text-muted">Only run on this page.</p>
                  <div class="mb-2 flex flex-wrap items-center gap-1">
                    <span class="text-xs text-text-muted">Quick presets:</span>
                    <button :for={{label, preset} <- @check_presets}
                      type="button"
                      phx-click="apply_preset"
                      phx-value-preset={preset}
                      phx-value-page_id={sel.id}
                      class="rounded border border-border px-2 py-0.5 text-xs text-text-muted hover:border-primary/50 hover:text-text">
                      {label}
                    </button>
                  </div>
                  <.check_table
                    rules={sel.checks || []}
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
                    <select name="location_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                      <option value="" selected={"" == (sel.location_id || "")}>Inherit from monitor</option>
                      <option :for={{loc_label, val} <- page_locations(@available_locations, sel)} value={val} selected={val == sel.location_id}>{loc_label}</option>
                    </select>
                    <.button type="submit" variant="soft" size="sm">Save</.button>
                  </form>
                </.form_section>

                <.form_section :if={@identity_profiles != []} title="Access profile" description="Inject static credentials (headers, cookies, auth) for this page. Overrides monitor default.">
                  <form phx-submit="save_page_identity" class="flex items-end gap-2">
                    <input type="hidden" name="page_id" value={sel.id} />
                    <select name="identity_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                      <option value="">None</option>
                      <option :for={p <- @identity_profiles} value={p.id} selected={p.id == sel.identity_id}>{p.name}</option>
                    </select>
                    <.button type="submit" variant="soft" size="sm">Save</.button>
                  </form>
                </.form_section>

                <.form_section :if={@session_profiles != []} title="Session profile" description="Establish browser session state (login flow, consent cookies, local storage) before checks. Overrides monitor default.">
                  <form phx-submit="save_page_session" class="flex items-end gap-2">
                    <input type="hidden" name="page_id" value={sel.id} />
                    <select name="session_profile_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                      <option value="">None</option>
                      <option :for={p <- @session_profiles} value={p.id} selected={p.id == sel.session_profile_id}>{p.name}</option>
                    </select>
                    <.button type="submit" variant="soft" size="sm">Save</.button>
                  </form>
                </.form_section>

                <.form_section title="Crawl config" description="Discover linked pages starting from this URL.">
                  <form phx-submit="save_crawl_config" class="space-y-3">
                    <input type="hidden" name="page_id" value={sel.id} />
                    <label class="flex cursor-pointer items-center gap-2 text-sm text-text">
                      <input type="checkbox" name="enabled" value="true" checked={get_in(sel.crawl_config || %{}, ["enabled"]) == true}
                        class="rounded border-border text-primary" />
                      Enable crawling from this page
                    </label>
                    <div class="grid grid-cols-2 gap-3">
                      <div>
                        <label class="mb-1 block text-xs font-medium text-text-muted">Max depth</label>
                        <input type="number" name="max_depth" value={get_in(sel.crawl_config || %{}, ["max_depth"]) || 2} min="1" max="10"
                          class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
                      </div>
                      <div>
                        <label class="mb-1 block text-xs font-medium text-text-muted">Max URLs</label>
                        <input type="number" name="max_urls" value={get_in(sel.crawl_config || %{}, ["max_urls"]) || 100} min="1" max="10000"
                          class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
                      </div>
                    </div>
                    <div>
                      <label class="mb-1 block text-xs font-medium text-text-muted">Exclude patterns <span class="font-normal">(one per line)</span></label>
                      <textarea name="exclude_patterns" rows="2" placeholder="/admin/*&#10;/api/*"
                        class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary">{(get_in(sel.crawl_config || %{}, ["exclude_patterns"]) || []) |> Enum.join("\n")}</textarea>
                    </div>
                    <div class="flex justify-end">
                      <.button type="submit" variant="soft" size="sm">Save</.button>
                    </div>
                  </form>
                </.form_section>
              </div>
            </:detail>
          </.list_detail>
        </div>

        <%!-- ═══ CHECKS ═══ --%>
        <div :if={@tab == "checks"}>
          <.panel title="Global checks" description="Applied to every page on each run. For page-specific checks, go to the Pages tab and select a page.">
            <div class="mb-2 flex flex-wrap items-center gap-1">
              <span class="text-xs text-text-muted">Quick presets:</span>
              <button :for={{label, preset} <- @check_presets}
                type="button"
                phx-click="apply_global_preset"
                phx-value-preset={preset}
                class="rounded border border-border px-2 py-0.5 text-xs text-text-muted hover:border-primary/50 hover:text-text">
                {label}
              </button>
            </div>
            <.check_table
              rules={@monitor.global_checks || []}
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
        <div :if={@tab == "schedule"} class="max-w-2xl space-y-5">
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

          <.panel title="Crawl schedule" description="How often to crawl pages that have crawl config enabled. Runs independently of checks.">
            <div class="flex flex-wrap gap-2">
              <button :for={{label, val} <- @intervals}
                phx-click="save_crawl_schedule" phx-value-crawl_interval={val}
                class={["rounded-full border px-4 py-1.5 text-sm font-medium transition-colors",
                  if(val == @crawl_interval,
                    do: "border-primary bg-primary text-white",
                    else: "border-border text-text-muted hover:border-primary/50 hover:text-text")]}>
                {label}
              </button>
            </div>
            <p :if={@crawl_interval != "off"} class="mt-3 text-xs text-text-muted">
              Crawls <strong>{Enum.find_value(@intervals, fn {l, v} -> if v == @crawl_interval, do: String.downcase(l) end)}</strong>. Click <strong>Off</strong> to disable.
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
                class="grid grid-cols-[1.5rem_1fr_7rem_7rem_5rem] items-start gap-3 px-3 py-3">
                <span class={["mt-0.5 h-2 w-2 rounded-full", issue_dot(issue.severity)]} />
                <div class="min-w-0">
                  <div class="text-sm font-medium text-text">{issue_category_label(issue.category)} · {issue_severity_label(issue.severity)}</div>
                  <div class="mt-0.5 text-xs text-text-muted">{issue_pages_label(issue, @page_index)}</div>
                  <div :if={issue_failure_reason(issue) != ""} class="mt-0.5 truncate font-mono text-xs text-red-500 dark:text-red-400">{issue_failure_reason(issue)}</div>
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

              <.form_section :if={@identity_profiles != []} title="Access profile" description="Default static credentials (headers, cookies, auth) applied to all pages.">
                <select name="identity_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                  <option value="">None</option>
                  <option :for={p <- @identity_profiles} value={p.id} selected={p.id == @monitor.identity_id}>{p.name}</option>
                </select>
              </.form_section>

              <.form_section :if={@session_profiles != []} title="Session profile" description="Default session profile applied to all pages (login flow, consent, local storage).">
                <select name="session_profile_id" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                  <option value="">None</option>
                  <option :for={p <- @session_profiles} value={p.id} selected={p.id == @monitor.session_profile_id}>{p.name}</option>
                </select>
              </.form_section>

              <.form_section title="Network" description="Proxy, IP version, and custom CA for outgoing requests.">
                <div class="space-y-3">
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Proxy URL <span class="font-normal">(optional)</span></label>
                    <input type="url" name="proxy_url"
                      value={get_in(@monitor.execution_config || %{}, ["proxy_url"]) || ""}
                      placeholder="http://proxy.example.com:8080"
                      class="block w-full max-w-md rounded border border-border bg-surface px-3 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />
                  </div>
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">IP version</label>
                    <select name="network_layer" class="rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary">
                      <option value="" selected={is_nil(get_in(@monitor.execution_config || %{}, ["network_layer"]))}>Default (any)</option>
                      <option value="ipv4" selected={get_in(@monitor.execution_config || %{}, ["network_layer"]) == "ipv4"}>IPv4 only</option>
                      <option value="ipv6" selected={get_in(@monitor.execution_config || %{}, ["network_layer"]) == "ipv6"}>IPv6 only</option>
                    </select>
                  </div>
                  <div>
                    <label class="mb-1 block text-xs font-medium text-text-muted">Custom CA bundle <span class="font-normal">(PEM, optional)</span></label>
                    <textarea name="ca_bundle" rows="3"
                      placeholder="-----BEGIN CERTIFICATE-----&#10;…"
                      class="block w-full max-w-md rounded border border-border bg-surface px-3 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary"
                    >{get_in(@monitor.execution_config || %{}, ["ca_bundle"]) || ""}</textarea>
                  </div>
                </div>
              </.form_section>

              <.form_section :if={@available_locations != [] or (@monitor != nil and monitor_locations(@monitor) != [])} title="Location" description="Choose which regions run this monitor's checks. 'Any' lets the platform pick the best available location.">
                <div class="space-y-3">
                  <div class="flex flex-wrap gap-4">
                    <label class="flex cursor-pointer items-center gap-2 text-sm">
                      <input
                        type="radio"
                        name="location_mode"
                        value="any"
                        checked={@location_mode == "any"}
                        phx-click="update_location_mode"
                        phx-value-mode="any"
                        class="accent-primary"
                      />
                      Any eligible location (default)
                    </label>
                    <label class="flex cursor-pointer items-center gap-2 text-sm">
                      <input
                        type="radio"
                        name="location_mode"
                        value="specific"
                        checked={@location_mode == "specific"}
                        phx-click="update_location_mode"
                        phx-value-mode="specific"
                        class="accent-primary"
                      />
                      Specific locations
                    </label>
                  </div>
                  <div :if={@location_mode == "specific"} class="flex flex-wrap gap-3">
                    <label :for={{loc_label, val} <- settings_locations(@available_locations, @monitor)} class="flex cursor-pointer items-center gap-1.5 text-sm">
                      <input
                        type="checkbox"
                        name="location_ids[]"
                        value={val}
                        checked={val in monitor_locations(@monitor)}
                        class="accent-primary"
                      />
                      {loc_label}
                    </label>
                  </div>
                </div>
              </.form_section>

              <.form_section title="Notifications" description="Notification group that receives alerts when issues open or recover.">
                <input
                  type="text"
                  name="notification_group_id"
                  value={get_in(@monitor.notification_policy || %{}, ["group_id"]) || ""}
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

  attr(:rules, :list, required: true)
  attr(:remove_event, :string, required: true)
  attr(:remove_extra, :map, required: true)
  attr(:add_event, :string, required: true)
  attr(:type_change_event, :string, required: true)
  attr(:selected_type, :string, required: true)
  attr(:rule_types, :list, required: true)
  attr(:extra_hidden, :map, required: true)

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
  defp check_value_input(%{type: t} = assigns)
       when t in ~w[no_js_errors console_errors broken_links accessibility_violations
                    no_mixed_content broken_images broken_pdfs no_failed_requests no_error_page horizontal_overflow
                    noindex_absent accessibility_critical] do
    ~H|<span class="py-1.5 text-sm italic text-text-muted">no value needed</span>|
  end

  defp check_value_input(%{type: "visual_regression"} = assigns) do
    ~H|<span class="text-xs text-text-muted">Baseline captured automatically on first run</span>|
  end

  defp check_value_input(%{type: "selector_exists"} = assigns) do
    ~H|<input type="text" name="selector" placeholder="#nav, .hero" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "selector_not_exists"} = assigns) do
    ~H|<input type="text" name="selector" placeholder="#ad-banner, .cookie-popup" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: t} = assigns)
       when t in ~w[element_visible element_hidden element_enabled] do
    ~H|<input type="text" name="selector" placeholder="#main-content" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "element_attribute"} = assigns) do
    ~H"""
    <div class="flex gap-1">
      <input type="text" name="selector" placeholder="selector" class="w-1/4 rounded border border-border bg-surface px-2 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none" />
      <input type="text" name="attribute" placeholder="attr" class="w-1/4 rounded border border-border bg-surface px-2 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none" />
      <input type="text" name="value" placeholder="expected" class="flex-1 rounded border border-border bg-surface px-2 py-1.5 text-xs text-text placeholder:text-text-muted focus:outline-none" />
    </div>
    """
  end

  defp check_value_input(%{type: "element_text"} = assigns) do
    ~H"""
    <div class="flex gap-1">
      <input type="text" name="selector" placeholder="selector" class="w-1/4 rounded border border-border bg-surface px-2 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none" />
      <select name="operator" class="rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none">
        <option value="contains">contains</option>
        <option value="equals">equals</option>
        <option value="starts_with">starts with</option>
      </select>
      <input type="text" name="text" placeholder="expected text" class="flex-1 rounded border border-border bg-surface px-2 py-1.5 text-xs text-text placeholder:text-text-muted focus:outline-none" />
    </div>
    """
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

  defp check_value_input(%{type: "text_excludes"} = assigns) do
    ~H|<input type="text" name="text" placeholder="text that must not appear" class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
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

  defp check_value_input(%{type: "network_response"} = assigns) do
    ~H"""
    <div class="flex gap-1">
      <input type="text" name="url_pattern" placeholder="/api/health" class="flex-1 rounded border border-border bg-surface px-2 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none" />
      <input type="number" name="expected_status" value="200" class="w-16 rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none" />
    </div>
    """
  end

  defp check_value_input(%{type: "response_time_component"} = assigns) do
    ~H"""
    <div class="flex items-center gap-1">
      <input type="text" name="url_pattern" placeholder="/api/data" class="flex-1 rounded border border-border bg-surface px-2 py-1.5 font-mono text-xs text-text placeholder:text-text-muted focus:outline-none" />
      <span class="text-xs text-text-muted">&lt;</span>
      <input type="number" name="threshold" value="1000" min="100" class="w-20 rounded border border-border bg-surface px-2 py-1.5 text-xs text-text focus:outline-none" />
      <span class="text-xs text-text-muted">ms</span>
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

  defp check_value_input(%{type: "lcp_ms"} = assigns) do
    ~H"""
    <div class="flex items-center gap-1.5">
      <input type="number" name="threshold" value="2500" placeholder="2500" class="w-24 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
      <span class="text-xs text-text-muted">ms</span>
    </div>
    """
  end

  defp check_value_input(%{type: t} = assigns) when t in ["inp_ms", "tbt_ms"] do
    ~H"""
    <div class="flex items-center gap-1.5">
      <input type="number" name="threshold" value="200" placeholder="200" class="w-24 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
      <span class="text-xs text-text-muted">ms</span>
    </div>
    """
  end

  defp check_value_input(%{type: "cls"} = assigns) do
    ~H"""
    <div class="flex items-center gap-1.5">
      <input type="number" name="threshold" step="0.01" min="0" value="0.1" placeholder="0.1" class="w-24 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
      <span class="text-xs text-text-muted">score</span>
    </div>
    """
  end

  defp check_value_input(%{type: "page_load_time"} = assigns) do
    ~H"""
    <div class="flex items-center gap-1.5">
      <span class="text-sm text-text-muted">under</span>
      <input type="number" name="threshold" value="3000" min="100" class="w-24 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
      <span class="text-sm text-text-muted">ms</span>
    </div>
    """
  end

  defp check_value_input(%{type: "canonical_url"} = assigns) do
    ~H|<input type="text" name="expected" placeholder="https://… (optional — blank checks tag exists)" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "robots_txt_allows"} = assigns) do
    ~H|<input type="text" name="path" placeholder="/page-path (optional — blank uses page path)" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: "content_freshness"} = assigns) do
    ~H"""
    <div class="flex items-center gap-1.5">
      <span class="text-sm text-text-muted">modified within</span>
      <input type="number" name="max_age_hours" value="24" min="1" class="w-20 rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />
      <span class="text-sm text-text-muted">hours</span>
    </div>
    """
  end

  defp check_value_input(%{type: "content_region"} = assigns) do
    ~H|<input type="text" name="selector" placeholder=".main-content" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(%{type: t} = assigns) when t in ["link_set_changed", "content_hash"] do
    ~H|<span class="text-xs text-text-muted">Baseline captured automatically on first run</span>|
  end

  defp check_value_input(%{type: "custom_js"} = assigns) do
    ~H|<input type="text" name="script" placeholder="document.title.includes('Home')" class="w-full rounded border border-border bg-surface px-2 py-1.5 font-mono text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  defp check_value_input(assigns) do
    ~H|<input type="text" name="value" placeholder="value" class="w-full rounded border border-border bg-surface px-2 py-1.5 text-sm text-text focus:outline-none focus:ring-1 focus:ring-primary" />|
  end

  # ── Private helpers ───────────────────────────────────────────────────────

  defp load_state(socket) do
    monitor =
      socket.assigns.monitor
      |> Map.put(
        :health_state,
        HealthSlots.compute_monitor_health_state(socket.assigns.monitor.id)
      )

    pages =
      monitor.id
      |> Pages.list_for_monitor()
      |> Enum.map(fn p ->
        Map.put(p, :health_state, HealthSlots.compute_page_health_state(p.id))
      end)

    latest = Pages.latest_results_for_monitor(monitor.id)
    history = Pages.history_per_page(monitor.id, hours: 24)
    latest_run = Runs.latest_for_monitor(monitor.id)
    recent_runs = Runs.list_recent_for_monitor(monitor.id, 5)
    issues = HealthIssues.list_open_for_monitor(monitor.id)
    endpoint_results = Pages.latest_endpoint_results(monitor.id)
    availability_pct = Reports.availability_pct(monitor.id, hours: 24)
    outage_secs = Reports.outage_seconds(monitor.id, hours: 24)
    broken_counts = compute_broken_counts(latest)
    page_index = Map.new(pages, &{&1.id, &1.name})

    socket
    |> assign(:monitor, monitor)
    |> assign(:pages, pages)
    |> assign(:page_index, page_index)
    |> assign(:latest, latest)
    |> assign(:history, history)
    |> assign(:latest_run, latest_run)
    |> assign(:recent_runs, recent_runs)
    |> assign(:issues, issues)
    |> assign(:endpoint_results, endpoint_results)
    |> assign(:availability_pct, availability_pct)
    |> assign(:outage_secs, outage_secs)
    |> assign(:broken_counts, broken_counts)
  end

  defp compute_broken_counts(latest) do
    latest
    |> Map.values()
    |> Enum.reduce(%{images: 0, pdfs: 0, failed_requests: 0}, fn cr, acc ->
      assertion_results = get_in(cr.evidence, ["assertion_results"]) || []

      images =
        if Enum.any?(
             assertion_results,
             &(&1["type"] == "broken_images" and &1["passed"] == false)
           ), do: 1, else: 0

      pdfs =
        if Enum.any?(assertion_results, &(&1["type"] == "broken_pdfs" and &1["passed"] == false)),
          do: 1,
          else: 0

      failed_reqs =
        case get_in(cr.evidence, ["failed_network_requests"]) do
          reqs when is_list(reqs) -> length(reqs)
          _ -> 0
        end

      %{
        images: acc.images + images,
        pdfs: acc.pdfs + pdfs,
        failed_requests: acc.failed_requests + failed_reqs
      }
    end)
  end

  defp invoke_update_check(instance, page_id, attrs) do
    Runtime.invoke_operation(
      instance.actor_id,
      instance.id,
      "website_health.update_check",
      Map.put(attrs, "page_id", page_id),
      approved: true
    )
  end

  defp invoke_update_monitor(instance, monitor_id, attrs) do
    Runtime.invoke_operation(
      instance.actor_id,
      instance.id,
      "website_health.update_monitor",
      Map.put(attrs, "monitor_id", monitor_id),
      approved: true
    )
  end

  defp failing_pages(pages),
    do: Enum.filter(pages, fn p -> p.health_state in [:failed, :degraded] end)

  defp failing_count(pages),
    do: Enum.count(pages, fn p -> p.health_state in [:failed, :degraded] end)

  defp avg_response(latest) do
    times = latest |> Map.values() |> Enum.map(& &1.response_time_ms) |> Enum.reject(&is_nil/1)
    if times == [], do: "—", else: "#{round(Enum.sum(times) / length(times))} ms"
  end

  defp total_js_errors(latest) do
    latest
    |> Map.values()
    |> Enum.map(fn cr ->
      case cr.evidence do
        %{"js_exceptions" => errs} when is_list(errs) -> length(errs)
        _ -> 0
      end
    end)
    |> Enum.sum()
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

  defp probe_verdict_label("inspect_certificate", %{
         ssl_expiry_date: date,
         health_verdict: verdict
       })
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

  defp probe_verdict_label("check_domain_expiry", %{health_verdict: :degraded}),
    do: "Expiring soon"

  defp probe_verdict_label("check_domain_expiry", %{health_verdict: :failed}),
    do: "Expired / unregistered"

  defp probe_verdict_label("check_domain_expiry", _), do: "—"
  defp probe_verdict_label(_, _), do: "—"

  defp content_change_issues(pages, latest) do
    pages
    |> Enum.flat_map(fn page ->
      case Map.get(latest, page.id) do
        %{id: check_result_id, evidence: %{"assertion_results" => results} = evidence}
        when is_list(results) ->
          artifacts = Map.get(evidence, "artifacts") || %{}

          results
          |> Enum.filter(fn r ->
            r["type"] in [
              "link_set_changed",
              "content_hash",
              "content_region",
              "visual_regression"
            ] and
              r["passed"] == false
          end)
          |> Enum.map(fn r ->
            screenshot_id = get_in(artifacts, ["screenshot", "id"])
            links_id = get_in(artifacts, ["inspected_links", "id"])

            %{
              page_id: page.id,
              page_name: page.name,
              check_type: r["type"],
              current_hash: r["current_hash"],
              selector: r["selector"],
              check_result_id: check_result_id,
              screenshot_artifact_id: if(r["type"] == "visual_regression", do: screenshot_id),
              links_artifact_id: if(r["type"] == "link_set_changed", do: links_id)
            }
          end)

        _ ->
          []
      end
    end)
  end

  defp content_check_label("link_set_changed", _), do: "Link set changed"
  defp content_check_label("content_hash", _), do: "Page content changed"

  defp content_check_label("content_region", selector)
       when is_binary(selector) and selector != "", do: "Region changed: #{selector}"

  defp content_check_label("content_region", _), do: "DOM region changed"
  defp content_check_label("visual_regression", _), do: "Visual layout changed"
  defp content_check_label(type, _), do: type

  defp expiry_rows(endpoint_results) do
    now = DateTime.utc_now(:second)
    today = DateTime.to_date(now)

    endpoint_results
    |> Enum.filter(&(&1.operation in ["inspect_certificate", "check_domain_expiry"]))
    |> Enum.map(fn cr ->
      {type_label, expiry_label} =
        case cr.operation do
          "inspect_certificate" ->
            days = if cr.ssl_expiry_date, do: DateTime.diff(cr.ssl_expiry_date, now, :day)

            label =
              cond do
                is_nil(days) -> "—"
                cr.health_verdict == :failed -> "#{days}d · critical"
                cr.health_verdict == :degraded -> "#{days}d · warning"
                true -> "#{days}d remaining"
              end

            {"SSL certificate", label}

          "check_domain_expiry" ->
            days =
              case get_in(cr.evidence, ["domain_expiry_date"]) do
                str when is_binary(str) ->
                  with {:ok, d} <- Date.from_iso8601(str), do: Date.diff(d, today)

                _ ->
                  nil
              end

            label =
              cond do
                cr.health_verdict == :failed -> "Expired / unregistered"
                cr.health_verdict == :degraded and is_integer(days) -> "#{days}d · expiring"
                cr.health_verdict == :degraded -> "Expiring soon"
                is_integer(days) -> "#{days}d remaining"
                true -> "Registered"
              end

            {"Domain", label}
        end

      %{
        operation: cr.operation,
        backend_identity: cr.backend_identity,
        health_verdict: cr.health_verdict,
        checked_at: cr.checked_at,
        type_label: type_label,
        expiry_label: expiry_label
      }
    end)
    |> Enum.sort_by(fn row ->
      case row.health_verdict do
        :failed -> 0
        :degraded -> 1
        _ -> 2
      end
    end)
  end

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

  defp all_checked?(pages), do: Enum.all?(pages, fn p -> p.health_state != :unknown end)

  defp issue_pages_label(%{context: ctx}, page_index) when is_map(ctx) do
    page_ids = Map.get(ctx, "affected_pages") || []

    names =
      page_ids
      |> Enum.map(fn id -> Map.get(page_index, id) end)
      |> Enum.reject(&is_nil/1)

    if names == [], do: "—", else: Enum.join(names, ", ")
  end

  defp issue_pages_label(_, _), do: "—"

  defp issue_failure_reason(%{context: %{"failure_reason" => r}}) when is_binary(r) and r != "",
    do: if(String.length(r) > 80, do: String.slice(r, 0, 80) <> "…", else: r)

  defp issue_failure_reason(_), do: ""

  defp failure_detail(%{evidence: ev}) when is_map(ev) do
    cond do
      is_binary(ev["failure_reason"]) and ev["failure_reason"] != "" ->
        e = ev["failure_reason"]
        if String.length(e) > 60, do: String.slice(e, 0, 60) <> "…", else: e

      is_list(ev["assertion_results"]) ->
        case Enum.find(ev["assertion_results"], &(&1["passed"] == false)) do
          %{"type" => t} -> "#{t} failed"
          _ -> "Check failed"
        end

      true ->
        "Check failed"
    end
  end

  defp failure_detail(_), do: "Check failed"

  defp format_duration(0), do: "None"
  defp format_duration(secs) when secs < 60, do: "< 1 min"
  defp format_duration(secs) when secs < 3600, do: "#{div(secs, 60)}m"

  defp format_duration(secs) when secs < 86400,
    do: "#{div(secs, 3600)}h #{div(rem(secs, 3600), 60)}m"

  defp format_duration(secs), do: "#{div(secs, 86400)}d"

  defp run_active?(nil), do: false
  defp run_active?(%{status: status}), do: status in [:queued, :running]

  defp progress_pct(%{jobs_total: t, jobs_completed: d}) when is_integer(t) and t > 0,
    do: round(d / t * 100)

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

  defp monitor_subtitle(monitor, interval) do
    base =
      if monitor.base_url && monitor.base_url != "", do: monitor.base_url, else: "No base URL"

    "#{base} · #{interval_label(interval)}"
  end

  defp build_rule(%{"type" => "selector_exists", "selector" => s}) when s != "",
    do: %{"type" => "selector_exists", "selector" => s}

  defp build_rule(%{"type" => "selector_not_exists", "selector" => s}) when s != "",
    do: %{"type" => "selector_not_exists", "selector" => s}

  defp build_rule(%{"type" => t, "selector" => s})
       when t in ~w[element_visible element_hidden element_enabled] and s != "",
       do: %{"type" => t, "selector" => s}

  defp build_rule(%{
         "type" => "element_attribute",
         "selector" => s,
         "attribute" => attr,
         "value" => val
       })
       when s != "" and attr != "",
       do: %{"type" => "element_attribute", "selector" => s, "attribute" => attr, "value" => val}

  defp build_rule(%{"type" => "element_text", "selector" => s, "operator" => op, "text" => t})
       when s != "" and t != "",
       do: %{"type" => "element_text", "selector" => s, "operator" => op, "text" => t}

  defp build_rule(%{"type" => "element_count", "selector" => s, "operator" => op, "count" => c})
       when s != "" do
    case Integer.parse(c) do
      {n, ""} -> %{"type" => "element_count", "selector" => s, "operator" => op, "value" => n}
      _ -> nil
    end
  end

  defp build_rule(%{"type" => "text_contains", "selector" => s, "text" => t})
       when s != "" and t != "",
       do: %{"type" => "text_contains", "selector" => s, "text" => t}

  defp build_rule(%{"type" => "text_excludes", "text" => t}) when t != "",
    do: %{"type" => "text_excludes", "text" => t}

  defp build_rule(%{"type" => "wait_for_selector", "selector" => s}) when s != "",
    do: %{"type" => "wait_for_selector", "selector" => s}

  defp build_rule(%{"type" => t})
       when t in ~w[no_js_errors no_error_page horizontal_overflow
                    no_mixed_content broken_images broken_pdfs no_failed_requests noindex_absent
                    accessibility_critical visual_regression],
       do: %{"type" => t}

  defp build_rule(%{
         "type" => "network_response",
         "url_pattern" => pat,
         "expected_status" => code
       })
       when pat != "" do
    case Integer.parse(code) do
      {n, ""} -> %{"type" => "network_response", "url_pattern" => pat, "expected_status" => n}
      _ -> nil
    end
  end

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

  defp build_rule(%{"type" => "page_load_time", "threshold" => t}) do
    case Integer.parse(t) do
      {n, ""} -> %{"type" => "page_load_time", "threshold" => n}
      _ -> nil
    end
  end

  defp build_rule(%{"type" => t, "threshold" => thresh}) when t in ~w[lcp_ms inp_ms tbt_ms] do
    case Integer.parse(thresh) do
      {n, ""} when n > 0 -> %{"type" => t, "threshold" => n}
      _ -> nil
    end
  end

  defp build_rule(%{"type" => "cls", "threshold" => thresh}) do
    case Float.parse(thresh) do
      {n, ""} when n >= 0 -> %{"type" => "cls", "threshold" => n}
      _ -> nil
    end
  end

  defp build_rule(%{"type" => "response_time_component", "url_pattern" => pat, "threshold" => t})
       when pat != "" do
    case Integer.parse(t) do
      {n, ""} -> %{"type" => "response_time_component", "url_pattern" => pat, "threshold" => n}
      _ -> nil
    end
  end

  defp build_rule(%{"type" => "canonical_url"} = params) do
    case Map.get(params, "expected", "") do
      "" -> %{"type" => "canonical_url"}
      url -> %{"type" => "canonical_url", "expected" => url}
    end
  end

  defp build_rule(%{"type" => "robots_txt_allows"} = params) do
    case Map.get(params, "path", "") do
      "" -> %{"type" => "robots_txt_allows"}
      path -> %{"type" => "robots_txt_allows", "path" => path}
    end
  end

  defp build_rule(%{"type" => "content_freshness", "max_age_hours" => h}) do
    case Integer.parse(h) do
      {n, ""} when n > 0 -> %{"type" => "content_freshness", "max_age_hours" => n}
      _ -> nil
    end
  end

  defp build_rule(%{"type" => "link_set_changed"}), do: %{"type" => "link_set_changed"}

  defp build_rule(%{"type" => "content_hash"}), do: %{"type" => "content_hash"}

  defp build_rule(%{"type" => "content_region", "selector" => s}) when s != "",
    do: %{"type" => "content_region", "selector" => s}

  defp build_rule(%{"type" => "custom_js", "script" => s}) when s != "",
    do: %{"type" => "custom_js", "script" => s}

  defp build_rule(_), do: nil

  defp check_type_label("selector_exists"), do: "Selector exists"
  defp check_type_label("selector_not_exists"), do: "Selector absent"
  defp check_type_label("element_visible"), do: "Element visible"
  defp check_type_label("element_hidden"), do: "Element hidden"
  defp check_type_label("element_enabled"), do: "Element enabled"
  defp check_type_label("element_attribute"), do: "Element attribute"
  defp check_type_label("element_text"), do: "Element text"
  defp check_type_label("element_count"), do: "Element count"
  defp check_type_label("text_contains"), do: "Text contains"
  defp check_type_label("text_excludes"), do: "Text excludes"
  defp check_type_label("wait_for_selector"), do: "Wait for selector"
  defp check_type_label("no_js_errors"), do: "No JS errors"
  defp check_type_label("no_error_page"), do: "No error page"
  defp check_type_label("horizontal_overflow"), do: "No horiz. overflow"
  defp check_type_label("no_mixed_content"), do: "No mixed content"
  defp check_type_label("broken_images"), do: "No broken images"
  defp check_type_label("broken_pdfs"), do: "No broken PDFs"
  defp check_type_label("no_failed_requests"), do: "No failed requests"
  defp check_type_label("network_response"), do: "Network response"
  defp check_type_label("response_time_component"), do: "Component response"
  defp check_type_label("http_status"), do: "HTTP status"
  defp check_type_label("response_time_ms"), do: "Response time"
  defp check_type_label("page_load_time"), do: "Page load time"
  defp check_type_label("noindex_absent"), do: "No noindex"
  defp check_type_label("canonical_url"), do: "Canonical URL"
  defp check_type_label("robots_txt_allows"), do: "Robots.txt allows"
  defp check_type_label("content_freshness"), do: "Content freshness"
  defp check_type_label("link_set_changed"), do: "Link set changed"
  defp check_type_label("content_hash"), do: "Content hash"
  defp check_type_label("content_region"), do: "Content region"
  defp check_type_label("lcp_ms"), do: "LCP (Largest Contentful Paint)"
  defp check_type_label("cls"), do: "CLS (Cumulative Layout Shift)"
  defp check_type_label("inp_ms"), do: "INP (Interaction to Next Paint)"
  defp check_type_label("tbt_ms"), do: "TBT (Total Blocking Time)"
  defp check_type_label("accessibility_critical"), do: "No critical a11y violations"
  defp check_type_label("visual_regression"), do: "Visual regression"
  defp check_type_label("custom_js"), do: "Custom JS"
  defp check_type_label(t), do: t

  defp check_value_label(%{"type" => "selector_exists", "selector" => s}), do: s
  defp check_value_label(%{"type" => "selector_not_exists", "selector" => s}), do: s

  defp check_value_label(%{"type" => t, "selector" => s})
       when t in ~w[element_visible element_hidden element_enabled], do: s

  defp check_value_label(%{
         "type" => "element_attribute",
         "selector" => s,
         "attribute" => attr,
         "value" => v
       }),
       do: "#{s}[#{attr}=#{v}]"

  defp check_value_label(%{
         "type" => "element_text",
         "selector" => s,
         "operator" => op,
         "text" => t
       }),
       do: "#{s} #{op} \"#{t}\""

  defp check_value_label(%{
         "type" => "element_count",
         "selector" => s,
         "operator" => op,
         "value" => v
       }),
       do: "#{s} #{op} #{v}"

  defp check_value_label(%{"type" => "text_contains", "selector" => s, "text" => t}),
    do: "#{s} → \"#{t}\""

  defp check_value_label(%{"type" => "text_excludes", "text" => t}), do: "\"#{t}\""
  defp check_value_label(%{"type" => "wait_for_selector", "selector" => s}), do: s

  defp check_value_label(%{"type" => t, "threshold" => n}) when t in ~w[lcp_ms inp_ms tbt_ms],
    do: "< #{n} ms"

  defp check_value_label(%{"type" => "cls", "threshold" => n}), do: "≤ #{n}"

  defp check_value_label(%{"type" => "visual_regression", "baseline_hash" => _}),
    do: "baseline set"

  defp check_value_label(%{"type" => "visual_regression"}), do: "no baseline (auto-capture)"

  defp check_value_label(%{"type" => t})
       when t in ~w[no_js_errors no_error_page horizontal_overflow no_mixed_content broken_images broken_pdfs no_failed_requests noindex_absent accessibility_critical],
       do: "—"

  defp check_value_label(%{
         "type" => "network_response",
         "url_pattern" => p,
         "expected_status" => c
       }),
       do: "#{p} → #{c}"

  defp check_value_label(%{
         "type" => "response_time_component",
         "url_pattern" => p,
         "threshold" => t
       }),
       do: "#{p} < #{t} ms"

  defp check_value_label(%{"type" => "http_status", "expected" => c}), do: to_string(c)
  defp check_value_label(%{"type" => "response_time_ms", "threshold" => t}), do: "< #{t} ms"
  defp check_value_label(%{"type" => "page_load_time", "threshold" => t}), do: "< #{t} ms"
  defp check_value_label(%{"type" => "canonical_url", "expected" => url}), do: url
  defp check_value_label(%{"type" => "canonical_url"}), do: "any"
  defp check_value_label(%{"type" => "robots_txt_allows", "path" => path}), do: path
  defp check_value_label(%{"type" => "robots_txt_allows"}), do: "current path"

  defp check_value_label(%{"type" => "content_freshness", "max_age_hours" => h}),
    do: "< #{h}h old"

  defp check_value_label(%{"type" => "link_set_changed", "baseline_hash" => _}),
    do: "baseline set"

  defp check_value_label(%{"type" => "link_set_changed"}), do: "no baseline (auto-capture)"
  defp check_value_label(%{"type" => "content_hash", "baseline_hash" => _}), do: "baseline set"
  defp check_value_label(%{"type" => "content_hash"}), do: "no baseline (auto-capture)"

  defp check_value_label(%{"type" => "content_region", "selector" => s, "baseline_hash" => _}),
    do: "#{s} · baseline set"

  defp check_value_label(%{"type" => "content_region", "selector" => s}), do: s

  defp check_value_label(%{"type" => "custom_js", "script" => s}),
    do: if(String.length(s) > 40, do: String.slice(s, 0, 40) <> "…", else: s)

  defp check_value_label(_), do: "—"

  defp rule_type_label("selector_exists"), do: "Selector exists"
  defp rule_type_label("selector_not_exists"), do: "Selector absent"
  defp rule_type_label("element_visible"), do: "Element visible"
  defp rule_type_label("element_hidden"), do: "Element hidden"
  defp rule_type_label("element_enabled"), do: "Element enabled"
  defp rule_type_label("element_attribute"), do: "Element attribute"
  defp rule_type_label("element_text"), do: "Element text"
  defp rule_type_label("element_count"), do: "Element count"
  defp rule_type_label("text_contains"), do: "Text contains"
  defp rule_type_label("text_excludes"), do: "Text excludes"
  defp rule_type_label("wait_for_selector"), do: "Wait for selector"
  defp rule_type_label("no_js_errors"), do: "No JS errors"
  defp rule_type_label("no_error_page"), do: "No error page"
  defp rule_type_label("horizontal_overflow"), do: "No horiz. overflow"
  defp rule_type_label("no_mixed_content"), do: "No mixed content"
  defp rule_type_label("broken_images"), do: "No broken images"
  defp rule_type_label("broken_pdfs"), do: "No broken PDFs"
  defp rule_type_label("no_failed_requests"), do: "No failed requests"
  defp rule_type_label("network_response"), do: "Network response"
  defp rule_type_label("response_time_component"), do: "Component response"
  defp rule_type_label("http_status"), do: "HTTP status"
  defp rule_type_label("response_time_ms"), do: "Response time (ms)"
  defp rule_type_label("page_load_time"), do: "Page load time (ms)"
  defp rule_type_label("noindex_absent"), do: "No noindex meta"
  defp rule_type_label("canonical_url"), do: "Canonical URL"
  defp rule_type_label("robots_txt_allows"), do: "Robots.txt allows"
  defp rule_type_label("content_freshness"), do: "Content freshness"
  defp rule_type_label("link_set_changed"), do: "Link set changed"
  defp rule_type_label("content_hash"), do: "Content hash"
  defp rule_type_label("content_region"), do: "Content region (selector)"
  defp rule_type_label("lcp_ms"), do: "LCP (ms)"
  defp rule_type_label("cls"), do: "CLS score"
  defp rule_type_label("inp_ms"), do: "INP (ms)"
  defp rule_type_label("tbt_ms"), do: "TBT (ms)"
  defp rule_type_label("accessibility_critical"), do: "No critical a11y violations"
  defp rule_type_label("visual_regression"), do: "Visual regression"
  defp rule_type_label("custom_js"), do: "Custom JS"
  defp rule_type_label(t), do: t

  defp preset_rules("basic"),
    do: [
      %{"type" => "http_status", "expected" => 200},
      %{"type" => "no_js_errors"},
      %{"type" => "no_error_page"}
    ]

  defp preset_rules("seo"),
    do: [
      %{"type" => "noindex_absent"},
      %{"type" => "canonical_url"},
      %{"type" => "robots_txt_allows"}
    ]

  defp preset_rules("performance"),
    do: [
      %{"type" => "page_load_time", "threshold" => 3000},
      %{"type" => "response_time_ms", "threshold" => 2000}
    ]

  defp preset_rules("content"),
    do: [
      %{"type" => "no_mixed_content"},
      %{"type" => "broken_images"},
      %{"type" => "no_js_errors"}
    ]

  defp preset_rules("ecommerce"),
    do: [
      %{"type" => "selector_exists", "selector" => ".price, [data-price]"},
      %{"type" => "no_error_page"},
      %{"type" => "broken_images"}
    ]

  defp preset_rules(_), do: []

  defp run_dot(:succeeded), do: "bg-emerald-500"
  defp run_dot(:failed), do: "bg-red-500"
  defp run_dot(:running), do: "bg-blue-400 animate-pulse"
  defp run_dot(_), do: "bg-gray-300"

  defp run_label(:succeeded), do: "Completed"
  defp run_label(:failed), do: "Errored"
  defp run_label(:running), do: "Running"
  defp run_label(:queued), do: "Queued"
  defp run_label(_), do: "Unknown"

  defp format_dt(nil), do: ""
  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %d %H:%M")

  defp location_mode(monitor) do
    case get_in(monitor.location_policy || %{}, ["mode"]) do
      "specific" -> "specific"
      _ -> "any"
    end
  end

  defp monitor_locations(monitor) do
    get_in(monitor.location_policy || %{}, ["locations"]) || []
  end

  # Returns available_locations plus any configured locations that are no longer
  # available, so users can see and retain previously configured but offline locations.
  defp settings_locations(available_locations, nil), do: available_locations

  defp settings_locations(available_locations, monitor) do
    available_ids = MapSet.new(available_locations, fn {_, id} -> id end)
    configured = monitor_locations(monitor)

    unavailable =
      configured
      |> Enum.reject(&MapSet.member?(available_ids, &1))
      |> Enum.map(fn id ->
        {Map.get(@known_location_labels, id, id) <> " (unavailable)", id}
      end)

    available_locations ++ unavailable
  end

  # Same as settings_locations but scoped to a single page's configured location.
  defp page_locations(available_locations, page) do
    configured_id = page.location_id
    available_ids = MapSet.new(available_locations, fn {_, id} -> id end)

    if configured_id && not MapSet.member?(available_ids, configured_id) do
      label = Map.get(@known_location_labels, configured_id, configured_id) <> " (unavailable)"
      available_locations ++ [{label, configured_id}]
    else
      available_locations
    end
  end
end

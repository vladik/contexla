defmodule Contexla.Applications.WebsiteHealth.Web.Views.HealthDashboard do
  use Phoenix.Component

  alias Contexla.Applications.WebsiteHealth.{Monitors, Reports}

  @allowed_periods [24, 168, 720]
  @allowed_config_keys ["monitor_ids", "period_hours", "display_labels"]

  # ---------------------------------------------------------------------------
  # Settings data
  # ---------------------------------------------------------------------------

  def settings_data(instance_id, _config) do
    monitors = Monitors.list(instance_id)
    {:ok, %{available_monitors: Enum.map(monitors, &{&1.name, &1.id})}}
  end

  # ---------------------------------------------------------------------------
  # Validate config
  # ---------------------------------------------------------------------------

  def validate_config(instance_id, config, _access_mode) when is_map(config) do
    with :ok <- reject_unknown_keys(config, @allowed_config_keys),
         {:ok, monitor_ids} <- require_monitor_ids(config),
         {:ok, period_hours} <- validate_period(config),
         :ok <- verify_monitor_ownership(monitor_ids, instance_id) do
      labels = normalize_labels(config["display_labels"] || %{})

      {:ok,
       %{
         "monitor_ids" => monitor_ids,
         "period_hours" => period_hours,
         "display_labels" => labels
       }}
    end
  end

  def validate_config(_instance_id, _config, _access_mode),
    do: {:error, "config must be a map"}

  # ---------------------------------------------------------------------------
  # Settings component
  # ---------------------------------------------------------------------------

  def settings(assigns) do
    available = get_in(assigns, [:settings_data, :available_monitors]) || []
    config = assigns[:config] || %{}
    selected_ids = config["monitor_ids"] || []
    display_labels = config["display_labels"] || %{}
    period_hours = config["period_hours"] || 24

    assigns =
      assign(assigns,
        available_monitors: available,
        selected_ids: selected_ids,
        display_labels: display_labels,
        period_hours: period_hours
      )

    ~H"""
    <div class="space-y-4">
      <div>
        <label class="mb-1.5 block text-sm font-medium text-text-muted">Monitors</label>
        <div class="space-y-1 rounded-lg border border-border bg-surface p-2">
          <label
            :for={{name, id} <- @available_monitors}
            class="flex items-center gap-2 rounded px-2 py-1 hover:bg-surface-muted"
          >
            <input
              type="checkbox"
              name="config[monitor_ids][]"
              value={id}
              checked={id in @selected_ids}
              class="size-4 rounded border-border text-primary focus:ring-primary/50"
            />
            <span class="text-sm text-text">{name}</span>
          </label>
        </div>
      </div>

      <div>
        <label class="mb-1.5 block text-sm font-medium text-text-muted">Reporting period</label>
        <select
          name="config[period_hours]"
          class="block w-full rounded-lg border border-border bg-surface px-3 py-2 text-sm text-text focus:outline-none focus:ring-2 focus:ring-primary/50"
        >
          <option value="24" selected={@period_hours == 24}>Last 24 hours</option>
          <option value="168" selected={@period_hours == 168}>Last 7 days</option>
          <option value="720" selected={@period_hours == 720}>Last 30 days</option>
        </select>
      </div>

      <div :if={@available_monitors != []}>
        <label class="mb-1.5 block text-sm font-medium text-text-muted">
          Display labels
          <span class="ml-1 font-normal text-text-muted">(optional)</span>
        </label>
        <div class="space-y-1">
          <div :for={{name, id} <- @available_monitors} class="flex items-center gap-2">
            <span class="w-32 shrink-0 truncate text-xs text-text-muted" title={name}>{name}</span>
            <input
              type="text"
              name={"config[display_labels][#{id}]"}
              value={Map.get(@display_labels, id, "")}
              placeholder={name}
              class="flex-1 rounded-md border border-border bg-surface px-2 py-1 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
            />
          </div>
        </div>
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Load data
  # ---------------------------------------------------------------------------

  def load_data(instance_id, config, _access_mode) do
    monitor_ids = config["monitor_ids"] || []
    period_hours = coerce_integer(config["period_hours"], 24)
    labels = config["display_labels"] || %{}

    monitors = load_and_verify_monitors(monitor_ids, instance_id)

    if is_nil(monitors) do
      {:error, :monitors_unavailable}
    else
      monitor_data =
        Enum.map(monitors, fn monitor ->
          label = Map.get(labels, monitor.id, monitor.name)

          availability = Reports.availability_pct(monitor.id, hours: period_hours)
          outage_secs = Reports.outage_seconds(monitor.id, hours: period_hours)
          avg_ms = Reports.avg_response_ms(monitor.id, hours: period_hours)
          failing_pages = Reports.failing_page_count(monitor.id)
          trend = Reports.compact_history(monitor.id, hours: period_hours, buckets: 30)
          content_changes = Reports.content_change_count(monitor.id, hours: period_hours)
          console_error_pages = Reports.console_error_page_count(monitor.id, hours: period_hours)

          %{
            id: monitor.id,
            label: label,
            status: monitor.health_state || :unknown,
            availability_pct: availability,
            outage_minutes: if(outage_secs, do: div(outage_secs, 60), else: 0),
            failing_pages: failing_pages || 0,
            response_time_avg_ms: avg_ms,
            last_checked_at: monitor.last_checked_at,
            trend: trend,
            content_changes: content_changes,
            console_error_pages: console_error_pages
          }
        end)

      failing_count = Enum.count(monitor_data, &(&1.status == :failed))
      degraded_count = Enum.count(monitor_data, &(&1.status == :degraded))
      healthy_count = Enum.count(monitor_data, &(&1.status == :healthy))

      {:ok,
       %{
         monitors: monitor_data,
         period_hours: period_hours,
         failing_count: failing_count,
         degraded_count: degraded_count,
         healthy_count: healthy_count
       }}
    end
  end

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-surface">
      <div class="mx-auto max-w-5xl px-4 py-8">
        <%!-- Preview banner --%>
        <div
          :if={@preview}
          class="mb-6 flex items-center gap-2 rounded-lg border border-amber-300 bg-amber-50 px-4 py-2 text-sm text-amber-800 dark:border-amber-700 dark:bg-amber-950 dark:text-amber-200"
        >
          <span class="font-medium">Preview mode</span>
          — this page is not publicly accessible yet.
        </div>

        <%!-- Header --%>
        <div class="mb-8">
          <h1 class="text-2xl font-semibold text-text">{@name}</h1>
          <div :if={@data} class="mt-2 flex items-center gap-4 text-sm text-text-muted">
            <span>{period_label(@data.period_hours)}</span>
            <span :if={@data.failing_count > 0} class="font-medium text-red-600 dark:text-red-400">
              {@data.failing_count} {if @data.failing_count == 1, do: "monitor", else: "monitors"} down
            </span>
            <span :if={@data.degraded_count > 0} class="font-medium text-yellow-600 dark:text-yellow-400">
              {@data.degraded_count} degraded
            </span>
            <span
              :if={@data.failing_count == 0 && @data.degraded_count == 0 && @data.healthy_count > 0}
              class="font-medium text-green-600 dark:text-green-400"
            >
              All monitors healthy
            </span>
            <span
              :if={@data.failing_count == 0 && @data.degraded_count == 0 && @data.healthy_count == 0}
              class="text-text-muted"
            >
              No data yet
            </span>
          </div>
        </div>

        <%!-- No data --%>
        <div
          :if={is_nil(@data) || @data.monitors == []}
          class="rounded-lg border border-border p-8 text-center text-sm text-text-muted"
        >
          No monitoring data available.
        </div>

        <%!-- Monitor table --%>
        <div :if={@data && @data.monitors != []} class="overflow-x-auto rounded-lg border border-border">
          <table class="w-full text-sm">
            <thead class="bg-surface-muted text-left text-xs font-medium uppercase tracking-wide text-text-muted">
              <tr>
                <th class="px-4 py-3">Monitor</th>
                <th class="px-4 py-3">Status</th>
                <th class="px-4 py-3">Uptime</th>
                <th class="px-4 py-3">Outage</th>
                <th class="px-4 py-3">Avg response</th>
                <th class="px-4 py-3">Failing pages</th>
                <th class="px-4 py-3">Content changes</th>
                <th class="px-4 py-3">Console errors</th>
                <th class="px-4 py-3">Trend</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-border">
              <tr :for={monitor <- @data.monitors} class="bg-surface hover:bg-surface-muted">
                <td class="px-4 py-3">
                  <div class="font-medium text-text">{monitor.label}</div>
                  <div :if={monitor.last_checked_at} class="text-xs text-text-muted">
                    {format_dt(monitor.last_checked_at)}
                  </div>
                </td>
                <td class="px-4 py-3">
                  <.status_badge status={monitor.status} />
                </td>
                <td class="px-4 py-3 text-text">
                  {if monitor.availability_pct, do: "#{monitor.availability_pct}%", else: "—"}
                </td>
                <td class="px-4 py-3 text-text">
                  {format_duration(monitor.outage_minutes)}
                </td>
                <td class="px-4 py-3 text-text">
                  {if monitor.response_time_avg_ms, do: "#{monitor.response_time_avg_ms} ms", else: "—"}
                </td>
                <td class="px-4 py-3 text-text">
                  {monitor.failing_pages}
                </td>
                <td class="px-4 py-3 text-text">
                  {if monitor.content_changes > 0, do: monitor.content_changes, else: "—"}
                </td>
                <td class="px-4 py-3 text-text">
                  {if monitor.console_error_pages > 0, do: monitor.console_error_pages, else: "—"}
                </td>
                <td class="px-4 py-3">
                  <.sparkline trend={monitor.trend} />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Private sub-components
  # ---------------------------------------------------------------------------

  defp status_badge(assigns) do
    {label, classes} =
      case assigns.status do
        :healthy ->
          {"Healthy", "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200"}

        :degraded ->
          {"Degraded", "bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-200"}

        :failed ->
          {"Failed", "bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200"}

        _ ->
          {"Unknown", "bg-gray-100 text-gray-700 dark:bg-gray-800 dark:text-gray-300"}
      end

    assigns = assign(assigns, label: label, classes: classes)

    ~H"""
    <span class={["inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium", @classes]}>
      {@label}
    </span>
    """
  end

  defp sparkline(assigns) do
    ~H"""
    <div class="flex gap-px" title="Trend">
      <span
        :for={bucket <- @trend}
        class={["inline-block h-4 w-1 rounded-sm", bucket_color(bucket.status)]}
      />
    </div>
    """
  end

  defp bucket_color(:healthy), do: "bg-green-500"
  defp bucket_color(:degraded), do: "bg-yellow-400"
  defp bucket_color(:failed), do: "bg-red-500"
  defp bucket_color(_), do: "bg-gray-200 dark:bg-gray-700"

  defp period_label(24), do: "Last 24 hours"
  defp period_label(168), do: "Last 7 days"
  defp period_label(720), do: "Last 30 days"
  defp period_label(h), do: "Last #{h} hours"

  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %-d, %H:%M UTC")

  defp format_duration(0), do: "—"
  defp format_duration(mins) when mins < 60, do: "#{mins} min"
  defp format_duration(mins), do: "#{div(mins, 60)} h #{rem(mins, 60)} min"

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp reject_unknown_keys(config, allowed) do
    unknown = Map.keys(config) -- allowed

    if unknown == [],
      do: :ok,
      else: {:error, "unknown config keys: #{Enum.join(unknown, ", ")}"}
  end

  @max_monitors 20

  defp require_monitor_ids(config) do
    case config["monitor_ids"] do
      ids when is_list(ids) and ids != [] ->
        string_ids = Enum.filter(ids, &is_binary/1)

        cond do
          length(string_ids) != length(ids) -> {:error, "monitor_ids must be strings"}
          length(ids) > @max_monitors -> {:error, "monitor_ids must not exceed #{@max_monitors}"}
          true -> {:ok, string_ids}
        end

      [] ->
        {:error, "monitor_ids must not be empty"}

      _ ->
        {:error, "monitor_ids is required"}
    end
  end

  defp verify_monitor_ownership(monitor_ids, instance_id) do
    missing =
      Enum.reject(monitor_ids, fn id ->
        match?({:ok, _}, Monitors.get(id, instance_id))
      end)

    if missing == [],
      do: :ok,
      else: {:error, "monitor IDs not found in this instance: #{Enum.join(missing, ", ")}"}
  end

  defp validate_period(config) do
    raw = config["period_hours"]

    period =
      cond do
        is_nil(raw) -> nil
        is_integer(raw) -> raw
        is_binary(raw) -> String.to_integer(raw)
        true -> nil
      end

    if period in @allowed_periods,
      do: {:ok, period},
      else:
        {:error,
         "period_hours must be one of #{Enum.join(@allowed_periods, ", ")}; got #{inspect(raw)}"}
  end

  defp normalize_labels(labels) when is_map(labels) do
    Map.reject(labels, fn {_k, v} -> not is_binary(v) or String.trim(v) == "" end)
  end

  defp normalize_labels(_), do: %{}

  defp load_and_verify_monitors(monitor_ids, instance_id) do
    monitors =
      Enum.flat_map(monitor_ids, fn id ->
        case Monitors.get(id, instance_id) do
          {:ok, m} -> [m]
          _ -> []
        end
      end)

    if length(monitors) == length(monitor_ids), do: monitors, else: nil
  end

  defp coerce_integer(nil, default), do: default
  defp coerce_integer(v, _default) when is_integer(v), do: v

  defp coerce_integer(v, default) when is_binary(v) do
    case Integer.parse(v) do
      {n, _} -> n
      :error -> default
    end
  end

  defp coerce_integer(_, default), do: default
end

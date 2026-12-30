defmodule Contexla.Applications.WebsiteHealth.Web.Views.StatusPage do
  use Phoenix.Component

  alias Contexla.Applications.WebsiteHealth.{HealthSlots, Monitors, Reports}

  @allowed_periods [24, 168]
  @allowed_config_keys ["monitor_ids", "public_labels", "period_hours"]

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

  def validate_config(instance_id, config, access_mode) when is_map(config) do
    with :ok <- reject_unknown_keys(config, @allowed_config_keys),
         {:ok, monitor_ids} <- require_monitor_ids(config),
         {:ok, period_hours} <- validate_period(config, @allowed_periods, 24),
         :ok <- verify_monitor_ownership(monitor_ids, instance_id),
         {:ok, public_labels} <- validate_public_labels(config, monitor_ids, access_mode) do
      {:ok,
       %{
         "monitor_ids" => monitor_ids,
         "period_hours" => period_hours,
         "public_labels" => public_labels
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
    public_labels = config["public_labels"] || %{}
    period_hours = config["period_hours"] || 24

    assigns =
      Map.merge(assigns, %{
        available_monitors: available,
        selected_ids: selected_ids,
        public_labels: public_labels,
        period_hours: period_hours
      })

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
        <p class="mt-1 text-xs text-text-muted">Select one or more monitors to show on this View.</p>
      </div>

      <div :if={@available_monitors != []}>
        <label class="mb-1.5 block text-sm font-medium text-text-muted">
          Public labels
          <span class="ml-1 font-normal text-text-muted">(required for public access)</span>
        </label>
        <div class="space-y-1">
          <div :for={{name, id} <- @available_monitors} class="flex items-center gap-2">
            <span class="w-32 shrink-0 truncate text-xs text-text-muted" title={name}>{name}</span>
            <input
              type="text"
              name={"config[public_labels][#{id}]"}
              value={Map.get(@public_labels, id, "")}
              placeholder="Display label for public audience"
              class="flex-1 rounded-md border border-border bg-surface px-2 py-1 text-sm text-text placeholder:text-text-muted focus:outline-none focus:ring-2 focus:ring-primary/50"
            />
          </div>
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
        </select>
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Load data
  # ---------------------------------------------------------------------------

  def load_data(instance_id, config, access_mode) do
    monitor_ids = config["monitor_ids"] || []
    period_hours = coerce_integer(config["period_hours"], 24)
    public_labels = config["public_labels"] || %{}

    monitors =
      Enum.flat_map(monitor_ids, fn id ->
        case Monitors.get(id, instance_id) do
          {:ok, m} -> [m]
          _ -> []
        end
      end)

    if length(monitors) != length(monitor_ids) do
      {:error, :monitors_unavailable}
    else
      with :ok <- check_public_labels_present(access_mode, monitor_ids, public_labels) do
        monitor_data =
          Enum.map(monitors, fn monitor ->
            label =
              if access_mode == :public,
                do: Map.get(public_labels, monitor.id),
                else: monitor.name

            availability = Reports.availability_pct(monitor.id, hours: period_hours)
            history = Reports.compact_history(monitor.id, hours: period_hours, buckets: 20)

            %{
              id: monitor.id,
              label: label,
              status: HealthSlots.compute_monitor_health_state(monitor.id),
              last_checked_at: monitor.last_checked_at,
              availability_pct: availability,
              history: history
            }
          end)

        overall = compute_overall_status(monitor_data)
        {:ok, %{monitors: monitor_data, overall_status: overall, period_hours: period_hours}}
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Render
  # ---------------------------------------------------------------------------

  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-surface">
      <div class="mx-auto max-w-3xl px-4 py-8">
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
          <div :if={@data} class="mt-2 flex items-center gap-3">
            <.overall_badge status={@data.overall_status} />
            <span class="text-sm text-text-muted">
              {period_label(@data.period_hours)}
            </span>
          </div>
        </div>

        <%!-- No data --%>
        <div :if={is_nil(@data) || @data.monitors == []} class="rounded-lg border border-border p-8 text-center text-sm text-text-muted">
          No monitoring data available.
        </div>

        <%!-- Monitor list --%>
        <div :if={@data && @data.monitors != []} class="space-y-3">
          <div
            :for={monitor <- @data.monitors}
            class="rounded-lg border border-border bg-surface-muted p-4"
          >
            <div class="flex items-center justify-between gap-4">
              <div class="flex items-center gap-3">
                <.status_dot status={monitor.status} />
                <span class="font-medium text-text">{monitor.label}</span>
              </div>
              <div class="flex items-center gap-4 text-sm text-text-muted">
                <span :if={monitor.availability_pct}>
                  {monitor.availability_pct}% uptime
                </span>
                <.history_bar history={monitor.history} />
              </div>
            </div>
            <div
              :if={monitor.last_checked_at}
              class="mt-1 text-xs text-text-muted"
            >
              Last checked {format_dt(monitor.last_checked_at)}
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # ---------------------------------------------------------------------------
  # Private sub-components
  # ---------------------------------------------------------------------------

  defp overall_badge(assigns) do
    {label, classes} =
      case assigns.status do
        :healthy ->
          {"Operational", "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200"}

        :degraded ->
          {"Degraded", "bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-200"}

        :failed ->
          {"Outage", "bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200"}

        _ ->
          {"Unknown", "bg-gray-100 text-gray-700 dark:bg-gray-800 dark:text-gray-300"}
      end

    assigns = assign(assigns, label: label, classes: classes)

    ~H"""
    <span class={["inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-medium", @classes]}>
      {@label}
    </span>
    """
  end

  defp status_dot(assigns) do
    color =
      case assigns.status do
        :healthy -> "bg-green-500"
        :degraded -> "bg-yellow-400"
        :failed -> "bg-red-500"
        _ -> "bg-gray-400"
      end

    assigns = assign(assigns, color: color)

    ~H"""
    <span class={["inline-block size-2.5 rounded-full", @color]} />
    """
  end

  defp history_bar(assigns) do
    ~H"""
    <div class="flex gap-px" title="Recent history">
      <span
        :for={bucket <- @history}
        class={["inline-block h-4 w-1.5 rounded-sm", bucket_color(bucket.status)]}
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
  defp period_label(h), do: "Last #{h} hours"

  defp format_dt(%DateTime{} = dt), do: Calendar.strftime(dt, "%b %-d, %H:%M UTC")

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

  defp validate_period(config, allowed, default) do
    raw = config["period_hours"]

    period =
      cond do
        is_nil(raw) -> default
        is_integer(raw) -> raw
        is_binary(raw) -> String.to_integer(raw)
        true -> nil
      end

    if period in allowed,
      do: {:ok, period},
      else:
        {:error, "period_hours must be one of #{Enum.join(allowed, ", ")}; got #{inspect(raw)}"}
  end

  defp validate_public_labels(config, monitor_ids, :public) do
    labels = config["public_labels"] || %{}

    missing =
      Enum.reject(monitor_ids, fn id ->
        label = Map.get(labels, id)
        is_binary(label) and String.trim(label) != ""
      end)

    if missing == [],
      do: {:ok, labels},
      else:
        {:error,
         "public_labels required for public access; missing for: #{Enum.join(missing, ", ")}"}
  end

  defp validate_public_labels(config, _monitor_ids, _access_mode) do
    {:ok, config["public_labels"] || %{}}
  end

  defp check_public_labels_present(:public, monitor_ids, public_labels) do
    missing =
      Enum.reject(monitor_ids, fn id ->
        label = Map.get(public_labels, id)
        is_binary(label) and String.trim(label) != ""
      end)

    if missing == [], do: :ok, else: {:error, :config_incomplete}
  end

  defp check_public_labels_present(_access_mode, _ids, _labels), do: :ok

  defp compute_overall_status([]), do: :unknown

  defp compute_overall_status(monitors) do
    statuses = Enum.map(monitors, & &1.status)

    cond do
      :failed in statuses -> :failed
      :degraded in statuses -> :degraded
      Enum.all?(statuses, &(&1 == :healthy)) -> :healthy
      true -> :unknown
    end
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

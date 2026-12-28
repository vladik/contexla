defmodule Contexla.Applications.WebsiteHealth.Reports do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{CheckResult, HealthIssue, Page}

  # Operations that represent page/endpoint availability. Cert, DNS, and domain-expiry
  # checks are infrastructure signals, not availability signals, so they are excluded.
  @availability_operations ["browser_check", "http_check"]

  # Execution statuses that indicate the check tool itself failed to run, not that
  # the website was unavailable. These are excluded from availability calculations
  # so infrastructure flaps do not inflate downtime reporting.
  @infra_execution_statuses [
    "worker_unavailable",
    "queue_timeout",
    "target_timeout",
    "worker_crashed",
    "credential_error",
    "cancelled"
  ]

  @doc """
  Percentage of healthy check results for availability-only operations over a time window.
  Returns an integer 0–100, or nil when there are no results yet.

  Only "browser_check" and "http_check" operations are counted. Results with execution
  status `worker_unavailable` or `queue_timeout` are excluded from both numerator and
  denominator — these reflect infrastructure failures, not website availability.
  """
  def availability_pct(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)

    case Runtime.repo!().one(
           from(r in CheckResult,
             where:
               r.monitor_id == ^monitor_id and
                 r.checked_at >= ^since and
                 r.operation in @availability_operations and
                 r.health_verdict != :unknown and
                 (is_nil(r.execution_status) or
                    r.execution_status not in @infra_execution_statuses),
             select: %{
               total: count(r.id),
               healthy: filter(count(r.id), r.health_verdict == :healthy)
             }
           )
         ) do
      %{total: 0} -> nil
      nil -> nil
      %{total: total, healthy: healthy} -> round(healthy / total * 100)
    end
  end

  @doc """
  Total downtime in seconds for a monitor over a time window.
  Computed from HealthIssue first_observed_at → recovered_at (now for open issues).
  Duration is capped to the requested window boundary.

  Overlapping issues (e.g. concurrent assertion + infrastructure failures) are merged
  before summing so the same real-world outage period is not counted twice.
  """
  def outage_seconds(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)
    now = DateTime.utc_now(:second)

    intervals =
      Runtime.repo!().all(
        from(i in HealthIssue,
          where:
            i.monitor_id == ^monitor_id and
              (i.first_observed_at >= ^since or is_nil(i.recovered_at)) and
              i.category != :worker,
          select: %{first_observed_at: i.first_observed_at, recovered_at: i.recovered_at}
        )
      )
      |> Enum.map(fn issue ->
        {later_dt(issue.first_observed_at, since), issue.recovered_at || now}
      end)
      |> Enum.filter(fn {start, finish} -> DateTime.compare(finish, start) == :gt end)
      |> merge_intervals()

    Enum.reduce(intervals, 0, fn {start, finish}, acc ->
      acc + DateTime.diff(finish, start, :second)
    end)
  end

  @doc """
  Check result counts grouped by health_verdict for a monitor over a time window.
  Returns a map like %{healthy: 42, failed: 3, degraded: 0, unknown: 1}.
  """
  def verdict_counts(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)

    base = %{healthy: 0, degraded: 0, failed: 0, unknown: 0}

    Runtime.repo!().all(
      from(r in CheckResult,
        where: r.monitor_id == ^monitor_id and r.checked_at >= ^since,
        group_by: r.health_verdict,
        select: {r.health_verdict, count(r.id)}
      )
    )
    |> Enum.reduce(base, fn {verdict, n}, acc -> Map.put(acc, verdict, n) end)
  end

  @doc """
  Latest SSL certificate expiry status per hostname for a monitor.
  Returns rows sorted by days_remaining ascending (most urgent first), with
  days_remaining nil when no ssl_expiry_date was recorded.
  Useful for notification workers scanning for certs expiring within a threshold.
  """
  def cert_expirations(monitor_id) do
    latest_at =
      from(r in CheckResult,
        where: r.monitor_id == ^monitor_id and r.operation == "inspect_certificate",
        group_by: r.backend_identity,
        select: %{backend_identity: r.backend_identity, max_checked_at: max(r.checked_at)}
      )

    now = DateTime.utc_now(:second)

    Runtime.repo!().all(
      from(r in CheckResult,
        join: l in subquery(latest_at),
        on: r.backend_identity == l.backend_identity and r.checked_at == l.max_checked_at,
        where: r.monitor_id == ^monitor_id and r.operation == "inspect_certificate",
        order_by: [asc_nulls_last: r.ssl_expiry_date],
        select: %{
          hostname: r.backend_identity,
          ssl_expiry_date: r.ssl_expiry_date,
          health_verdict: r.health_verdict,
          checked_at: r.checked_at
        }
      )
    )
    |> Enum.map(fn row ->
      days = if row.ssl_expiry_date, do: DateTime.diff(row.ssl_expiry_date, now, :day)
      Map.put(row, :days_remaining, days)
    end)
  end

  @doc """
  Latest domain registration expiry status per domain for a monitor.
  days_remaining is derived from evidence["domain_expiry_date"] (ISO 8601 date string
  from WHOIS) and is nil when that field is absent or unparseable.
  """
  def expiring_domains(monitor_id) do
    latest_at =
      from(r in CheckResult,
        where: r.monitor_id == ^monitor_id and r.operation == "check_domain_expiry",
        group_by: r.backend_identity,
        select: %{backend_identity: r.backend_identity, max_checked_at: max(r.checked_at)}
      )

    today = Date.utc_today()

    Runtime.repo!().all(
      from(r in CheckResult,
        join: l in subquery(latest_at),
        on: r.backend_identity == l.backend_identity and r.checked_at == l.max_checked_at,
        where: r.monitor_id == ^monitor_id and r.operation == "check_domain_expiry",
        order_by: [asc: r.health_verdict],
        select: %{
          domain: r.backend_identity,
          evidence: r.evidence,
          health_verdict: r.health_verdict,
          checked_at: r.checked_at
        }
      )
    )
    |> Enum.map(fn row ->
      days =
        case get_in(row.evidence, ["domain_expiry_date"]) do
          str when is_binary(str) ->
            with {:ok, d} <- Date.from_iso8601(str), do: Date.diff(d, today)

          _ ->
            nil
        end

      row |> Map.put(:days_remaining, days) |> Map.delete(:evidence)
    end)
  end

  @doc """
  Compact bucketed status history for a monitor over a time window.
  Returns a list of `%{bucket_start: DateTime, status: atom}` with `buckets` entries
  (default 20), suitable for sparklines and history bars.

  Bucket status resolution: failed > degraded > healthy > unknown.
  A bucket containing only unknown verdicts resolves to :unknown (not :healthy).
  An empty bucket also resolves to :unknown.
  Only availability operations are included.
  """
  def compact_history(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    buckets = Keyword.get(opts, :buckets, 20)
    bucket_secs = div(hours * 3600, buckets)
    now = DateTime.utc_now(:second)
    since = DateTime.add(now, -hours * 3600, :second)

    # Subquery computes bucket_idx per row; outer query groups by it.
    # Splitting into two queries avoids a PostgreSQL grouping_error — if the
    # CAST(FLOOR(...)) expression appears in both SELECT and GROUP BY as separate
    # Ecto fragments, Postgres sees the raw column (checked_at) as ungrouped.
    inner =
      from(r in CheckResult,
        where:
          r.monitor_id == ^monitor_id and
            r.checked_at >= ^since and
            r.operation in @availability_operations,
        select: %{
          bucket_idx:
            fragment(
              "LEAST(CAST(FLOOR(EXTRACT(EPOCH FROM (? - ?::timestamptz)) / ?) AS integer), ?)",
              r.checked_at,
              ^since,
              ^bucket_secs,
              ^(buckets - 1)
            ),
          health_verdict: r.health_verdict
        }
      )

    rows =
      Runtime.repo!().all(
        from(s in subquery(inner),
          group_by: s.bucket_idx,
          select: {
            s.bucket_idx,
            fragment(
              "CASE MIN(CASE ? WHEN 'failed' THEN 0 WHEN 'degraded' THEN 1 WHEN 'healthy' THEN 2 ELSE 3 END) WHEN 0 THEN 'failed' WHEN 1 THEN 'degraded' WHEN 2 THEN 'healthy' ELSE 'unknown' END",
              s.health_verdict
            )
          }
        )
      )

    by_bucket = Map.new(rows, fn {idx, status_str} -> {idx, String.to_atom(status_str)} end)

    for i <- 0..(buckets - 1) do
      bstart = DateTime.add(since, i * bucket_secs, :second)
      %{bucket_start: bstart, status: Map.get(by_bucket, i, :unknown)}
    end
  end

  @doc """
  Average response time in milliseconds for availability operations over a time window.
  Returns an integer or nil when no results exist.
  """
  def avg_response_ms(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)

    case Runtime.repo!().one(
           from(r in CheckResult,
             where:
               r.monitor_id == ^monitor_id and
                 r.checked_at >= ^since and
                 r.operation in @availability_operations and
                 not is_nil(r.response_time_ms),
             select: avg(r.response_time_ms)
           )
         ) do
      nil -> nil
      %Decimal{} = d -> d |> Decimal.round(0) |> Decimal.to_integer()
      avg when is_integer(avg) -> avg
      avg when is_float(avg) -> round(avg)
    end
  end

  @doc """
  Count of pages in a failed or degraded health state for a monitor.
  """
  def failing_page_count(monitor_id) do
    Runtime.repo!().one(
      from(p in Page,
        where: p.monitor_id == ^monitor_id and p.health_state in [:failed, :degraded],
        select: count(p.id)
      )
    )
  end

  @doc """
  Count of content/assertion-based issues first observed within the time window.
  These represent content integrity check failures (rule assertions, link changes, etc.).
  """
  def content_change_count(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)

    Runtime.repo!().one(
      from(i in HealthIssue,
        where:
          i.monitor_id == ^monitor_id and
            i.category == :assertion and
            i.first_observed_at >= ^since,
        select: count(i.id)
      )
    ) || 0
  end

  @doc """
  Count of network/browser-related issues first observed within the time window.
  These represent browser and network check failures affecting monitored pages.
  """
  def console_error_page_count(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)

    Runtime.repo!().one(
      from(i in HealthIssue,
        where:
          i.monitor_id == ^monitor_id and
            i.category == :network and
            i.first_observed_at >= ^since,
        select: count(i.id)
      )
    ) || 0
  end

  defp later_dt(a, b), do: if(DateTime.compare(a, b) == :lt, do: b, else: a)

  # Merges a list of {start, finish} DateTime tuples so overlapping intervals are combined.
  # Expects and returns tuples where start < finish.
  defp merge_intervals([]), do: []

  defp merge_intervals(intervals) do
    intervals
    |> Enum.sort_by(fn {start, _} -> DateTime.to_unix(start) end)
    |> Enum.reduce([], fn {start, finish}, acc ->
      case acc do
        [] ->
          [{start, finish}]

        [{prev_start, prev_finish} | rest] ->
          if DateTime.compare(start, prev_finish) == :gt do
            [{start, finish}, {prev_start, prev_finish} | rest]
          else
            [{prev_start, later_dt(finish, prev_finish)} | rest]
          end
      end
    end)
  end
end

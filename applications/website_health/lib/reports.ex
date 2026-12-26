defmodule Contexla.Applications.WebsiteHealth.Reports do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{CheckResult, HealthIssue}

  # Operations that represent page/endpoint availability. Cert, DNS, and domain-expiry
  # checks are infrastructure signals, not availability signals, so they are excluded.
  @availability_operations ["browser_check", "http_check"]

  # Execution statuses that indicate the check tool itself failed to run, not that
  # the website was unavailable. These are excluded from availability calculations
  # so infrastructure flaps do not inflate downtime reporting.
  @infra_execution_statuses ["worker_unavailable", "queue_timeout"]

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
                 (is_nil(r.execution_status) or r.execution_status not in @infra_execution_statuses),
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

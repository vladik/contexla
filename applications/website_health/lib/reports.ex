defmodule Contexla.Applications.WebsiteHealth.Reports do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{CheckResult, HealthIssue}

  @doc """
  Percentage of healthy check results for a monitor over a time window.
  Returns an integer 0–100, or nil when there are no results yet.
  """
  def availability_pct(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)

    case Runtime.repo!().one(
           from(r in CheckResult,
             where: r.monitor_id == ^monitor_id and r.checked_at >= ^since,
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
  """
  def outage_seconds(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(:second), -hours * 3600, :second)
    now = DateTime.utc_now(:second)

    Runtime.repo!().all(
      from(i in HealthIssue,
        where:
          i.monitor_id == ^monitor_id and
            (i.first_observed_at >= ^since or is_nil(i.recovered_at)),
        select: %{first_observed_at: i.first_observed_at, recovered_at: i.recovered_at}
      )
    )
    |> Enum.reduce(0, fn issue, acc ->
      start = later_dt(issue.first_observed_at, since)
      finish = issue.recovered_at || now
      acc + max(DateTime.diff(finish, start, :second), 0)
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
end

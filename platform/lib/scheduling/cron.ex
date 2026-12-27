defmodule Contexla.Platform.Scheduling.Cron do
  @moduledoc "Thin wrapper around the `crontab` library for expression matching and scheduling."

  @doc "Returns true when the 5-field cron expression fires at the given UTC datetime."
  @spec matches?(String.t(), DateTime.t()) :: boolean()
  def matches?(expression, %DateTime{} = dt) do
    # Enforce exactly 5 fields — the crontab library accepts 4- and 6-field variants
    # (seconds precision, etc.) that we do not support.
    if String.split(expression) |> length() == 5 do
      with {:ok, expr} <- Crontab.CronExpression.Parser.parse(expression) do
        Crontab.DateChecker.matches_date?(expr, DateTime.to_naive(dt))
      else
        _ -> false
      end
    else
      false
    end
  end

  @doc """
  Returns the most recent UTC datetime at which the expression last fired at or before `now`.
  Returns nil when the expression is invalid or no previous occurrence can be computed.
  """
  @spec previous_run(String.t(), DateTime.t()) :: DateTime.t() | nil
  def previous_run(expression, %DateTime{} = now) do
    with {:ok, expr} <- Crontab.CronExpression.Parser.parse(expression),
         {:ok, naive} <- Crontab.Scheduler.get_previous_run_date(expr, DateTime.to_naive(now)) do
      DateTime.from_naive!(naive, "Etc/UTC")
    else
      _ -> nil
    end
  end

  @doc "Returns `{:ok, expr}` or `{:error, reason}` for use in changeset validators."
  @spec parse(String.t()) :: {:ok, Crontab.CronExpression.t()} | {:error, String.t()}
  def parse(expression), do: Crontab.CronExpression.Parser.parse(expression)
end

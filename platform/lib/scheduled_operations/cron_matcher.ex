defmodule Contexla.Platform.ScheduledOperations.CronMatcher do
  @moduledoc "Minimal 5-field cron expression matcher."

  @spec matches?(String.t(), DateTime.t()) :: boolean()
  def matches?(expression, %DateTime{} = dt) do
    case String.split(String.trim(expression)) do
      [min_expr, hour_expr, day_expr, month_expr, wday_expr] ->
        # 0 = Sunday for compatibility with cron convention
        wday = Date.day_of_week(dt, :sunday)
        wday = if wday == 7, do: 0, else: wday

        field_match?(min_expr, dt.minute) and
          field_match?(hour_expr, dt.hour) and
          field_match?(day_expr, dt.day) and
          field_match?(month_expr, dt.month) and
          field_match?(wday_expr, wday)

      _ ->
        false
    end
  end

  defp field_match?("*", _), do: true

  defp field_match?("*/" <> step, value) do
    case Integer.parse(step) do
      {n, ""} when n > 0 -> rem(value, n) == 0
      _ -> false
    end
  end

  defp field_match?(expr, value) do
    cond do
      String.contains?(expr, ",") ->
        expr
        |> String.split(",")
        |> Enum.any?(&field_match?(&1, value))

      String.contains?(expr, "-") ->
        case String.split(expr, "-") do
          [low, high] ->
            with {l, ""} <- Integer.parse(low),
                 {h, ""} <- Integer.parse(high) do
              value >= l and value <= h
            else
              _ -> false
            end

          _ ->
            false
        end

      true ->
        Integer.parse(expr) == {value, ""}
    end
  end
end

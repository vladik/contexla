defmodule Contexla.Applications.ContentFeeder.ContentFilter do
  @moduledoc """
  Evaluates content filter rules against an entry map.

  Rules are stored as `feed.filter_rules`: a list of conditions that must all
  pass (AND logic). An empty list passes everything.

  ## Rule format

      %{"field" => "title", "op" => "contains", "value" => "elixir"}

  `field` is a standard entry field: `title`, `url`, `author`, `summary`.
  `op` is one of:
  - `"contains"`     — field value contains the string
  - `"not_contains"` — field value does not contain the string
  - `"equals"`       — field value equals the string (case-sensitive)
  - `"not_equals"`   — field value does not equal the string
  - `"matches"`      — field value matches the regex pattern

  String comparisons are case-insensitive for `contains`/`not_contains`.
  `matches` uses `Regex.compile!/1` and falls back to `true` on invalid patterns.
  """

  @doc "Returns true if the entry passes all filter rules."
  @spec passes?([map()], map()) :: boolean()
  def passes?([], _entry_map), do: true

  def passes?(rules, entry_map) when is_list(rules) do
    Enum.all?(rules, &check_rule(entry_map, &1))
  end

  defp check_rule(entry_map, %{"field" => field, "op" => op, "value" => val})
       when is_binary(field) and is_binary(op) do
    actual = entry_map |> Map.get(field, "") |> to_string() |> String.downcase()
    val_lower = String.downcase(to_string(val))

    case op do
      "contains" -> String.contains?(actual, val_lower)
      "not_contains" -> not String.contains?(actual, val_lower)
      "equals" -> actual == val_lower
      "not_equals" -> actual != val_lower
      "matches" -> regex_match?(actual, val)
      _ -> true
    end
  end

  defp check_rule(_entry_map, _invalid_rule), do: true

  defp regex_match?(string, pattern) do
    case Regex.compile(pattern) do
      {:ok, re} -> Regex.match?(re, string)
      {:error, _} -> true
    end
  end
end

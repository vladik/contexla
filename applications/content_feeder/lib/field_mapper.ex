defmodule Contexla.Applications.ContentFeeder.FieldMapper do
  @moduledoc """
  Applies field mapping rules to an entry map before delivery.

  Rules are stored as `feed.field_mappings`: a list of maps, each specifying
  a `from` key (source field on the entry), a `to` key (destination field name),
  and an optional `transform`. When the list is empty, the entry is delivered
  as-is with no remapping.

  ## Rule format

      %{"from" => "summary", "to" => "content", "transform" => "strip_html"}

  `from` must be one of the standard entry fields: `title`, `url`, `author`,
  `summary`, `published_at`, `identity_key`, or any key present in `raw`.

  `transform` is optional. Supported values:
  - `"strip_html"`    — remove all HTML tags (via Floki)
  - `"truncate_200"`  — truncate to 200 characters
  - `"lowercase"`     — downcase the string
  - `"uppercase"`     — upcase the string
  - `"trim"`          — trim leading/trailing whitespace

  ## Transformation

  When rules are present, the output map contains only the keys declared in
  `to`. Fields not mentioned in any mapping are dropped from the payload.
  To preserve all standard fields plus remap some, include a passthrough rule
  for each field: `%{"from" => "title", "to" => "title"}`.
  """

  @doc "Apply field_mappings from a feed to an entry map."
  @spec apply([map()], map()) :: map()
  def apply([], entry_map), do: entry_map

  def apply(mappings, entry_map) when is_list(mappings) do
    Enum.reduce(mappings, %{}, fn mapping, acc ->
      from = mapping["from"]
      to = mapping["to"] || from
      transform = mapping["transform"]

      value = resolve_field(entry_map, from)
      Map.put(acc, to, apply_transform(value, transform))
    end)
  end

  defp resolve_field(entry_map, field) do
    Map.get(entry_map, field) || Map.get(entry_map["raw"] || %{}, field)
  end

  defp apply_transform(nil, _), do: nil
  defp apply_transform(value, nil), do: value

  defp apply_transform(value, "strip_html") when is_binary(value) do
    case Floki.parse_document(value) do
      {:ok, doc} -> Floki.text(doc, sep: " ") |> String.trim()
      _ -> value
    end
  end

  defp apply_transform(value, "truncate_200") when is_binary(value),
    do: String.slice(value, 0, 200)

  defp apply_transform(value, "lowercase") when is_binary(value), do: String.downcase(value)
  defp apply_transform(value, "uppercase") when is_binary(value), do: String.upcase(value)
  defp apply_transform(value, "trim") when is_binary(value), do: String.trim(value)
  defp apply_transform(value, _), do: value
end

defmodule Contexla.Applications.ContentFeeder.Fetcher do
  @moduledoc "Fetches and parses content from RSS, Atom, and JSON sources."

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.Feed

  @doc """
  Fetches a feed and returns a list of normalized entry maps.

  - JSON + connection: `connection_read_all` — paginated, authenticated, circuit-broken.
  - RSS/Atom + connection: `connection_read` — authenticated fetch, app parses XML.
  - Any type, no connection: direct HTTP, single page, no auth.

  `actor_id` and `instance_id` are threaded through to connection calls for audit context.
  Pass `nil` for both when calling from a system/background context.
  """
  @spec fetch(Feed.t(), binary() | nil, binary() | nil) :: {:ok, [map()]} | {:error, term()}
  def fetch(feed, actor_id \\ nil, instance_id \\ nil)

  def fetch(
        %Feed{source_connection_id: conn_id, source_type: :json, url: url},
        actor_id,
        instance_id
      )
      when not is_nil(conn_id) do
    case Runtime.connection_read_all(conn_id, url, [max_pages: 20], actor_id, instance_id) do
      {:ok, %{items: items}} -> {:ok, normalize_connection_items(items)}
      {:error, reason} -> {:error, reason}
    end
  end

  def fetch(
        %Feed{source_connection_id: conn_id, source_type: type, url: url},
        actor_id,
        instance_id
      )
      when not is_nil(conn_id) do
    case Runtime.connection_read(conn_id, url, nil, actor_id, instance_id) do
      {:ok, %{raw: raw}} -> parse_xml(raw, xml_tag(type))
      {:error, reason} -> {:error, reason}
    end
  end

  def fetch(
        %Feed{source_connection_id: nil, source_type: type, url: url},
        _actor_id,
        _instance_id
      ) do
    with {:ok, body} <- direct_get(url) do
      parse_body(type, body)
    end
  end

  @doc "Parses a feed body of the given type. Used for the no-connection path and testing."
  @spec parse_body(atom(), term()) :: {:ok, [map()]} | {:error, term()}
  def parse_body(:rss, body), do: parse_xml(body, "item")
  def parse_body(:atom, body), do: parse_xml(body, "entry")

  def parse_body(:json, body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> parse_body(:json, decoded)
      {:error, _} -> {:error, :invalid_json}
    end
  end

  def parse_body(:json, body) do
    {:ok, parse_json_feed(body)}
  end

  # Items returned by connection_read_all via fetch_page. Each item is either:
  # - a direct object (array-style API: GET /posts → [{...}, {...}])
  # - a wrapper document (JSON Feed: {"items": [...]})
  defp normalize_connection_items(items) when is_list(items) do
    Enum.flat_map(items, fn
      item when is_map(item) ->
        cond do
          is_list(Map.get(item, "items")) ->
            Enum.map(Map.get(item, "items"), &normalize_json_item/1)

          is_list(Map.get(item, "data")) ->
            Enum.map(Map.get(item, "data"), &normalize_json_item/1)

          is_list(Map.get(item, "results")) ->
            Enum.map(Map.get(item, "results"), &normalize_json_item/1)

          true ->
            [normalize_json_item(item)]
        end

      _ ->
        []
    end)
  end

  # No-connection JSON: look for a known array key; return [] for unrecognized structure.
  defp parse_json_feed(%{"items" => items}) when is_list(items),
    do: Enum.map(items, &normalize_json_item/1)

  defp parse_json_feed(%{"data" => data}) when is_list(data),
    do: Enum.map(data, &normalize_json_item/1)

  defp parse_json_feed(%{"results" => results}) when is_list(results),
    do: Enum.map(results, &normalize_json_item/1)

  defp parse_json_feed(list) when is_list(list),
    do: Enum.map(list, &normalize_json_item/1)

  defp parse_json_feed(_), do: []

  defp parse_xml(body, tag) when is_binary(body) do
    case Floki.parse_document(body) do
      {:ok, doc} ->
        entries = doc |> Floki.find(tag) |> Enum.map(&normalize_xml_item/1)
        {:ok, entries}

      {:error, _} ->
        {:error, :invalid_xml}
    end
  end

  defp xml_tag(:rss), do: "item"
  defp xml_tag(:atom), do: "entry"

  defp direct_get(url) do
    case Req.get(url, receive_timeout: 15_000) do
      {:ok, %{status: s, body: body}} when s in 200..299 -> {:ok, body}
      {:ok, %{status: s}} -> {:error, {:http_error, s}}
      {:error, reason} -> {:error, {:request_failed, reason}}
    end
  end

  defp normalize_xml_item(node) do
    guid = text(node, "guid") || text(node, "id") || text(node, "link")
    link = text(node, "link") || guid

    %{
      "identity_key" => strip_fragment(guid) || hash(inspect(node)),
      "title" => text(node, "title"),
      "url" => link,
      "author" => text(node, "author") || text(node, "dc:creator"),
      "summary" => text(node, "description") || text(node, "summary") || text(node, "content"),
      "published_at" =>
        parse_datetime(text(node, "pubdate") || text(node, "published") || text(node, "updated")),
      "raw" => %{"source" => "xml"}
    }
  end

  defp normalize_json_item(item) when is_map(item) do
    id = Map.get(item, "id") || Map.get(item, "guid") || Map.get(item, "url")

    %{
      "identity_key" => to_string(id || hash(Jason.encode!(item))),
      "title" => Map.get(item, "title"),
      "url" => Map.get(item, "url") || Map.get(item, "link"),
      "author" => Map.get(item, "author"),
      "summary" =>
        Map.get(item, "summary") || Map.get(item, "description") || Map.get(item, "content"),
      "published_at" =>
        parse_datetime(
          Map.get(item, "date_published") ||
            Map.get(item, "published_at") ||
            Map.get(item, "created_at")
        ),
      "raw" => item
    }
  end

  defp hash(data), do: :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

  defp text(node, tag) do
    case Floki.find(node, tag) do
      [] -> nil
      [first | _] -> first |> Floki.text() |> String.trim() |> strip_cdata() |> empty_to_nil()
    end
  end

  defp empty_to_nil(""), do: nil
  defp empty_to_nil(v), do: v

  defp strip_cdata("<![CDATA[" <> rest),
    do: rest |> String.replace_suffix("]]>", "") |> String.trim()

  defp strip_cdata(text), do: text

  defp strip_fragment(nil), do: nil

  defp strip_fragment(url) do
    case String.split(url, "#", parts: 2) do
      [base, _] -> base
      _ -> url
    end
  end

  defp parse_datetime(nil), do: nil

  defp parse_datetime(str) do
    case DateTime.from_iso8601(str) do
      {:ok, dt, _} ->
        DateTime.truncate(dt, :second)

      _ ->
        case parse_rfc2822(str) do
          {:ok, dt} -> DateTime.truncate(dt, :second)
          _ -> nil
        end
    end
  end

  @months %{
    "Jan" => 1,
    "Feb" => 2,
    "Mar" => 3,
    "Apr" => 4,
    "May" => 5,
    "Jun" => 6,
    "Jul" => 7,
    "Aug" => 8,
    "Sep" => 9,
    "Oct" => 10,
    "Nov" => 11,
    "Dec" => 12
  }

  # Parses RFC 2822 dates: "Mon, 13 Dec 2026 20:00:00 +0000" / "GMT" / "UTC"
  defp parse_rfc2822(str) do
    pattern =
      ~r/(?:\w+,\s+)?(\d{1,2})\s+(\w{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})\s+([\+\-]\d{4}|[A-Z]{2,5})/

    case Regex.run(pattern, str, capture: :all_but_first) do
      [day, mon, year, h, m, s, tz] ->
        with month when not is_nil(month) <- Map.get(@months, mon),
             {:ok, naive} <-
               NaiveDateTime.new(
                 String.to_integer(year),
                 month,
                 String.to_integer(day),
                 String.to_integer(h),
                 String.to_integer(m),
                 String.to_integer(s)
               ),
             {:ok, utc} <- DateTime.from_naive(naive, "Etc/UTC") do
          {:ok, DateTime.add(utc, -tz_offset_seconds(tz), :second)}
        else
          _ -> {:error, :invalid_rfc2822}
        end

      _ ->
        {:error, :no_match}
    end
  end

  defp tz_offset_seconds(tz) when tz in ~w(GMT UTC UT Z), do: 0

  defp tz_offset_seconds("+" <> rest) do
    String.to_integer(String.slice(rest, 0, 2)) * 3600 +
      String.to_integer(String.slice(rest, 2, 2)) * 60
  end

  defp tz_offset_seconds("-" <> rest) do
    -(String.to_integer(String.slice(rest, 0, 2)) * 3600 +
        String.to_integer(String.slice(rest, 2, 2)) * 60)
  end

  defp tz_offset_seconds(_), do: 0
end

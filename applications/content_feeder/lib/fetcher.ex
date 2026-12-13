defmodule Contexla.Applications.ContentFeeder.Fetcher do
  @moduledoc "Fetches and parses content from RSS, Atom, and JSON sources."

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.ContentFeeder.Source

  @doc """
  Fetches a source URL and returns a list of normalized item maps.

  When `source_connection_id` is set, the fetch goes through the platform
  connection (auth, circuit breaking, event logging). When nil, falls back
  to a direct HTTP call for public no-auth sources.
  """
  @spec fetch(Source.t()) :: {:ok, [map()]} | {:error, term()}
  def fetch(%Source{source_connection_id: nil, source_type: type, url: url}) do
    with {:ok, body} <- get(url) do
      parse_body(type, body)
    end
  end

  def fetch(%Source{source_connection_id: conn_id, source_type: type, url: url}) do
    case Runtime.gateway_read(conn_id, url) do
      {:ok, acquisition} ->
        body = if type == :json, do: acquisition.data, else: acquisition.raw
        parse_body(type, body)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Parses a feed body of the given type. Exposed for testing."
  @spec parse_body(atom(), term()) :: {:ok, [map()]} | {:error, term()}
  def parse_body(:rss, body), do: parse_xml(body, "item")
  def parse_body(:atom, body), do: parse_xml(body, "entry")
  def parse_body(:json, body), do: parse_json(body)

  defp get(url) do
    case Req.get(url, receive_timeout: 15_000) do
      {:ok, %{status: status, body: body}} when status in 200..299 -> {:ok, body}
      {:ok, %{status: status}} -> {:error, {:http_error, status}}
      {:error, reason} -> {:error, {:request_failed, reason}}
    end
  end

  defp parse_json(body) when is_map(body) do
    items =
      (Map.get(body, "items") || Map.get(body, "data") || Map.get(body, "results") || [])
      |> Enum.map(&normalize_json_item/1)

    {:ok, items}
  end

  defp parse_json(body) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> parse_json(decoded)
      {:error, _} -> {:error, :invalid_json}
    end
  end

  defp parse_xml(body, item_tag) when is_binary(body) do
    case Floki.parse_document(body) do
      {:ok, doc} ->
        items =
          doc
          |> Floki.find(item_tag)
          |> Enum.map(&normalize_xml_item/1)

        {:ok, items}

      {:error, _} ->
        {:error, :invalid_xml}
    end
  end

  defp normalize_xml_item(node) do
    guid = text(node, "guid") || text(node, "id") || text(node, "link")
    link = text(node, "link") || guid

    %{
      "identity_key" => guid || :crypto.hash(:sha256, inspect(node)) |> Base.encode16(case: :lower),
      "title" => text(node, "title"),
      "url" => link,
      "author" => text(node, "author") || text(node, "dc:creator"),
      "summary" => text(node, "description") || text(node, "summary") || text(node, "content"),
      "published_at" => parse_datetime(text(node, "pubDate") || text(node, "published") || text(node, "updated")),
      "raw" => %{"source" => "xml"}
    }
  end

  defp normalize_json_item(item) when is_map(item) do
    id = Map.get(item, "id") || Map.get(item, "guid") || Map.get(item, "url")

    %{
      "identity_key" => to_string(id || :crypto.hash(:sha256, Jason.encode!(item)) |> Base.encode16(case: :lower)),
      "title" => Map.get(item, "title"),
      "url" => Map.get(item, "url") || Map.get(item, "link"),
      "author" => Map.get(item, "author"),
      "summary" => Map.get(item, "summary") || Map.get(item, "description") || Map.get(item, "content"),
      "published_at" => parse_datetime(Map.get(item, "date_published") || Map.get(item, "published_at") || Map.get(item, "created_at")),
      "raw" => item
    }
  end

  defp text(node, tag) do
    case Floki.find(node, tag) do
      [] -> nil
      [first | _] -> first |> Floki.text() |> String.trim() |> empty_to_nil()
    end
  end

  defp empty_to_nil(""), do: nil
  defp empty_to_nil(v), do: v

  defp parse_datetime(nil), do: nil

  defp parse_datetime(str) do
    case DateTime.from_iso8601(str) do
      {:ok, dt, _} -> DateTime.truncate(dt, :second)
      _ -> nil
    end
  end
end

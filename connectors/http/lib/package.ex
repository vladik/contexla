defmodule Contexla.Connectors.Http.Package do
  @moduledoc "Makes HTTP requests and returns the response body. JSON responses are auto-parsed."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Sdk.Http.Fields, as: Settings
  alias Contexla.Connectors.Sdk.Http, as: HttpHelpers

  @max_bytes 32 * 1024 * 1024

  @impl true
  def label, do: "HTTP"

  @impl true
  def capabilities, do: [:read, :write]

  @impl true
  def settings_fields,
    do: Settings.endpoint() ++ Settings.default_headers() ++ Settings.http_auth()

  @impl true
  def open_connection(connection) do
    endpoint = (connection.settings || %{})["endpoint"] || ""
    credentials = connection.credentials || %{}

    if endpoint == "" do
      {:error, :missing_endpoint}
    else
      base = String.trim_trailing(endpoint, "/")

      case HttpHelpers.probe(base, credentials) do
        :ok -> {:ok, %{base_endpoint: base, credentials: credentials}}
        error -> error
      end
    end
  end

  @impl true
  def check_connection(%{base_endpoint: endpoint, credentials: credentials}) do
    HttpHelpers.probe(endpoint, credentials)
  end

  @impl true
  def test_connection(connection) do
    endpoint = (connection.settings || %{})["endpoint"] || ""

    if endpoint == "" do
      {:error, :missing_endpoint}
    else
      HttpHelpers.test(endpoint, connection.credentials)
    end
  end

  @impl true
  def read(%{resource: path}, state) do
    with {:ok, url} <- resolve_url(state, path),
         {:ok, auth_opts} <- HttpHelpers.auth_options(state.credentials) do
      options =
        [url: url, retry: false, receive_timeout: 30_000, decode_body: false]
        |> Keyword.merge(auth_opts)
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.get(options) do
        {:ok, %Req.Response{status: status, body: body} = response}
        when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
          media_type = content_type(response)

          {:ok,
           %{
             data: maybe_parse_json(body, media_type),
             raw: body,
             media_type: media_type,
             checksum: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower),
             excerpt: safe_excerpt(body),
             fetched_at: DateTime.utc_now(:second)
           }}

        {:ok, %Req.Response{status: status}} when status in 200..299 ->
          {:error, :response_too_large}

        {:ok, %Req.Response{status: status}} ->
          {:error, {:http_status, status}}

        {:error, _reason} ->
          {:error, :connection_unavailable}
      end
    end
  end

  @impl true
  def write(%{resource: path, payload: payload} = params, state) do
    method = Map.get(params, :method, :post)

    with {:ok, url} <- resolve_url(state, path),
         {:ok, auth_opts} <- HttpHelpers.auth_options(state.credentials) do
      options =
        [
          url: url,
          method: method,
          retry: false,
          receive_timeout: 60_000,
          body: encode_payload(payload),
          decode_body: false
        ]
        |> Keyword.merge(payload_content_type(payload))
        |> Keyword.merge(auth_opts)
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.request(options) do
        {:ok, %Req.Response{status: status}} when status in 200..299 ->
          {:ok, %{ref: nil, written_at: DateTime.utc_now(:second)}}

        {:ok, %Req.Response{status: status}} ->
          {:error, {:http_status, status}}

        {:error, _reason} ->
          {:error, :connection_unavailable}
      end
    end
  end

  @impl true
  def fetch_page(%{resource: path}, cursor, state) do
    with {:ok, url} <- page_url(state, path, cursor),
         {:ok, auth_opts} <- HttpHelpers.auth_options(state.credentials) do
      options =
        [url: url, retry: false, receive_timeout: 30_000, decode_body: false]
        |> Keyword.merge(auth_opts)
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.get(options) do
        {:ok, %Req.Response{status: status, body: body, headers: resp_headers}}
        when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
          items =
            case Jason.decode(body) do
              {:ok, list} when is_list(list) -> list
              {:ok, item} -> [item]
              _ -> []
            end

          {:ok,
           %{
             items: items,
             next_cursor: parse_next_cursor(resp_headers, cursor, items),
             raw: body,
             fetched_at: DateTime.utc_now(:second)
           }}

        {:ok, %Req.Response{status: status}} when status in 200..299 ->
          {:error, :response_too_large}

        {:ok, %Req.Response{status: status}} ->
          {:error, {:http_status, status}}

        {:error, _reason} ->
          {:error, :connection_unavailable}
      end
    end
  end

  # ── Private ─────────────────────────────────────────────────────────────────

  # Builds the final URL for a paginated request. Cursor URLs from Link headers
  # are validated to the same origin as the configured endpoint to prevent
  # credential injection into unintended hosts.
  defp page_url(state, path, :first), do: resolve_url(state, path)

  defp page_url(%{base_endpoint: base}, _path, {:cursor, next_url}) do
    if same_origin?(base, next_url),
      do: {:ok, next_url},
      else: {:error, :url_origin_mismatch}
  end

  defp page_url(state, path, {:offset, n}) do
    with {:ok, base_url} <- resolve_url(state, path) do
      {:ok, append_query_param(base_url, "offset", n)}
    end
  end

  defp page_url(state, path, {:page, n}) do
    with {:ok, base_url} <- resolve_url(state, path) do
      {:ok, append_query_param(base_url, "page", n)}
    end
  end

  # Resolves a path to a full URL. Absolute URLs are accepted only if they share
  # the same origin as the configured endpoint; off-origin absolute URLs are rejected
  # so credentials are never injected into unintended hosts.
  defp resolve_url(%{base_endpoint: base}, path) when is_binary(path) do
    if String.starts_with?(path, ["http://", "https://"]) do
      if same_origin?(base, path),
        do: {:ok, path},
        else: {:error, :url_origin_mismatch}
    else
      {:ok, base <> "/" <> String.trim_leading(path, "/")}
    end
  end

  defp resolve_url(_, path), do: {:ok, path}

  defp same_origin?(base, url) do
    %URI{scheme: s1, host: h1, port: p1} = URI.parse(base)
    %URI{scheme: s2, host: h2, port: p2} = URI.parse(url)
    s1 == s2 and String.downcase(h1 || "") == String.downcase(h2 || "") and p1 == p2
  end

  defp append_query_param(url, name, value) do
    sep = if String.contains?(url, "?"), do: "&", else: "?"
    url <> sep <> URI.encode_query(%{name => value})
  end

  defp parse_next_cursor(resp_headers, prev_cursor, items) do
    link =
      case resp_headers do
        %{"link" => [v | _]} -> v
        _ -> nil
      end

    if link do
      case Regex.run(~r/<([^>]+)>;\s*rel="next"/, link, capture: :all_but_first) do
        [url] -> {:cursor, url}
        _ -> :done
      end
    else
      case {prev_cursor, items} do
        {_, []} -> :done
        {{:offset, n}, _} -> {:offset, n + length(items)}
        {{:page, n}, _} -> {:page, n + 1}
        _ -> :done
      end
    end
  end

  defp content_type(response) do
    case Req.Response.get_header(response, "content-type") do
      [v | _] -> v |> String.split(";") |> hd() |> String.trim()
      [] -> "application/octet-stream"
    end
  end

  defp maybe_parse_json(body, media_type) do
    if String.contains?(media_type || "", "json") do
      case Jason.decode(body) do
        {:ok, parsed} -> parsed
        _ -> body
      end
    else
      body
    end
  end

  defp safe_excerpt(body) do
    slice = String.slice(body, 0, 2_000)
    if String.valid?(slice), do: slice, else: nil
  end

  defp encode_payload(payload) when is_map(payload), do: Jason.encode!(payload)
  defp encode_payload(payload), do: payload

  defp payload_content_type(payload) when is_map(payload),
    do: [headers: [{"content-type", "application/json"}]]

  defp payload_content_type(_), do: []
end

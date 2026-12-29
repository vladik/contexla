defmodule Contexla.Tools.EndpointProbe.Protocols.Http do
  @moduledoc """
  HTTP/HTTPS check protocol.

  Returns structured observations — never health verdicts. The calling
  application evaluates assertions and decides health meaning.

  Auth headers (Authorization, Cookie, X-Api-Key, X-Auth-Token) are stripped
  when following redirects to a different origin, unless the target origin is
  explicitly listed in authorized_origins.
  """

  @default_timeout_ms 15_000
  @default_max_redirects 10
  @response_size_limit 5 * 1024 * 1024

  def run(%{} = input) do
    url = Map.fetch!(input, "url")
    method = input |> Map.get("method", "GET") |> String.downcase() |> String.to_atom()
    headers = Map.get(input, "headers", %{})
    timeout_ms = Map.get(input, "timeout_ms", @default_timeout_ms)
    follow_redirects = Map.get(input, "follow_redirects", true)
    max_redirects = Map.get(input, "max_redirects", @default_max_redirects)
    response_capture = Map.get(input, "response_capture", "none")
    size_limit = Map.get(input, "response_size_limit_bytes", @response_size_limit)
    authorized_origins = Map.get(input, "authorized_origins", [])

    req =
      Req.new(
        url: url,
        method: method,
        headers: map_to_header_list(headers),
        receive_timeout: timeout_ms,
        finch: Contexla.Tools.EndpointProbe.Finch,
        redirect: false,
        decode_body: false,
        raw: true
      )

    start_ms = System.monotonic_time(:millisecond)
    result = follow_request(req, url, authorized_origins, max_redirects, follow_redirects, [])
    elapsed_ms = System.monotonic_time(:millisecond) - start_ms

    case result do
      {:ok, response, final_url, redirect_chain} ->
        body_bytes = byte_size(response.body)
        truncated = body_bytes > size_limit
        body = if truncated, do: binary_part(response.body, 0, size_limit), else: response.body

        {:ok,
         %{
           "status_code" => response.status,
           "response_time_ms" => elapsed_ms,
           "final_url" => final_url,
           "redirect_count" => length(redirect_chain),
           "redirect_chain" => redirect_chain,
           "response_headers" => headers_list_to_map(response.headers),
           "body" => capture_body(body, response_capture, response),
           "response_size_bytes" => body_bytes,
           "content_type" => content_type(response),
           "truncated" => truncated
         }}

      {:error, reason} ->
        {:error, %{"reason" => format_error(reason)}}
    end
  end

  defp follow_request(req, current_url, authorized_origins, remaining, follow?, chain) do
    case Req.request(req) do
      {:ok, %{status: status} = resp} when status in 301..308 and follow? and remaining > 0 ->
        location = get_redirect_location(resp, current_url)

        if location do
          next_req = build_redirect_req(req, current_url, location, authorized_origins)

          follow_request(
            next_req,
            location,
            authorized_origins,
            remaining - 1,
            true,
            chain ++ [%{"from" => current_url, "to" => location, "status" => status}]
          )
        else
          {:ok, resp, current_url, chain}
        end

      {:ok, resp} ->
        {:ok, resp, current_url, chain}

      {:error, %Req.TransportError{reason: reason}} ->
        {:error, reason}

      {:error, error} ->
        {:error, error}
    end
  end

  defp build_redirect_req(req, from_url, to_url, authorized_origins) do
    from_origin = parse_origin(from_url)
    to_origin = parse_origin(to_url)
    base = Req.merge(req, url: to_url, method: :get)

    if from_origin == to_origin or to_origin in authorized_origins do
      base
    else
      Req.merge(base, headers: drop_auth_headers(req.headers))
    end
  end

  defp parse_origin(url) do
    case URI.parse(url) do
      %URI{scheme: s, host: h, port: p} when is_binary(h) ->
        "#{s}://#{h}:#{p || default_port(s)}"

      _ ->
        url
    end
  end

  defp default_port("https"), do: 443
  defp default_port("http"), do: 80
  defp default_port(_), do: nil

  defp drop_auth_headers(headers) do
    Enum.reject(headers, fn {name, _} ->
      String.downcase(name) in ["authorization", "cookie", "x-api-key", "x-auth-token"]
    end)
  end

  defp get_redirect_location(response, base_url) do
    case List.keyfind(response.headers, "location", 0) do
      {_, location} ->
        uri = URI.parse(location)
        if uri.scheme, do: location, else: URI.merge(base_url, location) |> URI.to_string()

      nil ->
        nil
    end
  end

  defp capture_body(_body, "none", _response), do: nil
  defp capture_body(body, "full_body", _response), do: body

  defp capture_body(body, "excerpt", _response),
    do: binary_part(body, 0, min(byte_size(body), 2048))

  defp capture_body(body, _other, _response), do: body

  defp content_type(response) do
    case List.keyfind(response.headers, "content-type", 0) do
      {_, ct} -> ct |> String.split(";") |> List.first() |> String.trim()
      nil -> nil
    end
  end

  defp headers_list_to_map(headers) do
    Enum.reduce(headers, %{}, fn {k, v}, acc ->
      key = String.downcase(k)

      Map.update(acc, key, v, fn existing ->
        if is_list(existing), do: existing ++ [v], else: [existing, v]
      end)
    end)
  end

  defp map_to_header_list(map) when is_map(map) do
    Enum.map(map, fn {k, v} -> {to_string(k), to_string(v)} end)
  end

  defp map_to_header_list(_), do: []

  defp format_error(:timeout), do: "connection_timeout"
  defp format_error(:econnrefused), do: "connection_refused"
  defp format_error(:nxdomain), do: "dns_resolution_failed"
  defp format_error(:closed), do: "connection_closed"
  defp format_error(other), do: inspect(other)
end

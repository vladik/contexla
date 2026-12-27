defmodule Contexla.Tools.EndpointProbe.Protocols.Domain do
  @moduledoc """
  Domain expiry check protocol via RDAP (Registration Data Access Protocol).

  Queries rdap.org, which routes to the authoritative registrar RDAP endpoint
  for the domain's TLD. RDAP is the structured, machine-readable successor to WHOIS.

  - 200 response → domain registered; parse expiry, registrar
  - 404 response → domain available
  - Other error  → available: nil (inconclusive)
  """

  @default_timeout_ms 15_000
  @rdap_base "https://rdap.org/domain/"

  def run(%{} = input) do
    domain = Map.fetch!(input, "domain")
    timeout_ms = Map.get(input, "timeout_ms", @default_timeout_ms)

    url = @rdap_base <> URI.encode(domain)

    req =
      Req.new(
        url: url,
        receive_timeout: timeout_ms,
        finch: Contexla.Tools.EndpointProbe.Finch,
        decode_body: true
      )

    case Req.request(req) do
      {:ok, %{status: 200, body: body}} ->
        parse_rdap(domain, body)

      {:ok, %{status: 404}} ->
        {:ok,
         %{
           "domain" => domain,
           "available" => true,
           "expiry_date" => nil,
           "days_until_expiry" => nil,
           "registrar" => nil
         }}

      {:ok, %{status: status}} ->
        {:error, %{"reason" => "rdap_error", "status_code" => status}}

      {:error, %Req.TransportError{reason: reason}} ->
        {:error, %{"reason" => format_error(reason)}}

      {:error, error} ->
        {:error, %{"reason" => inspect(error)}}
    end
  end

  defp parse_rdap(domain, body) when is_map(body) do
    expiry_date = extract_event_date(body, "expiration")
    registrar = extract_registrar(body)

    days_until_expiry =
      case expiry_date do
        nil -> nil
        dt -> DateTime.diff(dt, DateTime.utc_now(), :second) |> div(86_400)
      end

    {:ok,
     %{
       "domain" => domain,
       "available" => false,
       "expiry_date" => if(expiry_date, do: DateTime.to_iso8601(expiry_date), else: nil),
       "days_until_expiry" => days_until_expiry,
       "registrar" => registrar
     }}
  rescue
    e -> {:error, %{"reason" => "rdap_parse_error: #{Exception.message(e)}"}}
  end

  defp parse_rdap(domain, _body) do
    {:ok,
     %{
       "domain" => domain,
       "available" => nil,
       "expiry_date" => nil,
       "days_until_expiry" => nil,
       "registrar" => nil
     }}
  end

  defp extract_event_date(%{"events" => events}, action) when is_list(events) do
    events
    |> Enum.find(fn e -> e["eventAction"] == action end)
    |> case do
      %{"eventDate" => date_str} -> parse_iso8601(date_str)
      _ -> nil
    end
  end

  defp extract_event_date(_, _), do: nil

  defp extract_registrar(%{"entities" => entities}) when is_list(entities) do
    registrar_entity =
      Enum.find(entities, fn e ->
        roles = e["roles"] || []
        "registrar" in roles
      end)

    case registrar_entity do
      nil -> nil
      entity -> extract_fn_from_vcard(entity) || entity["handle"]
    end
  end

  defp extract_registrar(_), do: nil

  defp extract_fn_from_vcard(%{"vcardArray" => ["vcard", props]}) when is_list(props) do
    props
    |> Enum.find(fn prop -> is_list(prop) and List.first(prop) == "fn" end)
    |> case do
      [_name, _params, _type, value] -> value
      _ -> nil
    end
  end

  defp extract_fn_from_vcard(_), do: nil

  defp parse_iso8601(nil), do: nil

  defp parse_iso8601(str) do
    case DateTime.from_iso8601(str) do
      {:ok, dt, _offset} -> dt
      _ -> nil
    end
  end

  defp format_error(:timeout), do: "connection_timeout"
  defp format_error(:econnrefused), do: "connection_refused"
  defp format_error(:nxdomain), do: "dns_resolution_failed"
  defp format_error(other), do: inspect(other)
end

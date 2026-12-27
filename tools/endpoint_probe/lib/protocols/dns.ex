defmodule Contexla.Tools.EndpointProbe.Protocols.Dns do
  @moduledoc """
  DNS resolution protocol.

  Resolves A, AAAA, MX, NS, CNAME, TXT, and SOA records using Erlang's
  :inet_res. No external dependencies.
  """

  @default_timeout_ms 5_000

  def run(%{} = input) do
    hostname = Map.fetch!(input, "hostname")
    record_type = Map.fetch!(input, "record_type")
    timeout_ms = Map.get(input, "timeout_ms", @default_timeout_ms)

    hostname_charlist = String.to_charlist(hostname)
    type = String.to_atom(String.downcase(record_type))

    case :inet_res.resolve(hostname_charlist, :in, type, timeout: timeout_ms) do
      {:ok, dns_msg} ->
        answers = :inet_dns.msg(dns_msg, :anlist)
        records = Enum.map(answers, &format_record/1)

        ttl =
          case records do
            [] -> nil
            _ -> :inet_dns.rr(hd(answers), :ttl)
          end

        {:ok,
         %{
           "hostname" => hostname,
           "record_type" => record_type,
           "records" => records,
           "count" => length(records),
           "ttl_seconds" => ttl
         }}

      {:error, :nxdomain} ->
        {:ok,
         %{
           "hostname" => hostname,
           "record_type" => record_type,
           "records" => [],
           "count" => 0,
           "ttl_seconds" => nil,
           "nxdomain" => true
         }}

      {:error, reason} ->
        {:error, %{"reason" => format_error(reason)}}
    end
  end

  defp format_record(rr) do
    type = :inet_dns.rr(rr, :type)
    data = :inet_dns.rr(rr, :data)
    format_data(type, data)
  end

  defp format_data(:a, {a, b, c, d}), do: "#{a}.#{b}.#{c}.#{d}"

  defp format_data(:aaaa, {a, b, c, d, e, f, g, h}) do
    [a, b, c, d, e, f, g, h]
    |> Enum.map(&Integer.to_string(&1, 16))
    |> Enum.map(&String.downcase/1)
    |> Enum.join(":")
  end

  defp format_data(:mx, {priority, exchange}) do
    %{"priority" => priority, "exchange" => List.to_string(exchange)}
  end

  defp format_data(:ns, name) when is_list(name), do: List.to_string(name)
  defp format_data(:ns, name), do: inspect(name)

  defp format_data(:cname, name) when is_list(name), do: List.to_string(name)
  defp format_data(:cname, name), do: inspect(name)

  defp format_data(:txt, strings) when is_list(strings) do
    strings
    |> Enum.map(fn s -> if is_list(s), do: List.to_string(s), else: to_string(s) end)
    |> Enum.join("")
  end

  defp format_data(:soa, {mname, rname, serial, refresh, retry, expire, minimum}) do
    %{
      "mname" => format_name(mname),
      "rname" => format_name(rname),
      "serial" => serial,
      "refresh" => refresh,
      "retry" => retry,
      "expire" => expire,
      "minimum" => minimum
    }
  end

  defp format_data(_type, data), do: inspect(data)

  defp format_name(name) when is_list(name), do: List.to_string(name)
  defp format_name(name), do: inspect(name)

  defp format_error(:timeout), do: "dns_timeout"
  defp format_error(:servfail), do: "server_failure"
  defp format_error(:notimp), do: "not_implemented"
  defp format_error(:refused), do: "query_refused"
  defp format_error(other), do: inspect(other)
end

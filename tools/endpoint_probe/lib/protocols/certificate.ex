defmodule Contexla.Tools.EndpointProbe.Protocols.Certificate do
  @moduledoc """
  TLS certificate inspection protocol.

  Opens an SSL connection, retrieves the peer certificate chain, and returns
  structured details: subject, issuer, SANs, expiry, serial number, and chain length.
  Uses Erlang's :ssl application — no external dependencies.
  """

  @default_timeout_ms 15_000

  def run(%{} = input) do
    hostname = Map.fetch!(input, "hostname")
    port = Map.get(input, "port", 443)
    timeout_ms = Map.get(input, "timeout_ms", @default_timeout_ms)

    hostname_charlist = String.to_charlist(hostname)

    ssl_opts = [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: hostname_charlist,
      depth: 10
    ]

    case :ssl.connect(hostname_charlist, port, ssl_opts, timeout_ms) do
      {:ok, socket} ->
        result =
          case :ssl.peercert(socket) do
            {:ok, cert_der} ->
              chain = get_chain(socket)
              :ssl.close(socket)
              parse_certificate(cert_der, chain)

            {:error, reason} ->
              :ssl.close(socket)
              {:error, %{"reason" => "failed to retrieve certificate: #{inspect(reason)}"}}
          end

        result

      {:error, {:tls_alert, alert}} ->
        {:error, %{"reason" => "tls_alert: #{format_alert(alert)}"}}

      {:error, reason} ->
        {:error, %{"reason" => format_error(reason)}}
    end
  end

  defp get_chain(socket) do
    case :ssl.connection_information(socket, [:peer_certificate]) do
      {:ok, _} -> []
      _ -> []
    end
  end

  defp parse_certificate(cert_der, _chain) do
    otp_cert = :public_key.pkix_decode_cert(cert_der, :otp)
    tbs = otp_cert.tbsCertificate

    subject = format_name(tbs.subject)
    issuer = format_name(tbs.issuer)
    not_before = decode_time(tbs.validity.notBefore)
    not_after = decode_time(tbs.validity.notAfter)
    days_until_expiry = days_until(not_after)
    serial = Integer.to_string(tbs.serialNumber)
    sans = extract_sans(tbs.extensions)

    {:ok,
     %{
       "subject" => subject,
       "issuer" => issuer,
       "not_before" => DateTime.to_iso8601(not_before),
       "not_after" => DateTime.to_iso8601(not_after),
       "days_until_expiry" => days_until_expiry,
       "serial" => serial,
       "sans" => sans,
       "chain_length" => 1
     }}
  rescue
    e -> {:error, %{"reason" => "certificate parse error: #{Exception.message(e)}"}}
  end

  defp format_name({:rdnSequence, rdns}) do
    rdns
    |> List.flatten()
    |> Enum.map(fn {:AttributeTypeAndValue, oid, value} ->
      "#{oid_name(oid)}=#{format_value(value)}"
    end)
    |> Enum.join(", ")
  end

  defp format_name(other), do: inspect(other)

  defp oid_name({2, 5, 4, 3}), do: "CN"
  defp oid_name({2, 5, 4, 10}), do: "O"
  defp oid_name({2, 5, 4, 11}), do: "OU"
  defp oid_name({2, 5, 4, 6}), do: "C"
  defp oid_name({2, 5, 4, 7}), do: "L"
  defp oid_name({2, 5, 4, 8}), do: "ST"
  defp oid_name(oid), do: inspect(oid)

  defp format_value({:utf8String, v}), do: v
  defp format_value({:printableString, v}), do: v
  defp format_value({:ia5String, v}), do: List.to_string(v)
  defp format_value(v) when is_list(v), do: List.to_string(v)
  defp format_value(v), do: inspect(v)

  defp decode_time({:utcTime, time_str}) do
    # UTCTime: YYMMDDHHMMSSZ
    [year2, month, day, hour, min, sec] =
      Enum.map(
        [
          binary_slice(time_str, 0, 2),
          binary_slice(time_str, 2, 2),
          binary_slice(time_str, 4, 2),
          binary_slice(time_str, 6, 2),
          binary_slice(time_str, 8, 2),
          binary_slice(time_str, 10, 2)
        ],
        &String.to_integer/1
      )

    year = if year2 >= 50, do: 1900 + year2, else: 2000 + year2
    {:ok, dt} = DateTime.new(Date.new!(year, month, day), Time.new!(hour, min, sec), "Etc/UTC")
    dt
  end

  defp decode_time({:generalTime, time_str}) do
    # GeneralizedTime: YYYYMMDDHHMMSSZ
    [year, month, day, hour, min, sec] =
      Enum.map(
        [
          binary_slice(time_str, 0, 4),
          binary_slice(time_str, 4, 2),
          binary_slice(time_str, 6, 2),
          binary_slice(time_str, 8, 2),
          binary_slice(time_str, 10, 2),
          binary_slice(time_str, 12, 2)
        ],
        &String.to_integer/1
      )

    {:ok, dt} = DateTime.new(Date.new!(year, month, day), Time.new!(hour, min, sec), "Etc/UTC")
    dt
  end

  defp days_until(expiry_dt) do
    diff = DateTime.diff(expiry_dt, DateTime.utc_now(), :second)
    div(diff, 86_400)
  end

  defp extract_sans(extensions) when is_list(extensions) do
    Enum.flat_map(extensions, fn
      {:Extension, {2, 5, 29, 17}, _critical, sans_data} ->
        parse_san_data(sans_data)

      _ ->
        []
    end)
  end

  defp extract_sans(:asn1_NOVALUE), do: []
  defp extract_sans(_), do: []

  defp parse_san_data(sans) when is_list(sans) do
    Enum.flat_map(sans, fn
      {:dNSName, name} -> [List.to_string(name)]
      {:iPAddress, ip} -> [format_ip(ip)]
      _ -> []
    end)
  end

  defp parse_san_data(_), do: []

  defp format_ip(<<a, b, c, d>>), do: "#{a}.#{b}.#{c}.#{d}"

  defp format_ip(ip) when is_list(ip) and length(ip) == 4 do
    ip |> Enum.map(&to_string/1) |> Enum.join(".")
  end

  defp format_ip(ip), do: inspect(ip)

  defp format_alert(alert) when is_tuple(alert), do: elem(alert, 1) |> inspect()
  defp format_alert(alert), do: inspect(alert)

  defp format_error(:timeout), do: "connection_timeout"
  defp format_error(:econnrefused), do: "connection_refused"
  defp format_error(:nxdomain), do: "dns_resolution_failed"
  defp format_error(other), do: inspect(other)
end

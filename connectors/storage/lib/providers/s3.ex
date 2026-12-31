defmodule Contexla.Connectors.Storage.Providers.S3 do
  @moduledoc "S3-compatible object storage provider (AWS S3, MinIO, Cloudflare R2, Backblaze B2)."

  @max_bytes 100 * 1024 * 1024

  def open(settings, credentials) do
    with {:ok, config} <- build_config(settings, credentials),
         {:ok, bucket} <- require_field(settings, "bucket"),
         :ok <- probe(bucket, config) do
      {:ok,
       %{
         provider: "s3_compatible",
         bucket: bucket,
         prefix: Map.get(settings, "prefix", ""),
         config: config
       }}
    end
  end

  def check(%{bucket: bucket, config: config}), do: probe(bucket, config)

  def read(key, %{bucket: bucket, prefix: prefix, config: config}) do
    full_key = prefix <> key

    case ExAws.S3.get_object(bucket, full_key) |> ExAws.request(config) do
      {:ok, %{status_code: status, body: body, headers: headers}} when status in 200..299 ->
        if byte_size(body) > @max_bytes do
          {:error, :response_too_large}
        else
          media_type = header_value(headers, "content-type", "application/octet-stream")

          {:ok,
           %{
             data: body,
             raw: body,
             media_type: media_type,
             checksum: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower),
             excerpt: nil,
             fetched_at: DateTime.utc_now(:second)
           }}
        end

      {:ok, %{status_code: status}} ->
        {:error, {:http_status, status}}

      {:error, {:http_error, status, _}} ->
        {:error, {:http_status, status}}

      {:error, _} ->
        {:error, :connection_unavailable}
    end
  end

  def write(key, params, %{bucket: bucket, prefix: prefix, config: config}) do
    full_key = prefix <> key
    method = Map.get(params, :method, Map.get(params, "method", :put))
    payload = Map.get(params, :payload, Map.get(params, "payload", <<>>))

    if method == :delete do
      case ExAws.S3.delete_object(bucket, full_key) |> ExAws.request(config) do
        {:ok, _} -> {:ok, %{ref: full_key, written_at: DateTime.utc_now(:second)}}
        {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    else
      {body, content_type} = encode_payload(payload)

      case ExAws.S3.put_object(bucket, full_key, body, content_type: content_type)
           |> ExAws.request(config) do
        {:ok, _} -> {:ok, %{ref: full_key, written_at: DateTime.utc_now(:second)}}
        {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  defp probe(bucket, config) do
    case ExAws.S3.list_objects_v2(bucket, max_keys: 1) |> ExAws.request(config) do
      {:ok, _} -> :ok
      {:error, {:http_error, 403, _}} -> :ok
      {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
      {:error, _} -> {:error, :connection_unavailable}
    end
  end

  defp build_config(settings, credentials) do
    access_key = credentials["access_key_id"]
    secret_key = credentials["secret_access_key"]

    if blank?(access_key) or blank?(secret_key) do
      {:error, :missing_credentials}
    else
      region = settings["region"] || "us-east-1"

      base = [
        access_key_id: access_key,
        secret_access_key: secret_key,
        region: region,
        http_client: ExAws.Request.Hackney
      ]

      overrides =
        case settings["endpoint"] do
          url when is_binary(url) and url != "" -> endpoint_opts(url)
          _ -> []
        end

      {:ok, base ++ overrides}
    end
  end

  defp endpoint_opts(url) do
    uri = URI.parse(url)
    scheme = (uri.scheme || "https") <> "://"
    host = uri.host || url
    port = uri.port || if(uri.scheme == "http", do: 80, else: 443)
    [host: host, scheme: scheme, port: port]
  end

  defp require_field(map, key) do
    case map[key] do
      v when is_binary(v) and v != "" -> {:ok, v}
      _ -> {:error, {:missing_field, key}}
    end
  end

  defp header_value(headers, name, default) do
    case Enum.find(headers, fn {k, _} -> String.downcase(to_string(k)) == name end) do
      {_, v} -> v |> to_string() |> String.split(";") |> hd() |> String.trim()
      nil -> default
    end
  end

  defp encode_payload(payload) when is_map(payload),
    do: {Jason.encode!(payload), "application/json"}

  defp encode_payload(payload) when is_binary(payload), do: {payload, "application/octet-stream"}

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?(_), do: false
end

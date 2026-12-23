defmodule Contexla.Connectors.Storage.Package do
  @moduledoc "Reads and writes objects in S3-compatible object storage."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  @max_bytes 100 * 1024 * 1024

  @impl true
  def label, do: "Storage"

  @impl true
  def capabilities, do: [:read, :write]

  @impl true
  def settings_fields do
    [
      %{
        key: :bucket,
        label: "Bucket",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: "The bucket name to read from and write to.",
        placeholder: "my-bucket",
        options: nil,
        show_when: nil
      },
      %{
        key: :region,
        label: "Region",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: "AWS region, e.g. us-east-1. For S3-compatible services set 'auto' or any value your provider requires.",
        placeholder: "us-east-1",
        options: nil,
        show_when: nil
      },
      %{
        key: :endpoint,
        label: "Custom endpoint",
        type: :url,
        secret: false,
        store: :settings,
        section: :connection,
        required: false,
        hint: "Override the S3 endpoint for MinIO, Cloudflare R2, Backblaze B2, or other S3-compatible services. Leave blank for AWS S3.",
        placeholder: "https://s3.us-west-002.backblazeb2.com",
        options: nil,
        show_when: nil
      },
      %{
        key: :prefix,
        label: "Key prefix",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: false,
        hint: "Optional prefix prepended to every object key, e.g. uploads/images/",
        placeholder: nil,
        options: nil,
        show_when: nil
      },
      %{
        key: :access_key_id,
        label: "Access key ID",
        type: :text,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: nil
      },
      %{
        key: :secret_access_key,
        label: "Secret access key",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: "Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: nil
      }
    ]
  end

  @impl true
  def open_connection(connection) do
    settings = connection.settings || %{}
    credentials = connection.credentials || %{}

    with {:ok, config} <- build_config(settings, credentials),
         {:ok, bucket} <- require_setting(settings, "bucket"),
         :ok <- probe_bucket(bucket, config) do
      {:ok, %{bucket: bucket, prefix: Map.get(settings, "prefix", ""), config: config}}
    end
  end

  @impl true
  def check_connection(%{bucket: bucket, config: config}) do
    probe_bucket(bucket, config)
  end

  @impl true
  def read(%{endpoint: key}, %{bucket: bucket, prefix: prefix, config: config}) do
    full_key = prefix <> key

    case ExAws.S3.get_object(bucket, full_key) |> ExAws.request(config) do
      {:ok, %{status_code: status, body: body, headers: headers}} when status in 200..299 ->
        if byte_size(body) > @max_bytes do
          {:error, :response_too_large}
        else
          media_type = content_type_from_headers(headers)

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

  @impl true
  def write(%{endpoint: key, payload: payload} = params, %{bucket: bucket, prefix: prefix, config: config}) do
    full_key = prefix <> key
    method = Map.get(params, :method, :put)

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

  @impl true
  def test_connection(connection) do
    settings = connection.settings || %{}
    credentials = connection.credentials || %{}

    with {:ok, config} <- build_config(settings, credentials),
         {:ok, bucket} <- require_setting(settings, "bucket") do
      probe_bucket(bucket, config)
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

  # Accepts a 403 (access denied) as healthy — the bucket exists and the endpoint
  # is reachable; ListBucket may simply not be granted for this key pair.
  defp probe_bucket(bucket, config) do
    case ExAws.S3.list_objects_v2(bucket, max_keys: 1) |> ExAws.request(config) do
      {:ok, _} -> :ok
      {:error, {:http_error, 403, _}} -> :ok
      {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
      {:error, _} -> {:error, :connection_unavailable}
    end
  end

  defp require_setting(settings, "bucket") do
    case settings["bucket"] do
      v when is_binary(v) and v != "" -> {:ok, v}
      _ -> {:error, :missing_bucket}
    end
  end

  defp require_setting(settings, key) do
    case settings[key] do
      v when is_binary(v) and v != "" -> {:ok, v}
      _ -> {:error, :missing_setting}
    end
  end

  defp content_type_from_headers(headers) do
    headers
    |> Enum.find(fn {k, _v} -> String.downcase(to_string(k)) == "content-type" end)
    |> case do
      {_, v} -> v |> String.split(";") |> hd() |> String.trim()
      nil -> "application/octet-stream"
    end
  end

  defp encode_payload(payload) when is_map(payload), do: {Jason.encode!(payload), "application/json"}
  defp encode_payload(payload) when is_binary(payload), do: {payload, "application/octet-stream"}

  defp blank?(nil), do: true
  defp blank?(""), do: true
  defp blank?(_), do: false
end

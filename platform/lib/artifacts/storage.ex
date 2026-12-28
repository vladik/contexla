defmodule Contexla.Platform.Artifacts.Storage do
  @moduledoc "Internal S3 client for Artifact file bytes. Not a pluggable provider."

  def configured? do
    config() != nil
  end

  def check_health do
    with {:ok, cfg} <- require_config() do
      s3_config = build_s3_config(cfg)

      case ExAws.S3.list_objects_v2(cfg[:bucket], max_keys: 1) |> ExAws.request(s3_config) do
        {:ok, _} -> :ok
        {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  def ensure_bucket do
    with {:ok, cfg} <- require_config() do
      s3_config = build_s3_config(cfg)

      case ExAws.S3.put_bucket(cfg[:bucket], cfg[:region] || "us-east-1")
           |> ExAws.request(s3_config) do
        {:ok, _} -> :ok
        # Bucket already exists (owned by us or another account in same region)
        {:error, {:http_error, 409, _}} -> :ok
        # No PutBucket permission — bucket is externally provisioned; connectivity
        # will be verified by the subsequent list_objects call in check_health.
        {:error, {:http_error, 403, _}} -> :ok
        {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  def put_object(key, bytes, content_type) do
    with {:ok, cfg} <- require_config() do
      s3_config = build_s3_config(cfg)

      case ExAws.S3.put_object(cfg[:bucket], key, bytes, content_type: content_type)
           |> ExAws.request(s3_config) do
        {:ok, _} -> :ok
        {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  def get_object(key, expected_max_bytes \\ nil) do
    with {:ok, cfg} <- require_config() do
      s3_config = build_s3_config(cfg)

      max_bytes =
        expected_max_bytes ||
          Application.get_env(:contexla, :artifacts, [])[:max_file_size_bytes] ||
          32 * 1024 * 1024

      # Use a byte-range request: if the object exceeds max_bytes, S3 returns HTTP 206
      # with a Content-Range header exposing the full size, letting us reject before
      # the full body is loaded. No separate HEAD preflight needed.
      range = "bytes=0-#{max_bytes}"

      case ExAws.S3.get_object(cfg[:bucket], key, range: range) |> ExAws.request(s3_config) do
        {:ok, %{status_code: 206, body: body, headers: headers}} ->
          total = parse_content_range_total(headers)

          if total && total > max_bytes do
            {:error, {:file_too_large, total, max_bytes}}
          else
            {:ok, body}
          end

        {:ok, %{status_code: status, body: body}} when status in 200..299 ->
          actual = byte_size(body)

          if actual > max_bytes do
            {:error, {:file_too_large, actual, max_bytes}}
          else
            {:ok, body}
          end

        {:ok, %{status_code: 404}} ->
          {:error, :not_found}

        {:ok, %{status_code: status}} ->
          {:error, {:http_status, status}}

        {:error, {:http_error, 404, _}} ->
          {:error, :not_found}

        {:error, {:http_error, status, _}} ->
          {:error, {:http_status, status}}

        {:error, _} ->
          {:error, :connection_unavailable}
      end
    end
  end

  defp parse_content_range_total(headers) do
    Enum.find_value(headers, fn {k, v} ->
      if String.downcase(to_string(k)) == "content-range", do: v
    end)
    |> then(fn
      nil ->
        nil

      value ->
        case Regex.run(~r{/(\d+)$}, value) do
          [_, n] -> String.to_integer(n)
          _ -> nil
        end
    end)
  end

  def delete_object(key) do
    with {:ok, cfg} <- require_config() do
      s3_config = build_s3_config(cfg)

      case ExAws.S3.delete_object(cfg[:bucket], key) |> ExAws.request(s3_config) do
        {:ok, _} -> :ok
        {:error, {:http_error, status, _}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  # ── Private ──────────────────────────────────────────────────────────────────

  defp require_config do
    case config() do
      nil -> {:error, :not_configured}
      cfg -> {:ok, cfg}
    end
  end

  defp config, do: Application.get_env(:contexla, :artifacts_storage)

  defp build_s3_config(cfg) do
    endpoint = cfg[:endpoint] || ""
    uri = URI.parse(endpoint)
    scheme = (uri.scheme || "https") <> "://"
    host = uri.host || endpoint
    port = uri.port || if(uri.scheme == "http", do: 80, else: 443)

    [
      access_key_id: cfg[:access_key_id],
      secret_access_key: cfg[:secret_access_key],
      region: cfg[:region] || "us-east-1",
      host: host,
      scheme: scheme,
      port: port,
      http_client: ExAws.Request.Hackney
    ]
  end
end

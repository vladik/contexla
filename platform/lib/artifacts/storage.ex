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

      with :ok <- preflight_size_check(cfg, key, max_bytes, s3_config) do
        case ExAws.S3.get_object(cfg[:bucket], key) |> ExAws.request(s3_config) do
          {:ok, %{status_code: status, body: body}} when status in 200..299 ->
            if byte_size(body) > max_bytes do
              {:error, :response_too_large}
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
  end

  defp preflight_size_check(cfg, key, max_bytes, s3_config) do
    case ExAws.S3.head_object(cfg[:bucket], key) |> ExAws.request(s3_config) do
      {:ok, %{headers: headers}} ->
        case List.keyfind(headers, "content-length", 0) do
          {_, v} ->
            size = String.to_integer(v)
            if size > max_bytes, do: {:error, :response_too_large}, else: :ok

          nil ->
            :ok
        end

      {:error, {:http_error, 404, _}} ->
        {:error, :not_found}

      {:error, _} ->
        # HEAD failure is non-fatal; the subsequent GET will surface any real error.
        :ok
    end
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

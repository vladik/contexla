defmodule Contexla.Setup.Validate do
  @moduledoc "Infrastructure connectivity checks used by Setup."

  def check_postgresql(%{database_url: url}) when is_binary(url) do
    case parse_database_url(url) do
      {:error, reason} ->
        {:error, {:invalid_database_url, reason}}

      {:ok, opts} ->
        case Postgrex.start_link(opts ++ [timeout: 5_000]) do
          {:ok, pid} ->
            result = Postgrex.query(pid, "SELECT 1", [], timeout: 5_000)
            GenServer.stop(pid, :normal)

            case result do
              {:ok, _} -> :ok
              {:error, reason} -> {:error, {:query_failed, inspect(reason)}}
            end

          {:error, reason} ->
            {:error, {:connection_failed, inspect(reason)}}
        end
    end
  end

  def check_postgresql(_), do: {:error, :database_url_not_set}

  def check_s3(%{artifacts_endpoint: endpoint, artifacts_bucket: bucket} = config)
      when is_binary(endpoint) and is_binary(bucket) do
    ex_config = build_ex_aws_config(config)
    probe_key = "setup-probe-#{System.unique_integer([:positive])}"

    with {:ok, _} <-
           ExAws.S3.put_object(bucket, probe_key, "probe") |> ExAws.request(ex_config),
         {:ok, _} <- ExAws.S3.get_object(bucket, probe_key) |> ExAws.request(ex_config),
         {:ok, _} <- ExAws.S3.delete_object(bucket, probe_key) |> ExAws.request(ex_config) do
      :ok
    else
      {:error, reason} -> {:error, {:s3_probe_failed, reason}}
    end
  end

  def check_s3(_), do: {:error, :s3_config_incomplete}

  def ensure_bucket(%{artifacts_endpoint: endpoint, artifacts_bucket: bucket} = config)
      when is_binary(endpoint) and is_binary(bucket) do
    ex_config = build_ex_aws_config(config)

    case ExAws.S3.put_bucket(bucket, config[:artifacts_region] || "us-east-1")
         |> ExAws.request(ex_config) do
      {:ok, _} ->
        :ok

      # Already exists or no PutBucket permission (externally provisioned)
      {:error, {:http_error, status, _}} when status in [403, 409] ->
        :ok

      {:error, reason} ->
        {:error, {:bucket_creation_failed, reason}}
    end
  end

  def ensure_bucket(_), do: {:error, :s3_config_incomplete}

  @doc false
  def parse_database_url(url) when is_binary(url) do
    uri = URI.parse(url)

    with true <- not is_nil(uri.host),
         true <- not is_nil(uri.path) and uri.path != "" do
      database = String.trim_leading(uri.path, "/")

      {username, password} =
        case uri.userinfo do
          nil ->
            {nil, nil}

          info ->
            case String.split(info, ":", parts: 2) do
              [u, p] -> {u, p}
              [u] -> {u, nil}
            end
        end

      opts = [hostname: uri.host, database: database, username: username, password: password]
      opts = if uri.port, do: Keyword.put(opts, :port, uri.port), else: opts
      {:ok, opts}
    else
      _ -> {:error, "URL must have a host and database path (got: #{inspect(url)})"}
    end
  end

  def parse_database_url(url), do: {:error, "expected a string, got: #{inspect(url)}"}

  defp build_ex_aws_config(%{
         artifacts_endpoint: endpoint,
         artifacts_access_key_id: key_id,
         artifacts_secret_access_key: secret,
         artifacts_region: region
       }) do
    uri = URI.parse(endpoint || "")

    [
      access_key_id: key_id,
      secret_access_key: secret,
      region: region || "us-east-1",
      scheme: (uri.scheme || "https") <> "://",
      host: uri.host || endpoint,
      port: uri.port,
      path_style: true,
      http_client: ExAws.Request.Hackney
    ]
  end
end

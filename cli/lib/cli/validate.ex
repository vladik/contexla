defmodule Contexla.Cli.Validate do
  @moduledoc "Infrastructure connectivity checks used by the CLI."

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

      {:error, {:http_error, status, _}} when status in [403, 409] ->
        :ok

      {:error, reason} ->
        {:error, {:bucket_creation_failed, reason}}
    end
  end

  def ensure_bucket(_), do: {:error, :s3_config_incomplete}

  @doc """
  Check if the database already contains Contexla schema objects and whether it
  carries a known installation identity marker.

  Returns:
    - `:fresh` — no user tables in the database
    - `{:owned_contexla, id}` — Contexla tables present AND `platform_settings` has an
      `installation.id` key; `id` is the stored installation identifier
    - `:unowned_contexla` — Contexla tables present but no `installation.id` marker
      (migration ran, first-time install was never completed)
    - `:existing_other` — non-Contexla tables exist in the database
    - `{:error, reason}` — connection or query failure
  """
  def check_database_state(%{database_url: url}) do
    case parse_database_url(url) do
      {:error, reason} ->
        {:error, {:invalid_database_url, reason}}

      {:ok, opts} ->
        case Postgrex.start_link(opts ++ [timeout: 5_000]) do
          {:ok, pid} ->
            result = do_check_database_state(pid)
            GenServer.stop(pid, :normal)
            result

          {:error, reason} ->
            {:error, {:connection_failed, inspect(reason)}}
        end
    end
  end

  def check_database_state(_), do: {:error, :database_url_not_set}

  @doc """
  Check if the S3 bucket is fresh (empty, no ownership marker) or already claimed.

  Returns:
    - `:fresh` — bucket is empty and has no ownership marker
    - `:claimed` — the canonical ownership marker object is present
    - `:nonempty` — bucket has objects but no ownership marker
    - `{:error, :unexpected_response}` — S3 list succeeded but response body was not
      the expected shape (fail closed)
    - `{:error, reason}` — S3 error
  """
  def check_bucket_state(%{artifacts_endpoint: endpoint, artifacts_bucket: bucket} = config)
      when is_binary(endpoint) and is_binary(bucket) do
    ex_config = build_ex_aws_config(config)
    marker_key = Contexla.Cli.Installation.marker_key()

    case ExAws.S3.get_object(bucket, marker_key) |> ExAws.request(ex_config) do
      {:ok, _} ->
        :claimed

      {:error, {:http_error, 404, _}} ->
        case ExAws.S3.list_objects(bucket, max_keys: 1) |> ExAws.request(ex_config) do
          {:ok, %{body: %{contents: []}}} -> :fresh
          {:ok, %{body: %{contents: [_ | _]}}} -> :nonempty
          {:ok, _} -> {:error, :unexpected_response}
          {:error, reason} -> {:error, {:s3_list_failed, reason}}
        end

      {:error, reason} ->
        {:error, {:s3_check_failed, reason}}
    end
  end

  def check_bucket_state(_), do: {:error, :s3_config_incomplete}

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

  @doc false
  def build_ex_aws_config(%{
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

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp do_check_database_state(pid) do
    q = """
    SELECT COUNT(*) FROM information_schema.tables
    WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
    AND table_name IN ('platform_settings', 'users', 'oban_jobs')
    """

    case Postgrex.query(pid, q, [], timeout: 5_000) do
      {:ok, %{rows: [[0]]}} ->
        q2 = """
        SELECT COUNT(*) FROM information_schema.tables
        WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
        AND table_type = 'BASE TABLE'
        """

        case Postgrex.query(pid, q2, [], timeout: 5_000) do
          {:ok, %{rows: [[0]]}} -> :fresh
          {:ok, _} -> :existing_other
          {:error, r} -> {:error, {:query_failed, inspect(r)}}
        end

      {:ok, _} ->
        q3 = "SELECT value FROM platform_settings WHERE key = 'installation.id' LIMIT 1"

        case Postgrex.query(pid, q3, [], timeout: 5_000) do
          {:ok, %{rows: [[id]]}} -> {:owned_contexla, id}
          {:ok, %{rows: []}} -> :unowned_contexla
          {:error, _} -> :unowned_contexla
        end

      {:error, r} ->
        {:error, {:query_failed, inspect(r)}}
    end
  end
end

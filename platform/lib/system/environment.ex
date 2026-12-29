defmodule Contexla.Platform.System.Environment do
  @moduledoc "Environment identity, ownership markers, pair verification, and migration locking."

  @marker_key "_contexla/environment"
  @settings_key "environment.id"
  @complete_key "environment.complete"
  @migration_lock_key 7_348_291_204

  def marker_key, do: @marker_key

  def generate_id do
    :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
  end

  def read_db_id(%{database_url: _} = config) do
    case open_pg(config) do
      {:ok, pid} ->
        result = pg_read_id(pid)
        GenServer.stop(pid, :normal)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end

  def write_db_id(%{database_url: _} = config, id) when is_binary(id) do
    case open_pg(config) do
      {:ok, pid} ->
        result = pg_write_id(pid, id)
        GenServer.stop(pid, :normal)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end

  def read_s3_id(config) do
    ex_config = build_ex_aws_config(config)
    bucket = config.artifacts_bucket

    case ExAws.S3.get_object(bucket, @marker_key) |> ExAws.request(ex_config) do
      {:ok, %{body: body}} ->
        case Jason.decode(body) do
          {:ok, %{"environment_id" => id}} -> {:ok, id}
          _ -> {:error, :invalid_marker}
        end

      {:error, {:http_error, 404, _}} ->
        {:error, :not_found}

      {:error, reason} ->
        {:error, {:s3_error, reason}}
    end
  end

  def write_s3_marker(config, id) when is_binary(id) do
    ex_config = build_ex_aws_config(config)
    bucket = config.artifacts_bucket
    body = Jason.encode!(%{"environment_id" => id})

    op = ExAws.S3.put_object(bucket, @marker_key, body, content_type: "application/json")
    conditional_op = %{op | headers: Map.put(op.headers, "If-None-Match", "*")}

    case ExAws.request(conditional_op, ex_config) do
      {:ok, _} ->
        :ok

      {:error, {:http_error, 412, _}} ->
        {:error, :already_claimed}

      {:error, {:http_error, 409, _}} ->
        {:error, :already_claimed}

      {:error, reason} ->
        {:error, {:s3_write_failed, reason}}
    end
  end

  def verify_pair(config) do
    with {:ok, db_id} <- read_db_id(config),
         {:ok, s3_id} <- read_s3_id(config) do
      if db_id == s3_id, do: :ok, else: {:error, :mismatch}
    end
  end

  def with_migration_lock(%{database_url: _} = config, fun) when is_function(fun, 0) do
    case open_pg(config) do
      {:error, reason} ->
        {:error, reason}

      {:ok, pid} ->
        result =
          try do
            do_with_lock(pid, fun)
          after
            GenServer.stop(pid, :normal, 10_000)
          end

        result
    end
  end

  def verify_schema(%{database_url: _} = config) do
    case open_pg(config) do
      {:ok, pid} ->
        result = pg_verify_schema(pid)
        GenServer.stop(pid, :normal)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end

  def mark_complete(%{database_url: _} = config) do
    case open_pg(config) do
      {:ok, pid} ->
        result = pg_set_complete(pid)
        GenServer.stop(pid, :normal)
        result

      {:error, reason} ->
        {:error, reason}
    end
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp open_pg(%{database_url: url}) do
    case parse_database_url(url) do
      {:ok, opts} -> Postgrex.start_link(opts ++ [timeout: 5_000])
      {:error, reason} -> {:error, {:invalid_database_url, reason}}
    end
  end

  defp pg_read_id(pid) do
    case Postgrex.query(
           pid,
           "SELECT value FROM platform_settings WHERE key = $1",
           [@settings_key],
           timeout: 5_000
         ) do
      {:ok, %{rows: [[value]]}} -> {:ok, value}
      {:ok, %{rows: []}} -> {:error, :not_found}
      {:error, r} -> {:error, {:query_failed, inspect(r)}}
    end
  end

  defp pg_write_id(pid, id) do
    now = DateTime.utc_now(:second)

    case Postgrex.query(
           pid,
           "INSERT INTO platform_settings (key, value, updated_at) " <>
             "VALUES ($1, $2, $3) ON CONFLICT (key) DO NOTHING",
           [@settings_key, id, now],
           timeout: 5_000
         ) do
      {:ok, %{num_rows: 1}} -> :ok
      {:ok, %{num_rows: 0}} -> {:error, :already_set}
      {:error, r} -> {:error, {:query_failed, inspect(r)}}
    end
  end

  defp pg_set_complete(pid) do
    now = DateTime.utc_now(:second)

    case Postgrex.query(
           pid,
           "INSERT INTO platform_settings (key, value, updated_at) " <>
             "VALUES ($1, $2, $3) ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at",
           [@complete_key, "true", now],
           timeout: 5_000
         ) do
      {:ok, _} -> :ok
      {:error, r} -> {:error, {:query_failed, inspect(r)}}
    end
  end

  defp do_with_lock(pid, fun) do
    case Postgrex.query(
           pid,
           "SELECT pg_try_advisory_lock($1)",
           [@migration_lock_key],
           timeout: 5_000
         ) do
      {:ok, %{rows: [[true]]}} ->
        fun.()

      {:ok, %{rows: [[false]]}} ->
        {:error, :migration_lock_held}

      {:error, r} ->
        {:error, {:query_failed, inspect(r)}}
    end
  end

  defp pg_verify_schema(pid) do
    case Postgrex.query(
           pid,
           "SELECT version FROM schema_migrations ORDER BY version",
           [],
           timeout: 5_000
         ) do
      {:ok, %{rows: []}} ->
        {:error, :schema_empty}

      {:ok, %{rows: rows}} ->
        applied = Enum.map(rows, fn [v] -> to_string(v) end)
        required = list_required_migrations()

        case required -- applied do
          [] -> :ok
          missing -> {:error, {:missing_migrations, missing}}
        end

      {:error, %{postgres: %{code: :undefined_table}}} ->
        {:error, :schema_migrations_missing}

      {:error, r} ->
        {:error, {:query_failed, inspect(r)}}
    end
  end

  defp list_required_migrations do
    priv_dir = Application.app_dir(:contexla, "priv/repo/migrations")

    case File.ls(priv_dir) do
      {:ok, files} ->
        files
        |> Enum.filter(&String.match?(&1, ~r/^\d+_.*\.exs$/))
        |> Enum.map(fn f -> f |> String.split("_") |> List.first() end)
        |> Enum.sort()

      {:error, _} ->
        []
    end
  end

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
end

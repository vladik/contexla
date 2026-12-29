defmodule Contexla.Cli.Installation do
  @moduledoc "Installation identity, ownership marker, and pair verification."

  alias Contexla.Cli.Validate

  @marker_key "_contexla/installation"
  @settings_key "installation.id"

  @doc "S3 key used for the canonical ownership marker object."
  def marker_key, do: @marker_key

  @doc "Generate a new random installation ID (non-secret, URL-safe base64)."
  def generate_id do
    :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)
  end

  @doc """
  Read the installation ID from the platform_settings table.
  Returns `{:ok, id} | {:error, :not_found} | {:error, reason}`
  """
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

  @doc """
  Write the installation ID to platform_settings (INSERT ... ON CONFLICT DO NOTHING).
  Returns `:ok | {:error, :already_set} | {:error, reason}`
  """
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

  @doc "Read the installation ID from the S3 ownership marker object."
  def read_s3_id(config) do
    ex_config = Validate.build_ex_aws_config(config)
    bucket = config.artifacts_bucket

    case ExAws.S3.get_object(bucket, @marker_key) |> ExAws.request(ex_config) do
      {:ok, %{body: body}} ->
        case Jason.decode(body) do
          {:ok, %{"installation_id" => id}} -> {:ok, id}
          _ -> {:error, :invalid_marker}
        end

      {:error, {:http_error, 404, _}} ->
        {:error, :not_found}

      {:error, reason} ->
        {:error, {:s3_error, reason}}
    end
  end

  @doc """
  Write the S3 ownership marker using a conditional PUT (If-None-Match: *).

  The `If-None-Match: *` header instructs the S3 server to perform the write only
  if the key does not already exist. The server returns 412 Precondition Failed (or
  409 Conflict for some S3-compatible stores) when another installation has already
  claimed the bucket. This is atomic at the server level — no GET/PUT race.

  Returns `:ok | {:error, :already_claimed} | {:error, reason}`
  """
  def write_s3_marker(config, id) when is_binary(id) do
    ex_config = Validate.build_ex_aws_config(config)
    bucket = config.artifacts_bucket
    body = Jason.encode!(%{"installation_id" => id})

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

  @doc """
  Verify that both DB and S3 carry the same installation ID.
  Returns `:ok | {:error, :mismatch} | {:error, reason}`
  """
  def verify_pair(config) do
    with {:ok, db_id} <- read_db_id(config),
         {:ok, s3_id} <- read_s3_id(config) do
      if db_id == s3_id, do: :ok, else: {:error, :mismatch}
    end
  end

  @migration_lock_key 7_348_291_204

  @doc """
  Execute `fun/0` while holding a PostgreSQL advisory lock.

  Prevents concurrent migrations from running against the same database.
  Returns `{:error, :migration_lock_held}` if another process holds the lock.
  The lock is released when the internal connection closes after `fun` returns.
  """
  def with_migration_lock(%{database_url: _} = config, fun) when is_function(fun, 0) do
    case open_pg(config) do
      {:error, reason} ->
        {:error, reason}

      {:ok, pid} ->
        result = do_with_lock(pid, fun)
        GenServer.stop(pid, :normal)
        result
    end
  end

  @doc """
  Verify that schema_migrations exists and contains at least one entry.
  Returns `:ok | {:error, reason}`
  """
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

  @complete_key "installation.complete"

  @doc """
  Write the installation.complete flag to platform_settings.
  Called at the end of a successful installation to signal that initialization
  is fully complete. The InstallationGuard checks this flag at startup.
  Returns `:ok | {:error, reason}`
  """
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
    case Validate.parse_database_url(url) do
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
    case Postgrex.query(pid, "SELECT COUNT(*) FROM schema_migrations", [], timeout: 5_000) do
      {:ok, %{rows: [[count]]}} when count > 0 ->
        :ok

      {:ok, %{rows: [[0]]}} ->
        {:error, :schema_empty}

      {:error, %{postgres: %{code: :undefined_table}}} ->
        {:error, :schema_migrations_missing}

      {:error, r} ->
        {:error, {:query_failed, inspect(r)}}
    end
  end
end

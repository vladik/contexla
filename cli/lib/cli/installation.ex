defmodule Contexla.Cli.Installation do
  @moduledoc "Installation identity, ownership marker, and pair verification."

  alias Contexla.Cli.Validate

  @marker_key "_contexla/installation"
  @provisional_prefix "_contexla/installation.claim."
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
  Write the S3 ownership marker using a provisional key to reduce concurrent-write races.

  Protocol:
  1. Write a provisional claim key unique to this installation ID.
  2. Sleep 300 ms to let concurrent writers materialise their own claim keys.
  3. Check whether the canonical marker already exists.
     - Present → another installation won; clean up and return `{:error, :already_claimed}`.
     - Absent (404) → promote the provisional key's body to the canonical key, return `:ok`.
     - Other S3 error → clean up and propagate the error.
  4. Always delete the provisional key (best-effort cleanup).

  Returns `:ok | {:error, :already_claimed} | {:error, reason}`
  """
  def write_s3_marker(config, id) when is_binary(id) do
    ex_config = Validate.build_ex_aws_config(config)
    bucket = config.artifacts_bucket
    body = Jason.encode!(%{"installation_id" => id})
    provisional = @provisional_prefix <> id

    with {:ok, _} <-
           ExAws.S3.put_object(bucket, provisional, body, content_type: "application/json")
           |> ExAws.request(ex_config) do
      Process.sleep(300)
      result = check_and_promote(ex_config, bucket, body)
      ExAws.S3.delete_object(bucket, provisional) |> ExAws.request(ex_config)
      result
    else
      {:error, reason} -> {:error, {:s3_write_failed, reason}}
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

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp check_and_promote(ex_config, bucket, body) do
    case ExAws.S3.get_object(bucket, @marker_key) |> ExAws.request(ex_config) do
      {:ok, _} ->
        {:error, :already_claimed}

      {:error, {:http_error, 404, _}} ->
        case ExAws.S3.put_object(bucket, @marker_key, body, content_type: "application/json")
             |> ExAws.request(ex_config) do
          {:ok, _} -> :ok
          {:error, reason} -> {:error, {:s3_write_failed, reason}}
        end

      {:error, reason} ->
        {:error, {:s3_error, reason}}
    end
  end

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
end

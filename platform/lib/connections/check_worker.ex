defmodule Contexla.Platform.Connections.CheckWorker do
  @moduledoc """
  Oban worker that pings every connection with a configured health_check_url.

  Runs on cron every 5 minutes. Records a `health_check` connection event for
  each connection so the connection detail page can show uptime history.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents

  @timeout_ms 10_000

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Connections.list_connections()
    |> Enum.each(&maybe_check/1)

    :ok
  end

  defp maybe_check(connection) do
    url = connection.settings["health_check_url"]
    if is_binary(url) and url != "", do: ping(connection, url)
  end

  defp ping(connection, url) do
    t0 = System.monotonic_time(:millisecond)

    result =
      Finch.build(:get, url)
      |> Finch.request(Contexla.Platform.Finch, receive_timeout: @timeout_ms)

    duration_ms = System.monotonic_time(:millisecond) - t0

    {outcome, error_code} =
      case result do
        {:ok, %Finch.Response{status: status}} when status < 400 -> {"ok", nil}
        {:ok, %Finch.Response{status: status}} -> {"error", "http_#{status}"}
        {:error, %{reason: reason}} -> {"error", to_string(reason)}
        {:error, reason} -> {"error", inspect(reason)}
      end

    ConnectionEvents.record(%{
      connection_id: connection.id,
      connector_key: connection.connector_key,
      event_type: "health_check",
      outcome: outcome,
      error_code: error_code,
      duration_ms: duration_ms,
      metadata: %{"url" => url}
    })
  end
end

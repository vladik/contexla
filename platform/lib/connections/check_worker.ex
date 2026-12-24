defmodule Contexla.Platform.Connections.CheckWorker do
  @moduledoc """
  Runs test_connection/1 for every connection on a cron schedule.

  Records a `health_check` event per connection so the detail page can show
  uptime history. Uses the connector's own test_connection/1 so the check
  exercises real credentials and transport rather than a raw HTTP ping.
  """

  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 1

  alias Contexla.Platform.Connections.{Connection, Gateway}
  alias Contexla.Platform.Connections.Events, as: ConnectionEvents
  alias Contexla.Platform.Repo

  @impl true
  def perform(%Job{}) do
    Repo.transaction(fn ->
      Connection
      |> Repo.stream()
      |> Enum.each(&check/1)
    end)

    :ok
  end

  defp check(connection) do
    t0 = System.monotonic_time(:millisecond)
    result = Gateway.test_connection(connection)
    duration_ms = System.monotonic_time(:millisecond) - t0

    {outcome, error_code} =
      case result do
        :ok -> {"ok", nil}
        {:error, reason} when is_atom(reason) -> {"error", Atom.to_string(reason)}
        {:error, {reason, _}} when is_atom(reason) -> {"error", Atom.to_string(reason)}
        {:error, _} -> {"error", "error"}
      end

    ConnectionEvents.record(%{
      connection_id: connection.id,
      connector_key: connection.connector_key,
      event_type: "health_check",
      outcome: outcome,
      error_code: error_code,
      duration_ms: duration_ms,
      metadata: %{}
    })
  end
end

defmodule Contexla.Platform.Connections.Events.EventHandler do
  @moduledoc """
  Persists Guard circuit-breaker and rate-limit events to connection_events.

  Attached to the four events emitted by Guard:
    [:contexla, :connection, :circuit_open]
    [:contexla, :connection, :circuit_close]
    [:contexla, :connection, :rate_limited]
    [:contexla, :connection, :at_capacity]
  """

  require Logger

  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Events

  @handler_id "contexla-connection-guard-events"

  @events [
    [:contexla, :connection, :circuit_open],
    [:contexla, :connection, :circuit_close],
    [:contexla, :connection, :rate_limited],
    [:contexla, :connection, :at_capacity]
  ]

  def attach do
    :telemetry.attach_many(@handler_id, @events, &__MODULE__.handle_event/4, nil)
  end

  def handle_event(
        [:contexla, :connection, :circuit_open],
        _measurements,
        %{connection_id: id},
        _config
      ) do
    record(id, "circuit_open", nil)
  end

  def handle_event(
        [:contexla, :connection, :circuit_close],
        _measurements,
        %{connection_id: id},
        _config
      ) do
    record(id, "circuit_close", nil)
  end

  def handle_event(
        [:contexla, :connection, :rate_limited],
        _measurements,
        %{connection_id: id},
        _config
      ) do
    record(id, "rate_limited", "error")
  end

  def handle_event(
        [:contexla, :connection, :at_capacity],
        _measurements,
        %{connection_id: id},
        _config
      ) do
    record(id, "at_capacity", "error")
  end

  defp record(connection_id, event_type, outcome) do
    case Connections.fetch_connection(connection_id) do
      {:ok, connection} ->
        _ =
          Events.record(%{
            connection_id: connection_id,
            connector_key: connection.connector_key,
            event_type: event_type,
            outcome: outcome,
            metadata: %{}
          })

      {:error, _} ->
        Logger.debug("EventHandler: connection #{connection_id} not found, skipping event")
    end
  end
end

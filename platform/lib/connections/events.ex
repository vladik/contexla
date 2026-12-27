defmodule Contexla.Platform.Connections.Events do
  @moduledoc "Records and queries per-connection event history."

  import Ecto.Query, warn: false

  alias Contexla.Platform.Connections.Event
  alias Contexla.Platform.Repo

  @spec record(map()) :: {:ok, Event.t()} | {:error, Ecto.Changeset.t()}
  def record(attrs) when is_map(attrs) do
    attrs = Map.put_new(attrs, :inserted_at, DateTime.utc_now(:second))

    %Event{}
    |> Event.create_changeset(attrs)
    |> Repo.insert()
  end

  @spec list_recent(pos_integer()) :: [Event.t()]
  def list_recent(limit) when is_integer(limit) and limit > 0 do
    Event
    |> order_by([e], desc: e.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec list_for_connection(Ecto.UUID.t(), keyword()) :: [Event.t()]
  def list_for_connection(connection_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 20)

    Event
    |> where([e], e.connection_id == ^connection_id)
    |> order_by([e], desc: e.inserted_at)
    |> limit(^limit)
    |> Repo.all()
  end

  @spec connection_summary(Ecto.UUID.t()) :: %{
          total: non_neg_integer(),
          error_rate: float(),
          avg_duration_ms: float() | nil
        }
  def connection_summary(connection_id) do
    rows =
      Event
      |> where(
        [e],
        e.connection_id == ^connection_id and
          e.event_type in ["read", "write", "webhook_received"]
      )
      |> select([e], %{outcome: e.outcome, duration_ms: e.duration_ms})
      |> Repo.all()

    total = length(rows)
    errors = Enum.count(rows, &(&1.outcome == "error"))
    durations = rows |> Enum.map(& &1.duration_ms) |> Enum.reject(&is_nil/1)

    %{
      total: total,
      error_rate: if(total > 0, do: errors / total, else: 0.0),
      avg_duration_ms: if(durations != [], do: Enum.sum(durations) / length(durations), else: nil)
    }
  end
end

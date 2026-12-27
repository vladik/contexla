defmodule Contexla.Platform.Connections.OAuth.StateStore do
  @moduledoc """
  Short-lived ETS store for OAuth2 authorization state parameters.

  Each entry maps a random state param (CSRF token) to the connection_id,
  connector_key, and user_id that initiated the flow. Entries expire after
  10 minutes and are pruned every 60 seconds.
  """

  use GenServer

  @table :oauth_states
  @ttl_s 600
  @prune_interval_ms 60_000

  # ── API ────────────────────────────────────────────────────────────────────

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Stores a state entry. `state_param` must be a unique random string."
  @spec put(String.t(), String.t(), String.t(), String.t()) :: :ok
  def put(state_param, connection_id, connector_key, user_id) do
    :ets.insert(
      @table,
      {state_param, connection_id, connector_key, user_id, System.os_time(:second)}
    )

    :ok
  end

  @doc """
  Pops and returns the data for `state_param`. Returns `{:error, :not_found}`
  if the entry does not exist or has expired.
  """
  @spec pop(String.t()) ::
          {:ok, %{connection_id: String.t(), connector_key: String.t(), user_id: String.t()}}
          | {:error, :not_found}
  def pop(state_param) do
    now = System.os_time(:second)

    case :ets.lookup(@table, state_param) do
      [{^state_param, connection_id, connector_key, user_id, inserted_at}]
      when now - inserted_at <= @ttl_s ->
        :ets.delete(@table, state_param)
        {:ok, %{connection_id: connection_id, connector_key: connector_key, user_id: user_id}}

      _ ->
        :ets.delete(@table, state_param)
        {:error, :not_found}
    end
  end

  # ── GenServer ──────────────────────────────────────────────────────────────

  @impl true
  def init(_opts) do
    :ets.new(@table, [:named_table, :set, :public])
    schedule_prune()
    {:ok, %{}}
  end

  @impl true
  def handle_info(:prune, state) do
    cutoff = System.os_time(:second) - @ttl_s
    :ets.select_delete(@table, [{{:_, :_, :_, :_, :"$1"}, [{:<, :"$1", cutoff}], [true]}])
    schedule_prune()
    {:noreply, state}
  end

  defp schedule_prune do
    Process.send_after(self(), :prune, @prune_interval_ms)
  end
end

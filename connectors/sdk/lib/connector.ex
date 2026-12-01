defmodule Contexla.Connectors.Sdk.Connector do
  @moduledoc "Behaviour every connector must implement."

  @type capability :: :read | :write

  @type field_spec :: %{
          key: atom(),
          label: String.t(),
          type: :text | :password | :url | :textarea | :select | :number,
          secret: boolean(),
          options: list() | nil,
          show_when: {atom(), String.t()} | nil
        }

  @type read_params :: %{
          endpoint: String.t(),
          ref: String.t() | nil,
          options: map()
        }

  @type read_result ::
          {:ok,
           %{
             data: map() | list() | binary(),
             raw: binary() | nil,
             checksum: String.t() | nil,
             excerpt: String.t() | nil,
             media_type: String.t() | nil,
             fetched_at: DateTime.t()
           }}
          | {:error, term()}

  @type write_params :: %{
          endpoint: String.t(),
          ref: String.t() | nil,
          payload: map() | binary(),
          options: map()
        }

  @type write_result ::
          {:ok, %{ref: String.t() | nil, fetched_at: DateTime.t()}}
          | {:error, term()}

  # ── Required callbacks ──────────────────────────────────────────────────────

  @doc "Runtime key stored on connections, e.g. \"generic_http_json\"."
  @callback connector_key() :: String.t()

  @doc "Connector version string from the manifest."
  @callback connector_version() :: String.t()

  @doc "Human-readable label shown in the connection selector."
  @callback label() :: String.t()

  @doc "Capabilities this connector supports."
  @callback capabilities() :: [capability()]

  @doc "Field specifications for the connection form."
  @callback connection_fields() :: [field_spec()]

  @doc "Read data using this connector. `state` is nil for stateless connectors."
  @callback read(params :: read_params(), state :: term() | nil) :: read_result()

  # ── Optional lifecycle callbacks (stateful connectors only) ─────────────────
  #
  # The platform manages a supervised session per active Connection, calling these
  # callbacks at the right times. `state` is an opaque term the connector returns
  # from open_connection/1 — the platform stores it and passes it back unchanged.
  # The connector may call it a "client", "pool", or "token" internally; the SDK
  # and platform have no opinion on that term.

  @optional_callbacks [
    open_connection: 1,
    close_connection: 1,
    check_connection: 1,
    test_connection: 1,
    write: 2
  ]

  @doc "Open a persistent connection. Returns opaque state passed to read/write."
  @callback open_connection(connection :: map()) :: {:ok, state :: term()} | {:error, term()}

  @doc "Close a previously opened connection."
  @callback close_connection(state :: term()) :: :ok

  @doc "Health-check a live connection. Called periodically by the platform."
  @callback check_connection(state :: term()) :: :ok | {:error, term()}

  @doc """
  Validate credentials from the UI without opening a persistent session.
  For stateless connectors: a lightweight probe (e.g. HEAD to endpoint).
  For stateful connectors: open + close round-trip or a dedicated check.
  Falls back to open_connection/1 + close_connection/1 if not implemented.
  """
  @callback test_connection(connection :: map()) :: :ok | {:error, reason :: term()}

  @doc "Write data using this connector. `state` is nil for stateless connectors."
  @callback write(params :: write_params(), state :: term() | nil) :: write_result()
end

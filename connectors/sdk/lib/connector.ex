defmodule Contexla.Connectors.Sdk.Connector do
  @moduledoc """
  Behaviour every connector must implement.

  Connectors are protocol-agnostic: the same lifecycle (open, read, write, close)
  applies whether the underlying transport is HTTP, a database driver, an MQTT
  broker, OPC-UA, or any other protocol. Protocol-specific helpers live in
  their own namespace — for example `Contexla.Connectors.Sdk.Http` for shared
  HTTP utilities and `Contexla.Connectors.Sdk.Http.Fields` for HTTP form helpers.

  ## Extension behaviours

  Some capabilities require implementing an additional behaviour from a protocol SDK:

  - `Contexla.Connectors.Sdk.Http.Webhook` — implement when capabilities includes `:receive` and the connector is HTTP-based
  - `Contexla.Connectors.Sdk.Http.OAuth2` — implement when the connector uses OAuth2 Authorization Code flow
  """

  @type capability :: :read | :write | :receive | :subscribe

  @type field_spec :: %{
          key: atom(),
          label: String.t(),
          type:
            :text
            | :password
            | :url
            | :textarea
            | :select
            | :number
            | :integer
            | :boolean
            | :certificate
            | :oauth2
            | :key_value_list
            | :multi_select
            | :ssh_key,
          secret: boolean(),
          store: :settings | :credentials,
          section: :connection | :authentication | nil,
          required: boolean(),
          hint: String.t() | nil,
          placeholder: String.t() | nil,
          options: list() | nil,
          show_when: {atom(), String.t()} | nil
        }

  @typedoc """
  Routing and display rules for `field_spec`.

  ## `section`

  Groups fields under a labelled divider in the connection form:
  - `:connection` — rendered under a "Connection" header (host, base URL, port)
  - `:authentication` — rendered under an "Authentication" header (auth type + credentials)
  - `nil` — no header; field appears inline without a section label

  Consecutive fields with the same section are grouped. Empty sections (all fields
  hidden by `show_when`) are suppressed so section headers never appear alone.

  ## `type`

  - `:text`, `:password`, `:url`, `:textarea` — standard text inputs
  - `:select` — dropdown; `options` must be `[{label, value}]`
  - `:number` — numeric text input (no constraints)
  - `:integer` — integer input with optional `min`/`max` in `options`
  - `:boolean` — checkbox toggle
  - `:certificate` — multi-line PEM certificate input; stored encrypted
  - `:oauth2` — renders as an "Authorize" button; handled by the platform
  - `:key_value_list` — dynamic list of name/value string pairs; stored as
    `[%{"key" => string, "value" => string}]`. Use for HTTP headers, JDBC
    properties, MQTT metadata, or any open-ended map the user builds at runtime.
  - `:multi_select` — zero or more values from a fixed option set; stored as
    `[string]`. Use for Kafka topics, SFTP directories, event type subscriptions,
    or any case where multiple known options can be active simultaneously.
    `options` must be `[{label, value}]` as with `:select`.
  - `:ssh_key` — multi-line private key in OpenSSH or PEM/PKCS8 format; stored
    encrypted. Distinct from `:certificate` (X.509) — use this for SFTP,
    Git-over-SSH, and similar key-auth protocols.

  ## `store`

  Routes the form value at save time and determines where it is resolved from at dispatch:
  - `:settings` — persisted in `connection.settings` (plain JSON map, non-sensitive)
  - `:credentials` — routed to the platform Secrets domain at save time; resolved back
    into the connection's transient credentials map at dispatch (never persisted in the
    connections table or returned from CRUD APIs). Form inputs with this store are
    write-only: inputs are blank on edit with "Leave blank to keep existing" placeholder.
    At the form layer, an existing named Secret can be assigned instead of providing
    values inline, by passing `credentials_secret_id` from the connection form.

  ## `show_when`

  `{dep_field_key, expected_value}` — the field is hidden unless the named field
  currently equals `expected_value`. Evaluated live so toggling a selector
  immediately reveals or hides dependent inputs.
  """
  @type field_section :: :connection | :authentication | nil

  @typedoc """
  Parameters passed to `read/2`.

  ## `resource`

  A string identifying the data to fetch. Each connector interprets this in its
  own terms:
  - HTTP connector: a URL path relative to the base endpoint, e.g. `"/users/42"`
  - File connector: a full URL
  - Database connector: a table name, SQL query, or collection name
  - OPC-UA connector: a NodeId string, e.g. `"ns=2;s=Temperature"`
  - S3 connector: an object key, e.g. `"uploads/images/logo.png"`

  ## Standard `options` keys

  The platform passes `options: %{}` by default. Connectors may read these keys:
  - `"timeout_ms"` — receive timeout in milliseconds (overrides connector default)
  - `"headers"` — additional request headers as `[{name, value}]` pairs (HTTP connectors)
  - `"params"` — additional query parameters (HTTP connectors)
  - `"follow_redirects"` — boolean, default `true` (HTTP connectors)
  """
  @type read_params :: %{
          resource: String.t(),
          ref: String.t() | nil,
          options: map()
        }

  @typedoc """
  Return value of `read/2`.

  ## `data` vs `raw`

  - `raw` — the original response bytes exactly as received. Always a binary.
  - `data` — a usable representation. For HTTP connectors this is the JSON-decoded
    value when the response is `application/json`, giving the caller a `map()` or
    `list()`. For other connectors `data` may be a struct, list, or binary as fits
    the protocol. Application code and tools should read `data`; storage or checksum
    code should use `raw`.

  ## Well-known error atoms

  The platform recognises these and may surface them to users:
  - `{:http_status, integer()}` — upstream returned a non-success HTTP status
  - `:connection_unavailable` — network-level or transport failure (timeout, DNS, TLS)
  - `:missing_resource` — no resource configured or resource not found
  - `:response_too_large` — response body exceeded the connector's size limit
  - `:authentication_failed` — credentials rejected by the upstream system
  - `:not_found` — the requested resource does not exist
  - `:permission_denied` — credentials valid but insufficient for the operation
  - `:query_error` — the query or request was malformed (database, etc.)

  Other errors are propagated as `{:error, term()}`.
  """
  @type read_result ::
          {:ok,
           %{
             data: map() | list() | binary(),
             raw: binary(),
             checksum: String.t() | nil,
             excerpt: String.t() | nil,
             media_type: String.t() | nil,
             fetched_at: DateTime.t()
           }}
          | {:error, term()}

  @typedoc """
  Parameters passed to `write/2`.

  ## `method`

  An atom indicating the write operation. Each connector interprets this in its
  own terms. Recommended convention for non-HTTP connectors:
  `:create | :update | :upsert | :replace | :delete`.

  HTTP connectors use standard HTTP verbs: `:post | :put | :patch | :delete`.
  """
  @type write_params :: %{
          resource: String.t(),
          ref: String.t() | nil,
          method: atom(),
          payload: map() | binary(),
          options: map()
        }

  @type write_result ::
          {:ok, %{ref: String.t() | nil, written_at: DateTime.t()}}
          | {:error, term()}

  # ── Required callbacks ──────────────────────────────────────────────────────

  @doc "Runtime key stored on connections, e.g. \"http\"."
  @callback connector_key() :: String.t()

  @doc "Connector version string from the manifest."
  @callback connector_version() :: String.t()

  @doc "Human-readable label shown in the connection selector."
  @callback label() :: String.t()

  @doc "Capabilities this connector supports."
  @callback capabilities() :: [capability()]

  @doc "Field specifications for the connection settings form."
  @callback settings_fields() :: [field_spec()]

  # ── Optional callbacks ──────────────────────────────────────────────────────

  @typedoc """
  Pagination cursor passed to `fetch_page/3`.

  - `:first` — initial fetch, no prior cursor
  - `{:cursor, term()}` — opaque cursor from the previous page (e.g. a next-page URL,
    a database keyset value, or a Kafka offset)
  - `{:offset, non_neg_integer()}` — numeric item offset for offset-based pagination
  - `{:page, pos_integer()}` — 1-based page number for page-based pagination
  """
  @type page_cursor ::
          :first
          | {:cursor, term()}
          | {:offset, non_neg_integer()}
          | {:page, pos_integer()}

  @typedoc "Return value of `fetch_page/3`."
  @type page_result :: %{
          items: list(),
          next_cursor: page_cursor() | :done,
          raw: binary(),
          fetched_at: DateTime.t()
        }

  @typedoc "Schema returned by `discover_schema/1`."
  @type schema_map :: %{
          fields: [%{name: String.t(), type: String.t(), path: String.t()}],
          resources: [%{name: String.t(), path: String.t()}]
        }

  @optional_callbacks [
    read: 2,
    write: 2,
    open_connection: 1,
    close_connection: 1,
    check_connection: 1,
    test_connection: 1,
    fetch_page: 3,
    discover_schema: 1,
    subscribe: 3
  ]

  @doc "Read data using this connector. `state` is nil for stateless connectors."
  @callback read(params :: read_params(), state :: term() | nil) :: read_result()

  @doc "Write data using this connector. `state` is nil for stateless connectors."
  @callback write(params :: write_params(), state :: term() | nil) :: write_result()

  @doc """
  Open a persistent connection. Returns opaque state passed to subsequent read/write calls.

  Implement when the connector needs a persistent resource: a TCP connection,
  a database pool, an authenticated session, an OPC-UA session, etc. Stateless
  connectors (HTTP, File) do not need this.
  """
  @callback open_connection(connection :: map()) :: {:ok, state :: term()} | {:error, term()}

  @doc "Close a previously opened connection and release its resources."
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

  @doc """
  Discover the schema exposed by this connector given its current settings.

  Return `{:ok, schema_map()}` with queryable fields and resources, or
  `:not_supported` when the connector does not expose a schema.

  Used by applications to build field-mapping UIs without hardcoding connector
  field names. Generic connectors (HTTP, File) return `:not_supported`.
  """
  @callback discover_schema(settings :: map()) :: {:ok, schema_map()} | :not_supported

  @doc """
  Fetch one page of results. Implement when the endpoint returns paginated lists.

  The platform calls `fetch_page/3` in a loop, advancing the cursor with each
  `next_cursor` until `:done` or `max_pages` is reached.
  """
  @callback fetch_page(params :: read_params(), cursor :: page_cursor(), state :: term() | nil) ::
              {:ok, page_result()} | {:error, term()}

  @doc """
  Subscribe to a continuous stream of events or data changes.

  Implement when capabilities includes `:subscribe`. The platform calls
  `subscribe/3` to register `receiver` as the destination for events. The
  connector should send `{:connector_event, ref, event}` messages to `receiver`
  as new data arrives, where `ref` is the reference returned from this callback
  and `event` is at minimum `%{data: term(), received_at: DateTime.t()}`.

  Returns `{:ok, ref}` where `ref` can be used to cancel the subscription, or
  `{:error, reason}` if the subscription could not be established.
  """
  @callback subscribe(params :: map(), receiver :: pid(), state :: term() | nil) ::
              {:ok, reference()} | {:error, term()}
end

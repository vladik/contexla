defmodule Contexla.Connectors.Sdk.Connector do
  @moduledoc "Behaviour every connector must implement."

  @type capability :: :read | :write | :receive

  @type field_spec :: %{
          key: atom(),
          label: String.t(),
          type: :text | :password | :url | :textarea | :select | :number | :oauth2,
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

  Groups fields under a labelled divider in the connection form, matching the
  convention used by n8n, Make, Airbyte, and Fivetran:
  - `:connection` — rendered under a "Connection" header (host, base URL, port)
  - `:authentication` — rendered under an "Authentication" header (auth type + credentials)
  - `nil` — no header; field appears inline without a section label

  Consecutive fields with the same section are grouped. Empty sections (all fields
  hidden by `show_when`) are suppressed so section headers never appear alone.

  ## `required`

  `true` marks the field as mandatory. The form renders a `*` indicator and the
  platform guards on save if the field is empty.

  ## `hint`

  Optional help text shown below the input. Use for format examples, security
  notes, or guidance on where to find the value. Keep it to one or two sentences.

  ## `placeholder`

  Optional placeholder shown inside the input when empty. Good for format examples
  such as `"https://api.example.com/v2"`. Distinct from `hint`, which always shows.

  ## `store`

  Controls which DB column receives the value:
  - `:settings` — written to `connection.settings` (plain JSON map)
  - `:credentials` — written to `connection.credentials` (EncryptedMap, never logged)

  Convention: `secret: true` implies `store: :credentials`. Non-secret fields
  that belong with credentials (e.g. `auth_type`) may set `store: :credentials`
  explicitly. When `store:` is omitted, the platform derives it from `secret:`.

  ## `show_when`

  `{dep_field_key, expected_value}` — the field is hidden unless the named field
  currently equals `expected_value`. Evaluated live so toggling a selector
  immediately reveals or hides dependent inputs.

  Use `Contexla.Connectors.Sdk.Settings.Fields` for pre-built reusable field groups
  with all keys already set correctly.
  """
  @type field_section :: :connection | :authentication | nil

  @typedoc """
  Parameters passed to `read/2`.

  ## Standard `options` keys

  The platform passes `options: %{}` by default. Connectors may read these keys:
  - `"timeout_ms"` — receive timeout in milliseconds (overrides connector default)
  - `"headers"` — additional request headers as `[{name, value}]` pairs
  - `"params"` — additional query parameters as `[{name, value}]` pairs
  - `"follow_redirects"` — boolean, default `true`
  """
  @type read_params :: %{
          endpoint: String.t(),
          ref: String.t() | nil,
          options: map()
        }

  @typedoc """
  Return value of `read/2`.

  ## `data` vs `raw`

  - `raw` — the original response bytes exactly as received. Always a binary.
  - `data` — a usable representation. For HTTP connectors, automatically decoded
    from JSON when the response `Content-Type` is `application/json`, giving the
    caller a `map()` or `list()`. For non-JSON responses `data == raw`. Application
    code and tools should read `data`; storage or checksum code should use `raw`.

  ## Well-known error atoms

  The platform recognises these and may surface them to users:
  - `{:http_status, integer()}` — upstream returned a non-success HTTP status
  - `:connection_unavailable` — network-level failure (timeout, DNS, TLS)
  - `:missing_endpoint` — no endpoint configured on the connection
  - `:response_too_large` — response body exceeded the connector's size limit
  - `:invalid_signature` — webhook HMAC verification failed
  - `:replay_attack_suspected` — webhook timestamp outside the allowed replay window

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

  `method` defaults to `:post` when not provided. Use `:put` for idempotent
  resource updates (file uploads, full replacements), `:patch` for partial updates,
  `:delete` for removal.
  """
  @type write_params :: %{
          endpoint: String.t(),
          ref: String.t() | nil,
          method: :post | :put | :patch | :delete,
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

  # ── Optional data callbacks ──────────────────────────────────────────────────
  #
  # Implement read/2 when capabilities includes :read.
  # Implement write/2 when capabilities includes :write.
  # Implement validate_webhook/2 when capabilities includes :receive.

  @typedoc """
  Pagination cursor passed to `fetch_page/3`.

  - `:first` — initial fetch, no prior cursor
  - `{:cursor, term()}` — opaque cursor from the previous page (e.g. GitHub `Link` next URL)
  - `{:offset, non_neg_integer()}` — numeric item offset for offset-based pagination
  - `{:page, pos_integer()}` — 1-based page number for page-based pagination
  """
  @type page_cursor :: :first | {:cursor, term()} | {:offset, non_neg_integer()} | {:page, pos_integer()}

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
    validate_webhook: 2,
    open_connection: 1,
    close_connection: 1,
    check_connection: 1,
    test_connection: 1,
    oauth2_config: 0,
    fetch_page: 3,
    discover_schema: 1
  ]

  @doc "Read data using this connector. `state` is nil for stateless connectors."
  @callback read(params :: read_params(), state :: term() | nil) :: read_result()

  @doc "Write data using this connector. `state` is nil for stateless connectors."
  @callback write(params :: write_params(), state :: term() | nil) :: write_result()

  @doc """
  Verify an inbound webhook request. Called by the platform before processing.

  `request` contains `:headers` (list of `{name, value}` tuples), `:body` (raw
  binary), `:params` (map). Returns `:ok` to accept or `{:error, reason}` to reject.
  """
  @callback validate_webhook(connection :: map(), request :: map()) ::
              :ok | {:error, term()}

  @doc """
  Open a persistent connection. Returns opaque state passed to subsequent read/write calls.

  State is stored by the platform's Session process and passed back on each call.
  Implement when the connector needs a persistent resource (TCP connection, auth
  token with TTL, etc.). Stateless connectors (HTTP, File) do not need this.
  """
  @callback open_connection(connection :: map()) :: {:ok, state :: term()} | {:error, term()}

  @doc "Close a previously opened connection and release its resources."
  @callback close_connection(state :: term()) :: :ok

  @doc "Health-check a live connection. Called periodically by the platform."
  @callback check_connection(state :: term()) :: :ok | {:error, term()}

  @doc """
  Returns the OAuth2 provider configuration for this connector.

  Implement when the connector authenticates via OAuth2 Authorization Code flow.
  The platform uses this to build the authorization URL and exchange tokens.
  Client ID and secret are user-supplied via `settings_fields/0` using
  `Contexla.Connectors.Sdk.Settings.Fields.oauth2_credentials/0`.

  `extra_params` is merged into the authorization URL query string; use it for
  provider-specific requirements such as `access_type: "offline"` (Google).
  """
  @callback oauth2_config() :: %{
              authorization_url: String.t(),
              token_url: String.t(),
              scope: String.t(),
              extra_params: map()
            }

  @doc """
  Validate credentials from the UI without opening a persistent session.
  For stateless connectors: a lightweight probe (e.g. HEAD to endpoint).
  For stateful connectors: open + close round-trip or a dedicated check.
  Falls back to open_connection/1 + close_connection/1 if not implemented.
  """
  @callback test_connection(connection :: map()) :: :ok | {:error, reason :: term()}

  @doc """
  Discover the schema exposed by this connector given its current settings.

  Return `{:ok, schema_map()}` with a list of queryable fields and resources,
  or `:not_supported` when the connector does not expose a schema.

  Used by applications to build field-mapping UIs without hardcoding connector
  field names. Connectors that expose a fixed schema (e.g. a typed CMS) should
  implement this. Generic connectors (HTTP, File) return `:not_supported`.
  """
  @callback discover_schema(settings :: map()) :: {:ok, schema_map()} | :not_supported

  @doc """
  Fetch one page of results. Implement when the endpoint returns paginated lists.

  The gateway calls `fetch_page/3` in a loop via `Gateway.read_all/3`, advancing
  the cursor with each `next_cursor` until `:done` or the `max_pages` safety cap
  is reached. `state` follows the same semantics as `read/2`: nil for stateless
  connectors, the connection record if no session is open, or the session state
  returned by `open_connection/1`.

  Connectors that return a single resource should implement `read/2` instead.
  """
  @callback fetch_page(params :: read_params(), cursor :: page_cursor(), state :: term() | nil) ::
              {:ok, page_result()} | {:error, term()}
end

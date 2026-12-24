defmodule Contexla.Connectors.Sdk.Http.Webhook do
  @moduledoc """
  Behaviour for connectors that receive inbound webhook requests.

  Implement alongside `Contexla.Connectors.Sdk.Connector` when the connector
  declares the `:receive` capability. The platform calls `validate_webhook/2`
  before processing each inbound request; returning `{:error, reason}` causes
  the platform to respond HTTP 401 and discard the request.

      defmodule MyConnector.Package do
        @behaviour Contexla.Connectors.Sdk.Connector
        @behaviour Contexla.Connectors.Sdk.Http.Webhook
        use Contexla.Connectors.Sdk.ConnectorManifest

        @impl true
        def capabilities, do: [:receive]

        @impl Contexla.Connectors.Sdk.Http.Webhook
        def validate_webhook(connection, request) do
          # verify HMAC or other signature; return :ok or {:error, reason}
        end
      end
  """

  @typedoc """
  Inbound webhook request map passed to `validate_webhook/2`.

  - `headers` — list of `{name, value}` tuples, all header names lowercased
  - `body` — raw request body bytes, before any parsing
  - `params` — URL query parameters as a string-keyed map
  """
  @type webhook_request :: %{
          headers: [{String.t(), String.t()}],
          body: binary(),
          params: map()
        }

  @doc """
  Verify an inbound webhook request before the platform processes it.

  Return `:ok` to accept the request, `{:error, reason}` to reject it.

  ## Well-known error atoms

  - `:invalid_signature` — HMAC or signature verification failed
  - `:missing_signature` — required signature header absent
  - `:replay_attack_suspected` — timestamp header outside the allowed replay window
  """
  @callback validate_webhook(connection :: map(), request :: webhook_request()) ::
              :ok | {:error, term()}
end

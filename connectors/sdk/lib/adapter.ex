defmodule Contexla.Connectors.Sdk.Adapter do
  @moduledoc "Behaviour every gateway adapter must implement."

  @type field_spec :: %{
          key: atom(),
          label: String.t(),
          type: :text | :password | :select,
          secret: boolean(),
          options: list() | nil,
          show_when: {atom(), String.t()} | nil
        }

  @type fetch_result ::
          {:ok,
           %{
             document: map() | binary() | list(),
             body: binary(),
             status: integer(),
             media_type: String.t(),
             sha256: String.t(),
             excerpt: String.t(),
             fetched_at: DateTime.t()
           }}
          | {:error, term()}

  @doc "Runtime key stored on connections, e.g. \"generic_http_json\"."
  @callback connector_key() :: String.t()

  @doc "Adapter version string from the manifest."
  @callback connector_version() :: String.t()

  @doc "Human-readable label shown in the connection adapter selector."
  @callback label() :: String.t()

  @doc "Field specifications for the connection form."
  @callback connection_fields() :: [field_spec()]

  @doc "Fetch a URL using this adapter, applying auth from the connection."
  @callback fetch(url :: String.t(), connection :: map()) :: fetch_result()
end

defmodule Contexla.Connectors.Sdk.Definition do
  @enforce_keys [:id, :connector_key, :version, :otp_application, :entry_module]
  defstruct [
    :id,
    :connector_key,
    :name,
    :version,
    :otp_application,
    :entry_module,
    # Optional capacity declarations from connector.json
    :max_concurrency,
    :rate_limit_per_minute,
    :failure_threshold,
    description: "",
    skills: "",
    capabilities: [],
    health_check_interval_ms: 60_000,
    topology: :any
  ]

  @type t :: %__MODULE__{
          id: String.t(),
          connector_key: String.t(),
          name: String.t() | nil,
          version: String.t(),
          otp_application: atom(),
          entry_module: module(),
          max_concurrency: pos_integer() | nil,
          rate_limit_per_minute: pos_integer() | nil,
          failure_threshold: pos_integer() | nil,
          description: String.t(),
          skills: String.t(),
          capabilities: [atom()],
          health_check_interval_ms: pos_integer(),
          topology: :any | :standalone | :distributed
        }
end

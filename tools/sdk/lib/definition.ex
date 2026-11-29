defmodule Contexla.Tools.Sdk.Definition do
  @enforce_keys [:id, :version, :otp_application, :entry_module, :queue_name, :queue_concurrency]
  defstruct [
    :id,
    :name,
    :version,
    :otp_application,
    :entry_module,
    :queue_name,
    :queue_concurrency,
    :max_attempts,
    :timeout_seconds,
    operations: [],
    system_requirements: []
  ]

  @type t :: %__MODULE__{
          id: String.t(),
          name: String.t() | nil,
          version: String.t(),
          otp_application: atom(),
          entry_module: module(),
          queue_name: atom(),
          queue_concurrency: pos_integer(),
          max_attempts: pos_integer() | nil,
          timeout_seconds: pos_integer() | nil,
          operations: [String.t()],
          system_requirements: [%{name: String.t(), check: String.t()}]
        }
end

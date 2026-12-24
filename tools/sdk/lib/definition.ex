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
    description: "",
    skills: "",
    operations: [],
    operation_schemas: %{},
    system_requirements: [],
    node_roles: [],
    topology: :any
  ]

  @type operation_schema :: %{
          description: String.t() | nil,
          input_schema: map(),
          output_schema: map()
        }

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
          description: String.t(),
          skills: String.t(),
          operations: [String.t()],
          operation_schemas: %{optional(String.t()) => operation_schema()},
          system_requirements: [%{name: String.t(), check: String.t()}],
          node_roles: [String.t()],
          topology: :any | :standalone | :distributed
        }
end

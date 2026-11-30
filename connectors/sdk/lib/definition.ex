defmodule Contexla.Connectors.Sdk.Definition do
  @enforce_keys [:id, :connector_key, :version, :otp_application, :entry_module]
  defstruct [:id, :connector_key, :name, :version, :otp_application, :entry_module]

  @type t :: %__MODULE__{
          id: String.t(),
          connector_key: String.t(),
          name: String.t() | nil,
          version: String.t(),
          otp_application: atom(),
          entry_module: module()
        }
end

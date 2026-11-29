defmodule Contexla.Adapters.Sdk.Definition do
  @enforce_keys [:id, :adapter_key, :version, :otp_application, :entry_module]
  defstruct [:id, :adapter_key, :name, :version, :otp_application, :entry_module]

  @type t :: %__MODULE__{
          id: String.t(),
          adapter_key: String.t(),
          name: String.t() | nil,
          version: String.t(),
          otp_application: atom(),
          entry_module: module()
        }
end

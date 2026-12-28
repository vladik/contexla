defmodule Contexla.Tools.Sdk.PlatformServices do
  @moduledoc """
  Tool-side platform service contract consumed by `Contexla.Tools.Sdk.Runtime`.

  A platform implementation is injected at runtime via the `:contexla_tool_sdk`
  application config. Tool OTP apps compile only against this contract.
  """

  @callback complete_tool_invocation(
              binary(),
              {:ok, map()} | {:ok, map(), [map()]} | {:error, term()}
            ) :: :ok | {:error, term()}
end

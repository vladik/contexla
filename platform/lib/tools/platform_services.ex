defmodule Contexla.Platform.Tools.PlatformServices do
  @moduledoc """
  Implements the tool SDK's PlatformServices contract.

  Used when tool packages deploy their own workers and report results
  back via `Contexla.Tools.Sdk.Runtime.complete_tool_invocation/2`.
  """

  @behaviour Contexla.Tools.Sdk.PlatformServices

  alias Contexla.Platform.Tools

  @impl true
  def complete_tool_invocation(invocation_id, result) do
    case Tools.complete(invocation_id, result) do
      {:ok, _} -> :ok
      error -> error
    end
  end
end

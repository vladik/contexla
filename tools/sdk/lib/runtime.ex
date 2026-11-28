defmodule Contexla.Tools.Sdk.Runtime do
  @moduledoc """
  Tool-side runtime access to the Contexla platform.

  Tool workers call this module to report invocation results back to the
  platform. The platform implementation is injected via the `:contexla_tool_sdk`
  application config — tool OTP apps never depend on the platform directly.
  """

  @otp_app :contexla_tool_sdk

  @doc """
  Reports the result of a tool invocation back to the platform.

  Call from within a `ToolWorker` after `execute/2` returns.
  The platform writes the result to the invocation record so the requesting
  application can poll for it via `Runtime.get_tool_invocation/3`.

  On the last failed attempt, call with `{:error, reason}` to mark the
  invocation as failed — otherwise the requesting app polls forever.
  """
  @spec complete_tool_invocation(binary(), {:ok, map()} | {:error, term()}) ::
          :ok | {:error, term()}
  def complete_tool_invocation(invocation_id, result),
    do: platform().complete_tool_invocation(invocation_id, result)

  defp platform, do: service!(:platform)

  defp service!(name) when is_atom(name) do
    @otp_app
    |> Application.fetch_env!(:services)
    |> Map.fetch!(name)
  end
end

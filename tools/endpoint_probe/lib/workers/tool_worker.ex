defmodule Contexla.Tools.EndpointProbe.Workers.ToolWorker do
  @moduledoc """
  Worker for Endpoint Probe tool invocations.

  Receives jobs inserted by the platform in response to `Runtime.request_tool/6`,
  calls `Package.execute/2`, and reports the result back via
  `Runtime.complete_tool_invocation/2`.

  On `{:error, reason}`, Oban retries up to `max_attempts` times with backoff.
  `Runtime.complete_tool_invocation/2` is called only on the final attempt so
  the requesting application continues polling normally during retries.
  """

  use Contexla.Tools.Sdk.Worker,
    queue: :endpoint_probe,
    max_attempts: 3

  alias Contexla.Tools.Sdk.Runtime
  alias Contexla.Tools.EndpointProbe.Package

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => invocation_id, "input" => input},
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    case Package.execute(input, []) do
      {:ok, output} = result ->
        Runtime.complete_tool_invocation(invocation_id, result)
        {:ok, output}

      {:error, _reason} = error ->
        if attempt >= max_attempts do
          Runtime.complete_tool_invocation(invocation_id, error)
        end

        error
    end
  rescue
    exception ->
      if attempt >= max_attempts do
        Runtime.complete_tool_invocation(invocation_id, {:error, :tool_exception})
      end

      reraise exception, __STACKTRACE__
  end
end

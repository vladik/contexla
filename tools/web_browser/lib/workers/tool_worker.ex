defmodule Contexla.Tools.WebBrowser.Workers.ToolWorker do
  @moduledoc """
  Worker for Web Browser tool invocations.

  Receives jobs inserted by the platform in response to `Runtime.request_tool/6`,
  calls `Package.execute/2`, and reports the result back via
  `Runtime.complete_tool_invocation/2`.

  ## Concurrency

  Queue concurrency in tool.json (and the platform Oban config) is the
  maximum number of parallel browser sessions on this node:

      queues: [web_browser: 2]

  Each job is an isolated BEAM process. A timeout or crash in one browser
  session does not affect others.

  ## Retries

  On `{:error, reason}`, Oban retries the job up to `max_attempts` times
  with backoff. The platform invocation is only marked `:failed` on the
  last attempt so the requesting app keeps polling normally during retries.
  """

  use Contexla.Tools.Sdk.Worker,
    queue: :web_browser,
    max_attempts: 2

  alias Contexla.Tools.Sdk.Runtime
  alias Contexla.Tools.WebBrowser.Package

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => invocation_id, "input" => input},
        attempt: attempt,
        max_attempts: max_attempts
      }) do
    case Package.execute(input, []) do
      {:ok, _output} = result ->
        case Runtime.complete_tool_invocation(invocation_id, result) do
          :ok -> :ok
          {:error, :not_running} -> :ok
          {:error, :not_found} -> {:discard, :invocation_not_found}
          {:error, _} = err -> err
        end

      {:ok, _output, _files} = result ->
        case Runtime.complete_tool_invocation(invocation_id, result) do
          :ok -> :ok
          {:error, :not_running} -> :ok
          {:error, :not_found} -> {:discard, :invocation_not_found}
          {:error, _} = err -> err
        end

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

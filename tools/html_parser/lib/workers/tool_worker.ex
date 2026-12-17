defmodule Contexla.Tools.HtmlParser.Workers.ToolWorker do
  @moduledoc """
  Oban worker for HTML parser tool invocations.

  Receives jobs inserted by the platform in response to `Runtime.request_tool/6`,
  calls `Package.execute/2`, and reports the result back via
  `Runtime.complete_tool_invocation/2`.

  ## Concurrency

  Queue concurrency in tool.json (and the platform Oban config) bounds
  the number of parallel parse jobs on this node:

      queues: [html_parser: 10]

  Each job is an isolated BEAM process. A parse error or timeout in one job
  does not affect others.

  ## Retries

  On `{:error, reason}`, Oban retries the job up to `max_attempts` times with
  backoff. The platform invocation is marked `:failed` only on the last attempt
  so the requesting app keeps polling normally during retries.
  """

  use Contexla.Tools.Sdk.Worker,
    queue: :html_parser,
    max_attempts: 3

  alias Contexla.Tools.Sdk.Runtime
  alias Contexla.Tools.HtmlParser.Package

  @impl Oban.Worker
  def perform(%Oban.Job{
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

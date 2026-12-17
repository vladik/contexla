defmodule Contexla.Tools.PdfText.Workers.ToolWorker do
  @moduledoc """
  Oban worker for PDF text extraction invocations.

  Receives jobs inserted by the platform in response to
  `Runtime.request_tool/6`, calls `Package.execute/2`, and reports
  the result back via `Runtime.complete_tool_invocation/2`.

  ## Concurrency

  Queue concurrency in tool.json (and the platform Oban config) is the
  maximum number of PDFs extracted in parallel on this node:

      queues: [pdf_text: 4]

  Each running job is an isolated BEAM process. A timeout or crash in one
  extraction does not affect others.

  ## Retries

  On `{:error, reason}`, Oban retries the job up to `max_attempts` times
  with backoff. The platform invocation is only marked `:failed` on the
  last attempt so the requesting app keeps polling normally during retries.
  """

  use Contexla.Tools.Sdk.Worker,
    queue: :pdf_text,
    max_attempts: 3

  alias Contexla.Tools.Sdk.Runtime
  alias Contexla.Tools.PdfText.Package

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

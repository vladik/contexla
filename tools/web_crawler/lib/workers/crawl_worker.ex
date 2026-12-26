defmodule Contexla.Tools.WebCrawler.Workers.CrawlWorker do
  @moduledoc """
  Executes Web Crawler tool invocations synchronously.

  Crawls may take up to several minutes depending on site size and
  concurrency settings. The tool worker timeout is set high accordingly.
  On final attempt failure the invocation is marked failed so the
  requesting application can surface the error.
  """

  use Contexla.Tools.Sdk.Worker,
    queue: :web_crawler,
    max_attempts: 2

  alias Contexla.Tools.Sdk.Runtime
  alias Contexla.Tools.WebCrawler.Package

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

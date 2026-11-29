defmodule Contexla.Tools.WebBrowser.Operations.NetworkRequests do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url}, _opts) do
    with {:ok, context} <- BrowserPool.new_context(),
         {:ok, page} <- Playwright.BrowserContext.new_page(context) do
      failures_ref = :ets.new(:network_failures, [:bag, :private])

      Playwright.Page.on(page, "requestfailed", fn request ->
        :ets.insert(failures_ref, {
          :failure,
          %{
            url: Playwright.Request.url(request),
            failure: Playwright.Request.failure(request)
          }
        })
      end)

      Playwright.Page.goto(page, url, %{wait_until: "networkidle"})

      failures = failures_ref |> :ets.match({:failure, :"$1"}) |> Enum.map(&hd/1)
      :ets.delete(failures_ref)
      Playwright.BrowserContext.close(context)

      {:ok,
       %{
         failed_requests: failures,
         failure_count: length(failures),
         captured_at: DateTime.utc_now(:second)
       }}
    end
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}
end

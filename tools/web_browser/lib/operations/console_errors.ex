defmodule Contexla.Tools.WebBrowser.Operations.ConsoleErrors do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url}, _opts) do
    with {:ok, context} <- BrowserPool.new_context(),
         {:ok, page} <- Playwright.BrowserContext.new_page(context) do
      errors_ref = :ets.new(:console_errors, [:bag, :private])

      Playwright.Page.on(page, "console", fn msg ->
        if Playwright.ConsoleMessage.type(msg) == "error" do
          :ets.insert(errors_ref, {:msg, Playwright.ConsoleMessage.text(msg)})
        end
      end)

      Playwright.Page.on(page, "pageerror", fn error ->
        :ets.insert(errors_ref, {:page_error, inspect(error)})
      end)

      Playwright.Page.goto(page, url, %{wait_until: "networkidle"})

      console_errors = errors_ref |> :ets.match({:msg, :"$1"}) |> Enum.map(&hd/1)
      page_errors = errors_ref |> :ets.match({:page_error, :"$1"}) |> Enum.map(&hd/1)
      :ets.delete(errors_ref)
      Playwright.BrowserContext.close(context)

      {:ok,
       %{
         console_errors: console_errors,
         page_errors: page_errors,
         error_count: length(console_errors) + length(page_errors),
         captured_at: DateTime.utc_now(:second)
       }}
    end
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}
end

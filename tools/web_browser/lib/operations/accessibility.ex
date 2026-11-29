defmodule Contexla.Tools.WebBrowser.Operations.Accessibility do
  alias Contexla.Tools.WebBrowser.BrowserPool

  @axe_cdn "https://cdnjs.cloudflare.com/ajax/libs/axe-core/4.9.0/axe.min.js"

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      with {:ok, _} <- Playwright.Page.add_script_tag(page, %{url: @axe_cdn}),
           {:ok, result} <-
             Playwright.Page.evaluate(
               page,
               "async () => { const r = await axe.run(); return r; }"
             ) do
        violations = Map.get(result, "violations") || []

        {:ok,
         %{
           violations: violations,
           violation_count: length(violations),
           url: url,
           analyzed_at: DateTime.utc_now(:second)
         }}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

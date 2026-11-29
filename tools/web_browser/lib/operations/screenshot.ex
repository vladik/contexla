defmodule Contexla.Tools.WebBrowser.Operations.Screenshot do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.screenshot(page, %{
             type: "png",
             full_page: Map.get(params, "full_page", false)
           }) do
        {:ok, bytes} ->
          {:ok,
           %{
             screenshot: Base.encode64(bytes),
             content_type: "image/png",
             captured_at: DateTime.utc_now(:second)
           }}

        {:error, reason} ->
          {:error, {:screenshot_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

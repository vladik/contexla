defmodule Contexla.Tools.WebBrowser.Operations.Html do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.content(page) do
        {:ok, html} ->
          {:ok, %{html: html, byte_size: byte_size(html), captured_at: DateTime.utc_now(:second)}}

        {:error, reason} ->
          {:error, {:html_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

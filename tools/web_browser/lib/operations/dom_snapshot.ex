defmodule Contexla.Tools.WebBrowser.Operations.DomSnapshot do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.evaluate(page, "() => document.documentElement.outerHTML") do
        {:ok, html} ->
          {:ok, %{snapshot: html, captured_at: DateTime.utc_now(:second)}}

        {:error, reason} ->
          {:error, {:dom_snapshot_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

defmodule Contexla.Tools.WebBrowser.Operations.InspectLinks do
  alias Contexla.Tools.WebBrowser.BrowserPool

  @script """
  () => Array.from(document.querySelectorAll('a[href]')).map(a => ({
    href: a.href,
    text: a.textContent.trim().slice(0, 200),
    rel: a.rel || null
  }))
  """

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.evaluate(page, @script) do
        {:ok, links} ->
          {:ok,
           %{links: links, link_count: length(links), inspected_at: DateTime.utc_now(:second)}}

        {:error, reason} ->
          {:error, {:inspect_links_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

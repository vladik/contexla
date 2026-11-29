defmodule Contexla.Tools.WebBrowser.Operations.InspectMetadata do
  alias Contexla.Tools.WebBrowser.BrowserPool

  @script """
  () => ({
    title: document.title,
    description: document.querySelector('meta[name="description"]')?.content || null,
    canonical: document.querySelector('link[rel="canonical"]')?.href || null,
    robots: document.querySelector('meta[name="robots"]')?.content || null,
    og_title: document.querySelector('meta[property="og:title"]')?.content || null,
    og_description: document.querySelector('meta[property="og:description"]')?.content || null,
    og_image: document.querySelector('meta[property="og:image"]')?.content || null,
    h1s: Array.from(document.querySelectorAll('h1')).map(h => h.textContent.trim())
  })
  """

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.evaluate(page, @script) do
        {:ok, metadata} ->
          {:ok, Map.put(metadata, "inspected_at", DateTime.utc_now(:second))}

        {:error, reason} ->
          {:error, {:inspect_metadata_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

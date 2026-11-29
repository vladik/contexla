defmodule Contexla.Tools.WebBrowser.Operations.Pdf do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.pdf(page, %{format: "A4", print_background: true}) do
        {:ok, bytes} ->
          {:ok,
           %{
             pdf: Base.encode64(bytes),
             content_type: "application/pdf",
             captured_at: DateTime.utc_now(:second)
           }}

        {:error, reason} ->
          {:error, {:pdf_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

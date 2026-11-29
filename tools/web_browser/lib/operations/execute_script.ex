defmodule Contexla.Tools.WebBrowser.Operations.ExecuteScript do
  alias Contexla.Tools.WebBrowser.BrowserPool

  def run(%{"url" => url, "script" => script} = params, _opts) do
    BrowserPool.with_page(url, build_opts(params), fn page ->
      case Playwright.Page.evaluate(page, script) do
        {:ok, result} ->
          {:ok, %{result: result, executed_at: DateTime.utc_now(:second)}}

        {:error, reason} ->
          {:error, {:script_failed, reason}}
      end
    end)
  end

  def run(params, _opts), do: {:error, {:missing_url_or_script, params}}

  defp build_opts(params), do: %{connection: Map.get(params, "connection")}
end

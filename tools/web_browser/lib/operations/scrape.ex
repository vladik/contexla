defmodule Contexla.Tools.WebBrowser.Operations.Scrape do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("scrape", params)
  def run(%{"html" => _} = params, _opts), do: PlaywrightServer.call("scrape", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

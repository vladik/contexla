defmodule Contexla.Tools.WebBrowser.Operations.Markdown do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("markdown", params)
  def run(%{"html" => _} = params, _opts), do: PlaywrightServer.call("markdown", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

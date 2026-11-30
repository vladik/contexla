defmodule Contexla.Tools.WebBrowser.Operations.Html do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("html", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

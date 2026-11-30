defmodule Contexla.Tools.WebBrowser.Operations.DomSnapshot do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("dom_snapshot", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

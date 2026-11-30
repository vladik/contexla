defmodule Contexla.Tools.WebBrowser.Operations.Accessibility do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("accessibility", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

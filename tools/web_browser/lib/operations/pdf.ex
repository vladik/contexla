defmodule Contexla.Tools.WebBrowser.Operations.Pdf do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("pdf", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

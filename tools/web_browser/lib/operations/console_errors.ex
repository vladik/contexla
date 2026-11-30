defmodule Contexla.Tools.WebBrowser.Operations.ConsoleErrors do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("console_errors", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

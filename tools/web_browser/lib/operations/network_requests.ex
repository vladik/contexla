defmodule Contexla.Tools.WebBrowser.Operations.NetworkRequests do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("network_requests", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

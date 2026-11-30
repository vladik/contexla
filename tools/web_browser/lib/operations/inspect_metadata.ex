defmodule Contexla.Tools.WebBrowser.Operations.InspectMetadata do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: PlaywrightServer.call("inspect_metadata", params)
  def run(params, _opts), do: {:error, {:missing_url, params}}
end

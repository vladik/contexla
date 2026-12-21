defmodule Contexla.Tools.WebBrowser.Operations.Snapshot do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(params, _opts), do: PlaywrightServer.call("snapshot", params)
end

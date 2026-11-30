defmodule Contexla.Tools.WebBrowser.Operations.ExecuteScript do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _, "script" => _} = params, _opts),
    do: PlaywrightServer.call("execute_script", params)

  def run(params, _opts), do: {:error, {:missing_url_or_script, params}}
end

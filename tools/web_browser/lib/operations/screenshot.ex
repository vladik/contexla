defmodule Contexla.Tools.WebBrowser.Operations.Screenshot do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(%{"url" => _} = params, _opts), do: run_capture(params)
  def run(%{"html" => _} = params, _opts), do: run_capture(params)
  def run(params, _opts), do: {:error, {:missing_url, params}}

  defp run_capture(params) do
    case PlaywrightServer.call("screenshot", params) do
      {:ok, %{"screenshot" => b64} = result} ->
        case Base.decode64(b64) do
          {:ok, bytes} ->
            meta = Map.drop(result, ["screenshot"])

            file = %{
              name: "screenshot",
              filename: "screenshot.png",
              content_type: "image/png",
              bytes: bytes
            }

            {:ok, meta, [file]}

          :error ->
            {:error, :invalid_screenshot_encoding}
        end

      {:ok, result} ->
        {:ok, result, []}

      {:error, _} = err ->
        err
    end
  end
end

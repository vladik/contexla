defmodule Contexla.Tools.WebBrowser.Operations.Pdf do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(params, _opts) do
    case PlaywrightServer.call("pdf", params) do
      {:ok, %{"pdf" => b64} = result} ->
        case Base.decode64(b64) do
          {:ok, bytes} ->
            meta = Map.drop(result, ["pdf"])

            file = %{
              name: "pdf",
              filename: "document.pdf",
              content_type: "application/pdf",
              bytes: bytes
            }

            {:ok, meta, [file]}

          :error ->
            {:error, :invalid_pdf_encoding}
        end

      {:ok, result} ->
        {:ok, result, []}

      {:error, _} = err ->
        err
    end
  end
end

defmodule Contexla.Tools.PdfText.Client do
  @moduledoc """
  Downloads a PDF and extracts its text using pdftotext (poppler-utils).

  Communication strategy: `System.cmd` — pdftotext is a one-shot CLI process.
  The Oban worker blocks until extraction completes. No pool needed; each job
  runs its own process, bounded by the queue concurrency in tool.json.

  ## System dependency

      Linux:   apt install poppler-utils
      Mac:     brew install poppler
      Windows: choco install poppler
  """

  @doc "Downloads the PDF at url and returns its full text content."
  @spec call(map()) :: {:ok, map()} | {:error, term()}
  def call(%{"url" => url}) do
    path = temp_path()

    try do
      with {:ok, _} <- download(url, path),
           {:ok, text} <- extract(path) do
        {:ok, %{"text" => text, "character_count" => String.length(text)}}
      end
    after
      File.rm(path)
    end
  end

  defp download(url, path) do
    case Req.get(url, into: File.stream!(path), receive_timeout: 120_000) do
      {:ok, %{status: 200}} -> {:ok, path}
      {:ok, %{status: status}} -> {:error, {:http_error, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp extract(path) do
    case System.cmd("pdftotext", [path, "-"], stderr_to_stdout: true) do
      {text, 0} -> {:ok, String.trim(text)}
      {output, code} -> {:error, {:pdftotext_failed, code, output}}
    end
  end

  defp temp_path do
    name = "pdf_text_#{:erlang.unique_integer([:positive])}.pdf"
    Path.join(System.tmp_dir!(), name)
  end
end

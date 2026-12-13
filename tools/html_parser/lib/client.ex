defmodule Contexla.Tools.HtmlParser.Client do
  @moduledoc """
  Resolves the HTML input for all operations.

  Every operation accepts either a `url` (this module fetches it) or an `html`
  string (returned as-is). This separation keeps operation modules free of HTTP
  concerns — they receive a plain HTML string regardless of how it was obtained.

  ## Response size limit

  Responses exceeding `@max_bytes` are rejected before they reach the parser.
  This prevents memory spikes from unexpectedly large documents (minified JS
  bundles served as text/html, misconfigured servers, etc.).

  ## Communication strategy

  Uses `Req` with a named `Finch` pool (`HtmlParser.Finch`, pool size 10).
  Parsing is in-process via Floki/html5ever dirty NIFs — no external process,
  no serialization cost. Queue concurrency (10) matches the Finch pool size.
  """

  @max_bytes 5 * 1024 * 1024

  @doc """
  Returns `{:ok, html}` where `html` is the string to parse.

  Accepts either `%{"url" => url}` or `%{"html" => html}` in the input map.
  """
  @spec get_html(map()) :: {:ok, String.t()} | {:error, term()}
  def get_html(%{"html" => html}) when is_binary(html), do: {:ok, html}

  def get_html(%{"url" => url}) when is_binary(url) do
    case Req.get(url,
           finch: Contexla.Tools.HtmlParser.Finch,
           receive_timeout: 15_000,
           max_redirects: 5
         ) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        if byte_size(body) > @max_bytes do
          {:error, {:response_too_large, byte_size(body), @max_bytes}}
        else
          {:ok, body}
        end

      {:ok, %{status: status}} ->
        {:error, {:http_error, status}}

      {:error, reason} ->
        {:error, {:request_failed, reason}}
    end
  end

  def get_html(params), do: {:error, {:missing_input, "url or html required", params}}
end

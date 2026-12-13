defmodule Contexla.Tools.HtmlParser.Operations.ToHtml do
  @moduledoc """
  Parses HTML and re-serializes it as a normalized HTML string.

  Round-tripping through Floki normalizes malformed markup, closes unclosed
  tags, and produces consistent output from html5ever's parser. Useful as a
  pre-processing step before regex-based extraction or string diffing.

  ## Output

      %{"html" => "<html><head></head><body><p>content</p></body></html>"}

  ## Input

  - One of `html` or `url`
  - `encode` (optional, default `false`) — when `true`, HTML entities in the output
    are encoded (passes `encode_entities: true` to `Floki.raw_html/1`)
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(params, _opts) do
    encode_entities = Map.get(params, "encode", false)

    with {:ok, html} <- Client.get_html(params),
         {:ok, doc} <- Floki.parse_document(html) do
      {:ok, %{"html" => Floki.raw_html(doc, encode_entities: encode_entities)}}
    else
      {:error, reason} -> {:error, reason}
    end
  end
end

defmodule Contexla.Tools.HtmlParser.Operations.Text do
  @moduledoc """
  Extracts visible text content from an HTML document or a subset of nodes.

  ## Output

      %{"text" => "Article title Some body text..."}

  ## Input

  - One of `html` or `url`
  - `selector` (optional) — CSS selector; if omitted, text is extracted from the full document
  - `sep` (optional, default `" "`) — string inserted between adjacent text nodes
  - `deep` (optional, default `true`) — when `false`, only direct text children are returned
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(params, _opts) do
    sep = Map.get(params, "sep", " ")
    deep = Map.get(params, "deep", true)
    selector = Map.get(params, "selector")

    with {:ok, html} <- Client.get_html(params),
         {:ok, doc} <- Floki.parse_document(html) do
      target = if selector, do: Floki.find(doc, selector), else: doc
      text = Floki.text(target, sep: sep, deep: deep)
      {:ok, %{"text" => text, "length" => String.length(text)}}
    else
      {:error, reason} -> {:error, reason}
    end
  end
end

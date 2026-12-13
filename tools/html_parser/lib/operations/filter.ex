defmodule Contexla.Tools.HtmlParser.Operations.Filter do
  @moduledoc """
  Removes all nodes matching a CSS selector and returns the cleaned HTML.

  Useful for stripping ads, nav, scripts, or any unwanted elements before
  further processing or delivery.

  ## Output

      %{"html" => "<html><body><p>Clean content</p></body></html>"}

  ## Input

  - One of `html` or `url`
  - `selector` (required) — CSS selector for nodes to remove, e.g. `"script,style,nav,aside"`
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(%{"selector" => selector} = params, _opts) do
    with {:ok, html} <- Client.get_html(params),
         {:ok, doc} <- Floki.parse_document(html) do
      filtered = Floki.filter_out(doc, selector)
      {:ok, %{"html" => Floki.raw_html(filtered)}}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def run(params, _opts), do: {:error, {:missing_param, "selector", params}}
end

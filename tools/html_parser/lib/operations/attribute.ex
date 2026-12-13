defmodule Contexla.Tools.HtmlParser.Operations.Attribute do
  @moduledoc """
  Extracts the value of a named attribute from all nodes matching a CSS selector.

  ## Output

      %{"values" => ["https://example.com", "https://other.org"]}

  Returns one entry per matching node. Nodes that do not have the attribute
  contribute `nil` to the list.

  ## Input

  - One of `html` or `url`
  - `selector` (required) — CSS selector string
  - `attribute` (required) — attribute name, e.g. `"href"`, `"src"`, `"data-id"`
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(%{"selector" => selector, "name" => attr_name} = params, _opts) do
    with {:ok, html} <- Client.get_html(params),
         {:ok, doc} <- Floki.parse_document(html) do
      values = Floki.attribute(doc, selector, attr_name)
      {:ok, %{"values" => values, "count" => length(values)}}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def run(%{"selector" => _} = params, _opts),
    do: {:error, {:missing_param, "name", params}}

  def run(params, _opts),
    do: {:error, {:missing_param, "selector and name", params}}
end

defmodule Contexla.Tools.HtmlParser.Operations.Extract do
  @moduledoc """
  Extracts text from multiple CSS selectors in a single HTTP request.

  ## Output

      %{
        "body"    => "Full article text...",
        "related" => "Title 1 Title 2 Title 3"
      }

  Output keys match the keys provided in `selectors`. Each value is the
  concatenated text of all nodes matched by that selector. Empty string
  is returned when a selector matches nothing.

  ## Input

  - One of `html` or `url`
  - `selectors` (required) — map of user-defined label => CSS selector string
  - `sep` (optional, default `""`) — separator between adjacent text nodes
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(%{"selectors" => selectors} = params, _opts)
      when is_map(selectors) and map_size(selectors) > 0 do
    sep = Map.get(params, "sep", "")

    with {:ok, html} <- Client.get_html(params),
         {:ok, doc} <- Floki.parse_document(html) do
      results =
        Map.new(selectors, fn {label, selector} ->
          text =
            doc
            |> Floki.find(selector)
            |> Floki.text(sep: sep)
            |> String.trim()

          {label, text}
        end)

      {:ok, results}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def run(%{"selectors" => _}, _opts),
    do: {:error, {:invalid_param, "selectors must be a non-empty map of label => css_selector"}}

  def run(params, _opts), do: {:error, {:missing_param, "selectors", params}}
end

defmodule Contexla.Tools.HtmlParser.Operations.Parse do
  @moduledoc """
  Parses an HTML document and returns the full node tree.

  ## Output

  Returns `%{"tree" => [node]}` where each node is one of:

      %{"type" => "element", "tag" => "p", "attributes" => %{"class" => "foo"},
        "children" => [...]}

      %{"type" => "text", "content" => "Hello"}

      %{"type" => "comment", "content" => " comment text "}

  ## Input

  One of:
  - `%{"html" => html_string}` — parse the provided string
  - `%{"url" => url}` — fetch and parse the URL
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(params, _opts) do
    with {:ok, html} <- Client.get_html(params),
         {:ok, tree} <- Floki.parse_document(html) do
      nodes = Enum.map(tree, &serialize/1)
      {:ok, %{"tree" => nodes, "node_count" => length(nodes)}}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  defp serialize({tag, attrs, children}) when is_binary(tag) do
    %{
      "type" => "element",
      "tag" => tag,
      "attributes" => Map.new(attrs),
      "children" => Enum.map(children, &serialize/1)
    }
  end

  defp serialize(text) when is_binary(text), do: %{"type" => "text", "content" => text}

  defp serialize({:comment, text}), do: %{"type" => "comment", "content" => text}

  defp serialize({:pi, name, content}),
    do: %{"type" => "pi", "name" => name, "content" => content}

  defp serialize(_), do: nil
end

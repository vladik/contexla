defmodule Contexla.Tools.HtmlParser.Operations.Find do
  @moduledoc """
  Finds nodes matching a CSS selector and returns a summary of each match.

  ## Output

      %{"nodes" => [
        %{
          "tag"        => "a",
          "attributes" => %{"href" => "/about", "class" => "nav-link"},
          "text"       => "About",
          "html"       => "<a href=\\"/about\\" class=\\"nav-link\\">About</a>"
        }
      ]}

  ## Input

  - `selector` (required) — CSS selector string (Floki/CSS3 syntax)
  - One of `html` or `url`
  """

  alias Contexla.Tools.HtmlParser.Client

  def run(%{"selector" => selector} = params, _opts) do
    with {:ok, html} <- Client.get_html(params),
         {:ok, doc} <- Floki.parse_document(html) do
      nodes =
        doc
        |> Floki.find(selector)
        |> Enum.map(&node_summary/1)

      {:ok, %{"nodes" => nodes, "count" => length(nodes)}}
    else
      {:error, reason} -> {:error, reason}
    end
  end

  def run(params, _opts), do: {:error, {:missing_param, "selector", params}}

  defp node_summary({tag, attrs, _} = node) do
    %{
      "tag" => tag,
      "attributes" => Map.new(attrs),
      "text" => node |> Floki.text() |> String.trim(),
      "html" => Floki.raw_html(node)
    }
  end

  defp node_summary(text) when is_binary(text) do
    %{"tag" => nil, "attributes" => %{}, "text" => text, "html" => text}
  end
end

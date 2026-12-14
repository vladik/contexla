defmodule Contexla.Tools.HtmlParser.Package do
  @moduledoc """
  HTML Parser tool. Routes to the appropriate operation module by operation name.

  ## Operations

  Every operation accepts either `url` (tool fetches) or `html` (caller provides):

  - `parse`     — parse HTML into an html_tree (Floki.parse_document/2)
  - `find`      — find nodes by CSS selector (Floki.find/2)
  - `text`      — extract text content (Floki.text/2)
  - `attribute` — extract attribute values by selector and name (Floki.attribute/3)
  - `filter`    — remove nodes matching a selector (Floki.filter_out/2)
  - `to_html`   — parse and re-serialize HTML (Floki.raw_html/1)

  ## Floki type vocabulary

  - `html_tree` — `[html_node]` — the full parsed document
  - `html_node` — one of: `html_tag | html_text | html_comment | html_doctype`
  - `html_tag`  — `{tag_name, html_attributes, [html_node]}` tuple
  - `html_text` — a plain string
  - `html_attributes` — `[{name, value}]` list of attribute pairs

  ## Backend

  Uses Floki 0.37+ backed by html5ever (Mozilla's HTML5 parser, Rust NIF).
  html5ever runs on the BEAM's dirty CPU scheduler pool — it does not block
  the main schedulers. No system requirements; pure Elixir/Rust compilation.

  XPath is not supported (Floki is CSS-selector only). If XPath is needed,
  this tool's implementation can be swapped to Meeseeks without changing the
  declared operation interface.

  ## Concurrency

  Queue concurrency is 10 (see tool.json). Each job is an isolated BEAM
  process. Memory footprint per job is bounded by the 5 MB fetch limit in
  Client plus the parsed tree (typically 2–4× the raw HTML size).
  """

  @behaviour Contexla.Tools.Sdk.Tool
  use Contexla.Tools.Sdk.ToolManifest

  alias Contexla.Tools.HtmlParser.Operations

  @impl true
  def execute(%{"operation" => op} = input, opts) do
    params = Map.drop(input, ["operation"])
    dispatch(op, params, opts)
  end

  def execute(input, _opts), do: {:error, {:missing_operation_key, input}}

  @impl true
  def health_check do
    case Floki.parse_document("<html><body><p>ok</p></body></html>") do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, "Floki parse check failed: #{inspect(reason)}"}
    end
  end

  defp dispatch("parse", p, o), do: Operations.Parse.run(p, o)
  defp dispatch("find", p, o), do: Operations.Find.run(p, o)
  defp dispatch("text", p, o), do: Operations.Text.run(p, o)
  defp dispatch("attribute", p, o), do: Operations.Attribute.run(p, o)
  defp dispatch("filter", p, o), do: Operations.Filter.run(p, o)
  defp dispatch("to_html", p, o), do: Operations.ToHtml.run(p, o)
  defp dispatch("extract", p, o), do: Operations.Extract.run(p, o)
  defp dispatch(op, _p, _o), do: {:error, {:unknown_operation, op}}
end

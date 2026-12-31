defmodule Contexla.Tools.HtmlParser.OperationsTest do
  use ExUnit.Case, async: true

  alias Contexla.Tools.HtmlParser.Operations.{Parse, Find, Extract, Attribute, Filter, ToHtml}

  @simple_html """
  <html>
    <head><title>Test Page</title></head>
    <body>
      <nav class="main-nav"><a href="/home">Home</a><a href="/about">About</a></nav>
      <article>
        <h1 class="title">Hello World</h1>
        <p>First paragraph.</p>
        <p>Second paragraph.</p>
      </article>
      <script>alert("remove me")</script>
    </body>
  </html>
  """

  @input %{"html" => @simple_html}

  describe "Parse.run/2" do
    test "returns a tree of serialized nodes" do
      assert {:ok, %{"tree" => tree}} = Parse.run(@input, [])
      assert is_list(tree)
      html_node = Enum.find(tree, &match?(%{"tag" => "html"}, &1))
      assert html_node["type"] == "element"
      assert is_list(html_node["children"])
    end

    test "returns error for missing input" do
      assert {:error, {:missing_input, _, _}} = Parse.run(%{}, [])
    end
  end

  describe "Find.run/2" do
    test "returns matching nodes with tag, attributes, text, html" do
      params = Map.put(@input, "selector", "a")
      assert {:ok, %{"nodes" => nodes, "count" => 2}} = Find.run(params, [])
      assert length(nodes) == 2
      [first | _] = nodes
      assert first["tag"] == "a"
      assert first["attributes"]["href"] == "/home"
      assert first["text"] == "Home"
      assert String.contains?(first["html"], "<a")
    end

    test "returns empty list when selector matches nothing" do
      params = Map.put(@input, "selector", "table")
      assert {:ok, %{"nodes" => []}} = Find.run(params, [])
    end

    test "returns error when selector is missing" do
      assert {:error, {:missing_param, "selector", _}} = Find.run(@input, [])
    end
  end

  describe "Extract.run/2" do
    test "extracts text for multiple selectors" do
      params = Map.put(@input, "selectors", %{"heading" => "h1", "nav" => "nav"})
      assert {:ok, result} = Extract.run(params, [])
      assert String.contains?(result["heading"], "Hello World")
      assert String.contains?(result["nav"], "Home")
    end

    test "scopes each selector independently" do
      params = Map.put(@input, "selectors", %{"body" => "article"})
      assert {:ok, %{"body" => text}} = Extract.run(params, [])
      assert String.contains?(text, "Hello World")
      refute String.contains?(text, "Home")
    end

    test "returns empty string for unmatched selector" do
      params = Map.put(@input, "selectors", %{"missing" => "table"})
      assert {:ok, %{"missing" => ""}} = Extract.run(params, [])
    end

    test "respects custom sep" do
      params = Map.merge(@input, %{"selectors" => %{"body" => "article"}, "sep" => "\n"})
      assert {:ok, %{"body" => text}} = Extract.run(params, [])
      assert String.contains?(text, "\n")
    end

    test "returns error when selectors missing" do
      assert {:error, _} = Extract.run(@input, [])
    end
  end

  describe "Attribute.run/2" do
    test "extracts href values from anchors" do
      params = Map.merge(@input, %{"selector" => "a", "name" => "href"})
      assert {:ok, %{"values" => values, "count" => count}} = Attribute.run(params, [])
      assert values == ["/home", "/about"]
      assert count == 2
    end

    test "returns empty list when no matches" do
      params = Map.merge(@input, %{"selector" => "img", "name" => "src"})
      assert {:ok, %{"values" => [], "count" => 0}} = Attribute.run(params, [])
    end

    test "returns error when selector missing" do
      assert {:error, {:missing_param, _, _}} = Attribute.run(Map.put(@input, "name", "href"), [])
    end

    test "returns error when name missing" do
      assert {:error, {:missing_param, _, _}} =
               Attribute.run(Map.put(@input, "selector", "a"), [])
    end
  end

  describe "Filter.run/2" do
    test "removes matching nodes from html" do
      params = Map.merge(@input, %{"selector" => "script,nav"})
      assert {:ok, %{"html" => html}} = Filter.run(params, [])
      refute String.contains?(html, "alert")
      refute String.contains?(html, "main-nav")
      assert String.contains?(html, "Hello World")
    end

    test "returns error when selector missing" do
      assert {:error, {:missing_param, "selector", _}} = Filter.run(@input, [])
    end
  end

  describe "ToHtml.run/2" do
    test "re-serializes html" do
      assert {:ok, %{"html" => html}} = ToHtml.run(@input, [])
      assert String.contains?(html, "<html>")
      assert String.contains?(html, "Hello World")
    end

    test "accepts encode option" do
      params = Map.put(@input, "encode", true)
      assert {:ok, %{"html" => html}} = ToHtml.run(params, [])
      assert is_binary(html)
    end
  end
end

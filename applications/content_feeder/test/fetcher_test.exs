defmodule Contexla.Applications.ContentFeeder.Test.FetcherTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.ContentFeeder.Fetcher

  describe "RSS parsing" do
    test "extracts items from a valid RSS feed" do
      xml = """
      <?xml version="1.0"?>
      <rss version="2.0">
        <channel>
          <title>Test Feed</title>
          <item>
            <title>Article One</title>
            <link>https://example.com/article-1</link>
            <guid>https://example.com/article-1</guid>
            <description>Summary of article one.</description>
            <pubDate>2026-12-01T10:00:00Z</pubDate>
          </item>
          <item>
            <title>Article Two</title>
            <link>https://example.com/article-2</link>
            <guid>guid-2</guid>
          </item>
        </channel>
      </rss>
      """

      {:ok, items} = Fetcher.parse_body(:rss, xml)

      assert length(items) == 2
      [first, second] = items

      assert first["identity_key"] == "https://example.com/article-1"
      assert first["title"] == "Article One"
      assert first["url"] == "https://example.com/article-1"
      assert first["summary"] == "Summary of article one."

      assert second["identity_key"] == "guid-2"
      assert second["title"] == "Article Two"
    end

    test "generates a fallback identity_key when guid and link are absent" do
      xml = """
      <rss version="2.0">
        <channel>
          <item><title>No ID Item</title></item>
        </channel>
      </rss>
      """

      {:ok, [item]} = Fetcher.parse_body(:rss, xml)
      assert is_binary(item["identity_key"])
      assert String.length(item["identity_key"]) == 64
    end
  end

  describe "Atom parsing" do
    test "extracts entries from a valid Atom feed" do
      xml = """
      <?xml version="1.0" encoding="UTF-8"?>
      <feed xmlns="http://www.w3.org/2005/Atom">
        <entry>
          <id>urn:entry:1</id>
          <title>Atom Entry</title>
          <link href="https://example.com/entry-1" />
          <summary>Atom entry summary.</summary>
        </entry>
      </feed>
      """

      {:ok, [item]} = Fetcher.parse_body(:atom, xml)

      assert item["identity_key"] == "urn:entry:1"
      assert item["title"] == "Atom Entry"
    end
  end

  describe "JSON parsing" do
    test "extracts items from a JSON Feed (items key)" do
      body = %{
        "items" => [
          %{"id" => "item-1", "title" => "JSON Item", "url" => "https://example.com/1", "summary" => "A summary."},
          %{"id" => "item-2", "title" => "JSON Item 2", "url" => "https://example.com/2"}
        ]
      }

      {:ok, items} = Fetcher.parse_body(:json, body)

      assert length(items) == 2
      assert hd(items)["identity_key"] == "item-1"
      assert hd(items)["title"] == "JSON Item"
    end

    test "extracts items from a data key" do
      body = %{"data" => [%{"id" => "d1", "title" => "Data Item"}]}
      {:ok, [item]} = Fetcher.parse_body(:json, body)
      assert item["identity_key"] == "d1"
    end

    test "returns empty list when no known array key is present" do
      {:ok, items} = Fetcher.parse_body(:json, %{"other" => "value"})
      assert items == []
    end

    test "decodes JSON string body" do
      json = Jason.encode!(%{"items" => [%{"id" => "s1", "title" => "String Body"}]})
      {:ok, [item]} = Fetcher.parse_body(:json, json)
      assert item["identity_key"] == "s1"
    end

    test "returns error for invalid JSON string" do
      assert {:error, :invalid_json} = Fetcher.parse_body(:json, "not json")
    end
  end

  describe "identity keys" do
    test "returns all items including those with duplicate guids — dedup happens at insert" do
      xml = """
      <rss version="2.0"><channel>
        <item><guid>a</guid><title>A</title></item>
        <item><guid>b</guid><title>B</title></item>
        <item><guid>a</guid><title>A duplicate</title></item>
      </channel></rss>
      """

      {:ok, items} = Fetcher.parse_body(:rss, xml)
      assert length(items) == 3
      keys = Enum.map(items, & &1["identity_key"])
      assert Enum.count(keys, &(&1 == "a")) == 2
    end
  end
end

defmodule Contexla.Applications.ContentFeeder.Test.FieldMapperTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.ContentFeeder.FieldMapper

  @entry %{
    "title" => "  Hello World  ",
    "url" => "https://example.com/hello",
    "author" => "Jane Doe",
    "summary" => "<p>Short <b>summary</b> here.</p>",
    "published_at" => ~U[2026-12-13 10:00:00Z],
    "identity_key" => "https://example.com/hello",
    "raw" => %{"custom_field" => "custom_value", "score" => 42}
  }

  describe "empty mappings" do
    test "returns entry map unchanged" do
      assert FieldMapper.apply([], @entry) == @entry
    end
  end

  describe "basic remapping" do
    test "renames a field from source key to destination key" do
      mappings = [%{"from" => "title", "to" => "headline"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["headline"] == "  Hello World  "
      refute Map.has_key?(result, "title")
    end

    test "only mapped fields appear in output" do
      mappings = [
        %{"from" => "title", "to" => "title"},
        %{"from" => "url", "to" => "link"}
      ]

      result = FieldMapper.apply(mappings, @entry)
      assert Map.keys(result) |> Enum.sort() == ["link", "title"]
    end

    test "nil value passes through as nil" do
      entry = Map.put(@entry, "author", nil)
      mappings = [%{"from" => "author", "to" => "byline"}]
      result = FieldMapper.apply(mappings, entry)
      assert result["byline"] == nil
    end

    test "resolves field from raw nested map" do
      mappings = [%{"from" => "custom_field", "to" => "custom"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["custom"] == "custom_value"
    end
  end

  describe "transforms" do
    test "strip_html removes HTML tags and trims" do
      mappings = [%{"from" => "summary", "to" => "body", "transform" => "strip_html"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["body"] == "Short summary here."
    end

    test "truncate_200 trims to 200 characters" do
      long_title = String.duplicate("a", 300)
      entry = Map.put(@entry, "title", long_title)
      mappings = [%{"from" => "title", "to" => "title", "transform" => "truncate_200"}]
      result = FieldMapper.apply(mappings, entry)
      assert String.length(result["title"]) == 200
    end

    test "truncate_200 leaves strings under 200 unchanged" do
      mappings = [%{"from" => "title", "to" => "title", "transform" => "truncate_200"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["title"] == "  Hello World  "
    end

    test "lowercase downcases the value" do
      mappings = [%{"from" => "author", "to" => "author", "transform" => "lowercase"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["author"] == "jane doe"
    end

    test "uppercase upcases the value" do
      mappings = [%{"from" => "author", "to" => "author", "transform" => "uppercase"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["author"] == "JANE DOE"
    end

    test "trim strips leading and trailing whitespace" do
      mappings = [%{"from" => "title", "to" => "title", "transform" => "trim"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["title"] == "Hello World"
    end

    test "unknown transform returns value unchanged" do
      mappings = [%{"from" => "title", "to" => "title", "transform" => "future_transform"}]
      result = FieldMapper.apply(mappings, @entry)
      assert result["title"] == "  Hello World  "
    end

    test "transform on nil value returns nil" do
      entry = Map.put(@entry, "author", nil)
      mappings = [%{"from" => "author", "to" => "byline", "transform" => "uppercase"}]
      result = FieldMapper.apply(mappings, entry)
      assert result["byline"] == nil
    end
  end

  describe "passthrough with remapping" do
    test "preserves all standard fields when each has a passthrough rule" do
      mappings = [
        %{"from" => "title", "to" => "title"},
        %{"from" => "url", "to" => "url"},
        %{"from" => "summary", "to" => "summary", "transform" => "strip_html"}
      ]

      result = FieldMapper.apply(mappings, @entry)
      assert result["title"] == "  Hello World  "
      assert result["url"] == "https://example.com/hello"
      assert result["summary"] == "Short summary here."
    end
  end
end

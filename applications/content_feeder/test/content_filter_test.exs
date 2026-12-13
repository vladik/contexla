defmodule Contexla.Applications.ContentFeeder.Test.ContentFilterTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.ContentFeeder.ContentFilter

  @entry %{
    "title" => "Elixir 1.20 Released",
    "url" => "https://elixir-lang.org/news/elixir-1-20",
    "author" => "José Valim",
    "summary" => "The Elixir team is happy to announce version 1.20."
  }

  describe "empty rules" do
    test "passes any entry when rules list is empty" do
      assert ContentFilter.passes?([], @entry)
      assert ContentFilter.passes?([], %{})
    end
  end

  describe "contains" do
    test "passes when field contains value (case-insensitive)" do
      rule = [%{"field" => "title", "op" => "contains", "value" => "elixir"}]
      assert ContentFilter.passes?(rule, @entry)
    end

    test "passes when match is uppercase in value but lowercase in field" do
      rule = [%{"field" => "title", "op" => "contains", "value" => "ELIXIR"}]
      assert ContentFilter.passes?(rule, @entry)
    end

    test "fails when field does not contain value" do
      rule = [%{"field" => "title", "op" => "contains", "value" => "phoenix"}]
      refute ContentFilter.passes?(rule, @entry)
    end
  end

  describe "not_contains" do
    test "passes when field does not contain value" do
      rule = [%{"field" => "title", "op" => "not_contains", "value" => "phoenix"}]
      assert ContentFilter.passes?(rule, @entry)
    end

    test "fails when field contains the value" do
      rule = [%{"field" => "title", "op" => "not_contains", "value" => "elixir"}]
      refute ContentFilter.passes?(rule, @entry)
    end
  end

  describe "equals" do
    test "passes when field equals value (case-insensitive)" do
      rule = [%{"field" => "author", "op" => "equals", "value" => "josé valim"}]
      assert ContentFilter.passes?(rule, @entry)
    end

    test "fails when field differs" do
      rule = [%{"field" => "author", "op" => "equals", "value" => "someone else"}]
      refute ContentFilter.passes?(rule, @entry)
    end
  end

  describe "not_equals" do
    test "passes when field does not equal value" do
      rule = [%{"field" => "author", "op" => "not_equals", "value" => "someone else"}]
      assert ContentFilter.passes?(rule, @entry)
    end

    test "fails when field equals value" do
      rule = [%{"field" => "author", "op" => "not_equals", "value" => "josé valim"}]
      refute ContentFilter.passes?(rule, @entry)
    end
  end

  describe "matches (regex)" do
    test "passes when field matches regex pattern" do
      rule = [%{"field" => "url", "op" => "matches", "value" => "elixir-lang\\.org"}]
      assert ContentFilter.passes?(rule, @entry)
    end

    test "fails when field does not match regex pattern" do
      rule = [%{"field" => "url", "op" => "matches", "value" => "phoenix\\.com"}]
      refute ContentFilter.passes?(rule, @entry)
    end

    test "passes (fallback true) when pattern is an invalid regex" do
      rule = [%{"field" => "title", "op" => "matches", "value" => "[invalid("}]
      assert ContentFilter.passes?(rule, @entry)
    end
  end

  describe "unknown op" do
    test "unknown op passes through" do
      rule = [%{"field" => "title", "op" => "future_op", "value" => "anything"}]
      assert ContentFilter.passes?(rule, @entry)
    end
  end

  describe "missing field" do
    test "missing field on entry treated as empty string — contains fails" do
      rule = [%{"field" => "category", "op" => "contains", "value" => "news"}]
      refute ContentFilter.passes?(rule, @entry)
    end

    test "missing field — not_contains passes" do
      rule = [%{"field" => "category", "op" => "not_contains", "value" => "news"}]
      assert ContentFilter.passes?(rule, @entry)
    end
  end

  describe "multiple rules (AND logic)" do
    test "passes when all rules pass" do
      rules = [
        %{"field" => "title", "op" => "contains", "value" => "elixir"},
        %{"field" => "author", "op" => "contains", "value" => "valim"}
      ]

      assert ContentFilter.passes?(rules, @entry)
    end

    test "fails when any rule fails" do
      rules = [
        %{"field" => "title", "op" => "contains", "value" => "elixir"},
        %{"field" => "title", "op" => "contains", "value" => "phoenix"}
      ]

      refute ContentFilter.passes?(rules, @entry)
    end
  end

  describe "invalid rule shape" do
    test "malformed rule (missing op) passes through" do
      assert ContentFilter.passes?([%{"field" => "title"}], @entry)
    end

    test "non-map rule passes through" do
      assert ContentFilter.passes?(["not a rule"], @entry)
    end
  end
end

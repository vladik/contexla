defmodule Contexla.Platform.System.EnvironmentTest do
  use ExUnit.Case, async: true

  alias Contexla.Platform.System.Environment

  describe "marker_key/0" do
    test "returns the expected S3 object key" do
      assert Environment.marker_key() == "_contexla/environment"
    end
  end

  describe "generate_id/0" do
    test "returns a non-empty binary" do
      id = Environment.generate_id()
      assert is_binary(id)
      assert byte_size(id) > 0
    end

    test "returns URL-safe base64 characters only" do
      id = Environment.generate_id()
      assert id =~ ~r/\A[A-Za-z0-9_\-]+\z/
    end

    test "encodes 16 bytes (22 base64 chars without padding)" do
      id = Environment.generate_id()
      assert String.length(id) == 22
    end

    test "generates unique IDs each call" do
      assert Environment.generate_id() != Environment.generate_id()
    end
  end

  describe "parse_database_url/1" do
    test "parses ecto:// URL with port" do
      assert {:ok, opts} =
               Environment.parse_database_url("ecto://user:pass@host:5432/mydb")

      assert opts[:hostname] == "host"
      assert opts[:database] == "mydb"
      assert opts[:username] == "user"
      assert opts[:password] == "pass"
      assert opts[:port] == 5432
    end

    test "returns error for URL with no path" do
      assert {:error, _} = Environment.parse_database_url("ecto://localhost")
    end

    test "returns error for non-string" do
      assert {:error, _} = Environment.parse_database_url(42)
    end
  end
end

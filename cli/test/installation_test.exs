defmodule Contexla.Cli.InstallationTest do
  use ExUnit.Case, async: true

  alias Contexla.Cli.Installation

  describe "marker_key/0" do
    test "returns the expected S3 object key" do
      assert Installation.marker_key() == "_contexla/installation"
    end
  end

  describe "generate_id/0" do
    test "returns a non-empty binary" do
      id = Installation.generate_id()
      assert is_binary(id)
      assert byte_size(id) > 0
    end

    test "returns URL-safe base64 characters only" do
      id = Installation.generate_id()
      assert id =~ ~r/\A[A-Za-z0-9_\-]+\z/
    end

    test "encodes 16 bytes (22 base64 chars without padding)" do
      id = Installation.generate_id()
      assert String.length(id) == 22
    end

    test "generates unique IDs each call" do
      assert Installation.generate_id() != Installation.generate_id()
    end
  end
end

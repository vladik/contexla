defmodule Contexla.Connectors.Sdk.HttpTest do
  use ExUnit.Case, async: true

  alias Contexla.Connectors.Sdk.Http, as: HttpHelpers

  describe "auth_options/1 — valid configurations" do
    test "bearer with non-empty token" do
      assert {:ok, [headers: [{"authorization", "Bearer tok123"}]]} =
               HttpHelpers.auth_options(%{"auth_type" => "bearer", "token" => "tok123"})
    end

    test "basic with non-empty username and password" do
      expected = Base.encode64("alice:secret")

      assert {:ok, [headers: [{"authorization", "Basic " <> ^expected}]]} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "basic",
                 "username" => "alice",
                 "password" => "secret"
               })
    end

    test "basic with empty password is accepted" do
      expected = Base.encode64("alice:")

      assert {:ok, [headers: [{"authorization", "Basic " <> ^expected}]]} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "basic",
                 "username" => "alice",
                 "password" => ""
               })
    end

    test "api_key_header with non-empty name and value" do
      assert {:ok, [headers: [{"x-api-key", "k1"}]]} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "api_key_header",
                 "header_name" => "x-api-key",
                 "header_value" => "k1"
               })
    end

    test "api_key_query with non-empty name and value" do
      assert {:ok, [params: [{"key", "k1"}]]} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "api_key_query",
                 "param_name" => "key",
                 "param_value" => "k1"
               })
    end
  end

  describe "auth_options/1 — anonymous paths" do
    test "nil returns empty options" do
      assert {:ok, []} = HttpHelpers.auth_options(nil)
    end

    test "empty map returns empty options" do
      assert {:ok, []} = HttpHelpers.auth_options(%{})
    end

    test "auth_type none returns empty options" do
      assert {:ok, []} = HttpHelpers.auth_options(%{"auth_type" => "none"})
    end

    test "auth_type empty string returns empty options" do
      assert {:ok, []} = HttpHelpers.auth_options(%{"auth_type" => ""})
    end

    test "auth_type nil returns empty options" do
      assert {:ok, []} = HttpHelpers.auth_options(%{"auth_type" => nil})
    end
  end

  describe "auth_options/1 — malformed configurations (fail-closed)" do
    test "bearer with empty token" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{"auth_type" => "bearer", "token" => ""})
    end

    test "bearer with nil token" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{"auth_type" => "bearer", "token" => nil})
    end

    test "bearer missing token key" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{"auth_type" => "bearer"})
    end

    test "basic with empty username" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "basic",
                 "username" => "",
                 "password" => "secret"
               })
    end

    test "basic with nil username" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "basic",
                 "username" => nil,
                 "password" => "secret"
               })
    end

    test "basic missing username key" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{"auth_type" => "basic", "password" => "secret"})
    end

    test "api_key_header with empty value" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "api_key_header",
                 "header_name" => "x-api-key",
                 "header_value" => ""
               })
    end

    test "api_key_header missing header_name" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "api_key_header",
                 "header_value" => "k1"
               })
    end

    test "api_key_query with empty param_value" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{
                 "auth_type" => "api_key_query",
                 "param_name" => "key",
                 "param_value" => ""
               })
    end

    test "unrecognized auth_type" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{"auth_type" => "oauth2", "token" => "t"})
    end

    test "non-empty map without auth_type key (incompatible Secret assigned)" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{
                 "access_key_id" => "AKIA...",
                 "secret_access_key" => "abc"
               })
    end

    test "non-empty map with unrelated key but no auth_type" do
      assert {:error, :malformed_auth_config} =
               HttpHelpers.auth_options(%{"other_key" => "value"})
    end
  end
end

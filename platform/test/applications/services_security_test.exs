defmodule Contexla.Platform.Applications.ServicesSecurityTest do
  @moduledoc """
  Regression tests for credential isolation at the Services.request_tool boundary.

  validate_tool_input runs before the BundleRegistry lookup so these tests do not
  require the web-browser tool to be installed in the test environment.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Applications.Services

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.2.0"
  @dummy_actor "00000000-0000-0000-0000-000000000001"
  @dummy_instance "00000000-0000-0000-0000-000000000002"

  describe "request_tool/6 — raw credential rejection" do
    test "rejects input containing a direct auth field" do
      assert {:error, :direct_auth_not_permitted} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "auth" => %{"type" => "bearer", "token" => "xyz"}
                 }
               )
    end

    test "rejects input with an Authorization header" do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "headers" => %{"Authorization" => "Bearer xyz"}
                 }
               )
    end

    test "rejects input with a Proxy-Authorization header" do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "headers" => %{"Proxy-Authorization" => "Basic dXNlcjpwYXNz"}
                 }
               )
    end

    test "rejects input with an X-Api-Key header" do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com", "headers" => %{"X-Api-Key" => "sk-secret"}}
               )
    end

    test "rejects input with an X-Auth-Token header" do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com", "headers" => %{"X-Auth-Token" => "tok-secret"}}
               )
    end

    test "rejects auth header regardless of case" do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "headers" => %{"AUTHORIZATION" => "Bearer xyz"}
                 }
               )
    end

    test "allows input with non-auth custom headers" do
      # Non-auth headers reach BundleRegistry (tool not installed → :not_found).
      # :not_found proves validate_tool_input passed and the registry was reached.
      assert {:error, :not_found} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com", "headers" => %{"X-Custom-Header" => "value"}}
               )
    end

    test "allows input with no headers field" do
      assert {:error, :not_found} =
               Services.request_tool(
                 @dummy_actor,
                 @dummy_instance,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com"}
               )
    end
  end
end

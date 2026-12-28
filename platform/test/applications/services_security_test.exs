defmodule Contexla.Platform.Applications.ServicesSecurityTest do
  @moduledoc """
  Regression tests for credential isolation at the Services.request_tool boundary.

  validate_tool_input runs after verify_actor_context but before the BundleRegistry
  lookup, so these tests require a real actor and instance in the database.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Applications.Services, Repo}

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.2.0"

  defp insert_app_instance(user_id) do
    id = Ecto.UUID.generate()

    Repo.insert_all("application_instances", [
      %{
        id: Ecto.UUID.dump!(id),
        application_id: "com.contexla.test.application",
        application_version: "1.0.0",
        name: "Test Instance #{System.unique_integer()}",
        status: "active",
        config: %{},
        created_by_user_id: Ecto.UUID.dump!(user_id),
        inserted_at: NaiveDateTime.utc_now(:second),
        updated_at: NaiveDateTime.utc_now(:second)
      }
    ])

    id
  end

  describe "request_tool/6 — raw credential rejection" do
    setup do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      %{actor_id: user.id, instance_id: instance_id}
    end

    test "rejects input containing a direct auth field", %{
      actor_id: actor_id,
      instance_id: instance_id
    } do
      assert {:error, :direct_auth_not_permitted} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "auth" => %{"type" => "bearer", "token" => "xyz"}
                 }
               )
    end

    test "rejects input with an Authorization header", %{
      actor_id: actor_id,
      instance_id: instance_id
    } do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "headers" => %{"Authorization" => "Bearer xyz"}
                 }
               )
    end

    test "rejects input with a Proxy-Authorization header", %{
      actor_id: actor_id,
      instance_id: instance_id
    } do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "headers" => %{"Proxy-Authorization" => "Basic dXNlcjpwYXNz"}
                 }
               )
    end

    test "rejects input with an X-Api-Key header", %{actor_id: actor_id, instance_id: instance_id} do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com", "headers" => %{"X-Api-Key" => "sk-secret"}}
               )
    end

    test "rejects input with an X-Auth-Token header", %{
      actor_id: actor_id,
      instance_id: instance_id
    } do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com", "headers" => %{"X-Auth-Token" => "tok-secret"}}
               )
    end

    test "rejects auth header regardless of case", %{actor_id: actor_id, instance_id: instance_id} do
      assert {:error, :raw_auth_headers_not_permitted} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{
                   "url" => "https://example.com",
                   "headers" => %{"AUTHORIZATION" => "Bearer xyz"}
                 }
               )
    end

    test "allows input with non-auth custom headers", %{
      actor_id: actor_id,
      instance_id: instance_id
    } do
      # Non-auth headers reach BundleRegistry (tool not installed → :not_found).
      # :not_found proves validate_tool_input passed and the registry was reached.
      assert {:error, :not_found} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com", "headers" => %{"X-Custom-Header" => "value"}}
               )
    end

    test "allows input with no headers field", %{actor_id: actor_id, instance_id: instance_id} do
      assert {:error, :not_found} =
               Services.request_tool(
                 actor_id,
                 instance_id,
                 @tool_id,
                 @tool_version,
                 %{"url" => "https://example.com"}
               )
    end
  end
end

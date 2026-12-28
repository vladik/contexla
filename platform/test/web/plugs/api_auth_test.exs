defmodule Contexla.Platform.Web.Plugs.ApiAuthTest do
  use Contexla.Platform.Test.Support.ConnCase, async: true

  alias Contexla.Platform.Identity.ApiTokens
  alias Contexla.Platform.Web.Plugs.ApiAuth

  defp build_authed_conn(raw_token) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{raw_token}")
    |> ApiAuth.call([])
  end

  describe "ApiAuth scope enforcement" do
    test "platform-scoped token passes" do
      {:ok, raw, _} = ApiTokens.create("test-platform", scope: "platform")
      conn = build_authed_conn(raw)
      refute conn.halted
      assert conn.assigns[:api_token].scope == "platform"
    end

    test "instance-scoped token passes" do
      instance_id = Ecto.UUID.generate()

      {:ok, raw, _} =
        ApiTokens.create("test-instance", scope: "instance", instance_id: instance_id)

      conn = build_authed_conn(raw)
      refute conn.halted
      assert conn.assigns[:api_token].scope == "instance"
    end

    test "user-scoped token is rejected with 401" do
      {:ok, raw, _} = ApiTokens.create("test-user", scope: "user")
      conn = build_authed_conn(raw)
      assert conn.halted
      assert conn.status == 401
    end

    test "missing Authorization header returns 401" do
      conn = build_conn() |> ApiAuth.call([])
      assert conn.halted
      assert conn.status == 401
    end

    test "invalid token value returns 401" do
      conn = build_authed_conn("ctx_notavalidtoken")
      assert conn.halted
      assert conn.status == 401
    end
  end
end

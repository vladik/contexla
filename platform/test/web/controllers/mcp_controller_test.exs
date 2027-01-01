defmodule Contexla.Platform.Test.Web.McpControllerTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Identity

  setup do
    user = user_fixture()
    {:ok, raw_token, _} = Identity.create_api_token(user, "mcp-test")
    %{user: user, token: raw_token}
  end

  defp post_mcp(conn, token, body) do
    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
    |> post("/api/mcp", body)
  end

  defp rpc(method, params \\ %{}, id \\ 1) do
    %{jsonrpc: "2.0", id: id, method: method, params: params}
  end

  # --- Protocol lifecycle ---

  describe "initialize" do
    test "returns protocol version and capabilities", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("initialize")) |> json_response(200)

      assert response["result"]["protocolVersion"] == "2025-11-25"
      assert is_map(response["result"]["capabilities"]["tools"])
      assert is_map(response["result"]["serverInfo"])
    end

    test "response carries MCP-Protocol-Version header", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("initialize"))
      assert get_resp_header(response, "mcp-protocol-version") == ["2025-11-25"]
    end
  end

  describe "notifications" do
    test "authenticated notification (no id key) returns 202 empty body", %{
      conn: conn,
      token: token
    } do
      notification = %{jsonrpc: "2.0", method: "notifications/initialized", params: %{}}

      response =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> post("/api/mcp", notification)

      assert response.status == 202
      assert response.resp_body == ""
    end

    test "unauthenticated notification returns 401", %{conn: conn} do
      notification = %{jsonrpc: "2.0", method: "notifications/initialized", params: %{}}

      response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/mcp", notification)

      assert response.status == 401
    end

    test "request with explicit id:null is rejected as invalid (null IDs not accepted)", %{
      conn: conn,
      token: token
    } do
      response =
        conn
        |> post_mcp(token, %{jsonrpc: "2.0", id: nil, method: "tools/list"})
        |> json_response(200)

      assert response["error"]["code"] == -32_600
      assert is_nil(response["id"])
    end

    test "request with fractional id is rejected as invalid", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(token, %{jsonrpc: "2.0", id: 1.5, method: "tools/list"})
        |> json_response(200)

      assert response["error"]["code"] == -32_600
    end
  end

  # --- ping ---

  describe "ping" do
    test "returns empty result object", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("ping")) |> json_response(200)
      assert response["result"] == %{}
    end
  end

  # --- GET method ---

  describe "GET /api/mcp" do
    test "returns 405 Method Not Allowed" do
      build_conn()
      |> get("/api/mcp")
      |> response(405)
    end

    test "returns 405 even with Accept: text/event-stream" do
      build_conn()
      |> put_req_header("accept", "text/event-stream")
      |> get("/api/mcp")
      |> response(405)
    end
  end

  # --- Protocol version validation ---

  describe "MCP-Protocol-Version header" do
    test "absent header is permitted (backward compat)", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("tools/list")) |> json_response(200)
      assert is_list(response["result"]["tools"])
    end

    test "supported version header is accepted", %{conn: conn, token: token} do
      response =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> put_req_header("mcp-protocol-version", "2025-11-25")
        |> post("/api/mcp", rpc("tools/list"))
        |> json_response(200)

      assert is_list(response["result"]["tools"])
    end

    test "unsupported version header returns 400", %{conn: conn, token: token} do
      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> put_req_header("mcp-protocol-version", "1999-01-01")
      |> post("/api/mcp", rpc("tools/list"))
      |> response(400)
    end
  end

  # --- tools/list ---

  describe "tools/list" do
    test "returns tool array with required fields", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("tools/list")) |> json_response(200)

      assert is_list(response["result"]["tools"])
      assert length(response["result"]["tools"]) > 0

      tool = hd(response["result"]["tools"])
      assert is_binary(tool["name"])
      assert is_binary(tool["description"])
      assert is_map(tool["inputSchema"])
    end

    test "includes platform built-in contexla__list_instances", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("tools/list")) |> json_response(200)
      names = Enum.map(response["result"]["tools"], & &1["name"])
      assert "contexla__list_instances" in names
    end

    test "tool names use double-underscore alias convention", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("tools/list")) |> json_response(200)

      for tool <- response["result"]["tools"] do
        refute tool["name"] =~ ".", "expected no dots in tool name: #{tool["name"]}"
        refute tool["name"] =~ "/", "expected no slashes in tool name: #{tool["name"]}"
      end
    end

    test "all inputSchemas have type:object", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("tools/list")) |> json_response(200)

      for tool <- response["result"]["tools"] do
        assert tool["inputSchema"]["type"] == "object",
               "#{tool["name"]} inputSchema missing type:object"
      end
    end
  end

  # --- tools/call ---

  describe "tools/call" do
    test "list_instances returns ok content", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(token, rpc("tools/call", %{name: "contexla__list_instances", arguments: %{}}))
        |> json_response(200)

      assert response["result"]["isError"] == false
      assert [%{"type" => "text"}] = response["result"]["content"]
    end

    test "unknown tool returns isError true", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(
          token,
          rpc("tools/call", %{name: "nonexistent__tool", arguments: %{}})
        )
        |> json_response(200)

      assert response["result"]["isError"] == true
    end

    test "missing arguments returns -32602", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(token, rpc("tools/call", %{name: "contexla__list_instances"}))
        |> json_response(200)

      assert response["error"]["code"] == -32_602
    end

    test "non-map arguments returns -32602", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(
          token,
          rpc("tools/call", %{name: "contexla__list_instances", arguments: "bad"})
        )
        |> json_response(200)

      assert response["error"]["code"] == -32_602
    end
  end

  # --- tools/call with approval ---

  describe "tools/call — approval required" do
    setup do
      {:ok, instance} =
        Contexla.Platform.Applications.create_instance(
          Contexla.Platform.Identity.UserContext.for_user(admin_fixture()),
          %{
            "application_id" => "com.contexla.test.application",
            "name" => "MCP Test Instance",
            "config" => %{}
          }
        )

      %{instance: instance}
    end

    test "returns pending_approval content with request_id", %{
      conn: conn,
      token: token,
      instance: instance
    } do
      response =
        conn
        |> post_mcp(
          token,
          rpc("tools/call", %{
            name: "test__approved",
            arguments: %{instance_id: instance.id}
          })
        )
        |> json_response(200)

      assert response["result"]["isError"] == false
      content_text = hd(response["result"]["content"])["text"]
      assert content_text =~ "request_id="
    end

    test "stores api_token_id on the approval request", %{
      conn: conn,
      token: _raw_token,
      instance: instance
    } do
      alias Contexla.Platform.Intelligence.Approvals
      alias Contexla.Platform.Identity.UserContext

      user = user_fixture()
      {:ok, raw, stored_token} = Identity.create_api_token(user, "token-audit-test")

      authed_conn =
        conn
        |> put_req_header("authorization", "Bearer #{raw}")
        |> put_req_header("content-type", "application/json")

      # Use admin instance
      response =
        authed_conn
        |> post(
          "/api/mcp",
          rpc("tools/call", %{
            name: "test__approved",
            arguments: %{instance_id: instance.id}
          })
        )
        |> json_response(200)

      content_text = hd(response["result"]["content"])["text"]
      [_, request_id] = Regex.run(~r/request_id=(\S+)/, content_text)

      ctx = UserContext.for_user(user)
      {:ok, req} = Approvals.get_request(ctx, request_id)
      assert req.api_token_id == stored_token.id
    end

    test "revoking token prevents execution of pending approval", %{
      conn: conn,
      instance: instance,
      user: user
    } do
      alias Contexla.Platform.Intelligence.Approvals
      alias Contexla.Platform.Identity.UserContext

      {:ok, raw, stored_token} = Identity.create_api_token(user, "revoke-test")

      authed_conn =
        conn
        |> put_req_header("authorization", "Bearer #{raw}")
        |> put_req_header("content-type", "application/json")

      response =
        authed_conn
        |> post(
          "/api/mcp",
          rpc("tools/call", %{
            name: "test__approved",
            arguments: %{instance_id: instance.id}
          })
        )
        |> json_response(200)

      content_text = hd(response["result"]["content"])["text"]
      [_, request_id] = Regex.run(~r/request_id=(\S+)/, content_text)

      # Revoke the token
      Identity.revoke_api_token(stored_token.id, user.id)

      # Approve — execution must be blocked
      admin_ctx = Contexla.Platform.Identity.UserContext.for_user(admin_fixture())
      {:ok, resolved} = Approvals.approve(admin_ctx, request_id)

      assert resolved.execution_note == "originating_token_revoked"
      assert is_nil(resolved.run_id)
    end
  end

  # --- Authentication ---

  describe "authentication" do
    test "ctx_ token is accepted", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("tools/list")) |> json_response(200)
      assert response["result"]["tools"]
    end

    test "non-ctx_ bearer token returns 401", %{conn: conn} do
      response = conn |> post_mcp("some-static-key", rpc("tools/list")) |> json_response(401)
      assert response["error"]["code"] == -32_001
    end

    test "missing Authorization header returns 401", %{conn: conn} do
      response =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/mcp", rpc("tools/list"))
        |> json_response(401)

      assert response["error"]["code"] == -32_001
    end

    test "invalid ctx_ token returns 401", %{conn: conn} do
      response =
        conn |> post_mcp("ctx_invalid_token_value", rpc("tools/list")) |> json_response(401)

      assert response["error"]["code"] == -32_001
    end

    test "revoked token is rejected", %{conn: conn, token: raw_token, user: user} do
      tokens = Identity.list_api_tokens(user.id)
      token = Enum.find(tokens, &(&1.name == "mcp-test"))
      Identity.revoke_api_token(token.id, user.id)

      response = conn |> post_mcp(raw_token, rpc("tools/list")) |> json_response(401)
      assert response["error"]["code"] == -32_001
    end

    test "platform-scoped token is rejected", %{conn: conn} do
      alias Contexla.Platform.Identity.ApiTokens
      {:ok, raw, _stored} = ApiTokens.create("platform-mcp-test", scope: "platform")

      response = conn |> post_mcp(raw, rpc("tools/list")) |> json_response(401)
      assert response["error"]["code"] == -32_001
    end

    test "forbidden Origin header returns 403", %{conn: conn, token: token} do
      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> put_req_header("origin", "https://evil.example.com")
      |> post("/api/mcp", rpc("tools/list"))
      |> response(403)
    end

    test "multiple Origin headers return 403", %{conn: conn, token: token} do
      conn =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")

      port =
        :contexla
        |> Application.fetch_env!(Contexla.Platform.Web.Endpoint)
        |> get_in([:http, :port])

      header = {"origin", "http://localhost:#{port}"}
      conn = %{conn | req_headers: [header, header | conn.req_headers]}

      conn
      |> post("/api/mcp", rpc("tools/list"))
      |> response(403)
    end

    test "configured local origin is permitted", %{conn: conn, token: token} do
      # Derive the configured origin the same way the controller does.
      cfg = Application.get_env(:contexla, Contexla.Platform.Web.Endpoint, [])
      port = get_in(cfg, [:http, :port]) || 4000
      origin = "http://localhost:#{port}"

      response =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> put_req_header("origin", origin)
        |> post("/api/mcp", rpc("tools/list"))
        |> json_response(200)

      assert is_list(response["result"]["tools"])
    end

    test "configured https origin is permitted and wrong scheme/port/malformed origins are rejected",
         %{
           conn: conn,
           token: token
         } do
      prev = Application.get_env(:contexla, Contexla.Platform.Web.Endpoint)

      Application.put_env(:contexla, Contexla.Platform.Web.Endpoint,
        url: [scheme: "https", host: "app.example.com", port: 443]
      )

      on_exit(fn -> Application.put_env(:contexla, Contexla.Platform.Web.Endpoint, prev) end)

      for origin <- ["https://app.example.com", "https://app.example.com:443"] do
        response =
          conn
          |> put_req_header("authorization", "Bearer #{token}")
          |> put_req_header("content-type", "application/json")
          |> put_req_header("origin", origin)
          |> post("/api/mcp", rpc("tools/list"))
          |> json_response(200)

        assert is_list(response["result"]["tools"])
      end

      for bad_origin <- [
            "http://app.example.com",
            "https://app.example.com:8443",
            "https://evil.example.com",
            "https://app.example.com/",
            "https://app.example.com/path",
            "https://app.example.com?query=yes",
            "https://app.example.com#fragment",
            "https://user@app.example.com",
            "https://user:pass@app.example.com",
            "not-a-url",
            "https:///missing-host"
          ] do
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/json")
        |> put_req_header("origin", bad_origin)
        |> post("/api/mcp", rpc("tools/list"))
        |> response(403)
      end
    end
  end

  # --- Unknown method ---

  describe "unknown method" do
    test "returns -32601 Method not found", %{conn: conn, token: token} do
      response = conn |> post_mcp(token, rpc("bogus/method")) |> json_response(200)
      assert response["error"]["code"] == -32_601
    end
  end

  # --- Invalid request ---

  describe "invalid JSON-RPC" do
    test "missing jsonrpc version returns -32600", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(token, %{id: 1, method: "tools/list"})
        |> json_response(200)

      assert response["error"]["code"] == -32_600
    end

    test "non-scalar id returns -32600 with null id", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(token, %{jsonrpc: "2.0", id: [1, 2], method: "tools/list"})
        |> json_response(200)

      assert response["error"]["code"] == -32_600
      assert is_nil(response["id"])
    end

    test "params as array returns -32600", %{conn: conn, token: token} do
      response =
        conn
        |> post_mcp(token, %{jsonrpc: "2.0", id: 1, method: "tools/list", params: [1, 2, 3]})
        |> json_response(200)

      assert response["error"]["code"] == -32_600
    end

    test "notification with params array returns 400", %{conn: conn, token: token} do
      notification = %{jsonrpc: "2.0", method: "notifications/initialized", params: [1, 2]}

      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> post("/api/mcp", notification)
      |> response(400)
    end
  end

  # --- tools/call — structured approval response ---

  describe "tools/call — structuredContent" do
    setup do
      {:ok, instance} =
        Contexla.Platform.Applications.create_instance(
          Contexla.Platform.Identity.UserContext.for_user(admin_fixture()),
          %{
            "application_id" => "com.contexla.test.application",
            "name" => "Structured Content Test Instance",
            "config" => %{}
          }
        )

      %{instance: instance}
    end

    test "pending approval response includes structuredContent with request_id", %{
      conn: conn,
      token: token,
      instance: instance
    } do
      response =
        conn
        |> post_mcp(
          token,
          rpc("tools/call", %{name: "test__approved", arguments: %{instance_id: instance.id}})
        )
        |> json_response(200)

      assert response["result"]["isError"] == false
      assert response["result"]["structuredContent"]["status"] == "pending_approval"
      assert is_binary(response["result"]["structuredContent"]["request_id"])
    end
  end
end

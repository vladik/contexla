defmodule Contexla.Platform.Web.McpController do
  @moduledoc """
  MCP (Model Context Protocol) JSON-RPC 2.0 endpoint.

  Exposes Application Operations and Tool packages as discoverable tools for AI agents.
  Requires a personal API token (ctx_ prefix) via the Authorization: Bearer header.

  Supported protocol revision: MCP 2025-11-25 Stateless Streamable HTTP (JSON responses).
  No SSE streaming. No OAuth. No server-side sessions.

  Supported methods:
    initialize  — protocol handshake
    tools/list  — returns all Operations and Tool operations as MCP tool definitions
    tools/call  — invokes an Operation or Tool through the platform boundary

  Tool naming conventions:
    - Application operations:        "{operation_id}"          e.g. "feeder.feed.fetch"
    - Tool package operations:       "{tool_id}/{operation}"   e.g. "com.contexla.tool.html-parser/extract"
    - Platform built-ins:            "contexla.*"              e.g. "contexla.list_instances"
  """

  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Intelligence.Tools
  alias Contexla.Platform.Identity

  def handle(conn, params) do
    if not Map.has_key?(params, "id") do
      # True JSON-RPC notification (id key absent) — spec requires no response,
      # but we still authenticate to prevent unauthenticated message injection.
      case authenticate(conn) do
        {:ok, _ctx, _token_id} -> send_resp(conn, 200, "")
        {:error, :unauthenticated} -> send_resp(conn, 401, "")
      end
    else
      # id present (including null) — treat as a request.
      handle_request(conn, params)
    end
  end

  defp handle_request(conn, params) do
    request_id = params["id"]

    unless valid_jsonrpc_id?(request_id) do
      conn
      |> json(%{
        jsonrpc: "2.0",
        id: nil,
        error: %{code: -32_600, message: "Invalid Request: id must be string, number, or null"}
      })
    else
      with {:ok, ctx, token_id} <- authenticate(conn),
           {:ok, method} <- validate_jsonrpc(params) do
        conn = put_resp_header(conn, "mcp-protocol-version", "2025-11-25")

        case dispatch(ctx, method, params["params"] || %{}, token_id: token_id) do
          {:ok, result} ->
            json(conn, %{jsonrpc: "2.0", id: request_id, result: result})

          {:error, code, message} ->
            json(conn, %{
              jsonrpc: "2.0",
              id: request_id,
              error: %{code: code, message: message}
            })
        end
      else
        {:error, :unauthenticated} ->
          conn
          |> put_status(401)
          |> json(%{
            jsonrpc: "2.0",
            id: request_id,
            error: %{code: -32_001, message: "Authentication required"}
          })

        {:error, :invalid_request} ->
          json(conn, %{
            jsonrpc: "2.0",
            id: request_id,
            error: %{code: -32_600, message: "Invalid Request"}
          })
      end
    end
  end

  defp valid_jsonrpc_id?(id) when is_binary(id), do: true
  defp valid_jsonrpc_id?(id) when is_number(id), do: true
  defp valid_jsonrpc_id?(nil), do: true
  defp valid_jsonrpc_id?(_), do: false

  defp authenticate(conn) do
    with ["Bearer " <> key] <- get_req_header(conn, "authorization"),
         true <- String.starts_with?(key, "ctx_"),
         {:ok, token} <- Identity.verify_api_token(key),
         {:ok, ctx} <- Identity.context_for_api_token(token) do
      {:ok, ctx, token.id}
    else
      _ -> {:error, :unauthenticated}
    end
  end

  defp validate_jsonrpc(%{"jsonrpc" => "2.0", "method" => method}) when is_binary(method),
    do: {:ok, method}

  defp validate_jsonrpc(_), do: {:error, :invalid_request}

  defp dispatch(_ctx, "initialize", _params, _opts) do
    {:ok,
     %{
       protocolVersion: "2025-11-25",
       capabilities: %{tools: %{}},
       serverInfo: %{name: "Contexla Platform", version: "1.0"}
     }}
  end

  defp dispatch(ctx, "tools/list", _params, _opts) do
    tools =
      ctx
      |> Tools.specs()
      |> Enum.map(fn spec ->
        %{name: spec.name, description: spec.description, inputSchema: spec.input_schema}
      end)

    {:ok, %{tools: tools}}
  end

  defp dispatch(ctx, "tools/call", %{"name" => name, "arguments" => args}, opts)
       when is_binary(name) and is_map(args) do
    case Tools.dispatch(ctx, name, args, token_id: opts[:token_id]) do
      {:ok, text} ->
        {:ok, %{content: [%{type: "text", text: text}], isError: false}}

      {:error, text} ->
        {:ok, %{content: [%{type: "text", text: text}], isError: true}}

      {:pending_approval, request_id} ->
        {:ok,
         %{
           content: [
             %{
               type: "text",
               text:
                 "Approval required. A human must review and approve this action before it can proceed. " <>
                   "request_id=#{request_id}"
             }
           ],
           isError: false
         }}
    end
  end

  defp dispatch(_scope, "tools/call", _params, _opts) do
    {:error, -32_602, "Invalid params: name (string) and arguments (object) are required"}
  end

  defp dispatch(_scope, method, _params, _opts) do
    {:error, -32_601, "Method not found: #{method}"}
  end
end

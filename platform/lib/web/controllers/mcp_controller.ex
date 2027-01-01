defmodule Contexla.Platform.Web.McpController do
  @moduledoc """
  MCP (Model Context Protocol) JSON-RPC 2.0 endpoint.

  Exposes Application Operations and Tool packages as discoverable tools for AI agents.
  Requires a personal API token (ctx_ prefix, user-scoped) via Authorization: Bearer header.

  Supported protocol revision: MCP 2025-11-25 Stateless Streamable HTTP (JSON responses).
  No SSE streaming. No OAuth. No server-side sessions.

  Supported methods:
    initialize  — protocol handshake
    ping        — liveness check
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

  # Rejects browsers that shouldn't be talking to this endpoint.
  @allowed_origin_hosts ["localhost", "127.0.0.1", "[::1]"]

  def get(conn, _params) do
    send_resp(conn, 405, "")
  end

  def handle(conn, params) do
    with :ok <- validate_origin(conn) do
      if not Map.has_key?(params, "id") do
        # True JSON-RPC notification (id key absent) — spec requires no response body.
        # Authenticate to prevent unauthenticated message injection. Return 202 per spec.
        case authenticate(conn) do
          {:ok, _ctx, _token_id} -> send_resp(conn, 202, "")
          {:error, :unauthenticated} -> send_resp(conn, 401, "")
        end
      else
        handle_request(conn, params)
      end
    else
      {:error, :forbidden_origin} -> send_resp(conn, 403, "")
    end
  end

  defp handle_request(conn, params) do
    request_id = params["id"]

    unless valid_jsonrpc_id?(request_id) do
      conn
      |> json(%{
        jsonrpc: "2.0",
        id: nil,
        error: %{code: -32_600, message: "Invalid Request: id must be a string or integer"}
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

  # Null and fractional numbers are rejected — only string or integer IDs are valid.
  defp valid_jsonrpc_id?(id) when is_binary(id), do: true
  defp valid_jsonrpc_id?(id) when is_integer(id), do: true
  defp valid_jsonrpc_id?(_), do: false

  defp authenticate(conn) do
    with ["Bearer " <> key] <- get_req_header(conn, "authorization"),
         true <- String.starts_with?(key, "ctx_"),
         {:ok, token} <- Identity.verify_api_token(key),
         true <- String.starts_with?(token.scope, "user:"),
         {:ok, ctx} <- Identity.context_for_api_token(token) do
      {:ok, ctx, token.id}
    else
      _ -> {:error, :unauthenticated}
    end
  end

  defp validate_origin(conn) do
    case get_req_header(conn, "origin") do
      [] ->
        :ok

      [origin] ->
        host = allowed_host()

        if allowed_origin?(origin, host),
          do: :ok,
          else: {:error, :forbidden_origin}
    end
  end

  defp allowed_origin?(origin, configured_host) do
    case URI.parse(origin) do
      %URI{host: h} when is_binary(h) ->
        h == configured_host or h in @allowed_origin_hosts

      _ ->
        false
    end
  end

  defp allowed_host do
    Application.get_env(:contexla_platform_web, Contexla.Platform.Web.Endpoint, [])
    |> get_in([:url, :host])
    |> case do
      nil -> System.get_env("PHX_HOST", "localhost")
      host -> host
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

  defp dispatch(_ctx, "ping", _params, _opts) do
    {:ok, %{}}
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

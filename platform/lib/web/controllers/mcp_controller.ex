defmodule Contexla.Platform.Web.McpController do
  @moduledoc """
  MCP (Model Context Protocol) JSON-RPC 2.0 endpoint.

  Exposes Application Operations and Tool packages as discoverable tools for AI agents.
  Requires CONTEXLA_MCP_API_KEY environment variable to be set.

  Supported methods:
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
  alias Contexla.Platform.Identity.UserContext

  def handle(conn, params) do
    # JSON-RPC notifications have no "id" — spec requires no response.
    if is_nil(params["id"]) do
      send_resp(conn, 200, "")
    else
      handle_request(conn, params)
    end
  end

  defp handle_request(conn, params) do
    request_id = params["id"]

    with {:ok, ctx} <- authenticate(conn),
         {:ok, method} <- validate_jsonrpc(params) do
      case dispatch(ctx, method, params["params"] || %{}) do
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

  defp authenticate(conn) do
    with ["Bearer " <> key] <- get_req_header(conn, "authorization") do
      authenticate_key(conn, key)
    else
      _ -> {:error, :unauthenticated}
    end
  end

  defp authenticate_key(_conn, key) do
    configured_key = Application.get_env(:contexla, :mcp_api_key)

    cond do
      not is_nil(configured_key) and Plug.Crypto.secure_compare(key, configured_key) ->
        case Identity.get_first_admin() do
          nil -> {:error, :unauthenticated}
          user -> {:ok, UserContext.for_user(user)}
        end

      String.starts_with?(key, "ctx_") ->
        case Identity.verify_api_token(key) do
          {:ok, token} -> Identity.context_for_api_token(token)
          {:error, _} -> {:error, :unauthenticated}
        end

      true ->
        {:error, :unauthenticated}
    end
  end

  defp validate_jsonrpc(%{"jsonrpc" => "2.0", "method" => method}) when is_binary(method),
    do: {:ok, method}

  defp validate_jsonrpc(_), do: {:error, :invalid_request}

  defp dispatch(_ctx, "initialize", _params) do
    {:ok,
     %{
       protocolVersion: "2025-11-25",
       capabilities: %{tools: %{}},
       serverInfo: %{name: "Contexla Platform", version: "1.0"}
     }}
  end

  defp dispatch(ctx, "tools/list", _params) do
    tools =
      ctx
      |> Tools.specs()
      |> Enum.map(fn spec ->
        %{name: spec.name, description: spec.description, inputSchema: spec.input_schema}
      end)

    {:ok, %{tools: tools}}
  end

  defp dispatch(ctx, "tools/call", %{"name" => name, "arguments" => args})
       when is_binary(name) do
    case Tools.dispatch(ctx, name, args) do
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

  defp dispatch(_scope, "tools/call", _params) do
    {:error, -32_602, "Invalid params: name and arguments are required"}
  end

  defp dispatch(_scope, method, _params) do
    {:error, -32_601, "Method not found: #{method}"}
  end
end

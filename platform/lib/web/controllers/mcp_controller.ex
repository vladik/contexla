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

  import Ecto.Query, only: [from: 2]

  alias Contexla.Platform.{Repo}
  alias Contexla.Platform.Intelligence.Tools
  alias Contexla.Platform.Identity
  alias Contexla.Platform.Identity.{UserContext, User}

  def handle(conn, params) do
    request_id = params["id"]

    with {:ok, scope} <- authenticate(conn),
         {:ok, method} <- validate_jsonrpc(params) do
      case dispatch(scope, method, params["params"] || %{}) do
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
        user = Repo.one(from u in User, where: u.role == :admin, limit: 1)
        if user, do: {:ok, UserContext.for_user(user)}, else: {:error, :unauthenticated}

      String.starts_with?(key, "ctx_") ->
        case Identity.verify_api_token(key) do
          {:ok, user} -> {:ok, UserContext.for_user(user)}
          {:error, _} -> {:error, :unauthenticated}
        end

      true ->
        {:error, :unauthenticated}
    end
  end

  defp validate_jsonrpc(%{"jsonrpc" => "2.0", "method" => method}) when is_binary(method),
    do: {:ok, method}

  defp validate_jsonrpc(_), do: {:error, :invalid_request}

  defp dispatch(scope, "tools/list", _params) do
    tools =
      scope
      |> Tools.specs()
      |> Enum.map(fn spec ->
        %{name: spec.name, description: spec.description, inputSchema: spec.input_schema}
      end)

    {:ok, %{tools: tools}}
  end

  defp dispatch(scope, "tools/call", %{"name" => name, "arguments" => args})
       when is_binary(name) do
    case Tools.dispatch(scope, name, args) do
      {:ok, text} ->
        {:ok, %{content: [%{type: "text", text: text}], isError: false}}

      {:error, text} ->
        {:ok, %{content: [%{type: "text", text: text}], isError: true}}
    end
  end

  defp dispatch(_scope, "tools/call", _params) do
    {:error, -32_602, "Invalid params: name and arguments are required"}
  end

  defp dispatch(_scope, method, _params) do
    {:error, -32_601, "Method not found: #{method}"}
  end
end

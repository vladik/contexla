defmodule Contexla.Platform.Web.Plugs.ApiAuth do
  @moduledoc false

  import Plug.Conn

  alias Contexla.Platform.Identity.ApiTokens

  def init(opts), do: opts

  @supported_scopes ["platform", "instance"]

  def call(conn, _opts) do
    with ["Bearer " <> raw_token] <- get_req_header(conn, "authorization"),
         {:ok, token} <- ApiTokens.verify(raw_token),
         true <- token.scope in @supported_scopes do
      assign(conn, :api_token, token)
    else
      _ ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(401, ~s({"error":"unauthorized"}))
        |> halt()
    end
  end
end

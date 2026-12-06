defmodule Contexla.Platform.Web.Plugs.CacheBodyReader do
  @moduledoc """
  Caches the raw request body in `conn.assigns[:raw_body]` before `Plug.Parsers`
  consumes it. Required for webhook HMAC signature verification, where the connector
  must compute a digest over the exact bytes that were received.

  Configured via the `body_reader:` option on `Plug.Parsers` in the endpoint.
  """

  @spec read_body(Plug.Conn.t(), keyword()) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_body(conn, opts) do
    case Plug.Conn.read_body(conn, opts) do
      {:ok, body, conn} ->
        conn = update_in(conn.assigns[:raw_body], &((&1 || "") <> body))
        {:ok, body, conn}

      {:more, partial, conn} ->
        conn = update_in(conn.assigns[:raw_body], &((&1 || "") <> partial))
        {:more, partial, conn}

      error ->
        error
    end
  end
end

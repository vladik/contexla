defmodule Contexla.Platform.Web.WebhookController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Gateway

  @doc """
  Receives an inbound webhook for a connection.

  The URL is `POST /webhooks/:connection_id`. External services should be
  configured with the full URL, e.g. `https://app.example.com/webhooks/<id>`.

  The raw request body is preserved in `conn.assigns[:raw_body]` by the
  `CacheBodyReader` plug so the connector's `validate_webhook/2` can verify
  HMAC signatures against the exact received bytes.
  """
  def receive(conn, %{"connection_id" => connection_id}) do
    with {:ok, connection} <- Connections.fetch_connection(connection_id) do
      request = %{
        headers: conn.req_headers,
        body: conn.assigns[:raw_body] || "",
        params: conn.query_params
      }

      case Gateway.receive_webhook(request, connection) do
        :ok -> send_resp(conn, 200, "")
        {:error, _} -> send_resp(conn, 400, "")
      end
    else
      {:error, :not_found} -> send_resp(conn, 404, "")
    end
  end
end

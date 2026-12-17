defmodule Contexla.Platform.Web.WebhookController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.Connections
  alias Contexla.Platform.Connections.Gateway
  alias Contexla.Platform.Connections.WebhookSubscriptions
  alias Contexla.Platform.Connections.WebhookSubscriptions.DispatchWorker

  @doc """
  Receives an inbound webhook for a connection.

  Validates the signature (if the connector implements validate_webhook/2),
  records a connection_event row, then enqueues one Oban job per enabled
  WebhookSubscription. The HTTP response is sent before any operation runs.
  """
  def receive(conn, %{"connection_id" => connection_id}) do
    with {:ok, connection} <- Connections.fetch_connection(connection_id) do
      request = %{
        headers: conn.req_headers,
        body: conn.assigns[:raw_body] || "",
        params: conn.query_params
      }

      case Gateway.receive_webhook(request, connection) do
        :ok ->
          dispatch_subscriptions(connection.id, request)
          send_resp(conn, 200, "")

        {:error, _} ->
          send_resp(conn, 400, "")
      end
    else
      {:error, :not_found} -> send_resp(conn, 404, "")
    end
  end

  defp dispatch_subscriptions(connection_id, request) do
    input = build_webhook_input(request)

    connection_id
    |> WebhookSubscriptions.list_for_connection()
    |> Enum.each(fn sub ->
      DispatchWorker.new(%{
        "application_instance_id" => sub.application_instance_id,
        "operation_id" => sub.operation_id,
        "input" => input,
        "notification_group_id" => sub.notification_group_id
      })
      |> Queue.enqueue()
    end)
  end

  defp build_webhook_input(%{body: body, headers: headers, params: params}) do
    parsed_body =
      case Jason.decode(body) do
        {:ok, map} when is_map(map) -> map
        {:ok, list} when is_list(list) -> %{"items" => list}
        _ -> %{"raw" => body}
      end

    %{
      "body" => parsed_body,
      "headers" => Map.new(headers),
      "params" => params
    }
  end
end

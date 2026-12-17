defmodule Contexla.Platform.Notifications.DeliveryWorker do
  use Contexla.Platform.Background.Worker, queue: :default, max_attempts: 3

  alias Contexla.Platform.Notifications.Recipient
  alias Contexla.Platform.Repo

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{
          "recipient_id" => recipient_id,
          "subject" => subject,
          "body" => body,
          "metadata" => metadata
        }
      }) do
    case Repo.get(Recipient, recipient_id) do
      nil ->
        :ok

      %Recipient{channel: "webhook_url", address: url, verified_at: verified_at}
      when not is_nil(verified_at) ->
        payload = Jason.encode!(%{subject: subject, body: body, metadata: metadata})

        case Finch.build(:post, url, [{"content-type", "application/json"}], payload)
             |> Finch.request(Contexla.Platform.Finch) do
          {:ok, %{status: status}} when status in 200..299 -> :ok
          {:ok, %{status: status}} -> {:error, "HTTP #{status}"}
          {:error, reason} -> {:error, inspect(reason)}
        end

      _ ->
        :ok
    end
  end
end

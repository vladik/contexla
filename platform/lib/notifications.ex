defmodule Contexla.Platform.Notifications do
  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.Mailer
  alias Contexla.Platform.System
  alias Contexla.Platform.Notifications.{DeliveryWorker, Group, Groups, Recipient, Recipients}

  @doc "Returns all notification groups."
  def list_groups, do: Groups.list_all()

  @doc "Returns `[{name, id}]` suitable for form select options."
  def list_for_select, do: Groups.list_for_select()

  def create_group(attrs), do: Groups.insert(attrs)

  def update_group(%Group{} = group, attrs), do: Groups.update(group, attrs)

  def delete_group(%Group{} = group), do: Groups.delete(group)

  def get_group!(id), do: Groups.get!(id)

  def fetch_group(id), do: Groups.get(id)

  @doc "Lists recipients for a group, ordered by insertion."
  def list_recipients(group_id), do: Recipients.list_for_group(group_id)

  @doc """
  Adds a recipient to a group.

  For `channel: "email"`, inserts with a verification token and sends a
  confirmation email. For `channel: "webhook_url"`, inserts as pre-verified.
  """
  def add_recipient(group_id, attrs) do
    channel = Map.get(attrs, "channel", Map.get(attrs, :channel))

    attrs =
      if channel == "email" do
        token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)
        Map.merge(attrs, %{"group_id" => group_id, "verification_token" => token})
      else
        now = DateTime.utc_now(:second)
        Map.merge(attrs, %{"group_id" => group_id, "verified_at" => now})
      end

    with {:ok, recipient} <- Recipients.insert(attrs) do
      if channel == "email" do
        send_verification_email(recipient)
      end

      {:ok, recipient}
    end
  end

  def remove_recipient(id, group_id) do
    case Recipients.get_by_id_and_group(id, group_id) do
      nil -> {:error, :not_found}
      recipient -> Recipients.delete(recipient)
    end
  end

  @doc "Verifies a recipient by token. Clears the token on success."
  def verify_recipient(token) when is_binary(token) do
    case Recipients.get_by_verification_token(token) do
      nil ->
        {:error, :invalid_token}

      recipient ->
        Recipients.update(recipient, %{
          verified_at: DateTime.utc_now(:second),
          verification_token: nil
        })
    end
  end

  @doc """
  Sends a notification to all verified recipients in a group.

  Email recipients receive a Swoosh email. Webhook URL recipients are dispatched
  via `DeliveryWorker`.
  """
  def notify(nil, _subject, _body, _metadata), do: :ok

  def notify(group_id, subject, body, metadata) when is_binary(group_id) do
    recipients = Recipients.list_verified_for_group(group_id)

    Enum.each(recipients, fn recipient ->
      case recipient.channel do
        "email" -> deliver_email(recipient.address, subject, body)
        "webhook_url" -> enqueue_webhook_delivery(recipient, subject, body, metadata)
      end
    end)

    :ok
  end

  defp deliver_email(address, subject, body) do
    email =
      Swoosh.Email.new()
      |> Swoosh.Email.to(address)
      |> Swoosh.Email.from({"Contexla", from_address()})
      |> Swoosh.Email.subject(subject)
      |> Swoosh.Email.text_body(body)

    Mailer.deliver(email)
  end

  defp enqueue_webhook_delivery(recipient, subject, body, metadata) do
    DeliveryWorker.new(%{
      recipient_id: recipient.id,
      subject: subject,
      body: body,
      metadata: metadata || %{}
    })
    |> Queue.enqueue()
  end

  defp from_address do
    System.get_setting("notification_from_email") || "noreply@example.com"
  end

  defp send_verification_email(recipient) do
    token = recipient.verification_token
    url = Contexla.Platform.Web.Endpoint.url() <> "/notifications/verify/#{token}"

    email =
      Swoosh.Email.new()
      |> Swoosh.Email.to(recipient.address)
      |> Swoosh.Email.from({"Contexla", from_address()})
      |> Swoosh.Email.subject("Confirm your notification subscription")
      |> Swoosh.Email.text_body("""

      You have been added to a Contexla notification group.

      To confirm your email address and start receiving notifications, click:

      #{url}

      If you did not expect this, you can safely ignore this email.
      """)

    Mailer.deliver(email)
  end
end

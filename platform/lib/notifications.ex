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

  @doc "Adds a recipient to a group. Active immediately — no verification required."
  def add_recipient(group_id, attrs) do
    attrs = Map.put(attrs, "group_id", group_id)
    Recipients.insert(attrs)
  end

  def remove_recipient(id, group_id) do
    case Recipients.get_by_id_and_group(id, group_id) do
      nil -> {:error, :not_found}
      recipient -> Recipients.delete(recipient)
    end
  end

  @doc "Sends a notification to all recipients in a group."
  def notify(nil, _subject, _body, _metadata), do: :ok

  def notify(group_id, subject, body, metadata) when is_binary(group_id) do
    recipients = Recipients.list_for_group(group_id)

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
end

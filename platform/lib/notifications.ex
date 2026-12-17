defmodule Contexla.Platform.Notifications do
  import Ecto.Query

  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.{Mailer, PlatformSettings}
  alias Contexla.Platform.Notifications.{DeliveryWorker, Group, Recipient}
  alias Contexla.Platform.Repo

  @doc "Returns all notification groups."
  def list_groups do
    Group
    |> order_by([g], asc: g.name)
    |> Repo.all()
  end

  @doc "Returns `[{name, id}]` suitable for form select options."
  def list_for_select do
    Group
    |> order_by([g], asc: g.name)
    |> select([g], {g.name, g.id})
    |> Repo.all()
  end

  def create_group(attrs) do
    %Group{} |> Group.changeset(attrs) |> Repo.insert()
  end

  def update_group(%Group{} = group, attrs) do
    group |> Group.changeset(attrs) |> Repo.update()
  end

  def delete_group(%Group{} = group) do
    Repo.delete(group)
  end

  def get_group!(id) do
    Repo.get!(Group, id)
  end

  def fetch_group(id) do
    case Repo.get(Group, id) do
      nil -> {:error, :not_found}
      group -> {:ok, group}
    end
  end

  @doc "Lists recipients for a group, ordered by insertion."
  def list_recipients(group_id) do
    Recipient
    |> where([r], r.group_id == ^group_id)
    |> order_by([r], asc: r.inserted_at)
    |> Repo.all()
  end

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

    changeset = %Recipient{} |> Recipient.changeset(attrs)

    with {:ok, recipient} <- Repo.insert(changeset) do
      if channel == "email" do
        send_verification_email(recipient)
      end

      {:ok, recipient}
    end
  end

  def remove_recipient(id, group_id) do
    case Repo.get_by(Recipient, id: id, group_id: group_id) do
      nil -> {:error, :not_found}
      recipient -> Repo.delete(recipient)
    end
  end

  @doc "Verifies a recipient by token. Clears the token on success."
  def verify_recipient(token) when is_binary(token) do
    case Repo.get_by(Recipient, verification_token: token) do
      nil ->
        {:error, :invalid_token}

      recipient ->
        recipient
        |> Recipient.changeset(%{
          verified_at: DateTime.utc_now(:second),
          verification_token: nil
        })
        |> Repo.update()
    end
  end

  @doc """
  Sends a notification to all verified recipients in a group.

  Email recipients receive a Swoosh email. Webhook URL recipients are dispatched
  via `DeliveryWorker`.
  """
  def notify(nil, _subject, _body, _metadata), do: :ok

  def notify(group_id, subject, body, metadata) when is_binary(group_id) do
    recipients =
      Recipient
      |> where([r], r.group_id == ^group_id and not is_nil(r.verified_at))
      |> Repo.all()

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
    PlatformSettings.get("notification_from_email") || "noreply@example.com"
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

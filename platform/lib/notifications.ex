defmodule Contexla.Platform.Notifications do
  alias Contexla.Platform.Background.Queue
  alias Contexla.Platform.Notifications.{DeliveryWorker, Group, Groups, Recipients}

  @doc "Returns all notification groups."
  def list_groups, do: Groups.list_all()

  @doc "Returns `[{name, id}]` suitable for form select options."
  def list_for_select, do: Groups.list_for_select()

  def create_group(attrs), do: Groups.insert(attrs)

  def update_group(%Group{} = group, attrs), do: Groups.update(group, attrs)

  def delete_group(%Group{} = group), do: Groups.delete(group)

  def fetch_group(id), do: Groups.get(id)

  @doc "Lists recipients for a group, ordered by insertion."
  def list_recipients(group_id), do: Recipients.list_for_group(group_id)

  @doc """
  Adds a recipient to a group. Active immediately — no verification required.

  For `webhook_url` recipients, generates a per-recipient signing secret and
  returns `{:ok, raw_secret, recipient}` where `raw_secret` is a hex string
  shown to the user exactly once. For all other channels returns `{:ok, nil, recipient}`.
  """
  def add_recipient(group_id, %{"channel" => "webhook_url"} = attrs) do
    raw_bytes = :crypto.strong_rand_bytes(32)
    raw_secret = Base.encode16(raw_bytes, case: :lower)
    prefix = String.slice(raw_secret, 0, 8)

    attrs =
      Map.merge(attrs, %{
        "group_id" => group_id,
        "signing_secret" => %{"secret" => raw_secret},
        "signing_prefix" => prefix
      })

    case Recipients.insert(attrs) do
      {:ok, recipient} -> {:ok, raw_secret, recipient}
      {:error, reason} -> {:error, reason}
    end
  end

  def add_recipient(group_id, attrs) do
    case Recipients.insert(Map.put(attrs, "group_id", group_id)) do
      {:ok, recipient} -> {:ok, nil, recipient}
      {:error, reason} -> {:error, reason}
    end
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
      enqueue(recipient, subject, body, metadata)
    end)

    :ok
  end

  defp enqueue(recipient, subject, body, metadata) do
    DeliveryWorker.new(%{
      recipient_id: recipient.id,
      subject: subject,
      body: body,
      metadata: metadata || %{}
    })
    |> Queue.enqueue()
  end
end

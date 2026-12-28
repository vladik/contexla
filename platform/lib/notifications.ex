defmodule Contexla.Platform.Notifications do
  alias Contexla.Platform.{Repo, Secrets}
  alias Contexla.Platform.Execution.Queue
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Notifications.{DeliveryWorker, Group, Groups, Recipients}

  @doc "Returns all notification groups."
  def list_groups, do: Groups.list_all()

  @doc "Returns `[{name, id}]` suitable for form select options."
  def list_for_select, do: Groups.list_for_select()

  def create_group(attrs), do: Groups.insert(attrs)

  def update_group(%Group{} = group, attrs), do: Groups.update(group, attrs)

  def delete_group(%Group{} = group) do
    recipients = Recipients.list_for_group(group.id)

    Repo.transaction(fn ->
      Enum.each(recipients, fn recipient ->
        case Secrets.unassign_resource("notification_recipient", recipient.id) do
          :ok -> :ok
          {:error, reason} -> Repo.rollback({:secrets_cleanup_failed, reason})
        end
      end)

      case Groups.delete(group) do
        {:ok, deleted} -> deleted
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
    |> case do
      {:ok, deleted} -> {:ok, deleted}
      {:error, {:secrets_cleanup_failed, reason}} -> {:error, reason}
      {:error, _} = err -> err
    end
  end

  def fetch_group(id), do: Groups.get(id)

  @doc "Lists recipients for a group, ordered by insertion."
  def list_recipients(group_id), do: Recipients.list_for_group(group_id)

  @doc """
  Adds a recipient to a group. Active immediately — no verification required.

  For `webhook_url` recipients, generates a per-recipient signing secret, stores it
  in the Secrets domain, and returns `{:ok, raw_secret, recipient}` where `raw_secret`
  is a hex string shown to the user exactly once. For all other channels returns
  `{:ok, nil, recipient}`.
  """
  def add_recipient(%UserContext{} = ctx, group_id, %{"channel" => "webhook_url"} = attrs) do
    raw_bytes = :crypto.strong_rand_bytes(32)
    raw_secret = Base.encode16(raw_bytes, case: :lower)
    prefix = String.slice(raw_secret, 0, 8)
    url = attrs["address"]

    # Store a non-routable placeholder in the address column: the real URL may
    # contain embedded tokens and is stored exclusively in Secrets. The delivery
    # worker reads only from Secrets; the column value is never used at delivery
    # time. The column will be dropped in Phase 6 schema cleanup.
    recipient_attrs =
      attrs
      |> Map.put("address", "https://secured.local/#{prefix}")
      |> Map.merge(%{"group_id" => group_id, "signing_prefix" => prefix})

    result =
      Repo.transaction(fn ->
        recipient =
          case Recipients.insert(recipient_attrs) do
            {:ok, r} -> r
            {:error, cs} -> Repo.rollback({:recipient_insert_failed, cs})
          end

        signing_meta =
          case Secrets.create(ctx, %{name: "notif-recipient-#{recipient.id}-signing"}, %{
                 "secret" => raw_secret
               }) do
            {:ok, m} -> m
            {:error, reason} -> Repo.rollback({:signing_create_failed, reason})
          end

        case Secrets.assign(
               ctx,
               signing_meta.id,
               "notification_recipient",
               recipient.id,
               "signing_secret"
             ) do
          {:ok, _} -> :ok
          {:error, reason} -> Repo.rollback({:signing_assign_failed, reason})
        end

        if is_binary(url) and url != "" do
          url_meta =
            case Secrets.create(ctx, %{name: "notif-recipient-#{recipient.id}-address"}, %{
                   "url" => url
                 }) do
              {:ok, m} -> m
              {:error, reason} -> Repo.rollback({:address_create_failed, reason})
            end

          case Secrets.assign(ctx, url_meta.id, "notification_recipient", recipient.id, "address") do
            {:ok, _} -> :ok
            {:error, reason} -> Repo.rollback({:address_assign_failed, reason})
          end
        end

        {raw_secret, recipient}
      end)

    case result do
      {:ok, {raw_secret, recipient}} -> {:ok, raw_secret, recipient}
      {:error, {:recipient_insert_failed, cs}} -> {:error, cs}
      {:error, _} = err -> err
    end
  end

  def add_recipient(%UserContext{} = _ctx, group_id, attrs) do
    case Recipients.insert(Map.put(attrs, "group_id", group_id)) do
      {:ok, recipient} -> {:ok, nil, recipient}
      {:error, reason} -> {:error, reason}
    end
  end

  def remove_recipient(id, group_id) do
    case Recipients.get_by_id_and_group(id, group_id) do
      nil ->
        {:error, :not_found}

      recipient ->
        Repo.transaction(fn ->
          case Recipients.delete(recipient) do
            {:ok, deleted} ->
              case Secrets.unassign_resource("notification_recipient", id) do
                :ok -> deleted
                {:error, reason} -> Repo.rollback({:secrets_cleanup_failed, reason})
              end

            {:error, cs} ->
              Repo.rollback(cs)
          end
        end)
        |> case do
          {:ok, deleted} -> {:ok, deleted}
          {:error, {:secrets_cleanup_failed, reason}} -> {:error, reason}
          {:error, _} = err -> err
        end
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

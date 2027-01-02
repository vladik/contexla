defmodule Contexla.Platform.Notifications do
  import Ecto.Query
  alias Contexla.Applications.Sdk.Notification
  alias Contexla.Platform.{AuditLog, Identity, Repo, Secrets}
  alias Contexla.Platform.Identity.UserContext

  alias Contexla.Platform.Notifications.{
    Configuration,
    Dispatch,
    Group,
    Groups,
    Recipients,
    Source,
    History,
    Intake,
    Routing
  }

  defdelegate list_policies(context), to: Configuration
  defdelegate save_policy(context, id, attrs), to: Configuration
  defdelegate delete_policy(context, id), to: Configuration

  def platform_assignment(context, source) do
    with {:ok, _actor, identity} <- Source.platform(context, source),
         do: Configuration.assignment(identity)
  end

  def put_platform_assignment(context, source, attrs) do
    with {:ok, actor, identity} <- Source.platform(context, source),
         do: Configuration.put_assignment(actor, identity, attrs)
  end

  def notification_assignment(instance, source) do
    with {:ok, _actor, identity} <- Source.application(instance, source, :read),
         do: Configuration.assignment(identity)
  end

  def put_notification_assignment(instance, source, attrs) do
    with {:ok, actor, identity} <- Source.application(instance, source, :configure),
         do: Configuration.put_assignment(actor, identity, attrs)
  end

  def deactivate_notification_resource(instance, source) do
    with {:ok, actor, identity} <- Source.application(instance, source, :deactivate),
         do: Configuration.lifecycle(actor, identity, :inactive)
  end

  def reactivate_notification_resource(instance, source) do
    with {:ok, actor, identity} <- Source.application(instance, source, :reactivate),
         do: Configuration.lifecycle(actor, identity, :active)
  end

  def retire_notification_resource(instance, source) do
    with {:ok, actor, identity} <- Source.application(instance, source, :retire),
         do: Configuration.lifecycle(actor, identity, :retired)
  end

  def capture_notification_routing(instance, source) do
    with {:ok, _, identity} <- Source.application(instance, source, :report),
         do: Routing.capture(identity)
  end

  defdelegate list_history(context, filters), to: History, as: :list
  defdelegate get_history(context, id), to: History, as: :get
  defdelegate list_deliveries(context, event_id, opts \\ []), to: History
  defdelegate list_attempts(context, delivery_id, opts \\ []), to: History

  def redeliver(%UserContext{} = context, id) do
    with {:ok, actor} <- admin(context),
         {:ok, uuid} <- Ecto.UUID.cast(id),
         do: Dispatch.redeliver(actor, uuid, Configuration.database_now())
  end

  def test_group(%UserContext{} = context, group_id, request_id) do
    with {:ok, actor} <- admin(context),
         {:ok, uuid} <- Ecto.UUID.cast(request_id) do
      Repo.transact(fn ->
        with {:ok, result} <-
               Intake.routed(
                 :test,
                 group_id,
                 %{
                   subject: "Contexla notification test",
                   body: "This is a test of the configured Notification Group.",
                   metadata: %{}
                 },
                 uuid,
                 %{actor_id: actor.user.id}
               ),
             {:ok, _} <-
               record_mutation(actor, "notification_group.test", "notification_group", group_id) do
          {:ok, result}
        end
      end)
    end
  end

  @doc "Accepts a declared producer Event into durable processing."
  def publish_notification_event(instance, source, event) do
    with :ok <- Notification.validate_event(event),
         {:ok, _, identity} <- Source.application(instance, source, :report) do
      case get_in(identity.capabilities, ["event_types", event.type]) do
        nil ->
          {:error, :unsupported_event_type}

        class ->
          if class == Atom.to_string(event.classification),
            do: Intake.submit(identity, :event, event),
            else: {:error, :event_classification_mismatch}
      end
    end
  end

  def report_notification_condition(instance, source, report) do
    with :ok <- Notification.validate_condition(report),
         {:ok, _, identity} <- Source.application(instance, source, :report) do
      cond do
        not identity.capabilities["conditions"] ->
          {:error, :unsupported_condition}

        identity.capabilities["freshness"] == "periodic" and identity.capabilities["reminders"] and
          report.status == :active and is_nil(report[:valid_until]) ->
          {:error, :condition_freshness_required}

        true ->
          Intake.submit(identity, :report, report)
      end
    end
  end

  @doc "Returns all notification groups."
  def list_groups, do: Groups.list_all()

  @doc "Returns `[{name, id}]` suitable for form select options."
  def list_for_select, do: Groups.list_for_select()

  def create_group(%UserContext{} = ctx, attrs),
    do:
      manage(ctx, "notification_group.created", "notification_group", fn ->
        Groups.insert(attrs)
      end)

  def update_group(%UserContext{} = ctx, %Group{} = group, attrs),
    do:
      manage(ctx, "notification_group.updated", "notification_group", fn ->
        Groups.update(group, attrs)
      end)

  def delete_group(%UserContext{} = ctx, %Group{} = group),
    do:
      manage(ctx, "notification_group.deleted", "notification_group", fn ->
        delete_group_with_secrets(ctx, group)
      end)

  defp delete_group_with_secrets(ctx, group) do
    Repo.transaction(fn ->
      case Repo.one(from g in Group, where: g.id == ^group.id, lock: "FOR UPDATE") do
        nil -> Repo.rollback(:not_found)
        _ -> :ok
      end

      case Configuration.detach_group(ctx, group.id) do
        :ok -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end

      recipients = Recipients.list_for_group(group.id)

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

  @doc "Lists group destinations for a currently authorized administrator."
  def list_recipients(%UserContext{} = ctx, group_id) do
    with {:ok, _} <- admin(ctx), {:ok, uuid} <- Ecto.UUID.cast(group_id) do
      Recipients.list_for_group(uuid)
    else
      _ -> []
    end
  end

  @doc """
  Adds a recipient to a group. Active immediately — no verification required.

  For `webhook_url` recipients, generates a per-recipient signing secret, stores it
  in the Secrets domain, and returns `{:ok, raw_secret, recipient}` where `raw_secret`
  is a hex string shown to the user exactly once. For all other channels returns
  `{:ok, nil, recipient}`.
  """
  def add_recipient(%UserContext{} = ctx, group_id, attrs) do
    with {:ok, actor} <- admin(ctx) do
      case Repo.transact(fn ->
             with {:ok, secret, recipient} <- insert_recipient(actor, group_id, attrs),
                  {:ok, _} <-
                    record_mutation(
                      actor,
                      "notification_recipient.created",
                      "notification_recipient",
                      recipient.id
                    ) do
               {:ok, {secret, recipient}}
             end
           end) do
        {:ok, {secret, recipient}} -> {:ok, secret, recipient}
        error -> error
      end
    end
  end

  defp insert_recipient(ctx, group_id, %{"channel" => "webhook_url", "address" => url} = attrs) do
    if valid_webhook_url?(url),
      do: insert_webhook_recipient(ctx, group_id, attrs, url),
      else: {:error, :invalid_webhook_url}
  end

  defp insert_recipient(_ctx, _group_id, %{"channel" => "webhook_url"}),
    do: {:error, :invalid_webhook_url}

  defp insert_recipient(_ctx, group_id, attrs) do
    case Recipients.insert(Map.put(attrs, "group_id", group_id)) do
      {:ok, recipient} -> {:ok, nil, recipient}
      {:error, reason} -> {:error, reason}
    end
  end

  defp insert_webhook_recipient(ctx, group_id, attrs, url) do
    raw_bytes = :crypto.strong_rand_bytes(32)
    raw_secret = Base.encode16(raw_bytes, case: :lower)
    prefix = String.slice(raw_secret, 0, 8)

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

  defp valid_webhook_url?(url) when is_binary(url) and byte_size(url) <= 2_048 do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host, userinfo: nil, fragment: nil, port: port}}
      when scheme in ["http", "https"] and is_binary(host) and byte_size(host) > 0 ->
        is_nil(port) or port in 1..65_535

      _ ->
        false
    end
  end

  defp valid_webhook_url?(_url), do: false

  def remove_recipient(%UserContext{} = ctx, id, group_id),
    do:
      manage(ctx, "notification_recipient.removed", "notification_recipient", fn ->
        remove_recipient_with_secrets(id, group_id)
      end)

  defp remove_recipient_with_secrets(id, group_id) do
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

  defp manage(ctx, action, type, mutation) do
    with {:ok, actor} <- admin(ctx) do
      Repo.transact(fn ->
        with {:ok, row} <- mutation.(),
             {:ok, _} <- record_mutation(actor, action, type, row.id) do
          {:ok, row}
        end
      end)
    end
  end

  defp admin(ctx) do
    case Identity.refresh_user_context(ctx) do
      {:ok, %UserContext{role: :admin} = actor} -> {:ok, actor}
      _ -> {:error, :unauthorized}
    end
  end

  defp record_mutation(actor, action, type, id),
    do: AuditLog.record(actor, %{action: action, resource_type: type, resource_id: id})

  @doc "Sends a notification to all recipients in a group."
  def notify(nil, _subject, _body, _metadata), do: :ok

  def notify(group_id, subject, body, metadata) when is_binary(group_id) do
    case Intake.routed(
           :legacy,
           group_id,
           %{subject: subject, body: body, metadata: metadata || %{}},
           Ecto.UUID.generate()
         ) do
      {:ok, _} -> :ok
      {:error, _} = error -> error
    end
  end
end

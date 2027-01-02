defmodule Contexla.Platform.Notifications.Source do
  @moduledoc false

  alias Contexla.Applications.Sdk.Instance, as: SdkInstance
  alias Contexla.Applications.Sdk.Notification
  alias Contexla.Platform.{BundleRegistry, Identity, Repo}
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Connections.Subscription
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Scheduling.Operation

  def application(%SdkInstance{} = supplied, %{type: type, id: id}, action)
      when is_binary(type) and byte_size(type) in 1..100 and is_binary(id) and
             byte_size(id) in 1..128 do
    with true <- Notification.valid_text?(id, 128) and Regex.match?(~r/^[a-z][a-z0-9_.-]+$/, type),
         {:ok, instance_id} <- Ecto.UUID.cast(supplied.id),
         %Instance{} = stored <- Repo.get(Instance, instance_id),
         {:ok, actor} <- actor(supplied.actor_id, action),
         :ok <- verify_instance(stored, supplied, action),
         {:ok, {entry, %{version: version}}} <-
           BundleRegistry.fetch_application_entry(stored.application_id),
         true <- version == stored.application_version,
         true <- function_exported?(entry, :notification_source, 3),
         {:ok, declaration} <-
           entry.notification_source(sdk_instance(stored, actor), %{type: type, id: id}, action),
         {:ok, capabilities} <- Notification.validate_capabilities(declaration) do
      {:ok, actor,
       %{
         scope: :application,
         owner_key: stored.application_id,
         source_type: type,
         source_id: id,
         application_version: stored.application_version,
         instance_id: stored.id,
         target_instance_id: nil,
         capabilities: capabilities
       }}
    else
      {:error, reason}
      when reason in [
             :unauthorized,
             :unauthenticated,
             :instance_archived,
             :invalid_notification_capabilities
           ] ->
        {:error, reason}

      _ ->
        {:error, :source_not_found}
    end
  end

  def application(_instance, _source, _action), do: {:error, :source_not_found}

  def platform(%UserContext{} = context, %{type: type, id: id}) do
    with {:ok, actor} <- Identity.refresh_user_context(context),
         {:ok, source} <- platform_source(actor, type, id) do
      {:ok, actor, source}
    end
  end

  def platform(_context, _source), do: {:error, :source_not_found}

  defp platform_source(%UserContext{role: :admin}, "platform.test", "notifications") do
    {:ok, platform_identity("platform.test", "notifications", nil, %{})}
  end

  defp platform_source(%UserContext{} = actor, type, id)
       when type in ["platform.schedule", "platform.subscription"] do
    schema = if type == "platform.schedule", do: Operation, else: Subscription

    with true <- schema == Operation or actor.role == :admin,
         {:ok, uuid} <- Ecto.UUID.cast(id),
         %{application_instance_id: instance_id} = trigger <- Repo.get(schema, uuid),
         %Instance{} = instance <- Repo.get(Instance, instance_id) do
      status = if trigger.enabled and instance.status != :archived, do: :active, else: :inactive

      source =
        platform_identity(type, uuid, instance_id, %{
          "event_types" => %{"operation.started" => "start", "operation.outcome" => "ordinary"},
          "reminders" => false
        })

      {:ok,
       Map.merge(source, %{legacy_group_id: trigger.notification_group_id, legacy_status: status})}
    else
      _ -> {:error, :source_not_found}
    end
  end

  defp platform_source(_actor, _type, _id), do: {:error, :source_not_found}

  defp platform_identity(type, id, instance_id, capabilities) do
    %{
      scope: :platform,
      owner_key: "platform",
      source_type: type,
      source_id: id,
      instance_id: nil,
      target_instance_id: instance_id,
      capabilities: capabilities
    }
  end

  defp actor(nil, action) when action in [:report, :deactivate, :retire], do: {:ok, nil}

  defp actor(id, _action) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Identity.User{deactivated_at: nil} = user <- Identity.get_user(uuid) do
      {:ok, UserContext.for_user(user)}
    else
      _ -> {:error, :unauthenticated}
    end
  end

  defp verify_instance(stored, supplied, action) do
    cond do
      stored.application_id != supplied.application_id or
          stored.application_version != supplied.application_version ->
        {:error, :source_not_found}

      stored.status == :archived and action in [:configure, :report, :reactivate] ->
        {:error, :instance_archived}

      true ->
        :ok
    end
  end

  defp sdk_instance(stored, actor) do
    %SdkInstance{
      id: stored.id,
      application_id: stored.application_id,
      application_version: stored.application_version,
      name: stored.name,
      description: stored.description,
      status: stored.status,
      config: stored.config,
      actor_id: actor && actor.user.id
    }
  end
end

defmodule Contexla.Platform.Notifications.Routing do
  @moduledoc false

  import Ecto.Query

  alias Contexla.Applications.Sdk.Instance, as: SdkInstance
  alias Contexla.Platform.{Repo, Secrets}
  alias Contexla.Platform.Applications.Instance

  alias Contexla.Platform.Notifications.{
    Configuration,
    Group,
    Policy,
    Recipient,
    Resource,
    Source
  }

  alias Contexla.Platform.Secrets.{Secret, Usage}

  def capture(source) do
    Repo.transact(fn ->
      case find_resource(source) do
        %Resource{authority: :central, status: :active, group_id: group} = resource
        when not is_nil(group) ->
          {membership, destinations} = destinations(group)

          if membership == :recipient_limit,
            do: {:error, :recipient_limit},
            else: {:ok, stamp(resource, membership, destinations, Configuration.database_now())}

        _ ->
          {:ok, :unconfigured}
      end
    end)
  end

  def find_resource(source) do
    query =
      from r in Resource,
        where:
          r.scope == ^source.scope and r.owner_key == ^source.owner_key and
            r.source_type == ^source.source_type and r.source_id == ^source.source_id,
        lock: "FOR UPDATE"

    if source.instance_id do
      Repo.one(from r in query, where: r.instance_id == ^source.instance_id)
    else
      Repo.one(from r in query, where: is_nil(r.instance_id))
    end
  end

  def current(%{resource_id: nil, group_key: group}, now) do
    policy = Repo.get_by!(Policy, key: "default")

    with {:ok, effective} <- Policy.effective(policy, %{}, %{}, now) do
      {:ok, nil, group, effective, policy}
    end
  end

  def current(%{resource_id: id, source_snapshot: snapshot}, now) do
    with %Resource{authority: :central, status: :active} = resource <- Repo.get(Resource, id),
         :ok <- verify_owner(resource, snapshot),
         %Policy{} = policy <- Repo.get(Policy, resource.policy_id),
         {:ok, effective} <-
           Policy.effective(policy, resource.overrides, resource.capabilities, now) do
      {:ok, resource, resource.group_id, effective, policy}
    else
      _ -> {:error, :source_unavailable}
    end
  end

  def destinations(nil), do: {nil, []}

  def destinations(group_id) do
    rows =
      Repo.all(
        from g in Group,
          left_join: r in Recipient,
          on: r.group_id == g.id,
          left_join: u in Usage,
          on:
            u.resource_type == "notification_recipient" and u.resource_id == type(r.id, :string) and
              u.slot == "address",
          left_join: s in Secret,
          on: s.id == u.secret_id,
          where: g.id == ^group_id,
          select:
            {g.membership_revision, r.id, r.channel, s.id, s.version, u.assignment_revision},
          limit: 1001
      )

    case rows do
      [] ->
        {nil, []}

      rows when length(rows) > 1_000 ->
        {:recipient_limit, []}

      [{revision, _, _, _, _, _} | _] ->
        destinations =
          for {_, id, channel, secret_id, version, assignment_revision} <- Enum.take(rows, 1000),
              id != nil,
              do:
                {id, destination_revision(channel, secret_id, version, assignment_revision),
                 channel}

        {revision, destinations}
    end
  end

  def destination_revision("email", _id, _version, _revision), do: "email"
  def destination_revision("webhook_url", nil, nil, _revision), do: "unconfigured"

  def destination_revision("webhook_url", id, version, revision) do
    identity = if revision, do: "#{id}:#{version}:#{revision}", else: "#{id}:#{version}"
    Base.encode16(:crypto.hash(:sha256, identity), case: :lower)
  end

  def fresh?(stamp, resource, membership, {id, revision, _label}) do
    with %{
           "resource" => resource_id,
           "routing" => routing,
           "membership" => ^membership,
           "destinations" => destinations,
           "captured_at" => captured_at
         } <- stamp,
         true <- resource_id == resource.id and routing == resource.routing_revision,
         ^revision <- Map.get(destinations, id),
         {:ok, time, 0} <- DateTime.from_iso8601(captured_at) do
      not DateTime.before?(time, resource.routing_changed_at)
    else
      _ -> false
    end
  end

  def endpoint(%{channel: "email", address: address}, "email"), do: {:ok, address, nil}

  def endpoint(%{channel: "webhook_url", id: id}, revision) do
    with {:ok, %{"url" => url}, secret_id, version, assignment_revision, _effective_at} <-
           Secrets.resolve_slot_revision("notification_recipient", id, "address"),
         true <-
           destination_revision("webhook_url", secret_id, version, assignment_revision) ==
             revision,
         {:ok, %{"secret" => signing}, _} <-
           Secrets.resolve_for_use("notification_recipient", id, "signing_secret"),
         true <- is_binary(signing) do
      {:ok, url, signing}
    else
      false -> {:error, :destination_changed}
      _ -> {:error, :invalid_credentials}
    end
  end

  def endpoint(_recipient, _revision), do: {:error, :destination_changed}

  def owner(resource, actor_id, action) do
    case Repo.get(Instance, resource.instance_id) do
      %Instance{} = instance ->
        supplied = %SdkInstance{
          id: instance.id,
          application_id: instance.application_id,
          application_version: instance.application_version,
          name: instance.name,
          config: instance.config,
          actor_id: actor_id
        }

        Source.application(
          supplied,
          %{type: resource.source_type, id: resource.source_id},
          action
        )

      _ ->
        {:error, :source_not_found}
    end
  end

  defp verify_owner(%Resource{scope: :platform, source_type: "platform.test"}, _snapshot), do: :ok

  defp verify_owner(%Resource{scope: :application} = resource, snapshot) do
    version = snapshot["application_version"]

    case owner(resource, nil, :report) do
      {:ok, _, %{application_version: ^version}} -> :ok
      _ -> {:error, :source_unavailable}
    end
  end

  defp verify_owner(_resource, _snapshot), do: {:error, :source_unavailable}

  defp stamp(resource, membership, destinations, now) do
    %{
      "resource" => resource.id,
      "routing" => resource.routing_revision,
      "membership" => membership,
      "captured_at" => DateTime.to_iso8601(now),
      "destinations" => Map.new(destinations, fn {id, revision, _} -> {id, revision} end)
    }
  end
end

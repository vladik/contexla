defmodule Contexla.Platform.Notifications.Configuration do
  @moduledoc false

  import Ecto.Changeset
  import Ecto.Query

  alias Contexla.Platform.Delivery.{Record}

  alias Contexla.Platform.{AuditLog, Identity, Repo}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Notifications.{ConditionState, Event, Group, Policy, Resource}

  def list_policies(%UserContext{} = context) do
    with {:ok, _actor} <- Identity.refresh_user_context(context) do
      {:ok, Repo.all(from p in Policy, order_by: p.name)}
    end
  end

  def save_policy(%UserContext{} = context, id, attrs) when is_map(attrs) do
    with {:ok, actor} <- admin(context) do
      Repo.transact(fn ->
        with {:ok, policy} <- current_policy(id || :new),
             changeset = Policy.changeset(policy, attrs),
             settings = get_field(changeset, :settings),
             :ok <- Policy.validate(settings, :policy),
             :ok <- validate_dependents(policy, settings),
             {:ok, saved} <- persist_policy(policy, changeset),
             {:ok, _} <- audit(actor, "notification_policy.saved", saved) do
          reschedule_reminders(:policy_id, saved.id)
          {:ok, saved}
        end
      end)
    end
  end

  def delete_policy(%UserContext{} = context, id) when is_binary(id) do
    with {:ok, actor} <- admin(context) do
      Repo.transact(fn ->
        with {:ok, policy} <- current_policy(id),
             :ok <- deletable_policy(policy),
             {:ok, _} <- audit(actor, "notification_policy.deleted", policy) do
          Repo.delete(
            foreign_key_constraint(change(policy), :id,
              name: :notification_resources_policy_id_fkey
            )
          )
        end
      end)
    end
  end

  def assignment(source) do
    resource = Repo.one(resource_query(source))

    case resource do
      %Resource{authority: :central} ->
        present(resource, Repo.get!(Policy, resource.policy_id), source.capabilities)

      _ ->
        with {:ok, policy} <- current_policy(nil) do
          fallback =
            struct(Resource, source_identity(source))
            |> Map.merge(%{
              policy_id: policy.id,
              authority: if(Map.has_key?(source, :legacy_group_id), do: :legacy, else: :central),
              group_id: Map.get(source, :legacy_group_id),
              status: Map.get(source, :legacy_status, :active)
            })

          present(fallback, policy, source.capabilities)
        end
    end
  end

  def put_assignment(_actor, %{legacy_group_id: _}, _attrs), do: {:error, :legacy_assignment}

  def put_assignment(%UserContext{} = actor, source, attrs) when is_map(attrs) do
    with :ok <- validate_assignment_keys(attrs) do
      Repo.transact(fn ->
        with {:ok, _} <- group_id(Map.get(attrs, "group_id")),
             {:ok, resource} <- lock_resource(source),
             {:ok, policy} <-
               policy_for_assignment(Map.get(attrs, "policy_id", resource.policy_id)),
             {:ok, changeset} <- assignment_changes(resource, source, policy, attrs),
             {:ok, saved} <- Repo.update(changeset),
             {:ok, _} <- audit(actor, "notification_resource.saved", saved) do
          if get_change(changeset, :overrides) || get_change(changeset, :policy_id) do
            reschedule_reminders(:id, saved.id)
          end

          present(saved, policy, source.capabilities)
        end
      end)
    end
  end

  # Recompute future due times. An assignment edit never processes a report.
  defp reschedule_reminders(field, id) do
    query =
      from s in ConditionState,
        join: r in Resource,
        on: s.resource_id == r.id,
        join: p in Policy,
        on: p.id == r.policy_id,
        where: field(r, ^field) == ^id and s.status == :active and r.status == :active,
        update: [
          set: [
            due_at:
              fragment(
                """
                CASE
                  WHEN (?->>'muted_until')::timestamptz > clock_timestamp()
                    THEN (?->>'muted_until')::timestamptz AT TIME ZONE 'UTC'
                  WHEN COALESCE((?->>'reminders_enabled')::boolean, (?->>'reminders_enabled')::boolean, false)
                    THEN (clock_timestamp() AT TIME ZONE 'UTC') +
                      COALESCE((?->>'reminder_interval_seconds')::integer,
                               (?->>'reminder_interval_seconds')::integer, 14400) * interval '1 second'
                  ELSE NULL
                END
                """,
                r.overrides,
                r.overrides,
                r.overrides,
                p.settings,
                r.overrides,
                p.settings
              )
          ]
        ]

    Repo.update_all(query, [])
  end

  def lifecycle(actor, source, status) when status in [:active, :inactive, :retired] do
    Repo.transact(fn ->
      case Repo.one(from r in resource_query(source), lock: "FOR UPDATE") do
        nil when status == :active ->
          {:error, :source_not_found}

        nil ->
          {:ok, :unconfigured}

        %Resource{authority: :legacy} ->
          {:error, :legacy_assignment}

        %Resource{status: ^status} ->
          {:ok, status}

        %Resource{status: :retired} ->
          {:error, :resource_retired}

        resource ->
          now = database_now()

          with {:ok, saved} <-
                 Repo.update(
                   change(resource,
                     status: status,
                     activated_at: if(status == :active, do: now),
                     routing_revision: resource.routing_revision + 1,
                     routing_changed_at: now,
                     revision: resource.revision + 1
                   )
                 ),
               {:ok, _} <- audit(actor, "notification_resource.#{status}", saved) do
            if status != :active, do: cancel_resource_work(resource.id)
            {:ok, status}
          end
      end
    end)
  end

  defp cancel_resource_work(id) do
    from(s in ConditionState, where: s.resource_id == ^id and s.status == :active)
    |> Repo.update_all(set: [status: :invalidated, due_at: nil])

    events = from e in Event, where: e.resource_id == ^id, select: e.id

    from(d in deliveries_query(),
      where: d.resource_id in subquery(events) and d.status in [:pending, :retrying]
    )
    |> Repo.update_all(
      set: [status: :suppressed, last_reason: "source_unavailable", next_attempt_at: nil]
    )
  end

  # The caller holds the Group lock and deletes the Group in this transaction.
  def detach_group(actor, group_id) do
    now = database_now()

    query =
      from r in Resource,
        where: r.group_id == ^group_id and r.authority == :central,
        select: r

    {_count, changed} =
      Repo.update_all(query,
        set: [group_id: nil, routing_changed_at: now, updated_at: now],
        inc: [revision: 1, routing_revision: 1]
      )

    Enum.reduce_while(changed, :ok, fn resource, :ok ->
      case audit(actor, "notification_resource.group_removed", resource) do
        {:ok, _} -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  def database_now do
    Contexla.Platform.Delivery.Engine.now()
  end

  defp lock_resource(source) do
    now = database_now()

    with {:ok, policy} <- current_policy(nil),
         resource =
           struct(
             Resource,
             Map.merge(
               source_identity(source),
               %{policy_id: policy.id, activated_at: now, routing_changed_at: now}
             )
           ),
         {:ok, _} <- Repo.insert(resource, on_conflict: :nothing),
         %Resource{authority: :central, status: :active} = saved <-
           Repo.one(from r in resource_query(source), lock: "FOR UPDATE") do
      {:ok, saved}
    else
      %Resource{} -> {:error, :resource_inactive}
      nil -> {:error, :source_not_found}
      error -> error
    end
  end

  defp assignment_changes(resource, source, policy, attrs) do
    group_id = Map.get(attrs, "group_id", resource.group_id)
    overrides = Map.get(attrs, "overrides", resource.overrides)
    now = database_now()

    with {:ok, group_id} <- cast_group_id(group_id),
         :ok <- Policy.validate(overrides, :resource),
         {:ok, _} <- Policy.effective(policy, overrides, source.capabilities, now) do
      changeset =
        change(resource, %{
          group_id: group_id,
          policy_id: policy.id,
          overrides: overrides,
          capabilities: source.capabilities,
          revision: resource.revision + 1
        })

      if group_id == resource.group_id do
        {:ok, changeset}
      else
        {:ok,
         change(changeset,
           routing_revision: resource.routing_revision + 1,
           routing_changed_at: now
         )}
      end
    end
  end

  defp present(resource, policy, capabilities) do
    with {:ok, effective} <-
           Policy.effective(policy, resource.overrides, capabilities, DateTime.utc_now()) do
      eligible =
        effective["delivery_enabled"] and resource.status == :active and
          not is_nil(resource.group_id)

      {:ok,
       %{
         id: resource.id,
         group_id: resource.group_id,
         policy_id: policy.id,
         overrides: resource.overrides,
         authority: resource.authority,
         status: resource.status,
         activated_at: resource.activated_at,
         revision: resource.revision,
         routing_revision: resource.routing_revision,
         routing_changed_at: resource.routing_changed_at,
         effective: Map.put(effective, "delivery_enabled", eligible)
       }}
    end
  end

  defp resource_query(source) do
    query =
      from r in Resource,
        where:
          r.scope == ^source.scope and r.owner_key == ^source.owner_key and
            r.source_type == ^source.source_type and r.source_id == ^source.source_id

    case source.instance_id do
      nil -> from r in query, where: is_nil(r.instance_id)
      id -> from r in query, where: r.instance_id == ^id
    end
  end

  defp source_identity(source) do
    Map.take(source, [
      :scope,
      :owner_key,
      :source_type,
      :source_id,
      :instance_id,
      :target_instance_id,
      :capabilities
    ])
  end

  defp current_policy(nil), do: query_policy(from p in Policy, where: p.key == "default")
  defp current_policy(:new), do: {:ok, %Policy{}}

  defp current_policy(id) do
    with {:ok, uuid} <- cast_id(id) do
      query_policy(from p in Policy, where: p.id == ^uuid, lock: "FOR UPDATE")
    end
  end

  defp policy_for_assignment(nil),
    do: query_policy(from p in Policy, where: p.key == "default", lock: "FOR SHARE")

  defp policy_for_assignment(id) do
    with {:ok, uuid} <- cast_id(id) do
      query_policy(from p in Policy, where: p.id == ^uuid, lock: "FOR SHARE")
    end
  end

  defp query_policy(query) do
    case Repo.one(query) do
      nil -> {:error, :policy_not_found}
      policy -> {:ok, policy}
    end
  end

  defp persist_policy(%Policy{id: nil}, changeset), do: Repo.insert(changeset)

  defp persist_policy(policy, changeset),
    do: changeset |> put_change(:revision, policy.revision + 1) |> Repo.update()

  defp validate_dependents(%Policy{id: nil}, _settings), do: :ok

  defp validate_dependents(policy, settings) do
    now = DateTime.utc_now()

    Resource
    |> where([r], r.policy_id == ^policy.id and r.authority == :central)
    |> select([r], {r.overrides, r.capabilities})
    |> Repo.stream()
    |> Enum.reduce_while(:ok, fn {overrides, capabilities}, :ok ->
      case Policy.effective(%{policy | settings: settings}, overrides, capabilities, now) do
        {:ok, _} -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp deletable_policy(%Policy{key: "default"}), do: {:error, :default_policy}

  defp deletable_policy(%Policy{id: id}) do
    if Repo.exists?(from r in Resource, where: r.policy_id == ^id),
      do: {:error, :policy_in_use},
      else: :ok
  end

  defp validate_assignment_keys(attrs) do
    if Map.keys(attrs) -- ~w(group_id policy_id overrides) == [],
      do: :ok,
      else: {:error, :invalid_assignment}
  end

  defp cast_group_id(nil), do: {:ok, nil}
  defp cast_group_id(id), do: cast_id(id)

  defp group_id(nil), do: {:ok, nil}

  defp group_id(id) do
    with {:ok, uuid} <- cast_id(id),
         %Group{} <- Repo.one(from g in Group, where: g.id == ^uuid, lock: "FOR KEY SHARE") do
      {:ok, uuid}
    else
      _ -> {:error, :group_not_found}
    end
  end

  defp cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :invalid_id}
    end
  end

  defp admin(context) do
    case Identity.refresh_user_context(context) do
      {:ok, %UserContext{role: :admin} = actor} -> {:ok, actor}
      _ -> {:error, :unauthorized}
    end
  end

  defp audit(actor, action, %Policy{} = policy) do
    AuditLog.record(actor, %{
      action: action,
      resource_type: "notification_policy",
      resource_id: policy.id,
      metadata: %{"revision" => policy.revision}
    })
  end

  defp audit(actor, action, %Resource{} = resource) do
    attrs = %{
      action: action,
      resource_type: "notification_resource",
      resource_id: resource.id,
      application_instance_id: resource.instance_id || resource.target_instance_id,
      metadata: %{
        "revision" => resource.revision,
        "group_id" => resource.group_id,
        "policy_id" => resource.policy_id,
        "source_type" => resource.source_type
      }
    }

    if actor, do: AuditLog.record(actor, attrs), else: AuditLog.record_system(attrs)
  end

  defp deliveries_query, do: Record.for_resource("notification_event")
end

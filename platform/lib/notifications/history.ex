defmodule Contexla.Platform.Notifications.History do
  @moduledoc false

  import Ecto.Query

  alias Contexla.Platform.{Identity, Repo}

  alias Contexla.Platform.Notifications.{
    ConditionState,
    Decisions,
    Delivery,
    DeliveryAttempt,
    Event,
    Resource,
    Routing
  }

  def list(context, filters) when is_map(filters) do
    with {:ok, actor} <- Identity.refresh_user_context(context),
         {:ok, resource} <- scope(actor, filters[:resource_id]),
         {:ok, query} <- filter(resource, filters) do
      limit = filters[:limit] || 50

      if is_integer(limit) and limit in 1..100 do
        {:ok,
         Repo.all(from e in query, order_by: [desc: e.occurred_at, desc: e.id], limit: ^limit)}
      else
        {:error, :invalid_history_filter}
      end
    end
  end

  def get(context, id) do
    with {:ok, actor} <- Identity.refresh_user_context(context),
         {:ok, uuid} <- Ecto.UUID.cast(id),
         %Event{} = event <- Repo.get(Event, uuid),
         {:ok, _resource} <- scope(actor, event.resource_id) do
      {:ok, %{event: event, deliveries: deliveries(event.id)}}
    else
      _ -> {:error, :not_found}
    end
  end

  def list_deliveries(context, event_id, opts \\ []) do
    with {:ok, _event} <- authorized_event(context, event_id),
         {:ok, limit, cursor} <- pagination(opts),
         {:ok, after_id} <- optional_uuid(cursor) do
      query = from d in Delivery, where: d.event_id == ^event_id, order_by: d.id
      query = if after_id, do: from(d in query, where: d.id > ^after_id), else: query
      page(query, limit, & &1.id)
    end
  end

  def list_attempts(context, delivery_id, opts \\ []) do
    with {:ok, id} <- Ecto.UUID.cast(delivery_id),
         %Delivery{} = delivery <- Repo.get(Delivery, id),
         {:ok, _event} <- authorized_event(context, delivery.event_id),
         {:ok, limit, cursor} <- pagination(opts),
         {:ok, query} <- attempt_cursor(delivery.id, cursor) do
      page(query, limit, &{&1.cycle, &1.number})
    else
      {:error, _} = error -> error
      _ -> {:error, :not_found}
    end
  end

  defp authorized_event(context, id) do
    with {:ok, actor} <- Identity.refresh_user_context(context),
         {:ok, uuid} <- Ecto.UUID.cast(id),
         %Event{} = event <- Repo.get(Event, uuid),
         {:ok, _resource} <- scope(actor, event.resource_id) do
      {:ok, event}
    else
      _ -> {:error, :not_found}
    end
  end

  defp pagination(opts) do
    limit = Keyword.get(opts, :limit, 50)

    if is_integer(limit) and limit in 1..100,
      do: {:ok, limit, Keyword.get(opts, :after)},
      else: {:error, :invalid_history_filter}
  end

  defp optional_uuid(nil), do: {:ok, nil}

  defp optional_uuid(value) do
    case Ecto.UUID.cast(value) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :invalid_history_filter}
    end
  end

  defp attempt_cursor(id, cursor) do
    query =
      from a in DeliveryAttempt,
        where: a.delivery_id == ^id,
        order_by: [desc: a.cycle, desc: a.number]

    case cursor do
      nil ->
        {:ok, query}

      {cycle, number}
      when is_integer(cycle) and cycle > 0 and is_integer(number) and number > 0 ->
        {:ok,
         from(a in query, where: a.cycle < ^cycle or (a.cycle == ^cycle and a.number < ^number))}

      _ ->
        {:error, :invalid_history_filter}
    end
  end

  defp page(query, limit, cursor) do
    {entries, rest} = query |> limit(^(limit + 1)) |> Repo.all() |> Enum.split(limit)
    {:ok, %{entries: entries, next_cursor: if(rest != [], do: cursor.(List.last(entries)))}}
  end

  defp deliveries(event_id) do
    query =
      from d in Delivery,
        where: d.event_id == ^event_id,
        order_by: d.id,
        limit: 100,
        preload: [
          attempts:
            ^from(a in Contexla.Platform.Notifications.DeliveryAttempt,
              order_by: [desc: a.cycle, desc: a.number],
              limit: 1_000
            )
        ]

    Repo.all(query)
  end

  def prune(days, now) do
    cutoff = DateTime.add(now, -days * 86_400, :second)
    replay = DateTime.add(now, -(7 * 86_400 + 300), :second)

    resolved =
      from e in Event,
        as: :event,
        where: e.status != :pending and e.accepted_at < ^cutoff,
        where:
          not exists(
            from d in Delivery,
              where:
                (d.event_id == parent_as(:event).id or
                   (not is_nil(parent_as(:event).episode_id) and
                      d.episode_id == parent_as(:event).episode_id)) and
                  d.status in [:pending, :processing, :retrying],
              select: 1
          ),
        where:
          not exists(
            from s in ConditionState,
              where: s.episode_id == parent_as(:event).episode_id and s.status == :active,
              select: 1
          ),
        where:
          not exists(
            from a in DeliveryAttempt,
              join: d in Delivery,
              on: d.id == a.delivery_id,
              where:
                a.reason == "pending_opening_reconciliation" and
                  (d.event_id == parent_as(:event).id or
                     (not is_nil(parent_as(:event).episode_id) and
                        d.episode_id == parent_as(:event).episode_id))
          )

    prune_ids =
      from e in resolved,
        where: e.occurred_at < ^replay,
        order_by: e.accepted_at,
        limit: 100,
        select: {e.id, e.resource_id}

    compact_ids =
      from e in resolved,
        where:
          not is_nil(e.content) and e.occurred_at >= ^replay and
            e.kind in [:event, :report],
        order_by: e.accepted_at,
        limit: 100,
        select: {e.id, e.resource_id}

    for {id, resource} <- Repo.all(prune_ids) do
      prune_event(id, resource, resolved, &Repo.delete_all/1)
    end

    for {id, resource} <- Repo.all(compact_ids) do
      prune_event(id, resource, resolved, fn query ->
        Repo.update_all(query, set: [content: nil, routing_stamp: nil])
      end)
    end

    closed =
      from s in ConditionState,
        as: :state,
        where: s.status != :active and s.observed_at < ^replay,
        where: not exists(from e in Event, where: e.episode_id == parent_as(:state).episode_id)

    for {id, resource} <-
          Repo.all(
            from s in closed, order_by: s.observed_at, limit: 100, select: {s.id, s.resource_id}
          ) do
      Repo.transact(fn ->
        Decisions.lock_resource(resource)
        Repo.delete_all(from s in closed, where: s.id == ^id)
        {:ok, :pruned}
      end)
    end

    {:ok, :pruned}
  end

  defp prune_event(id, resource, resolved, apply_change) do
    Repo.transact(fn ->
      Decisions.lock_resource(resource)
      Repo.one(from e in Event, where: e.id == ^id, lock: "FOR UPDATE")
      apply_change.(from e in resolved, where: e.id == ^id)
      {:ok, :pruned}
    end)
  end

  defp scope(%{role: :admin}, nil), do: {:ok, nil}
  defp scope(_actor, nil), do: {:error, :not_found}

  defp scope(actor, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id),
         %Resource{} = resource <- Repo.get(Resource, uuid) do
      case actor do
        %{role: :admin} ->
          {:ok, resource.id}

        _ ->
          if resource.scope == :application and resource.status != :retired and
               match?({:ok, _, _}, Routing.owner(resource, actor.user.id, :read)),
             do: {:ok, resource.id},
             else: {:error, :not_found}
      end
    else
      _ -> {:error, :not_found}
    end
  end

  defp filter(resource, filters) do
    query =
      if is_nil(resource), do: Event, else: from(e in Event, where: e.resource_id == ^resource)

    with true <-
           Map.keys(filters) --
             [:resource_id, :group_id, :status, :delivery_status, :before, :before_id, :limit] ==
             [],
         {:ok, query} <- uuid_filter(query, :group_key, filters[:group_id]),
         {:ok, query} <- status_filter(query, filters[:status]),
         {:ok, query} <- delivery_filter(query, filters[:delivery_status]),
         {:ok, query} <- cursor(query, filters[:before], filters[:before_id]) do
      {:ok, query}
    else
      _ -> {:error, :invalid_history_filter}
    end
  end

  defp delivery_filter(query, nil), do: {:ok, query}

  defp delivery_filter(query, status)
       when status in [
              :pending,
              :processing,
              :retrying,
              :accepted,
              :failed,
              :exhausted,
              :suppressed,
              :uncertain
            ] do
    ids = from d in Delivery, where: d.status == ^status, select: d.event_id
    {:ok, from(e in query, where: e.id in subquery(ids))}
  end

  defp delivery_filter(_query, _status), do: :error

  defp uuid_filter(query, _field, nil), do: {:ok, query}

  defp uuid_filter(query, field, value) do
    with {:ok, id} <- Ecto.UUID.cast(value),
         do: {:ok, from(e in query, where: field(e, ^field) == ^id)}
  end

  defp status_filter(query, nil), do: {:ok, query}

  defp status_filter(query, status)
       when status in [:pending, :targeted, :suppressed, :coalesced, :rejected],
       do: {:ok, from(e in query, where: e.status == ^status)}

  defp status_filter(_query, _status), do: :error
  defp cursor(query, nil, nil), do: {:ok, query}

  defp cursor(query, %DateTime{} = before, nil),
    do: {:ok, from(e in query, where: e.occurred_at < ^before)}

  defp cursor(query, %DateTime{} = before, id) do
    with {:ok, uuid} <- Ecto.UUID.cast(id) do
      {:ok,
       from(e in query,
         where: e.occurred_at < ^before or (e.occurred_at == ^before and e.id < ^uuid)
       )}
    end
  end

  defp cursor(_query, _before, _id), do: :error
end

defmodule Contexla.Platform.Delivery.History do
  @moduledoc false
  import Ecto.Query
  alias Contexla.Platform.Delivery.Attempt
  alias Contexla.Platform.Repo

  # The resource owner scopes the query before calling this function.
  def deliveries(query, opts) do
    with {:ok, limit, cursor} <- pagination(opts),
         {:ok, after_id} <- optional_uuid(cursor) do
      query = from d in query, order_by: d.id
      query = if after_id, do: from(d in query, where: d.id > ^after_id), else: query
      page(query, limit, & &1.id)
    end
  end

  def deliveries(query, opts, :recent) do
    with {:ok, limit, cursor} <- pagination(opts),
         {:ok, query} <- recent_cursor(query, cursor) do
      page(
        from(d in query, order_by: [desc: d.inserted_at, desc: d.id]),
        limit,
        &{&1.inserted_at, &1.id}
      )
    end
  end

  def prune_terminal(query, cutoff) do
    terminal =
      from d in query,
        where:
          d.status in [:accepted, :failed, :exhausted, :suppressed, :uncertain] and
            d.updated_at < ^cutoff

    ids = from d in terminal, order_by: [d.updated_at, d.id], limit: 100, select: d.id
    Repo.delete_all(from d in terminal, where: d.id in subquery(ids))
  end

  def attempts(delivery_id, opts) do
    with {:ok, limit, cursor} <- pagination(opts),
         {:ok, query} <- attempt_cursor(delivery_id, cursor) do
      page(query, limit, &{&1.cycle, &1.number})
    end
  end

  defp pagination(opts) when is_list(opts) do
    limit = Keyword.get(opts, :limit, 50)

    if is_integer(limit) and limit in 1..100,
      do: {:ok, limit, Keyword.get(opts, :after)},
      else: {:error, :invalid_history_filter}
  end

  defp pagination(_), do: {:error, :invalid_history_filter}

  defp optional_uuid(nil), do: {:ok, nil}

  defp optional_uuid(value) do
    case Ecto.UUID.cast(value) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :invalid_history_filter}
    end
  end

  defp recent_cursor(query, nil), do: {:ok, query}

  defp recent_cursor(query, {%DateTime{} = inserted_at, id}) do
    case Ecto.UUID.cast(id) do
      {:ok, id} ->
        {:ok,
         from(d in query,
           where: d.inserted_at < ^inserted_at or (d.inserted_at == ^inserted_at and d.id < ^id)
         )}

      :error ->
        {:error, :invalid_history_filter}
    end
  end

  defp recent_cursor(_query, _cursor), do: {:error, :invalid_history_filter}

  defp attempt_cursor(id, cursor) do
    query =
      from a in Attempt,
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
end

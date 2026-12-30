defmodule Contexla.Platform.Operations.Runs do
  import Ecto.Query, warn: false

  alias Contexla.Platform.Operations.Run
  alias Contexla.Platform.Repo

  def insert(attrs) do
    %Run{}
    |> Run.start_changeset(attrs)
    |> Repo.insert()
  end

  def get_by_id(id), do: Repo.get(Run, id)

  def update!(run, attrs) do
    run
    |> Run.complete_changeset(attrs)
    |> Repo.update!()
  end

  @doc "Returns %{running: N, completed_24h: N, failed_24h: N} counts for the global run set."
  def status_summary do
    now = DateTime.utc_now(:second)
    since = DateTime.add(now, -86_400, :second)

    running =
      Run
      |> where([r], r.status == :running)
      |> Repo.aggregate(:count)

    completed_24h =
      Run
      |> where([r], r.status == :succeeded and r.completed_at >= ^since)
      |> Repo.aggregate(:count)

    failed_24h =
      Run
      |> where([r], r.status == :failed and r.completed_at >= ^since)
      |> Repo.aggregate(:count)

    %{running: running, completed_24h: completed_24h, failed_24h: failed_24h}
  end

  def count_running(instance_id, operation_id) do
    Run
    |> where(
      [r],
      r.application_instance_id == ^instance_id and r.operation_id == ^operation_id and
        r.status == :running
    )
    |> Repo.aggregate(:count)
  end

  def list_recent(visible_ids, opts) do
    instance_id = Keyword.get(opts, :instance_id)
    limit = Keyword.get(opts, :limit, 20)
    filter_status = Keyword.get(opts, :status)
    before_started_at = Keyword.get(opts, :before_started_at)
    before_id = Keyword.get(opts, :before_id)

    base =
      Run
      |> order_by([run], desc: run.started_at, desc: run.id)
      |> limit(^(limit + 1))
      |> preload(:application_instance)

    base =
      if instance_id && MapSet.member?(visible_ids, instance_id) do
        where(base, [run], run.application_instance_id == ^instance_id)
      else
        where(base, [run], run.application_instance_id in ^MapSet.to_list(visible_ids))
      end

    base =
      if filter_status do
        where(base, [run], run.status == ^filter_status)
      else
        base
      end

    base =
      if before_started_at && before_id do
        where(
          base,
          [run],
          run.started_at < ^before_started_at or
            (run.started_at == ^before_started_at and run.id < ^before_id)
        )
      else
        base
      end

    rows = Repo.all(base)
    has_more = length(rows) > limit
    {Enum.take(rows, limit), has_more}
  end
end

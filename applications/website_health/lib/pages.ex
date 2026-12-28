defmodule Contexla.Applications.WebsiteHealth.Pages do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{Page, CheckResult}

  def list(instance_id) do
    from(p in Page, where: p.instance_id == ^instance_id, order_by: [asc: p.inserted_at])
    |> Runtime.repo!().all()
  end

  def list_for_monitor(monitor_id) do
    from(p in Page, where: p.monitor_id == ^monitor_id, order_by: [asc: p.inserted_at])
    |> Runtime.repo!().all()
  end

  def get!(page_id, instance_id) do
    Runtime.repo!().get_by!(Page, id: page_id, instance_id: instance_id)
  end

  def get(page_id, instance_id) do
    case Runtime.repo!().get_by(Page, id: page_id, instance_id: instance_id) do
      nil -> {:error, :not_found}
      page -> {:ok, page}
    end
  end

  def add(monitor_id, instance_id, attrs) do
    %Page{}
    |> Page.changeset(
      Map.merge(attrs, %{"monitor_id" => monitor_id, "instance_id" => instance_id})
    )
    |> Runtime.repo!().insert()
  end

  def remove(page_id, instance_id) do
    case Runtime.repo!().get_by(Page, id: page_id, instance_id: instance_id) do
      nil -> {:error, :not_found}
      page -> Runtime.repo!().delete(page)
    end
  end

  def update_health_state(page_id, new_state) do
    from(p in Page, where: p.id == ^page_id)
    |> Runtime.repo!().update_all(set: [health_state: new_state])

    :ok
  end

  def update_check(page_id, instance_id, attrs) do
    case Runtime.repo!().get_by(Page, id: page_id, instance_id: instance_id) do
      nil ->
        {:error, :not_found}

      page ->
        page
        |> Page.changeset(attrs)
        |> Runtime.repo!().update()
    end
  end

  def get_check_result(check_result_id, page_id, instance_id) do
    case Runtime.repo!().get_by(CheckResult,
           id: check_result_id,
           page_id: page_id,
           instance_id: instance_id
         ) do
      nil -> {:error, :not_found}
      result -> {:ok, result}
    end
  end

  def record_result(attrs) do
    %CheckResult{}
    |> CheckResult.changeset(Map.put_new(attrs, :checked_at, DateTime.utc_now(:second)))
    |> Runtime.repo!().insert()
  end

  def latest_results(instance_id) do
    from(r in CheckResult,
      where: r.instance_id == ^instance_id,
      order_by: [desc: r.checked_at],
      distinct: r.page_id
    )
    |> Runtime.repo!().all()
    |> Map.new(&{&1.page_id, &1})
  end

  def latest_results_for_monitor(monitor_id) do
    page_ids =
      from(p in Page, where: p.monitor_id == ^monitor_id, select: p.id)
      |> Runtime.repo!().all()

    from(r in CheckResult,
      where: r.page_id in ^page_ids,
      order_by: [desc: r.checked_at],
      distinct: r.page_id
    )
    |> Runtime.repo!().all()
    |> Map.new(&{&1.page_id, &1})
  end

  def recent_checks(instance_id, limit \\ 20) do
    from(r in CheckResult,
      where: r.instance_id == ^instance_id,
      order_by: [desc: r.checked_at],
      limit: ^limit
    )
    |> Runtime.repo!().all()
  end

  def recent_checks_for_monitor(monitor_id, limit \\ 20) do
    page_ids =
      from(p in Page, where: p.monitor_id == ^monitor_id, select: p.id)
      |> Runtime.repo!().all()

    from(r in CheckResult,
      where: r.page_id in ^page_ids,
      order_by: [desc: r.checked_at],
      limit: ^limit
    )
    |> Runtime.repo!().all()
  end

  def checks_for_run(run_id) do
    from(r in CheckResult, where: r.run_id == ^run_id)
    |> Runtime.repo!().all()
  end

  def history_per_page(monitor_id, opts \\ []) do
    hours = Keyword.get(opts, :hours, 24)
    since = DateTime.add(DateTime.utc_now(), -hours * 3600, :second)

    page_ids =
      from(p in Page, where: p.monitor_id == ^monitor_id, select: p.id)
      |> Runtime.repo!().all()

    from(r in CheckResult,
      where: r.page_id in ^page_ids and r.checked_at >= ^since,
      order_by: [asc: r.checked_at],
      select: {r.page_id, r.health_verdict, r.checked_at}
    )
    |> Runtime.repo!().all()
    |> Enum.group_by(
      fn {page_id, _verdict, _at} -> page_id end,
      fn {_page_id, verdict, at} -> %{verdict: verdict, checked_at: at} end
    )
  end

  def latest_endpoint_results(monitor_id) do
    from(cr in CheckResult,
      where:
        cr.monitor_id == ^monitor_id and
          cr.operation in ^["inspect_certificate", "resolve_dns", "check_domain_expiry"],
      distinct: cr.backend_identity,
      order_by: [asc: cr.backend_identity, desc: cr.checked_at]
    )
    |> Runtime.repo!().all()
  end

  @doc """
  Updates baseline_hash on each matching check in page.checks.
  `baselines` is a list of maps with :type, :baseline_hash, and optionally :selector.
  For content_region checks, :selector is used to match the specific check instance.
  Checks not matched by any baseline entry are left unchanged.
  """
  def set_content_baselines(page_id, instance_id, baselines) do
    case get(page_id, instance_id) do
      {:error, :not_found} = err ->
        err

      {:ok, page} ->
        updated_checks =
          Enum.map(page.checks || [], fn check ->
            type = check["type"]
            selector = check["selector"]

            match =
              Enum.find(baselines, fn b ->
                to_string(b[:type] || b["type"]) == type and
                  (type != "content_region" or
                     to_string(b[:selector] || b["selector"] || "") == (selector || ""))
              end)

            case match do
              %{baseline_hash: hash} = m ->
                check
                |> Map.put("baseline_hash", hash)
                |> then(fn c ->
                  case Map.get(m, :baseline_key) do
                    nil -> c
                    key -> Map.put(c, "baseline_key", key)
                  end
                end)
                |> then(fn c ->
                  case Map.get(m, :baseline_artifact_id) do
                    nil -> c
                    aid -> Map.put(c, "baseline_artifact_id", aid)
                  end
                end)

              nil ->
                check
            end
          end)

        page
        |> Page.changeset(%{checks: updated_checks})
        |> Runtime.repo!().update()
    end
  end
end

defmodule Contexla.Applications.WebsiteHealth.Pages do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{Page, CheckResult}

  def list(instance_id) do
    from(p in Page, where: p.instance_id == ^instance_id, order_by: [asc: p.inserted_at])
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

  def add(instance_id, attrs) do
    %Page{}
    |> Page.changeset(Map.put(attrs, "instance_id", instance_id))
    |> Runtime.repo!().insert()
  end

  def remove(page_id, instance_id) do
    case Runtime.repo!().get_by(Page, id: page_id, instance_id: instance_id) do
      nil -> {:error, :not_found}
      page -> Runtime.repo!().delete(page)
    end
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

  def update_check_screenshot_key(check_result_id, key) do
    from(r in CheckResult, where: r.id == ^check_result_id)
    |> Runtime.repo!().update_all(set: [screenshot_s3_key: key])

    :ok
  end

  def record_check(page_id, instance_id, status, response_time_ms, error, opts \\ []) do
    attrs =
      %{
        page_id: page_id,
        instance_id: instance_id,
        status: status,
        response_time_ms: response_time_ms,
        error: error,
        checked_at: DateTime.utc_now(:second)
      }
      |> maybe_put(:run_id, Keyword.get(opts, :run_id))
      |> maybe_put(:profile_name, Keyword.get(opts, :profile_name))
      |> maybe_put(:url, Keyword.get(opts, :url))
      |> maybe_put(:accessibility_violations_count, Keyword.get(opts, :accessibility_violations_count))
      |> maybe_put(:broken_links_count, Keyword.get(opts, :broken_links_count))
      |> maybe_put(:console_errors_present, Keyword.get(opts, :console_errors_present))
      |> maybe_put(:screenshot_s3_key, Keyword.get(opts, :screenshot_s3_key))
      |> maybe_put(:assertion_results, Keyword.get(opts, :assertion_results))
      |> Map.put(:partial, Keyword.get(opts, :partial, false))

    %CheckResult{}
    |> CheckResult.changeset(attrs)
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

  def recent_checks(instance_id, limit \\ 20) do
    from(r in CheckResult,
      where: r.instance_id == ^instance_id,
      order_by: [desc: r.checked_at],
      limit: ^limit
    )
    |> Runtime.repo!().all()
  end

  def checks_for_run(run_id) do
    from(r in CheckResult, where: r.run_id == ^run_id)
    |> Runtime.repo!().all()
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)
end

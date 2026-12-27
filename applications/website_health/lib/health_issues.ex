defmodule Contexla.Applications.WebsiteHealth.HealthIssues do
  import Ecto.Query

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.HealthIssue

  @doc """
  Deterministic fingerprint for an issue class.

  Same monitor_id + page_id + operation + assertion_type + assertion_id always
  produces the same fingerprint. This is the key that links repeated failures
  of the same kind to a single open issue.
  """
  def compute_fingerprint(monitor_id, page_id, operation, assertion_type, assertion_id) do
    parts = [
      monitor_id,
      page_id || "",
      operation,
      assertion_type || "",
      assertion_id || ""
    ]

    :crypto.hash(:sha256, Enum.join(parts, ":"))
    |> Base.encode16(case: :lower)
  end

  @doc "Returns the single open issue for a fingerprint, or nil."
  def find_open(monitor_id, fingerprint) do
    Runtime.repo!().get_by(HealthIssue,
      monitor_id: monitor_id,
      fingerprint: fingerprint,
      status: :open
    )
  end

  @doc """
  Opens a new issue for the fingerprint, or updates `last_failed_at` if one is already open.

  Returns `{:ok, issue, :opened}` on first occurrence or `{:ok, issue, :updated}` on repeat.
  """
  def open_or_update(attrs) do
    repo = Runtime.repo!()
    fingerprint = attrs.fingerprint
    monitor_id = attrs.monitor_id

    case find_open(monitor_id, fingerprint) do
      nil ->
        open_attrs =
          attrs
          |> Map.put_new(:first_observed_at, attrs[:last_failed_at] || DateTime.utc_now(:second))
          |> Map.put_new(:confirmed_at, attrs[:last_failed_at] || DateTime.utc_now(:second))
          |> ensure_slot_in_context()

        case %HealthIssue{}
             |> HealthIssue.open_changeset(open_attrs)
             |> repo.insert(on_conflict: :nothing) do
          {:ok, %HealthIssue{id: nil}} ->
            # Race: another process opened it simultaneously. Fetch and update.
            case find_open(monitor_id, fingerprint) do
              nil -> {:error, :conflict}
              issue -> do_update(issue, attrs, repo)
            end

          {:ok, issue} ->
            {:ok, issue, :opened}

          {:error, _} = err ->
            err
        end

      issue ->
        do_update(issue, attrs, repo)
    end
  end

  @doc """
  Attempts to recover the open issue for a fingerprint by marking one slot as recovered.

  If `contributing_slot_ids` becomes empty after removing `slot_id`, the issue is closed
  as :recovered. Otherwise the context is updated and the issue stays open.

  Returns `{:ok, :recovered, issue}`, `{:ok, :partial}`, or `{:ok, :no_open_issue}`.
  """
  def maybe_recover(monitor_id, fingerprint, slot_id) do
    repo = Runtime.repo!()

    case find_open(monitor_id, fingerprint) do
      nil ->
        {:ok, :no_open_issue}

      issue ->
        contributing = issue.context["contributing_slot_ids"] || []
        remaining = List.delete(contributing, slot_id)

        recovered_ids =
          Enum.uniq((issue.context["recovered_slot_ids"] || []) ++ [slot_id])

        new_context =
          issue.context
          |> Map.put("contributing_slot_ids", remaining)
          |> Map.put("recovered_slot_ids", recovered_ids)

        if remaining == [] do
          case issue
               |> HealthIssue.recover_changeset()
               |> Ecto.Changeset.put_change(:context, new_context)
               |> repo.update() do
            {:ok, updated} -> {:ok, :recovered, updated}
            err -> err
          end
        else
          issue
          |> HealthIssue.update_changeset(%{context: new_context})
          |> repo.update()

          {:ok, :partial}
        end
    end
  end

  @doc """
  Closes all open issues whose `health_slot_id` matches `slot_id` as :configuration_removed.

  Called when a slot is deactivated (profile removed, monitor deleted, etc.).
  """
  def close_for_slot(slot_id, reason) do
    repo = Runtime.repo!()

    from(i in HealthIssue,
      where: i.health_slot_id == ^slot_id and i.status == :open
    )
    |> repo.all()
    |> Enum.each(fn issue ->
      issue
      |> HealthIssue.configuration_removed_changeset(reason)
      |> repo.update()
    end)

    :ok
  end

  @doc """
  Recovers all open issues for a monitor where `slot_id` appears in
  `context.contributing_slot_ids`.

  Returns a list of `{:ok, :recovered, issue}` tuples for recovered issues.
  """
  def recover_all_for_slot(monitor_id, slot_id) do
    from(i in HealthIssue,
      where: i.monitor_id == ^monitor_id and i.status == :open
    )
    |> Runtime.repo!().all()
    |> Enum.filter(fn issue ->
      slot_id in (issue.context["contributing_slot_ids"] || [])
    end)
    |> Enum.map(fn issue -> maybe_recover(monitor_id, issue.fingerprint, slot_id) end)
    |> Enum.filter(fn
      {:ok, :recovered, _} -> true
      _ -> false
    end)
  end

  @doc "Lists all open issues for a monitor, newest first."
  def list_open_for_monitor(monitor_id) do
    from(i in HealthIssue,
      where: i.monitor_id == ^monitor_id and i.status == :open,
      order_by: [desc: i.first_observed_at]
    )
    |> Runtime.repo!().all()
  end

  # --- Internal ---

  defp do_update(issue, attrs, repo) do
    now = DateTime.utc_now(:second)

    new_context =
      if slot_id = attrs[:health_slot_id] do
        existing = issue.context["contributing_slot_ids"] || []

        Map.put(issue.context, "contributing_slot_ids", Enum.uniq([slot_id | existing]))
      else
        issue.context
      end

    case issue
         |> HealthIssue.update_changeset(%{last_failed_at: now, context: new_context})
         |> repo.update() do
      {:ok, updated} -> {:ok, updated, :updated}
      err -> err
    end
  end

  defp ensure_slot_in_context(%{health_slot_id: slot_id, context: ctx} = attrs)
       when is_binary(slot_id) do
    updated_ctx =
      Map.put_new(ctx, "contributing_slot_ids", [slot_id])

    %{attrs | context: updated_ctx}
  end

  defp ensure_slot_in_context(attrs), do: attrs
end

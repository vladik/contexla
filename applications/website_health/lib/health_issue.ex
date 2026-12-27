defmodule Contexla.Applications.WebsiteHealth.HealthIssue do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # One issue per distinct failure occurrence, identified by fingerprint.
  # Fingerprint = hash of: monitor_id + page_id + operation + assertion_type + assertion_id
  # Same fingerprint = same recurring problem class.
  #
  # Issues are NEVER reopened after recovery. A new failure of the same fingerprint
  # creates a new issue. This keeps the history clean and audit-safe.
  #
  # Recovery logic:
  # - Issue closes when the specific fingerprinted assertion passes in ALL contributing slots
  # - Re-failure while issue is open: remove slot from recovered_slot_ids (issue stays open)
  # - Deactivated slots: issue closes as "configuration_removed", not recovered
  #
  # context map contains:
  #   schema_version, contributing_slot_ids, recovered_slot_ids,
  #   affected_pages, affected_locations, affected_backends, affected_profiles,
  #   failure_reason, sample_check_result_id

  schema "health_issues" do
    field(:monitor_id, :binary_id)
    field(:instance_id, :binary_id)
    field(:health_slot_id, :binary_id)

    field(:fingerprint, :string)

    field(:category, Ecto.Enum,
      values: [:assertion, :ssl, :network, :dns, :timeout, :worker, :performance]
    )

    field(:severity, Ecto.Enum, values: [:critical, :warning])
    field(:status, Ecto.Enum, values: [:open, :recovered, :configuration_removed], default: :open)
    field(:closure_reason, :string)

    field(:first_observed_at, :utc_datetime)
    field(:confirmed_at, :utc_datetime)
    field(:last_failed_at, :utc_datetime)
    field(:recovered_at, :utc_datetime)

    field(:context, :map, default: %{})

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def open_changeset(issue, attrs) do
    issue
    |> cast(attrs, [
      :monitor_id,
      :instance_id,
      :health_slot_id,
      :fingerprint,
      :category,
      :severity,
      :first_observed_at,
      :confirmed_at,
      :last_failed_at,
      :context
    ])
    |> validate_required([
      :monitor_id,
      :instance_id,
      :fingerprint,
      :category,
      :severity,
      :first_observed_at
    ])
    |> put_change(:status, :open)
  end

  def update_changeset(issue, attrs) do
    issue
    |> cast(attrs, [:last_failed_at, :confirmed_at, :context])
  end

  def recover_changeset(issue) do
    change(issue, status: :recovered, recovered_at: DateTime.utc_now(:second))
  end

  def configuration_removed_changeset(issue, reason) do
    change(issue,
      status: :configuration_removed,
      closure_reason: reason,
      recovered_at: DateTime.utc_now(:second)
    )
  end
end

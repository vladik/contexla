defmodule Contexla.Platform.Notifications.ConditionState do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "notification_states" do
    belongs_to :resource, Contexla.Platform.Notifications.Resource
    field :condition_key, :string
    field :report_id, :string
    field :report_order, :integer
    field :report_fingerprint, :binary
    field :observed_at, :utc_datetime_usec
    field :valid_until, :utc_datetime_usec
    field :severity, :string
    field :episode_id, :binary_id
    field :status, Ecto.Enum, values: [:active, :cleared, :invalidated]
    field :content, :map, default: %{}
    field :due_at, :utc_datetime_usec
    field :reminder_count, :integer, default: 0
    field :suppression_count, :integer, default: 0
    field :suppression_reason, :string
    timestamps(type: :utc_datetime_usec)
  end

  def contact_allowed(state, policy, now) do
    cond do
      state.valid_until && not DateTime.after?(state.valid_until, now) ->
        {:error, :stale_observation}

      policy["severities"] != [] and state.severity not in policy["severities"] ->
        {:error, :severity_filtered}

      true ->
        :ok
    end
  end
end

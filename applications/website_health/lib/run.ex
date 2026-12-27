defmodule Contexla.Applications.WebsiteHealth.Run do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "runs" do
    field(:instance_id, :binary_id)
    field(:monitor_id, :binary_id)
    field(:actor_id, :string)
    field(:status, Ecto.Enum, values: [:queued, :running, :succeeded, :failed], default: :queued)
    field(:steps, :map, default: %{})
    field(:jobs_total, :integer)
    field(:jobs_completed, :integer, default: 0)
    field(:summary, :map)
    field(:started_at, :utc_datetime)
    field(:completed_at, :utc_datetime)
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :instance_id,
      :monitor_id,
      :actor_id,
      :status,
      :steps,
      :jobs_total,
      :jobs_completed,
      :summary,
      :started_at,
      :completed_at
    ])
    |> validate_required([:instance_id, :actor_id])
  end

  def status_changeset(run, attrs) do
    run
    |> cast(attrs, [
      :status,
      :steps,
      :jobs_total,
      :jobs_completed,
      :summary,
      :started_at,
      :completed_at
    ])
  end
end

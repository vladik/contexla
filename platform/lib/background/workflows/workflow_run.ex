defmodule Contexla.Platform.Background.Workflows.WorkflowRun do
  use Ecto.Schema

  import Ecto.Changeset

  alias Contexla.Platform.Applications.ApplicationInstance

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{}

  @statuses ~w(running done failed)a

  schema "background_workflow_runs" do
    field :type, :string
    field :status, Ecto.Enum, values: @statuses, default: :running
    field :jobs_total, :integer
    field :jobs_completed, :integer, default: 0
    field :metadata, :map, default: %{}
    field :error, :string
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    belongs_to :application_instance, ApplicationInstance

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def create_changeset(run, attrs) do
    run
    |> cast(attrs, [:type, :application_instance_id, :metadata, :started_at])
    |> validate_required([:type, :started_at])
    |> put_change(:status, :running)
  end
end

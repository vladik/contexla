defmodule Contexla.Applications.ContentFeeder.Run do
  @moduledoc "One fetch execution of a Feed."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @schema_prefix "content_feeder"

  @statuses ~w(running succeeded failed)a

  schema "runs" do
    field(:application_instance_id, :binary_id)
    field(:initiated_by_user_id, :binary_id)
    field(:status, Ecto.Enum, values: @statuses, default: :running)
    field(:entries_fetched, :integer, default: 0)
    field(:entries_new, :integer, default: 0)
    field(:entries_skipped, :integer, default: 0)
    field(:error, :map)
    field(:started_at, :utc_datetime)
    field(:completed_at, :utc_datetime)
    belongs_to(:feed, Contexla.Applications.ContentFeeder.Feed, foreign_key: :feed_id)
    timestamps(type: :utc_datetime)
  end

  def create_changeset(run, attrs) do
    run
    |> cast(attrs, [
      :feed_id,
      :application_instance_id,
      :initiated_by_user_id,
      :status,
      :started_at
    ])
    |> validate_required([:feed_id, :application_instance_id, :status])
  end

  def complete_changeset(run, attrs) do
    run
    |> cast(attrs, [
      :status,
      :entries_fetched,
      :entries_new,
      :entries_skipped,
      :error,
      :completed_at
    ])
    |> validate_required([:status, :completed_at])
  end
end

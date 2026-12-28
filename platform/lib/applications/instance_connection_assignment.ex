defmodule Contexla.Platform.Applications.InstanceConnectionAssignment do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "instance_connection_assignments" do
    field :instance_id, :binary_id
    field :connection_id, :binary_id

    timestamps(type: :utc_datetime, updated_at: false)
  end
end

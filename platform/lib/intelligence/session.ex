defmodule Contexla.Platform.Intelligence.Session do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Identity.User
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.Intelligence.Turn

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "intelligence_sessions" do
    belongs_to :user, User
    belongs_to :application_instance, Instance

    has_many :turns, Turn,
      foreign_key: :agent_session_id,
      preload_order: [asc: :inserted_at]

    field :provider_key, :string
    field :model, :string
    field :title, :string
    field :status, :string, default: "active"
    timestamps(type: :utc_datetime)
  end

  def changeset(session, attrs) do
    session
    |> cast(attrs, [:user_id, :application_instance_id, :provider_key, :model, :title, :status])
    |> validate_required([:user_id, :provider_key, :model])
    |> validate_inclusion(:status, ["active", "archived"])
  end
end

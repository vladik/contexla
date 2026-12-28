defmodule Contexla.Platform.Views.View do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Applications.Instance

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{}

  schema "views" do
    field :view_definition_id, :string
    field :name, :string
    field :slug, :string
    field :config, :map, default: %{}
    field :access_mode, Ecto.Enum, values: [:authenticated, :public], default: :authenticated
    field :published_at, :utc_datetime

    belongs_to :application_instance, Instance

    timestamps(type: :utc_datetime)
  end

  @doc "Changeset for creating a new View. Instance and definition are fixed at creation."
  def create_changeset(view, attrs) do
    view
    |> cast(attrs, [
      :application_instance_id,
      :view_definition_id,
      :name,
      :slug,
      :config,
      :access_mode
    ])
    |> validate_required([:application_instance_id, :view_definition_id, :name, :slug])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_slug()
    |> unique_constraint(:slug)
  end

  @doc "Changeset for updating settings. Instance and definition are immutable after creation."
  def update_changeset(view, attrs) do
    view
    |> cast(attrs, [:name, :slug, :config, :access_mode])
    |> validate_required([:name, :slug])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_slug()
    |> unique_constraint(:slug)
  end

  defp validate_slug(changeset) do
    changeset
    |> validate_length(:slug, min: 2, max: 60)
    |> validate_format(:slug, ~r/\A[a-z0-9][a-z0-9\-]*[a-z0-9]\z/,
      message: "must be lowercase letters, numbers and hyphens; no leading/trailing hyphen"
    )
  end
end

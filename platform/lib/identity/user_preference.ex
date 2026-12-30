defmodule Contexla.Platform.Identity.UserPreference do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key false
  @foreign_key_type :binary_id

  schema "user_preferences" do
    belongs_to :user, Contexla.Platform.Identity.User
    field :key, :string
    field :value, :map, default: %{}
    field :updated_at, :utc_datetime
  end

  def changeset(pref, attrs) do
    pref
    |> cast(attrs, [:key, :value])
    |> validate_required([:key, :value])
    |> validate_length(:key, min: 1, max: 100)
  end
end

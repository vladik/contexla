defmodule Contexla.Platform.Identity.UserBookmark do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "user_bookmarks" do
    belongs_to :user, Contexla.Platform.Identity.User
    field :url, :string
    field :name, :string
    field :position, :integer

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(bookmark, attrs) do
    bookmark
    |> cast(attrs, [:url, :name, :position])
    |> validate_required([:url, :name, :position])
    |> validate_length(:name, min: 1, max: 100)
    |> validate_length(:url, min: 1, max: 2000)
    |> validate_format(:url, ~r|^/|, message: "must be a relative platform path")
    |> unique_constraint(:url, name: :user_bookmarks_user_id_url_index)
  end
end

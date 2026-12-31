defmodule Contexla.Platform.Categorization.Tag do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{}

  schema "tags" do
    field :name, :string
    field :normalized_name, :string

    timestamps(type: :utc_datetime)
  end

  @doc "Canonical normalization: trim, collapse whitespace, lowercase."
  def normalize_name(name) when is_binary(name) do
    name
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
    |> String.downcase()
  end

  def normalize_name(_), do: nil

  def changeset(tag, attrs) do
    tag
    |> cast(attrs, [:name])
    |> validate_required([:name])
    |> normalize_name_field()
    |> validate_length(:name, min: 1, max: 64)
    |> validate_format(:name, ~r/\A[^\x00-\x1F\x7F]+\z/u,
      message: "must not contain control characters"
    )
    |> validate_normalized_name()
    |> unique_constraint(:normalized_name)
  end

  # Trim and collapse whitespace in the display name, then derive normalized_name.
  defp normalize_name_field(changeset) do
    case get_change(changeset, :name) do
      nil ->
        changeset

      raw ->
        display = raw |> String.trim() |> String.replace(~r/\s+/, " ")

        changeset
        |> put_change(:name, display)
        |> put_change(:normalized_name, String.downcase(display))
    end
  end

  defp validate_normalized_name(changeset) do
    case get_change(changeset, :normalized_name) do
      nil -> changeset
      "" -> add_error(changeset, :name, "must not be blank after normalization")
      _ -> changeset
    end
  end
end

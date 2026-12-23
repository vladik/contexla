defmodule Contexla.Platform.Api.Token do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @valid_scopes ~w(platform instance)

  schema "api_tokens" do
    field :name, :string
    field :token_hash, :string
    field :token_prefix, :string
    field :scope, :string, default: "platform"
    field :instance_id, :binary_id
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :token_hash, :token_prefix, :scope, :instance_id])
    |> validate_required([:name, :token_hash, :token_prefix, :scope])
    |> validate_inclusion(:scope, @valid_scopes)
    |> validate_instance_scope()
    |> unique_constraint(:token_hash)
  end

  defp validate_instance_scope(changeset) do
    case get_field(changeset, :scope) do
      "instance" -> validate_required(changeset, [:instance_id])
      _ -> changeset
    end
  end
end

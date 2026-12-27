defmodule Contexla.Platform.Identity.ApiToken do
  use Ecto.Schema
  import Ecto.Changeset

  @hash_algorithm :sha256
  @rand_size 32
  @prefix "ctx_"

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "api_tokens" do
    field :name, :string
    field :token_hash, :string
    field :token_prefix, :string
    field :scope, :string, default: "platform"
    field :instance_id, :binary_id
    field :last_used_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def build(name, opts \\ []) do
    raw_bytes = :crypto.strong_rand_bytes(@rand_size)
    hashed = :crypto.hash(@hash_algorithm, raw_bytes) |> Base.encode16(case: :lower)
    encoded = Base.url_encode64(raw_bytes, padding: false)
    raw_token = @prefix <> encoded
    token_prefix = String.slice(raw_token, 0, 8)

    scope = Keyword.get(opts, :scope, "platform")
    instance_id = Keyword.get(opts, :instance_id)

    record = %__MODULE__{
      name: name,
      token_hash: hashed,
      token_prefix: token_prefix,
      scope: scope,
      instance_id: instance_id
    }

    {raw_token, record}
  end

  def hash_token(@prefix <> encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, decoded} ->
        {:ok, :crypto.hash(@hash_algorithm, decoded) |> Base.encode16(case: :lower)}

      :error ->
        :error
    end
  end

  def hash_token(_), do: :error

  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :last_used_at])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 100)
  end
end

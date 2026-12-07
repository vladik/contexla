defmodule Contexla.Platform.Accounts.ApiToken do
  use Ecto.Schema
  import Ecto.Changeset

  @hash_algorithm :sha256
  @rand_size 32
  @prefix "ctx_"

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "api_tokens" do
    field :token, :binary
    field :name, :string
    field :prefix, :string
    field :last_used_at, :utc_datetime
    field :expires_at, :utc_datetime
    field :revoked_at, :utc_datetime
    belongs_to :user, Contexla.Platform.Accounts.User

    timestamps(type: :utc_datetime, updated_at: false)
  end

  @doc """
  Builds a new API token for a user.

  Returns `{raw_token, record}` where `raw_token` is a prefixed Base64url string
  shown to the user exactly once. The record stores the SHA256 hash and display prefix.
  """
  def build(user, name, opts \\ []) do
    raw_bytes = :crypto.strong_rand_bytes(@rand_size)
    hashed = :crypto.hash(@hash_algorithm, raw_bytes)
    encoded = Base.url_encode64(raw_bytes, padding: false)
    raw_token = @prefix <> encoded
    prefix = String.slice(raw_token, 0, 8)

    expires_at = Keyword.get(opts, :expires_at)

    record = %__MODULE__{
      token: hashed,
      name: name,
      prefix: prefix,
      expires_at: expires_at,
      user_id: user.id
    }

    {raw_token, record}
  end

  @doc "Verifies a raw API token string, returning the hashed binary or :error."
  def hash_token(@prefix <> encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, decoded} -> {:ok, :crypto.hash(@hash_algorithm, decoded)}
      :error -> :error
    end
  end

  def hash_token(_), do: :error

  def changeset(token, attrs) do
    token
    |> cast(attrs, [:name, :expires_at, :revoked_at, :last_used_at])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 100)
  end
end

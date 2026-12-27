defmodule Contexla.Platform.Secrets.Secret do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Secrets.{EncryptedMap, Usage}

  @max_payload_bytes 65_536

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @derive {Inspect, except: [:encrypted_value]}

  schema "secrets" do
    field :name, :string
    field :description, :string
    field :encrypted_value, EncryptedMap, redact: true
    field :version, :integer, default: 1
    field :expires_at, :utc_datetime
    field :disabled_at, :utc_datetime
    field :created_by_user_id, :binary_id

    has_many :usages, Usage

    timestamps(type: :utc_datetime)
  end

  def create_changeset(secret, attrs, payload) when is_map(payload) do
    secret
    |> cast(attrs, [:name, :description, :expires_at, :created_by_user_id])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:description, max: 500)
    |> validate_future(:expires_at)
    |> unique_constraint(:name)
    |> put_encrypted_value(payload)
  end

  def replace_changeset(secret, payload) when is_map(payload) do
    secret
    |> optimistic_lock(:version)
    |> change(version: secret.version + 1)
    |> put_encrypted_value(payload)
  end

  def metadata_changeset(secret, attrs) do
    secret
    |> cast(attrs, [:name, :description, :expires_at])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:description, max: 500)
    |> validate_future(:expires_at)
    |> unique_constraint(:name)
  end

  defp put_encrypted_value(changeset, payload) do
    case Jason.encode(payload) do
      {:ok, encoded} ->
        if byte_size(encoded) > @max_payload_bytes,
          do: add_error(changeset, :encrypted_value, "payload exceeds maximum size"),
          else: put_change(changeset, :encrypted_value, payload)

      {:error, _} ->
        add_error(changeset, :encrypted_value, "payload is not JSON-serializable")
    end
  end

  defp validate_future(changeset, field) do
    validate_change(changeset, field, fn field, value ->
      if DateTime.compare(value, DateTime.utc_now(:second)) == :gt,
        do: [],
        else: [{field, "must be in the future"}]
    end)
  end
end

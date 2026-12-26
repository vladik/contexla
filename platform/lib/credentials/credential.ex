defmodule Contexla.Platform.Credentials.Credential do
  use Ecto.Schema
  import Ecto.Changeset

  alias Contexla.Platform.Types.EctoEncryptedMap

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Generic encrypted credential entry.
  #
  # Credential references follow the "$secret:<uuid>" convention. Applications
  # store that string in their config fields; the DispatchWorker resolves it at
  # tool execution time — the actual value is never at rest in plaintext.
  #
  # resource_type and resource_id are informational (audit, cleanup). The actual
  # secret is in `value` under the key "v": %{"v" => "actualvalue"}.

  schema "platform_credentials" do
    field :resource_type, :string
    field :resource_id, :binary_id
    field :key, :string
    field :value, EctoEncryptedMap
    # Empty list means shared — accessible to any instance. Non-empty restricts to listed IDs.
    field :authorized_instance_ids, {:array, :binary_id}, default: []
    field :expires_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(cred, attrs) do
    cred
    |> cast(attrs, [:resource_type, :resource_id, :key, :value, :expires_at, :authorized_instance_ids])
    |> validate_required([:resource_type, :key, :value])
    |> validate_length(:resource_type, min: 1, max: 100)
    |> validate_length(:key, min: 1, max: 100)
  end
end

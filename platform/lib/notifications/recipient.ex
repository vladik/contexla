defmodule Contexla.Platform.Notifications.Recipient do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @valid_channels ~w(email webhook_url)

  schema "notification_recipients" do
    field :channel, :string
    field :address, :string
    field :verified_at, :utc_datetime
    field :verification_token, :string

    belongs_to :group, Contexla.Platform.Notifications.Group

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(recipient, attrs) do
    recipient
    |> cast(attrs, [:group_id, :channel, :address, :verified_at, :verification_token])
    |> validate_required([:group_id, :channel, :address])
    |> validate_inclusion(:channel, @valid_channels)
    |> validate_address()
  end

  defp validate_address(changeset) do
    case get_field(changeset, :channel) do
      "email" ->
        validate_format(changeset, :address, ~r/^[^\s@]+@[^\s@]+\.[^\s@]+$/,
          message: "must be a valid email address"
        )

      "webhook_url" ->
        validate_format(changeset, :address, ~r/^https?:\/\/.+/,
          message: "must be a valid HTTP or HTTPS URL"
        )

      _ ->
        changeset
    end
  end

end

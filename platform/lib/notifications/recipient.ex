defmodule Contexla.Platform.Notifications.Recipient do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @valid_channels ~w(email webhook_url)

  # signing_secret column exists in the DB (nullable) but is not part of this
  # schema. The signing secret lives exclusively in the Secrets domain. The column
  # will be dropped in the Phase 6 cleanup migration (20261229000004).
  # address is kept: email recipients store their email address there.

  schema "notification_recipients" do
    field :channel, :string
    field :address, :string
    field :signing_prefix, :string

    belongs_to :group, Contexla.Platform.Notifications.Group

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(recipient, attrs) do
    recipient
    |> cast(attrs, [:group_id, :channel, :address, :signing_prefix])
    |> validate_required([:group_id, :channel, :address])
    |> validate_inclusion(:channel, @valid_channels)
    |> validate_address()
    |> foreign_key_constraint(:group_id)
    |> unique_constraint([:group_id, :channel, :address],
      message: "already exists in this group"
    )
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

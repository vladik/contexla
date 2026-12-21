defmodule Contexla.Platform.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :role, Ecto.Enum, values: [:admin, :operator], default: :operator
    field :is_owner, :boolean, default: false
    field :must_change_password, :boolean, default: false
    field :authenticated_at, :utc_datetime, virtual: true

    timestamps(type: :utc_datetime)
  end

  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      |> validate_length(:email, max: 160)

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unique_constraint(:email)
      |> validate_email_changed()
    else
      changeset
    end
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  def clear_must_change_password(changeset) do
    put_change(changeset, :must_change_password, false)
  end

  def admin_create_changeset(user, attrs) do
    user
    |> cast(attrs, [:email, :password, :role])
    |> validate_email([])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password([])
    |> validate_inclusion(:role, [:admin, :operator], message: "must be admin or operator")
    |> put_change(:must_change_password, true)
    |> put_change(:confirmed_at, DateTime.utc_now(:second))
  end

  def bootstrap_admin_changeset(user, attrs) do
    user
    |> cast(attrs, [:email, :password])
    |> validate_email([])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password([])
    |> put_change(:role, :admin)
    |> put_change(:is_owner, true)
    |> put_change(:must_change_password, true)
    |> put_change(:confirmed_at, DateTime.utc_now(:second))
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      |> put_change(:hashed_password, Pbkdf2.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  def valid_password?(
        %Contexla.Platform.Accounts.User{hashed_password: hashed_password},
        password
      )
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Pbkdf2.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Pbkdf2.no_user_verify()
    false
  end

end

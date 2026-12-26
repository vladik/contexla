defmodule Contexla.Platform.Tools.Invocation do
  @moduledoc "One tracked execution of a registered Tool."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t :: %__MODULE__{}

  schema "tool_invocations" do
    field :tool_id, :string
    field :tool_version, :string
    field :actor_user_id, :binary_id
    field :application_instance_id, :binary_id
    field :input, :map, default: %{}
    field :output, :map
    field :status, Ecto.Enum,
      values: [:pending, :running, :succeeded, :failed],
      default: :pending
    field :error, :map
    field :started_at, :utc_datetime
    field :completed_at, :utc_datetime

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def create_changeset(inv, attrs) do
    inv
    |> cast(attrs, [:tool_id, :tool_version, :actor_user_id, :application_instance_id, :input])
    |> validate_required([:tool_id, :tool_version, :application_instance_id, :input])
    |> put_change(:status, :pending)
  end

  def status_changeset(inv, status, extra \\ %{}) do
    inv
    |> cast(Map.put(extra, :status, status), [:status, :output, :error, :started_at, :completed_at])
    |> validate_required([:status])
  end

  @doc """
  Splits a tool input map into a sanitized version (safe to persist) and extracted
  credentials (must not be stored in the invocation record).

  Returns `{sanitized_input, credentials}`. Credential keys removed from the stored
  input: `auth.password`, `auth.token`. Cookie values are also redacted.
  The `credentials` map mirrors the original structure and can be injected back at
  execution time by the dispatch worker.
  """
  def extract_credentials(input) when is_map(input) do
    {auth_safe, auth_creds} =
      case Map.get(input, "auth") do
        auth when is_map(auth) ->
          cred_keys = ["password", "token"]
          creds = Map.take(auth, cred_keys)
          safe = Map.drop(auth, cred_keys)
          {safe, if(map_size(creds) > 0, do: auth, else: nil)}

        _ ->
          {nil, nil}
      end

    {cookie_safe, cookie_creds} =
      case Map.get(input, "cookies") do
        cookies when is_list(cookies) ->
          has_values = Enum.any?(cookies, &Map.has_key?(&1, "value"))
          safe = Enum.map(cookies, &Map.delete(&1, "value"))
          {safe, if(has_values, do: cookies, else: nil)}

        _ ->
          {nil, nil}
      end

    sanitized =
      input
      |> then(fn i -> if auth_safe, do: Map.put(i, "auth", auth_safe), else: i end)
      |> then(fn i -> if cookie_safe, do: Map.put(i, "cookies", cookie_safe), else: i end)

    credentials =
      %{}
      |> then(fn c -> if auth_creds, do: Map.put(c, "auth", auth_creds), else: c end)
      |> then(fn c -> if cookie_creds, do: Map.put(c, "cookies", cookie_creds), else: c end)

    {sanitized, credentials}
  end

  def extract_credentials(input), do: {input, %{}}
end

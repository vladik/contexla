defmodule Contexla.Platform.System.Settings do
  @moduledoc "Key/value store for platform-level runtime configuration."

  import Ecto.Query

  alias Contexla.Platform.Repo

  @type key :: String.t()

  def get(key) when is_binary(key) do
    case Repo.one(from s in "platform_settings", where: s.key == ^key, select: s.value) do
      nil -> nil
      value -> value
    end
  end

  def set(key, value) when is_binary(key) and is_binary(value) do
    now = DateTime.utc_now(:second)

    Repo.insert_all(
      "platform_settings",
      [%{key: key, value: value, updated_at: now}],
      on_conflict: {:replace, [:value, :updated_at]},
      conflict_target: :key
    )

    :ok
  end

  def set(key, nil) when is_binary(key) do
    Repo.delete_all(from s in "platform_settings", where: s.key == ^key)
    :ok
  end
end

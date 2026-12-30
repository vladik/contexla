defmodule Contexla.Platform.Identity.Preferences do
  alias Contexla.Platform.{Repo, Identity.UserPreference}

  def get(user_id, key, default \\ %{}) do
    case Repo.get_by(UserPreference, user_id: user_id, key: key) do
      nil -> default
      pref -> pref.value
    end
  end

  def put(user_id, key, value) when is_map(value) do
    now = DateTime.utc_now(:second)

    Repo.insert(
      %UserPreference{user_id: user_id, key: key, value: value, updated_at: now},
      on_conflict: [set: [value: value, updated_at: now]],
      conflict_target: [:user_id, :key]
    )
  end
end

defmodule Contexla.Platform.Identity.Bookmarks do
  import Ecto.Query

  alias Contexla.Platform.{Repo, Identity.UserBookmark}

  def list(user_id) do
    UserBookmark
    |> where([b], b.user_id == ^user_id)
    |> order_by([b], asc: b.position, asc: b.inserted_at)
    |> Repo.all()
  end

  def find(user_id, url) do
    Repo.get_by(UserBookmark, user_id: user_id, url: url)
  end

  def add(user_id, url, name) do
    next_pos = next_position(user_id)

    %UserBookmark{user_id: user_id}
    |> UserBookmark.changeset(%{url: url, name: name, position: next_pos})
    |> Repo.insert()
  end

  def remove(user_id, bookmark_id) do
    case Repo.get_by(UserBookmark, id: bookmark_id, user_id: user_id) do
      nil -> {:error, :not_found}
      bookmark -> Repo.delete(bookmark)
    end
  end

  def rename(user_id, bookmark_id, name) do
    case Repo.get_by(UserBookmark, id: bookmark_id, user_id: user_id) do
      nil ->
        {:error, :not_found}

      bookmark ->
        bookmark
        |> UserBookmark.changeset(%{name: String.trim(name), position: bookmark.position})
        |> Repo.update()
    end
  end

  def move_up(user_id, bookmark_id) do
    bookmarks = list(user_id)
    idx = Enum.find_index(bookmarks, &(&1.id == bookmark_id))

    if idx && idx > 0 do
      swap_positions(bookmarks, idx, idx - 1)
    end

    :ok
  end

  def move_down(user_id, bookmark_id) do
    bookmarks = list(user_id)
    idx = Enum.find_index(bookmarks, &(&1.id == bookmark_id))

    if idx && idx < length(bookmarks) - 1 do
      swap_positions(bookmarks, idx, idx + 1)
    end

    :ok
  end

  def reorder(user_id, ordered_ids) do
    ordered_ids
    |> Enum.with_index()
    |> Enum.each(fn {id, pos} ->
      Repo.update_all(
        from(b in UserBookmark, where: b.id == ^id and b.user_id == ^user_id),
        set: [position: pos]
      )
    end)

    :ok
  end

  defp next_position(user_id) do
    case Repo.aggregate(
           from(b in UserBookmark, where: b.user_id == ^user_id),
           :max,
           :position
         ) do
      nil -> 0
      max -> max + 1
    end
  end

  defp swap_positions(bookmarks, idx_a, idx_b) do
    bm_a = Enum.at(bookmarks, idx_a)
    bm_b = Enum.at(bookmarks, idx_b)
    pos_a = bm_a.position
    pos_b = bm_b.position

    Repo.update_all(
      from(b in UserBookmark, where: b.id == ^bm_a.id),
      set: [position: pos_b]
    )

    Repo.update_all(
      from(b in UserBookmark, where: b.id == ^bm_b.id),
      set: [position: pos_a]
    )
  end
end

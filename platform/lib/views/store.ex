defmodule Contexla.Platform.Views.Store do
  import Ecto.Query

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Views.View

  def list_all do
    View
    |> order_by([v], asc: v.name)
    |> Repo.all()
  end

  def get(id) do
    Repo.get(View, id)
  end

  def get_by_slug(slug) do
    Repo.get_by(View, slug: slug)
  end

  def insert(attrs) do
    %View{}
    |> View.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Update settings inside a row lock. Returns `{:error, :already_published}` if
  the view is currently published (checked inside the transaction).

  `validate_fn.(locked_view)` is called on the locked row and must return
  `{:ok, final_attrs}` to proceed or `{:error, reason}` to abort.
  """
  def update(id, validate_fn) when is_function(validate_fn, 1) do
    Repo.transaction(fn ->
      view =
        View
        |> where([v], v.id == ^id)
        |> lock("FOR UPDATE")
        |> Repo.one()

      cond do
        is_nil(view) ->
          Repo.rollback(:not_found)

        not is_nil(view.published_at) ->
          Repo.rollback(:already_published)

        true ->
          case validate_fn.(view) do
            {:ok, final_attrs} ->
              case view |> View.update_changeset(final_attrs) |> Repo.update() do
                {:ok, updated} -> updated
                {:error, cs} -> Repo.rollback(cs)
              end

            {:error, reason} ->
              Repo.rollback(reason)
          end
      end
    end)
  end

  @doc """
  Publish a View: row-locked, sets published_at. Fails if already published.

  `validate_fn.(locked_view)` is called inside the transaction on the locked row.
  Return `:ok` to proceed, `{:error, reason}` to abort.
  """
  def publish(id, validate_fn) do
    Repo.transaction(fn ->
      view =
        View
        |> where([v], v.id == ^id)
        |> lock("FOR UPDATE")
        |> Repo.one()

      cond do
        is_nil(view) ->
          Repo.rollback(:not_found)

        not is_nil(view.published_at) ->
          Repo.rollback(:already_published)

        true ->
          case validate_fn.(view) do
            :ok ->
              now = DateTime.utc_now() |> DateTime.truncate(:second)

              case view |> Ecto.Changeset.change(published_at: now) |> Repo.update() do
                {:ok, updated} -> updated
                {:error, cs} -> Repo.rollback(cs)
              end

            {:error, reason} ->
              Repo.rollback(reason)
          end
      end
    end)
  end

  @doc "Unpublish a View: row-locked, clears published_at. Fails if not published."
  def unpublish(id) do
    Repo.transaction(fn ->
      view =
        View
        |> where([v], v.id == ^id)
        |> lock("FOR UPDATE")
        |> Repo.one()

      cond do
        is_nil(view) ->
          Repo.rollback(:not_found)

        is_nil(view.published_at) ->
          Repo.rollback(:not_published)

        true ->
          case view |> Ecto.Changeset.change(published_at: nil) |> Repo.update() do
            {:ok, updated} -> updated
            {:error, cs} -> Repo.rollback(cs)
          end
      end
    end)
  end

  @doc "Delete a View inside a row lock."
  def delete(id) do
    Repo.transaction(fn ->
      view =
        View
        |> where([v], v.id == ^id)
        |> lock("FOR UPDATE")
        |> Repo.one()

      if is_nil(view) do
        Repo.rollback(:not_found)
      else
        case Repo.delete(view) do
          {:ok, _} -> :ok
          {:error, cs} -> Repo.rollback(cs)
        end
      end
    end)
  end
end

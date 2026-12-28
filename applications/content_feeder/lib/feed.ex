defmodule Contexla.Applications.ContentFeeder.Feed do
  @moduledoc "A configured content feed pulled on a schedule or via webhook."

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  @schema_prefix "content_feeder"

  @feed_types ~w(rss atom json webhook)a
  @statuses ~w(active paused)a

  schema "feeds" do
    field(:application_instance_id, :binary_id)
    field(:name, :string)
    field(:url, :string)
    field(:source_type, Ecto.Enum, values: @feed_types, default: :rss)
    field(:status, Ecto.Enum, values: @statuses, default: :active)
    field(:source_connection_id, :binary_id)
    field(:destination_connection_id, :binary_id)
    field(:destination_path, :string)
    field(:notification_group_id, :binary_id)
    field(:cron_expression, :string)
    field(:require_approval, :boolean, default: false)
    field(:content_selectors, :map, default: %{})
    field(:entry_count, :integer, default: 0)
    field(:last_fetched_at, :utc_datetime)
    field(:settings, :map, default: %{})
    field(:field_mappings, {:array, :map}, default: [])
    field(:filter_rules, {:array, :map}, default: [])
    has_many(:entries, Contexla.Applications.ContentFeeder.Entry, foreign_key: :feed_id)
    has_many(:runs, Contexla.Applications.ContentFeeder.Run, foreign_key: :feed_id)
    timestamps(type: :utc_datetime)
  end

  @castable ~w(
    application_instance_id name url source_type status
    source_connection_id destination_connection_id destination_path
    notification_group_id cron_expression require_approval content_selectors settings
    field_mappings filter_rules
  )a

  def create_changeset(feed, attrs) do
    feed
    |> cast(nilify_empty_ids(attrs), @castable)
    |> validate_required([:application_instance_id, :name, :source_type])
    |> validate_length(:name, min: 1, max: 255)
    |> validate_url_unless_webhook()
    |> unique_constraint([:application_instance_id, :name])
  end

  def update_changeset(feed, attrs) do
    feed
    |> cast(nilify_empty_ids(attrs), @castable -- [:application_instance_id])
    |> validate_required([:name, :source_type])
    |> validate_length(:name, min: 1, max: 255)
    |> validate_url_unless_webhook()
    |> unique_constraint([:application_instance_id, :name])
  end

  def status_changeset(feed, attrs) do
    feed
    |> cast(attrs, [:status, :last_fetched_at, :entry_count])
    |> validate_required([:status])
  end

  defp validate_url_unless_webhook(changeset) do
    case get_field(changeset, :source_type) do
      :webhook ->
        changeset

      _ ->
        has_connection = not is_nil(get_field(changeset, :source_connection_id))

        changeset
        |> validate_required([:url])
        |> then(fn cs ->
          if has_connection,
            do: cs,
            else: validate_format(cs, :url, ~r/^https?:\/\/.+/)
        end)
    end
  end

  defp nilify_empty_ids(attrs) when is_map(attrs) do
    Enum.reduce(
      ~w(source_connection_id destination_connection_id notification_group_id),
      attrs,
      fn key, acc ->
        case Map.get(acc, key) do
          "" -> Map.put(acc, key, nil)
          _ -> acc
        end
      end
    )
  end
end

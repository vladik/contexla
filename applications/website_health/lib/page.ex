defmodule Contexla.Applications.WebsiteHealth.Page do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "pages" do
    field :instance_id, :binary_id
    field :monitor_id, :binary_id
    field :name, :string
    field :path, :string
    field :url, :string

    # Legacy field — replaced by checks JSONB
    field :rules, {:array, :map}, default: []
    field :location, :string

    # Aggregate health derived from health_slots for this page
    field :health_state, Ecto.Enum, values: [:healthy, :degraded, :failed, :unknown]

    # Typed check definitions (supplement monitor global_checks for this page)
    field :checks, {:array, :map}, default: []

    # Crawl configuration
    field :crawl_config, :map, default: %{}

    # Profile overrides — nil means inherit from monitor
    field :session_profile_id, :binary_id
    field :identity_id, :binary_id
    field :browser_profile_ids, {:array, :binary_id}

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(page, attrs) do
    page
    |> cast(attrs, [
      :instance_id, :monitor_id, :name, :path, :url, :rules, :location,
      :health_state, :checks, :crawl_config,
      :session_profile_id, :identity_id, :browser_profile_ids
    ])
    |> validate_required([:instance_id, :monitor_id, :name, :path])
    |> validate_length(:name, min: 1, max: 200)
    |> validate_length(:path, min: 1, max: 1000)
  end
end

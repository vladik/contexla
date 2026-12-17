defmodule Contexla.Applications.WebsiteHealth.CheckResult do
  use Ecto.Schema
  import Ecto.Changeset

  @schema_prefix "contexla_website_health"
  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "check_results" do
    field :page_id, :binary_id
    field :instance_id, :binary_id
    field :run_id, :binary_id
    field :profile_name, :string
    field :url, :string
    field :status, Ecto.Enum, values: [:healthy, :failing]
    field :response_time_ms, :integer
    field :error, :string
    field :accessibility_violations_count, :integer
    field :broken_links_count, :integer
    field :console_errors_present, :boolean
    field :screenshot_s3_key, :string
    field :partial, :boolean, default: false
    field :assertion_results, {:array, :map}, default: []
    field :checked_at, :utc_datetime
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(result, attrs) do
    result
    |> cast(attrs, [
      :page_id, :instance_id, :run_id, :profile_name, :url,
      :status, :response_time_ms, :error,
      :accessibility_violations_count, :broken_links_count,
      :console_errors_present, :screenshot_s3_key, :partial,
      :assertion_results, :checked_at
    ])
    |> validate_required([:page_id, :instance_id, :status, :checked_at])
  end
end

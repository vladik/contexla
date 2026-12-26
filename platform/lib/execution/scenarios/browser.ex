defmodule Contexla.Platform.Execution.Scenarios.Browser do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Reusable, versioned sequence of browser actions.
  #
  # Step map keys: type, selector, url, value, key, condition, script,
  #                timeout_ms, screenshot_on_fail
  # Step types: navigate, wait_for, fill, click, press, assert,
  #             execute_js, listen_network, wait_for_network
  #
  # version is incremented on each update. Execution records the version
  # number (or a full snapshot) used in each Run for auditability.

  schema "scenario_browsers" do
    field :instance_id, :binary_id
    field :name, :string
    field :description, :string
    field :steps, {:array, :map}, default: []
    field :variables, :map, default: %{}
    field :version, :integer, default: 1

    timestamps(type: :utc_datetime)
  end

  def changeset(scenario, attrs) do
    scenario
    |> cast(attrs, [:instance_id, :name, :description, :steps, :variables])
    |> validate_required([:instance_id, :name])
    |> validate_length(:name, min: 1, max: 200)
    |> unique_constraint([:instance_id, :name])
  end

  def update_changeset(scenario, attrs) do
    scenario
    |> cast(attrs, [:name, :description, :steps, :variables])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 200)
    |> unique_constraint([:instance_id, :name])
    |> increment_version()
  end

  defp increment_version(changeset) do
    put_change(changeset, :version, (get_field(changeset, :version) || 1) + 1)
  end
end

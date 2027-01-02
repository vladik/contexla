defmodule Contexla.Platform.Notifications.Policy do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "notification_policies" do
    field :key, :string
    field :name, :string
    field :settings, :map, default: %{}
    field :revision, :integer, default: 1
    timestamps(type: :utc_datetime_usec)
  end

  def changeset(policy, attrs) do
    policy
    |> Ecto.Changeset.cast(attrs, [:name, :settings])
    |> Ecto.Changeset.validate_required([:name])
    |> Ecto.Changeset.validate_length(:name, max: 120)
    |> Ecto.Changeset.unique_constraint(:name)
  end

  @defaults %{
    "enabled" => true,
    "event_outcomes" => ["success", "failure", "informational"],
    "event_types" => [],
    "severities" => [],
    "opening" => true,
    "recovery" => true,
    "reminders_enabled" => false,
    "reminder_interval_seconds" => 14_400,
    "max_reminders" => 3,
    "max_delivery_attempts" => 3
  }
  @booleans ~w(enabled opening recovery reminders_enabled)
  @outcomes ~w(success failure informational)

  def validate(settings, scope) when is_map(settings) do
    with nil <- Enum.find(settings, fn {key, value} -> not valid_field?(key, value, scope) end) do
      :ok
    else
      {key, _value} when is_binary(key) and byte_size(key) <= 80 ->
        {:error, {:invalid_setting, key}}

      _ ->
        {:error, :invalid_settings}
    end
  end

  def validate(_settings, _scope), do: {:error, :invalid_settings}

  def effective(%__MODULE__{settings: settings}, overrides, capabilities, now) do
    settings = Map.merge(@defaults, settings)
    effective = Map.merge(settings, overrides)
    types = Map.keys(Map.get(capabilities, "event_types", %{}))

    cond do
      effective["event_types"] -- types != [] ->
        {:error, :unsupported_event_type}

      effective["reminders_enabled"] and capabilities["reminders"] != true ->
        {:error, :reminders_unsupported}

      true ->
        enabled = settings["enabled"] and effective["enabled"] and not muted?(effective, now)
        {:ok, Map.put(effective, "delivery_enabled", enabled)}
    end
  end

  defp muted?(%{"muted_until" => value}, now) do
    case DateTime.from_iso8601(value) do
      {:ok, deadline, 0} -> DateTime.after?(deadline, now)
      _ -> false
    end
  end

  defp muted?(_settings, _now), do: false

  defp valid_field?(name, value, _scope) when name in @booleans, do: is_boolean(value)

  defp valid_field?("max_delivery_attempts", value, _scope),
    do: is_integer(value) and value in 1..10

  defp valid_field?("max_reminders", value, _scope), do: is_integer(value) and value in 1..10

  defp valid_field?("reminder_interval_seconds", value, _scope),
    do: is_integer(value) and value in 900..604_800

  defp valid_field?("event_outcomes", values, _scope) when is_list(values),
    do: length(values) <= 3 and Enum.all?(values, &(&1 in @outcomes))

  defp valid_field?(field, values, _scope)
       when field in ~w(event_types severities) and is_list(values),
       do: length(values) <= 32 and Enum.all?(values, &valid_name?/1)

  defp valid_field?("muted_until", value, :resource)
       when is_binary(value) and byte_size(value) <= 40,
       do: match?({:ok, _, 0}, DateTime.from_iso8601(value))

  defp valid_field?(_name, _value, _scope), do: false

  defp valid_name?(name),
    do:
      is_binary(name) and byte_size(name) in 1..80 and Regex.match?(~r/^[a-z][a-z0-9_.-]*$/, name)
end

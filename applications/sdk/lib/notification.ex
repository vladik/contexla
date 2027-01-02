defmodule Contexla.Applications.Sdk.Notification do
  @moduledoc """
  Producer inputs for shared Notifications. Source in this contract is an owning
  Application resource, never a recipient or a delivery address.
  """

  @type source :: %{type: String.t(), id: String.t()}
  @type action :: :read | :configure | :deactivate | :reactivate | :retire | :report
  @type capabilities :: %{
          optional(String.t()) => map() | boolean() | String.t()
        }

  def valid_text?(value, limit) do
    is_binary(value) and byte_size(value) in 1..limit and String.valid?(value) and
      not String.contains?(value, <<0>>)
  end

  def validate_capabilities(%{} = capabilities) do
    events = Map.get(capabilities, "event_types", %{})
    conditions = Map.get(capabilities, "conditions", false)
    reminders = Map.get(capabilities, "reminders", false)
    freshness = Map.get(capabilities, "freshness")

    if Map.keys(capabilities) -- ~w(event_types conditions reminders freshness) == [] and
         is_map(events) and map_size(events) <= 32 and
         Enum.all?(events, fn {type, class} ->
           identifier?(type) and class in ~w(ordinary routine start)
         end) and
         is_boolean(conditions) and is_boolean(reminders) and
         ((not conditions and is_nil(freshness) and not reminders) or
            (conditions and freshness in ~w(lifecycle periodic))) do
      {:ok,
       %{
         "event_types" => events,
         "conditions" => conditions,
         "reminders" => reminders,
         "freshness" => freshness
       }}
    else
      {:error, :invalid_notification_capabilities}
    end
  end

  def validate_capabilities(_), do: {:error, :invalid_notification_capabilities}

  @type content :: %{
          required(:subject) => String.t(),
          required(:body) => String.t(),
          optional(:html) => String.t(),
          optional(:metadata) => map(),
          optional(:links) => [%{kind: atom(), id: String.t()}]
        }
  @type event :: %{
          required(:id) => String.t(),
          required(:type) => String.t(),
          required(:outcome) => :success | :failure | :informational,
          required(:classification) => :ordinary | :routine | :start,
          required(:occurred_at) => DateTime.t(),
          required(:content) => content(),
          optional(:routing_stamp) => map(),
          optional(:severity) => String.t()
        }
  @type condition :: %{
          required(:id) => String.t(),
          required(:key) => String.t(),
          required(:order) => pos_integer(),
          required(:status) => :active | :cleared | :invalidated,
          required(:observed_at) => DateTime.t(),
    optional(:valid_until) => DateTime.t(),
          optional(:severity) => String.t(),
          optional(:reason) => String.t(),
          optional(:content) => content()
        }

  @type report_result ::
          {:ok, :unconfigured | :duplicate | :stale | %{intent_id: String.t(), state: :accepted}}
          | {:error, term()}

  def validate_event(
        %{
          id: id,
          type: type,
          outcome: outcome,
          classification: classification,
          occurred_at: occurred_at,
          content: content
        } = event
      ) do
    valid? =
      bounded?(id) and identifier?(type) and outcome in [:success, :failure, :informational] and
        classification in [:ordinary, :routine, :start] and utc?(occurred_at) and
        content?(content) and optional_identifier?(event[:severity]) and
        Map.keys(event) --
          [
            :id,
            :type,
            :outcome,
            :classification,
            :occurred_at,
            :content,
            :severity,
            :routing_stamp
          ] == [] and
        valid_stamp?(event[:routing_stamp])

    if valid?, do: :ok, else: {:error, :invalid_notification_event}
  end

  def validate_event(_event), do: {:error, :invalid_notification_event}

  def validate_condition(
        %{id: id, key: key, order: order, status: status, observed_at: at} = report
      ) do
    valid_content? =
      case status do
        :invalidated -> is_nil(report[:content]) and identifier?(report[:reason])
        _ -> content?(report[:content]) and optional_identifier?(report[:reason])
      end

    valid? =
      bounded?(id) and bounded?(key) and is_integer(order) and
        order in 1..9_223_372_036_854_775_807 and
        status in [:active, :cleared, :invalidated] and utc?(at) and
        valid_until?(report[:valid_until], at) and valid_content? and
        optional_identifier?(report[:severity]) and
        Map.keys(report) --
          [
            :id,
            :key,
            :order,
            :status,
            :observed_at,
            :valid_until,
            :severity,
            :reason,
            :content,
            :routing_stamp
          ] == [] and
        valid_stamp?(report[:routing_stamp])

    if valid?, do: :ok, else: {:error, :invalid_notification_condition}
  end

  def validate_condition(_report), do: {:error, :invalid_notification_condition}

  defp content?(%{subject: subject, body: body} = content) do
    bounded?(subject, 800) and String.length(subject) <= 200 and
      not String.contains?(subject, ["\r", "\n"]) and
      bounded?(body, 32_768) and optional_text?(content[:html]) and
      bounded_metadata?(Map.get(content, :metadata, %{})) and
      bounded_links?(Map.get(content, :links, [])) and
      Map.keys(content) -- [:subject, :body, :html, :metadata, :links] == [] and
      encoded_within?(content, 81_920)
  end

  defp content?(_content), do: false

  defp bounded_metadata?(metadata) when is_map(metadata) and map_size(metadata) <= 32 do
    Enum.all?(metadata, fn {key, value} ->
      identifier?(key) and
        (is_boolean(value) or is_nil(value) or
           (is_integer(value) and value in -9_223_372_036_854_775_808..9_223_372_036_854_775_807) or
           bounded?(value, 256))
    end) and
      encoded_within?(metadata, 8_192)
  end

  defp bounded_metadata?(_metadata), do: false

  defp bounded_links?(links) when is_list(links) and length(links) <= 8 do
    Enum.all?(links, fn
      %{kind: kind, id: id} = link when map_size(link) == 2 ->
        kind in [:operation_run, :application_run, :issue, :check_result, :artifact] and
          bounded?(id)

      _ ->
        false
    end)
  end

  defp bounded_links?(_links), do: false

  defp valid_stamp?(nil), do: true

  defp valid_stamp?(
         %{
           "resource" => id,
           "routing" => revision,
           "membership" => membership,
           "captured_at" => captured_at,
           "destinations" => destinations
         } = stamp
       )
       when map_size(stamp) == 5 and is_map(destinations) and map_size(destinations) <= 1_000 do
    bounded?(id) and is_integer(revision) and revision > 0 and
      (is_nil(membership) or (is_integer(membership) and membership > 0)) and
      bounded?(captured_at, 40) and
      Enum.all?(destinations, fn {key, value} -> bounded?(key) and bounded?(value) end)
  end

  defp valid_stamp?(_stamp), do: false

  defp encoded_within?(value, limit) do
    case Jason.encode(value) do
      {:ok, encoded} -> byte_size(encoded) <= limit
      _ -> false
    end
  end

  defp valid_until?(nil, _observed_at), do: true

  defp valid_until?(deadline, observed_at),
    do: utc?(deadline) and utc?(observed_at) and DateTime.after?(deadline, observed_at)

  defp utc?(%DateTime{utc_offset: 0, std_offset: 0}), do: true
  defp utc?(_time), do: false
  defp optional_text?(nil), do: true
  defp optional_text?(value), do: bounded?(value, 32_768)
  defp optional_identifier?(nil), do: true
  defp optional_identifier?(value), do: identifier?(value)

  defp identifier?(value),
    do: bounded?(value, 100) and Regex.match?(~r/^[a-z][a-z0-9_.-]*$/, value)

  defp bounded?(value, limit \\ 128),
    do: valid_text?(value, limit)
end

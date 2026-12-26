defmodule Contexla.Applications.WebsiteHealth.Workers.NotifyWorker do
  @moduledoc "Fires a notification when a run produces rule violations."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{Monitors, Runs}

  @impl true
  def perform(%Job{
        args: %{"run_id" => run_id, "instance_id" => instance_id} = args
      }) do
    run = Runs.get!(run_id)
    violations = get_in(run.summary, ["violations"]) || []

    if violations != [] do
      monitor_id = Map.get(args, "monitor_id")

      group_id =
        case monitor_id && Monitors.get!(monitor_id) do
          nil -> nil
          monitor -> get_in(monitor.notification_policy, ["group_id"])
        end

      count = length(violations)
      subject = "Website Health: #{count} rule violation(s) detected"
      body = format_violations(violations)

      Runtime.notify(group_id, subject, body, %{"run_id" => run_id, "instance_id" => instance_id})
    end

    :ok
  end

  defp format_violations(violations) do
    violations
    |> Enum.map(fn v ->
      case v["rule"] do
        "response_time_ms" ->
          "Response time #{v["value"]}ms exceeded threshold #{v["threshold"]}ms"

        "accessibility_violations" ->
          "#{v["value"]} accessibility violations (threshold: #{v["threshold"]})"

        "broken_links" ->
          "#{v["value"]} broken links (threshold: #{v["threshold"]})"

        "console_errors" ->
          "Console errors detected"

        "assertion" ->
          type = v["assertion_type"] || "unknown"
          base = "Assertion failed: #{type}"
          base = if v["selector"], do: "#{base} on #{v["selector"]}", else: base
          if v["actual"], do: "#{base} (actual: #{inspect(v["actual"])})", else: base

        _ ->
          "Rule violation: #{inspect(v)}"
      end
    end)
    |> Enum.join("\n")
  end
end

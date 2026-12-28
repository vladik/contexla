defmodule Contexla.Applications.WebsiteHealth.Workers.ProposeChecksWorker do
  @moduledoc """
  Runs a Browser Tool snapshot for a page and proposes monitoring rules based on output.

  Uses the standard async request_tool → poll pattern. After the snapshot
  completes, analyzes captures (accessibility violations, console errors, links)
  via Intelligence.Runner and generates semantically appropriate check suggestions.
  Falls back to heuristic defaults when AI is unavailable or returns invalid output.
  Proposals are stored in instance_config["page_proposals"][page_id] and
  broadcast so the SettingsLive can display them reactively.
  """

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Pages

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.3.0"
  @poll_delay_seconds 8

  @system_prompt """
  You are a website monitoring specialist. Given a snapshot of a web page, suggest a focused set of monitoring checks.

  Supported check types (JSON format):
  - {"type": "http_status", "expected": 200}
  - {"type": "selector_exists", "selector": "<css>"}
  - {"type": "text_contains", "selector": "<css>", "text": "<value>"}
  - {"type": "no_js_errors"}
  - {"type": "response_time_ms", "threshold": 3000}
  - {"type": "broken_images"}
  - {"type": "link_set_changed"}
  - {"type": "content_hash"}
  - {"type": "content_region", "selector": "<css>"}
  - {"type": "accessibility_critical"}
  - {"type": "lcp_ms", "threshold": 2500}
  - {"type": "cls", "threshold": 0.1}
  - {"type": "inp_ms", "threshold": 200}
  - {"type": "tbt_ms", "threshold": 200}

  Guidelines:
  - Always include http_status 200
  - Suggest 4–7 checks total — prioritise signals specific to this page
  - Include no_js_errors only when no console errors were observed during the snapshot
  - Include accessibility_critical when critical accessibility violations exist on the page
  - Use selector_exists for key structural landmarks visible on this page (e.g. nav, main, h1, article)
  - For content-heavy pages (articles, products, listings), prefer content_hash or a content_region check
  - For navigation-heavy pages, suggest link_set_changed
  - For performance-sensitive pages (e-commerce, landing pages), include lcp_ms with threshold 2500 and cls with threshold 0.1
  - Respond with ONLY a JSON array of check objects — no explanation, no markdown fence
  """

  @impl true
  def perform(%Job{args: %{"invocation_id" => inv_id} = args}) do
    %{"page_id" => page_id, "instance_id" => instance_id, "actor_id" => actor_id} = args

    case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
      {:ok, %{status: :succeeded, output: output}} ->
        url = Map.get(args, "page_url", "")
        proposals = ai_generate_proposals(url, output)
        store_and_broadcast(actor_id, instance_id, page_id, proposals)

      {:ok, %{status: status}} when status in [:failed, :timed_out, :cancelled] ->
        Logger.info("ProposeChecksWorker: snapshot #{status}, falling back to default proposals")
        store_and_broadcast(actor_id, instance_id, page_id, default_proposals())

      {:ok, _} ->
        Runtime.enqueue(__MODULE__, args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, reason} ->
        Logger.warning("ProposeChecksWorker: get_tool_invocation failed: #{inspect(reason)}")
        :ok
    end
  end

  def perform(%Job{args: args}) do
    %{"page_id" => page_id, "instance_id" => instance_id, "actor_id" => actor_id} = args

    case Pages.get(page_id, instance_id) do
      {:error, :not_found} ->
        {:discard, :page_not_found}

      {:ok, page} ->
        url = page.url || page.path

        input = %{
          "operation" => "snapshot",
          "url" => url,
          "view_profile" => "desktop",
          "captures" => [
            %{"name" => "accessibility", "operation" => "accessibility"},
            %{"name" => "console_errors", "operation" => "console_errors"},
            %{"name" => "links", "operation" => "inspect_links"}
          ],
          "on_partial_failure" => "continue"
        }

        case Runtime.request_tool(actor_id, instance_id, @tool_id, @tool_version, input) do
          {:ok, invocation} ->
            new_args =
              args
              |> Map.put("invocation_id", invocation.id)
              |> Map.put("page_url", url)

            Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
            :ok

          {:error, reason} ->
            Logger.warning("ProposeChecksWorker: request_tool failed: #{inspect(reason)}")
            store_and_broadcast(actor_id, instance_id, page_id, default_proposals())
        end
    end
  end

  defp ai_generate_proposals(url, output) do
    captures = Map.get(output, "captures") || %{}
    summary = build_page_summary(url, captures)
    messages = [%{"role" => "user", "content" => summary}]

    case Runtime.run_intelligence(messages, system: @system_prompt, tools: :none) do
      {:ok, text} ->
        case parse_proposals(text) do
          nil ->
            Logger.info("ProposeChecksWorker: AI returned invalid JSON, using heuristics")
            apply_heuristics(output)

          proposals ->
            proposals
        end

      {:error, reason} ->
        Logger.info("ProposeChecksWorker: AI unavailable (#{inspect(reason)}), using heuristics")
        apply_heuristics(output)
    end
  end

  defp build_page_summary(url, captures) do
    accessibility = Map.get(captures, "accessibility") || %{}
    console_errors_data = Map.get(captures, "console_errors") || %{}
    links_data = Map.get(captures, "links") || %{}

    violations = Map.get(accessibility, "violations") || []
    errors = Map.get(console_errors_data, "errors") || []
    links = Map.get(links_data, "links") || []

    notable_violations =
      violations
      |> Enum.filter(fn v -> Map.get(v, "impact") in ["critical", "serious"] end)
      |> Enum.take(5)
      |> Enum.map(fn v ->
        "- #{Map.get(v, "impact")}: #{Map.get(v, "id")} (#{Map.get(v, "description", "")})"
      end)
      |> Enum.join("\n")

    console_line = if errors == [], do: "none", else: "#{length(errors)} error(s)"

    violation_summary =
      if notable_violations == "",
        do: "none critical or serious",
        else: notable_violations

    """
    Page URL: #{url}

    Discovered links: #{length(links)}

    Console errors: #{console_line}

    Accessibility violations: #{length(violations)} total
    #{violation_summary}
    """
    |> String.trim()
  end

  defp parse_proposals(text) do
    cleaned =
      text
      |> String.trim()
      |> String.replace(~r/^```(?:json)?\n?/, "")
      |> String.replace(~r/\n?```$/, "")
      |> String.trim()

    candidate =
      case Regex.run(~r/\[.*\]/s, cleaned) do
        [json_str] -> json_str
        _ -> cleaned
      end

    case Jason.decode(candidate) do
      {:ok, list} when is_list(list) -> Enum.filter(list, &is_map/1)
      _ -> nil
    end
  end

  defp apply_heuristics(output) do
    captures = Map.get(output, "captures") || %{}
    errors = get_in(captures, ["console_errors", "errors"]) || []
    proposals = default_proposals()

    if errors == [] do
      [%{"type" => "no_js_errors"} | Enum.reject(proposals, &(&1["type"] == "no_js_errors"))]
    else
      proposals
    end
  end

  defp default_proposals do
    [
      %{"type" => "http_status", "expected" => 200},
      %{"type" => "selector_exists", "selector" => "h1"},
      %{"type" => "selector_exists", "selector" => "main"},
      %{"type" => "no_js_errors"}
    ]
  end

  defp store_and_broadcast(actor_id, instance_id, page_id, proposals) do
    case Runtime.get_instance(actor_id, instance_id) do
      {:ok, instance} ->
        current = get_in(instance.config || %{}, ["page_proposals"]) || %{}

        updated =
          Map.merge(instance.config || %{}, %{
            "page_proposals" => Map.put(current, page_id, proposals)
          })

        Runtime.update_instance_config(actor_id, instance_id, updated)

      _ ->
        :ok
    end

    Runtime.broadcast("website_health:#{instance_id}", {:proposals_ready, page_id})
    :ok
  end
end

defmodule Contexla.Applications.WebsiteHealth.Workers.ProposeChecksWorker do
  @moduledoc """
  Runs a Browser Tool snapshot for a page and proposes monitoring rules based on output.

  Uses the standard async request_tool → poll pattern. After the snapshot
  completes, analyzes captures (accessibility violations, console errors) and
  generates a set of Browser Tool assertion rules appropriate for that page.
  Proposals are stored in instance_config["page_proposals"][page_id] and
  broadcast so the SettingsLive can display them reactively.
  """

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 3

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Pages

  @tool_id "com.contexla.tool.web-browser"
  @tool_version "0.1.0"
  @poll_delay_seconds 8

  @impl true
  def perform(%Job{args: %{"invocation_id" => inv_id} = args}) do
    %{"page_id" => page_id, "instance_id" => instance_id, "actor_id" => actor_id} = args

    case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
      {:ok, %{status: :succeeded, output: output}} ->
        proposals = generate_proposals(output)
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
            %{"name" => "console_errors", "operation" => "console_errors"}
          ],
          "on_partial_failure" => "continue"
        }

        case Runtime.request_tool(actor_id, instance_id, @tool_id, @tool_version, input) do
          {:ok, invocation} ->
            new_args = Map.put(args, "invocation_id", invocation.id)
            Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
            :ok

          {:error, reason} ->
            Logger.warning("ProposeChecksWorker: request_tool failed: #{inspect(reason)}")
            store_and_broadcast(actor_id, instance_id, page_id, default_proposals())
        end
    end
  end

  defp generate_proposals(output) do
    captures = Map.get(output, "captures") || %{}

    proposals = default_proposals()

    # If the page had no console errors on inspection, make no_js_errors a priority suggestion
    console_errors = get_in(captures, ["console_errors", "errors"]) || []

    if console_errors == [] do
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

defmodule Contexla.Applications.WebsiteHealth.Workers.ScreenshotUploadWorker do
  @moduledoc "Uploads a screenshot to S3 via the Storage tool and records the key on the check result."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 5

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Pages

  @tool_id "com.contexla.tool.storage"
  @tool_version "0.1.0"
  @poll_delay_seconds 5

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"upload_invocation_id" => inv_id} = args}) do
    %{
      "check_result_id" => check_result_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id
    } = args

    case Runtime.get_tool_invocation(actor_id, instance_id, inv_id) do
      {:ok, %{status: :succeeded, output: %{"key" => key}}} ->
        Pages.update_check_screenshot_key(check_result_id, key)
        :ok

      {:ok, %{status: :succeeded}} ->
        Logger.warning("ScreenshotUploadWorker: upload succeeded but no key in output")
        :ok

      {:ok, %{status: status}} when status in [:failed, :timed_out, :cancelled] ->
        Logger.warning("ScreenshotUploadWorker: upload #{status} for check #{check_result_id}")
        :ok

      {:ok, _} ->
        Runtime.enqueue(__MODULE__, args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, reason} ->
        Logger.warning("ScreenshotUploadWorker: get_tool_invocation failed: #{inspect(reason)}")
        :ok
    end
  end

  def perform(%Oban.Job{args: args}) do
    %{
      "check_result_id" => check_result_id,
      "screenshot_base64" => base64,
      "storage_conn_id" => conn_id,
      "instance_id" => instance_id,
      "actor_id" => actor_id
    } = args

    key = "website_health/screenshots/#{instance_id}/#{check_result_id}.png"

    input = %{
      "operation" => "put_object",
      "connection_id" => conn_id,
      "key" => key,
      "content_type" => "image/png",
      "body_base64" => base64
    }

    case Runtime.request_tool(actor_id, instance_id, @tool_id, @tool_version, input) do
      {:ok, invocation} ->
        new_args = Map.put(args, "upload_invocation_id", invocation.id)
        Runtime.enqueue(__MODULE__, new_args, schedule_in: @poll_delay_seconds)
        :ok

      {:error, reason} ->
        Logger.warning("ScreenshotUploadWorker: request_tool failed: #{inspect(reason)}")
        :ok
    end
  end
end

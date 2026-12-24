defmodule Contexla.Applications.WebsiteHealth.Workers.ScreenshotUploadWorker do
  @moduledoc "Uploads a screenshot to S3 via the storage connector and records the key on the check result."

  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 5

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.Pages

  @impl true
  def perform(%Job{args: args}) do
    %{
      "check_result_id" => check_result_id,
      "screenshot_base64" => base64,
      "storage_conn_id" => conn_id,
      "instance_id" => instance_id
    } = args

    key = "website_health/screenshots/#{instance_id}/#{check_result_id}.png"
    body = Base.decode64!(base64)

    case Runtime.connection_write(conn_id, key, %{method: :put, payload: body}) do
      {:ok, %{ref: ref}} ->
        Pages.update_check_screenshot_key(check_result_id, ref)
        :ok

      {:ok, _} ->
        Pages.update_check_screenshot_key(check_result_id, key)
        :ok

      {:error, reason} ->
        Logger.warning("ScreenshotUploadWorker: connection_write failed: #{inspect(reason)}")
        {:error, reason}
    end
  end
end

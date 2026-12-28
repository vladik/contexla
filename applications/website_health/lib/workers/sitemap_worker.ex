defmodule Contexla.Applications.WebsiteHealth.Workers.SitemapWorker do
  use Contexla.Applications.Sdk.Worker, queue: :website_health_default, max_attempts: 1

  require Logger

  alias Contexla.Applications.Sdk.Runtime
  alias Contexla.Applications.WebsiteHealth.{Monitors, Pages}

  @max_pages 500
  @max_body_bytes 524_288

  @impl true
  def perform(%Job{args: %{"monitor_id" => monitor_id, "instance_id" => instance_id}}) do
    case Monitors.get(monitor_id, instance_id) do
      {:error, :not_found} ->
        {:error, :monitor_not_found}

      {:ok, monitor} ->
        base_url = String.trim(monitor.base_url || "")

        if base_url == "" do
          Runtime.broadcast(
            "website_health:#{instance_id}",
            {:sitemap_error, monitor_id, "Monitor has no base URL configured"}
          )

          {:error, :no_base_url}
        else
          fetch_and_discover(monitor_id, instance_id, base_url)
        end
    end
  end

  defp fetch_and_discover(monitor_id, instance_id, base_url) do
    sitemap_url = String.trim_trailing(base_url, "/") <> "/sitemap.xml"

    case Req.get(sitemap_url, receive_timeout: 15_000) do
      {:ok, %{status: 200, body: body}} when byte_size(body) > @max_body_bytes ->
        msg = "Sitemap is too large (limit #{div(@max_body_bytes, 1024)} KB)"
        Runtime.broadcast("website_health:#{instance_id}", {:sitemap_error, monitor_id, msg})
        {:error, :sitemap_too_large}

      {:ok, %{status: 200, body: body}} ->
        paths = parse_sitemap(body, base_url)
        existing = Pages.list_for_monitor(monitor_id) |> Enum.map(& &1.path) |> MapSet.new()

        new_entries =
          paths
          |> Enum.reject(&MapSet.member?(existing, &1))
          |> Enum.take(@max_pages)
          |> Enum.map(fn path -> %{"path" => path, "name" => path_to_name(path)} end)

        if new_entries == [] do
          Runtime.broadcast(
            "website_health:#{instance_id}",
            {:sitemap_error, monitor_id, "No new pages found in sitemap"}
          )
        else
          Runtime.broadcast(
            "website_health:#{instance_id}",
            {:sitemap_discovered, monitor_id, new_entries}
          )
        end

        :ok

      {:ok, %{status: status}} ->
        msg = "Sitemap returned HTTP #{status} — ensure #{sitemap_url} is publicly accessible"
        Runtime.broadcast("website_health:#{instance_id}", {:sitemap_error, monitor_id, msg})
        {:error, :sitemap_not_found}

      {:error, reason} ->
        Logger.error("SitemapWorker fetch failed for #{sitemap_url}: #{inspect(reason)}")

        Runtime.broadcast(
          "website_health:#{instance_id}",
          {:sitemap_error, monitor_id, "Could not fetch sitemap"}
        )

        {:error, reason}
    end
  end

  @doc false
  def parse_sitemap(body, base_url) when is_binary(body) do
    Regex.scan(~r{<loc>([^<]+)</loc>}, body, capture: :all_but_first)
    |> List.flatten()
    |> Enum.map(&String.trim/1)
    |> Enum.map(&url_to_path(&1, base_url))
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  @doc false
  def url_to_path(url, base_url) do
    base = String.trim_trailing(base_url, "/")

    cond do
      String.starts_with?(url, base) ->
        path = String.slice(url, String.length(base)..-1//1)
        if path == "" or path == "/", do: "/", else: path

      String.starts_with?(url, "/") ->
        url

      true ->
        nil
    end
  end

  defp path_to_name("/"), do: "Home"

  defp path_to_name(path) do
    path
    |> String.split("/")
    |> Enum.reject(&(&1 == ""))
    |> List.last()
    |> then(fn
      nil ->
        path

      segment ->
        segment
        |> String.split(".")
        |> hd()
        |> String.replace(~r/[-_]/, " ")
        |> String.capitalize()
    end)
  end
end

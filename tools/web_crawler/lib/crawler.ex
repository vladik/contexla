defmodule Contexla.Tools.WebCrawler.Crawler do
  @moduledoc """
  Bounded BFS crawler. Fetches pages concurrently, extracts links, and
  returns structured observations. Applications interpret business meaning.

  Signals returned per page are deliberately separate:
  - discovered_links  — all hrefs found in the HTML (not status-verified)
  - failed_resources  — sub-resources (img/script/link) that returned non-2xx
                        (only populated when include_resource_check: true)

  Network failures on a page URL itself appear as a page entry with
  status_code: nil and error: "...".
  """

  require Logger

  @default_max_depth 3
  @default_max_urls 500
  @default_concurrency 5
  @default_timeout_ms 10_000
  @html_content_types ~w[text/html application/xhtml+xml]

  def run(input) do
    seed = input["seed_url"]
    max_depth = input["max_depth"] || @default_max_depth
    max_urls = input["max_urls"] || @default_max_urls
    concurrency = input["concurrency"] || @default_concurrency
    timeout_ms = input["request_timeout_ms"] || @default_timeout_ms
    follow_external = input["follow_external"] || false
    exclude = input["exclude_patterns"] || []
    headers = input["headers"] || %{}
    check_resources = input["include_resource_check"] || false

    seed_uri = URI.parse(seed)
    origin = uri_origin(seed_uri)

    opts = %{
      origin: origin,
      max_depth: max_depth,
      max_urls: max_urls,
      concurrency: concurrency,
      timeout_ms: timeout_ms,
      follow_external: follow_external,
      exclude: exclude,
      headers: Enum.map(headers, fn {k, v} -> {k, v} end),
      check_resources: check_resources
    }

    started_at = System.monotonic_time(:millisecond)
    pages = crawl_bfs([{seed, 0}], MapSet.new([seed]), [], opts)
    elapsed = System.monotonic_time(:millisecond) - started_at

    {:ok,
     %{"pages" => pages, "summary" => build_summary(pages, elapsed, length(pages) >= max_urls)}}
  end

  # BFS: process the frontier in batches of `concurrency` size
  defp crawl_bfs([], _visited, results, _opts), do: Enum.reverse(results)

  defp crawl_bfs(frontier, visited, results, opts) do
    remaining = opts.max_urls - length(results)

    if remaining <= 0 do
      Enum.reverse(results)
    else
      batch = Enum.take(frontier, min(opts.concurrency, remaining))
      rest = Enum.drop(frontier, length(batch))

      batch_results =
        batch
        |> Task.async_stream(fn {url, depth} -> fetch_page(url, depth, opts) end,
          max_concurrency: opts.concurrency,
          timeout: opts.timeout_ms + 2_000,
          on_timeout: :kill_task
        )
        |> Enum.map(fn
          {:ok, result} -> result
          {:exit, :timeout} -> nil
        end)
        |> Enum.reject(&is_nil/1)

      new_results = results ++ batch_results

      new_frontier =
        batch_results
        |> Enum.flat_map(fn page ->
          if Map.get(page, "depth", 0) < opts.max_depth do
            page
            |> Map.get("discovered_links", [])
            |> Enum.filter(fn link -> link["type"] == "internal" end)
            |> Enum.map(fn link -> link["url"] end)
            |> Enum.reject(fn url -> MapSet.member?(visited, url) end)
            |> Enum.reject(fn url -> excluded?(url, opts.exclude) end)
            |> Enum.map(fn url -> {url, Map.get(page, "depth", 0) + 1} end)
          else
            []
          end
        end)

      new_visited =
        Enum.reduce(new_frontier, visited, fn {url, _}, acc -> MapSet.put(acc, url) end)

      crawl_bfs(rest ++ new_frontier, new_visited, new_results, opts)
    end
  end

  defp fetch_page(url, depth, opts) do
    started = System.monotonic_time(:millisecond)

    req_opts = [
      headers: opts.headers,
      receive_timeout: opts.timeout_ms,
      redirect: false
    ]

    case Req.get(url, req_opts) do
      {:ok, %Req.Response{status: status, headers: resp_headers, body: body}} ->
        elapsed = System.monotonic_time(:millisecond) - started
        content_type = get_content_type(resp_headers)
        final_url = url

        {redirect_chain, final_url} =
          if status in 301..399 do
            location = get_header(resp_headers, "location")
            if location, do: {[url], resolve_url(location, url)}, else: {[], url}
          else
            {[], final_url}
          end

        {links, resources} =
          if html?(content_type) and status in 200..299 do
            extract_page_content(body, final_url, opts)
          else
            {[], []}
          end

        failed_resources =
          if opts.check_resources and resources != [] do
            check_resources(resources, opts)
          else
            []
          end

        %{
          "url" => url,
          "final_url" => final_url,
          "status_code" => status,
          "content_type" => content_type,
          "response_time_ms" => elapsed,
          "depth" => depth,
          "redirect_chain" => redirect_chain,
          "discovered_links" => links,
          "failed_resources" => failed_resources
        }

      {:error, reason} ->
        elapsed = System.monotonic_time(:millisecond) - started

        %{
          "url" => url,
          "final_url" => url,
          "status_code" => nil,
          "content_type" => nil,
          "response_time_ms" => elapsed,
          "depth" => depth,
          "redirect_chain" => [],
          "discovered_links" => [],
          "failed_resources" => [],
          "error" => inspect(reason)
        }
    end
  rescue
    e ->
      %{
        "url" => url,
        "final_url" => url,
        "status_code" => nil,
        "content_type" => nil,
        "response_time_ms" => 0,
        "depth" => depth,
        "redirect_chain" => [],
        "discovered_links" => [],
        "failed_resources" => [],
        "error" => Exception.message(e)
      }
  end

  defp extract_page_content(html, page_url, opts) do
    {:ok, doc} = Floki.parse_document(html)
    page_uri = URI.parse(page_url)

    links =
      doc
      |> Floki.find("a[href]")
      |> Enum.map(fn node ->
        href = Floki.attribute(node, "href") |> List.first() |> to_string()
        text = Floki.text(node) |> String.trim()
        rel = Floki.attribute(node, "rel") |> List.first()
        abs_url = resolve_url(href, page_url)
        link_origin = abs_url && uri_origin(URI.parse(abs_url))
        type = if link_origin == opts.origin, do: "internal", else: "external"

        if abs_url && valid_http_url?(abs_url) && (type == "internal" || opts.follow_external) do
          %{
            "url" => abs_url,
            "text" => String.slice(text, 0, 200),
            "type" => type,
            "rel" => rel || ""
          }
        else
          nil
        end
      end)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq_by(& &1["url"])

    resources =
      ((Floki.find(doc, "img[src]")
        |> Enum.map(fn n -> {Floki.attribute(n, "src") |> List.first(), "image"} end)) ++
         (Floki.find(doc, "script[src]")
          |> Enum.map(fn n -> {Floki.attribute(n, "src") |> List.first(), "script"} end)) ++
         (Floki.find(doc, "link[href][rel~=stylesheet]")
          |> Enum.map(fn n -> {Floki.attribute(n, "href") |> List.first(), "stylesheet"} end)))
      |> Enum.map(fn {src, type} -> {resolve_url(to_string(src || ""), page_url), type} end)
      |> Enum.filter(fn {url, _} -> url && valid_http_url?(url) end)
      |> Enum.map(fn {url, type} -> %{"url" => url, "resource_type" => type} end)
      |> Enum.uniq_by(& &1["url"])

    _ = page_uri
    {links, resources}
  end

  defp check_resources(resources, opts) do
    resources
    |> Task.async_stream(
      fn %{"url" => url, "resource_type" => type} ->
        case Req.head(url,
               headers: opts.headers,
               receive_timeout: opts.timeout_ms,
               redirect: true
             ) do
          {:ok, %Req.Response{status: status}} when status in 200..299 ->
            nil

          {:ok, %Req.Response{status: status}} ->
            %{"url" => url, "resource_type" => type, "status_code" => status, "error" => nil}

          {:error, reason} ->
            %{
              "url" => url,
              "resource_type" => type,
              "status_code" => nil,
              "error" => inspect(reason)
            }
        end
      end,
      max_concurrency: opts.concurrency,
      timeout: opts.timeout_ms + 2_000,
      on_timeout: :kill_task
    )
    |> Enum.flat_map(fn
      {:ok, nil} -> []
      {:ok, result} -> [result]
      _ -> []
    end)
  end

  defp build_summary(pages, elapsed_ms, truncated) do
    total = length(pages)
    ok = Enum.count(pages, fn p -> (p["status_code"] || 0) in 200..299 end)

    err =
      Enum.count(pages, fn p ->
        status = p["status_code"]
        is_nil(status) or status >= 400
      end)

    redir = Enum.count(pages, fn p -> (p["status_code"] || 0) in 300..399 end)
    pdfs = Enum.count(pages, fn p -> String.contains?(p["content_type"] || "", "pdf") end)

    ext_links =
      pages
      |> Enum.flat_map(fn p -> p["discovered_links"] || [] end)
      |> Enum.count(fn l -> l["type"] == "external" end)

    broken =
      pages
      |> Enum.flat_map(fn p -> p["discovered_links"] || [] end)
      |> Enum.count(fn l ->
        l["type"] == "internal" and
          Enum.any?(pages, fn p -> p["url"] == l["url"] and (p["status_code"] || 0) >= 400 end)
      end)

    failed_res = pages |> Enum.flat_map(fn p -> p["failed_resources"] || [] end) |> length()

    %{
      "total_pages" => total,
      "pages_ok" => ok,
      "pages_error" => err,
      "pages_redirect" => redir,
      "broken_link_count" => broken,
      "failed_resource_count" => failed_res,
      "pdf_count" => pdfs,
      "external_link_count" => ext_links,
      "crawl_time_ms" => elapsed_ms,
      "truncated" => truncated
    }
  end

  defp resolve_url("", _base), do: nil
  defp resolve_url("#" <> _, _base), do: nil
  defp resolve_url("javascript:" <> _, _base), do: nil
  defp resolve_url("mailto:" <> _, _base), do: nil
  defp resolve_url("tel:" <> _, _base), do: nil

  defp resolve_url(href, base) do
    case URI.parse(href) do
      %URI{scheme: s} when s in ["http", "https"] ->
        href

      relative ->
        base_uri = URI.parse(base)
        URI.merge(base_uri, relative) |> URI.to_string()
    end
  rescue
    _ -> nil
  end

  defp uri_origin(%URI{scheme: s, host: h, port: p}) when is_binary(h) do
    default_port = if s == "https", do: 443, else: 80
    if p && p != default_port, do: "#{s}://#{h}:#{p}", else: "#{s}://#{h}"
  end

  defp uri_origin(_), do: nil

  defp valid_http_url?(url) do
    case URI.parse(url) do
      %URI{scheme: s, host: h} when s in ["http", "https"] and is_binary(h) -> true
      _ -> false
    end
  end

  defp html?(content_type) when is_binary(content_type) do
    Enum.any?(@html_content_types, fn ct -> String.contains?(content_type, ct) end)
  end

  defp html?(_), do: false

  defp get_content_type(headers) do
    get_header(headers, "content-type")
    |> then(fn ct ->
      if ct, do: ct |> String.split(";") |> List.first() |> String.trim(), else: nil
    end)
  end

  defp get_header(headers, name) when is_list(headers) do
    Enum.find_value(headers, fn {k, v} ->
      if String.downcase(k) == name, do: v
    end)
  end

  defp get_header(_, _), do: nil

  defp excluded?(url, patterns) do
    uri = URI.parse(url)
    path = uri.path || "/"
    Enum.any?(patterns, fn pattern -> path_matches?(path, pattern) end)
  end

  defp path_matches?(path, pattern) do
    regex =
      pattern
      |> Regex.escape()
      |> String.replace("\\*\\*", ".+")
      |> String.replace("\\*", "[^/]+")

    Regex.match?(~r/^#{regex}/, path)
  rescue
    _ -> false
  end
end

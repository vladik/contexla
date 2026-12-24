defmodule Contexla.Connectors.Github.Package do
  @moduledoc """
  GitHub connector. Reads files and content from GitHub repositories via the
  REST API. Authenticates using OAuth2 Authorization Code flow — the platform
  manages token exchange and storage automatically.

  ## Endpoint format for read/2

  Pass an API path starting with `/`, relative to `https://api.github.com`:

      %{endpoint: "/repos/owner/repo/contents/path/to/file.json"}
      %{endpoint: "/repos/owner/repo/git/trees/main?recursive=1"}
      %{endpoint: "/user/repos"}

  Decoded JSON is returned in `data`; the raw response body bytes are in `raw`.

  ## OAuth2 scopes

  The connector requests `repo` scope, which covers reading both public and
  private repositories. Users who only need public repos may downgrade to
  `public_repo` by editing the client app settings on GitHub.
  """

  @behaviour Contexla.Connectors.Sdk.Connector
  @behaviour Contexla.Connectors.Sdk.Http.OAuth2
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Sdk.Http.Fields, as: Settings

  @api_base "https://api.github.com"
  @max_bytes 32 * 1024 * 1024

  @impl true
  def label, do: "GitHub"

  @impl true
  def capabilities, do: [:read]

  @impl true
  def settings_fields, do: Settings.oauth2_credentials()

  @impl true
  def oauth2_config do
    %{
      authorization_url: "https://github.com/login/oauth/authorize",
      token_url: "https://github.com/login/oauth/access_token",
      scope: "repo",
      extra_params: %{}
    }
  end

  @impl true
  def read(%{resource: path}, connection_or_state) do
    token = access_token(connection_or_state)
    url = @api_base <> path

    options =
      [
        url: url,
        retry: false,
        receive_timeout: 30_000,
        decode_body: false,
        headers: auth_headers(token) ++ [{"accept", "application/vnd.github+json"}, {"x-github-api-version", "2022-11-28"}]
      ]
      |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

    case Req.get(options) do
      {:ok, %Req.Response{status: status, body: body}}
      when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
        {:ok,
         %{
           data: maybe_parse_json(body),
           raw: body,
           media_type: "application/json",
           checksum: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower),
           excerpt: safe_excerpt(body),
           fetched_at: DateTime.utc_now(:second)
         }}

      {:ok, %Req.Response{status: status}} when status in 200..299 ->
        {:error, :response_too_large}

      {:ok, %Req.Response{status: 401}} ->
        {:error, :unauthorized}

      {:ok, %Req.Response{status: 403}} ->
        {:error, :forbidden}

      {:ok, %Req.Response{status: status}} ->
        {:error, {:http_status, status}}

      {:error, _reason} ->
        {:error, :connection_unavailable}
    end
  end

  @impl true
  def fetch_page(%{resource: path}, cursor, connection_or_state) do
    with {:ok, url} <- resolve_page_url(path, cursor) do
      token = access_token(connection_or_state)

      options =
        [
          url: url,
          retry: false,
          receive_timeout: 30_000,
          decode_body: false,
          headers:
            auth_headers(token) ++
              [{"accept", "application/vnd.github+json"}, {"x-github-api-version", "2022-11-28"}]
        ]
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.get(options) do
        {:ok, %Req.Response{status: status, body: body, headers: resp_headers}}
        when status in 200..299 and is_binary(body) and byte_size(body) <= @max_bytes ->
          items =
            case Jason.decode(body) do
              {:ok, list} when is_list(list) -> list
              {:ok, item} -> [item]
              _ -> []
            end

          {:ok,
           %{
             items: items,
             next_cursor: parse_next_cursor(resp_headers),
             raw: body,
             fetched_at: DateTime.utc_now(:second)
           }}

        {:ok, %Req.Response{status: status}} when status in 200..299 ->
          {:error, :response_too_large}

        {:ok, %Req.Response{status: 401}} ->
          {:error, :unauthorized}

        {:ok, %Req.Response{status: 403}} ->
          {:error, :forbidden}

        {:ok, %Req.Response{status: status}} ->
          {:error, {:http_status, status}}

        {:error, _reason} ->
          {:error, :connection_unavailable}
      end
    end
  end

  defp resolve_page_url(path, :first), do: {:ok, @api_base <> path}
  defp resolve_page_url(_path, {:cursor, url}), do: {:ok, url}
  defp resolve_page_url(_path, _), do: {:error, :unsupported_cursor}

  defp parse_next_cursor(headers) do
    link =
      case headers do
        %{"link" => [v | _]} -> v
        _ -> nil
      end

    if link do
      case Regex.run(~r/<([^>]+)>;\s*rel="next"/, link, capture: :all_but_first) do
        [url] -> {:cursor, url}
        _ -> :done
      end
    else
      :done
    end
  end

  @impl true
  def test_connection(connection) do
    token = access_token(connection)

    if token == "" do
      {:error, :unauthorized}
    else
      options =
        [
          url: @api_base <> "/user",
          retry: false,
          receive_timeout: 10_000,
          decode_body: false,
          headers: auth_headers(token) ++ [{"accept", "application/vnd.github+json"}]
        ]
        |> Keyword.merge(Application.get_env(:contexla, :req_options, []))

      case Req.get(options) do
        {:ok, %Req.Response{status: 200}} -> :ok
        {:ok, %Req.Response{status: 401}} -> {:error, :unauthorized}
        {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
        {:error, _} -> {:error, :connection_unavailable}
      end
    end
  end

  defp access_token(%{credentials: creds}) when is_map(creds) do
    creds["access_token"] || ""
  end

  defp access_token(_), do: ""

  defp auth_headers(""), do: []
  defp auth_headers(token), do: [{"authorization", "Bearer #{token}"}]

  defp maybe_parse_json(body) do
    case Jason.decode(body) do
      {:ok, parsed} -> parsed
      _ -> body
    end
  end

  defp safe_excerpt(body) do
    slice = String.slice(body, 0, 2_000)
    if String.valid?(slice), do: slice, else: nil
  end
end

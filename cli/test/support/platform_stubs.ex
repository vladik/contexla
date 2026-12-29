defmodule Contexla.Platform.System.Environment do
  @moduledoc false

  def parse_database_url(url) when is_binary(url) do
    uri = URI.parse(url)

    with true <- not is_nil(uri.host),
         true <- not is_nil(uri.path) and uri.path != "" do
      database = String.trim_leading(uri.path, "/")

      {username, password} =
        case uri.userinfo do
          nil ->
            {nil, nil}

          info ->
            case String.split(info, ":", parts: 2) do
              [u, p] -> {u, p}
              [u] -> {u, nil}
            end
        end

      opts = [hostname: uri.host, database: database, username: username, password: password]
      opts = if uri.port, do: Keyword.put(opts, :port, uri.port), else: opts
      {:ok, opts}
    else
      _ -> {:error, "URL must have a host and database path (got: #{inspect(url)})"}
    end
  end

  def parse_database_url(url), do: {:error, "expected a string, got: #{inspect(url)}"}

  def build_ex_aws_config(%{
        artifacts_endpoint: endpoint,
        artifacts_access_key_id: key_id,
        artifacts_secret_access_key: secret,
        artifacts_region: region
      }) do
    uri = URI.parse(endpoint || "")

    [
      access_key_id: key_id,
      secret_access_key: secret,
      region: region || "us-east-1",
      scheme: (uri.scheme || "https") <> "://",
      host: uri.host || endpoint,
      port: uri.port,
      path_style: true,
      http_client: ExAws.Request.Hackney
    ]
  end
end

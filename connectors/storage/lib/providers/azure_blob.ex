defmodule Contexla.Connectors.Storage.Providers.AzureBlob do
  @moduledoc """
  Azure Blob Storage provider using a container-scoped SAS (Shared Access Signature) token.

  The SAS token must grant at minimum: Read (r), Write (w), Delete (d), List (l)
  permissions on the container. Generate from Azure Portal → Storage account →
  Shared access signature, or via the Azure CLI:

      az storage container generate-sas \\
        --account-name <name> --name <container> \\
        --permissions rwdl --expiry 2027-01-01 --output tsv

  Paste the resulting query string (without the leading `?`) into the SAS token field.
  SAS tokens expire — set a long expiry or rotate the connection when tokens expire.
  """

  @max_bytes 100 * 1024 * 1024

  def open(settings, credentials) do
    with {:ok, account} <- require_field(settings, "account_name"),
         {:ok, container} <- require_field(settings, "container"),
         {:ok, sas_token} <- require_field(credentials, "sas_token"),
         :ok <- probe(account, container, sas_token) do
      {:ok,
       %{
         provider: "azure_blob",
         account: account,
         container: container,
         sas_token: sas_token,
         prefix: Map.get(settings, "prefix", "")
       }}
    end
  end

  def check(%{account: account, container: container, sas_token: sas_token}) do
    probe(account, container, sas_token)
  end

  def read(key, %{account: account, container: container, sas_token: sas, prefix: prefix}) do
    full_key = prefix <> key
    url = blob_url(account, container, full_key, sas)

    case Req.request(method: :get, url: url, decode_body: false) do
      {:ok, %{status: status, body: body, headers: headers}} when status in 200..299 ->
        if byte_size(body) > @max_bytes do
          {:error, :response_too_large}
        else
          media_type = req_header(headers, "content-type", "application/octet-stream")

          {:ok,
           %{
             data: body,
             raw: body,
             media_type: media_type,
             checksum: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower),
             excerpt: nil,
             fetched_at: DateTime.utc_now(:second)
           }}
        end

      {:ok, %{status: 404}} ->
        {:error, :not_found}

      {:ok, %{status: status}} ->
        {:error, {:http_status, status}}

      {:error, _} ->
        {:error, :connection_unavailable}
    end
  end

  def write(key, params, %{account: account, container: container, sas_token: sas, prefix: prefix}) do
    full_key = prefix <> key
    url = blob_url(account, container, full_key, sas)
    method = Map.get(params, :method, Map.get(params, "method", :put))
    payload = Map.get(params, :payload, Map.get(params, "payload", <<>>))

    if method == :delete do
      case Req.request(method: :delete, url: url) do
        {:ok, %{status: status}} when status in 200..299 ->
          {:ok, %{ref: full_key, written_at: DateTime.utc_now(:second)}}

        {:ok, %{status: 404}} ->
          {:ok, %{ref: full_key, written_at: DateTime.utc_now(:second)}}

        {:ok, %{status: status}} ->
          {:error, {:http_status, status}}

        {:error, _} ->
          {:error, :connection_unavailable}
      end
    else
      {body, content_type} = encode_payload(payload)

      case Req.request(
             method: :put,
             url: url,
             body: body,
             decode_body: false,
             headers: [{"x-ms-blob-type", "BlockBlob"}, {"content-type", content_type}]
           ) do
        {:ok, %{status: status}} when status in 200..299 ->
          {:ok, %{ref: full_key, written_at: DateTime.utc_now(:second)}}

        {:ok, %{status: status}} ->
          {:error, {:http_status, status}}

        {:error, _} ->
          {:error, :connection_unavailable}
      end
    end
  end

  defp probe(account, container, sas_token) do
    url =
      "https://#{account}.blob.core.windows.net/#{container}" <>
        "?restype=container&comp=list&maxresults=1&#{sas_token}"

    case Req.request(method: :get, url: url, decode_body: false) do
      {:ok, %{status: 200}} -> :ok
      {:ok, %{status: status}} -> {:error, {:http_status, status}}
      {:error, _} -> {:error, :connection_unavailable}
    end
  end

  defp blob_url(account, container, key, sas_token) do
    encoded_key = URI.encode(key, &URI.char_unreserved?(&1))
    "https://#{account}.blob.core.windows.net/#{container}/#{encoded_key}?#{sas_token}"
  end

  defp req_header(headers, name, default) when is_list(headers) do
    case Enum.find(headers, fn {k, _} -> String.downcase(to_string(k)) == name end) do
      {_, v} -> v |> List.wrap() |> hd() |> String.split(";") |> hd() |> String.trim()
      nil -> default
    end
  end

  defp req_header(headers, name, default) when is_map(headers) do
    case Map.get(headers, name) || Map.get(headers, String.upcase(name)) do
      v when is_binary(v) -> v |> String.split(";") |> hd() |> String.trim()
      [v | _] -> v |> String.split(";") |> hd() |> String.trim()
      nil -> default
    end
  end

  defp require_field(map, key) do
    case map[key] do
      v when is_binary(v) and v != "" -> {:ok, v}
      _ -> {:error, {:missing_field, key}}
    end
  end

  defp encode_payload(payload) when is_map(payload),
    do: {Jason.encode!(payload), "application/json"}

  defp encode_payload(payload) when is_binary(payload), do: {payload, "application/octet-stream"}
end

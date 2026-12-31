defmodule Contexla.Connectors.Storage.Package do
  @moduledoc "Multi-provider object storage connector."

  @behaviour Contexla.Connectors.Sdk.Connector
  use Contexla.Connectors.Sdk.ConnectorManifest

  alias Contexla.Connectors.Storage.Providers.{S3, AzureBlob}

  @impl true
  def label, do: "Storage"

  @impl true
  def capabilities, do: [:read, :write]

  @doc "Default field values used by the platform UI when this connector is first selected."
  def default_field_values, do: %{"provider" => "s3_compatible"}

  @impl true
  def settings_fields do
    [
      %{
        key: :provider,
        label: "Storage provider",
        type: :select,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: nil,
        placeholder: nil,
        options: provider_options(),
        show_when: nil
      },

      # ── S3-compatible fields ──────────────────────────────────────────────────
      %{
        key: :bucket,
        label: "Bucket",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: "The bucket name to read from and write to.",
        placeholder: "my-bucket",
        options: nil,
        show_when: {:provider, "s3_compatible"}
      },
      %{
        key: :region,
        label: "Region",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: false,
        hint:
          "AWS region, e.g. us-east-1. Defaults to us-east-1. For S3-compatible services set 'auto' or any value your provider requires.",
        placeholder: "us-east-1",
        options: nil,
        show_when: {:provider, "s3_compatible"}
      },
      %{
        key: :endpoint,
        label: "Custom endpoint",
        type: :url,
        secret: false,
        store: :settings,
        section: :connection,
        required: false,
        hint:
          "Override the S3 endpoint for MinIO, SeaweedFS, Cloudflare R2, Backblaze B2, or other S3-compatible services. Leave blank for AWS S3. SeaweedFS default: http://host:8333",
        placeholder: "https://s3.us-west-002.backblazeb2.com",
        options: nil,
        show_when: {:provider, "s3_compatible"}
      },

      # ── Azure Blob fields ─────────────────────────────────────────────────────
      %{
        key: :account_name,
        label: "Storage account name",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: "Azure storage account name (not the full URL).",
        placeholder: "mystorageaccount",
        options: nil,
        show_when: {:provider, "azure_blob"}
      },
      %{
        key: :container,
        label: "Container",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: "Blob container name.",
        placeholder: "uploads",
        options: nil,
        show_when: {:provider, "azure_blob"}
      },

      # ── Universal ─────────────────────────────────────────────────────────────
      %{
        key: :prefix,
        label: "Key prefix",
        type: :text,
        secret: false,
        store: :settings,
        section: :connection,
        required: false,
        hint: "Optional prefix prepended to every object key, e.g. uploads/images/",
        placeholder: nil,
        options: nil,
        show_when: nil
      },

      # ── S3 credentials ────────────────────────────────────────────────────────
      %{
        key: :access_key_id,
        label: "Access key ID",
        type: :text,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: {:provider, "s3_compatible"}
      },
      %{
        key: :secret_access_key,
        label: "Secret access key",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: "Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: {:provider, "s3_compatible"}
      },

      # ── Azure credential ──────────────────────────────────────────────────────
      %{
        key: :sas_token,
        label: "SAS token",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: true,
        hint:
          "Container-scoped SAS token (query string without leading ?). Must include read, write, delete, and list permissions. Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: {:provider, "azure_blob"}
      }
    ]
  end

  @impl true
  def open_connection(connection) do
    settings = connection.settings || %{}
    credentials = connection.credentials || %{}
    provider = settings["provider"] || "s3_compatible"

    case provider do
      "s3_compatible" -> S3.open(settings, credentials)
      "azure_blob" -> AzureBlob.open(settings, credentials)
      _ -> {:error, :unknown_provider}
    end
  end

  @impl true
  def check_connection(%{provider: "s3_compatible"} = state), do: S3.check(state)
  def check_connection(%{provider: "azure_blob"} = state), do: AzureBlob.check(state)
  def check_connection(_), do: {:error, :unknown_provider}

  @impl true
  def read(%{resource: key}, %{provider: "s3_compatible"} = state), do: S3.read(key, state)
  def read(%{resource: key}, %{provider: "azure_blob"} = state), do: AzureBlob.read(key, state)
  def read(_, _), do: {:error, :unknown_provider}

  @impl true
  def write(%{resource: key} = params, %{provider: "s3_compatible"} = state),
    do: S3.write(key, params, state)

  def write(%{resource: key} = params, %{provider: "azure_blob"} = state),
    do: AzureBlob.write(key, params, state)

  def write(_, _), do: {:error, :unknown_provider}

  @impl true
  def test_connection(connection) do
    case open_connection(connection) do
      {:ok, _state} -> :ok
      {:error, _} = error -> error
    end
  end

  defp provider_options do
    [
      {"S3-compatible (AWS S3, MinIO, SeaweedFS, Cloudflare R2, Backblaze B2)", "s3_compatible"},
      {"Azure Blob Storage", "azure_blob"}
    ]
  end
end

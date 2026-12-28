defmodule Contexla.Platform.Artifacts.StorageIntegrationTest do
  @moduledoc """
  Authenticated S3 round-trip tests against the pinned SeaweedFS service.

  Excluded by default (tag :s3). Run with:
    mix test --include s3

  Requires CONTEXLA_ARTIFACTS_ENDPOINT (or dev.exs config) pointing at a live
  SeaweedFS instance. The test bucket is created automatically via ensure_bucket/0.
  """

  use ExUnit.Case, async: false

  alias Contexla.Platform.Artifacts.Storage

  @moduletag :s3

  setup do
    if not Storage.configured?() do
      {:skip, "artifact storage not configured — set CONTEXLA_ARTIFACTS_ENDPOINT to run s3 tests"}
    else
      case Storage.ensure_bucket() do
        :ok -> :ok
        {:error, reason} -> raise "Could not ensure test bucket: #{inspect(reason)}"
      end
    end
  end

  test "put_object, get_object, delete_object round-trip" do
    key = "artifacts/integration-test-#{System.unique_integer([:positive])}"
    content = "hello artifacts #{:rand.uniform(1_000_000)}"
    content_type = "text/plain"

    assert :ok = Storage.put_object(key, content, content_type)
    assert {:ok, retrieved} = Storage.get_object(key)
    assert retrieved == content

    assert :ok = Storage.delete_object(key)
    assert {:error, :not_found} = Storage.get_object(key)
  end

  test "get_object returns :not_found for missing key" do
    missing = "artifacts/nonexistent-#{System.unique_integer([:positive])}"
    assert {:error, :not_found} = Storage.get_object(missing)
  end

  test "delete_object is idempotent for missing keys" do
    key = "artifacts/idempotent-#{System.unique_integer([:positive])}"
    :ok = Storage.put_object(key, "data", "text/plain")
    :ok = Storage.delete_object(key)
    assert :ok = Storage.delete_object(key)
  end

  test "check_health returns :ok against live storage" do
    assert :ok = Storage.check_health()
  end
end

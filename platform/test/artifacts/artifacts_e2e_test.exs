defmodule Contexla.Platform.Artifacts.E2ETest do
  @moduledoc """
  End-to-end lifecycle test for Artifacts: create → metadata → download → delete.

  Requires a live SeaweedFS instance (tagged :s3, excluded by default).
  Run with: mix test --include s3
  """

  use Contexla.Platform.Test.Support.DataCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Artifacts, Repo}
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

  describe "full artifact lifecycle" do
    test "create, get, download and delete via public facade" do
      ctx = user_context_fixture(admin_fixture())
      content = "artifact-e2e-#{System.unique_integer([:positive])}" |> String.duplicate(100)
      sha256 = :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

      # Create
      assert {:ok, artifact} =
               Artifacts.create(ctx, "platform", "e2e-test-#{System.unique_integer()}", %{
                 filename: "evidence.txt",
                 content_type: "text/plain",
                 bytes: content
               })

      assert artifact.filename == "evidence.txt"
      assert artifact.content_type == "text/plain"
      assert artifact.size_bytes == byte_size(content)
      assert artifact.sha256 == sha256
      assert String.starts_with?(artifact.object_key, "artifacts/")

      # Metadata persisted
      assert {:ok, found} = Artifacts.get(ctx, artifact.id)
      assert found.id == artifact.id
      assert found.sha256 == sha256

      # Download — verifies S3 round-trip and integrity check
      assert {:ok, bytes, downloaded_artifact} = Artifacts.download(ctx, artifact.id)
      assert bytes == content
      assert downloaded_artifact.id == artifact.id

      # Delete removes the DB record and S3 object
      assert :ok = Artifacts.delete(ctx, artifact.id)
      assert {:error, :not_found} = Artifacts.get(ctx, artifact.id)

      # Object is gone from S3 too
      assert {:error, :not_found} = Storage.get_object(artifact.object_key)
    end

    test "create_trusted lifecycle without UserContext" do
      content = "trusted-#{System.unique_integer([:positive])}"

      assert {:ok, artifact} =
               Artifacts.create_trusted(
                 "tool_invocation",
                 "inv-#{System.unique_integer()}",
                 nil,
                 "output.txt",
                 "text/plain",
                 content
               )

      assert {:ok, bytes, _} =
               Artifacts.download(user_context_fixture(admin_fixture()), artifact.id)

      assert bytes == content

      ctx = user_context_fixture(admin_fixture())
      assert :ok = Artifacts.delete(ctx, artifact.id)
    end

    test "file_too_large is rejected before any S3 upload" do
      ctx = user_context_fixture(admin_fixture())

      max_bytes =
        Application.get_env(:contexla, :artifacts, [])[:max_file_size_bytes] || 32 * 1024 * 1024

      oversized = :binary.copy(<<0>>, max_bytes + 1)

      count_before = Repo.aggregate(Contexla.Platform.Artifacts.Artifact, :count)

      assert {:error, {:file_too_large, _, _}} =
               Artifacts.create(ctx, "platform", "size-test", %{
                 filename: "big.bin",
                 content_type: "application/octet-stream",
                 bytes: oversized
               })

      # No DB record created
      assert Repo.aggregate(Contexla.Platform.Artifacts.Artifact, :count) == count_before
    end
  end
end

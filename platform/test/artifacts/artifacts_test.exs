defmodule Contexla.Platform.ArtifactsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Artifacts, Repo}
  alias Contexla.Platform.Artifacts.Artifact

  defp admin_ctx, do: user_context_fixture(admin_fixture())
  defp user_ctx, do: user_context_fixture(user_fixture())

  defp insert_app_instance(user_id) do
    id = Ecto.UUID.generate()

    Repo.insert_all("application_instances", [
      %{
        id: Ecto.UUID.dump!(id),
        application_id: "com.test.app",
        application_version: "1.0.0",
        name: "Test Instance #{System.unique_integer()}",
        status: "active",
        config: %{},
        created_by_user_id: Ecto.UUID.dump!(user_id),
        inserted_at: DateTime.utc_now(:second),
        updated_at: DateTime.utc_now(:second)
      }
    ])

    id
  end

  defp insert_artifact(attrs \\ %{}) do
    id = Ecto.UUID.generate()
    attrs_map = Map.new(attrs)

    defaults = %{
      id: Ecto.UUID.dump!(id),
      resource_type: "platform",
      resource_id: "test-#{System.unique_integer()}",
      application_instance_id: nil,
      object_key: "artifacts/#{id}",
      filename: "test.png",
      content_type: "image/png",
      size_bytes: 42,
      sha256: String.duplicate("a", 64),
      inserted_at: DateTime.utc_now(:second)
    }

    normalized =
      Enum.into(attrs_map, %{}, fn
        {:application_instance_id, val} when is_binary(val) and byte_size(val) == 36 ->
          {:application_instance_id, Ecto.UUID.dump!(val)}

        pair ->
          pair
      end)

    Repo.insert_all("artifacts", [Map.merge(defaults, normalized)])
    Repo.get!(Artifact, id)
  end

  defp insert_instance_artifact(instance_id, attrs \\ []) do
    insert_artifact(Map.merge(%{application_instance_id: instance_id}, Map.new(attrs)))
  end

  # ── create/4 authorization ────────────────────────────────────────────────────

  describe "create/4" do
    test "admin without instance_id reaches Storage (not unauthorized)" do
      ctx = admin_ctx()
      # Storage is not configured in test — expect :not_configured, not :unauthorized
      result =
        Artifacts.create(ctx, "platform", "res-1", %{
          filename: "file.png",
          content_type: "image/png",
          bytes: "data"
        })

      assert {:error, :not_configured} = result
    end

    test "admin with valid instance_id preserves the instance scope" do
      admin = admin_fixture()
      instance_id = insert_app_instance(admin.id)
      ctx = user_context_fixture(admin)

      result =
        Artifacts.create(ctx, "tool_invocation", "res-#{System.unique_integer()}", %{
          instance_id: instance_id,
          filename: "out.png",
          content_type: "image/png",
          bytes: "data"
        })

      # Storage not configured — but we must NOT get :unauthorized or :instance_not_found
      assert {:error, :not_configured} = result
    end

    test "admin with nonexistent instance_id returns instance_not_found" do
      ctx = admin_ctx()
      fake_id = Ecto.UUID.generate()

      assert {:error, :instance_not_found} =
               Artifacts.create(ctx, "tool_invocation", "res-1", %{
                 instance_id: fake_id,
                 filename: "file.png",
                 content_type: "image/png",
                 bytes: "data"
               })
    end

    test "non-admin without instance_id returns unauthorized" do
      ctx = user_ctx()

      assert {:error, :unauthorized} =
               Artifacts.create(ctx, "platform", "res-1", %{
                 filename: "file.png",
                 content_type: "image/png",
                 bytes: "data"
               })
    end

    test "non-admin with valid instance_id reaches Storage (not unauthorized)" do
      admin = admin_fixture()
      instance_id = insert_app_instance(admin.id)
      ctx = user_ctx()

      result =
        Artifacts.create(ctx, "tool_invocation", "res-#{System.unique_integer()}", %{
          instance_id: instance_id,
          filename: "out.pdf",
          content_type: "application/pdf",
          bytes: "data"
        })

      assert {:error, :not_configured} = result
    end

    test "non-admin with nonexistent instance_id returns instance_not_found" do
      ctx = user_ctx()
      fake_id = Ecto.UUID.generate()

      assert {:error, :instance_not_found} =
               Artifacts.create(ctx, "tool_invocation", "res-1", %{
                 instance_id: fake_id,
                 filename: "file.png",
                 content_type: "image/png",
                 bytes: "data"
               })
    end

    test "file exceeding max size returns file_too_large before Storage is called" do
      ctx = admin_ctx()

      max_bytes =
        Application.get_env(:contexla, :artifacts, [])[:max_file_size_bytes] || 32 * 1024 * 1024

      oversized = :binary.copy(<<0>>, max_bytes + 1)

      assert {:error, {:file_too_large, _, _}} =
               Artifacts.create(ctx, "platform", "size-test", %{
                 filename: "big.bin",
                 content_type: "application/octet-stream",
                 bytes: oversized
               })
    end
  end

  # ── get/2 authorization ───────────────────────────────────────────────────────

  describe "get/2" do
    test "admin can get platform artifact (no instance_id)" do
      artifact = insert_artifact(resource_type: "platform")
      assert {:ok, found} = Artifacts.get(admin_ctx(), artifact.id)
      assert found.id == artifact.id
    end

    test "non-admin cannot get platform artifact" do
      artifact = insert_artifact(resource_type: "platform", application_instance_id: nil)
      assert {:error, :unauthorized} = Artifacts.get(user_ctx(), artifact.id)
    end

    test "non-admin can get instance-scoped artifact" do
      admin = admin_fixture()
      instance_id = insert_app_instance(admin.id)
      artifact = insert_instance_artifact(instance_id)
      assert {:ok, found} = Artifacts.get(user_ctx(), artifact.id)
      assert found.id == artifact.id
    end

    test "returns not_found for missing id" do
      assert {:error, :not_found} = Artifacts.get(admin_ctx(), Ecto.UUID.generate())
    end
  end

  # ── list_for_resource/3 authorization ────────────────────────────────────────

  describe "list_for_resource/3" do
    test "admin gets all artifacts including platform ones" do
      admin = admin_fixture()
      resource_id = "res-#{System.unique_integer()}"
      _platform = insert_artifact(resource_type: "platform", resource_id: resource_id)
      instance_id = insert_app_instance(admin.id)

      _scoped =
        insert_instance_artifact(instance_id, resource_type: "platform", resource_id: resource_id)

      {:ok, artifacts} = Artifacts.list_for_resource(admin_ctx(), "platform", resource_id)
      assert length(artifacts) == 2
    end

    test "non-admin only gets instance-scoped artifacts" do
      admin = admin_fixture()
      resource_id = "res-#{System.unique_integer()}"

      _platform =
        insert_artifact(
          resource_type: "platform",
          resource_id: resource_id,
          application_instance_id: nil
        )

      instance_id = insert_app_instance(admin.id)

      scoped =
        insert_instance_artifact(instance_id, resource_type: "platform", resource_id: resource_id)

      {:ok, artifacts} = Artifacts.list_for_resource(user_ctx(), "platform", resource_id)
      assert length(artifacts) == 1
      assert hd(artifacts).id == scoped.id
    end
  end

  # ── download/2 authorization ──────────────────────────────────────────────────

  describe "download/2" do
    test "non-admin cannot download platform artifact" do
      artifact = insert_artifact(application_instance_id: nil)
      assert {:error, :unauthorized} = Artifacts.download(user_ctx(), artifact.id)
    end

    test "admin download attempts Storage (not unauthorized)" do
      artifact = insert_artifact(application_instance_id: nil)
      assert {:error, :not_configured} = Artifacts.download(admin_ctx(), artifact.id)
    end

    test "non-admin can attempt download of instance artifact (blocked by Storage)" do
      admin = admin_fixture()
      instance_id = insert_app_instance(admin.id)
      artifact = insert_instance_artifact(instance_id)
      assert {:error, :not_configured} = Artifacts.download(user_ctx(), artifact.id)
    end
  end

  # ── delete/2 authorization ────────────────────────────────────────────────────

  describe "delete/2" do
    test "admin delete attempt reaches Storage (not unauthorized)" do
      artifact = insert_artifact()
      result = Artifacts.delete(admin_ctx(), artifact.id)
      assert {:error, {:storage_delete_failed, :not_configured}} = result
    end

    test "non-admin cannot delete" do
      artifact = insert_artifact()
      assert {:error, :unauthorized} = Artifacts.delete(user_ctx(), artifact.id)
    end
  end
end

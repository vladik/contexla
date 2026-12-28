defmodule Contexla.Platform.ToolsCompleteTest do
  @moduledoc """
  Tests for Tools.complete/2 file-result form and get_tool_invocation authorization.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Tools, Repo}
  alias Contexla.Platform.Applications.Services

  @tool_id "com.contexla.tool.test"
  @tool_version "0.1.0"

  defp insert_invocation(actor_id, instance_id) do
    {:ok, inv} =
      Tools.create(%{
        tool_id: @tool_id,
        tool_version: @tool_version,
        actor_user_id: actor_id,
        application_instance_id: instance_id,
        input: %{}
      })

    # Mark running so complete/2 can finalize it
    {:ok, inv} = Tools.mark_running(inv, worker_node: "test@node")
    inv
  end

  defp insert_app_instance(user_id) do
    id = Ecto.UUID.generate()

    Repo.insert_all("application_instances", [
      %{
        id: Ecto.UUID.dump!(id),
        application_id: "com.contexla.test.application",
        application_version: "1.0.0",
        name: "Test Instance #{System.unique_integer()}",
        status: "active",
        config: %{},
        created_by_user_id: Ecto.UUID.dump!(user_id),
        inserted_at: NaiveDateTime.utc_now(:second),
        updated_at: NaiveDateTime.utc_now(:second)
      }
    ])

    id
  end

  # ── Tools.complete/2 with files ───────────────────────────────────────────────

  describe "Tools.complete/2 — {:ok, output, files} form" do
    test "empty files list completes invocation with output unchanged" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      result = Tools.complete(inv.id, {:ok, %{"result" => "ok"}, []})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :succeeded
      assert updated.output == %{"result" => "ok"}
    end

    test "too many files marks invocation as failed with structured error" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      max_files = Application.get_env(:contexla, :artifacts, [])[:max_files_per_invocation] || 10

      files =
        for i <- 1..(max_files + 1),
            do: %{name: "f#{i}", filename: "f#{i}.txt", content_type: "text/plain", bytes: "data"}

      result = Tools.complete(inv.id, {:ok, %{}, files})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :failed
      assert updated.error["reason"] =~ "too_many_files"
    end

    test "aggregate size exceeding limit marks invocation as failed" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      max_bytes =
        Application.get_env(:contexla, :artifacts, [])[:max_file_size_bytes] || 32 * 1024 * 1024

      oversized = :binary.copy(<<0>>, max_bytes + 1)

      files = [
        %{
          name: "big",
          filename: "big.bin",
          content_type: "application/octet-stream",
          bytes: oversized
        }
      ]

      result = Tools.complete(inv.id, {:ok, %{}, files})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :failed
      assert updated.error["reason"] =~ "aggregate_size_exceeded"
    end

    test "storage not configured causes artifact_storage_failed" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      files = [
        %{name: "shot", filename: "shot.png", content_type: "image/png", bytes: "png-bytes"}
      ]

      result = Tools.complete(inv.id, {:ok, %{"url" => "https://example.com"}, files})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      # Storage is not configured in test — artifact creation fails → invocation marked failed
      assert updated.status == :failed
      assert updated.error["reason"] == "artifact_storage_failed"
      assert updated.error["files"] == ["shot"]
    end

    test "non-map file entry marks invocation failed with validation error" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      result = Tools.complete(inv.id, {:ok, %{}, ["not_a_map"]})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :failed
      assert updated.error["reason"] == "invalid_file_entry"
      assert updated.error["detail"] =~ "must be maps"
    end

    test "non-string file name marks invocation failed with validation error" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      files = [
        %{name: 42, filename: "a.png", content_type: "image/png", bytes: "bytes"}
      ]

      result = Tools.complete(inv.id, {:ok, %{}, files})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :failed
      assert updated.error["reason"] == "invalid_file_entry"
      assert updated.error["detail"] =~ "string"
    end

    test "duplicate file names return validation error and mark invocation failed" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      files = [
        %{name: "shot", filename: "a.png", content_type: "image/png", bytes: "bytes1"},
        %{name: "shot", filename: "b.png", content_type: "image/png", bytes: "bytes2"}
      ]

      result = Tools.complete(inv.id, {:ok, %{}, files})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :failed
      assert updated.error["reason"] == "invalid_file_entry"
      assert updated.error["detail"] =~ "duplicate"
    end

    test "missing bytes in file entry marks invocation failed with validation error" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      files = [
        %{name: "shot", filename: "a.png", content_type: "image/png", bytes: nil}
      ]

      result = Tools.complete(inv.id, {:ok, %{}, files})
      assert {:ok, _} = result

      {:ok, updated} = Tools.fetch_by_id(inv.id)
      assert updated.status == :failed
      assert updated.error["reason"] == "invalid_file_entry"
    end

    test "not_running invocation is rejected without storing any artifacts" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      # Finalize the invocation so it is no longer :running
      Tools.complete(inv.id, {:ok, %{"pre" => "done"}})

      files = [
        %{name: "shot", filename: "shot.png", content_type: "image/png", bytes: "bytes"}
      ]

      # Second completion attempt should be rejected
      assert {:error, :not_running} = Tools.complete(inv.id, {:ok, %{}, files})
    end
  end

  # ── get_tool_invocation authorization ────────────────────────────────────────

  describe "Services.get_tool_invocation/3 — instance scoping" do
    test "returns invocation when instance_id matches" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      assert {:ok, found} = Services.get_tool_invocation(user.id, instance_id, inv.id)
      assert found.id == inv.id
    end

    test "returns not_found when instance_id does not match" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      other_instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      assert {:error, :not_found} =
               Services.get_tool_invocation(user.id, other_instance_id, inv.id)
    end

    test "returns not_found for nonexistent invocation_id" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)

      assert {:error, :not_found} =
               Services.get_tool_invocation(user.id, instance_id, Ecto.UUID.generate())
    end

    test "returns actor_not_found for nonexistent actor_id" do
      user = user_fixture()
      instance_id = insert_app_instance(user.id)
      inv = insert_invocation(user.id, instance_id)

      assert {:error, :actor_not_found} =
               Services.get_tool_invocation(Ecto.UUID.generate(), instance_id, inv.id)
    end
  end
end

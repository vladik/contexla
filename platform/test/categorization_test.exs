defmodule Contexla.Platform.CategorizationTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Categorization
  alias Contexla.Platform.Categorization.{Tag, ResourceTag}
  alias Contexla.Platform.{AuditLog, Repo}

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  @resource_type "application_instance"

  setup do
    admin = admin_fixture()
    admin_ctx = user_context_fixture(admin)
    user = user_fixture()
    user_ctx = user_context_fixture(user)

    {:ok, instance} =
      Contexla.Platform.Applications.create_instance(admin_ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Tag Test Instance",
        "config" => %{}
      })

    {:ok, instance2} =
      Contexla.Platform.Applications.create_instance(admin_ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Tag Test Instance 2",
        "config" => %{}
      })

    %{
      admin_ctx: admin_ctx,
      user_ctx: user_ctx,
      instance: instance,
      instance2: instance2
    }
  end

  # ── list_tags ──────────────────────────────────────────────────────────────

  describe "list_tags/1" do
    test "returns empty catalog initially", %{admin_ctx: ctx} do
      assert [] = Categorization.list_tags(ctx)
    end

    test "returns all catalog tags after creation", %{admin_ctx: ctx, instance: instance} do
      {:ok, _} = Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Beta")
      {:ok, _} = Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")

      tags = Categorization.list_tags(ctx)
      names = Enum.map(tags, & &1.name)
      assert names == ["Alpha", "Beta"]
    end

    test "is accessible to regular users", %{user_ctx: ctx} do
      assert [] = Categorization.list_tags(ctx)
    end

    test "returns unauthorized for unauthenticated context" do
      ctx = %Contexla.Platform.Identity.UserContext{user: nil, role: :operator}
      assert {:error, :unauthorized} = Categorization.list_tags(ctx)
    end
  end

  # ── create_and_assign_tag ──────────────────────────────────────────────────

  describe "create_and_assign_tag/4" do
    test "creates a new catalog tag and assigns it", %{admin_ctx: ctx, instance: instance} do
      assert {:ok, tag} =
               Categorization.create_and_assign_tag(
                 ctx,
                 @resource_type,
                 instance.id,
                 "Production"
               )

      assert tag.name == "Production"
      assert tag.normalized_name == "production"

      assert {:ok, [^tag]} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)

      events = AuditLog.list_for_instance(ctx, instance.id)
      assert Enum.any?(events, &(&1.action == "tag.assigned"))

      all_tags = AuditLog.list_for_instance(ctx, instance.id)
      _ = all_tags
    end

    test "reuses an existing tag with same normalized name (case variant)", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, tag1} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Production")

      {:ok, tag2} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance2.id, " production ")

      assert tag1.id == tag2.id
      assert tag1.name == "Production"
      assert tag2.name == "Production"
    end

    test "is idempotent for duplicate assignment", %{admin_ctx: ctx, instance: instance} do
      {:ok, _} = Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")
      {:ok, tag} = Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")

      assert tag.name == "Alpha"
      assert {:ok, [^tag]} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)
    end

    test "preserves the winning display name on concurrent normalized-name conflict", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, tag1} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "STAGING")

      {:ok, tag2} =
        Contexla.Platform.Repo.transaction(fn ->
          case Categorization.create_and_assign_tag(ctx, @resource_type, instance2.id, "staging") do
            {:ok, t} -> t
            {:error, r} -> Repo.rollback(r)
          end
        end)

      assert tag1.id == tag2.id
      assert tag1.name == "STAGING"
      assert 1 == Repo.aggregate(Tag, :count)
    end

    test "rejects control characters in tag name", %{admin_ctx: ctx, instance: instance} do
      assert {:error, _} =
               Categorization.create_and_assign_tag(
                 ctx,
                 @resource_type,
                 instance.id,
                 "bad\x01tag"
               )
    end

    test "rejects empty tag name", %{admin_ctx: ctx, instance: instance} do
      assert {:error, _} =
               Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "")
    end

    test "rejects tag name longer than 64 characters", %{admin_ctx: ctx, instance: instance} do
      long = String.duplicate("x", 65)

      assert {:error, _} =
               Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, long)
    end

    test "rejects unsupported resource type", %{admin_ctx: ctx, instance: instance} do
      assert {:error, :unsupported_resource_type} =
               Categorization.create_and_assign_tag(ctx, "connection", instance.id, "tag")
    end

    test "rejects unknown resource_id", %{admin_ctx: ctx} do
      assert {:error, :resource_not_found} =
               Categorization.create_and_assign_tag(
                 ctx,
                 @resource_type,
                 Ecto.UUID.generate(),
                 "tag"
               )
    end

    test "rejects unauthorized context", %{instance: instance} do
      bad_ctx = %Contexla.Platform.Identity.UserContext{user: nil, role: :admin}

      assert {:error, :unauthorized} =
               Categorization.create_and_assign_tag(bad_ctx, @resource_type, instance.id, "tag")
    end
  end

  # ── assign_tag ─────────────────────────────────────────────────────────────

  describe "assign_tag/4" do
    test "assigns an existing catalog tag", %{admin_ctx: ctx, instance: instance} do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")

      {:ok, instance2} =
        Contexla.Platform.Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Another Instance",
          "config" => %{}
        })

      assert {:ok, ^tag} = Categorization.assign_tag(ctx, @resource_type, instance2.id, tag.id)
      assert {:ok, [^tag]} = Categorization.list_resource_tags(ctx, @resource_type, instance2.id)
    end

    test "is a no-op when already assigned", %{admin_ctx: ctx, instance: instance} do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")

      assert {:ok, ^tag} = Categorization.assign_tag(ctx, @resource_type, instance.id, tag.id)
      assert {:ok, [^tag]} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)
    end

    test "rejects unknown tag_id", %{admin_ctx: ctx, instance: instance} do
      assert {:error, :tag_not_found} =
               Categorization.assign_tag(ctx, @resource_type, instance.id, Ecto.UUID.generate())
    end

    test "rejects unauthorized context", %{instance: instance} do
      bad_ctx = %Contexla.Platform.Identity.UserContext{user: nil, role: :admin}

      assert {:error, :unauthorized} =
               Categorization.assign_tag(
                 bad_ctx,
                 @resource_type,
                 instance.id,
                 Ecto.UUID.generate()
               )
    end
  end

  # ── remove_tag ─────────────────────────────────────────────────────────────

  describe "remove_tag/4" do
    test "removes an assigned tag and audits", %{admin_ctx: ctx, instance: instance} do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")

      assert :ok = Categorization.remove_tag(ctx, @resource_type, instance.id, tag.id)
      assert {:ok, []} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)

      events = AuditLog.list_for_instance(ctx, instance.id)
      assert Enum.any?(events, &(&1.action == "tag.unassigned"))
    end

    test "is a no-op when not assigned", %{admin_ctx: ctx, instance: instance} do
      assert :ok =
               Categorization.remove_tag(ctx, @resource_type, instance.id, Ecto.UUID.generate())
    end

    test "does not remove catalog tag or other instance's assignment", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Shared")

      {:ok, _} = Categorization.assign_tag(ctx, @resource_type, instance2.id, tag.id)
      :ok = Categorization.remove_tag(ctx, @resource_type, instance.id, tag.id)

      assert {:ok, []} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)
      assert {:ok, [^tag]} = Categorization.list_resource_tags(ctx, @resource_type, instance2.id)
      assert 1 == Repo.aggregate(Tag, :count)
    end

    test "rejects unauthorized context", %{instance: instance} do
      bad_ctx = %Contexla.Platform.Identity.UserContext{user: nil, role: :admin}

      assert {:error, :unauthorized} =
               Categorization.remove_tag(
                 bad_ctx,
                 @resource_type,
                 instance.id,
                 Ecto.UUID.generate()
               )
    end
  end

  # ── 20-tag limit ───────────────────────────────────────────────────────────

  describe "20-tag limit" do
    test "allows exactly 20 tags and rejects the 21st", %{admin_ctx: ctx, instance: instance} do
      for i <- 1..20 do
        assert {:ok, _} =
                 Categorization.create_and_assign_tag(
                   ctx,
                   @resource_type,
                   instance.id,
                   "Tag #{i}"
                 )
      end

      assert {:error, :tag_limit_exceeded} =
               Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Tag 21")
    end

    test "already-assigned tags do not count toward the cap check", %{
      admin_ctx: ctx,
      instance: instance
    } do
      for i <- 1..20 do
        {:ok, _} =
          Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Tag #{i}")
      end

      # Re-assigning an existing tag is a no-op, not a limit error
      {:ok, existing} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Tag 1")

      assert {:ok, ^existing} =
               Categorization.assign_tag(ctx, @resource_type, instance.id, existing.id)
    end

    test "cap is per-resource; other instances are unaffected", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      for i <- 1..20 do
        {:ok, _} =
          Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Cap Tag #{i}")
      end

      assert {:ok, _} =
               Categorization.create_and_assign_tag(
                 ctx,
                 @resource_type,
                 instance2.id,
                 "Cap Tag 1"
               )
    end
  end

  # ── list_tags_for_resources ────────────────────────────────────────────────

  describe "list_tags_for_resources/3" do
    test "returns a map with empty lists for untagged resources", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      assert {:ok, result} =
               Categorization.list_tags_for_resources(
                 ctx,
                 @resource_type,
                 [instance.id, instance2.id]
               )

      assert result == %{instance.id => [], instance2.id => []}
    end

    test "returns tags keyed by resource_id", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Alpha")

      assert {:ok, result} =
               Categorization.list_tags_for_resources(
                 ctx,
                 @resource_type,
                 [instance.id, instance2.id]
               )

      assert result[instance.id] == [tag]
      assert result[instance2.id] == []
    end

    test "returns empty map for empty ID list", %{admin_ctx: ctx} do
      assert {:ok, %{}} = Categorization.list_tags_for_resources(ctx, @resource_type, [])
    end

    test "rejects unsupported resource type", %{admin_ctx: ctx, instance: instance} do
      assert {:error, :unsupported_resource_type} =
               Categorization.list_tags_for_resources(ctx, "connection", [instance.id])
    end

    test "rejects invalid resource IDs", %{admin_ctx: ctx} do
      assert {:error, :invalid_resource_ids} =
               Categorization.list_tags_for_resources(ctx, @resource_type, [""])
    end

    test "returns only entries for the requested IDs, not others", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, _} = Categorization.create_and_assign_tag(ctx, @resource_type, instance2.id, "Beta")

      assert {:ok, result} =
               Categorization.list_tags_for_resources(ctx, @resource_type, [instance.id])

      refute Map.has_key?(result, instance2.id)
      assert result[instance.id] == []
    end

    test "returns unauthorized for unauthenticated context", %{instance: instance} do
      bad_ctx = %Contexla.Platform.Identity.UserContext{user: nil, role: :admin}

      assert {:error, :unauthorized} =
               Categorization.list_tags_for_resources(bad_ctx, @resource_type, [instance.id])
    end
  end

  # ── shared catalog identity ────────────────────────────────────────────────

  describe "shared catalog identity" do
    test "one catalog tag is shared across two instances", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, t1} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Shared")

      {:ok, t2} = Categorization.assign_tag(ctx, @resource_type, instance2.id, t1.id)

      assert t1.id == t2.id
      assert 1 == Repo.aggregate(Tag, :count)
      assert 2 == Repo.aggregate(ResourceTag, :count)
    end

    test "unused catalog tag is retained after unassignment", %{
      admin_ctx: ctx,
      instance: instance
    } do
      {:ok, tag} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Unused")

      :ok = Categorization.remove_tag(ctx, @resource_type, instance.id, tag.id)

      assert 1 == Repo.aggregate(Tag, :count)
      assert 0 == Repo.aggregate(ResourceTag, :count)
    end
  end

  # ── sync_instance_tags ─────────────────────────────────────────────────────

  describe "sync_instance_tags/6" do
    test "atomically removes, assigns, and creates tags in one transaction", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      {:ok, to_remove} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "ToRemove")

      {:ok, to_assign} =
        Categorization.create_and_assign_tag(ctx, @resource_type, instance2.id, "ToAssign")

      result =
        Categorization.sync_instance_tags(
          ctx,
          @resource_type,
          instance.id,
          [to_remove.id],
          [to_assign.id],
          ["BrandNew"]
        )

      assert {:ok, _} = result

      {:ok, assigned} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)
      names = Enum.map(assigned, & &1.name)

      refute "ToRemove" in names
      assert "ToAssign" in names
      assert "BrandNew" in names
    end

    test "rolls back all changes when a create exceeds the tag limit", %{
      admin_ctx: ctx,
      instance: instance
    } do
      for i <- 1..19 do
        {:ok, _} =
          Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Tag#{i}")
      end

      result =
        Categorization.sync_instance_tags(
          ctx,
          @resource_type,
          instance.id,
          [],
          [],
          ["WillFit", "WillExceed"]
        )

      assert {:error, :tag_limit_exceeded} = result

      all_tags = Categorization.list_tags(ctx)
      refute Enum.any?(all_tags, &(&1.name == "WillFit"))
      refute Enum.any?(all_tags, &(&1.name == "WillExceed"))

      {:ok, assigned} = Categorization.list_resource_tags(ctx, @resource_type, instance.id)
      assert 19 == length(assigned)
    end

    test "is idempotent for concurrent same-name creation", %{
      admin_ctx: ctx,
      instance: instance,
      instance2: instance2
    } do
      task1 =
        Task.async(fn ->
          Categorization.sync_instance_tags(
            ctx,
            @resource_type,
            instance.id,
            [],
            [],
            ["Concurrent"]
          )
        end)

      task2 =
        Task.async(fn ->
          Categorization.sync_instance_tags(
            ctx,
            @resource_type,
            instance2.id,
            [],
            [],
            ["Concurrent"]
          )
        end)

      Task.await(task1)
      Task.await(task2)

      tags = Categorization.list_tags(ctx)
      concurrent_tags = Enum.filter(tags, &(&1.name == "Concurrent"))
      assert 1 == length(concurrent_tags)
    end

    test "returns unauthorized for unauthenticated context", %{instance: instance} do
      bad_ctx = %Contexla.Platform.Identity.UserContext{user: nil, role: :admin}

      assert {:error, :unauthorized} =
               Categorization.sync_instance_tags(
                 bad_ctx,
                 @resource_type,
                 instance.id,
                 [],
                 [],
                 []
               )
    end
  end
end

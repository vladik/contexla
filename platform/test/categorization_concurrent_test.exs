defmodule Contexla.Platform.CategorizationConcurrentTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Categorization
  alias Contexla.Platform.Categorization.Tag
  alias Contexla.Platform.Repo

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  @resource_type "application_instance"

  setup do
    admin = admin_fixture()
    admin_ctx = user_context_fixture(admin)

    {:ok, instance} =
      Contexla.Platform.Applications.create_instance(admin_ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Concurrent Tag Test A",
        "config" => %{}
      })

    {:ok, instance2} =
      Contexla.Platform.Applications.create_instance(admin_ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Concurrent Tag Test B",
        "config" => %{}
      })

    %{admin_ctx: admin_ctx, instance: instance, instance2: instance2}
  end

  describe "concurrent same-name tag creation" do
    test "two tasks creating the same tag name via separate connections produce one catalog entry",
         %{admin_ctx: ctx, instance: instance, instance2: instance2} do
      parent = self()

      tasks =
        for {inst, name} <- [{instance, "RaceTag"}, {instance2, "RaceTag"}] do
          Task.async(fn ->
            Ecto.Adapters.SQL.Sandbox.allow(Repo, parent, self())
            Categorization.create_and_assign_tag(ctx, @resource_type, inst.id, name)
          end)
        end

      results = Task.await_many(tasks, 5000)

      assert Enum.all?(results, &match?({:ok, _}, &1))

      tag_ids = Enum.map(results, fn {:ok, tag} -> tag.id end)
      assert [_single] = Enum.uniq(tag_ids)

      assert 1 == Repo.aggregate(Tag, :count)
    end
  end

  describe "concurrent 20-tag limit" do
    test "exactly one task wins the last slot when two race for it via separate connections",
         %{admin_ctx: ctx, instance: instance} do
      for i <- 1..19 do
        {:ok, _} =
          Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, "Cap Tag #{i}")
      end

      parent = self()

      tasks =
        for name <- ["Race Tag A", "Race Tag B"] do
          Task.async(fn ->
            Ecto.Adapters.SQL.Sandbox.allow(Repo, parent, self())
            Categorization.create_and_assign_tag(ctx, @resource_type, instance.id, name)
          end)
        end

      results = Task.await_many(tasks, 5000)

      successes = Enum.count(results, &match?({:ok, _}, &1))
      failures = Enum.count(results, &match?({:error, :tag_limit_exceeded}, &1))

      assert successes == 1
      assert failures == 1
    end
  end
end

defmodule Contexla.Platform.Test.Intelligence.ToolsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.{Tools, Approvals}
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    user = user_fixture()
    other_user = user_fixture()
    ctx = user_context_fixture(user)
    other_ctx = user_context_fixture(other_user)
    instance_id = Ecto.UUID.generate()

    %{
      user: user,
      other_user: other_user,
      ctx: ctx,
      other_ctx: other_ctx,
      instance_id: instance_id
    }
  end

  # --- Alias mapping ---

  describe "specs/1" do
    test "returns only aliased names — no dots or slashes", %{ctx: ctx} do
      specs = Tools.specs(ctx)

      for spec <- specs do
        refute String.contains?(spec.name, "."),
               "spec name #{inspect(spec.name)} contains a dot — must use __ separator"

        refute String.contains?(spec.name, "/"),
               "spec name #{inspect(spec.name)} contains a slash — must use __ separator"
      end
    end

    test "platform tools appear with __ separator", %{ctx: ctx} do
      names = Tools.specs(ctx) |> Enum.map(& &1.name)
      assert "contexla__list_instances" in names
      assert "contexla__list_connections" in names
      assert "contexla__get_approval" in names
      assert "contexla__get_invocation" in names
      assert "contexla__get_operation_run" in names
    end
  end

  # --- Dispatch: unknown alias ---

  describe "dispatch/3 — unknown alias" do
    test "rejects a completely unknown tool name", %{ctx: ctx} do
      assert {:error, msg} = Tools.dispatch(ctx, "bogus__nonexistent_tool", %{})
      assert msg =~ "Unknown tool"
    end

    test "rejects a canonical name passed directly — only aliased names accepted", %{ctx: ctx} do
      assert {:error, msg} = Tools.dispatch(ctx, "contexla.list_instances", %{})
      assert msg =~ "Unknown tool"
    end

    test "rejects a tool name with slashes passed directly", %{ctx: ctx} do
      assert {:error, msg} = Tools.dispatch(ctx, "some_tool/operation", %{})
      assert msg =~ "Unknown tool"
    end
  end

  # --- Dispatch: missing required args ---

  describe "dispatch/3 — missing required arguments" do
    test "get_approval with no request_id returns error", %{ctx: ctx} do
      assert {:error, msg} = Tools.dispatch(ctx, "contexla__get_approval", %{})
      assert msg =~ "request_id"
    end

    test "get_invocation with no invocation_id returns error", %{ctx: ctx} do
      assert {:error, msg} = Tools.dispatch(ctx, "contexla__get_invocation", %{})
      assert msg =~ "invocation_id"
    end

    test "get_operation_run with no run_id returns error", %{ctx: ctx} do
      assert {:error, msg} = Tools.dispatch(ctx, "contexla__get_operation_run", %{})
      assert msg =~ "run_id"
    end
  end

  # --- Dispatch: approval scoping ---

  describe "dispatch/3 — approval scoping" do
    test "user can read their own approval request", %{
      ctx: ctx,
      instance_id: iid
    } do
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: iid,
          operation_id: "test.read_own",
          input: %{}
        })

      assert {:ok, text} =
               Tools.dispatch(ctx, "contexla__get_approval", %{"request_id" => req.id})

      assert text =~ req.id
      assert text =~ "pending"
    end

    test "user cannot read another user's approval request", %{
      ctx: owner_ctx,
      other_ctx: other_ctx,
      instance_id: iid
    } do
      {:ok, req} =
        Approvals.create_request(owner_ctx, %{
          instance_id: iid,
          operation_id: "test.cross_user_read",
          input: %{}
        })

      assert {:error, msg} =
               Tools.dispatch(other_ctx, "contexla__get_approval", %{"request_id" => req.id})

      assert msg =~ "not found"
      refute msg =~ "owner"
    end

    test "returns not_found for a totally nonexistent request ID", %{ctx: ctx} do
      fake_id = Ecto.UUID.generate()

      assert {:error, msg} =
               Tools.dispatch(ctx, "contexla__get_approval", %{"request_id" => fake_id})

      assert msg =~ "not found"
    end
  end

  # --- Dispatch: instance_id validation for app operations ---

  describe "dispatch/3 — instance_id validation" do
    test "rejects nil instance_id for an application operation alias", %{ctx: ctx} do
      # Pick the first application-sourced spec alias (if any registered in test env).
      # If none, test the tool package path directly with a fake tool alias.
      # Either way: missing instance_id must produce a specific error, never dispatch.
      aliases = Tools.specs(ctx) |> Enum.map(& &1.name)

      # At minimum the platform tools must all be present — if any app aliases exist,
      # calling one without instance_id must return an error.
      non_platform =
        Enum.reject(aliases, fn n -> String.starts_with?(n, "contexla__") end)

      if non_platform != [] do
        [alias_name | _] = non_platform

        assert {:error, msg} = Tools.dispatch(ctx, alias_name, %{})
        assert msg =~ "instance_id"
      end
    end

    test "rejects a malformed (non-UUID) instance_id for a tool package alias", %{ctx: ctx} do
      # Build a fake tool alias to test the UUID validation path in invoke_tool_package.
      # This requires a registered tool — skip if none available in test env.
      tool_specs =
        Tools.specs(ctx)
        |> Enum.filter(fn s ->
          String.contains?(s.name, "__") and not String.starts_with?(s.name, "contexla__")
        end)

      # Only run when at least one non-platform alias is registered
      if tool_specs != [] do
        [spec | _] = tool_specs
        result = Tools.dispatch(ctx, spec.name, %{"instance_id" => "not-a-uuid"})
        assert {:error, msg} = result
        assert msg =~ "instance_id" or msg =~ "Invalid" or msg =~ "invalid"
      end
    end
  end

  # --- Dispatch: platform tools execute without instance_id ---

  describe "dispatch/3 — platform tools" do
    test "list_instances returns ok", %{ctx: ctx} do
      assert {:ok, _text} = Tools.dispatch(ctx, "contexla__list_instances", %{})
    end

    test "list_connections returns ok", %{ctx: ctx} do
      assert {:ok, _text} = Tools.dispatch(ctx, "contexla__list_connections", %{})
    end
  end

  # --- Argument schema validation ---

  describe "dispatch/3 — schema validation" do
    test "rejects unexpected field for a platform tool with additionalProperties:false", %{
      ctx: ctx
    } do
      # list_instances has additionalProperties: false and empty properties.
      result = Tools.dispatch(ctx, "contexla__list_instances", %{"unexpected_key" => "value"})
      assert {:error, msg} = result
      assert msg =~ "Invalid arguments"
      assert msg =~ "unexpected"
    end

    test "rejects wrong type for a required UUID field", %{ctx: ctx} do
      # get_approval requires request_id as a string; integer should fail.
      result = Tools.dispatch(ctx, "contexla__get_approval", %{"request_id" => 12_345})
      assert {:error, msg} = result
      assert msg =~ "Invalid arguments"
    end

    test "rejects missing required field before execution — no Side effects", %{ctx: ctx} do
      alias Contexla.Platform.Operations.Run

      run_count_before = Contexla.Platform.Repo.aggregate(Run, :count)

      # test.approved requires instance_id; calling with %{} fails schema validation before execution.
      result = Tools.dispatch(ctx, "test__approved", %{})
      assert {:error, msg} = result
      assert msg =~ "Invalid arguments"

      run_count_after = Contexla.Platform.Repo.aggregate(Run, :count)
      assert run_count_before == run_count_after
    end
  end

  # --- Alias deduplication ---

  describe "dedup_aliases — collision exclusion" do
    test "all tools with the same alias are excluded, none kept as winner" do
      # Build two specs that produce the same alias via different canonical names.
      # "a.b" and "a/b" both alias to "a__b" via to_alias/1.
      make_spec = fn name ->
        %{
          name: name,
          description: "test",
          input_schema: %{"type" => "object", "properties" => %{}}
        }
      end

      unique = make_spec.("unique.tool")
      collision_1 = make_spec.("x.collide")
      collision_2 = make_spec.("x/collide")

      # Verify they actually collide
      assert Tools.to_alias("x.collide") == Tools.to_alias("x/collide")

      result = Tools.dedup_aliases([unique, collision_1, collision_2])
      result_names = Enum.map(result, & &1.name)

      # The unique tool is kept
      assert "unique.tool" in result_names

      # Both colliding tools are excluded — neither is the "winner"
      refute "x.collide" in result_names
      refute "x/collide" in result_names
    end

    test "non-colliding tools are all preserved" do
      make_spec = fn name ->
        %{
          name: name,
          description: "test",
          input_schema: %{"type" => "object", "properties" => %{}}
        }
      end

      specs = [make_spec.("a.b"), make_spec.("c.d"), make_spec.("e.f")]
      result = Tools.dedup_aliases(specs)
      assert length(result) == 3
    end
  end
end

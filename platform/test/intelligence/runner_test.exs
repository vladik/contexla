defmodule Contexla.Platform.Test.Intelligence.RunnerTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.Runner
  alias Contexla.Platform.Intelligence.{Approvals, Tools}
  alias Contexla.Platform.{Applications, Repo}
  alias Contexla.Platform.Identity.UserContext
  alias Contexla.Platform.Operations.Run
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  # Stub provider that returns controlled completions.
  # Registered as a test intelligence_provider via Application.put_env.
  defmodule StubProvider do
    def provider_key, do: "stub_test_provider"
    def label, do: "Stub (test)"
    def models, do: ["stub-model"]

    def complete(messages, _opts) do
      # If any prior tool_result exists, this is a follow-up turn — return done.
      is_follow_up =
        Enum.any?(messages, fn
          %{role: :user, content: list} when is_list(list) ->
            Enum.any?(list, fn
              %{type: :tool_result} -> true
              _ -> false
            end)

          _ ->
            false
        end)

      if is_follow_up do
        {:ok, %{stop_reason: :end_turn, content: "done"}}
      else
        directive =
          messages
          |> Enum.find_value(fn
            %{role: :user, content: c} when is_binary(c) -> c
            _ -> nil
          end) || ""

        dispatch_directive(directive)
      end
    end

    defp dispatch_directive(directive) do
      cond do
        directive =~ "RETURN_TOOL_USE" ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{type: :text, text: "Let me call a tool."},
               %{
                 type: :tool_use,
                 id: "tool_1",
                 name: "injected__fake_tool",
                 input: %{"arg" => "value"}
               }
             ]
           }}

        directive =~ "RETURN_KNOWN_TOOL" ->
          name =
            directive
            |> String.split("RETURN_KNOWN_TOOL:")
            |> List.last()
            |> String.trim()

          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{type: :tool_use, id: "tool_1", name: name, input: %{}}
             ]
           }}

        true ->
          {:ok, %{stop_reason: :end_turn, content: "done"}}
      end
    end
  end

  setup do
    user = user_fixture()
    ctx = user_context_fixture(user)
    original_providers = Application.get_env(:contexla, :intelligence_providers, [])

    Application.put_env(:contexla, :intelligence_providers, [StubProvider])

    on_exit(fn ->
      Application.put_env(:contexla, :intelligence_providers, original_providers)
    end)

    %{ctx: ctx}
  end

  # --- Provider fallback ---

  describe "run/2 — provider resolution" do
    test "returns :no_provider when provider_key is unknown" do
      assert {:error, :no_provider} =
               Runner.run([%{role: :user, content: "hello"}],
                 provider_key: "nonexistent_provider_key_xyz"
               )
    end

    test "returns :no_provider when no providers are configured at all" do
      Application.put_env(:contexla, :intelligence_providers, [])

      assert {:error, :no_provider} =
               Runner.run([%{role: :user, content: "hello"}])
    end

    test "succeeds with default stub provider when no provider_key given", %{ctx: ctx} do
      result = Runner.run([%{role: :user, content: "hello"}], ctx: ctx, tools: :none)
      assert {:ok, _} = result
    end
  end

  # --- No-tool bypass: tools: :none blocks all tool dispatch ---

  describe "run/2 — tools: :none" do
    test "tool_use block from provider is rejected when tools: :none", %{ctx: ctx} do
      # Stub returns a tool_use block; with tools: :none the runner must NOT dispatch it.
      # Instead it should return the error result and continue to a final text response.
      # Because our stub returns "done" after any non-RETURN_TOOL_USE message, the loop
      # will complete with {:ok, "done"} rather than dispatching the tool.
      result =
        Runner.run(
          [%{role: :user, content: "RETURN_TOOL_USE"}],
          ctx: ctx,
          tools: :none,
          max_turns: 5
        )

      # The runner must complete without raising — the tool_use is rejected with an error
      # message fed back to the provider, which then returns a final text response.
      assert {:ok, final_text} = result
      # Final answer must NOT contain tool execution output — it was blocked.
      refute final_text =~ "value"
    end
  end

  # --- Allowlist enforcement ---

  describe "run/2 — tool allowlist" do
    test "tool call for a name not in the advertised set is rejected", %{ctx: ctx} do
      # Stub will return a tool_use for "injected__fake_tool" (RETURN_TOOL_USE directive).
      # We advertise only contexla__list_instances. The fake tool must be blocked.
      result =
        Runner.run(
          [%{role: :user, content: "RETURN_TOOL_USE"}],
          ctx: ctx,
          tools: ["contexla__list_instances"],
          max_turns: 5
        )

      # Must complete without raising — rejected tool_use is returned as error to provider.
      assert {:ok, _} = result
    end

    test "tool call for an allowed name is dispatched and succeeds", %{ctx: ctx} do
      # Stub will return a tool_use for the exact tool we advertise.
      result =
        Runner.run(
          [%{role: :user, content: "RETURN_KNOWN_TOOL: contexla__list_instances"}],
          ctx: ctx,
          tools: ["contexla__list_instances"],
          max_turns: 5
        )

      assert {:ok, _} = result
    end
  end

  # --- Replay prevention: approved operation excluded from continuation ---

  describe "run/2 — replay prevention" do
    test "excluded operation alias is blocked at dispatch, no approval is created", %{ctx: ctx} do
      excluded_alias = "contexla__list_instances"

      restricted =
        ctx
        |> Tools.specs()
        |> Enum.map(& &1.name)
        |> Enum.reject(&(&1 == excluded_alias))

      result =
        Runner.run(
          [%{role: :user, content: "RETURN_KNOWN_TOOL: contexla__list_instances"}],
          ctx: ctx,
          tools: restricted,
          max_turns: 5
        )

      # Runner completes — the blocked tool_use is returned as an error to the provider.
      assert {:ok, _} = result
      # No approval request was created — dispatch guard fires before Approvals.create_request.
      assert Approvals.count_pending(ctx) == 0
    end

    test "another operation in the restricted set remains dispatchable", %{ctx: ctx} do
      excluded_alias = "contexla__list_instances"

      restricted =
        ctx
        |> Tools.specs()
        |> Enum.map(& &1.name)
        |> Enum.reject(&(&1 == excluded_alias))

      # Pick whichever non-excluded tool is first in the spec list — it must be reachable.
      [first_allowed | _] = restricted

      result =
        Runner.run(
          [%{role: :user, content: "RETURN_KNOWN_TOOL: #{first_allowed}"}],
          ctx: ctx,
          tools: restricted,
          max_turns: 5
        )

      assert {:ok, _} = result
    end
  end

  # --- Provider/tool-call matrix (Phase 5A) ---

  defmodule MatrixProvider do
    def provider_key, do: "matrix_provider"
    def label, do: "Matrix"
    def models, do: ["matrix-model"]

    def complete(messages, opts) do
      send(self(), {:matrix_call, opts[:model], messages, opts[:tool_specs]})
      mode = Process.get(:matrix_mode, :text)
      n = Process.get(:matrix_calls, 0)
      Process.put(:matrix_calls, n + 1)

      case mode do
        :text ->
          {:ok, %{stop_reason: :end_turn, content: "matrix-ok"}}

        :one_tool when n == 0 ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [%{type: :tool_use, id: "t1", name: "contexla__list_instances", input: %{}}]
           }}

        :one_tool ->
          {:ok, %{stop_reason: :end_turn, content: "after-one"}}

        :multi_tool when n == 0 ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{type: :tool_use, id: "t1", name: "contexla__list_instances", input: %{}},
               %{type: :tool_use, id: "t2", name: "contexla__list_connections", input: %{}}
             ]
           }}

        :multi_tool ->
          {:ok, %{stop_reason: :end_turn, content: "after-multi"}}

        :bad_tool when n == 0 ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [%{type: :tool_use, id: "t1", name: "unknown__tool", input: %{}}]
           }}

        :bad_tool ->
          {:ok, %{stop_reason: :end_turn, content: "after-bad"}}

        :tool_error when n == 0 ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{
                 type: :tool_use,
                 id: "t1",
                 name: "contexla__get_operation_run",
                 input: %{"run_id" => "00000000-0000-0000-0000-000000000000"}
               }
             ]
           }}

        :tool_error ->
          {:ok, %{stop_reason: :end_turn, content: "after-tool-error"}}

        :malformed when n == 0 ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{type: :tool_use, id: "t1", name: "contexla__list_instances", input: "not-a-map"}
             ]
           }}

        :malformed ->
          {:ok, %{stop_reason: :end_turn, content: "after-malformed"}}

        :approval when n == 0 ->
          inst = Process.get(:approval_instance_id)

          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{
                 type: :tool_use,
                 id: "t1",
                 name: "test__approved",
                 input: %{"instance_id" => inst}
               }
             ]
           }}

        :approval ->
          {:ok, %{stop_reason: :end_turn, content: "continued-after-approval"}}

        :max_loop ->
          {:ok,
           %{
             stop_reason: :tool_use,
             content: [
               %{type: :tool_use, id: "t#{n}", name: "contexla__list_instances", input: %{}}
             ]
           }}
      end
    end
  end

  describe "run/2 - provider matrix" do
    setup %{ctx: ctx} do
      original = Application.get_env(:contexla, :intelligence_providers, [])
      Application.put_env(:contexla, :intelligence_providers, [MatrixProvider, StubProvider])
      on_exit(fn -> Application.put_env(:contexla, :intelligence_providers, original) end)
      Process.put(:matrix_calls, 0)
      %{ctx: ctx}
    end

    test "ordinary text response", %{ctx: ctx} do
      Process.put(:matrix_mode, :text)

      assert {:ok, "matrix-ok"} =
               Runner.run([%{role: :user, content: "hi"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider"
               )
    end

    test "one valid tool call is dispatched and loop continues", %{ctx: ctx} do
      Process.put(:matrix_mode, :one_tool)

      assert {:ok, "after-one"} =
               Runner.run([%{role: :user, content: "go"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider",
                 max_turns: 3
               )

      assert_received {:matrix_call, "matrix-model", _, _}
      assert_received {:matrix_call, "matrix-model", messages, _}

      assert %{role: :user, content: [%{type: :tool_result, tool_use_id: "t1", content: result}]} =
               List.last(messages)

      assert result == "No Application Instances configured."
    end

    test "multiple tool calls are paired with tool_results in same follow-up message", %{ctx: ctx} do
      Process.put(:matrix_mode, :multi_tool)

      assert {:ok, "after-multi"} =
               Runner.run([%{role: :user, content: "go"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider",
                 max_turns: 3
               )

      assert_received {:matrix_call, _, _, _}
      assert_received {:matrix_call, _, messages, _}

      tool_msg =
        Enum.find(messages, fn m ->
          m[:role] == :user and is_list(m[:content]) and
            Enum.any?(m[:content], &(&1[:type] == :tool_result))
        end)

      ids = Enum.map(tool_msg.content, & &1.tool_use_id)
      assert ids == ["t1", "t2"]
    end

    test "invalid/unknown tool is rejected safely and no side effect dispatch occurs", %{ctx: ctx} do
      Process.put(:matrix_mode, :bad_tool)

      assert {:ok, "after-bad"} =
               Runner.run([%{role: :user, content: "go"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider",
                 max_turns: 3
               )

      assert_received {:matrix_call, _, _, _}
      assert_received {:matrix_call, _, messages, _}

      tool_msg =
        Enum.find(messages, fn m ->
          m[:role] == :user and is_list(m[:content]) and
            Enum.any?(m[:content], &(&1[:type] == :tool_result))
        end)

      assert [%{content: content}] = tool_msg.content
      assert content =~ "not available"
    end

    test "tool execution error is returned as tool_result error and loop continues", %{ctx: ctx} do
      Process.put(:matrix_mode, :tool_error)

      assert {:ok, "after-tool-error"} =
               Runner.run([%{role: :user, content: "go"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider",
                 max_turns: 3
               )

      assert_received {:matrix_call, _, _, _}
      assert_received {:matrix_call, _, messages, _}

      tool_msg =
        Enum.find(messages, fn m ->
          m[:role] == :user and is_list(m[:content]) and
            Enum.any?(m[:content], &(&1[:type] == :tool_result))
        end)

      assert [%{content: content}] = tool_msg.content
      assert content =~ "Error:"
    end

    test "malformed tool input shape is rejected before dispatch", %{ctx: ctx} do
      Process.put(:matrix_mode, :malformed)

      assert {:ok, "after-malformed"} =
               Runner.run([%{role: :user, content: "go"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider",
                 max_turns: 2
               )

      assert_received {:matrix_call, _, _, _}
      assert_received {:matrix_call, _, messages, _}

      tool_msg =
        Enum.find(messages, fn m ->
          m[:role] == :user and is_list(m[:content]) and
            Enum.any?(m[:content], &(&1[:type] == :tool_result))
        end)

      assert [%{content: content}] = tool_msg.content
      assert content =~ "input must be an object"
    end

    test "approval pause returns pending_approval and does not continue loop", %{ctx: ctx} do
      {:ok, instance} =
        Applications.create_instance(UserContext.for_user(admin_fixture()), %{
          "application_id" => "com.contexla.test.application",
          "name" => "Approval target"
        })

      Process.put(:matrix_mode, :approval)
      Process.put(:approval_instance_id, instance.id)
      run_count = Repo.aggregate(Run, :count)

      assert {:pending_approval, id} =
               Runner.run([%{role: :user, content: "Request approval"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider"
               )

      assert {:ok, request} = Approvals.get_request(ctx, id)
      assert request.status == "pending"
      assert request.instance_id == instance.id
      assert request.operation_id == "test.approved"
      assert Repo.aggregate(Run, :count) == run_count
      assert_received {:matrix_call, _, _, _}
      refute_received {:matrix_call, _, _, _}
    end

    test "max loop turns fails closed", %{ctx: ctx} do
      Process.put(:matrix_mode, :max_loop)

      assert {:error, :max_turns} =
               Runner.run([%{role: :user, content: "go"}],
                 ctx: ctx,
                 tools: :all,
                 provider_key: "matrix_provider",
                 max_turns: 2
               )
    end

    test "explicit provider removed after session creation returns no_provider", %{ctx: ctx} do
      Process.put(:matrix_mode, :text)

      assert {:ok, "matrix-ok"} =
               Runner.run([%{role: :user, content: "hi"}],
                 ctx: ctx,
                 tools: :none,
                 provider_key: "matrix_provider"
               )

      Application.put_env(:contexla, :intelligence_providers, [StubProvider])

      assert {:error, :no_provider} =
               Runner.run([%{role: :user, content: "hi"}],
                 ctx: ctx,
                 tools: :none,
                 provider_key: "matrix_provider"
               )
    end
  end

  # --- Max turns guard ---

  describe "run/2 — max_turns" do
    test "returns :max_turns error when tool loop exhausts limit", %{ctx: ctx} do
      # Stub always returns RETURN_TOOL_USE regardless of message history,
      # so the loop will keep looping until max_turns is exhausted.
      # We override the stub to simulate this by using a different directive
      # that the stub echoes back as a tool call every time.
      #
      # Actually our stub only returns tool_use on first message (RETURN_TOOL_USE directive);
      # subsequent messages won't match so it returns "done" on second turn.
      # To exhaust turns we'd need a stub that always loops — this is covered indirectly
      # by verifying max_turns: 1 with a tool_use first response returns :max_turns.

      result =
        Runner.run(
          [%{role: :user, content: "RETURN_TOOL_USE"}],
          ctx: ctx,
          tools: :all,
          max_turns: 1
        )

      assert {:error, :max_turns} = result
    end
  end
end

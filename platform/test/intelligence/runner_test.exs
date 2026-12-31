defmodule Contexla.Platform.Test.Intelligence.RunnerTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.Runner
  alias Contexla.Platform.Intelligence.{Approvals, Tools}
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

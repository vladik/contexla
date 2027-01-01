defmodule Contexla.Platform.Test.Web.Intelligence.AgentLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.Intelligence.Sessions
  alias Contexla.Platform.Repo

  defmodule StubProvider do
    def provider_key, do: "stub"
    def label, do: "Stub"
    def models, do: ["stub-model"]
    def complete(_messages, _opts), do: {:ok, %{content: "stub reply"}}
  end

  defmodule ControlledProvider do
    def provider_key, do: "controlled"
    def label, do: "Controlled"
    def models, do: ["controlled-model"]

    def complete(messages, _opts) do
      owner = Application.fetch_env!(:contexla, :agent_acceptance_test_pid)
      send(owner, {:provider_started, self(), List.last(messages).content})

      receive do
        {:finish, result} -> result
      after
        5_000 -> {:error, :provider_timeout}
      end
    end
  end

  setup do
    Application.put_env(:contexla, :intelligence_providers, [StubProvider])
    on_exit(fn -> Application.put_env(:contexla, :intelligence_providers, []) end)
    :ok
  end

  setup %{conn: conn} do
    admin = admin_fixture()
    %{conn: log_in_user(conn, admin), user: admin, ctx: user_context_fixture(admin)}
  end

  describe "Session response lifecycle" do
    setup %{ctx: ctx} do
      Application.put_env(:contexla, :intelligence_providers, [ControlledProvider])
      Application.put_env(:contexla, :agent_acceptance_test_pid, self())

      on_exit(fn -> Application.delete_env(:contexla, :agent_acceptance_test_pid) end)

      sessions =
        for label <- ["First", "Second"] do
          {:ok, session} =
            Sessions.create_session(ctx, %{provider_key: "controlled", model: "controlled-model"})

          {:ok, session} = Sessions.set_title(session, label)
          Phoenix.PubSub.subscribe(Contexla.PubSub, "agent:session:#{session.id}")
          session
        end

      [first, second] = sessions
      %{first: first, second: second}
    end

    test "switching Sessions preserves both in-flight responses and their own state",
         %{conn: conn, first: first, second: second} do
      {:ok, view, _} = live(conn, ~p"/agent/#{first.id}")
      render_submit(view, "send", %{"content" => "first question"})
      assert_receive {:provider_started, first_provider, "first question"}

      render_patch(view, ~p"/agent/#{second.id}")
      render_submit(view, "send", %{"content" => "second question"})
      assert_receive {:provider_started, second_provider, "second question"}

      send(first_provider, {:finish, {:ok, %{content: "first answer"}}})
      first_id = first.id
      assert_receive {:turn_completed, ^first_id, %{content: "first answer"}}
      refute render(view) =~ "first answer"
      assert has_element?(view, "#agent-input[disabled]")

      send(second_provider, {:finish, {:error, :provider_timeout}})
      second_id = second.id
      assert_receive {:turn_completed, ^second_id, %{content: timeout}}
      assert timeout =~ "did not respond in time"
      assert render(view) =~ timeout

      html = render_patch(view, ~p"/agent/#{first.id}")
      assert html =~ "first answer"
      refute html =~ "second question"
    end

    test "archiving an active response releases its subscription and allows an immediate new conversation",
         %{conn: conn, ctx: ctx, first: first} do
      {:ok, view, _} = live(conn, ~p"/agent/#{first.id}")
      topic = "agent:session:#{first.id}"

      assert Enum.any?(Registry.lookup(Contexla.PubSub, topic), fn {pid, _} -> pid == view.pid end)

      render_submit(view, "send", %{"content" => "finish after archive"})
      assert_receive {:provider_started, old_provider, "finish after archive"}, 1_500
      assert has_element?(view, "#agent-input[disabled]")

      render_click(view, "archive_session", %{"id" => first.id})
      assert_patch(view, ~p"/agent")
      refute has_element?(view, "#agent-input[disabled]")

      refute Enum.any?(Registry.lookup(Contexla.PubSub, topic), fn {pid, _} -> pid == view.pid end)

      assert {:ok, %{status: "archived"}} = Sessions.get_session(ctx, first.id)

      render_submit(view, "send", %{"content" => "new conversation"})
      assert_patch(view) =~ ~r|/agent/[a-f0-9-]{36}|
      assert_receive {:provider_started, new_provider, "new conversation"}, 1_500

      send(old_provider, {:finish, {:ok, %{content: "archived answer"}}})
      first_id = first.id
      assert_receive {:turn_completed, ^first_id, %{content: "archived answer"}}, 1_500
      assert has_element?(view, "#agent-input[disabled]")
      refute render(view) =~ "archived answer"

      [new] = Enum.filter(Sessions.list_sessions(ctx), &(&1.title == "new conversation"))
      Phoenix.PubSub.subscribe(Contexla.PubSub, "agent:session:#{new.id}")
      send(new_provider, {:finish, {:ok, %{content: "new answer"}}})
      new_id = new.id
      assert_receive {:turn_completed, ^new_id, %{content: "new answer"}}, 1_500
      assert render(view) =~ "new answer"
      refute has_element?(view, "#agent-input[disabled]")
      assert Enum.any?(Sessions.list_turns(first.id), &(&1.content == "archived answer"))
    end

    test "deactivating the user while the provider is running prevents its next tool call",
         %{conn: conn, ctx: ctx, first: first} do
      alias Contexla.Platform.{Applications, Identity}
      alias Contexla.Platform.Operations.Run

      {:ok, instance} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Deactivation fixture"
        })

      {:ok, view, _} = live(conn, ~p"/agent/#{first.id}")
      render_submit(view, "send", %{"content" => "call the echo operation"})
      assert_receive {:provider_started, provider, "call the echo operation"}, 1_500
      assert {:ok, _} = Identity.deactivate_user(ctx.user)

      send(
        provider,
        {:finish,
         {:ok,
          %{
            stop_reason: :tool_use,
            content: [
              %{
                type: :tool_use,
                id: "late-call",
                name: "test__echo",
                input: %{"instance_id" => instance.id, "message" => "blocked"}
              }
            ]
          }}}
      )

      assert_receive {:provider_started, ^provider, [%{content: "Error: tool execution failed"}]},
                     1_500

      refute Repo.exists?(Run)
      send(provider, {:finish, {:ok, %{content: "tool denied"}}})
      assert_receive {:turn_completed, _, %{content: "tool denied"}}, 1_500
    end

    test "disconnect leaves the response running and ownership still applies on reconnect",
         %{conn: conn, first: first} do
      {:ok, view, _} = live(conn, ~p"/agent/#{first.id}")
      render_submit(view, "send", %{"content" => "finish while disconnected"})
      assert_receive {:provider_started, provider, "finish while disconnected"}
      GenServer.stop(view.pid)
      send(provider, {:finish, {:ok, %{content: "persisted answer"}}})

      id = first.id
      assert_receive {:turn_completed, ^id, %{content: "persisted answer"}}
      {:ok, _, html} = live(conn, ~p"/agent/#{id}")
      assert html =~ "persisted answer"

      other = log_in_user(build_conn(), user_fixture())
      assert {:error, {_, %{to: "/agent"}}} = live(other, ~p"/agent/#{id}")
    end

    test "opening an expired pending response after interruption marks it without replay",
         %{conn: conn, first: first} do
      {:ok, pending} = Sessions.begin_turn(first.id, "assistant")

      pending
      |> Ecto.Changeset.change(inserted_at: DateTime.add(DateTime.utc_now(:second), -600))
      |> Repo.update!()

      {:ok, view, _} = live(conn, ~p"/agent/#{first.id}")
      id = first.id
      assert_receive {:turn_completed, ^id, %{status: "interrupted"}}
      assert render(view) =~ "Check Activity before retrying any action."
      refute has_element?(view, "#agent-input[disabled]")
      refute_received {:provider_started, _, _}
    end

    test "a real inline approval records one successful invocation despite a continuation failure",
         %{conn: conn, ctx: ctx, first: session} do
      alias Contexla.Platform.Applications
      alias Contexla.Platform.Intelligence.Approvals
      alias Contexla.Platform.Operations.Run

      {:ok, instance} =
        Applications.create_instance(ctx, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Inline execution fixture"
        })

      {:ok, view, _} = live(conn, ~p"/agent/#{session.id}")
      render_submit(view, "send", %{"content" => "execute the approved fixture"})
      assert_receive {:provider_started, provider, "execute the approved fixture"}, 1_500

      send(
        provider,
        {:finish,
         {:ok,
          %{
            stop_reason: :tool_use,
            content: [
              %{
                type: :tool_use,
                id: "approval-call",
                name: "test__approved",
                input: %{"instance_id" => instance.id}
              }
            ]
          }}}
      )

      session_id = session.id
      assert_receive {:turn_completed, ^session_id, _}, 1_500
      [pending] = Approvals.list_pending_for_session(ctx, session.id)
      assert pending.turn_id
      refute Repo.exists?(Run)

      render_click(view, "approve_inline", %{"id" => pending.id})
      assert_receive {:provider_started, continuation, outcome}, 1_500
      assert outcome =~ "executed successfully"
      send(continuation, {:finish, {:error, :provider_timeout}})
      assert_receive {:turn_completed, ^session_id, %{content: message}}, 1_500
      assert message =~ "did not respond in time"

      assert {:ok, %{status: "approved", run_id: run_id}} =
               Approvals.get_request(ctx, pending.id)

      assert [%Run{id: ^run_id, status: :succeeded}] = Repo.all(Run)

      assert Sessions.list_turns(session.id)
             |> Enum.any?(&String.contains?(&1.content, "executed successfully"))
    end
  end

  describe "input guards" do
    test "empty content is silently ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      html_before = render(view)
      render_submit(view, "send", %{"content" => "   "})
      html_after = render(view)

      assert html_before == html_after
    end

    test "content over size limit shows error flash", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      long_content = String.duplicate("a", 33_000)
      render_submit(view, "send", %{"content" => long_content})

      assert render(view) =~ "Message is too long"
    end

    test "sends to an archived session show an error", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      Sessions.archive_session(ctx, session.id)

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")
      render_submit(view, "send", %{"content" => "hello"})

      assert render(view) =~ "archived"
    end
  end

  describe "no provider" do
    setup do
      Application.put_env(:contexla, :intelligence_providers, [])
      on_exit(fn -> Application.put_env(:contexla, :intelligence_providers, [StubProvider]) end)
      :ok
    end

    test "shows unavailable state instead of composer", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agent")

      assert html =~ "No AI provider configured"
    end

    test "sending while no provider shows error flash", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      render_submit(view, "send", %{"content" => "hello"})

      assert render(view) =~ "No AI provider configured"
    end
  end

  describe "first send" do
    test "creates a session and patches the URL to /agent/:id", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      render_submit(view, "send", %{"content" => "hello"})

      new_path = assert_patch(view)
      assert new_path =~ ~r|/agent/[0-9a-f-]{36}|
    end

    test "sets the session title from the first message", %{conn: conn, ctx: ctx} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      render_submit(view, "send", %{"content" => "What is the status?"})
      assert_patch(view)

      sessions = Sessions.list_sessions(ctx)
      assert [%{title: "What is the status?"}] = sessions
    end

    test "user turn appears immediately in the chat", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      render_submit(view, "send", %{"content" => "my first message"})
      assert_patch(view)

      assert render(view) =~ "my first message"
    end
  end

  describe "duplicate send guard" do
    test "second send while pending is silently dropped", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      # begin_response inserts a pending assistant turn, putting the LV in pending=true
      # state at mount without starting any background task — no timing race.
      {:ok, {_user_turn, _assistant_turn}} =
        Sessions.begin_response(session.id, "first message")

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")

      render_submit(view, "send", %{"content" => "dropped-concurrent-message"})

      refute render(view) =~ "dropped-concurrent-message"
    end
  end

  describe "subsequent sends on existing session" do
    test "do not create a new session", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{
          provider_key: "stub",
          model: "stub-model",
          title: "existing"
        })

      {:ok, _turn} = Sessions.append_turn(session.id, "user", "prior question")
      {:ok, _turn} = Sessions.append_turn(session.id, "assistant", "prior answer")

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")

      render_submit(view, "send", %{"content" => "follow up"})

      # No new session created — still exactly one session in the list
      sessions = Sessions.list_sessions(ctx)
      assert length(sessions) == 1
      assert hd(sessions).id == session.id
    end
  end

  describe "session listing" do
    test "archived sessions do not appear in the sidebar", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{
          provider_key: "stub",
          model: "stub-model",
          title: "archived session"
        })

      Sessions.archive_session(ctx, session.id)

      {:ok, _view, html} = live(conn, ~p"/agent")

      refute html =~ "archived session"
    end

    test "archive event removes session from sidebar and clears chat", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{
          provider_key: "stub",
          model: "stub-model",
          title: "to archive"
        })

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")

      render_click(view, "archive_session", %{"id" => session.id})

      html = render(view)
      refute html =~ "to archive"
    end
  end

  describe "conversation workspace" do
    test "chat interface is shown at /agent when provider is configured", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agent")

      assert html =~ "Ask questions, delegate tasks"
    end

    test "conversation history is shown without an AI provider", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model", title: "test"})

      {:ok, _} = Sessions.append_turn(session.id, "user", "user question history")
      {:ok, _} = Sessions.append_turn(session.id, "assistant", "assistant answer history")

      Application.put_env(:contexla, :intelligence_providers, [])
      on_exit(fn -> Application.put_env(:contexla, :intelligence_providers, [StubProvider]) end)

      {:ok, _view, html} = live(conn, ~p"/agent/#{session.id}")

      assert html =~ "user question history"
      assert html =~ "assistant answer history"
      assert html =~ "No AI provider configured"
      refute html =~ "Ask a question or describe a task"
    end
  end

  describe "inline approvals" do
    alias Contexla.Platform.Intelligence.Approvals

    test "approve_inline appends continuation only when request belongs to current session",
         %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      {:ok, other_session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      {:ok, _} = Sessions.append_turn(session.id, "user", "do something")
      {:ok, _} = Sessions.append_turn(session.id, "assistant", "asking for approval")

      # Approval belongs to other_session, not the currently viewed session
      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{},
          agent_session_id: other_session.id
        })

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")

      render_click(view, "approve_inline", %{"id" => req.id})

      turns_after = Sessions.list_turns(session.id)
      # No continuation turn appended — only the original 2 turns
      assert length(turns_after) == 2

      # Request must remain pending (resolution was blocked before Approvals.approve was called)
      {:ok, still_pending} = Approvals.get_request(ctx, req.id)
      assert still_pending.status == "pending"
    end

    test "approve_inline appends continuation when request belongs to current session",
         %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      {:ok, _} = Sessions.append_turn(session.id, "user", "do something")
      {:ok, _} = Sessions.append_turn(session.id, "assistant", "asking for approval")

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id
        })

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")

      render_click(view, "approve_inline", %{"id" => req.id})

      turns_after = Sessions.list_turns(session.id)
      # Outcome continuation turn appended
      assert length(turns_after) >= 3

      continuation =
        turns_after
        |> Enum.find(fn turn ->
          turn.role == "assistant" && turn.status == "completed" && turn.content =~ "test.op"
        end)

      assert continuation
    end

    test "approve_inline with provider shows pending state for LLM continuation",
         %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      {:ok, user_turn} = Sessions.append_turn(session.id, "user", "do multiple tasks")
      {:ok, _} = Sessions.append_turn(session.id, "assistant", "requesting approval for step 1")

      {:ok, req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{},
          agent_session_id: session.id,
          turn_id: user_turn.id
        })

      {:ok, view, _html} = live(conn, ~p"/agent/#{session.id}")

      # StubProvider is active — after approve the LV should be in pending state
      html = render_click(view, "approve_inline", %{"id" => req.id})

      assert html =~ "animate-bounce"
    end

    test "sensitive parameter keys are redacted in approval card",
         %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model"})

      {:ok, user_turn} = Sessions.append_turn(session.id, "user", "run something")
      {:ok, _} = Sessions.append_turn(session.id, "assistant", "asking for approval")

      {:ok, _req} =
        Approvals.create_request(ctx, %{
          instance_id: Ecto.UUID.generate(),
          operation_id: "test.op",
          input: %{"password" => "super_secret", "name" => "my-resource"},
          agent_session_id: session.id,
          turn_id: user_turn.id
        })

      {:ok, _view, html} = live(conn, ~p"/agent/#{session.id}")

      assert html =~ "[redacted]"
      refute html =~ "super_secret"
      assert html =~ "my-resource"
    end
  end

  describe "session URL handling" do
    test "navigating to a valid session loads its turns", %{conn: conn, ctx: ctx} do
      {:ok, session} =
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model", title: "hi"})

      {:ok, _} = Sessions.append_turn(session.id, "user", "user question")
      {:ok, _} = Sessions.append_turn(session.id, "assistant", "assistant answer")

      {:ok, _view, html} = live(conn, ~p"/agent/#{session.id}")

      assert html =~ "user question"
      assert html =~ "assistant answer"
    end

    test "navigating to unknown session redirects to /agent", %{conn: conn} do
      assert {:error, {:live_redirect, %{to: "/agent"}}} =
               live(conn, ~p"/agent/#{Ecto.UUID.generate()}")
    end
  end
end

defmodule Contexla.Platform.Test.Web.Intelligence.AgentLiveTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.Intelligence.Sessions

  defmodule StubProvider do
    def provider_key, do: "stub"
    def label, do: "Stub"
    def models, do: ["stub-model"]
    def complete(_messages, _opts), do: {:ok, %{content: "stub reply"}}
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
        Sessions.create_session(ctx, %{provider_key: "stub", model: "stub-model", title: "existing"})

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

  describe "tab navigation" do
    test "defaults to conversation tab", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agent")

      assert html =~ "Conversation"
      assert html =~ "Approvals"
    end

    test "tab=approvals in URL renders approvals tab content", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")

      assert html =~ "No pending approvals"
    end

    test "approvals tab is accessible without a configured AI provider", %{conn: conn} do
      Application.put_env(:contexla, :intelligence_providers, [])
      on_exit(fn -> Application.put_env(:contexla, :intelligence_providers, [StubProvider]) end)

      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")

      assert html =~ "No pending approvals"
      refute html =~ "No AI provider configured"
    end

    test "approvals tab is accessible without a session", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/agent?tab=approvals")

      assert html =~ "No pending approvals"
    end

    test "switch_tab with invalid value is ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      html_before = render(view)
      render_click(view, "switch_tab", %{"tab" => "malicious_atom"})
      html_after = render(view)

      assert html_before == html_after
    end

    test "switch_tab updates URL with tab param", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/agent")

      render_click(view, "switch_tab", %{"tab" => "approvals"})
      new_path = assert_patch(view)

      assert new_path =~ "tab=approvals"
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

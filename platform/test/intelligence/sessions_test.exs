defmodule Contexla.Platform.Test.Intelligence.SessionsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.Intelligence.{Sessions, Turn}
  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    user = user_fixture()
    ctx = user_context_fixture(user)

    {:ok, session} =
      Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

    %{ctx: ctx, session: session}
  end

  describe "append_turn/3" do
    test "creates a completed turn", %{session: session} do
      {:ok, turn} = Sessions.append_turn(session.id, "user", "hello")
      assert turn.status == "completed"
      assert turn.content == "hello"
      assert turn.role == "user"
    end
  end

  describe "begin_turn/2" do
    test "creates a pending turn with no content", %{session: session} do
      {:ok, turn} = Sessions.begin_turn(session.id, "assistant")
      assert turn.status == "pending"
      assert turn.content == nil
      assert turn.role == "assistant"
    end
  end

  describe "complete_turn/2" do
    test "transitions pending turn to completed with content", %{session: session} do
      {:ok, pending} = Sessions.begin_turn(session.id, "assistant")
      assert pending.status == "pending"

      {:ok, completed} = Sessions.complete_turn(pending.id, "Here is my response.")
      assert completed.status == "completed"
      assert completed.content == "Here is my response."
      assert completed.id == pending.id
    end

    test "returns :not_found for unknown turn id" do
      assert {:error, :not_found} = Sessions.complete_turn(Ecto.UUID.generate(), "text")
    end
  end

  describe "interrupt_turn/2" do
    test "transitions pending turn to interrupted with error message", %{session: session} do
      {:ok, pending} = Sessions.begin_turn(session.id, "assistant")

      {:ok, interrupted} = Sessions.interrupt_turn(pending.id, "The request timed out.")
      assert interrupted.status == "interrupted"
      assert interrupted.content == "The request timed out."
    end

    test "returns :not_found for unknown turn id" do
      assert {:error, :not_found} = Sessions.interrupt_turn(Ecto.UUID.generate(), "text")
    end
  end

  describe "get_pending_assistant_turn/1" do
    test "returns nil when no pending assistant turns exist", %{session: session} do
      Sessions.append_turn(session.id, "user", "hello")
      Sessions.append_turn(session.id, "assistant", "world")

      assert Sessions.get_pending_assistant_turn(session.id) == nil
    end

    test "returns the pending assistant turn when one exists", %{session: session} do
      {:ok, pending} = Sessions.begin_turn(session.id, "assistant")

      result = Sessions.get_pending_assistant_turn(session.id)
      assert result.id == pending.id
      assert result.status == "pending"
    end

    test "returns nil after the pending turn is completed", %{session: session} do
      {:ok, pending} = Sessions.begin_turn(session.id, "assistant")
      Sessions.complete_turn(pending.id, "done")

      assert Sessions.get_pending_assistant_turn(session.id) == nil
    end

    test "returns nil after the pending turn is interrupted", %{session: session} do
      {:ok, pending} = Sessions.begin_turn(session.id, "assistant")
      Sessions.interrupt_turn(pending.id, "error")

      assert Sessions.get_pending_assistant_turn(session.id) == nil
    end

    test "returns nil for a different session's pending turn", %{ctx: ctx, session: session} do
      {:ok, other_session} =
        Sessions.create_session(ctx, %{provider_key: "anthropic", model: "claude-3-5-haiku"})

      Sessions.begin_turn(other_session.id, "assistant")

      assert Sessions.get_pending_assistant_turn(session.id) == nil
    end
  end

  describe "list_turns/1" do
    test "returns all turns regardless of status", %{session: session} do
      {:ok, _} = Sessions.append_turn(session.id, "user", "question")
      {:ok, pending} = Sessions.begin_turn(session.id, "assistant")

      turns = Sessions.list_turns(session.id)
      assert length(turns) == 2
      assert Enum.any?(turns, &(&1.id == pending.id && &1.status == "pending"))
    end
  end
end

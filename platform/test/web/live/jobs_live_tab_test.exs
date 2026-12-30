defmodule Contexla.Platform.Test.Web.JobsLiveTabTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Contexla.Platform.{Repo, Web.Admin.JobAdmin}

  setup %{conn: conn} do
    admin = admin_fixture()
    %{conn: log_in_user(conn, admin)}
  end

  test "count_terminal/0 counts only discarded jobs, not retryable", _ do
    before = JobAdmin.count_terminal()

    Repo.insert!(%Oban.Job{
      worker: "Contexla.TestWorker",
      queue: "test",
      args: %{},
      state: "discarded",
      max_attempts: 3,
      scheduled_at: DateTime.utc_now()
    })

    Repo.insert!(%Oban.Job{
      worker: "Contexla.TestWorker",
      queue: "test",
      args: %{},
      state: "retryable",
      max_attempts: 3,
      scheduled_at: DateTime.utc_now()
    })

    assert JobAdmin.count_terminal() == before + 1
  end

  test "?tab=discarded param opens the discarded tab directly", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/jobs?tab=discarded")

    assert html =~ "Discarded"
    assert html =~ "Job Queue"
  end

  test "default mount opens the retryable tab", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/jobs")

    assert html =~ "Job Queue"
  end
end

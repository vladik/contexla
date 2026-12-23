defmodule Contexla.Platform.Test.Test.Web.HealthControllerTest do
  use Contexla.Platform.Test.Support.ConnCase, async: false

  test "liveness is public and process-local", %{conn: conn} do
    conn = get(conn, ~p"/health/live")
    assert json_response(conn, 200) == %{"status" => "ok"}
  end

  test "readiness checks current platform dependencies", %{conn: conn} do
    conn = get(conn, ~p"/health/ready")

    assert %{
             "status" => "ok",
             "checks" => %{
               "database" => "ok",
               "oban" => "ok",
               "package_registry" => "ok"
             }
           } = json_response(conn, 200)
  end
end

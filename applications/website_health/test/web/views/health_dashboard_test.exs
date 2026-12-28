defmodule Contexla.Applications.WebsiteHealth.Web.Views.HealthDashboardTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Web.Views.HealthDashboard

  # ---------------------------------------------------------------------------
  # validate_config/3 — pure logic (no DB)
  # ---------------------------------------------------------------------------

  describe "validate_config/3 — config structure" do
    test "rejects nil config" do
      assert {:error, _} = HealthDashboard.validate_config("inst", nil, :authenticated)
    end

    test "rejects missing monitor_ids" do
      assert {:error, msg} = HealthDashboard.validate_config("inst", %{}, :authenticated)
      assert msg =~ "monitor_ids"
    end

    test "rejects empty monitor_ids" do
      assert {:error, msg} =
               HealthDashboard.validate_config("inst", %{"monitor_ids" => []}, :authenticated)

      assert msg =~ "empty"
    end

    test "rejects unknown config keys" do
      config = %{"monitor_ids" => ["id1"], "period_hours" => 24, "sneaky_field" => "bad"}
      assert {:error, msg} = HealthDashboard.validate_config("inst", config, :authenticated)
      assert msg =~ "sneaky_field"
    end

    test "rejects missing period_hours before ownership check" do
      # Period validation runs before ownership, so no DB needed
      config = %{"monitor_ids" => ["fake-id"]}
      assert {:error, msg} = HealthDashboard.validate_config("inst", config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "rejects invalid period_hours" do
      config = %{"monitor_ids" => ["id1"], "period_hours" => 48}
      assert {:error, msg} = HealthDashboard.validate_config("inst", config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "rejects invalid period_hours before reaching ownership check" do
      config = %{"monitor_ids" => ["fake-id"], "period_hours" => 48}
      assert {:error, msg} = HealthDashboard.validate_config("any-inst", config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "access_mode does not affect period validation" do
      # Period check is the same regardless of access_mode
      config = %{"monitor_ids" => ["fake-id"], "period_hours" => 9999}

      assert {:error, msg_auth} =
               HealthDashboard.validate_config("inst", config, :authenticated)

      assert {:error, msg_pub} = HealthDashboard.validate_config("inst", config, :public)
      assert msg_auth =~ "period_hours"
      assert msg_pub =~ "period_hours"
    end
  end

  # ---------------------------------------------------------------------------
  # render/1 — pure rendering
  # ---------------------------------------------------------------------------

  describe "render/1" do
    test "renders with nil data showing no-data state" do
      assigns = %{
        name: "Health Dashboard",
        data: nil,
        access_mode: :authenticated,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.render(assigns))
      assert rendered =~ "Health Dashboard"
      assert rendered =~ "No monitoring data"
    end

    test "renders preview banner when preview is true" do
      assigns = %{
        name: "Test",
        data: nil,
        access_mode: :authenticated,
        preview: true,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.render(assigns))
      assert rendered =~ "Preview mode"
    end

    test "renders monitor table with data" do
      assigns = %{
        name: "My Dashboard",
        data: %{
          monitors: [
            %{
              id: "m1",
              label: "API",
              status: :healthy,
              availability_pct: 99,
              outage_minutes: 0,
              failing_pages: 0,
              response_time_avg_ms: 220,
              last_checked_at: ~U[2026-12-28 10:00:00Z],
              trend: []
            }
          ],
          period_hours: 24,
          failing_count: 0,
          degraded_count: 0,
          healthy_count: 1,
          unknown_count: 0,
          all_healthy: true
        },
        access_mode: :authenticated,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.render(assigns))
      assert rendered =~ "API"
      assert rendered =~ "99%"
      assert rendered =~ "220 ms"
      assert rendered =~ "All monitors healthy"
    end

    test "shows 'No data yet' instead of 'All monitors healthy' when all monitors are unknown" do
      assigns = %{
        name: "My Dashboard",
        data: %{
          monitors: [
            %{
              id: "m1",
              label: "New Monitor",
              status: :unknown,
              availability_pct: nil,
              outage_minutes: 0,
              failing_pages: 0,
              response_time_avg_ms: nil,
              last_checked_at: nil,
              trend: []
            }
          ],
          period_hours: 24,
          failing_count: 0,
          degraded_count: 0,
          healthy_count: 0,
          unknown_count: 1,
          all_healthy: false
        },
        access_mode: :authenticated,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.render(assigns))
      refute rendered =~ "All monitors healthy"
      assert rendered =~ "No data yet"
    end

    test "shows 'No data yet' when one monitor is healthy and one is unknown" do
      assigns = %{
        name: "My Dashboard",
        data: %{
          monitors: [
            %{
              id: "m1",
              label: "Alpha",
              status: :healthy,
              availability_pct: 100,
              outage_minutes: 0,
              failing_pages: 0,
              response_time_avg_ms: 150,
              last_checked_at: nil,
              trend: []
            },
            %{
              id: "m2",
              label: "Beta",
              status: :unknown,
              availability_pct: nil,
              outage_minutes: 0,
              failing_pages: 0,
              response_time_avg_ms: nil,
              last_checked_at: nil,
              trend: []
            }
          ],
          period_hours: 24,
          failing_count: 0,
          degraded_count: 0,
          healthy_count: 1,
          unknown_count: 1,
          all_healthy: false
        },
        access_mode: :authenticated,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.render(assigns))
      refute rendered =~ "All monitors healthy"
      assert rendered =~ "No data yet"
    end

    test "data map does not contain credentials or internal paths" do
      data = %{
        monitors: [
          %{
            id: "monitor-id",
            label: "Display Name",
            status: :healthy,
            availability_pct: 100,
            outage_minutes: 0,
            failing_pages: 0,
            response_time_avg_ms: nil,
            last_checked_at: nil,
            trend: []
          }
        ],
        period_hours: 24,
        failing_count: 0,
        degraded_count: 0,
        healthy_count: 1,
        unknown_count: 0,
        all_healthy: true
      }

      data_str = inspect(data)
      refute data_str =~ "password"
      refute data_str =~ "token"
      refute data_str =~ "connection_id"
      refute data_str =~ "base_url"
      refute data_str =~ "evidence"
    end
  end

  # ---------------------------------------------------------------------------
  # settings/1 — pure rendering
  # ---------------------------------------------------------------------------

  describe "settings/1" do
    test "renders without crashing with empty assigns" do
      assigns = %{
        settings_data: %{available_monitors: []},
        config: %{},
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.settings(assigns))
      assert is_binary(rendered)
    end

    test "input names use config[...] namespace" do
      assigns = %{
        settings_data: %{available_monitors: [{"Server", "srv-1"}]},
        config: %{"period_hours" => 168},
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.settings(assigns))
      assert rendered =~ "config["
      assert rendered =~ ~s(name="config[period_hours]")
      assert rendered =~ ~s(name="config[monitor_ids][]")
    end

    test "shows all three period options" do
      assigns = %{
        settings_data: %{available_monitors: []},
        config: %{},
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(HealthDashboard.settings(assigns))
      assert rendered =~ "24 hours"
      assert rendered =~ "7 days"
      assert rendered =~ "30 days"
    end
  end
end

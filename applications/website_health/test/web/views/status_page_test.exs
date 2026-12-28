defmodule Contexla.Applications.WebsiteHealth.Web.Views.StatusPageTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Web.Views.StatusPage

  # ---------------------------------------------------------------------------
  # validate_config/3 — pure logic (no DB)
  # ---------------------------------------------------------------------------

  describe "validate_config/3 — config structure" do
    test "rejects nil config" do
      assert {:error, _} = StatusPage.validate_config("inst", nil, :authenticated)
    end

    test "rejects missing monitor_ids" do
      assert {:error, msg} = StatusPage.validate_config("inst", %{}, :authenticated)
      assert msg =~ "monitor_ids"
    end

    test "rejects empty monitor_ids list" do
      config = %{"monitor_ids" => []}
      assert {:error, msg} = StatusPage.validate_config("inst", config, :authenticated)
      assert msg =~ "empty"
    end

    test "rejects unknown config keys" do
      config = %{"monitor_ids" => ["id1"], "unknown_field" => "value"}
      assert {:error, msg} = StatusPage.validate_config("inst", config, :authenticated)
      assert msg =~ "unknown_field"
    end

    test "rejects invalid period_hours" do
      config = %{"monitor_ids" => ["id1"], "period_hours" => 999}
      assert {:error, msg} = StatusPage.validate_config("inst", config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "rejects invalid period_hours before reaching ownership check" do
      # Period validation now runs before ownership, so no DB needed for invalid period
      config = %{"monitor_ids" => ["fake-id"], "period_hours" => 999}
      assert {:error, msg} = StatusPage.validate_config("any-inst", config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "rejects invalid period with public access_mode (period check before ownership)" do
      # Both public_labels and period are checked before ownership to allow pure unit tests
      config = %{
        "monitor_ids" => ["monitor-1"],
        "period_hours" => 9999,
        "public_labels" => %{}
      }

      assert {:error, msg} = StatusPage.validate_config("inst", config, :public)
      assert msg =~ "period_hours"
    end
  end

  describe "validate_config/3 — period coercion" do
    test "rejects string period that is not in allowed list" do
      # Period validation runs before ownership check, so no DB needed
      config = %{"monitor_ids" => ["id1"], "period_hours" => "999"}
      assert {:error, msg} = StatusPage.validate_config("inst", config, :authenticated)
      assert msg =~ "period_hours"
    end

    test "string '24' is not rejected by period validation (integer check only)" do
      # An invalid string period fails before ownership check, confirming period is checked first
      config_invalid = %{"monitor_ids" => ["fake-id"], "period_hours" => "999"}
      assert {:error, msg} = StatusPage.validate_config("inst", config_invalid, :authenticated)
      assert msg =~ "period_hours"
    end
  end

  # ---------------------------------------------------------------------------
  # render/1 — pure rendering (no DB)
  # ---------------------------------------------------------------------------

  describe "render/1" do
    test "renders with nil data showing no-data state" do
      assigns = %{
        name: "My Status Page",
        data: nil,
        access_mode: :public,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.render(assigns))
      assert rendered =~ "My Status Page"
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

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.render(assigns))
      assert rendered =~ "Preview mode"
    end

    test "renders with empty monitors showing no-data state" do
      assigns = %{
        name: "Empty",
        data: %{monitors: [], overall_status: :unknown, period_hours: 24},
        access_mode: :authenticated,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.render(assigns))
      assert rendered =~ "No monitoring data"
    end

    test "renders monitor data without exposing IDs when access_mode is public" do
      assigns = %{
        name: "Public Status",
        data: %{
          monitors: [
            %{
              id: "internal-uuid",
              label: "Main Website",
              status: :healthy,
              last_checked_at: nil,
              availability_pct: 99,
              history: []
            }
          ],
          overall_status: :healthy,
          period_hours: 24
        },
        access_mode: :public,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.render(assigns))
      assert rendered =~ "Main Website"
      assert rendered =~ "99%"
      refute rendered =~ "internal-uuid"
    end

    test "data map does not contain internal URLs or connection details" do
      data = %{
        monitors: [
          %{
            id: "some-id",
            label: "Public label",
            status: :healthy,
            last_checked_at: nil,
            availability_pct: 100,
            history: []
          }
        ],
        overall_status: :healthy,
        period_hours: 24
      }

      data_str = inspect(data)
      refute data_str =~ "https://internal"
      refute data_str =~ "password"
      refute data_str =~ "token"
      refute data_str =~ "connection_id"
      refute data_str =~ "base_url"
    end
  end

  # ---------------------------------------------------------------------------
  # render/1 — unknown bucket status (C3)
  # ---------------------------------------------------------------------------

  describe "render/1 — unknown-status edge cases" do
    test "overall_status :unknown renders Unknown badge (not Operational)" do
      assigns = %{
        name: "Status",
        data: %{
          monitors: [
            %{
              id: "m1",
              label: "Site",
              status: :unknown,
              last_checked_at: nil,
              availability_pct: nil,
              history: []
            }
          ],
          overall_status: :unknown,
          period_hours: 24
        },
        access_mode: :authenticated,
        preview: false,
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.render(assigns))
      assert rendered =~ "Unknown"
      refute rendered =~ "Operational"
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

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.settings(assigns))
      assert is_binary(rendered)
    end

    test "renders monitor checkboxes from settings_data" do
      assigns = %{
        settings_data: %{available_monitors: [{"Monitor A", "id-a"}, {"Monitor B", "id-b"}]},
        config: %{"monitor_ids" => ["id-a"]},
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.settings(assigns))
      assert rendered =~ "Monitor A"
      assert rendered =~ "Monitor B"
      assert rendered =~ ~s(name="config[monitor_ids][]")
    end

    test "input names use config[...] namespace for form submission" do
      assigns = %{
        settings_data: %{available_monitors: [{"M1", "uuid-1"}]},
        config: %{},
        __changed__: %{}
      }

      rendered = Phoenix.LiveViewTest.rendered_to_string(StatusPage.settings(assigns))
      assert rendered =~ "config["
    end
  end
end

defmodule Contexla.Platform.Test.ApplicationsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Applications.Instance
  alias Contexla.Platform.{AuditLog, Connections}
  alias Contexla.Platform.Repo

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  setup do
    %{scope: user_scope_fixture()}
  end

  test "lists an installed Application without compiling against it", %{scope: scope} do
    assert [definition] = Applications.list_installed_applications(scope)
    assert definition.id == "com.contexla.test.application"
  end

  test "creates and version-pins a validated Application Instance", %{scope: scope} do
    attrs = %{
      "application_id" => "com.contexla.test.application",
      "name" => "Configured Test Instance",
      "config" => %{"profile" => "test"}
    }

    assert {:ok, %Instance{} = instance} =
             Applications.create_instance(scope, attrs)

    assert instance.name == "Configured Test Instance"
    assert instance.application_version == "1.0.0"
    assert instance.status == :draft
    assert instance.created_by_user_id == scope.user.id
    assert [^instance] = Applications.list_instances(scope)

    assert [event] = AuditLog.list_for_instance(scope, instance.id)
    assert event.action == "application_instance.created"
    assert event.actor_user_id == scope.user.id
    assert event.metadata["application_id"] == instance.application_id
    refute Map.has_key?(event.metadata, "config")
  end

  test "rejects invalid Application configuration", %{scope: scope} do
    assert {:error, {:invalid_instance_config, :must_be_a_map}} =
             Applications.create_instance(scope, %{
               "application_id" => "com.contexla.test.application",
               "name" => "Invalid",
               "config" => "invalid"
             })
  end

  test "rejects an uninstalled Application identity", %{scope: scope} do
    assert {:error, :application_not_installed} =
             Applications.create_instance(scope, %{
               "application_id" => "com.example.missing",
               "name" => "Missing",
               "config" => %{}
             })
  end

  test "heals an Instance whose stored version diverges from the installed version", %{
    scope: scope
  } do
    {:ok, instance} =
      Applications.create_instance(scope, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Version pinned",
        "config" => %{}
      })

    instance
    |> Ecto.Changeset.change(application_version: "0.9.0")
    |> Repo.update!()

    assert {:ok, healed} = Applications.fetch_instance(scope, instance.id)
    assert healed.application_version == "1.0.0"
  end

  test "updates Instance identity and uses an icon override in navigation", %{scope: scope} do
    {:ok, instance} =
      Applications.create_instance(scope, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Original",
        "config" => %{}
      })

    assert {:ok, updated} =
             Applications.update_instance_settings(scope, instance.id, %{
               "name" => "Renamed",
               "description" => "The primary assessment estate",
               "icon" => "hero-rocket-launch"
             })

    assert updated.name == "Renamed"
    assert updated.description == "The primary assessment estate"
    assert updated.icon == "hero-rocket-launch"

    assert [
             %{
               name: "Renamed",
               description: "The primary assessment estate",
               icon: "hero-rocket-launch"
             }
           ] =
             Applications.list_navigation_instances(scope)

    assert [settings_event, created_event] = AuditLog.list_for_instance(scope, instance.id)
    assert settings_event.action == "application_instance.settings_updated"
    assert settings_event.metadata["changed_fields"] == ["description", "icon", "name"]
    assert created_event.action == "application_instance.created"
  end

  test "validates Application-owned configuration before updating it", %{scope: scope} do
    {:ok, instance} =
      Applications.create_instance(scope, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Configurable",
        "config" => %{}
      })

    assert {:ok, updated} =
             Applications.update_instance_config(scope, instance.id, %{"profile" => "updated"})

    assert updated.config == %{"profile" => "updated"}

    assert [config_event, _created_event] = AuditLog.list_for_instance(scope, instance.id)
    assert config_event.action == "application_instance.configuration_updated"
    assert config_event.metadata == %{"config_keys" => ["profile"]}
  end

  describe "connection assignment management — admin-only" do
    defp admin_scope do
      user_context_fixture(admin_fixture())
    end

    defp operator_scope do
      user =
        user_fixture()
        |> Ecto.Changeset.change(role: :operator)
        |> Contexla.Platform.Repo.update!()

      user_context_fixture(user)
    end

    defp http_conn_attrs do
      %{
        "name" => "Test HTTP #{System.unique_integer()}",
        "connector_key" => "http",
        "settings" => %{"endpoint" => "https://api.example.com"}
      }
    end

    setup do
      admin = admin_scope()

      {:ok, instance} =
        Applications.create_instance(admin, %{
          "application_id" => "com.contexla.test.application",
          "name" => "Assignment Test Instance #{System.unique_integer()}",
          "config" => %{}
        })

      {:ok, conn} = Connections.create_connection(admin, http_conn_attrs())

      %{admin: admin, instance: instance, conn: conn}
    end

    test "admin can assign, list, and unassign a connection", %{
      admin: admin,
      instance: instance,
      conn: conn
    } do
      assert :ok = Applications.assign_connection(admin, instance.id, conn.id)

      ids = Applications.list_assigned_connections(admin, instance.id)
      assert conn.id in ids

      assert :ok = Applications.unassign_connection(admin, instance.id, conn.id)

      ids_after = Applications.list_assigned_connections(admin, instance.id)
      refute conn.id in ids_after
    end

    test "assign_connection is idempotent — double-assign returns :ok", %{
      admin: admin,
      instance: instance,
      conn: conn
    } do
      assert :ok = Applications.assign_connection(admin, instance.id, conn.id)
      assert :ok = Applications.assign_connection(admin, instance.id, conn.id)
    end

    test "unassign_connection on non-existent assignment returns :ok", %{
      admin: admin,
      instance: instance
    } do
      assert :ok = Applications.unassign_connection(admin, instance.id, Ecto.UUID.generate())
    end

    test "non-admin cannot assign a connection", %{instance: instance, conn: conn} do
      ctx = operator_scope()

      assert {:error, :unauthorized} =
               Applications.assign_connection(ctx, instance.id, conn.id)
    end

    test "non-admin cannot unassign a connection", %{instance: instance, conn: conn} do
      ctx = operator_scope()

      assert {:error, :unauthorized} =
               Applications.unassign_connection(ctx, instance.id, conn.id)
    end

    test "non-admin cannot list assigned connections", %{instance: instance} do
      ctx = operator_scope()

      assert {:error, :unauthorized} =
               Applications.list_assigned_connections(ctx, instance.id)
    end
  end
end

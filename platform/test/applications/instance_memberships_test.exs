defmodule Contexla.Platform.Applications.InstanceMembershipsTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.Applications
  alias Contexla.Platform.Applications.InstanceMemberships

  defp instance_fixture(user) do
    scope = user_scope_fixture(user)

    {:ok, instance} =
      Applications.create_instance(scope, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Test Instance",
        "config" => %{"profile" => "test"}
      })

    instance
  end

  describe "member?/2" do
    test "admin is always a member of any instance" do
      admin = admin_fixture()
      other_user = user_fixture()
      instance = instance_fixture(other_user)

      assert InstanceMemberships.member?(admin, instance.id)
    end

    test "returns true when user has a membership" do
      owner = user_fixture()
      instance = instance_fixture(owner)

      assert InstanceMemberships.member?(owner, instance.id)
    end

    test "returns false when user has no membership" do
      owner = user_fixture()
      stranger = user_fixture()
      instance = instance_fixture(owner)

      refute InstanceMemberships.member?(stranger, instance.id)
    end
  end

  describe "accessible_instance_ids/1" do
    test "admin gets all instance IDs" do
      admin = admin_fixture()
      user_a = user_fixture()
      user_b = user_fixture()
      instance_a = instance_fixture(user_a)
      instance_b = instance_fixture(user_b)

      ids = InstanceMemberships.accessible_instance_ids(admin)
      assert instance_a.id in ids
      assert instance_b.id in ids
    end

    test "regular user gets only their own instance IDs" do
      user_a = user_fixture()
      user_b = user_fixture()
      instance_a = instance_fixture(user_a)
      instance_b = instance_fixture(user_b)

      ids_a = InstanceMemberships.accessible_instance_ids(user_a)
      assert instance_a.id in ids_a
      refute instance_b.id in ids_a
    end

    test "user with no instances gets empty list" do
      user = user_fixture()
      assert InstanceMemberships.accessible_instance_ids(user) == []
    end
  end

  describe "add_owner/2" do
    test "creates an owner membership" do
      owner = user_fixture()
      invited = user_fixture()
      instance = instance_fixture(owner)

      assert {:ok, membership} = InstanceMemberships.add_owner(instance.id, invited.id)
      assert membership.role == :owner
      assert membership.user_id == invited.id
      assert membership.application_instance_id == instance.id
    end
  end

  describe "invite/3" do
    test "creates a membership for a known email" do
      owner = user_fixture()
      invitee = user_fixture()
      instance = instance_fixture(owner)

      assert {:ok, membership} = InstanceMemberships.invite(instance.id, invitee.email, "editor")
      assert membership.role == :editor
      assert membership.user_id == invitee.id
    end

    test "returns :user_not_found for unknown email" do
      owner = user_fixture()
      instance = instance_fixture(owner)

      assert {:error, :user_not_found} =
               InstanceMemberships.invite(instance.id, "nobody@example.invalid", "viewer")
    end

    test "upserts role when membership already exists" do
      owner = user_fixture()
      invitee = user_fixture()
      instance = instance_fixture(owner)

      {:ok, _} = InstanceMemberships.invite(instance.id, invitee.email, "viewer")
      {:ok, updated} = InstanceMemberships.invite(instance.id, invitee.email, "editor")

      assert updated.role == :editor
      memberships = InstanceMemberships.list_for_instance(instance.id)
      assert Enum.count(memberships, &(&1.user_id == invitee.id)) == 1
    end

    test "returns error for invalid role" do
      owner = user_fixture()
      invitee = user_fixture()
      instance = instance_fixture(owner)

      assert {:error, :invalid_role} =
               InstanceMemberships.invite(instance.id, invitee.email, "superadmin")
    end
  end

  describe "update_role/3" do
    test "changes the role on an existing membership" do
      owner = user_fixture()
      invitee = user_fixture()
      instance = instance_fixture(owner)

      {:ok, membership} = InstanceMemberships.invite(instance.id, invitee.email, "viewer")
      assert {:ok, updated} = InstanceMemberships.update_role(membership.id, instance.id, "editor")
      assert updated.role == :editor
    end

    test "returns :not_found for unknown membership ID" do
      owner = user_fixture()
      instance = instance_fixture(owner)

      assert {:error, :not_found} =
               InstanceMemberships.update_role(Ecto.UUID.generate(), instance.id, "editor")
    end
  end

  describe "remove/2" do
    test "deletes the membership" do
      owner = user_fixture()
      invitee = user_fixture()
      instance = instance_fixture(owner)

      {:ok, membership} = InstanceMemberships.invite(instance.id, invitee.email, "viewer")
      assert {:ok, _} = InstanceMemberships.remove(membership.id, instance.id)
      refute InstanceMemberships.member?(invitee, instance.id)
    end

    test "returns :not_found for unknown membership ID" do
      owner = user_fixture()
      instance = instance_fixture(owner)

      assert {:error, :not_found} =
               InstanceMemberships.remove(Ecto.UUID.generate(), instance.id)
    end
  end

  describe "create_instance auto-assigns owner" do
    test "creator is automatically a member with owner role" do
      user = user_fixture()
      instance = instance_fixture(user)

      memberships = InstanceMemberships.list_for_instance(instance.id)
      owner_membership = Enum.find(memberships, &(&1.user_id == user.id))

      assert owner_membership != nil
      assert owner_membership.role == :owner
    end
  end
end

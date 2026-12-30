defmodule Contexla.Platform.Identity.PreferencesTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Identity

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  describe "get_user_preference/3" do
    test "returns the default when no preference is stored" do
      user = user_fixture()
      assert Identity.get_user_preference(user.id, "applications_order") == %{}
      assert Identity.get_user_preference(user.id, "missing_key", %{"x" => 1}) == %{"x" => 1}
    end

    test "returns the stored value after a put" do
      user = user_fixture()
      value = %{"groups" => ["app_a", "app_b"], "instances" => %{}}
      Identity.put_user_preference(user.id, "applications_order", value)
      assert Identity.get_user_preference(user.id, "applications_order") == value
    end

    test "two users have independent preferences" do
      user_a = user_fixture()
      user_b = user_fixture()

      Identity.put_user_preference(user_a.id, "applications_order", %{"groups" => ["x"]})
      Identity.put_user_preference(user_b.id, "applications_order", %{"groups" => ["y"]})

      assert Identity.get_user_preference(user_a.id, "applications_order") == %{"groups" => ["x"]}
      assert Identity.get_user_preference(user_b.id, "applications_order") == %{"groups" => ["y"]}
    end

    test "user B's preference is unaffected by user A's changes" do
      user_a = user_fixture()
      user_b = user_fixture()

      Identity.put_user_preference(user_b.id, "applications_order", %{"groups" => ["original"]})
      Identity.put_user_preference(user_a.id, "applications_order", %{"groups" => ["changed"]})

      assert Identity.get_user_preference(user_b.id, "applications_order") == %{
               "groups" => ["original"]
             }
    end
  end

  describe "put_user_preference/3" do
    test "upserts — a second put for the same key overwrites the first" do
      user = user_fixture()
      Identity.put_user_preference(user.id, "applications_order", %{"groups" => ["first"]})
      Identity.put_user_preference(user.id, "applications_order", %{"groups" => ["second"]})

      assert Identity.get_user_preference(user.id, "applications_order") == %{
               "groups" => ["second"]
             }
    end

    test "different keys are stored independently" do
      user = user_fixture()
      Identity.put_user_preference(user.id, "key_a", %{"v" => 1})
      Identity.put_user_preference(user.id, "key_b", %{"v" => 2})
      assert Identity.get_user_preference(user.id, "key_a") == %{"v" => 1}
      assert Identity.get_user_preference(user.id, "key_b") == %{"v" => 2}
    end

    test "deleting a user cascades to their preferences" do
      user = user_fixture()
      Identity.put_user_preference(user.id, "applications_order", %{"groups" => ["app_a"]})

      Contexla.Platform.Repo.delete!(
        Contexla.Platform.Repo.get!(Contexla.Platform.Identity.User, user.id)
      )

      assert Identity.get_user_preference(user.id, "applications_order") == %{}
    end
  end
end

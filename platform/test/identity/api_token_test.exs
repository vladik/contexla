defmodule Contexla.Platform.Identity.ApiTokenTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Identity

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  describe "create_api_token/3" do
    test "encodes the owner user in the token scope" do
      user = user_fixture()

      {:ok, _raw_token, token} = Identity.create_api_token(user, "My Token")

      assert token.scope == "user:#{user.id}"
    end

    test "two users' tokens are independent" do
      user_a = user_fixture()
      user_b = user_fixture()

      {:ok, _, token_a} = Identity.create_api_token(user_a, "Token A")
      {:ok, _, token_b} = Identity.create_api_token(user_b, "Token B")

      assert token_a.scope == "user:#{user_a.id}"
      assert token_b.scope == "user:#{user_b.id}"
      refute token_a.scope == token_b.scope
    end
  end

  describe "list_api_tokens/1" do
    test "returns only tokens for the given user" do
      user_a = user_fixture()
      user_b = user_fixture()

      {:ok, _, _} = Identity.create_api_token(user_a, "A1")
      {:ok, _, _} = Identity.create_api_token(user_a, "A2")
      {:ok, _, _} = Identity.create_api_token(user_b, "B1")

      tokens_a = Identity.list_api_tokens(user_a.id)
      assert length(tokens_a) == 2
      assert Enum.all?(tokens_a, &(&1.scope == "user:#{user_a.id}"))

      tokens_b = Identity.list_api_tokens(user_b.id)
      assert length(tokens_b) == 1
    end

    test "returns empty list for user with no tokens" do
      user = user_fixture()
      assert Identity.list_api_tokens(user.id) == []
    end
  end

  describe "revoke_api_token/2" do
    test "deletes a token owned by the user" do
      user = user_fixture()
      {:ok, _, token} = Identity.create_api_token(user, "To revoke")

      assert {:ok, _} = Identity.revoke_api_token(token.id, user.id)
      assert Identity.list_api_tokens(user.id) == []
    end

    test "refuses to delete a token owned by a different user" do
      user_a = user_fixture()
      user_b = user_fixture()

      {:ok, _, token_a} = Identity.create_api_token(user_a, "A token")

      assert {:error, :unauthorized} = Identity.revoke_api_token(token_a.id, user_b.id)
      assert [_] = Identity.list_api_tokens(user_a.id)
    end

    test "returns :not_found for a non-existent token id" do
      user = user_fixture()
      assert {:error, :not_found} = Identity.revoke_api_token(Ecto.UUID.generate(), user.id)
    end
  end

  describe "verify_api_token/1 and context_for_api_token/1" do
    test "verify returns the ApiToken struct" do
      user = user_fixture()
      {:ok, raw_token, token} = Identity.create_api_token(user, "Verifiable")

      assert {:ok, verified} = Identity.verify_api_token(raw_token)
      assert verified.id == token.id
    end

    test "context_for_api_token resolves the owning user from a user-scoped token" do
      user = user_fixture()
      {:ok, raw_token, _} = Identity.create_api_token(user, "Context token")

      {:ok, token} = Identity.verify_api_token(raw_token)
      assert {:ok, ctx} = Identity.context_for_api_token(token)
      assert ctx.user.id == user.id
    end

    test "context_for_api_token returns :unauthenticated for a deleted user scope" do
      user = user_fixture()
      {:ok, raw_token, _} = Identity.create_api_token(user, "Orphan token")
      {:ok, token} = Identity.verify_api_token(raw_token)

      Contexla.Platform.Repo.delete!(user)

      assert {:error, :unauthenticated} = Identity.context_for_api_token(token)
    end

    test "verify returns :invalid_token for a bad token string" do
      assert {:error, :invalid_token} = Identity.verify_api_token("not-a-token")
    end

    test "context_for_api_token returns :unauthenticated for a deactivated user" do
      user = user_fixture()
      {:ok, raw_token, _} = Identity.create_api_token(user, "Deactivated token")
      {:ok, token} = Identity.verify_api_token(raw_token)

      Identity.deactivate_user(user)

      assert {:error, :unauthenticated} = Identity.context_for_api_token(token)
    end
  end
end

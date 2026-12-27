defmodule Contexla.Platform.WebhooksTest do
  @moduledoc """
  Regression tests for webhook endpoint creation.

  Verifies that the real endpoint URL and signing secret are stored exclusively
  in the Secrets domain and that only a secured.local placeholder URL is
  persisted in the webhooks row.
  """

  use Contexla.Platform.Test.Support.DataCase, async: true

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Platform.{Applications, Secrets, Webhooks}

  defp admin_ctx, do: user_context_fixture(admin_fixture())

  defp create_instance(ctx) do
    {:ok, instance} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Webhook Test Instance",
        "config" => %{}
      })

    instance
  end

  describe "create_endpoint/3" do
    test "stores a placeholder URL in the row, not the real URL" do
      ctx = admin_ctx()
      instance = create_instance(ctx)
      real_url = "https://my-server.example.com/hooks/receive"

      {:ok, _raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => real_url,
          "events" => ["operation.completed"]
        })

      # Row URL must NOT be the real URL
      refute endpoint.url == real_url
      assert String.starts_with?(endpoint.url, "https://secured.local/")
    end

    test "real URL is resolvable from the Secrets domain" do
      ctx = admin_ctx()
      instance = create_instance(ctx)
      real_url = "https://my-server.example.com/hooks/receive"

      {:ok, _raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => real_url,
          "events" => ["operation.completed"]
        })

      assert {:ok, url_payload, _} =
               Secrets.resolve_for_use("webhook_endpoint", endpoint.id, "url")

      assert url_payload["url"] == real_url
    end

    test "signing secret is resolvable from the Secrets domain and matches returned raw secret" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://sink.example.com/hook",
          "events" => ["operation.failed"]
        })

      assert {:ok, signing_payload, _} =
               Secrets.resolve_for_use("webhook_endpoint", endpoint.id, "signing_secret")

      assert signing_payload["secret"] == raw_secret
    end

    test "signing_prefix in the row matches the first 8 chars of the raw secret" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://sink.example.com/hook",
          "events" => ["operation.completed"]
        })

      assert endpoint.signing_prefix == String.slice(raw_secret, 0, 8)
    end

    test "endpoint is listed after creation" do
      ctx = admin_ctx()
      instance = create_instance(ctx)

      {:ok, _raw_secret, endpoint} =
        Webhooks.create_endpoint(ctx, instance.id, %{
          "url" => "https://sink.example.com/hook",
          "events" => ["operation.completed"]
        })

      assert [listed] = Webhooks.list_endpoints(instance.id)
      assert listed.id == endpoint.id
    end
  end
end

defmodule Contexla.Platform.Test.Test.Web.WebhookControllerTest do
  @moduledoc """
  Regression tests for inbound webhook header and query-parameter filtering.

  Verifies that authentication credentials and sensitive parameters are stripped
  from the Oban job args before persisting, while non-sensitive headers and
  webhook signature digests pass through unchanged.
  """

  use Contexla.Platform.Test.Support.ConnCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures
  import Ecto.Query

  alias Contexla.Platform.{Applications, Connections, Repo}
  alias Contexla.Platform.Connections.WebhookSubscriptions

  setup %{conn: http_conn} do
    ctx = user_context_fixture(admin_fixture())

    {:ok, connection} =
      Connections.create_connection(ctx, %{
        "name" => "Webhook Filter Test #{System.unique_integer()}",
        "connector_key" => "test_webhook",
        "settings" => %{}
      })

    {:ok, instance} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Webhook Test Instance #{System.unique_integer()}",
        "config" => %{}
      })

    {:ok, _sub} =
      WebhookSubscriptions.create(connection.id, %{
        application_instance_id: instance.id,
        operation_id: "test.echo"
      })

    %{http_conn: http_conn, connection: connection}
  end

  defp dispatch_jobs do
    Repo.all(
      from j in Oban.Job,
        where:
          j.worker ==
            ^"Contexla.Platform.Connections.WebhookSubscriptions.DispatchWorker"
    )
  end

  # ── Authentication header filtering ──────────────────────────────────────────

  describe "authentication header filtering" do
    test "blocked authentication headers are absent from persisted job args", %{
      http_conn: http_conn,
      connection: connection
    } do
      response =
        http_conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("authorization", "Bearer super-secret-token")
        |> put_req_header("x-api-key", "sk-prod-key-12345")
        |> put_req_header("x-auth-token", "session-token-abc")
        |> put_req_header("proxy-authorization", "Basic cHJveHk6cGFzcw==")
        |> put_req_header("cookie", "session=abc; auth=xyz")
        |> put_req_header("x-amz-security-token", "aws-temp-cred-token")
        |> put_req_header("x-forwarded-authorization", "Bearer forwarded-secret")
        |> put_req_header("set-cookie", "auth=leaked; Secure")
        |> put_req_header("x-request-id", "req-123")
        |> put_req_header("accept", "application/json")
        |> post("/webhooks/#{connection.id}", "{}")

      assert response.status == 200

      [job] = dispatch_jobs()
      headers = job.args["input"]["headers"]

      # All credential-carrying headers must be stripped
      refute Map.has_key?(headers, "authorization")
      refute Map.has_key?(headers, "x-api-key")
      refute Map.has_key?(headers, "x-auth-token")
      refute Map.has_key?(headers, "proxy-authorization")
      refute Map.has_key?(headers, "cookie")
      refute Map.has_key?(headers, "set-cookie")
      refute Map.has_key?(headers, "x-amz-security-token")
      refute Map.has_key?(headers, "x-forwarded-authorization")

      # Non-sensitive headers must be preserved
      assert Map.has_key?(headers, "x-request-id")
      assert Map.has_key?(headers, "accept")
    end

    test "webhook signature digest headers pass through unchanged", %{
      http_conn: http_conn,
      connection: connection
    } do
      # Signature headers carry HMAC digests of the payload — not secret keys —
      # and are intentionally preserved for downstream processing.
      response =
        http_conn
        |> put_req_header("content-type", "application/json")
        |> put_req_header("x-hub-signature", "sha1=abc123")
        |> put_req_header("x-hub-signature-256", "sha256=def456")
        |> put_req_header("x-webhook-signature", "v1=ghi789")
        |> post("/webhooks/#{connection.id}", "{}")

      assert response.status == 200

      [job] = dispatch_jobs()
      headers = job.args["input"]["headers"]

      assert Map.has_key?(headers, "x-hub-signature")
      assert Map.has_key?(headers, "x-hub-signature-256")
      assert Map.has_key?(headers, "x-webhook-signature")
    end
  end

  # ── Sensitive parameter filtering ─────────────────────────────────────────────

  describe "sensitive query parameter filtering" do
    test "blocked credential params are absent from persisted job args", %{
      http_conn: http_conn,
      connection: connection
    } do
      qs =
        URI.encode_query(%{
          "api_key" => "key-123",
          "apikey" => "key-456",
          "api-key" => "key-789",
          "token" => "tok-secret",
          "access_token" => "oauth-tok",
          "secret" => "my-secret",
          "password" => "p4ssw0rd",
          "key" => "raw-key",
          "auth" => "basic-auth-string",
          "event" => "push",
          "version" => "2",
          "source" => "github"
        })

      response =
        http_conn
        |> put_req_header("content-type", "application/json")
        |> post("/webhooks/#{connection.id}?#{qs}", "{}")

      assert response.status == 200

      [job] = dispatch_jobs()
      params = job.args["input"]["params"]

      # Credential-carrying query params must be stripped
      refute Map.has_key?(params, "api_key")
      refute Map.has_key?(params, "apikey")
      refute Map.has_key?(params, "api-key")
      refute Map.has_key?(params, "token")
      refute Map.has_key?(params, "access_token")
      refute Map.has_key?(params, "secret")
      refute Map.has_key?(params, "password")
      refute Map.has_key?(params, "key")
      refute Map.has_key?(params, "auth")

      # Non-sensitive params must be preserved
      assert Map.has_key?(params, "event")
      assert Map.has_key?(params, "version")
      assert Map.has_key?(params, "source")
    end
  end
end

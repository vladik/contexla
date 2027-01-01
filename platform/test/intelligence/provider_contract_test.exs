defmodule Contexla.Platform.Test.Intelligence.ProviderContractTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  import Contexla.Platform.Test.Support.Fixtures.AccountsFixtures

  alias Contexla.Intelligence.Providers.Anthropic.Provider, as: Anthropic
  alias Contexla.Intelligence.Providers.Ollama.Provider, as: Ollama
  alias Contexla.Platform.{Applications, Intelligence, Secrets}
  alias Contexla.Platform.Intelligence.{ApprovalRequest, Runner}
  alias Contexla.Platform.Secrets.Secret

  setup do
    old = Application.get_env(:req, :default_options)
    providers = Application.get_env(:contexla, :intelligence_providers)
    api_key = Application.get_env(:contexla_intelligence_provider_anthropic, :api_key)
    Application.put_env(:req, :default_options, plug: {Req.Test, __MODULE__})
    Application.put_env(:contexla, :intelligence_providers, [Anthropic, Ollama])
    Application.put_env(:contexla_intelligence_provider_anthropic, :api_key, "fixture-fallback")

    on_exit(fn ->
      restore_env(:req, :default_options, old)
      restore_env(:contexla, :intelligence_providers, providers)
      restore_env(:contexla_intelligence_provider_anthropic, :api_key, api_key)
    end)

    :ok
  end

  test "anthropic returns safe error on provider failure without leaking body" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(
        500,
        Jason.encode!(%{"error" => %{"message" => "SECRET sk-ant-123"}})
      )
    end)

    assert {:error, {:api_error, 500, "provider_error"}} =
             Anthropic.complete([%{role: :user, content: "hi"}],
               api_key: "test-key",
               model: "claude-sonnet-4-6"
             )

    refute_received {:api_error, _, "SECRET sk-ant-123"}
  end

  test "anthropic parses tool_use response" do
    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["tools"] |> List.first() |> Map.get("name") == "demo__tool"

      Req.Test.json(conn, %{
        "model" => "claude-sonnet-4-6",
        "stop_reason" => "tool_use",
        "usage" => %{"input_tokens" => 1, "output_tokens" => 2},
        "content" => [
          %{
            "type" => "tool_use",
            "id" => "toolu_1",
            "name" => "demo__tool",
            "input" => %{"x" => 1}
          }
        ]
      })
    end)

    assert {:ok,
            %{
              stop_reason: :tool_use,
              content: [%{type: :tool_use, id: "toolu_1", name: "demo__tool", input: %{"x" => 1}}]
            }} =
             Anthropic.complete([%{role: :user, content: "hi"}],
               api_key: "test-key",
               tool_specs: [
                 %{name: "demo__tool", description: "d", input_schema: %{"type" => "object"}}
               ]
             )
  end

  test "both providers report transport timeouts without leaking request details" do
    for provider <- [Anthropic, Ollama] do
      Req.Test.expect(__MODULE__, &Req.Test.transport_error(&1, :timeout))

      assert {:error, :provider_timeout} =
               provider.complete([%{role: :user, content: "hi"}], [])
    end
  end

  test "ollama parses tool_calls response" do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        "model" => "llama3.3",
        "choices" => [
          %{
            "finish_reason" => "tool_calls",
            "message" => %{
              "content" => nil,
              "tool_calls" => [
                %{
                  "id" => "call_1",
                  "function" => %{"name" => "demo__tool", "arguments" => "{\"x\":1}"}
                }
              ]
            }
          }
        ],
        "usage" => %{"prompt_tokens" => 1, "completion_tokens" => 2}
      })
    end)

    assert {:ok,
            %{
              stop_reason: :tool_use,
              content: [%{type: :tool_use, id: "call_1", name: "demo__tool", input: %{"x" => 1}}]
            }} =
             Ollama.complete([%{role: :user, content: "hi"}], model: "llama3.3")
  end

  test "Runner rejects provider tool calls in Activity explanation mode" do
    ctx = user_context_fixture(admin_fixture())

    {:ok, instance} =
      Applications.create_instance(ctx, %{
        "application_id" => "com.contexla.test.application",
        "name" => "Explanation fixture"
      })

    input = %{"instance_id" => instance.id}
    approval_count = Repo.aggregate(ApprovalRequest, :count)

    for provider <- [Anthropic, Ollama] do
      Req.Test.expect(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        refute Map.has_key?(Jason.decode!(body), "tools")
        Req.Test.json(conn, unsolicited_tool_call(provider, input))
      end)

      Req.Test.expect(__MODULE__, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert body =~ "tool calls are not enabled"
        Req.Test.json(conn, text_completion(provider))
      end)

      assert {:ok, "Explanation"} =
               Runner.run([%{role: :user, content: "Explain this activity"}],
                 ctx: ctx,
                 tools: :none,
                 provider_key: provider.provider_key()
               )
    end

    assert Repo.aggregate(ApprovalRequest, :count) == approval_count
  end

  test "an assigned Anthropic credential fails closed even with a fallback configured" do
    ctx = user_context_fixture(admin_fixture())
    {:ok, secret} = Secrets.create(ctx, %{name: "Provider fixture"}, %{"api_key" => "fixture"})
    assert {:ok, _} = Intelligence.assign_provider_credential(ctx, "anthropic", secret.id)

    message = [%{role: :user, content: "hello"}]
    assert :ok = Secrets.disable(ctx, secret.id)

    assert {:error, {:credential_resolution_failed, :disabled}} =
             Runner.run(message, ctx: ctx, provider_key: "anthropic")

    assert :ok = Secrets.enable(ctx, secret.id)

    Repo.get!(Secret, secret.id)
    |> Ecto.Changeset.change(expires_at: DateTime.add(DateTime.utc_now(:second), -60))
    |> Repo.update!()

    assert {:error, {:credential_resolution_failed, :expired}} =
             Runner.run(message, ctx: ctx, provider_key: "anthropic")
  end

  test "Anthropic fails before the request when no API key is configured" do
    Application.delete_env(:contexla_intelligence_provider_anthropic, :api_key)

    assert {:error, :api_key_not_configured} =
             Anthropic.complete([%{role: :user, content: "hello"}], [])
  end

  test "Ollama safely reports an unavailable model and a malformed completion" do
    Req.Test.expect(__MODULE__, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["model"] == "unavailable-fixture"

      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(404, Jason.encode!(%{"error" => "private upstream detail"}))
    end)

    Req.Test.expect(__MODULE__, &Req.Test.json(&1, %{"choices" => []}))
    message = [%{role: :user, content: "hello"}]

    assert {:error, :model_unavailable} =
             Ollama.complete(message, model: "unavailable-fixture")

    assert {:error, {:invalid_response, :invalid_response}} = Ollama.complete(message, [])
  end

  test "Ollama does not turn malformed tool arguments into an empty object" do
    response = unsolicited_tool_call(Ollama, %{})

    path = [
      "choices",
      Access.at(0),
      "message",
      "tool_calls",
      Access.at(0),
      "function",
      "arguments"
    ]

    Req.Test.expect(__MODULE__, &Req.Test.json(&1, put_in(response, path, "{malformed")))

    assert {:error, {:invalid_response, :invalid_response}} =
             Ollama.complete([%{role: :user, content: "hello"}], [])
  end

  test "Anthropic rejects non-text, empty and inconsistent completions" do
    valid = text_completion(Anthropic)
    key = ["content", Access.at(0), "text"]

    malformed = [
      put_in(valid, key, 42),
      put_in(valid, key, " "),
      %{valid | "content" => []},
      %{valid | "stop_reason" => "tool_use"}
    ]

    assert_invalid_responses(Anthropic, malformed)
  end

  test "Ollama rejects non-text, empty and inconsistent completions" do
    valid = text_completion(Ollama)
    key = ["choices", Access.at(0), "message", "content"]

    malformed = [
      put_in(valid, key, %{}),
      put_in(valid, key, ""),
      put_in(valid, key, nil),
      put_in(valid, ["choices", Access.at(0), "finish_reason"], "tool_calls")
    ]

    assert_invalid_responses(Ollama, malformed)
  end

  test "both providers reject invalid and duplicate tool identities" do
    for {provider, calls_path, name_path} <- [
          {Anthropic, ["content"], ["name"]},
          {Ollama, ["choices", Access.at(0), "message", "tool_calls"], ["function", "name"]}
        ] do
      valid = unsolicited_tool_call(provider, %{})
      [call] = get_in(valid, calls_path)
      first_call = calls_path ++ [Access.at(0)]

      assert_invalid_responses(provider, [
        put_in(valid, first_call ++ ["id"], nil),
        put_in(valid, first_call ++ ["id"], " "),
        put_in(valid, first_call ++ name_path, "malformed/tool"),
        put_in(valid, first_call ++ name_path, 42),
        put_in(valid, calls_path, [call, call])
      ])
    end
  end

  defp assert_invalid_responses(provider, responses) do
    for response <- responses do
      Req.Test.expect(__MODULE__, &Req.Test.json(&1, response))

      assert {:error, {:invalid_response, :invalid_response}} =
               provider.complete([%{role: :user, content: "hello"}], [])
    end
  end

  defp unsolicited_tool_call(Anthropic, input) do
    %{
      "model" => List.first(Anthropic.models()),
      "stop_reason" => "tool_use",
      "usage" => %{},
      "content" => [
        %{"type" => "tool_use", "id" => "call_1", "name" => "test__approved", "input" => input}
      ]
    }
  end

  defp unsolicited_tool_call(Ollama, input) do
    %{
      "model" => List.first(Ollama.models()),
      "choices" => [
        %{
          "finish_reason" => "tool_calls",
          "message" => %{
            "content" => nil,
            "tool_calls" => [
              %{
                "id" => "call_1",
                "function" => %{"name" => "test__approved", "arguments" => Jason.encode!(input)}
              }
            ]
          }
        }
      ]
    }
  end

  defp text_completion(Anthropic) do
    %{
      "model" => List.first(Anthropic.models()),
      "stop_reason" => "end_turn",
      "usage" => %{},
      "content" => [%{"type" => "text", "text" => "Explanation"}]
    }
  end

  defp text_completion(Ollama) do
    %{
      "model" => List.first(Ollama.models()),
      "choices" => [
        %{"finish_reason" => "stop", "message" => %{"content" => "Explanation"}}
      ]
    }
  end

  defp restore_env(app, key, nil), do: Application.delete_env(app, key)
  defp restore_env(app, key, value), do: Application.put_env(app, key, value)
end

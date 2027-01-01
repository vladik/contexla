
defmodule Contexla.Platform.Test.Intelligence.ProviderContractTest do
  use ExUnit.Case, async: false

  alias Contexla.Intelligence.Providers.Anthropic.Provider, as: Anthropic
  alias Contexla.Intelligence.Providers.Ollama.Provider, as: Ollama

  setup do
    old = Application.get_env(:req, :default_options)
    Application.put_env(:req, :default_options, plug: {Req.Test, __MODULE__})
    on_exit(fn ->
      if old, do: Application.put_env(:req, :default_options, old), else: Application.delete_env(:req, :default_options)
    end)
    :ok
  end

  test "anthropic returns safe error on provider failure without leaking body" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(500, Jason.encode!(%{"error" => %{"message" => "SECRET sk-ant-123"}}))
    end)

    assert {:error, {:api_error, 500, "provider_error"}} =
             Anthropic.complete([%{role: :user, content: "hi"}], api_key: "test-key", model: "claude-sonnet-4-6")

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
        "content" => [%{"type" => "tool_use", "id" => "toolu_1", "name" => "demo__tool", "input" => %{"x" => 1}}]
      })
    end)

    assert {:ok, %{stop_reason: :tool_use, content: [%{type: :tool_use, id: "toolu_1", name: "demo__tool", input: %{"x" => 1}}]}} =
             Anthropic.complete([%{role: :user, content: "hi"}],
               api_key: "test-key",
               tool_specs: [%{name: "demo__tool", description: "d", input_schema: %{"type" => "object"}}]
             )
  end

  test "ollama returns safe request failure without leaking reason" do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.transport_error(conn, :timeout)
    end)

    assert {:error, {:request_failed, :request_failed}} =
             Ollama.complete([%{role: :user, content: "hi"}], model: "llama3.3")
  end

  test "ollama parses tool_calls response" do
    Req.Test.expect(__MODULE__, fn conn ->
      Req.Test.json(conn, %{
        "model" => "llama3.3",
        "choices" => [%{"finish_reason" => "tool_calls", "message" => %{"content" => nil, "tool_calls" => [%{"id" => "call_1", "function" => %{"name" => "demo__tool", "arguments" => "{\"x\":1}"}}]}}],
        "usage" => %{"prompt_tokens" => 1, "completion_tokens" => 2}
      })
    end)

    assert {:ok, %{stop_reason: :tool_use, content: [%{type: :tool_use, id: "call_1", name: "demo__tool", input: %{"x" => 1}}]}} =
             Ollama.complete([%{role: :user, content: "hi"}], model: "llama3.3")
  end
end

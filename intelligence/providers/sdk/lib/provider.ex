defmodule Contexla.Intelligence.Providers.Sdk.Provider do
  @moduledoc """
  Behaviour every intelligence provider OTP app must implement.

  A provider wraps a specific LLM API (Anthropic, OpenAI, Ollama, etc.) and is
  registered with the platform via config. The Agent workspace selects a
  provider via provider_key.

  ## Message format

  Messages follow Anthropic's content block model, which maps cleanly to
  OpenAI and other providers:

      # Simple text turn
      %{role: :user, content: "What feeds are configured?"}

      # Multi-part assistant turn with tool use
      %{role: :assistant, content: [
        %{type: :text, text: "Let me check that for you."},
        %{type: :tool_use, id: "toolu_01", name: "feeder.feed.fetch", input: %{"instance_id" => "..."}}
      ]}

      # Tool result turn
      %{role: :user, content: [
        %{type: :tool_result, tool_use_id: "toolu_01", content: "Fetched 5 entries."}
      ]}

  ## Tool specs

  Tool specs follow the Anthropic format and are compatible with OpenAI
  function calling after a simple field rename:

      %{
        name: "feeder.feed.fetch",
        description: "Fetch new entries from a configured feed.",
        input_schema: %{"type" => "object", "properties" => %{"instance_id" => %{"type" => "string"}}}
      }
  """

  @typedoc "A single conversation turn."
  @type message :: %{role: :user | :assistant, content: String.t() | [content_block()]}

  @typedoc "A content block within a multi-part turn."
  @type content_block ::
          %{type: :text, text: String.t()}
          | %{type: :tool_use, id: String.t(), name: String.t(), input: map()}
          | %{type: :tool_result, tool_use_id: String.t(), content: String.t()}

  @typedoc "A tool the agent can call, in Anthropic-compatible format."
  @type tool_spec :: %{
          name: String.t(),
          description: String.t(),
          input_schema: map()
        }

  @typedoc "Options accepted by complete/2 and stream/3."
  @type options :: [
          model: String.t(),
          max_tokens: pos_integer(),
          temperature: float(),
          system: String.t(),
          tool_specs: [tool_spec()]
        ]

  @typedoc "A completed non-streaming response."
  @type completion :: %{
          content: String.t() | [content_block()],
          model: String.t(),
          stop_reason: :end_turn | :tool_use | :max_tokens,
          usage: %{input_tokens: non_neg_integer(), output_tokens: non_neg_integer()}
        }

  @doc "Runtime key stored in platform config, e.g. \"anthropic\"."
  @callback provider_key() :: String.t()

  @doc "Provider version string."
  @callback provider_version() :: String.t()

  @doc "Human-readable label shown in the Agent workspace settings."
  @callback label() :: String.t()

  @doc "List models available from this provider, most capable first."
  @callback models() :: [String.t()]

  @doc "Run a non-streaming completion."
  @callback complete([message()], options()) :: {:ok, completion()} | {:error, term()}

  @doc """
  Run a streaming completion, calling chunk_fn with each text chunk as it arrives.
  Returns the full completion after all chunks have been delivered.
  """
  @callback stream([message()], options(), chunk_fn :: (String.t() -> :ok)) ::
              {:ok, completion()} | {:error, term()}
end

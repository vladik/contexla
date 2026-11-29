defmodule Contexla.Intelligence.Providers.Sdk.Provider do
  @moduledoc """
  Behaviour every intelligence provider OTP app must implement.

  A provider is an independently installed OTP app under intelligence/providers/.
  It wraps a specific LLM API (Anthropic, OpenAI, Ollama, etc.) and is
  registered with the platform at startup — same packaging story as gateway
  adapters. The Agent workspace selects a provider via provider_key.

  Exact shape of messages, tool_specs, and completion_result is not yet
  settled. These callbacks are a placeholder — they will be refined once
  the Agent Session, tool execution, and approval runtime are designed.
  """

  @typedoc "A single conversation turn."
  @type message :: %{role: :user | :assistant | :tool, content: term()}

  @typedoc "Options: model, temperature, max_tokens, tool_specs, etc."
  @type options :: keyword()

  @typedoc "A completed non-streaming response."
  @type completion :: %{
          content: String.t(),
          model: String.t(),
          usage: %{input_tokens: non_neg_integer(), output_tokens: non_neg_integer()}
        }

  @doc "Runtime key stored in platform config, e.g. \"anthropic\"."
  @callback provider_key() :: String.t()

  @doc "Provider version string."
  @callback provider_version() :: String.t()

  @doc "Human-readable label shown in the Agent workspace settings."
  @callback label() :: String.t()

  @doc "List models available from this provider."
  @callback models() :: [String.t()]

  @doc "Run a non-streaming completion."
  @callback complete([message()], options()) :: {:ok, completion()} | {:error, term()}

  @doc "Run a streaming completion, calling chunk_fn for each streamed chunk."
  @callback stream([message()], options(), chunk_fn :: (String.t() -> :ok)) ::
              {:ok, completion()} | {:error, term()}
end

defmodule Contexla.Intelligence.Providers.Ollama.Provider do
  @moduledoc """
  Ollama provider. Implements the Provider behaviour against Ollama's
  OpenAI-compatible API (http://localhost:11434/v1).

  Supports any model installed in the local Ollama instance. Models with
  reliable tool calling: llama3.1, llama3.3, qwen2.5, mistral-nemo.

  Configuration:
    config :contexla_intelligence_provider_ollama,
      base_url: "http://localhost:11434",   # optional, default shown
      models: ["llama3.3", "llama3.1"]      # optional, default shown
  """

  @behaviour Contexla.Intelligence.Providers.Sdk.Provider

  require Logger

  @default_base_url "http://localhost:11434"
  @default_models ["llama3.3", "llama3.1", "qwen2.5", "mistral-nemo"]
  @default_max_tokens 4096

  @impl true
  def provider_key, do: "ollama"

  @impl true
  def provider_version, do: "0.1.0"

  @impl true
  def label, do: "Ollama (local)"

  @impl true
  def models do
    Application.get_env(:contexla_intelligence_provider_ollama, :models, @default_models)
  end

  @impl true
  def complete(messages, opts) do
    base_url = base_url()
    url = "#{base_url}/v1/chat/completions"
    body = build_request(messages, opts)

    case Req.post(url, json: body, receive_timeout: 300_000) do
      {:ok, %{status: 200, body: body}} ->
        try do
          {:ok, parse_completion(body)}
        rescue
          _ -> {:error, {:invalid_response, :invalid_response}}
        end

      {:ok, %{status: status}} ->
        api_error(status)

      {:error, %{reason: :econnrefused}} ->
        {:error, {:ollama_not_running, "Ollama is not running"}}

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, :provider_timeout}

      {:error, _reason} ->
        Logger.warning("Ollama request failed")
        {:error, {:request_failed, :request_failed}}
    end
  end

  @impl true
  def stream(messages, opts, chunk_fn) do
    base_url = base_url()
    url = "#{base_url}/v1/chat/completions"
    body = build_request(messages, opts) |> Map.put("stream", true)
    full_text = Agent.start_link(fn -> "" end) |> elem(1)

    result =
      Req.post(url,
        json: body,
        receive_timeout: 300_000,
        into: fn {:data, data}, {req, resp} ->
          data
          |> String.split("\n", trim: true)
          |> Enum.each(fn
            "data: [DONE]" ->
              :ok

            "data: " <> json ->
              case Jason.decode(json) do
                {:ok, %{"choices" => [%{"delta" => %{"content" => text}} | _]}}
                when is_binary(text) ->
                  Agent.update(full_text, &(&1 <> text))
                  chunk_fn.(text)

                _ ->
                  :ok
              end

            _ ->
              :ok
          end)

          {:cont, {req, resp}}
        end
      )

    text = Agent.get(full_text, & &1)
    Agent.stop(full_text)

    model = Keyword.get(opts, :model, List.first(models()))

    case result do
      {:ok, %{status: 200}} when is_binary(text) and text != "" ->
        {:ok,
         %{
           content: text,
           model: model,
           stop_reason: :end_turn,
           usage: %{input_tokens: 0, output_tokens: 0}
         }}

      {:ok, %{status: 200}} ->
        {:error, {:invalid_response, :invalid_response}}

      {:ok, %{status: status}} ->
        api_error(status)

      {:error, %Req.TransportError{reason: :timeout}} ->
        {:error, :provider_timeout}

      {:error, _reason} ->
        Logger.warning("Ollama stream request failed")
        {:error, {:request_failed, :request_failed}}
    end
  end

  defp api_error(404), do: {:error, :model_unavailable}

  defp api_error(status) do
    Logger.warning("Ollama API error status=#{status}")
    {:error, {:api_error, status, "provider_error"}}
  end

  # --- Request building ---

  defp build_request(messages, opts) do
    model = Keyword.get(opts, :model, List.first(models()))

    base = %{
      "model" => model,
      "max_tokens" => Keyword.get(opts, :max_tokens, @default_max_tokens),
      "messages" => build_messages(messages, Keyword.get(opts, :system)),
      "stream" => false
    }

    base
    |> maybe_put_tools(Keyword.get(opts, :tool_specs))
    |> maybe_put("temperature", Keyword.get(opts, :temperature))
  end

  defp build_messages(messages, system) do
    system_msg =
      case system do
        nil -> []
        "" -> []
        s -> [%{"role" => "system", "content" => s}]
      end

    system_msg ++ Enum.flat_map(messages, &encode_message/1)
  end

  defp encode_message(%{role: :user, content: content}) when is_binary(content) do
    [%{"role" => "user", "content" => content}]
  end

  defp encode_message(%{role: :user, content: blocks}) when is_list(blocks) do
    if Enum.all?(blocks, &(block_type(&1) == "tool_result")) do
      Enum.map(blocks, fn block ->
        id = block[:tool_use_id] || block["tool_use_id"]
        content = block[:content] || block["content"] || ""
        %{"role" => "tool", "tool_call_id" => id, "content" => content}
      end)
    else
      text =
        blocks
        |> Enum.filter(&(block_type(&1) == "text"))
        |> Enum.map_join("\n", fn b -> b[:text] || b["text"] || "" end)

      [%{"role" => "user", "content" => text}]
    end
  end

  defp encode_message(%{role: :assistant, content: content}) when is_binary(content) do
    [%{"role" => "assistant", "content" => content}]
  end

  defp encode_message(%{role: :assistant, content: blocks}) when is_list(blocks) do
    text =
      blocks
      |> Enum.filter(&(block_type(&1) == "text"))
      |> Enum.map_join("\n", fn b -> b[:text] || b["text"] || "" end)

    tool_calls =
      blocks
      |> Enum.filter(&(block_type(&1) == "tool_use"))
      |> Enum.map(fn block ->
        id = block[:id] || block["id"]
        name = block[:name] || block["name"]
        input = block[:input] || block["input"] || %{}

        %{
          "id" => id,
          "type" => "function",
          "function" => %{"name" => name, "arguments" => Jason.encode!(input)}
        }
      end)

    msg =
      if text != "",
        do: %{"role" => "assistant", "content" => text},
        else: %{"role" => "assistant", "content" => nil}

    msg = if tool_calls != [], do: Map.put(msg, "tool_calls", tool_calls), else: msg
    [msg]
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp maybe_put_tools(map, nil), do: map
  defp maybe_put_tools(map, []), do: map

  defp maybe_put_tools(map, tool_specs) do
    tools =
      Enum.map(tool_specs, fn %{name: name, description: description, input_schema: schema} ->
        %{
          "type" => "function",
          "function" => %{"name" => name, "description" => description, "parameters" => schema}
        }
      end)

    Map.merge(map, %{"tools" => tools, "tool_choice" => "auto"})
  end

  # --- Response parsing ---

  defp parse_completion(
         %{
           "choices" => [%{"message" => message, "finish_reason" => finish_reason} | _],
           "model" => model
         } = body
       )
       when is_binary(model) and byte_size(model) > 0 and is_map(message) do
    usage = body["usage"] || %{}

    %{
      content: parse_content(message, finish_reason),
      model: model,
      stop_reason: parse_stop_reason(finish_reason),
      usage: %{
        input_tokens: usage["prompt_tokens"] || 0,
        output_tokens: usage["completion_tokens"] || 0
      }
    }
  end

  defp parse_content(%{"tool_calls" => [_ | _] = calls} = message, "tool_calls") do
    text_blocks =
      case message["content"] do
        nil -> []
        "" -> []
        text when is_binary(text) -> [%{type: :text, text: text}]
      end

    tool_blocks =
      Enum.map(calls, fn %{"id" => id, "function" => %{"name" => name, "arguments" => arguments}}
                         when is_binary(id) and is_binary(name) and is_binary(arguments) ->
        unless Regex.match?(~r/\A[a-zA-Z0-9_-]{1,256}\z/, id) and
                 Regex.match?(~r/\A[a-zA-Z0-9_-]{1,64}\z/, name) do
          raise ArgumentError, "invalid tool identity"
        end

        input =
          case Jason.decode(arguments) do
            {:ok, input} when is_map(input) -> input
            _ -> raise ArgumentError, "expected tool arguments as a JSON object"
          end

        %{
          type: :tool_use,
          id: id,
          name: name,
          input: input
        }
      end)

    ids = Enum.map(tool_blocks, & &1.id)

    if Enum.uniq(ids) != ids, do: raise(ArgumentError, "duplicate tool call identity")
    text_blocks ++ tool_blocks
  end

  defp parse_content(%{"content" => text} = message, reason)
       when is_binary(text) and byte_size(text) > 0 and reason in ["stop", "length"] do
    if Map.get(message, "tool_calls") in [nil, []] and String.trim(text) != "",
      do: text,
      else: raise(ArgumentError, "invalid text completion")
  end

  defp parse_stop_reason("tool_calls"), do: :tool_use
  defp parse_stop_reason("stop"), do: :end_turn
  defp parse_stop_reason("length"), do: :max_tokens

  defp block_type(%{type: type}) when is_atom(type), do: Atom.to_string(type)
  defp block_type(%{"type" => type}) when is_binary(type), do: type
  defp block_type(_), do: ""

  defp base_url do
    Application.get_env(:contexla_intelligence_provider_ollama, :base_url, @default_base_url)
  end
end

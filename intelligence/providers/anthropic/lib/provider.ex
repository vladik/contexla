defmodule Contexla.Intelligence.Providers.Anthropic.Provider do
  @moduledoc """
  Anthropic Claude provider. Implements the Provider behaviour against the
  Anthropic Messages API (https://api.anthropic.com/v1/messages).

  Configuration:
    config :contexla_intelligence_provider_anthropic, api_key: "sk-ant-..."
  or via ANTHROPIC_API_KEY environment variable (set in runtime.exs).

  When the platform passes `api_key:` in opts (resolved from Secrets by Runner),
  that key is used exclusively. The env-key path is the opt-in fallback when no
  managed Secret is assigned (`api_key:` absent from opts).
  """

  @behaviour Contexla.Intelligence.Providers.Sdk.Provider

  require Logger

  @api_url "https://api.anthropic.com/v1/messages"
  @anthropic_version "2023-06-01"
  @default_model "claude-sonnet-4-6"
  @default_max_tokens 8096

  @impl true
  def provider_key, do: "anthropic"

  @impl true
  def provider_version, do: "0.1.0"

  @impl true
  def label, do: "Anthropic (Claude)"

  @impl true
  def models do
    [
      "claude-sonnet-4-6",
      "claude-opus-4-8",
      "claude-haiku-4-5-20251001"
    ]
  end

  @impl true
  def complete(messages, opts) do
    with {:ok, api_key} <- resolve_api_key(opts) do
      body = build_request(messages, opts)

      case Req.post(@api_url,
             json: body,
             headers: headers(api_key),
             receive_timeout: 120_000
           ) do
        {:ok, %{status: 200, body: body}} ->
          try do
            {:ok, parse_completion(body)}
          rescue
            _ -> {:error, {:invalid_response, :invalid_response}}
          end

        {:ok, %{status: status}} ->
          api_error(status)

        {:error, %Req.TransportError{reason: :timeout}} ->
          {:error, :provider_timeout}

        {:error, _reason} ->
          Logger.warning("Anthropic request failed")
          {:error, {:request_failed, :request_failed}}
      end
    end
  end

  @impl true
  def stream(messages, opts, chunk_fn) do
    with {:ok, api_key} <- resolve_api_key(opts) do
      body = build_request(messages, opts) |> Map.put("stream", true)
      full_text = Agent.start_link(fn -> "" end) |> elem(1)

      result =
        Req.post(@api_url,
          json: body,
          headers: headers(api_key),
          receive_timeout: 120_000,
          into: fn {:data, data}, {req, resp} ->
            data
            |> String.split("\n", trim: true)
            |> Enum.each(fn
              "data: " <> json ->
                case Jason.decode(json) do
                  {:ok,
                   %{
                     "type" => "content_block_delta",
                     "delta" => %{"type" => "text_delta", "text" => text}
                   }}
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

      case result do
        {:ok, %{status: 200}} when is_binary(text) and text != "" ->
          {:ok,
           %{
             content: text,
             model: Keyword.get(opts, :model, @default_model),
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
          {:error, {:request_failed, :request_failed}}
      end
    end
  end

  defp api_error(404), do: {:error, :model_unavailable}

  defp api_error(status) do
    Logger.warning("Anthropic API error status=#{status}")
    {:error, {:api_error, status, "provider_error"}}
  end

  # Uses the api_key passed by Runner (resolved from Secrets) when present.
  # Falls back to env key only when no managed Secret is assigned (key absent from opts).
  # This ensures an assigned but disabled/expired Secret blocks the call rather
  # than silently falling back to the env key — that gate is enforced by Runner
  # before this function is reached.
  defp resolve_api_key(opts) do
    case Keyword.get(opts, :api_key) do
      nil -> fetch_api_key()
      key when is_binary(key) and key != "" -> {:ok, key}
      _ -> {:error, :api_key_not_configured}
    end
  end

  defp fetch_api_key do
    case Application.get_env(:contexla_intelligence_provider_anthropic, :api_key) do
      nil -> {:error, :api_key_not_configured}
      "" -> {:error, :api_key_not_configured}
      key -> {:ok, key}
    end
  end

  defp headers(api_key) do
    [
      {"x-api-key", api_key},
      {"anthropic-version", @anthropic_version},
      {"content-type", "application/json"}
    ]
  end

  defp build_request(messages, opts) do
    base = %{
      "model" => Keyword.get(opts, :model, @default_model),
      "max_tokens" => Keyword.get(opts, :max_tokens, @default_max_tokens),
      "messages" => Enum.map(messages, &encode_message/1)
    }

    base
    |> maybe_put("system", Keyword.get(opts, :system))
    |> maybe_put_tools(Keyword.get(opts, :tool_specs))
    |> maybe_put("temperature", Keyword.get(opts, :temperature))
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp maybe_put_tools(map, nil), do: map
  defp maybe_put_tools(map, []), do: map

  defp maybe_put_tools(map, tools) do
    Map.put(map, "tools", Enum.map(tools, &encode_tool_spec/1))
  end

  defp encode_message(%{role: role, content: content}) when is_binary(content) do
    %{"role" => to_string(role), "content" => content}
  end

  defp encode_message(%{role: role, content: blocks}) when is_list(blocks) do
    %{"role" => to_string(role), "content" => Enum.map(blocks, &encode_content_block/1)}
  end

  defp encode_content_block(%{type: :text, text: text}) do
    %{"type" => "text", "text" => text}
  end

  defp encode_content_block(%{type: :tool_use, id: id, name: name, input: input}) do
    %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}
  end

  defp encode_content_block(%{type: :tool_result, tool_use_id: id, content: content}) do
    %{"type" => "tool_result", "tool_use_id" => id, "content" => content}
  end

  defp encode_tool_spec(%{name: name, description: description, input_schema: schema}) do
    %{"name" => name, "description" => description, "input_schema" => schema}
  end

  defp parse_completion(%{
         "content" => content,
         "model" => model,
         "usage" => usage,
         "stop_reason" => stop_reason
       })
       when is_binary(model) and byte_size(model) > 0 and is_map(usage) do
    content = parse_content(content)
    stop_reason = parse_stop_reason(stop_reason)
    tool_ids = for %{type: :tool_use, id: id} <- content, do: id

    text? =
      Enum.any?(content, fn
        %{type: :text, text: text} -> String.trim(text) != ""
        _ -> false
      end)

    unless if stop_reason == :tool_use,
             do: tool_ids != [] and Enum.uniq(tool_ids) == tool_ids,
             else: tool_ids == [] and text? do
      raise ArgumentError, "completion content does not match its stop reason"
    end

    %{
      content:
        case content do
          [%{type: :text, text: text}] -> text
          blocks -> blocks
        end,
      model: model,
      stop_reason: stop_reason,
      usage: %{
        input_tokens: usage["input_tokens"] || 0,
        output_tokens: usage["output_tokens"] || 0
      }
    }
  end

  defp parse_content(blocks) when is_list(blocks) do
    Enum.map(blocks, fn
      %{"type" => "text", "text" => text} when is_binary(text) ->
        %{type: :text, text: text}

      %{"type" => "tool_use", "id" => id, "name" => name, "input" => input}
      when is_binary(id) and is_binary(name) and is_map(input) ->
        unless Regex.match?(~r/\A[a-zA-Z0-9_-]{1,256}\z/, id) and
                 Regex.match?(~r/\A[a-zA-Z0-9_-]{1,64}\z/, name) do
          raise ArgumentError, "invalid tool identity"
        end

        %{type: :tool_use, id: id, name: name, input: input}
    end)
  end

  defp parse_stop_reason("end_turn"), do: :end_turn
  defp parse_stop_reason("tool_use"), do: :tool_use
  defp parse_stop_reason("max_tokens"), do: :max_tokens
  defp parse_stop_reason("stop_sequence"), do: :end_turn
end

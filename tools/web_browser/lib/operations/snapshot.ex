defmodule Contexla.Tools.WebBrowser.Operations.Snapshot do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(params, _opts) do
    case PlaywrightServer.call("snapshot", params) do
      {:ok, output} ->
        case extract_binary_data(output) do
          {:ok, cleaned, files} -> {:ok, cleaned, files}
          {:error, _} = err -> err
        end

      {:error, _} = err ->
        err
    end
  end

  defp extract_binary_data(output) do
    with {:ok, output, capture_files} <- extract_captures(output),
         {:ok, output, step_files} <- extract_step_screenshots(output) do
      {:ok, output, capture_files ++ step_files}
    end
  end

  defp extract_captures(%{"captures" => captures} = output) when is_map(captures) do
    result =
      Enum.reduce_while(captures, {:ok, %{}, []}, fn {name, capture_result}, {:ok, caps, fs} ->
        case extract_binary_from_result(name, capture_result) do
          {:ok, cleaned_result, nil} ->
            {:cont, {:ok, Map.put(caps, name, cleaned_result), fs}}

          {:ok, cleaned_result, file} ->
            {:cont, {:ok, Map.put(caps, name, cleaned_result), [file | fs]}}

          {:error, _} = err ->
            {:halt, err}
        end
      end)

    case result do
      {:ok, cleaned_captures, files} ->
        {:ok, Map.put(output, "captures", cleaned_captures), files}

      {:error, _} = err ->
        err
    end
  end

  defp extract_captures(output), do: {:ok, output, []}

  defp extract_step_screenshots(%{"step_results" => steps} = output) when is_list(steps) do
    result =
      steps
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, [], []}, fn {step, idx}, {:ok, cleaned, fs} ->
        case Map.pop(step, "screenshot") do
          {nil, step} ->
            {:cont, {:ok, [step | cleaned], fs}}

          {b64, step} ->
            case Base.decode64(b64) do
              {:ok, bytes} ->
                name = "step_#{idx}_failure"

                file = %{
                  name: name,
                  filename: "#{name}.png",
                  content_type: "image/png",
                  bytes: bytes
                }

                {:cont, {:ok, [step | cleaned], [file | fs]}}

              :error ->
                {:halt, {:error, {:invalid_base64, "step #{idx} failure screenshot"}}}
            end
        end
      end)

    case result do
      {:ok, cleaned_steps, files} ->
        {:ok, Map.put(output, "step_results", Enum.reverse(cleaned_steps)), files}

      {:error, _} = err ->
        err
    end
  end

  defp extract_step_screenshots(output), do: {:ok, output, []}

  defp extract_binary_from_result(name, %{"screenshot" => b64} = result) do
    case Base.decode64(b64) do
      {:ok, bytes} ->
        file = %{name: name, filename: "#{name}.png", content_type: "image/png", bytes: bytes}
        {:ok, Map.drop(result, ["screenshot"]), file}

      :error ->
        {:error, {:invalid_base64, "capture '#{name}' screenshot"}}
    end
  end

  defp extract_binary_from_result(name, %{"pdf" => b64} = result) do
    case Base.decode64(b64) do
      {:ok, bytes} ->
        file = %{
          name: name,
          filename: "#{name}.pdf",
          content_type: "application/pdf",
          bytes: bytes
        }

        {:ok, Map.drop(result, ["pdf"]), file}

      :error ->
        {:error, {:invalid_base64, "capture '#{name}' pdf"}}
    end
  end

  defp extract_binary_from_result(_name, result), do: {:ok, result, nil}
end

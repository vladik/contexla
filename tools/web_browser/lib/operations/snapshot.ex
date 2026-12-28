defmodule Contexla.Tools.WebBrowser.Operations.Snapshot do
  alias Contexla.Tools.WebBrowser.PlaywrightServer

  def run(params, _opts) do
    case PlaywrightServer.call("snapshot", params) do
      {:ok, output} ->
        {cleaned, files} = extract_binary_data(output)
        {:ok, cleaned, files}

      {:error, _} = err ->
        err
    end
  end

  defp extract_binary_data(output) do
    {output, capture_files} = extract_captures(output)
    {output, step_files} = extract_step_screenshots(output)
    {output, capture_files ++ step_files}
  end

  defp extract_captures(%{"captures" => captures} = output) when is_map(captures) do
    {cleaned_captures, files} =
      Enum.reduce(captures, {%{}, []}, fn {name, result}, {caps, fs} ->
        {cleaned_result, file} = extract_binary_from_result(name, result)
        files = if file, do: [file | fs], else: fs
        {Map.put(caps, name, cleaned_result), files}
      end)

    {Map.put(output, "captures", cleaned_captures), files}
  end

  defp extract_captures(output), do: {output, []}

  defp extract_step_screenshots(%{"step_results" => steps} = output) when is_list(steps) do
    {cleaned_steps, files} =
      steps
      |> Enum.with_index()
      |> Enum.reduce({[], []}, fn {step, idx}, {cleaned, fs} ->
        case Map.pop(step, "screenshot") do
          {nil, step} ->
            {[step | cleaned], fs}

          {b64, step} ->
            case Base.decode64(b64) do
              {:ok, bytes} ->
                name = "step_#{idx}_failure"
                file = %{name: name, filename: "#{name}.png", content_type: "image/png", bytes: bytes}
                {[step | cleaned], [file | fs]}

              :error ->
                {[step | cleaned], fs}
            end
        end
      end)

    {Map.put(output, "step_results", Enum.reverse(cleaned_steps)), files}
  end

  defp extract_step_screenshots(output), do: {output, []}

  defp extract_binary_from_result(name, %{"screenshot" => b64} = result) do
    case Base.decode64(b64) do
      {:ok, bytes} ->
        file = %{name: name, filename: "#{name}.png", content_type: "image/png", bytes: bytes}
        {Map.drop(result, ["screenshot"]), file}

      :error ->
        {result, nil}
    end
  end

  defp extract_binary_from_result(name, %{"pdf" => b64} = result) do
    case Base.decode64(b64) do
      {:ok, bytes} ->
        file = %{name: name, filename: "#{name}.pdf", content_type: "application/pdf", bytes: bytes}
        {Map.drop(result, ["pdf"]), file}

      :error ->
        {result, nil}
    end
  end

  defp extract_binary_from_result(_name, result), do: {result, nil}
end

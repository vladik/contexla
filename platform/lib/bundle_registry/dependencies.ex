defmodule Contexla.Platform.BundleRegistry.Dependencies do
  @moduledoc "Checks whether external executables required by a tool are present on the host."

  @spec check([map()]) :: {:ok, [map()]} | {:error, [map()]}
  def check([]), do: {:ok, []}

  def check(requirements) when is_list(requirements) do
    results = Enum.map(requirements, &check_requirement/1)
    failed = Enum.filter(results, &(&1.status == :missing))
    if failed == [], do: {:ok, results}, else: {:error, results}
  end

  defp check_requirement(%{name: name, check: check_cmd} = req) do
    result =
      case :os.type() do
        {:win32, _} -> System.cmd("cmd", ["/c", check_cmd], stderr_to_stdout: true)
        _ -> System.cmd("sh", ["-c", check_cmd], stderr_to_stdout: true)
      end

    status = if match?({_, 0}, result), do: :ok, else: :missing
    %{name: name, check: check_cmd, install_hint: Map.get(req, :install_hint), status: status}
  rescue
    _ ->
      %{name: name, check: check_cmd, install_hint: Map.get(req, :install_hint), status: :missing}
  end
end

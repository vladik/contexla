defmodule Contexla.Tools.PdfText.PackageTest do
  use ExUnit.Case, async: true

  alias Contexla.Tools.PdfText.Package

  test "tool_id matches tool.json" do
    assert Package.tool_id() == manifest()["toolId"]
  end

  test "tool_version matches tool.json" do
    assert Package.tool_version() == manifest()["version"]
  end

  defp manifest do
    Path.join(__DIR__, "../tool.json")
    |> Path.expand()
    |> File.read!()
    |> Jason.decode!()
  end
end

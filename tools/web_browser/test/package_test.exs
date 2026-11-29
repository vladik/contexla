defmodule Contexla.Tools.WebBrowser.PackageTest do
  use ExUnit.Case, async: true

  alias Contexla.Tools.WebBrowser.Package

  test "tool manifest is valid" do
    assert Package.tool_id() == "com.contexla.tool.web-browser"
    assert Package.tool_version() =~ ~r/\d+\.\d+\.\d+/
    manifest = Package.__manifest__()
    assert manifest["operations"] != []
    assert manifest["systemRequirements"] != []
  end

  test "returns error for unknown operation" do
    assert {:error, {:unknown_operation, "nonexistent"}} =
             Package.execute(%{"operation" => "nonexistent", "url" => "https://example.com"}, [])
  end

  test "returns error when operation key is missing" do
    assert {:error, {:missing_operation_key, _}} =
             Package.execute(%{"url" => "https://example.com"}, [])
  end
end

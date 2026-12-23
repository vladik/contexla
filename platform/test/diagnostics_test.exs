defmodule Contexla.Platform.Test.DiagnosticsTest do
  use Contexla.Platform.Test.Support.DataCase, async: false

  alias Contexla.Platform.System.Diagnostics

  test "reports ok when database and oban are reachable" do
    result = Diagnostics.check()
    assert result.checks.database == :ok
    assert result.checks.oban == :ok
  end
end

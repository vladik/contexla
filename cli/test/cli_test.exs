defmodule Contexla.Cli.CommandTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Contexla.Cli.Command

  describe "dispatch/1 — help" do
    test "--help prints usage and returns 0" do
      {output, code} = capture_dispatch(["--help"])
      assert code == 0
      assert output =~ "contexla config"
      assert output =~ "contexla upgrade"
    end

    test "-h prints usage and returns 0" do
      {output, code} = capture_dispatch(["-h"])
      assert code == 0
      assert output =~ "contexla config"
    end

    test "help subcommand prints usage and returns 0" do
      {output, code} = capture_dispatch(["help"])
      assert code == 0
      assert output =~ "contexla"
    end

    test "empty argv prints usage and returns 0" do
      {output, code} = capture_dispatch([])
      assert code == 0
      assert output =~ "contexla config"
    end
  end

  describe "dispatch/1 — version" do
    test "--version prints version and returns 0" do
      {output, code} = capture_dispatch(["--version"])
      assert code == 0
      assert output =~ "contexla"
    end

    test "version subcommand prints version and returns 0" do
      {output, code} = capture_dispatch(["version"])
      assert code == 0
      assert output =~ "contexla"
    end
  end

  describe "dispatch/1 — config" do
    test "config prints placeholder and returns 0" do
      {output, code} = capture_dispatch(["config"])
      assert code == 0
      assert output =~ "config"
    end

    test "config --config file prints placeholder and returns 0" do
      {output, code} = capture_dispatch(["config", "--config", "my.env"])
      assert code == 0
      assert output =~ "config"
    end
  end

  describe "dispatch/1 — upgrade" do
    test "upgrade prints placeholder and returns 0" do
      {output, code} = capture_dispatch(["upgrade"])
      assert code == 0
      assert output =~ "upgrade"
    end
  end

  describe "dispatch/1 — unknown command" do
    test "unknown command returns 1" do
      {_, code} = capture_dispatch(["unknowncmd"])
      assert code == 1
    end

    test "unknown command prints the bad command name" do
      {output, _} = capture_dispatch(["badcmd"])
      assert output =~ "badcmd"
    end

    test "unknown command mentions --help" do
      {output, _} = capture_dispatch(["badcmd"])
      assert output =~ "--help"
    end
  end

  describe "help_text/0" do
    test "contains all documented commands" do
      text = Command.help_text()
      assert text =~ "contexla config"
      assert text =~ "contexla upgrade"
      assert text =~ "--help"
      assert text =~ "--version"
    end
  end

  describe "version_string/0" do
    test "contains 'contexla'" do
      assert Command.version_string() =~ "contexla"
    end
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp capture_dispatch(argv) do
    me = self()
    ref = make_ref()

    output =
      capture_io(fn ->
        result = Command.dispatch(argv)
        send(me, {:result, ref, result})
      end)

    receive do
      {:result, ^ref, result} -> {output, result}
    after
      1000 -> raise "capture_dispatch timeout"
    end
  end
end

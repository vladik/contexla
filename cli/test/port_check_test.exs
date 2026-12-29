defmodule Contexla.Cli.PortCheckTest do
  use ExUnit.Case, async: true

  alias Contexla.Cli.PortCheck

  describe "default_port/0" do
    test "returns 4100" do
      assert PortCheck.default_port() == 4100
    end
  end

  describe "check/1 — invalid port" do
    test "returns invalid_port for 0" do
      assert {:error, :invalid_port} = PortCheck.check(0)
    end

    test "returns invalid_port for 65536" do
      assert {:error, :invalid_port} = PortCheck.check(65_536)
    end

    test "returns invalid_port for negative port" do
      assert {:error, :invalid_port} = PortCheck.check(-1)
    end

    test "returns invalid_port for atom" do
      assert {:error, :invalid_port} = PortCheck.check(:http)
    end

    test "returns invalid_port for string" do
      assert {:error, :invalid_port} = PortCheck.check("80")
    end
  end

  describe "check/1 — available port (default :any address)" do
    test "returns :ok for a dynamically allocated free port" do
      port = find_free_port()
      assert :ok = PortCheck.check(port)
    end
  end

  describe "check/2 — explicit IPv4 address" do
    test "returns :ok for a free port on {0, 0, 0, 0}" do
      port = find_free_port()
      assert :ok = PortCheck.check(port, {0, 0, 0, 0})
    end

    test "returns :ok for a free port on {127, 0, 0, 1}" do
      port = find_free_port()
      assert :ok = PortCheck.check(port, {127, 0, 0, 1})
    end
  end

  describe "check/2 — occupied port" do
    test "returns {:error, :in_use} when port is already bound on same address" do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, ip: {0, 0, 0, 0}, active: false])
      {:ok, port} = :inet.port(listener)

      try do
        assert {:error, :in_use} = PortCheck.check(port, {0, 0, 0, 0})
      after
        :gen_tcp.close(listener)
      end
    end
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp find_free_port do
    {:ok, sock} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}, active: false])
    {:ok, port} = :inet.port(sock)
    :gen_tcp.close(sock)
    port
  end
end

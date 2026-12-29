defmodule Contexla.Cli.PortCheck do
  @moduledoc "TCP port availability check via actual socket bind attempt."

  @default_port 4100

  @doc "Default HTTP port for the platform."
  def default_port, do: @default_port

  @doc """
  Check if a TCP port is available on the given address.

  Attempts to bind a listening socket. This is authoritative — it reflects
  actual OS port availability, not an HTTP probe.

  Returns:
    - `:ok` — port is free
    - `{:error, :invalid_port}` — port is out of range 1–65535
    - `{:error, :in_use}` — port is already bound by another process
    - `{:error, {:bind_failed, reason}}` — unexpected socket error
  """
  def check(port, address \\ {127, 0, 0, 1})

  def check(port, _address) when not is_integer(port) or port < 1 or port > 65_535 do
    {:error, :invalid_port}
  end

  def check(port, address) do
    opts = [:binary, ip: address, active: false, reuseaddr: false]

    case :gen_tcp.listen(port, opts) do
      {:ok, socket} ->
        :gen_tcp.close(socket)
        :ok

      {:error, :eaddrinuse} ->
        {:error, :in_use}

      {:error, reason} ->
        {:error, {:bind_failed, reason}}
    end
  end
end

defmodule Contexla.Cli.PortCheck do
  @moduledoc "TCP port availability check via actual socket bind attempt."

  @default_port 4100

  @doc "Default HTTP port for the platform."
  def default_port, do: @default_port

  @doc """
  Check if a TCP port is available on the given address.

  Attempts to bind a listening socket. This is authoritative — it reflects
  actual OS port availability, not an HTTP probe.

  `address` can be:
    - `:any` (default) — try `{0, 0, 0, 0}` (IPv4 any), then `{0,0,0,0,0,0,0,0}` (IPv6 any)
    - an IPv4 tuple, e.g. `{127, 0, 0, 1}` or `{0, 0, 0, 0}`
    - an IPv6 tuple, e.g. `{0, 0, 0, 0, 0, 0, 0, 0}` or `{0, 0, 0, 0, 0, 0, 0, 1}`
    - `{:inet6, addr_tuple}` — force IPv6 socket options

  Returns:
    - `:ok` — port is free
    - `{:error, :invalid_port}` — port is out of range 1–65535
    - `{:error, :in_use}` — port is already bound by another process
    - `{:error, {:bind_failed, reason}}` — unexpected socket error
  """
  def check(port, address \\ :any)

  def check(port, _address) when not is_integer(port) or port < 1 or port > 65_535 do
    {:error, :invalid_port}
  end

  def check(port, :any) do
    case check_bind(port, {0, 0, 0, 0}, []) do
      :ok -> :ok
      {:error, :in_use} = err -> err
      _ -> check_bind(port, {0, 0, 0, 0, 0, 0, 0, 0}, [:inet6])
    end
  end

  def check(port, {:inet6, addr}) when is_tuple(addr) do
    check_bind(port, addr, [:inet6])
  end

  def check(port, addr) when is_tuple(addr) do
    extra = if tuple_size(addr) == 8, do: [:inet6], else: []
    check_bind(port, addr, extra)
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp check_bind(port, addr, extra_opts) do
    opts = [:binary, ip: addr, active: false, reuseaddr: false] ++ extra_opts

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

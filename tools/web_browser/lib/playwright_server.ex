defmodule Contexla.Tools.WebBrowser.PlaywrightServer do
  @moduledoc """
  Manages the external Node.js/Playwright process via Port.

  BEAM starts one Node.js process and communicates over its stdio using
  newline-delimited JSON. The browser (and all its memory) lives entirely
  outside the VM.

  Request:  {"id":<int>, "operation":<string>, "params":{}}
  Response: {"id":<int>, "ok":<result>}  |  {"id":<int>, "error":<string>}
  """
  use GenServer
  require Logger

  @default_timeout 90_000

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec call(String.t(), map(), pos_integer()) :: {:ok, map()} | {:error, term()}
  def call(operation, params, timeout \\ @default_timeout) do
    try do
      GenServer.call(__MODULE__, {:call, operation, params}, timeout)
    catch
      :exit, _ -> {:error, :node_not_running}
    end
  end

  @spec ping() :: :ok | {:error, String.t() | atom()}
  def ping do
    try do
      case GenServer.call(__MODULE__, :ping, 30_000) do
        :ok -> :ok
        {:error, reason} -> {:error, reason}
      end
    catch
      :exit, _ -> {:error, "node process not running"}
    end
  end

  # ── GenServer callbacks ──────────────────────────────────────────────────────

  @impl true
  def init(_opts) do
    {:ok, %{port: nil, pending: %{}, next_id: 0, error: nil, buffer: ""},
     {:continue, :start_node}}
  end

  @impl true
  def handle_continue(:start_node, state) do
    case start_node_process() do
      {:ok, port} ->
        {:noreply, %{state | port: port, error: nil}}

      {:error, reason} ->
        msg = format_start_error(reason)
        Logger.warning("WebBrowser: #{msg}")
        {:noreply, %{state | error: msg}}
    end
  end

  @impl true
  def handle_call(:ping, _from, %{port: nil, error: error} = state) do
    {:reply, {:error, error || "node process not running"}, state}
  end

  def handle_call(:ping, from, state) do
    id = state.next_id
    send_command(state.port, id, "ping", %{})
    {:noreply, %{state | next_id: id + 1, pending: Map.put(state.pending, id, {from, :ping})}}
  end

  def handle_call({:call, _op, _params}, _from, %{port: nil, error: error} = state) do
    {:reply, {:error, error || "node process not running"}, state}
  end

  def handle_call({:call, operation, params}, from, state) do
    id = state.next_id
    send_command(state.port, id, operation, params)
    {:noreply, %{state | next_id: id + 1, pending: Map.put(state.pending, id, {from, :call})}}
  end

  @max_buffer_bytes 50 * 1024 * 1024

  @impl true
  def handle_info({port, {:data, {:noeol, chunk}}}, %{port: port} = state) do
    new_buffer = state.buffer <> chunk

    if byte_size(new_buffer) > @max_buffer_bytes do
      Logger.warning("WebBrowser: response exceeded #{@max_buffer_bytes} bytes, dropping buffer")
      {:noreply, %{state | buffer: ""}}
    else
      {:noreply, %{state | buffer: new_buffer}}
    end
  end

  def handle_info({port, {:data, {:eol, chunk}}}, %{port: port} = state) do
    line = state.buffer <> chunk
    state = process_response(%{state | buffer: ""}, line)
    {:noreply, state}
  end

  def handle_info({port, {:exit_status, code}}, %{port: port} = state) do
    Logger.warning("WebBrowser: Node.js process exited (status #{code}), restarting in 5s")
    fail_all_pending(state.pending, {:error, :node_process_exited})
    Process.send_after(self(), :restart_node, 5_000)

    {:noreply,
     %{
       state
       | port: nil,
         pending: %{},
         buffer: "",
         error: "node process exited with status #{code}"
     }}
  end

  def handle_info({port, :closed}, %{port: port} = state) do
    Logger.warning("WebBrowser: Node.js process closed, restarting in 5s")
    fail_all_pending(state.pending, {:error, :node_process_closed})
    Process.send_after(self(), :restart_node, 5_000)

    {:noreply,
     %{state | port: nil, pending: %{}, buffer: "", error: "node process closed unexpectedly"}}
  end

  def handle_info(:restart_node, state) do
    case start_node_process() do
      {:ok, port} ->
        Logger.info("WebBrowser: Node.js process restarted")
        {:noreply, %{state | port: port, error: nil}}

      {:error, reason} ->
        msg = format_start_error(reason)
        Logger.warning("WebBrowser: restart failed — #{msg}, retrying in 30s")
        Process.send_after(self(), :restart_node, 30_000)
        {:noreply, %{state | error: msg}}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # ── Internal ─────────────────────────────────────────────────────────────────

  defp start_node_process do
    with {:ok, node} <- find_executable("node"),
         {:ok, script} <- find_script() do
      port =
        Port.open({:spawn_executable, node}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          :hide,
          {:line, 20_000_000},
          {:args, [script]}
        ])

      {:ok, port}
    end
  end

  defp find_executable(name) do
    case System.find_executable(name) do
      nil -> {:error, {:not_found, name}}
      path -> {:ok, path}
    end
  end

  defp find_script do
    script = Path.join(:code.priv_dir(:web_browser), "playwright_server.js")

    if File.exists?(script),
      do: {:ok, script},
      else: {:error, {:script_not_found, script}}
  end

  defp format_start_error({:not_found, name}),
    do: "#{name} executable not found — install Node.js"

  defp format_start_error({:script_not_found, p}), do: "playwright_server.js not found at #{p}"

  defp send_command(port, id, operation, params) do
    msg = Jason.encode!(%{id: id, operation: operation, params: params}) <> "\n"
    Port.command(port, msg)
  end

  defp process_response(state, line) do
    with {:ok, %{"id" => id} = response} <- Jason.decode(line) do
      cond do
        # Launch error from Node before it exits (id -2)
        id == -2 ->
          error = Map.get(response, "error", "browser launch failed")
          Logger.warning("WebBrowser: #{error}")
          %{state | error: error}

        # Ready signal (id -1) — Node launched successfully
        id == -1 ->
          %{state | error: nil}

        # Normal request/response
        true ->
          case Map.pop(state.pending, id) do
            {nil, _} ->
              state

            {{from, :ping}, pending} ->
              result = if Map.has_key?(response, "ok"), do: :ok, else: {:error, response["error"]}
              GenServer.reply(from, result)
              %{state | pending: pending}

            {{from, :call}, pending} ->
              result =
                case response do
                  %{"ok" => ok} -> {:ok, ok}
                  %{"error" => err} -> {:error, err}
                end

              GenServer.reply(from, result)
              %{state | pending: pending}
          end
      end
    else
      _ ->
        Logger.debug("WebBrowser Node stderr: #{String.slice(line, 0, 200)}")
        state
    end
  end

  defp fail_all_pending(pending, reason) do
    Enum.each(pending, fn {_id, {from, _type}} -> GenServer.reply(from, reason) end)
  end
end

defmodule Contexla.Tools.WebBrowser.PlaywrightServer do
  @moduledoc "Manages a shared Playwright browser instance. Restarts on crash."
  use GenServer
  require Logger

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec browser() :: term() | nil
  def browser, do: GenServer.call(__MODULE__, :browser)

  @impl true
  def init(_opts) do
    {:ok, %{browser: nil}, {:continue, :launch}}
  end

  @impl true
  def handle_continue(:launch, state) do
    case launch_browser() do
      {:ok, browser} ->
        Logger.info("WebBrowser: Playwright browser launched")
        {:noreply, %{state | browser: browser}}

      {:error, reason} ->
        Logger.error("WebBrowser: failed to launch browser: #{inspect(reason)}")
        {:stop, {:browser_launch_failed, reason}, state}
    end
  end

  @impl true
  def handle_call(:browser, _from, state) do
    {:reply, state.browser, state}
  end

  @impl true
  def terminate(_reason, %{browser: browser}) when not is_nil(browser) do
    try do
      Playwright.Browser.close(browser)
    rescue
      _ -> :ok
    end

    :ok
  end

  def terminate(_reason, _state), do: :ok

  defp launch_browser do
    {:ok, _playwright, browser} = Playwright.launch(:chromium, %{headless: true})
    {:ok, browser}
  rescue
    e -> {:error, e}
  end
end

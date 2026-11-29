defmodule Contexla.Tools.WebBrowser.BrowserPool do
  @moduledoc """
  Provides browser contexts for Oban jobs.

  Each context is isolated (cookies, storage, auth). Contexts are created
  fresh per job and closed when done. The shared browser instance is managed
  by PlaywrightServer; this module is stateless.
  """

  alias Contexla.Tools.WebBrowser.PlaywrightServer

  @spec ping() :: :ok | {:error, :browser_not_ready}
  def ping do
    case PlaywrightServer.browser() do
      nil -> {:error, :browser_not_ready}
      _browser -> :ok
    end
  end

  @spec new_context(map()) :: {:ok, term()} | {:error, term()}
  def new_context(opts \\ %{}) do
    browser = PlaywrightServer.browser()
    Playwright.Browser.new_context(browser, opts)
  end

  @doc "Creates a context, navigates to url, yields page to fun, then closes context."
  @spec with_page(String.t(), map(), (term() -> term())) :: term()
  def with_page(url, opts, fun) when is_function(fun, 1) do
    with {:ok, context} <- new_context(Map.get(opts, :context_opts, %{})),
         {:ok, page} <- Playwright.BrowserContext.new_page(context),
         :ok <- apply_auth(page, opts),
         {:ok, _response} <- Playwright.Page.goto(page, url, %{wait_until: "networkidle"}) do
      result = fun.(page)
      Playwright.BrowserContext.close(context)
      result
    end
  end

  defp apply_auth(_page, %{connection: nil}), do: :ok
  defp apply_auth(_page, opts) when not is_map_key(opts, :connection), do: :ok

  defp apply_auth(page, %{
         connection: %{credentials: %{"auth_type" => "bearer", "token" => token}}
       }) do
    Playwright.Page.set_extra_http_headers(page, %{"authorization" => "Bearer #{token}"})
  end

  defp apply_auth(page, %{
         connection: %{
           credentials: %{"auth_type" => "basic", "username" => u, "password" => p}
         }
       }) do
    encoded = Base.encode64("#{u}:#{p}")
    Playwright.Page.set_extra_http_headers(page, %{"authorization" => "Basic #{encoded}"})
  end

  defp apply_auth(_page, _opts), do: :ok
end

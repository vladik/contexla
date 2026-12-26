defmodule Contexla.Tools.WebCrawler.Package do
  @behaviour Contexla.Tools.Sdk.Tool
  use Contexla.Tools.Sdk.ToolManifest

  alias Contexla.Tools.WebCrawler.Crawler

  @impl true
  def execute(%{"operation" => "crawl"} = input, _opts) do
    Crawler.run(input)
  end

  def execute(input, _opts), do: {:error, {:missing_operation_key, input}}

  @impl true
  def health_check do
    case :inet.gethostbyname(~c"localhost") do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, "Network check failed: #{inspect(reason)}"}
    end
  end
end

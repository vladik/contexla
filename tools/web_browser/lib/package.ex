defmodule Contexla.Tools.WebBrowser.Package do
  @moduledoc "Web browser tool. Routes to the appropriate operation module by operation name."
  @behaviour Contexla.Tools.Sdk.Tool
  use Contexla.Tools.Sdk.ToolManifest

  alias Contexla.Tools.WebBrowser.{PlaywrightServer, Operations}

  @impl true
  def execute(%{"operation" => op} = input, opts) do
    params = Map.drop(input, ["operation"])
    dispatch(op, params, opts)
  end

  def execute(input, _opts), do: {:error, {:missing_operation_key, input}}

  @impl true
  def health_check, do: PlaywrightServer.ping()

  defp dispatch("screenshot", p, o), do: Operations.Screenshot.run(p, o)
  defp dispatch("pdf", p, o), do: Operations.Pdf.run(p, o)
  defp dispatch("accessibility", p, o), do: Operations.Accessibility.run(p, o)
  defp dispatch("html", p, o), do: Operations.Html.run(p, o)
  defp dispatch("scrape", p, o), do: Operations.Scrape.run(p, o)
  defp dispatch("markdown", p, o), do: Operations.Markdown.run(p, o)
  defp dispatch("inspect_links", p, o), do: Operations.InspectLinks.run(p, o)
  defp dispatch("inspect_metadata", p, o), do: Operations.InspectMetadata.run(p, o)
  defp dispatch("console_errors", p, o), do: Operations.ConsoleErrors.run(p, o)
  defp dispatch("network_requests", p, o), do: Operations.NetworkRequests.run(p, o)
  defp dispatch("execute_script", p, o), do: Operations.ExecuteScript.run(p, o)
  defp dispatch(op, _p, _o), do: {:error, {:unknown_operation, op}}
end

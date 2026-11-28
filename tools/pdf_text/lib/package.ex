defmodule Contexla.Tools.PdfText.Package do
  @moduledoc "PDF text extraction tool. Extracts plain text from a PDF document at a given URL."
  @behaviour Contexla.Tools.Sdk.Tool
  use Contexla.Tools.Sdk.ToolManifest

  alias Contexla.Tools.PdfText.Client

  @impl true
  def execute(input, _opts), do: Client.call(input)
end

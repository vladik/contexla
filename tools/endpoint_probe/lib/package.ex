defmodule Contexla.Tools.EndpointProbe.Package do
  @moduledoc """
  Endpoint Probe tool. Routes to the appropriate protocol module by operation name.

  ## Operations

  - `http_check`          — HTTP/HTTPS request with redirect tracking and origin-aware auth
  - `inspect_certificate` — TLS certificate details via Erlang :ssl
  - `resolve_dns`         — DNS record resolution via :inet_res
  - `check_domain_expiry` — Domain expiry and registrar via RDAP

  Each protocol is a self-contained module under protocols/. Adding a new protocol
  (e.g. tcp_check, udp_check) requires only a new file in that folder and an entry
  in dispatch/3 — the manifest declares the new operation name.
  """

  @behaviour Contexla.Tools.Sdk.Tool
  use Contexla.Tools.Sdk.ToolManifest

  alias Contexla.Tools.EndpointProbe.Protocols

  @impl true
  def execute(%{"operation" => op} = input, opts) do
    params = Map.drop(input, ["operation"])
    dispatch(op, params, opts)
  end

  def execute(input, _opts), do: {:error, {:missing_operation_key, input}}

  @impl true
  def health_check do
    case :inet.gethostbyname(~c"localhost") do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, "DNS check failed: #{inspect(reason)}"}
    end
  end

  defp dispatch("http_check", params, _opts), do: Protocols.Http.run(params)
  defp dispatch("inspect_certificate", params, _opts), do: Protocols.Certificate.run(params)
  defp dispatch("resolve_dns", params, _opts), do: Protocols.Dns.run(params)
  defp dispatch("check_domain_expiry", params, _opts), do: Protocols.Domain.run(params)
  defp dispatch(op, _params, _opts), do: {:error, {:unknown_operation, op}}
end

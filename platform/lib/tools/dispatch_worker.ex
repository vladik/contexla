defmodule Contexla.Platform.Tools.DispatchWorker do
  @moduledoc """
  Worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.

  Before calling execute, the worker performs path-specific credential injection:
  any `identity_profile_id` reference in the invocation input is verified for
  instance authorization, the target origin is checked against the profile's
  `authorized_origins`, and the authentication secret is resolved via
  `Secrets.resolve_for_use/3`. Resolved values exist only in memory.

  Invocations containing legacy `$secret:` credential references in their input
  are rejected immediately (they cannot be executed under the current security
  model) rather than resolved or retried.
  """

  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  require Logger

  alias Contexla.Platform.{AuditLog, Browsing, BundleRegistry, Secrets, Tools}
  alias Contexla.Platform.Browsing.Services, as: BrowsingServices

  @impl true
  def perform(%Job{
        args: %{"invocation_id" => inv_id, "tool_id" => tool_id} = args,
        attempt: attempt,
        max_attempts: max_attempts,
        queue: job_queue
      }) do
    instance_id = Map.get(args, "instance_id")

    with {:ok, inv} <- Tools.fetch_by_id(inv_id),
         {:ok, definition} <- BundleRegistry.fetch_tool(tool_id),
         {:ok, inv} <-
           Tools.mark_running(inv,
             worker_node: to_string(node()),
             location_tag: extract_location_tag(job_queue, definition.queue_name)
           ),
         {:ok, execution_input} <-
           inject_approved_credentials(inv.input, inv.application_instance_id) do
      result =
        try do
          case definition.entry_module.execute(execution_input, []) do
            {:ok, output} when is_map(output) -> {:ok, output}
            {:ok, _} -> {:error, :invalid_tool_result}
            {:error, _} = error -> error
            other -> {:error, {:unexpected_result, other}}
          end
        rescue
          e -> {:error, {:tool_exception, Exception.message(e)}}
        catch
          kind, reason -> {:error, {kind, reason}}
        end

      case {result, attempt >= max_attempts} do
        {{:ok, _} = ok, _} ->
          Tools.complete(inv_id, ok)
          :ok

        {{:error, _} = error, true} ->
          Tools.complete(inv_id, error)
          error

        {{:error, _} = error, false} ->
          # Reset to pending so the next Oban attempt can claim it; invocation
          # stays :running otherwise and mark_running_if_pending discards the retry.
          Tools.reset_for_retry(inv_id)
          error
      end
    else
      {:error, :not_found} ->
        {:error, :invocation_not_found}

      {:error, :not_pending} ->
        # Invocation was already completed or expired by QueueTimeoutSweeper before
        # this worker could start it. Discard so Oban does not retry.
        {:discard, :invocation_not_pending}

      {:error, :incompatible_invocation_format} ->
        Logger.warning(
          "DispatchWorker: invocation #{inv_id} contains legacy $secret: refs — rejecting"
        )

        AuditLog.record_system(%{
          action: "credential.access.rejected",
          resource_type: "tool_invocation",
          resource_id: inv_id,
          metadata: %{
            "tool_id" => tool_id,
            "reason" => "incompatible_invocation_format"
          },
          application_instance_id: instance_id
        })

        Tools.complete(
          inv_id,
          {:error,
           %{
             "reason" => "incompatible_invocation_format",
             "detail" => "Re-submit — legacy credential references are no longer supported."
           }}
        )

        {:discard, :incompatible_invocation_format}

      {:error, {:credential_error, ref, reason}} ->
        Logger.warning(
          "DispatchWorker: credential resolution failed for #{inspect(ref)}: #{reason}"
        )

        AuditLog.record_system(%{
          action: "credential.access.unauthorized",
          resource_type: "credential",
          resource_id: ref,
          metadata: %{
            "tool_id" => tool_id,
            "invocation_id" => inv_id,
            "reason" => to_string(reason)
          },
          application_instance_id: instance_id
        })

        Tools.complete(
          inv_id,
          {:error,
           %{
             "reason" => "credential_resolution_failed",
             "ref" => ref,
             "detail" => to_string(reason)
           }}
        )

        {:discard, :credential_resolution_failed}

      error ->
        error
    end
  end

  # Strips the base queue prefix from the job queue name to recover the location tag.
  # e.g. job_queue="endpoint_probe_toronto", base_queue=:endpoint_probe → "toronto"
  # When the job ran on the unrestricted base queue, falls back to the single configured
  # node location (if exactly one is set) so the invocation's location_tag is populated.
  defp extract_location_tag(job_queue, base_queue_name) do
    prefix = to_string(base_queue_name) <> "_"

    if String.starts_with?(job_queue, prefix) do
      String.replace_leading(job_queue, prefix, "")
    else
      case BundleRegistry.this_node_locations() do
        [single] -> single
        _ -> nil
      end
    end
  end

  # Injects approved, path-specific credentials from known descriptors.
  # Rejects any input containing legacy $secret: refs.
  defp inject_approved_credentials(input, instance_id) do
    if has_legacy_refs?(input) do
      {:error, :incompatible_invocation_format}
    else
      resolve_identity_credentials(input, instance_id)
    end
  end

  defp has_legacy_refs?(value) when is_binary(value),
    do: String.contains?(value, "$secret:")

  defp has_legacy_refs?(value) when is_map(value),
    do: Enum.any?(value, fn {_, v} -> has_legacy_refs?(v) end)

  defp has_legacy_refs?(value) when is_list(value),
    do: Enum.any?(value, &has_legacy_refs?/1)

  defp has_legacy_refs?(_), do: false

  defp resolve_identity_credentials(input, instance_id) do
    case Map.get(input, "identity_profile_id") do
      nil ->
        {:ok, input}

      profile_id ->
        with :ok <- verify_browsing_identity_access(profile_id, instance_id),
             :ok <- verify_target_origin(input, profile_id),
             {:ok, payload, _version} <-
               Secrets.resolve_for_use("browsing_identity", profile_id, "authentication") do
          auth = build_browsing_auth(payload)

          {:ok,
           input
           |> Map.delete("identity_profile_id")
           |> Map.merge(auth)}
        else
          {:error, :not_found} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", :not_found}}

          {:error, :disabled} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", :disabled}}

          {:error, :expired} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", :expired}}

          {:error, :unauthorized} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", :unauthorized}}

          {:error, :unauthorized_origin} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", :unauthorized_origin}}

          {:error, reason} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", reason}}
        end
    end
  end

  defp verify_browsing_identity_access(profile_id, instance_id) do
    case BrowsingServices.get_identity_profile(instance_id, profile_id) do
      {:ok, _} -> :ok
      {:error, :not_found} -> {:error, :not_found}
      {:error, :unauthorized} -> {:error, :unauthorized}
      {:error, _} -> {:error, :not_found}
    end
  end

  defp verify_target_origin(input, profile_id) do
    url = Map.get(input, "url")

    if is_nil(url) do
      :ok
    else
      case Browsing.get_identity_profile(profile_id) do
        {:ok, profile} ->
          authorized_origins = get_in(profile.config || %{}, ["authorized_origins"]) || []

          if Enum.empty?(authorized_origins) or origin_matches?(url, authorized_origins) do
            :ok
          else
            {:error, :unauthorized_origin}
          end

        {:error, _} ->
          :ok
      end
    end
  end

  defp origin_matches?(url, authorized_origins) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host} when not is_nil(scheme) and not is_nil(host) ->
        origin = "#{scheme}://#{host}"

        Enum.any?(authorized_origins, fn ao ->
          ao == origin or String.starts_with?(ao, origin <> ":")
        end)

      _ ->
        false
    end
  end

  defp build_browsing_auth(%{"auth_mode" => "bearer", "token" => token}) when is_binary(token),
    do: %{"auth" => %{"type" => "bearer", "token" => token}}

  defp build_browsing_auth(%{"auth_mode" => "basic", "username" => u, "password" => p})
       when is_binary(p),
       do: %{"auth" => %{"type" => "basic", "username" => u || "", "password" => p}}

  defp build_browsing_auth(_), do: %{}
end

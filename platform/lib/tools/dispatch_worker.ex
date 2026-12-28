defmodule Contexla.Platform.Tools.DispatchWorker do
  @moduledoc """
  Worker that executes a registered tool on behalf of a requesting application.

  Jobs are inserted into the tool's configured queue so concurrency limits in
  `tool.json` are respected. The worker fetches the tool's entry module from
  the registry at runtime — no compile-time dependency on any tool package.

  Before calling execute, the worker performs path-specific credential injection
  restricted to the web-browser tool: `identity_profile_id` in the invocation
  input is verified for instance authorization, the target origin is checked
  against the profile's `authorized_origins`, and the authentication secret is
  resolved via `Secrets.resolve_for_use/3`. `authorized_origins` is always
  derived from the authorized profile — never from the invocation input.
  Resolved values exist only in memory.

  Authenticated profiles (auth_mode bearer or basic) require at least one
  `authorized_origins` entry. Execution is denied when the list is empty to
  prevent credentials being forwarded to arbitrary destinations.

  Direct `auth` field submissions in the browsing tool input are rejected.
  Authentication must be configured via an identity profile; agents cannot
  supply credentials inline.

  Invocations containing legacy `$secret:` credential references in their input
  are rejected immediately (they cannot be executed under the current security
  model) rather than resolved or retried.
  """

  use Contexla.Platform.Execution.Worker, queue: :default, max_attempts: 3

  require Logger

  alias Contexla.Platform.{AuditLog, Browsing, BundleRegistry, Tools}
  alias Contexla.Platform.Browsing.Services, as: BrowsingServices

  @web_browser_tool_id "com.contexla.tool.web-browser"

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
           inject_approved_credentials(inv.input, inv.application_instance_id, tool_id) do
      result =
        try do
          case definition.entry_module.execute(execution_input, []) do
            {:ok, output} when is_map(output) -> {:ok, output}
            {:ok, output, files} when is_map(output) and is_list(files) -> {:ok, output, files}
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
        {{:ok, _output} = ok, _} ->
          case Tools.complete(inv_id, ok) do
            {:ok, _} -> :ok
            {:error, :not_found} -> {:discard, :invocation_not_found}
            {:error, reason} -> {:error, reason}
          end

        {{:ok, _output, _files} = ok_files, false} ->
          case Tools.complete(inv_id, ok_files) do
            {:ok, _} ->
              :ok

            {:error, :not_running} ->
              :ok

            {:error, :not_found} ->
              {:discard, :invocation_not_found}

            {:error, :completion_failed} ->
              # Files uploaded but DB write failed; reset to pending so the next
              # Oban attempt can re-enter mark_running_if_pending and retry cleanly.
              Tools.reset_for_retry(inv_id)
              {:error, :completion_failed}

            {:error, reason} ->
              {:error, reason}
          end

        {{:ok, _output, _files} = ok_files, true} ->
          case Tools.complete(inv_id, ok_files) do
            {:ok, _} ->
              :ok

            {:error, :not_running} ->
              :ok

            {:error, :not_found} ->
              {:discard, :invocation_not_found}

            {:error, :completion_failed} ->
              # Terminal attempt — cannot retry; mark failed so the invocation is not stuck :running.
              Tools.complete(inv_id, {:error, %{"reason" => "completion_failed"}})
              :ok

            {:error, reason} ->
              {:error, reason}
          end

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

      {:error, {:credential_error, ref, {:incompatible_payload, detail}}} ->
        Logger.warning("DispatchWorker: incompatible auth payload for #{inspect(ref)}: #{detail}")

        AuditLog.record_system(%{
          action: "credential.access.rejected",
          resource_type: "tool_invocation",
          resource_id: inv_id,
          metadata: %{"tool_id" => tool_id, "ref" => ref, "reason" => "incompatible_payload"},
          application_instance_id: instance_id
        })

        Tools.complete(
          inv_id,
          {:error, %{"reason" => "incompatible_auth_payload", "detail" => detail}}
        )

        {:discard, :incompatible_auth_payload}

      {:error, {:credential_error, ref, :url_required_for_origin_check}} ->
        Logger.warning(
          "DispatchWorker: origin check required but no URL in input for #{inspect(ref)}"
        )

        Tools.complete(inv_id, {:error, %{"reason" => "url_required_for_origin_check"}})
        {:discard, :url_required_for_origin_check}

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
  # Rejects legacy $secret: refs and direct auth field submissions for the browsing tool.
  defp inject_approved_credentials(input, instance_id, tool_id) do
    cond do
      has_legacy_refs?(input) ->
        {:error, :incompatible_invocation_format}

      # Agents must not submit auth directly for the web-browser tool — authentication
      # must be configured via an identity profile and injected by the platform.
      tool_id == @web_browser_tool_id and Map.has_key?(input, "auth") ->
        {:error, {:credential_error, "direct_auth_input", :unauthorized_input_field}}

      true ->
        resolve_identity_credentials(input, instance_id, tool_id)
    end
  end

  defp has_legacy_refs?(value) when is_binary(value),
    do: String.contains?(value, "$secret:")

  defp has_legacy_refs?(value) when is_map(value),
    do: Enum.any?(value, fn {_, v} -> has_legacy_refs?(v) end)

  defp has_legacy_refs?(value) when is_list(value),
    do: Enum.any?(value, &has_legacy_refs?/1)

  defp has_legacy_refs?(_), do: false

  # Credential injection is restricted to the web-browser tool. Any other tool
  # that receives identity_profile_id in its input has that field stripped and a
  # warning is logged — credentials are never injected into non-browsing tools.
  defp resolve_identity_credentials(input, _instance_id, tool_id)
       when tool_id != @web_browser_tool_id do
    case Map.get(input, "identity_profile_id") do
      nil ->
        {:ok, input}

      _ ->
        Logger.warning(
          "DispatchWorker: #{tool_id} submitted identity_profile_id — not a browsing tool, stripped"
        )

        {:ok, Map.delete(input, "identity_profile_id")}
    end
  end

  defp resolve_identity_credentials(input, instance_id, _tool_id) do
    case Map.get(input, "identity_profile_id") do
      nil ->
        {:ok, input}

      profile_id ->
        # Wrap profile resolution errors in credential_error so they reach the right
        # handler in perform/1 instead of being misidentified as :invocation_not_found.
        case load_authorized_profile(profile_id, instance_id) do
          {:error, reason} ->
            {:error, {:credential_error, "identity_profile:#{profile_id}", reason}}

          {:ok, profile} ->
            auth_mode = get_in(profile.config || %{}, ["auth_mode"])
            authorized_origins = get_in(profile.config || %{}, ["authorized_origins"]) || []

            # authorized_origins comes exclusively from the authorized profile,
            # not from the invocation input — prevents bypass via input mutation.
            base_input =
              input
              |> Map.delete("identity_profile_id")
              |> Map.delete("authorized_origins")
              |> then(fn i ->
                if Enum.empty?(authorized_origins),
                  do: i,
                  else: Map.put(i, "authorized_origins", authorized_origins)
              end)

            if auth_mode in [nil, "none"] do
              # Anonymous/visitor profile — no credentials needed
              {:ok, base_input}
            else
              with :ok <- require_authorized_origins(profile_id, authorized_origins),
                   :ok <- verify_target_origin(base_input, authorized_origins),
                   {:ok, payload, _version} <- Browsing.resolve_identity_auth(profile_id),
                   :ok <- validate_auth_payload(payload) do
                {:ok, Map.merge(base_input, build_browsing_auth(payload))}
              else
                {:error, :not_found} ->
                  {:error,
                   {:credential_error, "identity_profile:#{profile_id}", :secret_not_assigned}}

                {:error, reason} ->
                  {:error, {:credential_error, "identity_profile:#{profile_id}", reason}}
              end
            end
        end
    end
  end

  # Verifies the instance is authorized to use the identity profile by going through
  # the Browsing Services authorization layer, then loads the full profile struct.
  defp load_authorized_profile(profile_id, instance_id) do
    case BrowsingServices.get_identity_profile(instance_id, profile_id) do
      {:ok, _map} ->
        # Services returns a plain map (SDK projection); load the full struct for config access.
        Browsing.get_identity_profile(profile_id)

      {:error, :not_found} ->
        {:error, :not_found}

      {:error, :unauthorized} ->
        {:error, :unauthorized}

      {:error, _} ->
        {:error, :not_found}
    end
  end

  # Requires at least one authorized_origin for authenticated profiles. Allowing any
  # destination with credentials attached is an SSRF / credential-forwarding risk.
  # Anonymous profiles skip this check entirely (they never reach here).
  # Returns a plain {:error, atom} — the caller's with-else block wraps it in
  # {:credential_error, ...} so this must NOT be pre-wrapped.
  defp require_authorized_origins(_profile_id, origins) when is_list(origins) and origins != [],
    do: :ok

  defp require_authorized_origins(_profile_id, _origins),
    do: {:error, :missing_authorized_origins}

  # Verifies the tool's target URL falls within the profile's authorized_origins.
  # Uses origins derived from the profile (already in base_input after stripping input origins).
  defp verify_target_origin(input, authorized_origins) do
    url = Map.get(input, "url")

    cond do
      Enum.empty?(authorized_origins) ->
        # No origin restriction configured — allow any target
        :ok

      is_nil(url) or url == "" ->
        # Origins are configured but no URL to verify against — deny
        {:error, :url_required_for_origin_check}

      true ->
        if origin_matches?(url, authorized_origins),
          do: :ok,
          else: {:error, :unauthorized_origin}
    end
  end

  # Port-aware origin comparison. URI.parse fills in default ports for known
  # schemes (443 for https, 80 for http), so https://example.com/page (port 443)
  # correctly matches an admin-configured origin of https://example.com:443.
  defp origin_matches?(url, authorized_origins) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host, port: port}
      when not is_nil(scheme) and not is_nil(host) ->
        Enum.any?(authorized_origins, fn ao ->
          ao_uri = URI.parse(ao)
          ao_uri.scheme == scheme and ao_uri.host == host and ao_uri.port == port
        end)

      _ ->
        false
    end
  end

  defp validate_auth_payload(%{"auth_mode" => "bearer", "token" => token})
       when is_binary(token) and token != "",
       do: :ok

  # Both username and password are required for basic auth. Accepting a payload without
  # username would cause build_browsing_auth/1 to return an empty map (no auth injected),
  # silently downgrading the execution to anonymous.
  defp validate_auth_payload(%{
         "auth_mode" => "basic",
         "username" => username,
         "password" => password
       })
       when is_binary(username) and username != "" and is_binary(password) and password != "",
       do: :ok

  defp validate_auth_payload(payload) do
    {:error,
     {:incompatible_payload,
      "expected auth_mode bearer or basic with required fields, got: #{inspect(Map.take(payload, ["auth_mode"]))}"}}
  end

  defp build_browsing_auth(%{"auth_mode" => "bearer", "token" => token}) when is_binary(token),
    do: %{"auth" => %{"type" => "bearer", "token" => token}}

  defp build_browsing_auth(%{"auth_mode" => "basic", "username" => u, "password" => p})
       when is_binary(p),
       do: %{"auth" => %{"type" => "basic", "username" => u || "", "password" => p}}

  defp build_browsing_auth(_), do: %{}
end

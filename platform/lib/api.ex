defmodule Contexla.Platform.Api do
  @moduledoc """
  Public HTTP API for external systems integrating with Contexla.

  Provides authenticated read access to platform resources so external
  systems can retrieve results after receiving an outbound webhook event.

  ## Authentication

  All requests require an `Authorization: Bearer ctx_<token>` header.
  Tokens are created via `Identity.ApiTokens` and scoped to either the full
  platform or a specific Application Instance.

  ## Endpoints

  - `GET /api/runs/:id` — fetch an Operation Run result by ID
  - `GET /api/instances` — list Application Instances visible to the token
  - `GET /api/instances/:id/runs` — list recent runs for an instance

  ## Token scopes

  - `platform` — can read all instances and their runs
  - `instance` — restricted to the token's assigned instance
  """

  alias Contexla.Platform.Identity.{ApiToken, ApiTokens}

  defdelegate create_token(name, opts \\ []), to: ApiTokens, as: :create
  def list_tokens, do: ApiTokens.list_for_scope("platform")
  defdelegate revoke_token(id), to: ApiTokens, as: :delete
  defdelegate authenticate_token(raw_token), to: ApiTokens, as: :verify

  @doc "Fetches an Operation Run by ID, enforcing token scope."
  def fetch_run(%ApiToken{} = _token, _run_id) do
    # TODO: implement — query Operations.Run directly (no UserContext),
    # enforce instance scope if token.scope == "instance"
    {:error, :not_implemented}
  end

  @doc "Lists Application Instances visible to the token."
  def list_instances(%ApiToken{} = _token) do
    # TODO: implement — return all instances for platform scope,
    # single instance for instance scope
    {:error, :not_implemented}
  end

  @doc "Lists recent Operation Runs for an instance, enforcing token scope."
  def list_runs(%ApiToken{} = _token, _instance_id, _opts \\ []) do
    # TODO: implement — enforce scope, paginate
    {:error, :not_implemented}
  end
end

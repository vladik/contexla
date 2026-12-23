defmodule Contexla.Platform.Api do
  @moduledoc """
  Public HTTP API for external systems integrating with Contexla.

  Provides authenticated read access to platform resources so external
  systems can retrieve results after receiving an outbound webhook event.

  ## Authentication

  All requests require an `Authorization: Bearer ctx_<token>` header.
  Tokens are created via `Api.Tokens` and scoped to either the full
  platform or a specific Application Instance.

  ## Endpoints

  - `GET /api/runs/:id` — fetch an Operation Run result by ID
  - `GET /api/instances` — list Application Instances visible to the token
  - `GET /api/instances/:id/runs` — list recent runs for an instance

  ## Token scopes

  - `platform` — can read all instances and their runs
  - `instance` — restricted to the token's assigned instance
  """

  alias Contexla.Platform.Api.{Token, Tokens}

  defdelegate create_token(name, opts \\ []), to: Tokens, as: :create
  defdelegate list_tokens(), to: Tokens, as: :list_all
  defdelegate revoke_token(id), to: Tokens, as: :revoke
  defdelegate authenticate_token(raw_token), to: Tokens, as: :authenticate

  @doc "Fetches an Operation Run by ID, enforcing token scope."
  def fetch_run(%Token{} = _token, _run_id) do
    # TODO: implement — query Operations.Run directly (no UserContext),
    # enforce instance scope if token.scope == "instance"
    {:error, :not_implemented}
  end

  @doc "Lists Application Instances visible to the token."
  def list_instances(%Token{} = _token) do
    # TODO: implement — return all instances for platform scope,
    # single instance for instance scope
    {:error, :not_implemented}
  end

  @doc "Lists recent Operation Runs for an instance, enforcing token scope."
  def list_runs(%Token{} = _token, _instance_id, _opts \\ []) do
    # TODO: implement — enforce scope, paginate
    {:error, :not_implemented}
  end
end

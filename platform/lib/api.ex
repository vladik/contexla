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

  alias Contexla.Platform.Identity.ApiTokens

  defdelegate create_token(name, opts \\ []), to: ApiTokens, as: :create
  def list_tokens, do: ApiTokens.list_for_scope("platform")
  defdelegate revoke_token(id), to: ApiTokens, as: :delete
  defdelegate authenticate_token(raw_token), to: ApiTokens, as: :verify
end

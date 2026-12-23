defmodule Contexla.Platform.Api do
  @moduledoc """
  Public HTTP API for external systems integrating with Contexla.

  Provides authenticated read access to platform resources so external
  systems can retrieve results after receiving an outbound webhook event.

  ## Planned endpoints

  - `GET /api/runs/:id` — fetch an Operation Run result by ID
  - `GET /api/instances` — list Application Instances visible to the token
  - `GET /api/instances/:id/runs` — list recent runs for an instance

  ## Authentication

  API tokens are scoped per-instance or platform-wide. Token management
  is handled by `Api.Tokens`.

  ## Not yet implemented

  This domain is a placeholder. See `lib/api/` for future modules.
  """
end

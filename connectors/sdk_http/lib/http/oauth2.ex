defmodule Contexla.Connectors.Sdk.Http.OAuth2 do
  @moduledoc """
  Behaviour for connectors that authenticate via OAuth2 Authorization Code flow.

  Implement alongside `Contexla.Connectors.Sdk.Connector`. The platform uses
  `oauth2_config/0` to build the authorization URL, exchange the code for tokens,
  and refresh tokens automatically before each request. Tokens are stored encrypted
  in `connection.credentials`; connector authors do not handle token storage directly.

      defmodule MyConnector.Package do
        @behaviour Contexla.Connectors.Sdk.Connector
        @behaviour Contexla.Connectors.Sdk.Http.OAuth2
        use Contexla.Connectors.Sdk.ConnectorManifest

        @impl Contexla.Connectors.Sdk.Http.OAuth2
        def oauth2_config do
          %{
            authorization_url: "https://provider.com/oauth/authorize",
            token_url: "https://provider.com/oauth/token",
            scope: "read write",
            extra_params: %{}
          }
        end
      end

  ## Settings fields

  Use `Contexla.Connectors.Sdk.Http.Fields.oauth2_credentials/0` in
  `settings_fields/0` to render the client ID, client secret, and Authorize
  button in the connection form.
  """

  @typedoc """
  OAuth2 provider configuration returned by `oauth2_config/0`.

  - `authorization_url` — provider's authorization endpoint
  - `token_url` — provider's token exchange endpoint
  - `scope` — space-separated OAuth2 scopes to request
  - `extra_params` — additional query parameters merged into the authorization URL;
    use for provider-specific requirements such as `%{"access_type" => "offline"}` for Google
  """
  @type config :: %{
          authorization_url: String.t(),
          token_url: String.t(),
          scope: String.t(),
          extra_params: map()
        }

  @doc "Returns the OAuth2 provider configuration for this connector."
  @callback oauth2_config() :: config()
end

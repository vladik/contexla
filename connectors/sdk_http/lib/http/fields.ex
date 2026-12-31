defmodule Contexla.Connectors.Sdk.Http.Fields do
  @moduledoc """
  Reusable form field declarations for HTTP-based connector connection forms.

  ## Usage

      alias Contexla.Connectors.Sdk.Http.Fields, as: Settings

      @impl true
      def settings_fields do
        Settings.endpoint() ++ Settings.http_auth()
      end

  ## Available groups

  - `endpoint/0` — Base URL — section `:connection`
  - `http_auth/0` — Auth type selector + all five HTTP credential sets — section `:authentication`
  - `bearer_token/0` — Bearer token only — section `:authentication`
  - `basic_auth/0` — Username + password only — section `:authentication`
  - `signing_secret/0` — HMAC-SHA256 signing secret + replay window — section `:authentication`
  - `oauth2_credentials/0` — Client ID, client secret, and OAuth2 authorize button — section `:authentication`

  Every field includes `section:`, `store:`, `required:`, `hint:`, and `placeholder:`
  so connector authors don't need to set any of these manually.
  """

  @doc "Default request headers — Connection section, optional. Merged into every outbound request."
  def default_headers do
    [
      %{
        key: :default_headers,
        label: "Default headers",
        type: :key_value_list,
        secret: false,
        store: :settings,
        section: :connection,
        required: false,
        hint:
          "Headers added to every outbound request. Use for static API keys, versioning headers, or vendor-required metadata.",
        placeholder: nil,
        options: nil,
        show_when: nil
      }
    ]
  end

  @doc "Base URL field — Connection section, required."
  def endpoint do
    [
      %{
        key: :endpoint,
        label: "Base URL",
        type: :url,
        secret: false,
        store: :settings,
        section: :connection,
        required: true,
        hint: "Full URL including protocol. All requests will be sent relative to this address.",
        placeholder: "https://api.example.com/v2",
        options: nil,
        show_when: nil
      }
    ]
  end

  @doc """
  Auth type selector plus credential fields for all five HTTP auth methods:
  none, bearer token, basic auth, API key via header, API key via query param.

  Combine with `endpoint/0` for a complete HTTP connection form:

      Settings.endpoint() ++ Settings.http_auth()
  """
  def http_auth do
    [
      %{
        key: :auth_type,
        label: "Authentication",
        type: :select,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: nil,
        placeholder: nil,
        options: [
          {"None", "none"},
          {"Bearer token", "bearer"},
          {"Basic auth", "basic"},
          {"API key — header", "api_key_header"},
          {"API key — query param", "api_key_query"}
        ],
        show_when: nil
      },
      %{
        key: :token,
        label: "Token",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: "Bearer token sent in the Authorization header. Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "bearer"}
      },
      %{
        key: :username,
        label: "Username",
        type: :text,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "basic"}
      },
      %{
        key: :password,
        label: "Password",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "basic"}
      },
      %{
        key: :header_name,
        label: "Header name",
        type: :text,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: "HTTP header the API key will be sent in.",
        placeholder: "X-API-Key",
        options: nil,
        show_when: {:auth_type, "api_key_header"}
      },
      %{
        key: :header_value,
        label: "Header value",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: "API key value. Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "api_key_header"}
      },
      %{
        key: :param_name,
        label: "Parameter name",
        type: :text,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: "Query parameter the API key will be sent as.",
        placeholder: "api_key",
        options: nil,
        show_when: {:auth_type, "api_key_query"}
      },
      %{
        key: :param_value,
        label: "Parameter value",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: "API key value. Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "api_key_query"}
      }
    ]
  end

  @doc "Bearer token credential field without an auth type selector — Authentication section."
  def bearer_token do
    [
      %{
        key: :token,
        label: "Token",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: "Bearer token sent in the Authorization header. Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: nil
      }
    ]
  end

  @doc "Basic auth username and password fields — Authentication section."
  def basic_auth do
    [
      %{
        key: :username,
        label: "Username",
        type: :text,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: nil
      },
      %{
        key: :password,
        label: "Password",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: nil
      }
    ]
  end

  @doc """
  OAuth2 Authorization Code flow credentials: client ID, client secret, and
  the platform-managed authorize button.

  Combine with `endpoint/0` for a connector that also needs a base URL:

      Settings.endpoint() ++ Settings.oauth2_credentials()

  The `:oauth2_status` field (type `:oauth2`) renders as an "Authorize" button.
  The platform stores `access_token`, `refresh_token`, and `token_expires_at` in
  `connection.credentials` automatically.
  """
  def oauth2_credentials do
    [
      %{
        key: :oauth2_client_id,
        label: "Client ID",
        type: :text,
        secret: false,
        store: :settings,
        section: :authentication,
        required: true,
        hint: "OAuth2 application client ID from your provider's developer console.",
        placeholder: nil,
        options: nil,
        show_when: nil
      },
      %{
        key: :oauth2_client_secret,
        label: "Client secret",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: "OAuth2 application client secret. Stored encrypted.",
        placeholder: nil,
        options: nil,
        show_when: nil
      },
      %{
        key: :oauth2_status,
        label: "Authorization",
        type: :oauth2,
        secret: false,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: "Authorize access so the platform can read data on your behalf.",
        placeholder: nil,
        options: nil,
        show_when: nil
      }
    ]
  end

  @doc """
  HMAC-SHA256 signing secret plus optional replay window for inbound webhooks.

  Two fields are returned:
  - `signing_secret` — the HMAC secret; leave blank to skip signature verification
  - `replay_window_seconds` — reject requests whose timestamp header is older than
    this many seconds (default 300 when a signing secret is set); set to 0 to disable
  """
  def signing_secret do
    [
      %{
        key: :signing_secret,
        label: "Signing secret",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: false,
        hint:
          "HMAC-SHA256 secret for verifying request signatures. Leave blank to accept all requests without verification.",
        placeholder: nil,
        options: nil,
        show_when: nil
      },
      %{
        key: :replay_window_seconds,
        label: "Replay window (seconds)",
        type: :number,
        secret: false,
        store: :settings,
        section: :authentication,
        required: false,
        hint:
          "Reject requests with a timestamp older than this many seconds. Only checked when the sender includes a timestamp header. Leave blank for the default (300 s), or set 0 to disable.",
        placeholder: "300",
        options: nil,
        show_when: nil
      }
    ]
  end
end

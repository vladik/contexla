import Config

parse_packages = fn value ->
  value
  |> String.split(";", trim: true)
  |> Enum.map(fn registration ->
    case String.split(registration, "|", parts: 2) do
      [ebin, entry_module] -> %{ebin: Path.expand(ebin), entry_module: entry_module}
      _ -> raise "invalid package registration: #{registration}"
    end
  end)
end

if value = System.get_env("CONTEXLA_APPLICATION_PACKAGES") do
  config :contexla, application_packages: parse_packages.(value)
end

node_role =
  case System.get_env("CONTEXLA_NODE_ROLE", "all") do
    "web" -> :web
    "worker" -> :worker
    _ -> :all
  end

config :contexla, node_role: node_role

topology =
  case System.get_env("CONTEXLA_TOPOLOGY", "standalone") do
    "distributed" -> :distributed
    _ -> :standalone
  end

config :contexla, topology: topology

if key = System.get_env("CONTEXLA_MCP_API_KEY") do
  config :contexla, mcp_api_key: key
end

if endpoint = System.get_env("CONTEXLA_ARTIFACTS_ENDPOINT") do
  config :contexla, :artifacts_storage,
    endpoint: endpoint,
    bucket: System.get_env("CONTEXLA_ARTIFACTS_BUCKET", "contexla-artifacts"),
    region: System.get_env("CONTEXLA_ARTIFACTS_REGION", "us-east-1"),
    access_key_id: System.get_env("CONTEXLA_ARTIFACTS_ACCESS_KEY_ID"),
    secret_access_key: System.get_env("CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY")
end

if value = System.get_env("CONTEXLA_CONNECTOR_PACKAGES") do
  config :contexla, connector_packages: parse_packages.(value)
end

if value = System.get_env("CONTEXLA_TOOL_PACKAGES") do
  config :contexla, tool_packages: parse_packages.(value)
end

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/contexla start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :contexla, Contexla.Platform.Web.Endpoint, server: true
end

config :contexla, Contexla.Platform.Web.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4100"))]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :contexla, Contexla.Platform.Web.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/contexla_web/router\.ex$"E,
        ~r"lib/contexla_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  # CONTEXLA_CLI=1 is set by the contexla.bat overlay wrapper when running CLI
  # commands (config, upgrade, --help, --version) before the platform has been
  # configured. In CLI mode we supply placeholder values so the application can
  # start; the CLI manages its own infrastructure connections and never uses the
  # platform Repo or web endpoint.
  cli_mode = System.get_env("CONTEXLA_CLI") == "1"

  if key = System.get_env("CONTEXLA_ENCRYPTION_KEY") do
    config :contexla, :encryption_key, key
  end

  database_url =
    System.get_env("DATABASE_URL") ||
      if cli_mode do
        "ecto://cli:cli@127.0.0.1:5432/contexla_cli_placeholder"
      else
        raise """
        environment variable DATABASE_URL is missing.
        For example: ecto://USER:PASS@HOST/DATABASE
        """
      end

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :contexla, Contexla.Platform.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      if cli_mode do
        # Dummy value — CLI never uses the web endpoint or cookie signing.
        String.duplicate("x", 64)
      else
        raise """
        environment variable SECRET_KEY_BASE is missing.
        You can generate one by calling: mix phx.gen.secret
        """
      end

  host = System.get_env("PHX_HOST") || "example.com"

  config :contexla, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :contexla, Contexla.Platform.Web.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :contexla, Contexla.Platform.Web.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :contexla, Contexla.Platform.Web.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.
end

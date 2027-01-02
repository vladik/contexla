defmodule Contexla.Applications.Sdk.Application do
  @moduledoc """
  Behaviour implemented by a trusted Contexla Application package.

  `definition/0` and `available_operations/0` are automatically implemented
  when you add `use Contexla.Applications.Sdk.Manifest` to your Package module.
  Only implement them manually if you are not using the manifest macro.

  ## migrate_install/1

  Implement this optional callback to run database migrations when the
  application is installed or upgraded by the platform. The platform calls
  it with the host repo module during install.

  Standard pattern — create an isolated Postgres schema, then run Ecto
  migrations scoped to that schema:

      @impl true
      def migrate_install(repo) do
        Ecto.Adapters.SQL.query!(repo, "CREATE SCHEMA IF NOT EXISTS my_app", [])

        migrations_path =
          :my_otp_app
          |> :code.priv_dir()
          |> to_string()
          |> Path.join("repo/migrations")

        Ecto.Migrator.run(repo, migrations_path, :up,
          all: true,
          prefix: "my_app",
          log: false
        )

        :ok
      rescue
        _error -> {:error, :migration_failed}
      end

  Use a schema name that matches the `databaseSchema` field in
  `application.json` so the platform can scope queries correctly.
  """

  alias Contexla.Applications.Sdk.{Definition, Instance, Notification, Operation}

  @callback definition() :: Definition.t()
  @callback validate_instance_config(map()) :: {:ok, map()} | {:error, term()}
  @callback available_operations() :: [Operation.t()]

  @callback migrate_install(module()) :: :ok | {:error, term()}

  @doc """
  Executes a named operation for the given instance.

  Implement this callback to handle platform-dispatched operations (commands,
  queries, and jobs declared in `application.json`). Most applications implement
  this in their Package module.
  """
  @callback execute_operation(String.t(), Instance.t(), map()) ::
              {:ok, term()}
              | {:ok, term(), keyword()}
              | {:error, term()}
              | {:download, binary(), keyword()}

  @doc "Resolves a declared notification resource in this Instance and authorizes the requested use."
  @callback notification_source(Instance.t(), Notification.source(), Notification.action()) ::
              {:ok, map()} | {:error, term()}

  @optional_callbacks migrate_install: 1, execute_operation: 3, notification_source: 3
end

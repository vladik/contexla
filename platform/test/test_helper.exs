ExUnit.start(exclude: [:s3])

if Process.whereis(Contexla.Platform.Repo) do
  # Run website_health schema migrations once before the sandbox goes manual.
  # DDL (CREATE SCHEMA / CREATE TABLE) is committed immediately outside the
  # per-test transaction, so it persists for the entire test run.
  if Code.ensure_loaded?(Contexla.Applications.WebsiteHealth.Package) do
    Contexla.Applications.WebsiteHealth.Package.migrate_install(Contexla.Platform.Repo)
  end

  Ecto.Adapters.SQL.Sandbox.mode(Contexla.Platform.Repo, :manual)
end

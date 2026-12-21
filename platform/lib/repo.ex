defmodule Contexla.Platform.Repo do
  use Ecto.Repo,
    otp_app: :contexla,
    adapter: Ecto.Adapters.Postgres

  # Wraps transaction/1 and flattens the double-wrapped {:ok, {:ok, result}}.
  def transact(fun) do
    case transaction(fun) do
      {:ok, {:ok, result}} -> {:ok, result}
      {:ok, {:error, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  def all_by(schema, conditions) do
    all(from s in schema, where: ^conditions)
  end
end

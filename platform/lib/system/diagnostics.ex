defmodule Contexla.Platform.System.Diagnostics do
  @moduledoc "Bounded operational checks shared by health endpoints and release tooling."

  alias Contexla.Platform.Repo
  alias Contexla.Platform.Artifacts.Storage, as: ArtifactStorage

  @type result :: %{status: :ok | :error, checks: %{atom() => :ok | :error | :unconfigured}}

  @spec check() :: result()
  def check do
    checks = %{
      database: database(),
      oban: oban(),
      package_registry: process(Contexla.Platform.BundleRegistry.Store),
      artifact_storage: artifact_storage()
    }

    status =
      if Enum.all?(checks, fn {_name, result} -> result in [:ok, :unconfigured] end),
        do: :ok,
        else: :error

    %{status: status, checks: checks}
  end

  defp database do
    case Ecto.Adapters.SQL.query(Repo, "SELECT 1", []) do
      {:ok, _result} -> :ok
      {:error, _reason} -> :error
    end
  rescue
    _error -> :error
  catch
    _kind, _reason -> :error
  end

  defp oban do
    _config = Oban.config(Oban)
    :ok
  rescue
    _error -> :error
  catch
    :exit, _reason -> :error
  end

  defp process(name) do
    case Process.whereis(name) do
      pid when is_pid(pid) -> :ok
      nil -> :error
    end
  end

  defp artifact_storage do
    if ArtifactStorage.configured?() do
      case ArtifactStorage.check_health() do
        :ok -> :ok
        {:error, _} -> :error
      end
    else
      :unconfigured
    end
  end
end

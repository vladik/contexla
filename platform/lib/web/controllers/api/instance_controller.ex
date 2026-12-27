defmodule Contexla.Platform.Web.Api.InstanceController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Applications.{Instance, Instances}
  alias Contexla.Platform.Operations.Runs

  def index(conn, _params) do
    token = conn.assigns.api_token

    instances =
      case token.scope do
        "platform" ->
          Instances.list_all_unscoped()

        "instance" ->
          case Instances.get(token.instance_id) do
            nil -> []
            inst -> [inst]
          end
      end

    json(conn, Enum.map(instances, &serialize_instance/1))
  end

  def runs(conn, %{"id" => instance_id} = params) do
    token = conn.assigns.api_token

    if token.scope == "instance" and instance_id != token.instance_id do
      conn |> put_status(403) |> json(%{error: "forbidden"})
    else
      limit = min(params["limit"] |> parse_int(20), 100)
      visible_ids = MapSet.new([instance_id])
      {runs, has_more} = Runs.list_recent(visible_ids, instance_id: instance_id, limit: limit)
      json(conn, %{runs: Enum.map(runs, &serialize_run/1), has_more: has_more})
    end
  end

  defp serialize_instance(%Instance{} = inst) do
    %{
      id: inst.id,
      application_id: inst.application_id,
      name: inst.name,
      description: inst.description,
      status: inst.status
    }
  end

  defp serialize_run(run) do
    %{
      id: run.id,
      instance_id: run.application_instance_id,
      operation_id: run.operation_id,
      status: run.status,
      started_at: run.started_at,
      completed_at: run.completed_at
    }
  end

  defp parse_int(nil, default), do: default

  defp parse_int(val, default) when is_binary(val) do
    case Integer.parse(val) do
      {n, ""} when n > 0 -> n
      _ -> default
    end
  end

  defp parse_int(val, _) when is_integer(val) and val > 0, do: val
  defp parse_int(_, default), do: default
end

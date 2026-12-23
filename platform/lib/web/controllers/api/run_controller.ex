defmodule Contexla.Platform.Web.Api.RunController do
  use Contexla.Platform.Web, :controller

  alias Contexla.Platform.Operations.{Run, Runs}

  def show(conn, %{"id" => id}) do
    token = conn.assigns.api_token

    case Runs.get_by_id(id) do
      nil ->
        conn |> put_status(404) |> json(%{error: "not found"})

      %Run{} = run ->
        if token.scope == "instance" and run.application_instance_id != token.instance_id do
          conn |> put_status(404) |> json(%{error: "not found"})
        else
          json(conn, serialize_run(run))
        end
    end
  end

  defp serialize_run(%Run{} = run) do
    %{
      id: run.id,
      instance_id: run.application_instance_id,
      application_id: run.application_id,
      operation_id: run.operation_id,
      status: run.status,
      input: run.input,
      output: run.output,
      error: run.error,
      started_at: run.started_at,
      completed_at: run.completed_at
    }
  end
end

defmodule Contexla.Applications.ContentIntegrityMonitor.Test.PackageTest do
  use ExUnit.Case, async: true

  test "declares a valid independent Application definition" do
    definition = Contexla.Applications.ContentIntegrityMonitor.Package.definition()

    assert definition.id == "com.contexla.application.content-integrity-monitor"
    assert definition.database_schema == "contexla_integrity"
    assert :ok = Contexla.Applications.Sdk.Definition.validate(definition)

    assert Enum.map(definition.operations, & &1.id) == [
             "integrity.demo_setup",
             "integrity.run",
             "integrity.issue.acknowledge",
             "integrity.issue.resolve",
             "integrity.get_status"
           ]
  end

  test "declares a status query with no filters and at most one Run" do
    definition = Contexla.Applications.ContentIntegrityMonitor.Package.definition()
    status = Enum.find(definition.operations, &(&1.id == "integrity.get_status"))

    assert %{type: :query, requires_approval: false} = status

    assert status.input_schema == %{
             "type" => "object",
             "additionalProperties" => false,
             "properties" => %{}
           }

    assert get_in(status.output_schema, ["properties", "last_run", "type"]) == ["object", "null"]
  end
end

defmodule Contexla.Applications.ContentFeeder.Test.PackageTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.ContentFeeder.Package

  test "declares a valid independent Application definition" do
    definition = Package.definition()

    assert definition.id == "com.contexla.application.content-feeder"
    assert definition.database_schema == "content_feeder"
    assert :ok = Contexla.Applications.Sdk.Definition.validate(definition)
  end

  test "declares all expected operations" do
    definition = Package.definition()
    ids = Enum.map(definition.operations, & &1.id) |> Enum.sort()

    assert ids == [
             "feeder.entry.approve",
             "feeder.entry.reject",
             "feeder.feed.fetch",
             "feeder.feed.pause",
             "feeder.feed.preview",
             "feeder.feed.receive",
             "feeder.feed.resume",
             "feeder.get_status",
             "feeder.schedule.check"
           ]
  end

  test "declares all expected surfaces" do
    definition = Package.definition()
    surface_ids = Enum.map(definition.surfaces, & &1.id) |> Enum.sort()

    assert surface_ids == [:feeds, :index, :new, :runs, :settings]
  end

  test "declares a stored status query while preview remains a command" do
    operations = Package.definition().operations
    status = Enum.find(operations, &(&1.id == "feeder.get_status"))
    preview = Enum.find(operations, &(&1.id == "feeder.feed.preview"))

    assert %{type: :query, requires_approval: false} = status

    assert status.input_schema == %{
             "type" => "object",
             "additionalProperties" => false,
             "properties" => %{}
           }

    assert get_in(status.output_schema, ["properties", "recent_runs", "maxItems"]) == 5
    assert %{type: :command} = preview
  end

  test "validates valid instance config" do
    assert {:ok, _} = Package.validate_instance_config(%{"purpose" => "Feed news into Sitecore"})
  end

  test "rejects empty purpose" do
    assert {:error, _} = Package.validate_instance_config(%{"purpose" => ""})
    assert {:error, _} = Package.validate_instance_config(%{})
  end
end

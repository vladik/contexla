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
      "feeder.schedule.check",
      "feeder.source.fetch",
      "feeder.source.pause",
      "feeder.source.preview",
      "feeder.source.receive",
      "feeder.source.resume"
    ]
  end

  test "declares all expected surfaces" do
    definition = Package.definition()
    surface_ids = Enum.map(definition.surfaces, & &1.id) |> Enum.sort()

    assert surface_ids == [:index, :new, :settings, :sources]
  end

  test "validates valid instance config" do
    assert {:ok, _} = Package.validate_instance_config(%{"purpose" => "Feed news into Sitecore"})
  end

  test "rejects empty purpose" do
    assert {:error, _} = Package.validate_instance_config(%{"purpose" => ""})
    assert {:error, _} = Package.validate_instance_config(%{})
  end
end

defmodule Contexla.Applications.Sdk.Test.ViewDefinitionTest do
  use ExUnit.Case

  alias Contexla.Applications.Sdk.{Definition, Manifest, ViewDefinition}
  alias Contexla.Applications.Sdk.Surface
  alias Contexla.Applications.Sdk.Validator, as: ApplicationSDK

  defmodule StubViewModule do
    def settings_data(_instance_id, _config), do: {:ok, %{}}
    def validate_config(_instance_id, _config, _access_mode), do: {:ok, %{}}
    def settings(_assigns), do: nil
    def load_data(_instance_id, _config, _access_mode), do: {:ok, %{}}
    def render(_assigns), do: nil
  end

  defmodule StubViewModuleMissingCallbacks do
    def settings_data(_instance_id, _config), do: {:ok, %{}}
    def validate_config(_instance_id, _config, _access_mode), do: {:ok, %{}}
    def settings(_assigns), do: nil
  end

  @base_surfaces [
    %Surface{id: :new, path: "new", module: __MODULE__, role: :new},
    %Surface{id: :home, path: "home", module: __MODULE__, role: :instance, default: true},
    %Surface{
      id: :settings,
      path: "settings",
      module: __MODULE__,
      role: :instance,
      kind: :settings
    }
  ]

  defmodule ValidAppWithViews do
    @behaviour Contexla.Applications.Sdk.Application

    @view %ViewDefinition{
      id: "status_page",
      label: "Status Page",
      description: "Show website status.",
      module: Contexla.Applications.Sdk.Test.ViewDefinitionTest.StubViewModule,
      allow_public: true
    }

    @impl true
    def definition do
      %Definition{
        id: "com.contexla.test.views",
        name: "Views Test",
        icon: "hero-beaker",
        version: "1.0.0",
        otp_application: :views_test,
        entry_module: __MODULE__,
        surfaces: [
          %Surface{id: :new, path: "new", module: __MODULE__, role: :new},
          %Surface{id: :home, path: "home", module: __MODULE__, role: :instance, default: true},
          %Surface{
            id: :settings,
            path: "settings",
            module: __MODULE__,
            role: :instance,
            kind: :settings
          }
        ],
        views: [@view]
      }
    end

    @impl true
    def validate_instance_config(config), do: {:ok, config}

    @impl true
    def available_operations, do: []
  end

  defmodule AppWithBadView do
    @behaviour Contexla.Applications.Sdk.Application

    @view %ViewDefinition{
      id: "dashboard",
      label: "Dashboard",
      module: Contexla.Applications.Sdk.Test.ViewDefinitionTest.StubViewModuleMissingCallbacks,
      allow_public: false
    }

    @impl true
    def definition do
      %Definition{
        id: "com.contexla.test.badview",
        name: "Bad View Test",
        icon: "hero-beaker",
        version: "1.0.0",
        otp_application: :bad_view_test,
        entry_module: __MODULE__,
        surfaces: [
          %Surface{id: :new, path: "new", module: __MODULE__, role: :new},
          %Surface{id: :home, path: "home", module: __MODULE__, role: :instance, default: true},
          %Surface{
            id: :settings,
            path: "settings",
            module: __MODULE__,
            role: :instance,
            kind: :settings
          }
        ],
        views: [@view]
      }
    end

    @impl true
    def validate_instance_config(config), do: {:ok, config}

    @impl true
    def available_operations, do: []
  end

  test "validate/1 returns :ok for a valid view definition" do
    view = %ViewDefinition{
      id: "status_page",
      label: "Status Page",
      module: __MODULE__,
      description: "Public status.",
      allow_public: true
    }

    assert :ok = ViewDefinition.validate(view)
  end

  test "validate/1 returns error when id is blank" do
    view = %ViewDefinition{id: "  ", label: "Status Page", module: __MODULE__}
    assert {:error, {:invalid_view_definition, _}} = ViewDefinition.validate(view)
  end

  test "validate/1 returns error when label is blank" do
    view = %ViewDefinition{id: "status_page", label: "", module: __MODULE__}
    assert {:error, {:invalid_view_definition, _}} = ViewDefinition.validate(view)
  end

  test "validate/1 returns error when module is not an atom" do
    view = %ViewDefinition{id: "status_page", label: "Status", module: "NotAnAtom"}
    assert {:error, {:invalid_view_definition, _}} = ViewDefinition.validate(view)
  end

  test "Definition.validate/1 returns error when view definitions have duplicate IDs" do
    view = %ViewDefinition{id: "status_page", label: "Status Page", module: __MODULE__}

    definition = %Definition{
      id: "com.contexla.test.dup",
      name: "Dup",
      icon: "hero-beaker",
      version: "1.0.0",
      otp_application: :dup_test,
      entry_module: __MODULE__,
      surfaces: @base_surfaces,
      views: [view, view]
    }

    assert {:error, :duplicate_view_definition_id} = Definition.validate(definition)
  end

  test "Manifest.to_definition/2 parses views from manifest" do
    manifest = %{
      "applicationId" => "com.test.manifest",
      "name" => "Manifest Test",
      "icon" => "hero-beaker",
      "version" => "1.0.0",
      "otpApplication" => "manifest_test",
      "surfaces" => [
        %{"id" => "new", "path" => "new", "module" => "Kernel", "role" => "new"},
        %{
          "id" => "home",
          "path" => "home",
          "module" => "Kernel",
          "role" => "instance",
          "default" => true
        },
        %{
          "id" => "settings",
          "path" => "settings",
          "module" => "Kernel",
          "role" => "instance",
          "kind" => "settings"
        }
      ],
      "views" => [
        %{
          "id" => "status_page",
          "label" => "Status Page",
          "description" => "Show status.",
          "module" => "Kernel",
          "allowPublic" => true
        }
      ]
    }

    definition = Manifest.to_definition(manifest, __MODULE__)
    assert [view] = definition.views
    assert view.id == "status_page"
    assert view.label == "Status Page"
    assert view.description == "Show status."
    assert view.module == Kernel
    assert view.allow_public == true
  end

  test "Validator.validate_module/1 accepts an application whose views implement all required callbacks" do
    assert {:ok, definition} = ApplicationSDK.validate_module(ValidAppWithViews)
    assert [%ViewDefinition{id: "status_page"}] = definition.views
  end

  test "Validator.validate_module/1 rejects when a view module is missing required callbacks" do
    assert {:error, {:view_missing_callbacks, "dashboard", missing}} =
             ApplicationSDK.validate_module(AppWithBadView)

    assert {:load_data, 3} in missing
    assert {:render, 1} in missing
  end
end

defmodule Contexla.Platform.Test.Support.PackageFixtures.TestApplication do
  @behaviour Contexla.Applications.Sdk.Application

  alias Contexla.Applications.Sdk.{Definition, Operation, Surface, ViewDefinition}

  @operations [
    %Operation{
      id: "test.echo",
      name: "Echo",
      type: :command,
      input_schema: %{
        "type" => "object",
        "required" => ["message"],
        "additionalProperties" => false,
        "properties" => %{"message" => %{"type" => "string"}}
      }
    },
    %Operation{
      id: "test.approved",
      name: "Approved command",
      type: :command,
      requires_approval: true
    },
    %Operation{id: "test.download", name: "Download", type: :query},
    %Operation{id: "test.failure", name: "Failure", type: :command}
  ]

  @impl true
  def notification_source(%{id: id}, %{type: "test.resource", id: id}, _action) do
    {:ok,
     %{
       "event_types" => %{"test.completed" => "ordinary", "test.check" => "routine"},
       "conditions" => true,
       "reminders" => true,
       "freshness" => "lifecycle"
     }}
  end

  def notification_source(_instance, _source, _action), do: {:error, :source_not_found}

  @impl true
  def definition do
    %Definition{
      id: "com.contexla.test.application",
      name: "Test Application",
      icon: "hero-beaker",
      version: "1.0.0",
      otp_application: :contexla,
      entry_module: __MODULE__,
      config_schema: %{},
      operations: available_operations(),
      surfaces: [
        %Surface{
          id: :new,
          path: "new",
          module: Contexla.Platform.Test.Support.PackageFixtures.TestNewSurfaceLive,
          role: :new,
          label: "New test"
        },
        %Surface{
          id: :overview,
          path: "overview",
          module: Contexla.Platform.Test.Support.PackageFixtures.TestSurfaceLive,
          role: :instance,
          default: true,
          label: "Test overview"
        },
        %Surface{
          id: :settings,
          path: "configuration",
          module: Contexla.Platform.Test.Support.PackageFixtures.TestSettingsSurfaceLive,
          role: :instance,
          kind: :settings,
          label: "Test settings"
        }
      ],
      views: [
        %ViewDefinition{
          id: "test_view",
          label: "Test View",
          module: Contexla.Platform.Test.Support.PackageFixtures.TestViewModule,
          description: "A test view.",
          allow_public: true
        },
        %ViewDefinition{
          id: "test_authenticated_view",
          label: "Test Authenticated View",
          module: Contexla.Platform.Test.Support.PackageFixtures.TestViewModule,
          description: "An authenticated-only test view.",
          allow_public: false
        }
      ]
    }
  end

  @impl true
  def validate_instance_config(config) when is_map(config), do: {:ok, config}
  def validate_instance_config(_config), do: {:error, :invalid_config}

  @impl true
  def available_operations, do: @operations

  @impl true
  def execute_operation("test.echo", _instance, %{"message" => message}) do
    {:ok, %{"echo" => message}}
  end

  def execute_operation("test.approved", _instance, _input) do
    {:ok, %{"approved" => true}}
  end

  def execute_operation("test.download", _instance, _input) do
    {:download, "downloaded", filename: "test.txt", content_type: "text/plain"}
  end

  def execute_operation("test.failure", _instance, _input), do: {:error, :expected_failure}
end

defmodule Contexla.Platform.Test.Support.PackageFixtures.TestSettingsSurfaceLive do
  use Phoenix.LiveView

  @impl true
  def mount(_params, %{"instance" => instance}, socket) do
    {:ok, Phoenix.Component.assign(socket, :instance, instance)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="test-settings-surface">{@instance["name"]}</div>
    """
  end
end

defmodule Contexla.Platform.Test.Support.PackageFixtures.TestNewSurfaceLive do
  use Phoenix.LiveView

  @impl true
  def mount(_params, session, socket) do
    {:ok, Phoenix.Component.assign(socket, :application_id, session["application_id"])}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="test-new-application-surface">{@application_id}</div>
    """
  end
end

defmodule Contexla.Platform.Test.Support.PackageFixtures.TestSurfaceLive do
  use Phoenix.LiveView

  @impl true
  def mount(_params, %{"instance" => instance, "surface_params" => surface_params}, socket) do
    {:ok,
     socket
     |> Phoenix.Component.assign(:instance, instance)
     |> Phoenix.Component.assign(:surface_params, surface_params)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="test-application-surface" data-run-id={@surface_params["run_id"]}>
      {@instance["name"]}
    </div>
    """
  end
end

# Test connector with show_when conditional credential fields.
# Used by credential_secrets_test.exs to verify that required_credential_fields
# filters fields by show_when before checking for missing values.
defmodule Contexla.Platform.Test.Support.PackageFixtures.TestShowWhenConnector do
  @behaviour Contexla.Connectors.Sdk.Connector

  @impl true
  def connector_key, do: "test_show_when"

  @impl true
  def connector_version, do: "1.0.0"

  @impl true
  def label, do: "Test ShowWhen Connector"

  def __manifest__ do
    %{
      "connectorId" => "com.contexla.test.show_when_connector",
      "connectorKey" => "test_show_when",
      "name" => "Test ShowWhen Connector",
      "version" => "1.0.0",
      "otpApplication" => "contexla",
      "capabilities" => ["read"]
    }
  end

  @impl true
  def capabilities, do: [:read]

  @impl true
  def settings_fields do
    [
      %{
        key: :auth_type,
        label: "Auth type",
        type: :select,
        secret: false,
        store: :settings,
        section: :authentication,
        required: false,
        hint: nil,
        placeholder: nil,
        options: [{"Bearer token", "bearer"}, {"API key", "api_key"}],
        show_when: nil
      },
      %{
        key: :token,
        label: "Bearer token",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "bearer"}
      },
      %{
        key: :api_key,
        label: "API key",
        type: :password,
        secret: true,
        store: :credentials,
        section: :authentication,
        required: true,
        hint: nil,
        placeholder: nil,
        options: nil,
        show_when: {:auth_type, "api_key"}
      }
    ]
  end

  @impl true
  def read(_params, _state) do
    {:ok,
     %{
       data: %{},
       raw: "",
       checksum: nil,
       excerpt: nil,
       media_type: nil,
       fetched_at: DateTime.utc_now()
     }}
  end
end

# Minimal connector for inbound webhook filter regression tests.
# Implements validate_webhook/2 (always accepts) so Gateway.receive_webhook/2
# returns :ok for connections using this connector_key.
defmodule Contexla.Platform.Test.Support.PackageFixtures.TestWebhookConnector do
  @behaviour Contexla.Connectors.Sdk.Connector

  @impl true
  def connector_key, do: "test_webhook"

  @impl true
  def connector_version, do: "1.0.0"

  @impl true
  def label, do: "Test Webhook Connector"

  def __manifest__ do
    %{
      "connectorId" => "com.contexla.test.webhook_connector",
      "connectorKey" => "test_webhook",
      "name" => "Test Webhook Connector",
      "version" => "1.0.0",
      "otpApplication" => "contexla",
      "capabilities" => ["receive"]
    }
  end

  @impl true
  def capabilities, do: [:receive]

  @impl true
  def settings_fields, do: []

  def validate_webhook(_connection, _request), do: :ok
end

defmodule Contexla.Platform.Test.Support.PackageFixtures.TestViewModule do
  use Phoenix.Component

  def settings_data(_instance_id, _config), do: {:ok, %{}}

  def validate_config(_instance_id, config, _access_mode) when is_map(config),
    do: {:ok, config}

  def validate_config(_instance_id, _config, _access_mode),
    do: {:error, :invalid_config}

  def settings(assigns) do
    ~H"""
    <div id="test-view-settings">Test view settings</div>
    """
  end

  def load_data(_instance_id, config, _access_mode) when is_map(config),
    do: {:ok, %{loaded: true, config: config}}

  def load_data(_instance_id, _config, _access_mode),
    do: {:error, :invalid_config}

  def render(assigns) do
    ~H"""
    <div id="test-view-render">
      Test view rendered. Loaded: {inspect(@data[:loaded])}.
    </div>
    """
  end
end

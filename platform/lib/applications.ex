defmodule Contexla.Platform.Applications do
  @moduledoc """
  Platform services for installed Applications and their configured Instances.

  Bundled package definitions remain code-authoritative. This context persists
  only configured Instances and pins the Application version used to create
  them.
  """

  alias Contexla.Platform.Identity.{User, UserContext}
  alias Contexla.Platform.Applications.{Instance, Instances, InstanceConnections}
  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.System

  @doc "Returns definitions for Applications installed in this release."
  def list_installed_applications(%UserContext{user: %User{}}) do
    BundleRegistry.applications()
  end

  @doc "Lists all Application Instances."
  def list_instances(%UserContext{user: %User{}}) do
    Instances.list_all_unscoped()
  end

  @doc "Lists generic Instance navigation entries with their Application icons."
  def list_navigation_instances(%UserContext{} = ctx) do
    icons = Map.new(BundleRegistry.applications(), &{&1.id, &1.icon})

    ctx
    |> list_instances()
    |> Enum.map(fn instance ->
      %{
        id: instance.id,
        name: instance.name,
        description: instance.description,
        application_id: instance.application_id,
        icon: instance.icon || Map.get(icons, instance.application_id, "hero-cube"),
        settings_path: settings_path(instance.application_id)
      }
    end)
  end

  @doc "Gets an Application Instance, raising if not found or incompatible."
  def get_instance!(%UserContext{user: %User{}}, id) do
    instance = Instances.get!(id)

    case ensure_compatible(instance) do
      {:ok, compatible} ->
        compatible

      {:error, reason} ->
        raise ArgumentError, "incompatible Application Instance: #{inspect(reason)}"
    end
  end

  @doc "Fetches an Application Instance without raising; returns error if not found."
  def fetch_instance(%UserContext{user: %User{}} = ctx, id) do
    with {:ok, instance} <- fetch_stored_instance(ctx, id) do
      ensure_compatible(instance)
    end
  end

  @doc "Fetches the stored Instance without reconciling its version."
  def fetch_stored_instance(%UserContext{user: %User{}}, id) when is_binary(id) do
    case Instances.get(id) do
      nil -> {:error, :instance_not_found}
      instance -> {:ok, instance}
    end
  end

  def fetch_stored_instance(%UserContext{user: %User{}}, nil), do: {:error, :instance_not_found}

  @doc "Lists all Application Instances without access gating — for system/admin use only."
  def list_instances_unscoped, do: Instances.list_all_unscoped()

  @doc "Fetches an Application Instance by ID without access gating — for system use only."
  def fetch_instance_by_id(id) do
    case Instances.get(id) do
      nil -> {:error, :instance_not_found}
      instance -> ensure_compatible(instance)
    end
  end

  @doc """
  Checks that the Application for this Instance is installed. If the stored
  version differs from the installed version, the instance row is updated to
  match so it won't re-trigger the mismatch on the next access.
  """
  def ensure_compatible(%Instance{} = instance) do
    case BundleRegistry.fetch_application(instance.application_id) do
      {:ok, %{version: version}} when version == instance.application_version ->
        {:ok, instance}

      {:ok, %{version: installed_version}} ->
        require Logger

        Logger.debug(
          "Application version drift on instance #{instance.id}: " <>
            "stored=#{instance.application_version} installed=#{installed_version} — healing"
        )

        case Instances.update_version(instance, installed_version) do
          {:ok, updated} -> {:ok, updated}
          _error -> {:ok, %{instance | application_version: installed_version}}
        end

      {:error, :not_found} ->
        {:error, :application_not_installed}
    end
  end

  @doc "Creates an Instance after validating its configuration through the installed Application package."
  def create_instance(
        %UserContext{user: user, role: role} = ctx,
        %{"application_id" => application_id} = attrs
      ) do
    with :ok <- check_instance_creation_allowed(role),
         {:ok, definition} <- BundleRegistry.fetch_application(application_id),
         config when is_map(config) <- Map.get(attrs, "config", %{}),
         {:ok, normalized_config} <- definition.entry_module.validate_instance_config(config) do
      attrs = Map.put(attrs, "config", normalized_config)

      changeset =
        %Instance{}
        |> Instance.create_changeset(attrs, definition, user)

      Instances.transact_with_audit(changeset, ctx, :insert, fn instance ->
        %{
          action: "application_instance.created",
          resource_type: "application_instance",
          resource_id: instance.id,
          application_instance_id: instance.id,
          metadata: %{
            "application_id" => instance.application_id,
            "application_version" => instance.application_version
          }
        }
      end)
    else
      {:error, :creation_not_allowed} -> {:error, :creation_not_allowed}
      {:error, :not_found} -> {:error, :application_not_installed}
      {:error, reason} -> {:error, {:invalid_instance_config, reason}}
      _invalid_config -> {:error, {:invalid_instance_config, :must_be_a_map}}
    end
  end

  def create_instance(%UserContext{user: %User{}}, _attrs) do
    {:error, :application_id_required}
  end

  def change_instance_settings(%UserContext{} = ctx, id, attrs \\ %{}) do
    with {:ok, instance} <- fetch_instance(ctx, id) do
      {:ok, Instance.settings_changeset(instance, attrs)}
    end
  end

  def update_instance_settings(%UserContext{} = ctx, id, attrs) do
    with {:ok, instance} <- fetch_instance(ctx, id) do
      changeset = Instance.settings_changeset(instance, attrs)

      changed_fields =
        changeset.changes |> Map.keys() |> Enum.map(&Atom.to_string/1) |> Enum.sort()

      Instances.transact_with_audit(changeset, ctx, :update, fn updated ->
        %{
          action: "application_instance.settings_updated",
          resource_type: "application_instance",
          resource_id: updated.id,
          application_instance_id: updated.id,
          metadata: %{"changed_fields" => changed_fields}
        }
      end)
    end
  end

  def update_instance_config(%UserContext{} = ctx, id, config) when is_map(config) do
    with {:ok, instance} <- fetch_instance(ctx, id),
         {:ok, definition} <- BundleRegistry.fetch_application(instance.application_id),
         {:ok, normalized_config} <- definition.entry_module.validate_instance_config(config) do
      changeset = Instance.config_changeset(instance, normalized_config)

      Instances.transact_with_audit(changeset, ctx, :update, fn updated ->
        %{
          action: "application_instance.configuration_updated",
          resource_type: "application_instance",
          resource_id: updated.id,
          application_instance_id: updated.id,
          metadata: %{"config_keys" => normalized_config |> Map.keys() |> Enum.sort()}
        }
      end)
    end
  end

  @doc "Transitions an Instance to a new status."
  def update_instance_status(%UserContext{} = ctx, id, status)
      when status in [:draft, :active, :archived] do
    with {:ok, instance} <- fetch_instance(ctx, id) do
      changeset = Instance.status_changeset(instance, status)

      Instances.transact_with_audit(changeset, ctx, :update, fn updated ->
        %{
          action: "application_instance.status_updated",
          resource_type: "application_instance",
          resource_id: updated.id,
          application_instance_id: updated.id,
          metadata: %{"status" => to_string(status)}
        }
      end)
    end
  end

  @doc "Lists all Connection IDs assigned to an Instance. Requires admin role."
  def list_assigned_connections(%UserContext{user: %User{}, role: :admin}, instance_id) do
    InstanceConnections.list_for_instance(instance_id)
  end

  def list_assigned_connections(%UserContext{}, _instance_id), do: {:error, :unauthorized}

  @doc "Assigns a Connection to an Instance, authorizing its use by that Instance. Requires admin role."
  def assign_connection(%UserContext{user: %User{}, role: :admin}, instance_id, connection_id) do
    InstanceConnections.assign(instance_id, connection_id)
  end

  def assign_connection(%UserContext{}, _instance_id, _connection_id), do: {:error, :unauthorized}

  @doc "Removes a Connection assignment from an Instance. Requires admin role."
  def unassign_connection(%UserContext{user: %User{}, role: :admin}, instance_id, connection_id) do
    InstanceConnections.unassign(instance_id, connection_id)
  end

  def unassign_connection(%UserContext{}, _instance_id, _connection_id),
    do: {:error, :unauthorized}

  defp settings_path(application_id) do
    case BundleRegistry.fetch_settings_surface(application_id) do
      {:ok, surface} -> surface.path
      {:error, :not_found} -> nil
    end
  end

  defp check_instance_creation_allowed(:admin), do: :ok

  defp check_instance_creation_allowed(_role) do
    if System.get_setting("allow_user_instance_creation") == "true" do
      :ok
    else
      {:error, :creation_not_allowed}
    end
  end
end

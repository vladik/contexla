defmodule Contexla.Platform.Applications do
  @moduledoc """
  Platform services for installed Applications and their configured Instances.

  Bundled package definitions remain code-authoritative. This context persists
  only configured Instances and pins the Application version used to create
  them.
  """

  alias Contexla.Platform.Accounts.{UserContext, User}
  alias Contexla.Platform.Applications.{Instance, Instances, Memberships}
  alias Contexla.Platform.Packages.Registry
  alias Contexla.Platform.System

  @doc "Returns definitions for Applications installed in this release."
  def list_installed_applications(%UserContext{user: %User{}}) do
    Registry.applications()
  end

  @doc "Lists Application Instances accessible to the user (all for admins, membership-gated otherwise)."
  def list_instances(%UserContext{user: %User{} = user}) do
    ids = Memberships.accessible_instance_ids(user)
    Instances.list_for_ids(ids)
  end

  @doc "Lists generic Instance navigation entries with their Application icons."
  def list_navigation_instances(%UserContext{} = scope) do
    icons = Map.new(Registry.applications(), &{&1.id, &1.icon})

    scope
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

  @doc "Gets an Application Instance visible to the user, raising if not found or inaccessible."
  def get_instance!(%UserContext{user: %User{} = user}, id) do
    instance = Instances.get!(id)

    if Memberships.member?(user, id) do
      case ensure_compatible(instance) do
        {:ok, compatible} -> compatible
        {:error, reason} -> raise ArgumentError, "incompatible Application Instance: #{inspect(reason)}"
      end
    else
      raise Ecto.NoResultsError, queryable: Instance
    end
  end

  @doc "Fetches an Application Instance without raising; returns error if inaccessible."
  def fetch_instance(%UserContext{user: %User{} = user}, id) do
    with instance when not is_nil(instance) <- Instances.get(id),
         true <- Memberships.member?(user, id) do
      ensure_compatible(instance)
    else
      nil -> {:error, :instance_not_found}
      false -> {:error, :instance_not_found}
    end
  end

  @doc "Lists all Application Instances without scope gating — for system/admin use only."
  def list_instances_unscoped, do: Instances.list_all_unscoped()

  @doc "Fetches an Application Instance by ID without scope gating — for system use only."
  def fetch_instance_by_id(id) do
    case Instances.get(id) do
      nil -> {:error, :instance_not_found}
      instance -> ensure_compatible(instance)
    end
  end

  @doc "Checks that an Instance can run against the exact installed Application version."
  def ensure_compatible(%Instance{} = instance) do
    case Registry.fetch_application(instance.application_id) do
      {:ok, %{version: version}} when version == instance.application_version ->
        {:ok, instance}

      {:ok, %{version: installed_version}} ->
        {:error,
         {:application_version_mismatch,
          %{pinned: instance.application_version, installed: installed_version}}}

      {:error, :not_found} ->
        {:error, :application_not_installed}
    end
  end

  @doc "Creates an Instance after validating its configuration through the installed Application package."
  def create_instance(
        %UserContext{user: %User{role: role} = user} = scope,
        %{"application_id" => application_id} = attrs
      ) do
    with :ok <- check_instance_creation_allowed(role),
         {:ok, definition} <- Registry.fetch_application(application_id),
         config when is_map(config) <- Map.get(attrs, "config", %{}),
         {:ok, normalized_config} <- definition.entry_module.validate_instance_config(config) do
      attrs = Map.put(attrs, "config", normalized_config)

      changeset =
        %Instance{}
        |> Instance.create_changeset(attrs, definition, user)

      Instances.transact_with_audit(changeset, scope, :insert, fn instance ->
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
      end, fn instance ->
        {:ok, _} = Memberships.add_owner(instance.id, user.id)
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

  def change_instance_settings(%UserContext{} = scope, id, attrs \\ %{}) do
    with {:ok, instance} <- fetch_instance(scope, id) do
      {:ok, Instance.settings_changeset(instance, attrs)}
    end
  end

  def update_instance_settings(%UserContext{user: %User{} = user} = scope, id, attrs) do
    with {:ok, instance} <- fetch_instance(scope, id),
         :ok <- Memberships.require_role(user, id, [:owner]) do
      changeset = Instance.settings_changeset(instance, attrs)

      changed_fields =
        changeset.changes |> Map.keys() |> Enum.map(&Atom.to_string/1) |> Enum.sort()

      Instances.transact_with_audit(changeset, scope, :update, fn updated ->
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

  def update_instance_config(%UserContext{user: %User{} = user} = scope, id, config) when is_map(config) do
    with {:ok, instance} <- fetch_instance(scope, id),
         :ok <- Memberships.require_role(user, id, [:owner]),
         {:ok, definition} <- Registry.fetch_application(instance.application_id),
         {:ok, normalized_config} <- definition.entry_module.validate_instance_config(config) do
      changeset = Instance.config_changeset(instance, normalized_config)

      Instances.transact_with_audit(changeset, scope, :update, fn updated ->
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

  defp settings_path(application_id) do
    case Registry.fetch_settings_surface(application_id) do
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

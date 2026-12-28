defmodule Contexla.Platform.Views do
  @moduledoc """
  Platform facade for Views management and audience delivery.

  Views connect a configured Application Instance to a presentation layer for
  external or internal audiences. The platform owns routing, authorization and
  publication; the Application owns settings validation, data loading and rendering.
  """

  alias Contexla.Platform.AuditLog
  alias Contexla.Platform.BundleRegistry
  alias Contexla.Platform.Identity.{User, UserContext}
  alias Contexla.Platform.Applications.Instances
  alias Contexla.Platform.Repo
  alias Contexla.Platform.Views.{View, Store}

  # ---------------------------------------------------------------------------
  # Management (operator+)
  # ---------------------------------------------------------------------------

  @doc "List all configured Views."
  def list(%UserContext{user: %User{}, role: role}) when role in [:admin, :operator] do
    {:ok, Store.list_all()}
  end

  def list(%UserContext{}), do: {:error, :unauthorized}

  @doc "Fetch a View by ID."
  def fetch(%UserContext{user: %User{}, role: role}, id) when role in [:admin, :operator] do
    case Store.get(id) do
      nil -> {:error, :not_found}
      view -> {:ok, view}
    end
  end

  def fetch(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc """
  Create a View. Validates the instance and view definition exist, checks that
  public access_mode is allowed by the definition, then calls `validate_config/3`
  to normalize the config. The insert and audit record share one transaction.
  """
  def create(%UserContext{user: %User{}, role: role} = ctx, attrs)
      when role in [:admin, :operator] do
    instance_id = attrs[:application_instance_id] || attrs["application_instance_id"]
    view_definition_id = attrs[:view_definition_id] || attrs["view_definition_id"]
    raw_config = attrs[:config] || attrs["config"] || %{}
    access_mode = normalize_access_mode(attrs[:access_mode] || attrs["access_mode"])

    Repo.transaction(fn ->
      with {:ok, instance} <- get_instance_safe(instance_id),
           {:ok, definition} <- fetch_definition_safe(instance.application_id, view_definition_id),
           :ok <- require_allow_public(definition, access_mode),
           {:ok, normalized_config} <-
             call_validate_config(definition, instance_id, raw_config, access_mode),
           final_attrs = Map.merge(stringify_keys(attrs), %{"config" => normalized_config}),
           {:ok, view} <- Store.insert(final_attrs) do
        case AuditLog.record(ctx, %{
               resource_type: "view",
               resource_id: view.id,
               action: "create"
             }) do
          {:ok, _} -> view
          {:error, reason} -> Repo.rollback({:audit_failed, reason})
        end
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def create(%UserContext{}, _attrs), do: {:error, :unauthorized}

  @doc """
  Update a View's settings. Returns `{:error, :already_published}` if the View
  is currently published (checked inside a row lock).
  """
  def update(%UserContext{user: %User{}, role: role} = ctx, id, attrs)
      when role in [:admin, :operator] do
    case fetch(ctx, id) do
      {:ok, view} ->
        instance = Instances.get(view.application_instance_id)
        do_update(ctx, id, view, instance, attrs)

      error ->
        error
    end
  end

  def update(%UserContext{}, _id, _attrs), do: {:error, :unauthorized}

  @doc """
  Publish a View. Admin only. `validate_config/3` and the allow_public check
  run inside the row lock on the locked row's config and access_mode.
  """
  def publish(%UserContext{user: %User{}, role: :admin} = ctx, id) do
    case Store.get(id) do
      nil ->
        {:error, :not_found}

      view ->
        with {:ok, instance} <- get_instance_safe(view.application_instance_id),
             :ok <- require_active_instance(instance),
             {:ok, definition} <-
               fetch_definition_safe(instance.application_id, view.view_definition_id) do
          validate_fn = fn locked_view ->
            with {:ok, _} <-
                   call_validate_config(
                     definition,
                     locked_view.application_instance_id,
                     locked_view.config,
                     locked_view.access_mode
                   ),
                 :ok <- require_allow_public(definition, locked_view.access_mode) do
              case AuditLog.record(ctx, %{
                     resource_type: "view",
                     resource_id: id,
                     action: "publish"
                   }) do
                {:ok, _} -> :ok
                {:error, reason} -> {:error, {:audit_failed, reason}}
              end
            end
          end

          Store.publish(id, validate_fn)
        end
    end
  end

  def publish(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Unpublish a View. Admin only."
  def unpublish(%UserContext{user: %User{}, role: :admin} = ctx, id) do
    Repo.transaction(fn ->
      with {:ok, view} <- Store.unpublish(id) do
        case AuditLog.record(ctx, %{
               resource_type: "view",
               resource_id: id,
               action: "unpublish"
             }) do
          {:ok, _} -> view
          {:error, reason} -> Repo.rollback({:audit_failed, reason})
        end
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  def unpublish(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc "Delete a View. Admin only."
  def delete(%UserContext{user: %User{}, role: :admin} = ctx, id) do
    case Repo.transaction(fn ->
           with {:ok, :ok} <- Store.delete(id) do
             case AuditLog.record(ctx, %{
                    resource_type: "view",
                    resource_id: id,
                    action: "delete"
                  }) do
               {:ok, _} -> :ok
               {:error, reason} -> Repo.rollback({:audit_failed, reason})
             end
           else
             {:error, reason} -> Repo.rollback(reason)
           end
         end) do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  def delete(%UserContext{}, _id), do: {:error, :unauthorized}

  @doc """
  Duplicate a View with a new slug. Operator+ only. The copy is always
  unpublished with access_mode: :authenticated regardless of the original.
  """
  def duplicate(%UserContext{user: %User{}, role: role} = ctx, id, new_slug)
      when role in [:admin, :operator] do
    case Store.get(id) do
      nil ->
        {:error, :not_found}

      view ->
        Repo.transaction(fn ->
          with {:ok, instance} <- get_instance_safe(view.application_instance_id),
               {:ok, definition} <-
                 fetch_definition_safe(instance.application_id, view.view_definition_id),
               {:ok, normalized_config} <-
                 call_validate_config(
                   definition,
                   view.application_instance_id,
                   view.config,
                   :authenticated
                 ),
               attrs = %{
                 "application_instance_id" => view.application_instance_id,
                 "view_definition_id" => view.view_definition_id,
                 "name" => "#{view.name} (copy)",
                 "slug" => new_slug,
                 "config" => normalized_config,
                 "access_mode" => "authenticated"
               },
               {:ok, new_view} <- Store.insert(attrs) do
            case AuditLog.record(ctx, %{
                   resource_type: "view",
                   resource_id: new_view.id,
                   action: "duplicate"
                 }) do
              {:ok, _} -> new_view
              {:error, reason} -> Repo.rollback({:audit_failed, reason})
            end
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        end)
    end
  end

  def duplicate(%UserContext{}, _id, _new_slug), do: {:error, :unauthorized}

  # ---------------------------------------------------------------------------
  # Audience delivery
  # ---------------------------------------------------------------------------

  @doc """
  Fetch a published public View by slug for unauthenticated rendering.
  Requires: published + public access_mode + active instance + allow_public definition.
  """
  def fetch_for_public_audience(slug) do
    case Store.get_by_slug(slug) do
      nil ->
        {:error, :not_found}

      %View{published_at: nil} ->
        {:error, :not_found}

      %View{access_mode: :authenticated} ->
        {:error, :not_found}

      %View{access_mode: :public} = view ->
        with {:ok, instance} <- get_instance_safe(view.application_instance_id),
             :ok <- require_active_instance(instance),
             {:ok, definition} <-
               fetch_definition_safe(instance.application_id, view.view_definition_id),
             :ok <- require_public_definition(definition),
             {:ok, presentation} <-
               call_load_data(
                 definition,
                 view.application_instance_id,
                 view.config,
                 view.access_mode
               ) do
          {:ok, {view, instance, definition, presentation}}
        end
    end
  end

  @doc """
  Fetch a published View by slug for authenticated rendering.
  Works for both public and authenticated access_mode Views.
  """
  def fetch_for_authenticated_audience(%UserContext{user: %User{}} = _ctx, slug) do
    case Store.get_by_slug(slug) do
      nil ->
        {:error, :not_found}

      %View{published_at: nil} ->
        {:error, :not_found}

      view ->
        with {:ok, instance} <- get_instance_safe(view.application_instance_id),
             :ok <- require_active_instance(instance),
             {:ok, definition} <-
               fetch_definition_safe(instance.application_id, view.view_definition_id),
             :ok <- require_allow_public_for_public_mode(definition, view.access_mode),
             {:ok, presentation} <-
               call_load_data(
                 definition,
                 view.application_instance_id,
                 view.config,
                 view.access_mode
               ) do
          {:ok, {view, instance, definition, presentation}}
        end
    end
  end

  def fetch_for_authenticated_audience(%UserContext{}, _slug), do: {:error, :unauthorized}

  @doc """
  Fetch any saved View by ID for authenticated preview. Operator+ only.
  Does not require publication; uses the saved access_mode.
  """
  def fetch_for_preview(%UserContext{user: %User{}, role: role} = _ctx, id)
      when role in [:admin, :operator] do
    case Store.get(id) do
      nil ->
        {:error, :not_found}

      view ->
        with {:ok, instance} <- get_instance_safe(view.application_instance_id),
             {:ok, definition} <-
               fetch_definition_safe(instance.application_id, view.view_definition_id),
             :ok <- require_allow_public_for_public_mode(definition, view.access_mode),
             {:ok, presentation} <-
               call_load_data(
                 definition,
                 view.application_instance_id,
                 view.config,
                 view.access_mode
               ) do
          {:ok, {view, instance, definition, presentation}}
        end
    end
  end

  def fetch_for_preview(%UserContext{}, _id), do: {:error, :unauthorized}

  # ---------------------------------------------------------------------------
  # Private helpers
  # ---------------------------------------------------------------------------

  defp do_update(ctx, id, view, instance, attrs) do
    if is_nil(instance) do
      {:error, :instance_not_found}
    else
      case fetch_definition_safe(instance.application_id, view.view_definition_id) do
        {:error, _} = err ->
          err

        {:ok, definition} ->
          validate_fn = fn locked_view ->
            # Resolve effective values from attrs falling back to the locked row —
            # never from pre-lock captures, so concurrent mutations are visible here.
            effective_config =
              attrs["config"] || attrs[:config] || locked_view.config

            effective_access_mode =
              normalize_access_mode(attrs["access_mode"] || attrs[:access_mode]) ||
                locked_view.access_mode

            with :ok <- require_allow_public(definition, effective_access_mode),
                 {:ok, normalized_config} <-
                   call_validate_config(
                     definition,
                     locked_view.application_instance_id,
                     effective_config,
                     effective_access_mode
                   ) do
              {:ok, Map.merge(stringify_keys(attrs), %{"config" => normalized_config})}
            end
          end

          Repo.transaction(fn ->
            with {:ok, updated} <- Store.update(id, validate_fn) do
              case AuditLog.record(ctx, %{
                     resource_type: "view",
                     resource_id: id,
                     action: "update"
                   }) do
                {:ok, _} -> updated
                {:error, reason} -> Repo.rollback({:audit_failed, reason})
              end
            else
              {:error, reason} -> Repo.rollback(reason)
            end
          end)
      end
    end
  end

  defp get_instance_safe(nil), do: {:error, :instance_not_found}

  defp get_instance_safe(instance_id) do
    case Instances.get(instance_id) do
      nil -> {:error, :instance_not_found}
      instance -> {:ok, instance}
    end
  end

  defp require_active_instance(%{status: :active}), do: :ok
  defp require_active_instance(_), do: {:error, :instance_not_active}

  defp fetch_definition_safe(application_id, view_definition_id) do
    case BundleRegistry.fetch_view_definition(application_id, view_definition_id) do
      {:ok, definition} -> {:ok, definition}
      {:error, :not_found} -> {:error, :definition_not_found}
    end
  end

  defp require_public_definition(%{allow_public: true}), do: :ok
  defp require_public_definition(_), do: {:error, :not_public}

  defp require_allow_public(_definition, mode) when mode not in [:public], do: :ok
  defp require_allow_public(%{allow_public: true}, :public), do: :ok
  defp require_allow_public(_definition, :public), do: {:error, :public_access_not_allowed}

  # For authenticated audience and preview: a public-mode view whose definition
  # disallows public access is a configuration error; treat as unavailable.
  defp require_allow_public_for_public_mode(%{allow_public: false}, :public),
    do: {:error, :unavailable}

  defp require_allow_public_for_public_mode(_definition, _access_mode), do: :ok

  defp call_validate_config(definition, instance_id, config, access_mode) do
    try do
      definition.module.validate_config(instance_id, config, access_mode)
    rescue
      _ -> {:error, :config_validation_failed}
    end
  end

  defp call_load_data(definition, instance_id, config, access_mode) do
    try do
      case definition.module.load_data(instance_id, config, access_mode) do
        {:ok, data} -> {:ok, data}
        {:error, _reason} -> {:error, :unavailable}
      end
    rescue
      _ -> {:error, :unavailable}
    end
  end

  defp normalize_access_mode(nil), do: nil
  defp normalize_access_mode(:authenticated), do: :authenticated
  defp normalize_access_mode(:public), do: :public
  defp normalize_access_mode("authenticated"), do: :authenticated
  defp normalize_access_mode("public"), do: :public
  defp normalize_access_mode(_), do: :authenticated

  defp stringify_keys(attrs) when is_map(attrs) do
    Map.new(attrs, fn
      {k, v} when is_atom(k) -> {Atom.to_string(k), v}
      {k, v} -> {k, v}
    end)
  end
end
